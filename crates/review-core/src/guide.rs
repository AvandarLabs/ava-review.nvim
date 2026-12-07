//! The agent contract printed by `ava-review guide`.

/// Returns the interactive agent contract printed by `ava-review guide`.
#[must_use]
pub const fn build_agent_guide() -> &'static str {
    r#"# ava-review Agent Contract

## Review the current comparison

Use `ava-review state-path` to locate the shared review. Agent terminals also
provide `AVA_REVIEW_DIR` and `AVA_REVIEW_COMPARISON`. Pass the checkout as
`--repo <worktree>` and the exact label as `--comparison <scope>` when
invoking a skill.

| Action | Claude Code | Codex |
| --- | --- | --- |
| Send selected threads | `/review-respond` | `$review-respond` |
| Critique the current checkout | `/review-critique` | `$review-critique` |
| Prepare review artifacts | `/review-prep` | `$review-prep` |

For **Question** threads, answer with concrete file or symbol references.
For **Change Request** threads, make the focused edit and run the relevant
checks. Respond only to the thread IDs the reviewer supplied. Give concise
outcomes, such as `Done. (abc1234)` after a focused commit.

| Comparison | Default Git policy |
| --- | --- |
| Base ref, such as `origin/main` | Create one focused local git commit after checks |
| `.` or `working` | Leave edits unstaged |
| `staged` | Run `git add` for the round's files and leave the work uncommitted |

Follow explicit reviewer instructions on local edits and commits. Never push.
Never merge. Never touch GitHub.

## Compatibility commands

If the shared skills are unavailable, use the existing local-only commands:

```sh
ava-review reply <thread-id> --body "<reply>"
ava-review prepass-write <<'EOF'
[
  {
    "anchor": {"file": "src/example.rs", "kind": "line", "side": "RIGHT", "start": 10, "end": 10},
    "category": "finding",
    "severity": "high",
    "body": "Describe the concrete failure and its impact."
  }
]
EOF
```

Use an empty array when there are no verified findings. The compatibility
commands use the live socket when available and the locked shared files
otherwise. Use `--comparison <scope>` to select an offline review explicitly.
"#
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn guide_states_classification_reply_commit_prepass_and_github_prohibition() {
        let guide = build_agent_guide();
        assert!(guide.contains("**Question**"), "{guide}");
        assert!(guide.contains("**Change Request**"), "{guide}");
        assert!(guide.contains("local git commit"), "{guide}");
        assert!(
            guide.contains("ava-review reply <thread-id> --body"),
            "{guide}"
        );
        assert!(guide.contains("Done."), "{guide}");
        assert!(guide.contains("Never push"), "{guide}");
        assert!(guide.contains("Never touch GitHub"), "{guide}");
        assert!(guide.contains("ava-review prepass-write"), "{guide}");
    }

    #[test]
    fn guide_contains_no_em_dashes() {
        assert!(
            !build_agent_guide().contains('\u{2014}'),
            "guide must not contain em dashes"
        );
    }
}
