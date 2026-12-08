//! Isolated Git repository and stdio engine for review interoperability tests.

use std::{
    io::{BufRead, BufReader, Write},
    path::PathBuf,
    process::{Child, Command, Output, Stdio},
    sync::mpsc::{self, Receiver},
    time::{Duration, Instant},
};

use serde_json::Value;

/// A temporary checkout and private XDG state root.
pub struct Sandbox {
    pub root: tempfile::TempDir,
}

impl Sandbox {
    pub fn new() -> Self {
        let this = Self {
            root: tempfile::tempdir().unwrap(),
        };
        std::fs::create_dir(this.worktree()).unwrap();
        this.git(&["init", "-q", "-b", "develop"]);
        std::fs::write(this.worktree().join("sample.txt"), "original\n").unwrap();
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
        std::fs::write(this.worktree().join("sample.txt"), "changed on disk\n").unwrap();
        this
    }

    fn worktree(&self) -> PathBuf {
        self.root.path().join("worktree")
    }

    pub fn git(&self, args: &[&str]) {
        success(
            Command::new("git")
                .current_dir(self.worktree())
                .args(args)
                .output()
                .unwrap(),
        );
    }

    pub fn configure(&self, command: &mut Command) {
        command
            .current_dir(self.worktree())
            .env("HOME", self.root.path().join("home"))
            .env("XDG_STATE_HOME", self.root.path().join("state"))
            .env("PYTHONDONTWRITEBYTECODE", "1")
            .env_remove("AVA_REVIEW_COMPARISON")
            .env_remove("AVA_REVIEW_PR")
            .env_remove("AVA_REVIEW_SOCKET");
    }

    pub fn ava(&self) -> Command {
        let mut command = Command::new(env!("CARGO_BIN_EXE_ava-review"));
        self.configure(&mut command);
        command
    }

    pub fn state_path(&self, scope: &str) -> PathBuf {
        let bytes = success(
            self.ava()
                .args(["state-path", "--comparison", scope])
                .output()
                .unwrap(),
        );
        PathBuf::from(std::str::from_utf8(&bytes).unwrap().trim_end())
    }
}

pub fn success(output: Output) -> Vec<u8> {
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    output.stdout
}

/// An engine bound to the test review for the life of the handle.
pub struct Daemon {
    child: Child,
    lines: Receiver<Value>,
}

impl Daemon {
    pub fn start(sandbox: &Sandbox) -> Self {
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

    pub fn send(&mut self, message: &str) {
        writeln!(self.child.stdin.as_mut().unwrap(), "{message}").unwrap();
    }

    pub fn expect_within(&self, time: Duration, predicate: impl Fn(&Value) -> bool) -> Value {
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

impl Drop for Daemon {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}
