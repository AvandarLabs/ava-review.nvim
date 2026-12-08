//! Opt-in acceptance checks against the reference Python review-store helper.

#[path = "common/review_daemon.rs"]
mod review_daemon;

use std::{env, path::Path, process::Command, time::Duration};

use review_daemon::{Daemon, Sandbox, success};
use serde_json::{Value, json};

impl Sandbox {
    fn m1(&self, scope: &str, args: &[&str]) -> Vec<u8> {
        let mut command = Command::new("python3");
        self.configure(&mut command);
        success(
            command
                .arg(env::var_os("AVA_REVIEW_M1_HELPER").expect("set AVA_REVIEW_M1_HELPER"))
                .args(["--comparison", scope])
                .args(args)
                .output()
                .unwrap(),
        )
    }

    fn create_thread(&self) -> String {
        let path = self.root.path().join("thread-input.json");
        std::fs::write(
            &path,
            json!({
                "anchor": {"kind":"diff","side":"RIGHT"},
                "category":"comment",
                "messages":[{"author":"reviewer","authorRole":"human","body":"Check this change."}]
            })
            .to_string(),
        )
        .unwrap();
        let raw = self.m1(
            ".",
            &["threads", "create", "--input", path.to_str().unwrap()],
        );
        serde_json::from_slice::<Value>(&raw).unwrap()["threads"][0]["id"]
            .as_str()
            .unwrap()
            .into()
    }
}

#[test]
#[ignore = "requires AVA_REVIEW_M1_HELPER"]
fn state_path_matches_resolve_dir_for_all_scopes_and_detached_head() {
    fn verify(sandbox: &Sandbox) {
        for scope in [".", "working", "staged", "develop", "origin/main", "HEAD"] {
            let actual = success(
                sandbox
                    .ava()
                    .args(["state-path", "--comparison", scope])
                    .output()
                    .unwrap(),
            );
            assert_eq!(
                actual,
                sandbox.m1(scope, &["resolve-dir", "--raw"]),
                "{scope}"
            );
        }
    }
    let sandbox = Sandbox::new();
    verify(&sandbox);
    sandbox.git(&["switch", "--quiet", "--detach"]);
    verify(&sandbox);
}

#[test]
#[ignore = "requires AVA_REVIEW_M1_HELPER"]
fn reads_helper_threads_and_writes_compatible_replies() {
    let sandbox = Sandbox::new();
    let id = sandbox.create_thread();
    sandbox.m1(".", &["viewed", "set", "sample.txt", "VIEWED"]);
    success(
        sandbox
            .ava()
            .args(["reply", &id, "--body", "Verified.", "--comparison", "."])
            .output()
            .unwrap(),
    );
    let directory = sandbox.state_path(".");
    for (kind, file) in [("threads", "threads.json"), ("viewed", "viewed.json")] {
        sandbox.m1(".", &["validate", kind, to_text(&directory.join(file))]);
    }
    let listed = sandbox.m1(".", &["threads", "list"]);
    let json: Value = serde_json::from_slice(&listed).unwrap();
    assert_eq!(json["threads"][0]["messages"][1]["body"], "Verified.");
    assert_eq!(json["threads"][0]["messages"][1]["authorRole"], "agent");
}

fn to_text(path: &Path) -> &str {
    path.to_str().unwrap()
}

