//! End-to-end process tests for `ava-review` agent CLI subcommands.

#[path = "agent_cli/prepass.rs"]
mod prepass;
#[path = "agent_cli/support.rs"]
mod support;

use std::time::Duration;

use review_core::fakes::github_thread;
use review_core::ports::{ReviewStore, StoreSnapshot};
use review_store_fs::FsStore;
use serde_json::{Value, json};

use support::{
    TestEnvironment, assert_success, init_git_worktree, sample_findings_json,
    shutdown_socket_daemon, spawn_socket_daemon,
};

#[test]
fn guide_prints_the_agent_contract_to_stdout() {
    let environment = TestEnvironment::create();
    let output = environment.run(&["guide"], None, &[]);
    assert_success(&output, "guide");
    let stdout = String::from_utf8_lossy(&output.stdout);
    assert!(
        stdout.contains("ava-review reply <thread-id> --body"),
        "{stdout}"
    );
    assert!(stdout.contains("Never push"), "{stdout}");
    assert_eq!(output.stderr, b"");
}

#[test]
fn offline_prepass_write_and_reply_persist_local_threads_returned_by_threads_local() {
    let environment = TestEnvironment::create();
    let private_dir = environment.pr_state_directory("octo", "widgets", 7);
    let prepass = environment.run(
        &["prepass-write", "--pr", "7", "--repo", "octo/widgets"],
        Some(&sample_findings_json()),
        &[],
    );
    assert_success(&prepass, "prepass-write");
    let created: Value = serde_json::from_slice(&prepass.stdout).expect("prepass JSON");
    let first_id = created["threads"][0]["id"]
        .as_str()
        .expect("first thread ID");
    assert!(first_id.starts_with("thr-"));
    assert_ne!(created["threads"][1]["id"], first_id);
    assert!(private_dir.parent().unwrap().join("threads.json").is_file());

    let reply_args = [
        "reply",
        first_id,
        "--body",
        "Addressed in 1234567.",
        "--pr",
        "7",
        "--repo",
        "octo/widgets",
    ];
    assert_success(&environment.run(&reply_args, None, &[]), "reply");

    let list_args = ["threads", "--pr", "7", "--repo", "octo/widgets", "--local"];
    let listed = environment.run(&list_args, None, &[]);
    assert_success(&listed, "threads");
    let parsed: Value = serde_json::from_slice(&listed.stdout).expect("threads JSON");
    let threads = parsed["threads"].as_array().expect("threads array");
    assert_eq!(threads.len(), 2);
    assert_eq!(threads[0]["id"], first_id);
    assert_eq!(
        threads[0]["messages"].as_array().expect("messages").len(),
        2
    );
    assert_eq!(threads[0]["agent"], json!({ "state": "answered" }));
}

#[test]
fn offline_reply_refuses_github_and_aliased_thread_ids() {
    let environment = TestEnvironment::create();
    let store = FsStore::new(environment.pr_state_directory("octo", "widgets", 7));
    let mut snapshot = StoreSnapshot::default();
    snapshot
        .registry
        .threads
        .push(github_thread("THREAD_FROM_GH", "src/a.rs"));
    snapshot
        .registry
        .id_map
        .insert("alias-gh".into(), "THREAD_FROM_GH".into());
    store.save(&snapshot).expect("save seeded github thread");

    for bad_id in [
        "PRRT_abc",
        "IC_123",
        "PRRC_456",
        "tmp-7",
        "THREAD_FROM_GH",
        "alias-gh",
    ] {
        let args = [
            "reply",
            bad_id,
            "--body",
            "no",
            "--pr",
            "7",
            "--repo",
            "octo/widgets",
        ];
        let refused = environment.run(&args, None, &[]);
        assert!(!refused.status.success(), "{bad_id} should fail");
        let stderr = String::from_utf8_lossy(&refused.stderr);
        assert!(stderr.contains("GitHub thread"), "{bad_id}: {stderr}");
    }
}

