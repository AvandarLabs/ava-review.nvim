use serde::{Deserialize, Serialize};

/// A pull request under review, as the forge reports it. The session saves it
/// and puts it in every view, so a frontend can title its panel and an adapter
/// can address the pull request on the forge again.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PullRequest {
    /// The repository owner, e.g. `octo`.
    pub owner: String,
    /// The repository name, e.g. `widgets`.
    pub repo: String,
    /// The pull request number within its repository.
    pub number: u64,
    /// The title, as the author wrote it.
    pub title: String,
    /// The pull request's Markdown description body. Empty when omitted or not
    /// present in state saved by an older build.
    #[serde(default)]
    pub body: String,
    /// The pull request's web page.
    pub url: String,
    /// The forge's own id for the pull request (GitHub's GraphQL node id).
    pub node_id: String,
    /// The author's login.
    pub author: String,
    /// The branch being merged, e.g. `fix/widget`.
    pub head_ref: String,
    /// The head commit new comments are anchored to.
    pub head_sha: String,
    /// The branch it merges into, e.g. `main`.
    pub base_ref: String,
    /// The base branch's commit the pull request is compared against, for
    /// finding where its changes start. Empty when unknown, as in state an
    /// older build saved.
    #[serde(default)]
    pub base_sha: String,
    /// Whether the pull request's head branch lives in a fork repository.
    #[serde(default)]
    pub is_cross_repository: bool,
}

/// Compact metadata for one open pull request, used by interactive pickers.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PullRequestSummary {
    /// The pull request number within its repository.
    pub number: u64,
    /// The title, as the author wrote it.
    pub title: String,
    /// The author's login (or `"ghost"` when the account was deleted).
    pub author: String,
    /// The head branch name, e.g. `feat/oauth`.
    pub head_ref: String,
    /// Whether the pull request is marked as a draft.
    pub is_draft: bool,
    /// ISO-8601 timestamp of the latest pull request update.
    pub updated_at: String,
}

/// Whether the reviewer has viewed a file, as the forge tracks it. The file
/// list marks each file with it, and the session counts the viewed files.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum ViewedState {
    /// Marked viewed, and unchanged since.
    Viewed,
    /// Not marked viewed.
    Unviewed,
    /// Viewed once, but the file changed since.
    Dismissed,
}

impl ViewedState {
    /// Converts a shared protocol viewed mark to its wire state.
    #[must_use]
    pub const fn from_protocol(
        state: review_protocol::documents::viewed::ViewedStateValue,
    ) -> Self {
        use review_protocol::documents::viewed::ViewedStateValue;
        match state {
            ViewedStateValue::Viewed => Self::Viewed,
            ViewedStateValue::Unviewed => Self::Unviewed,
            ViewedStateValue::Dismissed => Self::Dismissed,
        }
    }

    /// Converts the wire state to a shared protocol viewed mark.
    #[must_use]
    pub const fn to_protocol(self) -> review_protocol::documents::viewed::ViewedStateValue {
        use review_protocol::documents::viewed::ViewedStateValue;
        match self {
            Self::Viewed => ViewedStateValue::Viewed,
            Self::Unviewed => ViewedStateValue::Unviewed,
            Self::Dismissed => ViewedStateValue::Dismissed,
        }
    }

    /// Parses GitHub's `FileViewedState` spelling, for adapters that read it
    /// from the forge. `None` for any other spelling.
    #[must_use]
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "VIEWED" => Some(Self::Viewed),
            "UNVIEWED" => Some(Self::Unviewed),
            "DISMISSED" => Some(Self::Dismissed),
            _ => None,
        }
    }
}

/// How a pull request or local worktree changed a file relative to its base.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum FileChangeKind {
    /// A new file not present at the base.
    Added,
    /// An existing file whose contents or mode changed.
    #[default]
    Modified,
    /// A file removed relative to the base.
    Deleted,
    /// A file moved or renamed from another path.
    Renamed,
}

impl FileChangeKind {
    /// Parses GitHub GraphQL's `PatchStatus` spelling into [`FileChangeKind`],
    /// defaulting unknown or generic statuses to [`FileChangeKind::Modified`].
    #[must_use]
    pub fn parse_github_change_type(value: &str) -> Self {
        match value {
            "ADDED" | "COPIED" => Self::Added,
            "DELETED" => Self::Deleted,
            "RENAMED" => Self::Renamed,
            _ => Self::Modified,
        }
    }
}

