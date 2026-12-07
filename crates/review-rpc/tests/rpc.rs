//! Agent RPC flow, Unix domain socket server, and worktree watcher integration tests.

mod common;
#[path = "rpc/support.rs"]
mod support;

use std::os::unix::net::UnixStream;
use std::thread;
use std::time::Duration;

use review_rpc::ServeOptions;
use serde_json::json;

use support::{
    LiveServer, build_request_with_params, connect_socket, create_temp_socket_path,
    default_options, forge, request, response, run_script, socket_call, spawn_live_server,
    workspace_with_disk,
};

#[test]
fn socket_agent_reply_pushes_threads_changed_to_stdio_and_refuses_github_threads() {
    let socket_path = create_temp_socket_path("ava-review-rpc");
    let (session, _) = workspace_with_disk(&forge());
    let options = ServeOptions {
        socket_path: Some(socket_path.0.clone()),
        ..default_options()
    };
    let server = spawn_live_server(session, options);
    server.send_line(&request(1, "sync"));
    server.recv_until_id(1);
    let local_comment = r#"{"anchor":{"file":"src/a.rs","kind":"line","side":"RIGHT","start":1,"end":1},"body":"Check","origin":"local"}"#;
    server.send_line(&build_request_with_params(2, "comment", local_comment));
    assert_eq!(
        server.recv_until_id(2).last().unwrap()["result"]["thread"]["id"],
        "loc-1"
    );

    let mut stream = connect_socket(&socket_path.0);
    assert_socket_refusals(&mut stream);
    assert_socket_allowed_calls(&mut stream, &server);

    server.send_line(&request(3, "shutdown"));
    server.recv_until_id(3);
    server.handle.join().unwrap().unwrap();
    assert!(!socket_path.0.exists(), "socket should be unlinked on exit");
}