#[test]
fn live_socket_threads_and_reply_route_through_daemon_via_ava_review_socket_env() {
    let environment = TestEnvironment::create();
    let socket_path = environment.root.path().join("s.sock");
    let socket_text = socket_path.to_str().expect("utf8 path");
    let (stdin_sender, stdout_receiver, handle) = spawn_socket_daemon(&socket_path);
    let socket_environment = &[("AVA_REVIEW_SOCKET", socket_text)];

    let all_output = environment.run(&["threads"], None, socket_environment);
    assert_success(&all_output, "socket threads all");
    let all_json: Value = serde_json::from_slice(&all_output.stdout).expect("all threads JSON");
    assert_eq!(all_json["threads"].as_array().expect("threads").len(), 2);

    let local_output = environment.run(&["threads", "--local"], None, socket_environment);
    assert_success(&local_output, "socket threads --local");
    let listed: Value = serde_json::from_slice(&local_output.stdout).expect("local threads JSON");
    assert_eq!(listed["threads"].as_array().expect("threads").len(), 1);
    assert_eq!(listed["threads"][0]["id"], "loc-1");

    let refused = environment.run(&["reply", "T1", "--body", "nope"], None, socket_environment);
    assert!(!refused.status.success());
    assert!(String::from_utf8_lossy(&refused.stderr).contains("GitHub thread"));

    let reply_output = environment.run(
        &["reply", "loc-1", "--body", "Via socket"],
        None,
        socket_environment,
    );
    assert_success(&reply_output, "socket reply");
    let reply_json: Value = serde_json::from_slice(&reply_output.stdout).expect("reply JSON");
    assert_eq!(
        reply_json["thread"]["messages"]
            .as_array()
            .expect("messages")
            .len(),
        2
    );

    let event = stdout_receiver
        .recv_timeout(Duration::from_secs(3))
        .expect("threadsChanged");
    assert_eq!(event["method"], "event");
    assert_eq!(event["params"]["type"], "threadsChanged");
    shutdown_socket_daemon(stdin_sender, handle);
}

#[test]
fn threads_with_pr_flag_routes_through_socket_recorded_in_session_json() {
    let environment = TestEnvironment::create();
    let socket_path = environment.root.path().join("s.sock");
    let socket_text = socket_path.to_str().expect("utf8 path");
    let (stdin_sender, _stdout_receiver, handle) = spawn_socket_daemon(&socket_path);

    let store7 = FsStore::new(environment.pr_state_directory("octo", "widgets", 7));
    let mut snapshot7 = StoreSnapshot::default();
    snapshot7.session.socket = Some(socket_text.to_owned());
    store7.save(&snapshot7).expect("save session socket");

    let via_session = environment.run(
        &["threads", "--pr", "7", "--repo", "octo/widgets", "--local"],
        None,
        &[],
    );
    assert_success(&via_session, "session.json socket discovery");
    let listed7: Value = serde_json::from_slice(&via_session.stdout).expect("threads7 JSON");
    assert_eq!(listed7["threads"][0]["id"], "loc-1");
    shutdown_socket_daemon(stdin_sender, handle);
}

#[test]
fn threads_with_explicit_pr_ignores_ambient_ava_review_socket_env() {
    let environment = TestEnvironment::create();
    let socket_path = environment.root.path().join("s.sock");
    let socket_text = socket_path.to_str().expect("utf8 path");
    let (stdin_sender, _stdout_receiver, handle) = spawn_socket_daemon(&socket_path);

    environment.pr_state_directory("octo", "widgets", 8);
    let ignored_output = environment.run(
        &["threads", "--pr", "8", "--repo", "octo/widgets", "--local"],
        None,
        &[("AVA_REVIEW_SOCKET", socket_text)],
    );
    assert_success(
        &ignored_output,
        "explicit --pr ignores ambient AVA_REVIEW_SOCKET",
    );
    assert_eq!(
        serde_json::from_slice::<Value>(&ignored_output.stdout).unwrap(),
        json!({ "threads": [] })
    );
    shutdown_socket_daemon(stdin_sender, handle);
}

#[test]
fn explicit_socket_flag_rejects_empty_or_unreachable_socket_without_fallback() {
    let environment = TestEnvironment::create();
    let missing_socket = environment.root.path().join("nonexistent.sock");
    let run_threads = |socket: &str| {
        let args = [
            "threads",
            "--socket",
            socket,
            "--pr",
            "7",
            "--repo",
            "octo/widgets",
        ];
        environment.run(&args, None, &[])
    };

    let dead = run_threads(missing_socket.to_str().expect("utf8"));
    assert!(!dead.status.success());
    assert!(String::from_utf8_lossy(&dead.stderr).contains("cannot connect"));

    let empty = run_threads("");
    assert!(!empty.status.success());
    assert_eq!(empty.stdout, b"");

    let blank = run_threads("   ");
    assert!(!blank.status.success());
    assert!(String::from_utf8_lossy(&blank.stderr).contains("cannot be empty"));
}