/// One file the pull request changes, as the forge reports it. The session
/// saves the list and turns it into the file rows a frontend draws.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChangedFile {
    /// The file's path from the repository root.
    pub path: String,
    /// Lines the pull request adds to the file.
    pub additions: u64,
    /// Lines the pull request removes from the file.
    pub deletions: u64,
    /// Whether the reviewer has viewed the file.
    pub viewed: ViewedState,
    /// How this file changed relative to the base.
    #[serde(default)]
    pub status: FileChangeKind,
    /// Previous repository-relative path when `status` is [`FileChangeKind::Renamed`].
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub previous_path: Option<String>,
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pr() -> PullRequest {
        PullRequest {
            owner: "octo".into(),
            repo: "widgets".into(),
            number: 7,
            title: "Fix the widget".into(),
            body: String::new(),
            url: "https://github.com/octo/widgets/pull/7".into(),
            node_id: "PR_7".into(),
            author: "alice".into(),
            head_ref: "fix/widget".into(),
            head_sha: "abc123".into(),
            base_ref: "main".into(),
            base_sha: "base000".into(),
            is_cross_repository: false,
        }
    }

    #[test]
    fn viewed_state_parse_maps_uppercase_github_spellings_and_returns_none_for_lowercase() {
        assert_eq!(ViewedState::parse("VIEWED"), Some(ViewedState::Viewed));
        assert_eq!(ViewedState::parse("UNVIEWED"), Some(ViewedState::Unviewed));
        assert_eq!(
            ViewedState::parse("DISMISSED"),
            Some(ViewedState::Dismissed)
        );
        assert_eq!(ViewedState::parse("viewed"), None);
    }

    #[test]
    fn viewed_state_serializes_as_github_spells_it() {
        assert_eq!(
            serde_json::to_string(&ViewedState::Dismissed).unwrap(),
            "\"DISMISSED\""
        );
    }

    #[test]
    fn pull_request_uses_camel_case_keys_and_defaults_cross_repository() {
        let json = serde_json::to_value(pr()).unwrap();
        assert_eq!(json["nodeId"], "PR_7");
        assert_eq!(json["headSha"], "abc123");
        assert_eq!(json["headRef"], "fix/widget");
        assert_eq!(json["baseRef"], "main");
        assert_eq!(json["baseSha"], "base000");
        assert_eq!(json["isCrossRepository"], false);

        let mut without_flag = json;
        without_flag
            .as_object_mut()
            .unwrap()
            .remove("isCrossRepository");
        let decoded: PullRequest = serde_json::from_value(without_flag).unwrap();
        assert!(!decoded.is_cross_repository);
    }

    #[test]
    fn pull_request_serializes_body_and_defaults_when_omitted() {
        let mut with_body = pr();
        with_body.body = "Fixes #1\n\nAdds test coverage.".into();
        let mut json = serde_json::to_value(&with_body).unwrap();
        assert_eq!(json["body"], "Fixes #1\n\nAdds test coverage.");

        json.as_object_mut().unwrap().remove("body");
        let decoded: PullRequest = serde_json::from_value(json).unwrap();
        assert_eq!(decoded.body, "");
    }

    #[test]
    fn pull_request_summary_serializes_with_camel_case_keys() {
        let summary = PullRequestSummary {
            number: 42,
            title: "Add OAuth flow".into(),
            author: "alice".into(),
            head_ref: "feat/oauth".into(),
            is_draft: true,
            updated_at: "2026-11-23T15:00:00Z".into(),
        };
        let json = serde_json::to_value(&summary).unwrap();
        assert_eq!(json["number"], 42);
        assert_eq!(json["title"], "Add OAuth flow");
        assert_eq!(json["author"], "alice");
        assert_eq!(json["headRef"], "feat/oauth");
        assert_eq!(json["isDraft"], true);
        assert_eq!(json["updatedAt"], "2026-11-23T15:00:00Z");
        let decoded: PullRequestSummary = serde_json::from_value(json).unwrap();
        assert_eq!(decoded, summary);
    }

    #[test]
    fn file_change_kind_maps_github_change_types_and_defaults_unknown_to_modified() {
        assert_eq!(
            FileChangeKind::parse_github_change_type("ADDED"),
            FileChangeKind::Added
        );
        assert_eq!(
            FileChangeKind::parse_github_change_type("COPIED"),
            FileChangeKind::Added
        );
        assert_eq!(
            FileChangeKind::parse_github_change_type("DELETED"),
            FileChangeKind::Deleted
        );
        assert_eq!(
            FileChangeKind::parse_github_change_type("RENAMED"),
            FileChangeKind::Renamed
        );
        assert_eq!(
            FileChangeKind::parse_github_change_type("MODIFIED"),
            FileChangeKind::Modified
        );
        assert_eq!(
            FileChangeKind::parse_github_change_type("CHANGED"),
            FileChangeKind::Modified
        );
        assert_eq!(FileChangeKind::default(), FileChangeKind::Modified);
    }

    #[test]
    fn file_change_kind_serializes_in_lowercase() {
        assert_eq!(
            serde_json::to_string(&FileChangeKind::Deleted).unwrap(),
            "\"deleted\""
        );
        assert_eq!(
            serde_json::to_string(&FileChangeKind::Renamed).unwrap(),
            "\"renamed\""
        );
    }
}
