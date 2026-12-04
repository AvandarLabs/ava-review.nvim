//! Pure navigation and fuzzy-filter state for the top-level command palette.

use crate::schema::CommandSpec;

use super::KeyAction;
use super::fuzzy::filter_command_indices;
use super::text_edit::{LineEditOutcome, apply_line_edit};

/// Outcome of handling one key action in [`PaletteState`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PaletteAction {
    /// Stay in the palette and redraw.
    Continue,
    /// The user selected the command at the given index in the unfiltered command slice.
    Selected(usize),
    /// The user cancelled the palette.
    Cancelled,
}

/// Pure navigation and live-filter state for the top-level command palette.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct PaletteState {
    selected_index: usize,
    query: String,
    cursor_char_index: usize,
}

impl PaletteState {
    /// Creates a palette state focused on the first command with an empty filter.
    #[must_use]
    pub const fn new() -> Self {
        Self {
            selected_index: 0,
            query: String::new(),
            cursor_char_index: 0,
        }
    }

    /// Creates a palette state focused on `selected_index` with an empty filter.
    #[must_use]
    pub const fn with_selected(selected_index: usize) -> Self {
        Self {
            selected_index,
            query: String::new(),
            cursor_char_index: 0,
        }
    }

    /// Returns the index of the currently highlighted command within the filtered list.
    #[must_use]
    pub const fn selected_index(&self) -> usize {
        self.selected_index
    }

    /// Returns the current filter query text.
    #[must_use]
    pub fn query(&self) -> &str {
        &self.query
    }

    /// Returns the character cursor offset inside [`Self::query`].
    #[must_use]
    pub const fn cursor_char_index(&self) -> usize {
        self.cursor_char_index
    }

    /// Clears the filter query and resets the cursor and selection to the start.
    pub fn clear_query(&mut self) {
        self.query.clear();
        self.cursor_char_index = 0;
        self.selected_index = 0;
    }

    /// Returns the indices into `commands` matching the current filter query.
    #[must_use]
    pub fn filtered_command_indices(&self, commands: &[CommandSpec]) -> Vec<usize> {
        filter_command_indices(commands, &self.query)
    }

    /// Applies `action` against `commands`, updating the filter or selection.
    pub fn handle_key(&mut self, action: KeyAction, commands: &[CommandSpec]) -> PaletteAction {
        if self.apply_query_edit(action) {
            return PaletteAction::Continue;
        }
        let filtered_indices = self.filtered_command_indices(commands);
        self.apply_navigation_action(action, &filtered_indices)
    }

    const fn apply_navigation_action(
        &mut self,
        action: KeyAction,
        filtered_indices: &[usize],
    ) -> PaletteAction {
        let match_count = filtered_indices.len();
        if match_count == 0 {
            return match action {
                KeyAction::Cancel => PaletteAction::Cancelled,
                _ => PaletteAction::Continue,
            };
        }
        if self.selected_index >= match_count {
            self.selected_index = match_count - 1;
        }
        match action {
            KeyAction::Up => {
                self.selected_index = (self.selected_index + match_count - 1) % match_count;
                PaletteAction::Continue
            }
            KeyAction::Down => {
                self.selected_index = (self.selected_index + 1) % match_count;
                PaletteAction::Continue
            }
            KeyAction::First => {
                self.selected_index = 0;
                PaletteAction::Continue
            }
            KeyAction::Last => {
                self.selected_index = match_count - 1;
                PaletteAction::Continue
            }
            KeyAction::Confirm => PaletteAction::Selected(filtered_indices[self.selected_index]),
            KeyAction::Cancel => PaletteAction::Cancelled,
            _ => PaletteAction::Continue,
        }
    }