#[test]
fn explicit_repo_ignores_ambient_ava_review_pr_while_inferred_repo_uses_it() {
    let environment = TestEnvironment::create();
    let worktree = environment.root.path().join("worktree");
    init_git_worktree(&worktree);
    let widgets_store = FsStore::new(environment.pr_state_directory("octo", "widgets", 7));
    widgets_store
        .save(&StoreSnapshot::default())
        .expect("init widgets");
    let other_store = FsStore::new(environment.pr_state_directory("octo", "other", 7));
    other_store
        .save(&StoreSnapshot::default())
        .expect("init other");

    let inferred =
        environment.run_in_directory(&worktree, &["threads"], None, &[("AVA_REVIEW_PR", "7")]);
    assert_success(&inferred, "inferred repo uses AVA_REVIEW_PR");

    let explicit_repo = environment.run_in_directory(
        &worktree,
        &["threads", "--repo", "octo/other"],
        None,
        &[("AVA_REVIEW_PR", "7")],
    );
    assert!(
        !explicit_repo.status.success(),
        "explicit --repo without --pr must not read AVA_REVIEW_PR"
    );
}

#[test]
fn bare_invocation_without_tty_prints_help_to_stderr_and_exits_2() {
    let environment = TestEnvironment::create();
    let output = environment.run(&[], None, &[]);
    assert_eq!(output.status.code(), Some(2));
    assert_eq!(output.stdout, b"");
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(stderr.contains("Usage:"), "{stderr}");
}

#[test]
fn checkout_reads_ava_review_worktree_cmd_environment_variable() {
    let environment = TestEnvironment::create();
    let output = environment.run(
        &["checkout", "--help"],
        None,
        &[("AVA_REVIEW_WORKTREE_CMD", "custom-wt pr {n}")],
    );
    assert_success(&output, "checkout --help succeeds");
    let stdout = String::from_utf8_lossy(&output.stdout);
    assert!(
        stdout.contains("AVA_REVIEW_WORKTREE_CMD=custom-wt pr {n}"),
        "{stdout}"
    );
}

#[test]
fn state_path_prints_each_canonical_scope_and_legacy_head_maps_to_dot() {
    let environment = TestEnvironment::create();
    let worktree = environment.root.path().join("repo");
    init_git_worktree(&worktree);
    let address = review_workspace_git::probe_review_address(&worktree).unwrap();
    let state = review_protocol::identity::StateRootInputs {
        xdg_state_home: Some(environment.state.clone()),
        home: environment.home.clone(),
    };
    for label in [".", "working", "staged", "develop"] {
        let output = environment.run_in_directory(
            &worktree,
            &["state-path", "--comparison", label],
            None,
            &[],
        );
        assert_success(&output, "state-path");
        let expected =
            review_protocol::identity::create_review_identity_from_inputs(&state, &address, label)
                .unwrap();
        assert_eq!(
            String::from_utf8(output.stdout).unwrap().trim(),
            expected.review_dir.to_str().unwrap()
        );
    }
    let legacy =
        environment.run_in_directory(&worktree, &["state-path", "--base", "HEAD"], None, &[]);
    assert_success(&legacy, "legacy state-path");
    assert!(
        String::from_utf8(legacy.stdout)
            .unwrap()
            .trim()
            .ends_with("/dot")
    );
}

#[test]
fn state_path_for_a_pr_requires_the_private_index() {
    let environment = TestEnvironment::create();
    let args = ["state-path", "--pr", "7", "--repo", "octo/widgets"];
    let missing = environment.run(&args, None, &[]);
    assert_eq!(missing.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&missing.stderr).contains("--comparison"));
    let private = environment.pr_state_directory("octo", "widgets", 7);
    let found = environment.run(&args, None, &[]);
    assert_success(&found, "indexed state-path");
    assert_eq!(
        String::from_utf8(found.stdout).unwrap().trim(),
        private.parent().unwrap().to_str().unwrap()
    );
}