#[test]
fn serve_watches_exact_companion_files_and_reads_literal_markdown() {
    let sandbox = Sandbox::new();
    let review_dir = sandbox.state_path(".");
    let mut daemon = Daemon::start(&sandbox);
    daemon.send(r#"{"jsonrpc":"2.0","id":2,"method":"snapshot"}"#);
    let snapshot = daemon.expect_within(Duration::from_secs(1), |value| value["id"] == 2);
    let view = &snapshot["result"];
    assert_eq!(view["companion"]["hasAny"], false);
    assert_eq!(view["companion"]["reviewDir"], review_dir.to_str().unwrap());
    let pdf_name = view["protocol"]["identity"]["pdfName"].as_str().unwrap();

    let summary = review_dir.join("summary.md");
    let content = "- A prepared summary.\r\n";
    let temporary = tempfile::NamedTempFile::new_in(&review_dir).unwrap();
    std::fs::write(temporary.path(), content).unwrap();
    temporary.persist(&summary).unwrap();
    let modified = std::fs::metadata(&summary).unwrap().modified().unwrap();
    let notice = companion_notice(&daemon, "summary");
    assert_eq!(
        notice["view"]["companion"]["artifacts"]["summary"]["status"],
        "ready"
    );
    daemon.send(
        r#"{"jsonrpc":"2.0","id":3,"method":"companionDocument","params":{"kind":"summary"}}"#,
    );
    let document = daemon.expect_within(Duration::from_secs(1), |value| value["id"] == 3);
    assert_eq!(document["result"]["text"], content);
    assert_eq!(document["result"]["path"], summary.to_str().unwrap());
    assert_eq!(
        std::fs::metadata(&summary).unwrap().modified().unwrap(),
        modified
    );

    let pdfs = review_dir.join("pdfs");
    std::fs::create_dir(&pdfs).unwrap();
    let exact_pdf = pdfs.join(pdf_name);
    std::fs::write(&exact_pdf, b"%PDF").unwrap();
    let notice = companion_notice(&daemon, "walkthroughPdf");
    assert_eq!(
        notice["view"]["companion"]["artifacts"]["walkthroughPdf"]["path"],
        exact_pdf.to_str().unwrap()
    );
    std::fs::remove_file(&summary).unwrap();
    std::os::unix::fs::symlink(&exact_pdf, &summary).unwrap();
    let notice = companion_notice(&daemon, "summary");
    assert_eq!(
        notice["view"]["companion"]["artifacts"]["summary"]["status"],
        "unreadable"
    );
    assert!(std::fs::symlink_metadata(summary).unwrap().is_symlink());
    assert_eq!(std::fs::read(exact_pdf).unwrap(), b"%PDF");
}

fn companion_notice(daemon: &Daemon, kind: &str) -> Value {
    daemon.expect_within(Duration::from_secs(2), |value| {
        value["params"]["type"] == "companionChanged" && value["params"]["kinds"] == json!([kind])
    })["params"]
        .clone()
}

#[test]
#[ignore = "requires AVA_REVIEW_M1_HELPER"]
fn a_helpers_writes_reach_an_open_review_within_one_second() {
    let sandbox = Sandbox::new();
    let daemon = Daemon::start(&sandbox);
    sandbox.create_thread();
    daemon.expect_within(Duration::from_secs(1), |value| {
        value["params"]["type"] == "threadsChanged"
    });
    sandbox.m1(".", &["viewed", "set", "sample.txt", "VIEWED"]);
    daemon.expect_within(Duration::from_secs(1), |value| {
        value["params"]["type"] == "viewedChanged"
    });
}

#[test]
#[ignore = "requires AVA_REVIEW_M1_HELPER"]
fn helper_cleanup_preserves_the_viewers_legacy_archive() {
    use review_core::ports::{ReviewStore, StoreSnapshot};
    use review_store_fs::FsStore;

    let sandbox = Sandbox::new();
    let scope = sandbox.state_path(".");
    let bucket = scope.parent().unwrap().parent().unwrap();
    let legacy = bucket.join("pr-7");
    FsStore::new(&legacy)
        .save(&StoreSnapshot::default())
        .unwrap();
    let daemon = Daemon::start(&sandbox);
    assert!(!legacy.exists());
    sandbox.m1(".", &["cleanup", "--apply"]);
    assert!(
        bucket
            .join(".ava-review/legacy/pr-7/session.json")
            .is_file()
    );
    drop(daemon);
}
