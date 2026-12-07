//! Shared protocol rules for paths, timestamps, hashes, IDs, and tags.

use review_protocol::content_hash::ContentHash;
use review_protocol::documents::threads::Severity;
use review_protocol::ids::{THREAD_ID_PREFIX, build_protocol_id};
use review_protocol::paths::is_safe_repo_path;
use review_protocol::severity_tag::split_leading_severity_tag;
use review_protocol::timestamp::{
    format_unix_seconds_to_rfc3339, is_valid_timestamp, parse_timestamp,
};

#[test]
fn safe_paths_refuse_every_m1_case_including_any_case_of_dot_git() {
    for bad in [
        "", "/a", "a/", "a//b", "a\\b", "a\u{0}b", "a\rb", "a\nb", ".", "..", "a/./b", "a/../b",
        ".git", "a/.GIT/b", ".Git",
    ] {
        assert!(!is_safe_repo_path(bad), "{bad:?}");
    }
    for good in ["a", "src/a.rs", ".github/x.yml", "a.git", "dir/.gitignore"] {
        assert!(is_safe_repo_path(good), "{good:?}");
    }
}

#[test]
fn timestamps_follow_the_schema_pattern_and_real_calendar_values() {
    for good in [
        "2026-12-07T10:00:00Z",
        "2024-02-29T23:59:59+23:59",
        "2026-12-07T10:00:00.123456789123Z",
        "2026-12-07T10:00:00-05:00",
    ] {
        assert!(is_valid_timestamp(good), "{good}");
    }
    for bad in [
        "2026-12-06 12:00:00",
        "2025-02-29T00:00:00Z",
        "2026-12-07T24:00:00Z",
        "2026-12-07T10:60:00Z",
        "2026-12-07T10:00:60Z",
        "2026-12-07T10:00:00+24:00",
        "2026-12-07T10:00:00",
        "2026-12-07T10:00:00Z\n",
        "\u{663}026-12-07T10:00:00Z",
        "2026-12-07T10:00:00.Z",
    ] {
        assert!(!is_valid_timestamp(bad), "{bad:?}");
    }
}

#[test]
fn instants_order_across_offsets_and_fractions() {
    let earlier = parse_timestamp("2026-12-07T10:00:00.5+01:00").expect("valid");
    let later = parse_timestamp("2026-12-07T09:00:00.6Z").expect("valid");
    assert!(earlier < later);
}

#[test]
fn formatting_emits_whole_second_utc() {
    assert_eq!(format_unix_seconds_to_rfc3339(0), "1970-01-01T00:00:00Z");
    assert_eq!(
        format_unix_seconds_to_rfc3339(1_765_100_000),
        "2025-12-07T09:33:20Z"
    );
}

#[test]
fn content_hashes_round_trip_and_refuse_bad_shapes() {
    let hash = ContentHash::from_sha256_hex(&"a".repeat(64)).expect("valid");
    assert_eq!(
        serde_json::to_string(&hash).unwrap(),
        format!("\"sha256:{}\"", "a".repeat(64))
    );
    assert_eq!(
        serde_json::from_str::<ContentHash>("\"deleted\"").unwrap(),
        ContentHash::Deleted
    );
    let uppercase = format!("\"sha256:{}\"", "A".repeat(64));
    for bad in ["\"md5:1234\"", "\"sha256:ABC\"", uppercase.as_str()] {
        assert!(serde_json::from_str::<ContentHash>(bad).is_err(), "{bad}");
    }
}

#[test]
fn protocol_ids_are_prefix_and_twelve_lowercase_hex() {
    assert_eq!(
        build_protocol_id(THREAD_ID_PREFIX, "0a1b2c3d4e5f"),
        "thr-0a1b2c3d4e5f"
    );
}

#[test]
fn a_leading_severity_tag_becomes_the_field_and_leaves_the_body() {
    assert_eq!(
        split_leading_severity_tag("[high] Off by one."),
        (Some(Severity::High), "Off by one.".to_owned())
    );
    assert_eq!(
        split_leading_severity_tag("  [NIT]   rename"),
        (Some(Severity::Nit), "rename".to_owned())
    );
    assert_eq!(
        split_leading_severity_tag("[blocker] x"),
        (None, "[blocker] x".to_owned())
    );
    assert_eq!(
        split_leading_severity_tag("no tag [low]"),
        (None, "no tag [low]".to_owned())
    );
}

#[test]
fn subnanosecond_fractions_order_without_rounding() {
    assert!(
        parse_timestamp("2026-12-07T09:00:00.0000000001Z")
            < parse_timestamp("2026-12-07T09:00:00.0000000002Z")
    );
    assert_eq!(
        parse_timestamp("2026-12-07T09:00:00.100Z"),
        parse_timestamp("2026-12-07T09:00:00.1Z")
    );
}

#[test]
fn formats_known_unix_timestamps_as_iso8601_utc() {
    assert_eq!(format_unix_seconds_to_rfc3339(0), "1970-01-01T00:00:00Z");
    assert_eq!(
        format_unix_seconds_to_rfc3339(1_709_164_800),
        "2024-02-29T00:00:00Z"
    );
    assert_eq!(
        format_unix_seconds_to_rfc3339(1_763_510_400 + 3_723),
        "2025-11-19T01:02:03Z"
    );
}
