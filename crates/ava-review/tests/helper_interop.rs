//! Opt-in acceptance checks against the reference Python review-store helper.

use std::{
    env,
    io::{BufRead, BufReader, Write},
    path::{Path, PathBuf},
    process::{Child, Command, Output, Stdio},
    sync::mpsc::{self, Receiver},
    time::{Duration, Instant},
};

use serde_json::{Value, json};

struct Sandbox {
    root: tempfile::TempDir,
}

impl Sandbox {
    fn new() -> Self {
        let this = Self {
            root: tempfile::tempdir().unwrap(),
        };
        this.git(&["init", "-q", "-b", "develop"]);
        std::fs::write(this.root.path().join("sample.txt"), "original\n").unwrap();
        this.git(&["add", "sample.txt"]);
        this.git(&[
            "-c",
            "user.name=M5 Test",
            "-c",
            "user.email=m5@example.invalid",
            "commit",
            "-qm",
            "seed",
        ]);
        this.git(&["remote", "add", "origin", "git@github.com:Octo/Widgets.git"]);
        this.git(&["branch", "feature/Review"]);
        this.git(&["switch", "--quiet", "feature/Review"]);
        this.git(&["update-ref", "refs/remotes/origin/main", "HEAD"]);
        std::fs::write(this.root.path().join("sample.txt"), "changed on disk\n").unwrap();
        this
    }

    fn git(&self, args: &[&str]) {
        success(
            Command::new("git")
                .current_dir(self.root.path())
                .args(args)
                .output()
                .unwrap(),
        );
    }

    fn configure(&self, command: &mut Command) {
        command
            .current_dir(self.root.path())
            .env("HOME", self.root.path().join("home"))
            .env("XDG_STATE_HOME", self.root.path().join("state"))
            .env("PYTHONDONTWRITEBYTECODE", "1")
            .env_remove("AVA_REVIEW_COMPARISON")
            .env_remove("AVA_REVIEW_PR")
            .env_remove("AVA_REVIEW_SOCKET");
    }

    fn ava(&self) -> Command {
        let mut command = Command::new(env!("CARGO_BIN_EXE_ava-review"));
        self.configure(&mut command);
        command
    }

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

    fn state_path(&self, scope: &str) -> PathBuf {
        let bytes = success(
            self.ava()
                .args(["state-path", "--comparison", scope])
                .output()
                .unwrap(),
        );
        PathBuf::from(std::str::from_utf8(&bytes).unwrap().trim_end())
    }
}

fn success(output: Output) -> Vec<u8> {
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    output.stdout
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

struct Daemon {
    child: Child,
    lines: Receiver<Value>,
}

impl Daemon {
    fn start(sandbox: &Sandbox) -> Self {
        let mut child = sandbox
            .ava()
            .args(["serve", "--local", "--comparison", ".", "--poll", "0"])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let stdout = child.stdout.take().unwrap();
        let (tx, lines) = mpsc::channel();
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                if let Ok(value) = serde_json::from_str(&line) {
                    let _ = tx.send(value);
                }
            }
        });
        let mut daemon = Self { child, lines };
        daemon.send(r#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#);
        daemon.expect_within(Duration::from_secs(3), |value| value["id"] == 1);
        daemon
    }

    fn send(&mut self, message: &str) {
        writeln!(self.child.stdin.as_mut().unwrap(), "{message}").unwrap();
    }

    fn expect_within(&self, time: Duration, predicate: impl Fn(&Value) -> bool) -> Value {
        let deadline = Instant::now() + time;
        loop {
            let value = self
                .lines
                .recv_timeout(deadline.saturating_duration_since(Instant::now()))
                .expect("review daemon notification");
            if predicate(&value) {
                return value;
            }
        }
    }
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

impl Drop for Daemon {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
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
