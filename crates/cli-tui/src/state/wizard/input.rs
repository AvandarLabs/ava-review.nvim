//! Menu and text input handling for [`WizardState`].

use crate::schema::{CommandSpec, StepKind, StepSpec};
use crate::state::KeyAction;
use crate::state::text_edit::{LineEditOutcome, apply_line_edit};

use super::{WizardOutcome, WizardState};

impl WizardState {
    pub(super) fn handle_menu_key(
        &mut self,
        command: &CommandSpec,
        step: &StepSpec,
        action: KeyAction,
    ) -> WizardOutcome {
        let option_count = self.loaded_options.len();
        match action {
            KeyAction::Up if option_count > 0 => {
                self.selected_option_index =
                    (self.selected_option_index + option_count - 1) % option_count;
                WizardOutcome::Continue
            }
            KeyAction::Down if option_count > 0 => {
                self.selected_option_index = (self.selected_option_index + 1) % option_count;
                WizardOutcome::Continue
            }
            KeyAction::First if option_count > 0 => {
                self.selected_option_index = 0;
                WizardOutcome::Continue
            }
            KeyAction::Last if option_count > 0 => {
                self.selected_option_index = option_count - 1;
                WizardOutcome::Continue
            }
            KeyAction::Back => self.step_back(command, step),
            KeyAction::Confirm => self.confirm_menu_option(command, step),
            _ => WizardOutcome::Continue,
        }
    }

    fn confirm_menu_option(&mut self, command: &CommandSpec, step: &StepSpec) -> WizardOutcome {
        let Some(selected_option) = self.loaded_options.get(self.selected_option_index) else {
            if self.validation_error.is_none() {
                self.validation_error = Some("No option selected.".to_owned());
            }
            return WizardOutcome::Continue;
        };
        let candidate_value = selected_option.value.clone();
        self.commit_step_answer(command, step, candidate_value)
    }

    pub(super) fn handle_text_key(
        &mut self,
        command: &CommandSpec,
        step: &StepSpec,
        action: KeyAction,
    ) -> WizardOutcome {
        match action {
            KeyAction::Back => self.step_back(command, step),
            KeyAction::Confirm => {
                let candidate_value = self.input_text.clone();
                self.commit_step_answer(command, step, candidate_value)
            }
            _ => {
                self.apply_text_edit(action);
                WizardOutcome::Continue
            }
        }
    }

    fn apply_text_edit(&mut self, action: KeyAction) {
        if matches!(
            apply_line_edit(&mut self.input_text, &mut self.cursor_char_index, action),
            LineEditOutcome::TextChanged
        ) {
            self.validation_error = None;
        }
    }

    pub(super) fn save_current_draft(&mut self, step: &StepSpec) {
        match &step.kind {
            StepKind::Text { .. } => {
                self.answers
                    .insert(step.id.clone(), self.input_text.clone());
            }
            StepKind::Select(_) | StepKind::DynamicSelect(_) | StepKind::Toggle { .. } => {
                if let Some(selected_option) = self.loaded_options.get(self.selected_option_index) {
                    self.answers
                        .insert(step.id.clone(), selected_option.value.clone());
                }
            }
        }
    }
}
