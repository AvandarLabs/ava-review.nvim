use anyhow::{Context, Result, bail};
use review_core::{
    ports::{CanonicalStore, FileRead, ReviewStore},
    protocol_thread_to_wire,
};
use review_model::{Origin, Thread};
use serde_json::{Value, json};

use super::socket_client::{TargetContext, execute_via_socket_or_store};

/// Runs `ava-review threads`: prints review threads as JSON on stdout.
pub fn run(target: TargetContext<'_>, is_local_only: bool) -> Result<()> {
    let threads = execute_via_socket_or_store(
        target,
        "threads",
        &json!({}),
        |result| parse_threads_from_rpc(result, is_local_only),
        |store, canonical| {
            let snapshot = store.load()?;
            let document = match canonical.load_threads()? {
                FileRead::Document(document) => document,
                FileRead::Corrupt(message) => bail!("Repair threads.json: {message}"),
                FileRead::Newer(version) => {
                    bail!("Upgrade ava-review to use threads.json version {version}")
                }
            };
            let mut combined = if is_local_only {
                Vec::new()
            } else {
                snapshot.registry.threads
            };
            combined.extend(document.threads.iter().map(|thread| {
                let private = snapshot
                    .local
                    .threads
                    .iter()
                    .find(|item| item.id == thread.id);
                protocol_thread_to_wire(thread, private)
            }));
            Ok(combined)
        },
    )?;
    println!(
        "{}",
        serde_json::to_string(&json!({ "threads": threads }))
            .context("serializing threads output")?
    );
    Ok(())
}

fn parse_threads_from_rpc(mut result: Value, is_local_only: bool) -> Result<Vec<Thread>> {
    let raw = result
        .get_mut("threads")
        .map(Value::take)
        .context("missing threads array in daemon reply")?;
    let mut threads: Vec<Thread> =
        serde_json::from_value(raw).context("decoding threads from daemon reply")?;
    if is_local_only {
        threads.retain(|thread| thread.origin == Origin::Local);
    }
    Ok(threads)
}
