use super::*;
use crate::{
    ArtifactStatus, ArtifactView, CompanionArtifacts, CompanionKind, CompanionView, GuideFileView,
    GuideGroupView, GuideProgress, GuideView,
};

fn create_artifact(kind: CompanionKind, status: ArtifactStatus) -> ArtifactView {
    ArtifactView {
        kind,
        path: "path".into(),
        status,
        message: None,
        size_bytes: None,
        modified_at: None,
    }
}

#[test]
fn companion_view_serializes_statuses_and_omits_absent_fields() {
    let mut summary = create_artifact(CompanionKind::Summary, ArtifactStatus::Ready);
    summary.size_bytes = Some(12);
    let view = CompanionView {
        review_dir: "review".into(),
        has_any: true,
        guide: None,
        artifacts: CompanionArtifacts {
            guide_json: create_artifact(CompanionKind::GuideJson, ArtifactStatus::Invalid),
            guide_markdown: create_artifact(CompanionKind::GuideMarkdown, ArtifactStatus::Missing),
            summary,
            test_plan: create_artifact(CompanionKind::TestPlan, ArtifactStatus::Missing),
            walkthrough: create_artifact(CompanionKind::Walkthrough, ArtifactStatus::Missing),
            walkthrough_pdf: create_artifact(
                CompanionKind::WalkthroughPdf,
                ArtifactStatus::Missing,
            ),
        },
    };
    let json = serde_json::to_value(&view).unwrap();
    assert_eq!(json["hasAny"], true);
    assert_eq!(json["artifacts"]["guideJson"]["status"], "invalid");
    assert_eq!(json["artifacts"]["summary"]["sizeBytes"], 12);
    assert!(json["artifacts"]["testPlan"].get("sizeBytes").is_none());
    assert_eq!(
        json["artifacts"]["walkthroughPdf"]["kind"],
        "walkthroughPdf"
    );
    assert!(json.get("guide").is_none());
    assert_eq!(
        view.artifacts.get(CompanionKind::Summary),
        &view.artifacts.summary
    );
}

#[test]
fn guide_view_keeps_null_tickets_and_progress() {
    let guide = GuideView {
        comparison: ".".into(),
        generated_at: "now".into(),
        groups: vec![GuideGroupView {
            n: 1,
            kind: "change".into(),
            ticket: None,
            name: "group".into(),
            orient: "orient".into(),
            is_generated: true,
            viewed_count: 1,
            reviewable_count: 2,
            files: vec![GuideFileView {
                path: "a".into(),
                tag: "modified".into(),
                is_changed: true,
                open_local_threads: 1,
                open_pr_threads: 2,
            }],
        }],
        not_in_guide: vec![],
        no_longer_changed: 3,
        progress: GuideProgress {
            viewed: 1,
            total: 2,
        },
    };
    let json = serde_json::to_value(guide).unwrap();
    assert!(json["groups"][0]["ticket"].is_null());
    assert_eq!(json["groups"][0]["isGenerated"], true);
    assert_eq!(json["groups"][0]["files"][0]["openPrThreads"], 2);
    assert_eq!(
        json["progress"],
        serde_json::json!({"viewed": 1, "total": 2})
    );
    assert_eq!(json["noLongerChanged"], 3);
}

#[test]
fn companion_changed_event_carries_kinds_and_view() {
    let json = serde_json::to_value(Event::CompanionChanged {
        kinds: vec![CompanionKind::GuideJson, CompanionKind::WalkthroughPdf],
        view: Box::new(create_sample_view()),
    })
    .unwrap();
    assert_eq!(json["type"], "companionChanged");
    assert_eq!(
        json["kinds"],
        serde_json::json!(["guideJson", "walkthroughPdf"])
    );
    assert!(json["view"].get("companion").is_none());
}

#[test]
fn identity_view_reports_the_pdf_name() {
    use review_protocol::identity::ReviewIdentity;
    let identity = ReviewIdentity {
        state_root: "/state".into(),
        repo_key: "repo".into(),
        branch_key: "branch".into(),
        scope_key: "dot".into(),
        scope_slug: "dot".into(),
        pdf_name: "branch--dot-walkthrough.pdf".into(),
        branch: "branch".into(),
        comparison: ".".into(),
        scope_kind: ScopeKind::Dot,
        repo_root: "/repo".into(),
        review_dir: "/state/review".into(),
    };
    let json = serde_json::to_value(IdentityView::from(&identity)).unwrap();
    assert_eq!(json["pdfName"], identity.pdf_name);
}