fn assert_socket_refusals(stream: &mut UnixStream) {
    let github_error = socket_call(
        stream,
        &build_request_with_params(10, "agentReply", r#"{"threadId":"T1","body":"nope"}"#),
    );
    assert_eq!(github_error["error"]["code"], -32000);
    assert!(
        github_error["error"]["message"]
            .as_str()
            .unwrap()
            .contains("GitHub thread")
    );
    for (index, method) in [
        "initialize",
        "shutdown",
        "submitReview",
        "comment",
        "promoteThread",
        "sync",
        "setViewed",
    ]
    .iter()
    .enumerate()
    {
        let response = socket_call(stream, &request(20 + index as u64, method));
        assert_eq!(response["error"]["code"], -32600, "method {method}");
    }
}

fn assert_socket_allowed_calls(stream: &mut UnixStream, server: &LiveServer) {
    let snapshot_reply = socket_call(stream, &request(11, "snapshot"));
    assert_eq!(snapshot_reply["result"]["pr"]["number"], 7);

    let threads_reply = socket_call(stream, &request(14, "threads"));
    assert_ne!(
        threads_reply["result"]["threads"].as_array().unwrap().len(),
        0
    );

    let reply_response = socket_call(
        stream,
        &build_request_with_params(12, "agentReply", r#"{"threadId":"loc-1","body":"Fixed"}"#),
    );
    assert_eq!(
        reply_response["result"]["thread"]["agent"]["state"],
        "answered"
    );
    let pushed = server.recv_json();
    assert_eq!(pushed["method"], "event");
    assert_eq!(pushed["params"]["type"], "threadsChanged");
    assert_eq!(pushed["params"]["view"]["localUnsentCount"], 0);
    let agent_replied = server.recv_json();
    assert_eq!(agent_replied["method"], "event");
    assert_eq!(agent_replied["params"]["type"], "agentReplied");
    assert_eq!(agent_replied["params"]["threadId"], "loc-1");

    let prepass_body = r#"{"findings":[{"anchor":{"file":"src/a.rs","kind":"line","side":"RIGHT","start":1,"end":1},"body":"[low] nit"}]}"#;
    let prepass_reply = socket_call(
        stream,
        &build_request_with_params(13, "prepassWrite", prepass_body),
    );
    assert_eq!(prepass_reply["result"]["threads"][0]["id"], "loc-3");
    assert_eq!(server.recv_json()["params"]["type"], "threadsChanged");
    let prepass_event = server.recv_json();
    assert_eq!(prepass_event["params"]["type"], "agentPrepassWritten");
    assert_eq!(prepass_event["params"]["count"], 1);
}

const LOCAL_COMMENT_PARAMS: &str = r#"{"anchor":{"file":"src/a.rs","kind":"line","side":"RIGHT","start":1,"end":1},"body":"Fix","origin":"local"}"#;

#[test]
fn prepare_and_confirm_send_record_round_and_clear_local_unsent_count() {
    let confirm = r#"{"round":1,"kind":"send","threadIds":["loc-2"],"prompt":"Reply to loc-2"}"#;
    let anchors = r#"{"path":"src/a.rs","updates":[{"threadId":"loc-2","start":1,"end":1}]}"#;
    let input = request(1, "sync")
        + &build_request_with_params(2, "prepareAgentLaunch", r#"{"agent":"codex"}"#)
        + &build_request_with_params(3, "comment", LOCAL_COMMENT_PARAMS)
        + &build_request_with_params(4, "prepareSend", r#"{"agent":"claude"}"#)
        + &build_request_with_params(5, "confirmSend", confirm)
        + &build_request_with_params(6, "updateLocalAnchors", anchors);
    let written = run_script(&input, &forge());

    assert_eq!(response(&written, 2)["result"]["kind"], "codex");
    assert_eq!(response(&written, 3)["result"]["thread"]["id"], "loc-2");
    assert_eq!(response(&written, 4)["result"]["round"], 1);
    assert_eq!(
        response(&written, 4)["result"]["threadIds"],
        json!(["loc-2"])
    );
    assert_eq!(response(&written, 5)["result"]["round"]["round"], 1);
    assert_eq!(
        response(&written, 5)["result"]["view"]["localUnsentCount"],
        0
    );
    assert_eq!(response(&written, 6)["result"]["localUnsentCount"], 0);
}

#[test]
fn prepare_and_write_prepass_creates_local_threads() {
    let prepass = r#"{"findings":[{"anchor":{"file":"src/a.rs","kind":"line","side":"RIGHT","start":1,"end":1},"body":"[high] bug"}]}"#;
    let input = request(1, "sync")
        + &build_request_with_params(2, "preparePrepass", r#"{"agent":"claude"}"#)
        + &build_request_with_params(3, "prepassWrite", prepass);
    let written = run_script(&input, &forge());

    assert_eq!(response(&written, 2)["result"]["kind"], "prepass");
    assert_eq!(response(&written, 3)["result"]["threads"][0]["id"], "loc-1");
}

#[test]
fn promote_thread_publishes_local_thread_as_github_origin() {
    let promote = r#"{"threadId":"loc-1","body":"Promoted finding"}"#;
    let input = request(1, "sync")
        + &build_request_with_params(2, "comment", LOCAL_COMMENT_PARAMS)
        + &build_request_with_params(3, "promoteThread", promote);
    let written = run_script(&input, &forge());

    assert_eq!(response(&written, 2)["result"]["thread"]["id"], "loc-1");
    assert_eq!(
        response(&written, 3)["result"]["thread"]["origin"],
        "github"
    );
}

#[test]
fn worktree_watcher_pushes_files_changed_event_when_disk_changes() {
    let (session, workspace) = workspace_with_disk(&forge());
    session.lock().unwrap().sync().unwrap();
    let options = ServeOptions {
        watch_every: Some(Duration::from_millis(25)),
        protocol_every: None,
        ..default_options()
    };
    let server = spawn_live_server(session, options);
    server.send_line(&request(1, "snapshot"));
    server.recv_until_id(1);

    workspace.write_disk("src/a.rs", b"fn a() { 2 }\nlet keep = true;\n");
    let pushed = server.recv_json();
    assert_eq!(pushed["method"], "event");
    assert_eq!(pushed["params"]["type"], "filesChanged");
    assert_eq!(pushed["params"]["paths"], json!(["src/a.rs"]));

    server.send_line(&request(2, "shutdown"));
    server.recv_until_id(2);
    server.handle.join().unwrap().unwrap();
}

fn assert_watch_tick_does_not_retry_queued_ops(retry_every: Option<Duration>) {
    let fake_forge = forge();
    let (session, workspace) = workspace_with_disk(&fake_forge);
    {
        let mut guard = session.lock().unwrap();
        guard.sync().unwrap();
        fake_forge.fail_writes_with(Some("offline"));
        guard.set_viewed("src/a.rs", false).unwrap();
    }
    fake_forge.fail_writes_with(None);
    let options = ServeOptions {
        poll_every: Some(Duration::from_secs(10)),
        retry_every,
        watch_every: Some(Duration::from_millis(25)),
        protocol_every: None,
        ..default_options()
    };
    let server = spawn_live_server(session, options);
    server.send_line(&request(1, "snapshot"));
    server.recv_until_id(1);

    workspace.write_disk("src/a.rs", b"fn a() { 3 }\n");
    assert_eq!(server.recv_json()["params"]["type"], "filesChanged");
    assert_eq!(fake_forge.viewed_calls(), Vec::new());

    server.send_line(&request(2, "shutdown"));
    server.recv_until_id(2);
    server.handle.join().unwrap().unwrap();
}

#[test]
fn watch_ticks_do_not_retry_queued_ops_when_retry_every_is_none() {
    assert_watch_tick_does_not_retry_queued_ops(None);
}

#[test]
fn watch_ticks_do_not_retry_queued_ops_when_retry_every_is_long() {
    assert_watch_tick_does_not_retry_queued_ops(Some(Duration::from_secs(60)));
}

#[test]
fn zero_intervals_disable_background_ticker_and_serve_cleanly() {
    let fake_forge = forge();
    let (session, workspace) = workspace_with_disk(&fake_forge);
    let options = ServeOptions {
        poll_every: Some(Duration::ZERO),
        retry_every: Some(Duration::ZERO),
        watch_every: Some(Duration::ZERO),
        protocol_every: None,
        ..default_options()
    };
    let server = spawn_live_server(session, options);
    workspace.write_disk("src/a.rs", b"fn a() { 99 }\n");
    thread::sleep(Duration::from_millis(25));

    server.send_line(&request(1, "snapshot"));
    let snapshot_messages = server.recv_until_id(1);
    server.send_line(&request(2, "shutdown"));
    let shutdown_messages = server.recv_until_id(2);
    server.handle.join().unwrap().unwrap();

    assert_eq!(fake_forge.fetches(), 0);
    assert_eq!(snapshot_messages.len(), 1);
    assert_eq!(shutdown_messages.len(), 1);
}

#[test]
fn prepare_agent_launch_fresh_returns_distinct_non_resume_id_and_rejects_non_bool() {
    let input = build_request_with_params(1, "prepareAgentLaunch", r#"{"agent":"claude"}"#)
        + &build_request_with_params(
            2,
            "prepareAgentLaunch",
            r#"{"agent":"claude","fresh":true}"#,
        )
        + &build_request_with_params(
            3,
            "prepareAgentLaunch",
            r#"{"agent":"claude","fresh":false}"#,
        )
        + &build_request_with_params(
            4,
            "prepareAgentLaunch",
            r#"{"agent":"claude","fresh":"yes"}"#,
        )
        + &request(5, "shutdown");
    let written = run_script(&input, &forge());

    let primary = &response(&written, 1)["result"];
    let fresh = &response(&written, 2)["result"];
    let resumed = &response(&written, 3)["result"];
    let invalid = &response(&written, 4)["error"];

    assert_eq!(primary["isResume"], false);
    assert_eq!(fresh["isResume"], false);
    assert_ne!(fresh["sessionId"], primary["sessionId"]);
    assert_eq!(resumed["isResume"], true);
    assert_eq!(resumed["sessionId"], primary["sessionId"]);
    assert_eq!(invalid["code"], -32602);
}