    fn apply_query_edit(&mut self, action: KeyAction) -> bool {
        if matches!(action, KeyAction::ClearLine) {
            self.clear_query();
            return true;
        }
        match apply_line_edit(&mut self.query, &mut self.cursor_char_index, action) {
            LineEditOutcome::TextChanged => {
                self.selected_index = 0;
                true
            }
            LineEditOutcome::CursorOnly => true,
            LineEditOutcome::Unhandled => false,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_commands() -> Vec<CommandSpec> {
        vec![
            CommandSpec::new("prs", "List Open Pull Requests", "List PRs.", vec![]),
            CommandSpec::new("checkout", "Check Out Pull Request", "Checkout.", vec![]),
            CommandSpec::new("threads", "List Review Threads", "Threads.", vec![]),
        ]
    }

    #[test]
    fn palette_state_wraps_navigation_and_selects_or_cancels() {
        let commands = sample_commands();
        let mut palette = PaletteState::new();
        assert_eq!(palette.selected_index(), 0);

        assert_eq!(
            palette.handle_key(KeyAction::Up, &commands),
            PaletteAction::Continue
        );
        assert_eq!(palette.selected_index(), 2);

        assert_eq!(
            palette.handle_key(KeyAction::Down, &commands),
            PaletteAction::Continue
        );
        assert_eq!(palette.selected_index(), 0);

        assert_eq!(
            palette.handle_key(KeyAction::Last, &commands),
            PaletteAction::Continue
        );
        assert_eq!(palette.selected_index(), 2);

        assert_eq!(
            palette.handle_key(KeyAction::First, &commands),
            PaletteAction::Continue
        );
        assert_eq!(palette.selected_index(), 0);

        assert_eq!(
            palette.handle_key(KeyAction::Down, &commands),
            PaletteAction::Continue
        );
        assert_eq!(
            palette.handle_key(KeyAction::Confirm, &commands),
            PaletteAction::Selected(1)
        );
        assert_eq!(
            palette.handle_key(KeyAction::Cancel, &commands),
            PaletteAction::Cancelled
        );
    }

    #[test]
    fn typing_query_filters_commands_and_confirm_returns_original_index() {
        let commands = sample_commands();
        let mut palette = PaletteState::new();

        for character in "thr".chars() {
            assert_eq!(
                palette.handle_key(KeyAction::Char(character), &commands),
                PaletteAction::Continue
            );
        }
        assert_eq!(palette.query(), "thr");
        assert_eq!(palette.filtered_command_indices(&commands), vec![2]);
        assert_eq!(
            palette.handle_key(KeyAction::Confirm, &commands),
            PaletteAction::Selected(2)
        );
    }

    #[test]
    fn left_and_delete_remove_character_at_cursor() {
        let commands = sample_commands();
        let mut palette = PaletteState::new();
        for character in "thr".chars() {
            let _ = palette.handle_key(KeyAction::Char(character), &commands);
        }

        assert_eq!(
            palette.handle_key(KeyAction::Left, &commands),
            PaletteAction::Continue
        );
        assert_eq!(palette.cursor_char_index(), 2);
        assert_eq!(
            palette.handle_key(KeyAction::Delete, &commands),
            PaletteAction::Continue
        );
        assert_eq!(palette.query(), "th");
    }

    #[test]
    fn clear_line_resets_query_cursor_and_command_list() {
        let commands = sample_commands();
        let mut palette = PaletteState::new();
        for character in "th".chars() {
            let _ = palette.handle_key(KeyAction::Char(character), &commands);
        }

        assert_eq!(
            palette.handle_key(KeyAction::ClearLine, &commands),
            PaletteAction::Continue
        );
        assert_eq!(palette.query(), "");
        assert_eq!(palette.cursor_char_index(), 0);
        assert_eq!(palette.filtered_command_indices(&commands), vec![0, 1, 2]);
    }

    #[test]
    fn palette_state_continues_on_empty_or_unmatched_list_and_clamps_selection() {
        let commands = sample_commands();
        let mut empty = PaletteState::new();
        assert_eq!(
            empty.handle_key(KeyAction::Up, &[]),
            PaletteAction::Continue
        );
        assert_eq!(
            empty.handle_key(KeyAction::Down, &[]),
            PaletteAction::Continue
        );
        assert_eq!(
            empty.handle_key(KeyAction::Confirm, &[]),
            PaletteAction::Continue
        );
        assert_eq!(
            empty.handle_key(KeyAction::Cancel, &[]),
            PaletteAction::Cancelled
        );

        let mut unmatched = PaletteState::new();
        for character in "zzzz".chars() {
            let _ = unmatched.handle_key(KeyAction::Char(character), &commands);
        }
        assert_eq!(
            unmatched.handle_key(KeyAction::Confirm, &commands),
            PaletteAction::Continue
        );
        assert_eq!(
            unmatched.handle_key(KeyAction::Cancel, &commands),
            PaletteAction::Cancelled
        );

        let mut clamped = PaletteState::with_selected(99);
        assert_eq!(
            clamped.handle_key(KeyAction::Confirm, &commands[..2]),
            PaletteAction::Selected(1)
        );
    }
}
