//! Interoperability with the real review-prep artifact writer.

#[path = "common/review_daemon.rs"]
mod review_daemon;

use std::{
    env, fs,
    path::{Path, PathBuf},
    process::Command,
    time::Duration,
};

use review_daemon::{Daemon, Sandbox, success};
use serde_json::{Value, json};

#[test]
#[ignore = "requires AVA_REVIEW_PREP_SKILL_DIR"]
fn real_prep_writes_reach_an_open_review_and_remain_untouched() {
    let skill = PathBuf::from(
        env::var_os("AVA_REVIEW_PREP_SKILL_DIR").expect("set AVA_REVIEW_PREP_SKILL_DIR"),
    );
    let sandbox = Sandbox::new();
    let review_dir = sandbox.state_path(".");
    let mut daemon = Daemon::start(&sandbox);
    check_markdown(&sandbox, &skill, &mut daemon);
    write_guide(&sandbox, &skill);
    let guide = daemon.expect_within(Duration::from_secs(1), |value| {
        let companion = &value["params"]["view"]["companion"];
        value["params"]["type"] == "companionChanged"
            && companion["artifacts"]["guideMarkdown"]["status"] == "ready"
            && companion["guide"]["progress"]["total"] == 1
    });
    assert_eq!(
        guide["params"]["view"]["companion"]["guide"]["groups"][0]["files"][0]["path"],
        "sample.txt"
    );
    let paths =
        ["summary.md", "test-plan.md", "guide.json", "guide.md"].map(|name| review_dir.join(name));
    let before = paths.each_ref().map(|path| capture_file(path));
    daemon.send(r#"{"jsonrpc":"2.0","id":5,"method":"setViewed","params":{"path":"sample.txt","viewed":true}}"#);
    let viewed = daemon.expect_within(Duration::from_secs(2), |value| {
        value["params"]["type"] == "viewedChanged"
    });
    assert_eq!(
        viewed["params"]["view"]["companion"]["guide"]["progress"]["viewed"],
        1
    );
    let after = paths.each_ref().map(|path| capture_file(path));
    assert_eq!(before, after);
}

fn check_markdown(sandbox: &Sandbox, skill: &Path, daemon: &mut Daemon) {
    for (id, kind, name, text) in [
        (2, "summary", "summary.md", "- One line.\n"),
        (3, "testPlan", "test-plan.md", "1. Run the sample.\n"),
    ] {
        save(sandbox, skill, name, text);
        daemon.expect_within(Duration::from_secs(1), |value| {
            value["params"]["type"] == "companionChanged"
                && value["params"]["kinds"] == json!([kind])
        });
        daemon.send(
            &json!({"jsonrpc":"2.0","id":id,"method":"companionDocument","params":{"kind":kind}})
                .to_string(),
        );
        let result = daemon.expect_within(Duration::from_secs(2), |value| value["id"] == id);
        assert_eq!(result["result"]["text"], text);
    }
}

fn write_guide(sandbox: &Sandbox, skill: &Path) {
    let guide: Value = json!({
        "version": 1, "comparison": ".", "generatedAt": "2026-12-07T00:00:00Z",
        "groups": [{"n": 1, "kind": "feature", "name": "Sample change", "orient": "",
                     "files": [{"path": "sample.txt", "tag": "sample"}]}],
    });
    save(sandbox, skill, "guide.json", &guide.to_string());
}

fn save(sandbox: &Sandbox, skill: &Path, name: &str, text: &str) {
    let input = tempfile::NamedTempFile::new().unwrap();
    fs::write(input.path(), text).unwrap();
    let mut command = Command::new("python3");
    sandbox.configure(&mut command);
    success(
        command
            .arg(skill.join("scripts/save-artifact.py"))
            .args(["--comparison", ".", name])
            .arg(input.path())
            .output()
            .unwrap(),
    );
}

fn capture_file(path: &Path) -> (Vec<u8>, std::time::SystemTime) {
    (
        fs::read(path).unwrap(),
        fs::metadata(path).unwrap().modified().unwrap(),
    )
}
