//! Shared single-line UTF-8 cursor editing for the command palette and wizard text steps.

use super::KeyAction;

/// Result of applying one [`KeyAction`] to a single-line UTF-8 text buffer.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) enum LineEditOutcome {
    /// Action was not a text-editing or cursor-movement key.
    Unhandled,
    /// Action moved or recognized a cursor/editing key without changing `text`.
    CursorOnly,
    /// Action mutated `text`.
    TextChanged,
}

/// Converts a character offset in `text` to its UTF-8 byte index (or `text.len()` at end).
pub(super) fn char_to_byte_index(text: &str, char_index: usize) -> usize {
    text.char_indices()
        .nth(char_index)
        .map_or(text.len(), |(byte_index, _)| byte_index)
}

/// Applies cursor-movement and UTF-8 character-edit actions to `text` and `cursor_char_index`.
pub(super) fn apply_line_edit(
    text: &mut String,
    cursor_char_index: &mut usize,
    action: KeyAction,
) -> LineEditOutcome {
    let char_count = text.chars().count();
    match action {
        KeyAction::Left => {
            *cursor_char_index = cursor_char_index.saturating_sub(1);
            LineEditOutcome::CursorOnly
        }
        KeyAction::Right if *cursor_char_index < char_count => {
            *cursor_char_index += 1;
            LineEditOutcome::CursorOnly
        }
        KeyAction::Home => {
            *cursor_char_index = 0;
            LineEditOutcome::CursorOnly
        }
        KeyAction::End => {
            *cursor_char_index = char_count;
            LineEditOutcome::CursorOnly
        }
        KeyAction::Char(character) => {
            let byte_index = char_to_byte_index(text, *cursor_char_index);
            text.insert(byte_index, character);
            *cursor_char_index += 1;
            LineEditOutcome::TextChanged
        }
        KeyAction::Backspace if *cursor_char_index > 0 => {
            let start_byte = char_to_byte_index(text, *cursor_char_index - 1);
            let end_byte = char_to_byte_index(text, *cursor_char_index);
            text.replace_range(start_byte..end_byte, "");
            *cursor_char_index -= 1;
            LineEditOutcome::TextChanged
        }
        KeyAction::Delete if *cursor_char_index < char_count => {
            let start_byte = char_to_byte_index(text, *cursor_char_index);
            let end_byte = char_to_byte_index(text, *cursor_char_index + 1);
            text.replace_range(start_byte..end_byte, "");
            LineEditOutcome::TextChanged
        }
        KeyAction::Right | KeyAction::Backspace | KeyAction::Delete => LineEditOutcome::CursorOnly,
        _ => LineEditOutcome::Unhandled,
    }
}
