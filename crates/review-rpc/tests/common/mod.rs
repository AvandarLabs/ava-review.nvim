//! Shared fixtures, JSON-RPC framing, and Unix socket helpers for `review-rpc`
//! integration tests.

#[cfg(unix)]
use std::io::{BufRead, BufReader, Write};
#[cfg(unix)]
use std::os::unix::net::UnixStream;
#[cfg(unix)]
use std::path::{Path, PathBuf};
#[cfg(unix)]
use std::sync::atomic::{AtomicU64, Ordering};
#[cfg(unix)]
use std::thread;
#[cfg(unix)]
use std::time::{Duration, Instant};

use review_core::fakes::{FakeForge, changed_file, github_thread, sample_pr};
use review_core::ports::ForgeSnapshot;
use review_model::ViewedState;
use serde_json::Value;

#[cfg(unix)]
static NEXT_SOCKET_SEQUENCE: AtomicU64 = AtomicU64::new(1);

/// Creates a fake forge seeded with one thread and one viewed `src/a.rs`.
pub fn forge() -> FakeForge {
    FakeForge::new(
        sample_pr(),
        ForgeSnapshot {
            head_sha: "abc123".into(),
            has_pending_review: false,
            threads: vec![github_thread("T1", "src/a.rs")],
            files: vec![changed_file("src/a.rs", ViewedState::Viewed)],
            ..ForgeSnapshot::default()
        },
    )
}

/// Formats a JSON-RPC request line without `params`.
pub fn request(id: u64, method: &str) -> String {
    format!("{{\"jsonrpc\":\"2.0\",\"id\":{id},\"method\":\"{method}\"}}\n")
}

/// Formats a JSON-RPC request line with raw JSON `params`.
pub fn build_request_with_params(id: u64, method: &str, params: &str) -> String {
    format!("{{\"jsonrpc\":\"2.0\",\"id\":{id},\"method\":\"{method}\",\"params\":{params}}}\n")
}

/// Decodes newline-delimited UTF-8 JSON bytes into parsed [`Value`] entries.
pub fn parse_json_lines(bytes: Vec<u8>) -> Vec<Value> {
    String::from_utf8(bytes)
        .unwrap()
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect()
}

/// Finds the JSON response matching `id` in `messages`.
pub fn response(messages: &[Value], id: u64) -> &Value {
    messages
        .iter()
        .find(|message| message["id"] == id)
        .unwrap_or_else(|| panic!("no response {id} in {messages:?}"))
}

/// RAII guard that removes a temporary Unix socket path on drop.
#[cfg(unix)]
pub struct SocketPathGuard(pub PathBuf);

#[cfg(unix)]
impl Drop for SocketPathGuard {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

/// Allocates a unique temporary socket path under `/tmp`.
#[cfg(unix)]
pub fn create_temp_socket_path(prefix: &str) -> SocketPathGuard {
    let sequence = NEXT_SOCKET_SEQUENCE.fetch_add(1, Ordering::Relaxed);
    SocketPathGuard(PathBuf::from(format!(
        "/tmp/{prefix}-{}-{sequence}.sock",
        std::process::id()
    )))
}

/// Polls until a Unix socket accepts connections and returns the stream.
#[cfg(unix)]
pub fn connect_socket(path: &Path) -> UnixStream {
    let deadline = Instant::now() + Duration::from_secs(3);
    loop {
        if let Ok(stream) = UnixStream::connect(path) {
            return stream;
        }
        assert!(
            Instant::now() < deadline,
            "timed out connecting to {}",
            path.display()
        );
        thread::sleep(Duration::from_millis(10));
    }
}

/// Sends one JSON-RPC line over `stream` and reads the single-line response.
#[cfg(unix)]
pub fn socket_call(stream: &mut UnixStream, line: &str) -> Value {
    stream.write_all(line.as_bytes()).unwrap();
    stream.flush().unwrap();
    let mut reader = BufReader::new(stream.try_clone().unwrap());
    let mut response_line = String::new();
    reader.read_line(&mut response_line).unwrap();
    serde_json::from_str(response_line.trim_end()).unwrap()
}
