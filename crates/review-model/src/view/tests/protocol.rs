//! Protocol 15 view and event serialization.

use super::*;

#[test]
fn the_protocol_view_serializes_with_the_v15_shape() {
    let view = ProtocolView {
        identity: Some(IdentityView {
            review_dir: "/s/ava-review/octo/widgets/feat-x-1/dot".into(),
            pdf_name: "walkthrough.pdf".into(),
            repo_key: "octo/widgets".into(),
            branch_key: "feat-x-1".into(),
            scope_key: "dot".into(),
            branch: "feat/x".into(),
            comparison: ".".into(),
            scope_kind: ScopeKind::Dot,
        }),
        is_paused: true,
        drift: Some(DriftView {
            kind: DriftKind::DetachedHead,
            pinned: "feat/x".into(),
            observed: "detached-0123456789ab".into(),
        }),
        warnings: vec![ProtocolWarning {
            file: Some("viewed.json".into()),
            message: "corrupt".into(),
        }],
    };
    let json = serde_json::to_value(&view).unwrap();
    assert_eq!(json["identity"]["scopeKind"], "dot");
    assert_eq!(json["isPaused"], true);
    assert_eq!(json["drift"]["kind"], "detachedHead");
    assert_eq!(json["warnings"][0]["file"], "viewed.json");
}

#[test]
fn legacy_messages_default_to_no_author_role() {
    let message: Message = serde_json::from_str(
        r#"{"id":"loc-m-1","author":"a","body":"b","created":"1","updated":"1"}"#,
    )
    .unwrap();
    assert_eq!(message.author_role, None);
}

#[test]
fn protocol_state_changes_have_their_own_event_type() {
    let event = serde_json::to_value(Event::ProtocolStateChanged {
        view: Box::new(create_sample_view()),
    })
    .unwrap();
    assert_eq!(event["type"], "protocolStateChanged");
}

#[test]
fn prep_dispatch_rounds_serialize_as_prep() {
    assert_eq!(serde_json::to_value(AgentRoundKind::Prep).unwrap(), "prep");
}
