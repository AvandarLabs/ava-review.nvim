//! Parse M1 timestamps and format canonical UTC timestamps.

/// Calendar-validated instant, ordered by UTC seconds and then fraction.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct Instant<'a> {
    /// Seconds since the Unix epoch, adjusted for the offset.
    pub unix_seconds: i64,
    fraction: &'a str,
}

/// Parse a timezone-qualified timestamp with the M1 schema's precision.
#[must_use]
pub fn parse_timestamp(value: &str) -> Option<Instant<'_>> {
    let (date, time_and_zone) = value.split_once('T')?;
    let (year, month, day) = parse_date(date)?;
    let (clock, remainder) = time_and_zone.split_at_checked(8)?;
    let [
        hour_tens,
        hour_units,
        b':',
        minute_tens,
        minute_units,
        b':',
        second_tens,
        second_units,
    ] = clock.as_bytes()
    else {
        return None;
    };
    let hours = pair(*hour_tens, *hour_units, 23)?;
    let minutes = pair(*minute_tens, *minute_units, 59)?;
    let seconds = pair(*second_tens, *second_units, 59)?;
    let (fraction, zone) = parse_fraction(remainder)?;
    let offset = parse_offset(zone)?;
    let day_seconds = days_from_civil(year, month, day) * 86_400;
    Some(Instant {
        unix_seconds: day_seconds + hours * 3600 + minutes * 60 + seconds - offset,
        fraction,
    })
}

/// Whether a timestamp follows the M1 pattern and represents a calendar date.
#[must_use]
pub fn is_valid_timestamp(value: &str) -> bool {
    parse_timestamp(value).is_some()
}

fn pair(tens: u8, units: u8, maximum: i64) -> Option<i64> {
    if !tens.is_ascii_digit() || !units.is_ascii_digit() {
        return None;
    }
    let value = i64::from(tens - b'0') * 10 + i64::from(units - b'0');
    (value <= maximum).then_some(value)
}

fn parse_date(value: &str) -> Option<(i64, i64, i64)> {
    let (year, tail) = value.split_once('-')?;
    let [b'0'..=b'9', b'0'..=b'9', b'0'..=b'9', b'0'..=b'9'] = year.as_bytes() else {
        return None;
    };
    let year = year.parse::<i64>().ok()?;
    let [month_tens, month_units, b'-', day_tens, day_units] = tail.as_bytes() else {
        return None;
    };
    let month = pair(*month_tens, *month_units, 12)?;
    let day = pair(*day_tens, *day_units, days_in_month(year, month))?;
    (year > 0 && month > 0 && day > 0).then_some((year, month, day))
}

const fn days_in_month(year: i64, month: i64) -> i64 {
    match month {
        2 if year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) => 29,
        2 => 28,
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    }
}

fn parse_fraction(value: &str) -> Option<(&str, &str)> {
    let Some(fraction_and_zone) = value.strip_prefix('.') else {
        return Some(("", value));
    };
    let boundary = fraction_and_zone.find(|character: char| !character.is_ascii_digit())?;
    if boundary == 0 {
        return None;
    }
    let (fraction, zone) = fraction_and_zone.split_at(boundary);
    // Dropping trailing zeroes makes lexical comparison match decimal order.
    Some((fraction.trim_end_matches('0'), zone))
}

fn parse_offset(zone: &str) -> Option<i64> {
    match zone.as_bytes() {
        [b'Z'] => Some(0),
        [
            sign @ (b'+' | b'-'),
            hour_tens,
            hour_units,
            b':',
            minute_tens,
            minute_units,
        ] => {
            let hours = pair(*hour_tens, *hour_units, 23)?;
            let minutes = pair(*minute_tens, *minute_units, 59)?;
            let seconds = hours * 3600 + minutes * 60;
            Some(if *sign == b'+' { seconds } else { -seconds })
        }
        _ => None,
    }
}

fn days_from_civil(year: i64, month: i64, day: i64) -> i64 {
    let year = year - i64::from(month <= 2);
    let era = year.div_euclid(400);
    let year_of_era = year.rem_euclid(400);
    let month_index = if month > 2 { month - 3 } else { month + 9 };
    let day_of_year = (153 * month_index + 2) / 5 + day - 1;
    let day_of_era = year_of_era * 365 + year_of_era / 4 - year_of_era / 100 + day_of_year;
    era * 146_097 + day_of_era - 719_468
}

/// Formats Unix epoch seconds as an ISO-8601 UTC timestamp (`YYYY-MM-DDTHH:MM:SSZ`).
#[must_use]
pub fn format_unix_seconds_to_rfc3339(seconds: u64) -> String {
    let days = i64::try_from(seconds / 86_400).unwrap_or(i64::MAX);
    let seconds_of_day = seconds % 86_400;
    let hour = seconds_of_day / 3_600;
    let minute = (seconds_of_day % 3_600) / 60;
    let second = seconds_of_day % 60;
    let shifted = days + 719_468;
    let era = shifted.div_euclid(146_097);
    let day_of_era = shifted.rem_euclid(146_097);
    let year_of_era =
        (day_of_era - day_of_era / 1_460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let year_base = year_of_era + era * 400;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let month_prime = (5 * day_of_year + 2) / 153;
    let day = day_of_year - (153 * month_prime + 2) / 5 + 1;
    let month = if month_prime < 10 {
        month_prime + 3
    } else {
        month_prime - 9
    };
    let year = year_base + i64::from(month <= 2);
    format!("{year:04}-{month:02}-{day:02}T{hour:02}:{minute:02}:{second:02}Z")
}
