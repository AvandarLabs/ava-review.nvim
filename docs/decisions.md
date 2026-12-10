# Decisions

One section per decision worth remembering: what was chosen, what it rules
out, and what would make it worth revisiting. Add to the bottom; do not rewrite
history.

## The dependency set stays at four crates

**Decision.** The project starts with `anyhow`, `clap`, `serde` and `toml`, and
nothing else.

**Why.** Each of the four answers a question this tool cannot avoid: how errors
travel, how arguments are declared, how the settings become a struct, and what
the settings file looks like on disk. Everything else a starter usually reaches
for (a logging framework, an async runtime, an HTTP client, a color crate, a
crate that finds the config directory) answers a question this tool has not
been asked yet. A dependency is cheap to add later and expensive to remove, so
the default answer is no until a real need names it.

**Consequences.** Color is our own nine semantic tokens in `src/theme.rs`
rather than a color crate, progress lines are `eprintln!` rather than a logger,
the prompts are a few lines of `read_line` in `src/prompt.rs` rather than a
prompting library, and the configuration directory is resolved from
`XDG_CONFIG_HOME` and `HOME` in `src/config.rs` rather than by a crate that
knows every platform's conventions. That last one is the trade most likely to
be revisited: a tool that has to feel native on Windows wants `directories`.

**Revisit when.** A need arrives that the standard library and these four
cannot meet without an awkward hand-rolled substitute. Add the crate, say in
`docs/architecture.md` what it is for, and record the trade here.

## The settings are one typed struct in one TOML file

**Decision.** Everything the tool remembers is one `serde` struct (`Config` in
`src/config.rs`), serialized as TOML to
`$XDG_CONFIG_HOME/<package>/config.toml` (or `~/.config/<package>/config.toml`),
and `--config <PATH>` points at a different file.

**Why.** A typed struct with `#[serde(default)]` makes a partial file valid, a
missing file mean "nothing configured yet", and a new setting one more field.
`deny_unknown_fields` turns a typo in a hand-edited file into an error that
names the settings that do exist, which is worth more than tolerating a line
that silently does nothing. TOML is the format the reader already meets in
`Cargo.toml`, and it survives hand editing better than JSON, which has no
comments and objects to a trailing comma. The XDG location is where other
command-line tools keep their settings, and `--config` exists so a test, a
script, or a second profile never has to touch the real file.

**Consequences.** Saving rewrites the file from the struct, so comments a
person wrote in it are lost: `config set` says so under `--verbose`. Settings
are flat, one level deep, which is all this shape supports without nesting
tables. `toml`'s `preserve_order` keeps a table in the order it was read rather
than sorting it, so a file this tool rewrites keeps the shape its author
recognizes.

**Revisit when.** The settings grow a nested section, a profile per
environment, or a value that must not be written in plain text. The first two
are more TOML; the third is a different mechanism entirely.

## Asking for a missing value happens in exactly one module

**Decision.** `src/prompt.rs` owns every question: whether there is anybody to
ask, how the question is drawn, what a typed answer means, and what the failure
says when stdin is not a terminal. Commands describe the value they are missing
and call `prompt::ask`.

**Why.** The two-audiences rule in `docs/rules/cli-ux.md` (an agent drives
everything with flags, a person who omits a value is asked rather than
rejected) is easy to state and easy to break one command at a time. Keeping it
in one module means a new command inherits the behavior instead of
reimplementing it, and the tricky parts (an empty answer taking the default, a
choice picked by number, the message that names the flag) are pure functions
with tests rather than something only reachable by typing at a terminal.

**Consequences.** A question is data (`Question`), so a command cannot ask
without also naming the flag that would have answered, which is what keeps the
non-interactive path honest. The terminal half stays untested on purpose: it
reads a line and writes a line, and everything it decides lives next to it in a
pure function.

**Revisit when.** The tool needs a question this shape cannot express: a
password with no echo, a multi-select, or a full-screen picker. That is the
moment to weigh a prompting crate against the four dependencies above.

## `just` is the task runner, and it is optional

**Decision.** Tasks live in a `justfile`, and every recipe is a single command
a person could also type by hand.

**Why.** Cargo has no place to hang project tasks (install, lint with the flags
we mean, update the agent skills), so a Rust project either invents a script
directory, a `cargo xtask` crate, or uses a task runner. `just` is itself a
Rust tool (`cargo install just`), a recipe costs one line, and `just --list`
makes the tasks discoverable the way a `package.json` scripts block is. A
`cargo xtask` crate earns its keep when a task needs real Rust code (codegen,
packaging, a release pipeline); a whole crate that shells out to `cargo clippy`
does not. A `Makefile` needs nothing installed, but its tab rules are a trap
for a one-line recipe and it is not what a Rust project reaches for.

**Consequences.** Nobody is blocked by not having `just`: `just lint` is
`cargo clippy --all-targets -- -D warnings` and `just install` is
`./install.sh`. Recipes take their arguments through
`set positional-arguments` and `"$@"` rather than just's own interpolation, so
the file stays readable as shell.

**Revisit when.** A task needs logic rather than a command line. That is the
moment `cargo xtask` starts paying for itself.

## A workspace of generic crates and one composition root

**Decision.** The engine is split into `review-*` crates that know nothing
about Neovim, plus `ava-review`, the only crate that wires real adapters
together. This supersedes "The dependency set stays at four crates": that was
the scaffold's starting point for a single-crate tool. It also retires "The
settings are one typed struct in one TOML file": the scaffold's settings file
left with the example commands that used it.

**Why.** The review engine is meant to be reused by other frontends, starting
with dif's terminal UI. Crate boundaries make the dependency rule mechanical,
and a test enforces it.

**Consequences.** `serde_json` joins (the protocol and the state files are
JSON). `toml` and the scaffold's example `greet`, `info` and `config` commands
leave. `tempfile` joins: `review-store-fs` writes each state file through a
unique temporary file, and the filesystem tests use temporary directories.

**Revisit when.** A crate is only ever used by one other crate and never by a
frontend; merge it then.

## Threads and channels, not an async runtime

**Decision.** The server uses a reader loop and a poller thread around one
`Mutex<ReviewSession>`. Each writes the events its own sync caused; there is
no separate event-forwarding thread, because a detached forwarder could lose
the last events when the server exited.

**Why.** Every outside call is a short blocking `gh` or file operation, which
is also how dif works. An async runtime would add weight without a need.

**Consequences.** A request waits while a background sync holds the session
lock. One sync is at least four sequential `gh` calls (`pr view`, the thread
pages, the file pages, the pending review), each with its own 30 second
timeout, so on a bad network a `snapshot` or `sync` can wait 2 minutes or
more.

**Revisit when.** Requests need to stay responsive during a long sync.

## The Unix socket waits for the agent milestone

**Decision.** Milestone 1 serves JSON-RPC on stdio only. The socket for agent
commands (`ava-review reply`) arrives with the agent loop, on the same
line-based `serve` function.

**Why.** Nothing outside Neovim talks to the engine until the agent does.

## `checkout` prints JSON

**Decision.** `ava-review checkout` prints `{ "worktree", "repo", "number",
"title" }` as its last stdout line and narrates on stderr.

**Why.** The plugin needs the worktree path and the `owner/name` that `serve`
uses for its state directory, and the state directory must be known even when
GitHub is unreachable later.

## The state files are versioned envelopes

Shared threads and viewed state use the upstream v1 envelopes. Viewer-private
JSON uses separate v1 envelopes inside `.ava-review/`. Each file is validated
and replaced independently. Refusing a corrupt or future shared document
preserves its bytes and keeps GitHub features available. The repository key
ignores the Git remote host and compares owner and repository names in lowercase,
as required by the shared protocol.

## Queued viewed marks are sent in order, stopping at the first refusal

**Decision.** A viewed mark GitHub refuses stands locally and is queued in
`github.json`. Every sync, and the retry between syncs, sends the queue in
path order and stops at the first refusal. Every pull then drops the queued
marks for files the pull request no longer changes, and lets the rest win
over the viewed state it pulled.

**Why.** A refusal is almost always GitHub being unreachable, and each send
waits up to 30 seconds, so carrying on past a failure would only multiply the
wait. A mark for a file a force-push or rename took out of the pull request
is refused every time; dropping it on the next pull keeps it from holding up
the marks queued after it.

**Consequences.** A mark for a file that leaves the pull request is lost,
which is harmless because GitHub has nothing to mark. A stale mark still
holds up the queue until the next successful pull. A mark GitHub refuses
every time for a file that is still changed would hold up the queue for
good.

**Revisit when.** GitHub refuses a mark for a reason other than being
unreachable: tell the two apart and skip a mark refused for its own sake.

## Paths and commits a pull request names are untrusted

**Decision.** `GitWorkspace` reads a path only when it is written the way git
names a file: relative, with no empty, `.` or `..` segment, and no `.git`
segment in any letter case, which would reach the repository's own files
(`.github/x` and `.gitignore` are fine, `./a`, `a/./b`, `a//b` and
`.git/config` are not). The same rule applies on disk and
at a commit, so both sides always read the same file. On disk, a path whose
directories resolve out of the worktree is refused, a symlink reads as its
target's path, the way git stores it, and is never followed, and anything
else that is not a file, such as a directory or a named pipe, reads as
nothing. A commit must be a full id, exactly 40 or 64 hex digits. File
contents at a commit come from `git cat-file --batch`, which takes
`commit:path` on stdin, and a path holding a newline, a carriage return or a
NUL byte is refused because git would read a different file. Every git call
clears `GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE`, `GIT_OBJECT_DIRECTORY`,
`GIT_ALTERNATE_OBJECT_DIRECTORIES`, `GIT_COMMON_DIR`, `GIT_SHALLOW_FILE` and
`GIT_PREFIX` (each one `git rev-parse --local-env-vars` lists), and renames come from the plumbing `git diff-index`,
which never writes the reviewer's index.

**Why.** Paths and commit ids come from GitHub, so anyone who opens a pull
request chooses them. Without these checks a pull request could show the
reviewer a file from outside the worktree, pass an option such as `--output`
to git, or, with a short id, have git read a branch the pull request named
instead of the commit. The repository variables would point git somewhere
else when Neovim was started by `git commit`, which sets them for its editor.

**Consequences.** No path ever reaches git as an argument or a pathspec, so
none can be read as an option. Fetching a missing base commit runs with git's
terminal prompts off and a deadline (`FETCH_TIMEOUT`, 90 seconds). Its
output is read for at most a second after git exits or is killed, since a
helper can hold the pipes open, and a timeout reports whatever git printed
on stderr by then. `GIT_TERMINAL_PROMPT=0` does not stop an ssh passphrase
or host key prompt, so where it goes depends on whether the engine has a
terminal (`/dev/tty` opens):

- With a terminal (run from a shell), the fetch gets its own process group.
  A prompt in it cannot read the terminal's keystrokes, and the deadline
  kills the whole group, ssh included, through the `kill` command. Where
  `kill` cannot be run, only git is killed and the error says so.
- Without one (Neovim's `jobstart`), nothing can prompt, and the fetch stays
  in the engine's process group so Neovim's `jobstop` stops it, ssh
  included, with the engine. The deadline then kills only git; an ssh it
  started ends when the engine's group does.

The fetch does not force ssh into batch mode, because that would override
the reviewer's own ssh command.

**Revisit when.** A real pull request needs a path with a line break in it.
`git cat-file --batch -z` (git 2.38 and later) takes NUL-terminated requests
and could read such a path instead of refusing it.

## Diffs stop at a size and a time limit

**Decision.** Each side of a diff holds at most 4 MiB (`MAX_DIFF_BYTES` in
`review-core`'s `session/diffs.rs`). A file with a bigger side is not diffed:
`fileDiff` fails with "too large to show", and the stream shows the file's
header with a note saying the same. One file's line diff searches for at most
2 seconds (`DIFF_DEADLINE` in `review-diff`) before it settles for a good
answer rather than the best one. Line endings and the final newline are not
diffed, so an added empty file, a change to the final newline only and a
CRLF-only change show "no changes against the base".

**Why.** Pull requests name the files, and a generated bundle or a file
stored with Git LFS can be hundreds of megabytes: a 267 MB blob took 3
seconds and 336 MB of memory to read, and the base cache keeps every base
text it reads. Nobody reviews such a file line by line.

**Consequences.** The size is checked after the `Workspace` port returns the
bytes, so a big file is still read once in full and then dropped at once. A
base found too large is remembered for its base commit and not read again;
the file on disk is read on every request. Base texts under the limit stay
cached with no total budget. The deadline restarts for every file, so a
stream of N pathological files can take up to 2N seconds.

**Revisit when.** Reading a big file once costs too much (ask git for the
size first, with `git cat-file --batch-check`), a stream stalls on many slow
files (pass one deadline down through the stream), or a reviewer needs a
line ending change shown.

## The stream's known limits

**Decision.** The stream ships with four known limits. Folds are rebuilt on
every draw, so a viewed file opened with `zo` / `l` or an unviewed file
collapsed with `zc` / `h` returns to its default state after `v`, a save, or a
sync. Mapped fold commands (`h`/`<Left>`, `l`/`<Right>`, `zo`/`zc`/`za`, and
`<2-LeftMouse>`) mirror folds across split halves, but unmapped raw Vim fold
commands (such as `zM`/`zR`) are not mirrored between the split halves. Two reviews of
the same pull request number in different repositories can clash on the
`ava-review://stream/<n>` buffer name (the name is only for display, so the second
buffer stays unnamed). `<CR>` on a deleted file's row opens an empty buffer
at that path, as the panel does.

**Why.** Each needs state the stream does not keep yet (open folds per file,
fold events from the other half, the repository in the name), and none loses
or corrupts anything.

**Revisit when.** Reviewers open viewed files in the stream often, or a
second repository's review is open at the same time.

## Line and word diffs come from `similar`

**Decision.** `review-diff` uses `similar` 3 (slice API only, default features
off but `std`): Histogram for line diffs, as git uses for code, and Myers over
word tokens for the changed words inside a pair of lines.

**Why.** A diff algorithm with deadlines and grouping into hunks is a lot of
careful code to own; `similar` is small, has no required dependencies, and is
the common choice in Rust.

**Consequences.** The line diff's deadline is the one in "Diffs stop at a size
and a time limit". Two paired lines get word highlights only when at least
half their tokens match; otherwise the whole line counts as replaced, because
marking nearly every word says less than marking none.

**Revisit when.** Diffs need to match GitHub's line for line, or `similar`
stops being maintained.

## The engine computes every diff except the split view's

**Decision.** The unified overlay and the stream are drawn from the engine's
`FileDiffView` and `StreamView`. The split view of a single file uses
Neovim's own `diff` mode on the engine's base text.

**Why.** The spec chose native diff mode for split view: it scrolls, folds and
edits like any Neovim diff, and the reviewer edits the real file in it. The
other views are read models a terminal UI would draw too, so they belong in
the engine.

**Consequences.** In split view the line pairing is Neovim's, which can
differ from the engine's in a few edge cases, and edits show before they
are saved. The engine compares against the file on disk, so a save refreshes the
overlay and the stream; edits not yet saved are not in them.

## The view mode is a frontend preference

**Decision.** Unified or split is remembered by the plugin in
`stdpath("state")/ava-review/view-mode`, not by the engine. The engine is told the
mode on each `stream` request.

**Why.** The choice is global across pull requests and is about how one
frontend draws, which is not review state.

## The base cache follows the base commit only

**Decision.** The session keeps the merge base, the renames since it and the
base texts it has read until the pull request's `baseSha` changes. It does not
look at the worktree's checked-out `HEAD`.

**Why.** The worktree only moves when the reviewer moves it, and finding the
merge base and the renames on every request would cost three git calls each
time (`cat-file -e` to check the base commit is there, `merge-base` and
`diff-index`), plus a fetch when the base commit is missing.

**Consequences.** A rebase, or a `git mv`, in the worktree under the same
base commit keeps the old merge base and rename map until the base commit
changes or the engine restarts, so diffs can compare against the wrong base
text or miss a rename.

**Revisit when.** The worktree fast-forward lands: moving `HEAD` then becomes
the engine's own doing, and the cache should be keyed on `HEAD` too.

## Base texts are read with one git process per file

**Decision.** `GitWorkspace::file_at` starts one `git cat-file --batch`
process per file. The first stream after a base commit is known reads every
changed file's base this way; later requests hit the cache.

**Why.** The `Workspace` port reads one file at a time, which keeps the port
and its fake simple.

**Consequences.** A pull request with hundreds of files starts hundreds of
short git processes for its first stream.

**Revisit when.** That first stream is slow enough to notice: a batched port
method that sends every `commit:path` to one `git cat-file --batch` would fix
it.

## The poller wakes on a 20 second tick

**Decision.** While it polls, the server's poller wakes every 20 seconds (or
every `--poll` seconds when that is shorter) and syncs once a whole `--poll`
interval has passed since the last sync.

**Why.** One loop serves both the syncs and the retries of refused viewed
marks, with the decision in the pure `get_poll_step_from_elapsed`.

**Consequences.** A `--poll` above 20 seconds rounds up to a multiple of 20
(`--poll 30` syncs every 40 seconds). The tick starts after the work of the
last wake-up ends, so every interval also grows by the time spent in retries:
offline, each retry can wait 30 seconds for `gh`.

**Revisit when.** Someone needs syncs on an exact schedule.

## The session lock is held during `gh` calls

**Decision.** `setViewed` and the poller's retries call `gh` while they hold
the one `Mutex<ReviewSession>`, as syncs do (see "Threads and channels, not an
async runtime").

**Why.** The mark, the queue and the saved state change together, and one
lock keeps them consistent without an async runtime.

**Consequences.** Offline, each retry holds the lock for up to 30 seconds and
the next one starts 20 seconds after it ends, so requests that need no
network, such as `fileDiff`, `stream` or `snapshot`, can queue behind a retry
for up to 30 seconds.

**Revisit when.** Diffs need to stay responsive offline: send to the forge
outside the lock and apply the answer under it.

## Some changed files show "no changes against the base"

**Decision.** Line endings and the final newline are not diffed (see "Diffs
stop at a size and a time limit"), so an added or deleted empty file, a
change to the final newline only and a CRLF-only change have no hunks. The
stream shows the note "no changes against the base" for them, and the
unified overlay draws nothing, although GitHub lists the file as changed.

**Why.** Buffer lines carry no line endings, so the overlay could not draw
such a change on the file anyway.

**Revisit when.** A reviewer needs to see these changes, for example as a
note that names what changed.

## The plugin's view-mode file is best effort

**Decision.** `ava-review.view_mode` creates `stdpath("state")/ava-review` with
`vim.fn.mkdir`, writes the mode with `writefile` inside a `pcall`, and takes
`setup({ view = ... })` as given.

**Why.** The mode is a convenience: a session works without it being
remembered.

**Consequences.** A state directory that cannot be created raises a Lua error
out of `:AvaReview toggle` (the mode has flipped in memory, but the views are not
redrawn). A failed write is silent, so the mode is forgotten at the next
start. An invalid `view` is not checked: files open as split diffs and the
engine refuses the `stream` request as invalid params.

**Revisit when.** Reviewers hit any of these: validate `view` in `setup`, and
report a failed save once.

## The panel's tree sorts names by their bytes

**Decision.** `tree.rs` sorts each directory's directories and files by the
bytes of their names, so the order is case-sensitive (`Zeta` before `alpha`).
The stream keeps the order of GitHub's file list.

**Why.** A byte order is simple, stable and the same on every platform.

**Consequences.** The panel's order differs from GitHub's file tree, and the
stream's order can differ from the panel's.

**Revisit when.** Reviewers find files in the wrong place: sort the way
GitHub's file tree does, and lay the stream out in the panel's order.

## A failed save after queued marks landed is silent in serve mode

**Decision.** When the poller's retry, or a sync whose pull failed, gets
queued marks through but then cannot save, the error is dropped. A sync whose
pull succeeded but whose save failed is dropped the same way by the poller.

**Why.** No event carries a store error, and the poller has no request to
answer. A sync whose pull failed reports the pull's error, the one that
matters more, so a `sync` request in that case answers with the pull's error
and the save's is lost. A `setViewed` request, and a `sync` request whose
pull succeeded, still get the save error as their response.

**Consequences.** The marks are on GitHub and the queue in memory has
already shrunk, so the next save that succeeds writes the shorter queue.
Until then no `viewedChanged` is sent (a failed pull still sends
`syncFailed`), so the panel's waiting count can be stale, and a crash would
resend marks that already landed, which is harmless.

**Revisit when.** A store error needs to reach the reviewer: add an event for
it.

## Immediate thread replies use GitHub REST and fall back to pending-review GraphQL

**Decision.** When no pending review is active (`pendingReviewId` is absent)
and the thread's root comment carries a numeric `databaseId`, `GhForge::reply_to_thread`
posts an immediate published reply via GitHub REST
(`POST repos/{owner}/{repo}/pulls/{number}/comments/{id}/replies`). When a
pending review is already active, `databaseId` is missing, or the REST endpoint
rejects with an HTTP 422 / `"Validation Failed"` conflict mentioning a
`"pending review"`, `GhForge` queries (or creates) the active pending review
and falls back to GraphQL `addPullRequestReviewThreadReply`.

**Why.** GitHub's GraphQL `addPullRequestReviewThreadReply` mutation requires a
`pullRequestReviewId`. Creating a pending review just to send a reply turns a
quick answer on an existing thread into an unsubmitted draft hidden from
everyone else until `:AvaReview submit`. REST `POST .../comments/{id}/replies`
publishes a single reply immediately when no pending review is open, while
GitHub still refuses that REST endpoint with HTTP 422 if a pending review is
already active on the pull request (for example one opened on GitHub web
since the last sync), requiring the reply to join that pending review via
GraphQL.

**Consequences.** Thread replies publish immediately when no pending review
exists, and join the pending review as drafts when one does. When the 422
fallback discovers a pending review created outside `ava-review`,
`ReviewSession` refreshes `pending_review_id` from the forge so subsequent
drafts and `:AvaReview submit` stay in sync.

**Revisit when.** GitHub's GraphQL `addPullRequestReviewThreadReply` supports
immediate replies without a `pullRequestReviewId`, or reviewers want an explicit
toggle to hold replies as pending drafts even when no pending review exists.

## CLI agent commands retain the socket and share the offline store

`threads`, `reply`, and `prepass-write` prefer a live daemon through an
explicit socket, the environment, or the socket recorded in the viewer
session. Without a daemon they address the same review directory and use
`threads.lock`. The daemon socket still accepts only `snapshot`, `threads`,
`agentReply`, and `prepassWrite`. File-based skills reach the same session
through the protocol watcher.


## Two-phase agent dispatch confirms rounds only after bracketed paste succeeds

**Decision.** `:AvaReview send` and `:AvaReview prepass` split engine state transitions
from terminal I/O into two RPC steps: `prepareSend` (or `preparePrepass`)
returns an `AgentDispatch` containing the round number, prompt, and
`AgentProfile` without advancing threads to `sent` or writing `rounds.jsonl`,
and Neovim calls `confirmSend` only after launching the agent terminal, sanitizing
any raw ESC (`\x1b`) bytes from the payload, wrapping it in bracketed paste
(`\x1b[200~...\x1b[201~`), waiting `submitDelayMs` (200 ms), and sending the
profile's submit key (`\r` for Claude, `\t` for Codex).

**Why.** Spawning the agent split or pasting into its PTY can fail (missing
binary, closed window, channel error). Advancing local threads from `unsent` to
`sent` before the prompt actually reached the agent would strand those threads
and leave `:AvaReview send` claiming nothing is unsent. Stripping raw ESC bytes
prevents untrusted PR titles, file paths, or comment text inside a prompt from
breaking out of bracketed paste and injecting terminal control sequences or
premature submits.

**Consequences.** If spawning or pasting fails, local threads remain `unsent`
and no phantom round is appended to `rounds.jsonl`. If Neovim crashes in the
200 ms window between pasting and calling `confirmSend`, the agent may have
received the prompt while the threads stay `unsent` so the reviewer can re-send.

**Revisit when.** Agent CLIs expose a non-PTY structured prompt/session API that
acknowledges receipt directly without terminal paste timing.

## :AvaReview push pushes HEAD to the PR branch refspec without auto-committing

**Decision.** `:AvaReview push` (`push` on stdio; refused on `AVA_REVIEW_SOCKET`) validates
that the session has synced, that local `HEAD` is neither behind the pull
request head (`ahead == 0` and `behind > 0`) nor already at the effective remote
head (`ahead == 0` at `effective_remote_head_sha`, reporting whether uncommitted
changes still need a commit or `HEAD` is already up to date), and then runs an
unattended `git push --porcelain -- <remote> HEAD:refs/heads/<head_ref>`. It
resolves `<remote>` from `branch.<local>.pushRemote`, `branch.<local>.remote`,
or `origin`, rejects unsafe remote or branch names, and refuses to push if
`branch.<local>.merge` is set to anything other than `refs/heads/<head_ref>`.
Once `git push` succeeds, the session records `PushedHead` (`base_pr_head_sha`
and `pushed_sha`) and runs a follow-up `sync`, returning `PushResult {
isPushed: true, headSha, syncError?, view }` even when the follow-up GitHub sync
fails or `headRefOid` lags behind the pushed commit.

**Why.** Default checkouts run `gh pr checkout <n> -b pr-<n>` (or detached
`HEAD` in custom worktree flows), so the local branch name rarely matches the
pull request's `headRef`; plain `git push` under `push.default=simple` either
fails or pushes to the wrong branch unless an explicit
`HEAD:refs/heads/<head_ref>` refspec is given, while checking
`branch.<local>.merge` prevents pushing a worktree that was switched onto
`main` or another branch's upstream. Refusing dirty zero-ahead worktrees keeps
commit authorship, staging, and commit messages in the reviewer's or coding
agent's hands instead of inventing commits automatically. Recording `PushedHead`
and returning `syncError` inside `PushResult` avoids telling the reviewer a push
failed after `origin` already accepted the commit, and keeps `worktreeStatus`
from reporting spurious `ahead` commits while GitHub's GraphQL `headRefOid`
catches up.

**Consequences.** Reviewers (or the coding agent when explicitly asked to commit
locally) commit with git first and run `:AvaReview push` to publish. Uncommitted edits
alongside ahead commits remain on disk untouched while the committed `HEAD` is
pushed. Force-pushes stay manual in a terminal because `HEAD:refs/heads/<head_ref>`
never passes `--force` or `--force-with-lease`.

**Revisit when.** Reviewers want an opt-in `--force-with-lease` confirmation
flow after rebasing a PR branch locally.

## Remote head moves auto-stash, fast-forward, and never rewrite local history

**Decision.** When `sync` observes `pr.headSha` move, `GitWorkspace::fast_forward_to`
fetches `pr.headSha` if needed, checks commit ancestry and active git sequencer
state (`rebase-merge`, `rebase-apply`, `MERGE_HEAD`, `CHERRY_PICK_HEAD`,
`REVERT_HEAD`, `BISECT_LOG`, `sequencer` via `git rev-parse --git-path`), and
leaves the worktree untouched when local `HEAD` is ahead (`aheadOfTarget`),
diverged (`diverged`), or mid-operation (`failed`). Clean behind worktrees run
`git merge --ff-only --no-overwrite-ignore <head_sha>`. Dirty behind worktrees
push a nonce-marked stash (`git stash push --include-untracked -m "... [pid-seq]"`),
resolve the exact stash commit SHA by matching first parent `previous_sha` and
the `[pid-seq]` suffix across `refs/stash` and its reflog, fast-forward with
`--ff-only --no-overwrite-ignore` (rolling back the pinned stash on failure),
and re-apply local edits with `git stash apply <stash_sha>`, dropping
`refs/stash@{0}` only if it still resolves to `<stash_sha>`. Unmerged index
entries or colliding untracked stash paths (`<stash_sha>^3`) surface as
`HeadMoveOutcome::RestoreConflict` with `conflictedPaths`, keeping the stash
entry intact and prompting the reviewer in Neovim to either open the first
conflicted file (`Resolve myself`) or dispatch a `conflict` agent round
(`prepareConflictResolution`, `AVA_REVIEW_SOCKET`-refused). Revisiting "The base cache
follows the base commit only", `BaseCache` in `session/diffs.rs` now keys on
`(base_sha, head_sha)`, and `pending_head_move_from` retries any `Failed` head
move on the next sync even when the remote `headSha` has not moved again.

**Why.** Linked git worktrees share one repository-wide `$GIT_COMMON_DIR/refs/stash`:
a naive `git stash pop` can pop or drop a stash created concurrently in another
worktree, or discard the reviewer's stashed untracked edits when `stash apply`
aborts before writing conflict markers. Matching the stash commit by parent SHA
and nonce and applying by commit SHA makes stash restoration deterministic across
worktrees. Passing `--no-overwrite-ignore` stops a fast-forward from silently
clobbering untracked gitignored build or local config files when a newly tracked
remote file lands at the same path. Keying `BaseCache` on `(base_sha, head_sha)`
ensures merge-base and rename lookups refresh immediately whenever `HEAD` moves.

**Consequences.** Force-pushed (`diverged`) or locally ahead (`aheadOfTarget`)
branches never lose commits or get reset behind the reviewer's back; Neovim
notifies the reviewer and leaves branch surgery to git. Conflicted paths are
excluded from immediate snapshot re-anchoring until the conflict markers are
resolved on disk, while clean files in the same fast-forward re-anchor right
away.

**Revisit when.** Reviewers want an explicit command to reset a diverged PR
worktree onto a force-pushed remote head after stashing local work.

## Mid-review engine crashes restart once and fall back to read-only mode

**Decision.** Once a tab's review session completes its initial `initialize`
handshake (`session.ready`), an unexpected `ava-review serve` exit appends a
timestamped entry and stderr to `stdpath("state")/ava-review/engine-pr-<n>.log` (`0600`
file inside a `0700` directory) and automatically spawns `ava-review serve` one
time (`session.has_restarted = true`). If the restarted engine crashes again,
fails to spawn, or fails its handshake, the plugin stops restarting, marks the
session `[read-only]` in the panel and statusline, blocks further RPC mutations
with an actionable `:AvaReview close` / `:AvaReview open <n>` message, and leaves every open
diff buffer, stream buffer, and compose float intact. Crashes before
`session.ready` still run `forget` immediately so broken startups clean up their
tab.

**Why.** `ava-review serve` persists viewed marks, draft/queued GitHub state,
and local threads atomically under `$XDG_STATE_HOME/ava-review` on every mutation, so a
single transient failure can recover seamlessly by re-opening the store and
syncing. An unconditional restart loop on a deterministic panic or corrupt state
file would spam notifications, peg a CPU core, and flood disk logs, whereas
tearing down the tab on a second crash would destroy unsaved buffer edits or an
in-progress comment draft in the compose float.

**Consequences.** Transient mid-review crashes self-heal with one warning
pointing to `engine-pr-<n>.log`, while persistent crashes degrade cleanly to
`[read-only]` after at most two process exits. Startup protocol or version
mismatches still fail fast without retrying.

**Revisit when.** Reviewers want an in-place `:AvaReview reconnect` command to clear
`[read-only]` without closing and reopening the review tab.

## Root build.lua and plugin-local target/release/ava-review replace install.sh

**Decision.** `ava-review.nvim` removes `install.sh` and the `just install` recipe in
favor of a root `build.lua` hook (`lua/ava-review/build.lua`), plugin-local binary
resolution (`lua/ava-review/binary.lua` defaulting `config.binary = nil` to
`<plugin_root>/target/release/ava-review`), coding-agent `PATH` injection in
`lua/ava-review/agent.lua`, and `:checkhealth ava-review` (`lua/ava-review/health.lua`). `build.lua`
locates `cargo` across `PATH`, `$CARGO_HOME/bin`, and `~/.cargo/bin`, clears
cached `ava-review.build` and `ava-review.binary` entries in `package.loaded`, yields progress
only when running inside `lazy.nvim`'s `lazy.async` coroutine, and runs
`cargo build --release -p ava-review` with `cwd = plugin_root` without changing
Neovim's global working directory.

**Why.** A separate `./install.sh` step into `~/.local/bin` forced users and
dotfiles setups to maintain an out-of-band build script and drifted whenever
`:Lazy update` advanced the Lua plugin without rebuilding the Rust binary.
`lazy.nvim` natively executes `<plugin_root>/build.lua` on install, `:Lazy
update`, and `:Lazy build ava-review.nvim`, keeping the Lua frontend and compiled
`ava-review` binary in lockstep inside one checkout. Prepending
`<plugin_root>/target/release` to `PATH` inside `:AvaReview agent` terminals lets
coding agents invoke `ava-review guide`, `ava-review threads`, `ava-review
reply`, and `ava-review prepass-write` by bare name without writing anything to
`~/.local/bin`, while GUI Neovim sessions without shell `PATH` still find
rustup's `cargo` and `rustc` via `$CARGO_HOME/bin` or `~/.cargo/bin`.

**Consequences.** Adding `"AvandarLabs/ava-review.nvim"` to `lazy.nvim` installs and updates
the entire tool in one step, and `:checkhealth ava-review` verifies Neovim, the bundled
engine version, `git`, `gh`, and `cargo`. `ava-review` is no longer placed on
the user's interactive login shell `PATH` outside `:AvaReview agent` unless they add
it themselves, and `setup({ binary = ... })` remains available for test fixtures
and custom engine builds.

**Revisit when.** Prebuilt platform release binaries on GitHub Releases become
worth downloading in `build.lua` as a fast path for users without a local Rust
toolchain, falling back to `cargo build --release -p ava-review` when no
matching artifact exists.

## Declarative command schemas drive interactive TUI palettes and steppers

**Decision.** Both frontends describe their full command surface in declarative
schemas that render an interactive Command Palette and discriminant-first
steppers: in Neovim (`lua/ava-review/tui/schema.lua`, `lua/ava-review/tui/render.lua`,
`lua/ava-review/tui/wizard/`, and `lua/ava-review/commands/schema.lua`) for bare `:AvaReview` and
`:AvaReview open`, and in Rust (`crates/cli-tui` and `crates/ava-review/src/tui_schema/`)
for bare `ava-review` and missing-input subcommands on an interactive TTY.
`crates/cli-tui` lives outside `crates/review-*` so generic engine crates stay
UI-free and `crossterm` never enters `review-*`. Every command and option shows
a human-readable display label paired with `[<id>]`, reveals concise helper
text only underneath the currently hovered row in menus (and on every stepper
screen), orders discriminant booleans and enums before dependent steps via
`when` predicates, prunes abandoned branch answers on completion, and uses
Neovim-conventional Normal-vs-Insert keyboard controls (`j`/`k`/`h`/`l`/`gg`/`G`/`<Tab>`/`<S-Tab>`/`<CR>`/`q`/`<Esc>`
in menus and toggles; prefilled text input with `<S-Tab>` back, `<Tab>`/`<CR>`
validate & forward, and `<Esc>` to Normal mode).

**Why.** Remembering every subcommand name and flag slows down human reviewers,
while ad-hoc interactive prompts drift from the actual command surface and risk
hanging scripts or coding agents. Generating the palette, steppers, and
argument completions from one declarative schema per frontend keeps interactive
and non-interactive surfaces in lockstep. Hover-only helper text keeps menus
compact while still explaining every choice, discriminant-first branching skips
irrelevant follow-up steps, and Neovim modal keybindings feel native in both
the editor and the terminal.

**Consequences.** Every new or modified `:AvaReview` subcommand or `ava-review` CLI
option must update its declarative schema in the same change, enforced by
`crates/ava-review/src/tui_schema/tests/` and
`tests/lua/palette_and_open_picker_spec.lua`. A typed alias of an existing
command lives in `COMMAND_ALIASES` (`lua/ava-review/commands/schema.lua`), resolves to
that command before dispatch, and is not an extra palette entry.
`crates/cli-tui` adds `crossterm`
to the workspace strictly at the frontend layer, rendering to stderr inside an
RAII raw-mode guard and gating on `cli_tui::is_interactive_terminal()` so
pipes, CI jobs, and coding agents never hit interactive prompts.

**Revisit when.** A standalone terminal review UI needs richer shared TUI
widgets beyond palettes and linear discriminant-first steppers, or when
multiple Rust binaries reuse `crates/cli-tui` as a published crate.

## Blended background-only diff tints, stream Treesitter syntax, and direct `streamProgress` notifications

**Decision.** Diff readability and live loading feedback rely on two targeted
mechanisms:

1. **Background-only diff tints + per-file stream Treesitter highlighting.**
   `lua/ava-review/highlights.lua` computes `AvaReviewDiffAdd`, `AvaReviewDiffAddText`,
   `AvaReviewDiffDelete`, and `AvaReviewDiffDeleteText` with a soft `bg` blended onto the
   active colorscheme's `Normal.bg` (explicitly no `fg`, with dark/light
   fallbacks when `Normal.bg` is nil) and refreshes managed groups on
   `ColorScheme` without overwriting explicit user overrides. Split diff
   windows map `DiffAdd`/`DiffChange`/`DiffDelete`/`DiffText` to `AvaReviewDiff*`
   through window-local `winhighlight` (`lua/ava-review/views/diff/init.lua`) instead
   of mutating global Neovim diff highlight groups. In stream buffers,
   `lua/ava-review/views/stream/syntax.lua` parses each file's rendered code rows via
   `vim.treesitter.get_string_parser` and applies `@<capture>` extmarks at
   priority 90 beneath the background-only diff line (100) and word (110)
   extmarks.
2. **Direct `streamProgress` JSON-RPC notifications via a pure Rust callback.**
   `ReviewSession::stream_with_progress` (`crates/review-core/src/session/diffs.rs`)
   accepts a pure Rust callback `FnMut(usize, usize, &str)` invoked before
   reading files and after each file finishes. `crates/review-rpc/src/server.rs`
   handles `stream` requests with `stream_with_progress` and writes
   `streamProgress` JSON-RPC notifications (`{ "completed", "total", "path" }`)
   straight to stdio as each file finishes, before the `stream` response
   arrives, feeding the 4-stage loading view (`lua/ava-review/views/loading.lua`).

**Why.** Linking `AvaReviewDiff*` directly to `DiffAdd`/`DiffDelete` or setting
foreground colors washes out syntax highlighting on high-contrast themes and
varies wildly across colorschemes, while mutating global `DiffAdd` would affect
the user's non-Ava Review diff windows. Stream buffers hold multiple languages in one
`ava-review-stream` buffer, so per-file string parsing restores authentic Treesitter
syntax colors without breaking diff gutter alignment. On the engine side,
taking a callback in `review-core` and writing `streamProgress` directly in
`review-rpc` keeps `crates/review-*` strictly UI-free and avoids polluting
`review_model::Event` (which carries persisted session state transitions) with
transient per-file progress ticks.

**Consequences.** Both file diffs and stream buffers retain native syntax
contrast across dark and light colorschemes, and `:AvaReview open` shows immediate
stage and file-percentage feedback on large pull requests without waiting for
the entire `stream` response. Files without an installed Treesitter parser (or
over 5,000 stream rows) render cleanly without syntax highlighting, and
`streamProgress` is only emitted for `stream` calls on stdio.

**Revisit when.** Large multi-hundred-file streams need incremental chunked
rendering before `stream` finishes, or a second frontend needs `streamProgress`
exposed on a shared event bus rather than per-request callbacks.

## Self-contained native LSP file operations and local-only worktree file merging

**Decision.** Sidebar file creation, renaming, and moving combine two
self-contained layers with zero third-party plugin dependencies:

1. **Native Neovim LSP file operations (`lua/ava-review/lsp_files/`).**
   `lua/ava-review/lsp_files/` (`init.lua`, `clients.lua`, `buffers.lua`) drives
   `workspace/willRenameFiles`/`didRenameFiles` and
   `workspace/willCreateFiles`/`didCreateFiles` directly through Neovim's
   built-in `vim.lsp` API. Before renaming or creating, `clients.lua` checks
   workspace roots and server `fileOperations` glob filters, cold-starts an
   attached buffer for matching servers when none is attached yet, and waits
   for all `will*` edits with a configurable timeout. Any LSP failure or
   timeout pauses before mutating disk and prompts the user to either proceed
   without full import updates or cancel atomically. Case-only renames on
   case-insensitive filesystems such as APFS perform a two-step rename via a
   unique temporary sibling path (rolling back on step-2 failure), and
   `buffers.lua` snapshots dirty state before applying `WorkspaceEdit`s so
   previously clean buffers autosave while pre-dirty buffers warn instead of
   overwriting unsaved user work.
2. **Effective worktree file merging and `refreshWorktree` (`PROTOCOL_VERSION = 7`).**
   `crates/review-core/src/session/local_files.rs` merges GitHub's `saved.files`
   with local worktree changes since `merge_base` (`isLocalOnly: true` on
   `FileRow`), caching line counts by `(path, disk_digest)`. Comment validation
   splits by origin: local threads (`origin = "local"`) are allowed on both PR
   files and local-only files, whereas GitHub comments, `promoteThread`, and
   `suggestFromEdit` refuse local-only files until pushed to GitHub. Viewed
   state for local-only files persists in `local.json` (`localViewed`),
   transitions to `DISMISSED` when edited on disk, prunes when removed, and
   promotes into `queuedViewed` on sync once GitHub adopts the file. The
   stdio-only `refreshWorktree` RPC (accepting optional `renames`) immediately
   migrates local thread anchors and `localViewed` entries across file or
   directory renames, refreshes digests and `worktreeStatus`, and emits
   `threadsChanged` / `filesChanged` / `worktreeStatusChanged` without waiting
   for the 2-second watcher tick.

**Why.** Requiring an external file-explorer or LSP-file-operations plugin
would break out-of-the-box sidebar renames for reviewers who do not install
those plugins, and mutating disk after a partial or timed-out `willRenameFiles`
response leaves broken imports behind. Merging local-only worktree files in
`review-core` keeps the file list, diffs, viewed state, and comment rules
frontend-neutral so any future TUI shares the same semantics, while
`refreshWorktree` gives sidebar rename/create actions instant UI feedback and
preserves local review threads across path moves.

**Consequences.** Sidebar `r` and `a` update imports across attached LSP
servers and immediately reflect new, renamed, or moved files with `[local]`
badges in the panel and diffs. Local-only files stay clearly separated from
GitHub-backed review actions until `:AvaReview push` and sync promote them, and
`PROTOCOL_VERSION` advances to `7`.

**Revisit when.** Neovim ships a built-in high-level `vim.lsp.fs` file
operations helper with cold-start attach and atomic error prompts, or when
reviewers want sidebar delete (`d`) with `workspace/willDeleteFiles` support.

## Unified local worktree review with in-place PR upgrade (`PROTOCOL_VERSION = 8`)

**Decision.** Local worktree reviews (`:AvaReview local [base]`, with `:AvaReview self [base]` as an Ex alias not shown in the Command Palette, and `ava-review serve --local`)
run inside the same `ReviewSession` facade via `SessionTarget::{Pr, Local}`
rather than a separate session type or engine binary:

1. **Active PR auto-detection vs explicit base precedence.** Bare `:AvaReview local`
   (and `ava-review local`) probes GitHub via `gh pr view` in the current
   worktree and attaches directly to an open PR in-place (no duplicate checkout
   worktree). Supplying an explicit `--base <ref>` (for example `:AvaReview local HEAD`)
   or `--no-pr` bypasses PR detection and stays local-only against that ref.
2. **Fork and non-GitHub safety.** `GhForge::new` receives `Some(repo)` only
   when the user explicitly passed `--repo`, never the `origin`-inferred
   repository name, so `gh` resolves upstream PRs on forks and classifies
   non-GitHub remotes as `Ok(None)`. Once linked, `Forge::pin_repo` pins
   subsequent polls to the linked PR's `owner/repo`.
3. **In-place mid-session upgrade and crash-safe retargeting.** Calling
   `:AvaReview sync` in an unlinked local session probes `current_branch_pr()`,
   fetches the PR snapshot before touching disk, retargets `FsStore` from the
   local state directory to `pr-<N>/` (migrating `rounds.jsonl` and merging any
   preexisting PR snapshot while renumbering colliding `loc-*` IDs), keeps
   locally `VIEWED` files authoritative by promoting them to `queued_viewed`
   and pushing `setViewed(path, true)` to GitHub, and retires old local state
   files only after `pr-<N>/` is durably saved (`finalize_retarget`) while
   preserving the still-bound Unix domain socket (`AVA_REVIEW_SOCKET`) for any running
   coding-agent terminal.

**Why.** Preserving the live `ava-review serve` process and `AVA_REVIEW_SOCKET` across
a mid-session local-to-PR upgrade means an active `:AvaReview agent` terminal never
loses its socket or needs restarting when a branch is published as a PR. Keeping
all local-mode rules, viewed promotion, and GitHub-only refusals inside
`review-core` preserves the frontend-neutral dependency rule.

**Consequences.** Every GitHub-only operation (GitHub comments, `promoteThread`,
`:AvaReview suggest`, `:AvaReview submit`, `:AvaReview push`, `retryMessage`,
`prepareConflictResolution`, and 60-second background GitHub polling) is
cleanly gated while unlinked, and `PROTOCOL_VERSION` advances to `8` alongside
release `0.7.0`.

**Revisit when.** Reviewers want to switch between multiple open PRs targeting
different base branches from the same worktree without closing the tab first.

## Reusing existing PR worktrees and fast-forwarding behind `HEAD` on reopen

**Decision.** Before `ava-review checkout` invokes `gh pr checkout` or a custom
`worktree_cmd`, `find_existing_pr_worktree` scans `git worktree list --porcelain`
(preferring the `worktree` path saved in `session.json`) for any non-bare
worktree already checked out on `pr-<N>` or, for same-repository PRs, the PR's
`head_ref`. When a matching worktree exists, `checkout` returns it directly.
On the session's first `sync()`, `ReviewSession::apply_pull` also compares local
`HEAD` against `pr.head_sha` once (`has_checked_reopen_head`) so a reused
worktree that fell behind while closed runs `fast_forward_to` (nonce-pinned
auto-stash `--ff-only`, keeping the stash and opening the Resolve/Agent prompt
on `RestoreConflict`, and leaving `AheadOfTarget`/`Diverged` untouched without
repeating warnings on subsequent 60-second polls).

**Why.** Reopening a closed review or an already checked-out PR branch should
not re-run slow checkout commands or create duplicate worktrees, while dirty
edits from a prior review session must stay safe when pulling new commits.

**Consequences.** Cross-repository (fork) PRs only match `pr-<N>` (not `head_ref`
alone) to avoid colliding with an unrelated local branch of the same name.
State continues to live under `$XDG_STATE_HOME/ava-review/` (`session.json`), never in
`~/.config/`.

## Non-repository picker, managed clone cache, and global gh auth recovery (`PROTOCOL_VERSION = 9`)

**Decision.** Opening `:AvaReview` (or bare `:AvaReview open`) outside a git repository
runs an engine-backed GitHub discovery flow before the Command Palette, clones
picked repositories into a managed XDG cache on demand, and routes every `gh`
authentication failure across the plugin through a single structured recovery
controller:

1. **Managed clone cache under XDG cache.** When `ava-review checkout --pr <n>
   --repo <owner/name>` runs outside any local git repository,
   `review-workspace-git::cache::ensure_managed_clone` clones `<owner>/<repo>`
   into `$XDG_CACHE_HOME/ava-review/repos/<owner>/<repo>` (default
   `~/.cache/ava-review/repos/<owner>/<repo>`) using `gh repo clone` and reuses the
   existing PR worktree path convention beside it
   (`<repo>-worktrees/pr-<n>`). Validating both owner/repo segments and an
   existing cache checkout's `origin` URL prevents cache collisions or
   traversal.
2. **Structured auth signaling in Rust and single-flight recovery in Lua.**
   `review-core::auth` defines `ForgeAuthError`, `AUTH_EXIT_CODE = 3`, and
   `is_gh_auth_failure_text` so every `gh` call (`review-forge-github` and
   `review-workspace-git`) classifies missing or expired credentials once in
   Rust rather than via ad-hoc Lua string matching. CLI subcommands exit `3`;
   JSON-RPC returns `-32001` (`AUTH_REQUIRED`) and `Event::SyncFailed` carries
   `authRequired` and `isBackground` (with background poller ticks calling
   `sync_background` / `flush_queued_background` so the first background auth
   failure can prompt once and subsequent background ticks stay suppressed
   after the reviewer declines until an explicit foreground action clears
   suppression). `lua/ava-review/auth`
   coalesces concurrent auth prompts behind a single floating modal (keyboard
   and `<LeftMouse>` clickable), launches `gh auth login` in a floating
   terminal, verifies completion via `gh auth status`, and replays all queued
   callers automatically.
3. **Synchronous `.git` check, multi-repo buffer keys, and draft safety.**
   `ava-review.repo_picker.is_git_repo` uses synchronous upward `vim.fs.find(".git")`
   (matching standard repos and linked worktrees with zero subprocess latency).
   Because a reviewer outside a git repo can open PR `#42` in two different
   repositories simultaneously, `session.buf_key` preserves bare `<n>` for the
   first open PR and disambiguates colliding `ava-review://` buffer URIs as
   `<sanitized-owner-repo>-<n>` (falling back to `<n>-tab<tab>`),
   `pending_by_key` keys in-flight checkouts by `(repo, number)`, and
   `ava-review.comments.compose` preserves unsaved comment text if authentication is
   canceled.

**Why.** Keeping GitHub discovery (`ava-review owners`, `ava-review repos`) and
auth error classification in Rust preserves the frontend-neutral dependency
rule so future frontends reuse the exact same contract. Checking out into an
XDG cache keeps the user's current working directory clean while giving
`GitWorkspace` a real local clone and worktree for diffs, edits, and coding
agents. Single-flight auth recovery avoids cascading modals when multiple
requests fail simultaneously after a token expires.

**Consequences.** `PROTOCOL_VERSION` advances to `9` alongside release `0.8.0`.
In non-repo mode, `:AvaReview local` is visually muted in the Command Palette because
it requires a local git checkout, and pressing `h`/`<Left>`/`<S-Tab>` in the
scoped Command Palette steps back to the repository picker. Foreground comment
and review mutations return `-32001` immediately without queueing an optimistic
operation or mutating a `Failed` message into `Queued`, so retrying after
`gh auth login` cleanly re-runs the action; `setViewed` retains its optimistic
local contract (keeping the mark queued) while emitting
`Event::SyncFailed { authRequired: true, isBackground: false }` so the user is
prompted and a post-login sync flushes the queued mark.

**Revisit when.** Reviewers need multi-host GitHub Enterprise support (where
cache directories and `gh auth login --hostname` would key on forge host) or
want a `:AvaReview cache clean` command to prune old managed clones.

## Contrast-aware OKLCH foreground lifting on diff lines

**Decision.** Foreground legibility over the brighter `AvaReviewDiffAdd`/`AvaReviewDiffDelete`
background tints is solved in Lua (`lua/ava-review/highlights/contrast.lua`,
`lua/ava-review/highlights/init.lua`, `lua/ava-review/views/stream/syntax.lua`,
`lua/ava-review/views/diff/contrast.lua`, and `lua/ava-review/render/overlay.lua`) by lazily
deriving colorscheme-aware companion highlight groups (`AvaReviewDiffAddFg_*` and
`AvaReviewDiffDeleteFg_*`) in perceptual OKLCH space:

1. **Hue-locked OKLCH adjustment with same-hue guard.** Each source group's
   resolved `fg` is converted to OKLCH, lifted away from the active diff
   background (lighter on dark themes, darker on light themes) to compensate
   for the background's lightness shift from `Normal.bg`, given a smooth extra
   boost when a chromatic foreground's hue falls within 50 degrees of the
   green/red diff tint, and binary-searched in chroma into the sRGB gamut at
   fixed `(L, H)` so syntax hues stay faithful without washing out bright
   tokens to white.
2. **Background-only diff groups stay untouched.** `AvaReviewDiffAdd`,
   `AvaReviewDiffAddText`, `AvaReviewDiffDelete`, and `AvaReviewDiffDeleteText` continue to omit
   `fg`. Derived groups copy text styles (`bold`, `italic`, `undercurl`, etc.),
   omit `bg`, skip `bg`-only and `reverse = true` sources, read the active diff
   `bg` (honoring custom user overrides), and refresh (or relink back to their
   source if `fg` disappears) automatically on `ColorScheme`.
3. **Direct swap in the stream; viewport decoration provider in file diffs.**
   The diff stream swaps syntax extmarks directly during `syntax.apply`
   (priority 85 `Normal` fallback, priority 90 contrast-adjusted Treesitter),
   adding zero scroll overhead. Unified file overlays and split `:diffthis`
   windows share one `nvim_set_decoration_provider` gated strictly to active
   `ava-review` diff windows (`on_start` returns `false` when none are open; `on_win`
   emits `ephemeral = true` marks for visible diff lines up to 1,000 bytes at
   priorities 45 `Normal`, 115 Treesitter, and 135 LSP semantic tokens, using
   `nvim_win_call` + `diff_hlID` for split windows). Unified removed virtual
   lines reuse `collect_line_spans` and `{ bg_group, fg_group }` chunk arrays.

**Why.** Neovim has no render-time foreground brightness or contrast shader.
Setting `fg` directly on `AvaReviewDiff*` would override syntax colors; a flat RGB
brightness multiplier clips bright tokens, shifts hues, and fails on dim
comments and light themes; per-column `vim.inspect_pos` stutters on scroll.
Lazy per-group OKLCH derivation costs under 1 ms per colorscheme and keeps
real-buffer redraw work bounded to visible diff lines in active `ava-review` windows.

**Consequences.** Legacy regex `:syntax` tokens (priority 50) in real file
buffers without Treesitter are preserved untouched rather than inspected per
column, while uncaptured `Normal` text still lifts at priority 45. Diagnostics
(150) and user/search highlights (200) remain above all contrast overrides.

**Revisit when.** Neovim exposes a native highlight contrast/blend modifier or
reviewers ask for configurable contrast strength in `setup()`.

## Neovim Command Palette shows only currently executable commands and options

**Decision.** Bare `:AvaReview` (`<leader>a`) filters out every command that cannot
execute in the current tab state, repository context, and cursor view instead of
rendering unavailable commands dimmed in `AvaReviewMuted`. `lua/ava-review/tui/schema.lua`
exposes pure `is_command_executable`, `get_active_commands`, and
`get_active_options_from_step` predicates combining `requires_session`,
`requires_git_repo`, and optional `when` functions on commands and select
options. `lua/ava-review/init.lua` captures tab/view context (`has_session`,
`has_pending_tab`, `is_read_only`, `is_linked_pr`, `has_cached_conversation`,
`local_unsent_count`, `is_on_diff_line`, `can_comment_file`,
`is_in_changed_worktree_file`), `lua/ava-review/tui/wizard/palette.lua` and
`lua/ava-review/tui/render.lua` operate strictly on the filtered executable list with
no dimmed label branch, and `lua/ava-review/tui/wizard/step_menu.lua` filters select
options (so `:AvaReview comment` on a stream file header shows only `[file]`).

**Why.** Dimming unavailable palette entries in `AvaReviewMuted` while leaving
available ones in normal text and the hovered entry in `AvaReviewTitle` looked like an
unexplained visual hierarchy rather than a disabled state, and still allowed
selecting non-executable items only to hit an error. Showing only actions that
can run right now keeps the menu focused, consistent, and immediately readable.
`:AvaReview send` hides when `localUnsentCount == 0` because that count updates
synchronously on every local thread change, whereas `:AvaReview push` remains visible
in linked PR sessions because `worktreeStatus.ahead` polls every 2 seconds and
could briefly hide `push` immediately after a terminal commit.

**Consequences.** Direct `:AvaReview <subcommand>` execution and command-line tab
completion remain available for all 16 subcommands, preserving full Schema-to-TUI
and scriptability parity. Pending checkout tabs open the palette directly
without bouncing to the repo picker so `:AvaReview close` stays reachable while
loading. Unselected palette command labels always use normal text and the
hovered label uses `AvaReviewTitle`.

**Revisit when.** Reviewers ask for a toggle inside the palette to inspect
unavailable commands with inline reasons for why each is disabled.

## VS Code-style type-to-filter Command Palette in Neovim and CLI

**Decision.** Both the Neovim `:AvaReview` Command Palette and the Rust CLI
`ava-review` Command Palette open ready to type and fuzzy-filter commands by
`label` and `[id]`, using a shared deterministic subsequence scorer
(`lua/ava-review/tui/fuzzy.lua` and `crates/cli-tui/src/state/fuzzy.rs`). In Neovim,
the palette renders as a stacked two-window floating modal (a 1-line editable
prompt window on top in Insert mode plus a read-only scrollable results window
below) where `<C-j>`/`<Down>` and `<C-k>`/`<Up>` move selection, `<C-u>` clears
the entire filter line regardless of Insert-start position, `<CR>`/`<Tab>`
confirm, `<C-c>` closes the palette immediately from Insert or Normal mode,
and `<Esc>` drops to Normal mode before `<Esc>` or `q` closes. In
`cli-tui`, `KeyMode::Palette` routes printable typing to `PaletteState`'s filter
query, `Ctrl+j`/`Ctrl+k` to list navigation, and `Ctrl+u` to `KeyAction::ClearLine`.

**Why.** Scanning a 16-command menu with `j`/`k` is slower than typing 2-4
letters to jump straight to a command. A stacked two-window modal in Neovim
preserves native scrolling and `cursorline` on small viewports while preventing
Insert-mode edits from corrupting command rows, and keeping `<Esc>` -> Normal
mode preserves Neovim modal muscle memory consistent with `:AvaReview` text steps.

**Consequences.** Wizard stepper menus (`select`, `toggle`, `async_select`) keep
their existing Normal-mode navigation unchanged, while both top-level Command
Palettes share identical fuzzy ranking and `Ctrl+j`/`Ctrl+k`/`Ctrl+u` controls
with zero external fuzzy-finder dependencies.

**Revisit when.** Users ask for type-to-filter inside long async pickers such as
`:AvaReview open` PR lists or repository pickers.

## Built-in `:terminal` with on-demand `toggleterm.nvim` hooks, hybrid cold/warm auto-submit, and confirmed review shortcuts

**Decision.** Interactive coding-agent orchestration (`lua/ava-review/agent/{init,command,window,terminal,delivery}.lua`) and review shortcuts (`gS`, `gs`, `<leader>A`) follow three coordinated rules:

1. **Built-in `:terminal` enhanced by on-demand `toggleterm.nvim` hooks (without `Terminal:new`).**
   `ava-review.agent.terminal` spawns the agent through `vim.fn.jobstart(argv, { term = true })` with `bufhidden = "hide"`, defaults to a ~40% right vertical split (`agent_direction = "vertical"`, `agent_width = nil`, with `"horizontal"`, `"float"`, and `"tab"` also supported), and lazily loads `toggleterm.nvim` on demand (`agent_load_toggleterm = true`) before spawning so user `TermOpen` (`pattern = "*"`) mappings, `toggleterm.ui.hl_term()` shading, and a buffer-local hide override for `toggleterm`'s `open_mapping` attach automatically. `WinClosed` clears `agent_state.win` without stopping the job, and `<leader>A` / `:AvaReview agent` handles both in-tab splits and dedicated breakout tabs cleanly.
2. **Hybrid cold-start CLI `-- <prompt>`, default message queueing (`agent_queue_messages = true`), and readiness-gated Vim-mode-safe warm PTY delivery.**
   `ava-review.agent.command` parses string/flag or argv-list `claude_cmd` / `codex_cmd` values and passes `-- <prompt>` directly in argv on cold Claude launches (`<= 32768` bytes), eliminating startup PTY boot races. When `agent_queue_messages` is enabled (the default), Codex launches append `-c 'tui.keymap.composer.queue=["enter","tab"]'` and `-c 'tui.keymap.composer.submit=["ctrl-enter","ctrl-x ctrl-s"]'` before `resume` so manual `Enter` and `Tab` both queue (submitting normally when idle) while `Ctrl+Enter` / `Ctrl+X Ctrl+S` steer and run idle `!` shell commands, overriding `~/.codex/config.toml`; both flags are omitted whenever `agent_queue_messages = false` or `codex_cmd` already passes any `-c`/`--config` override for `tui.keymap.composer` or `tui.keymap` (preventing Codex ambiguous-binding errors). Because Claude Code v2.1.330 exposes no CLI flag, `--settings` key, or env var for queueing or keybindings, Claude manual `Enter` queueing stays in `~/.claude/keybindings.json`, while warm PTY dispatches in `ava-review.agent.delivery` gate writes on `\x1b[?2004h` observed in `on_stdout` (with a bounded fallback timer), detect `"editorMode": "vim"` from `$CLAUDE_CONFIG_DIR/settings.json` or `~/.claude/settings.json`, emit `<Esc>` only when the terminal's bottom status lines show `-- VISUAL` (never in `NORMAL` mode where Claude treats `<Esc>` as clear/cancel), wait for paste settlement (`>= 350 ms` for Claude), and compute submit bytes through `get_submit_bytes_from_config`: chorded `\24` + 50 ms + `\r` (`Ctrl+X Enter`, Claude Code's `chat:queueSubmit`, v2.1.247+) for Claude and `\t` for Codex when `agent_queue_messages` is enabled, or plain `\r` for both when `agent_queue_messages = false`.
3. **Review-wide `gS`, `gs`, and `<leader>A` shortcuts with mandatory confirmation dialogs.**
   `ava-review.bind_session_keys` binds `gS` (`<Plug>(ava-review-send-agent)`), `gs` (`<Plug>(ava-review-submit-review)`), and `<leader>A` (`<Plug>(ava-review-toggle-agent)`) across diff, split base, stream, panel, and conversation buffers. Both `gS` / `:AvaReview send` and final submission inside `:AvaReview submit` route through `ava-review.views.confirm` displaying the exact item count (and action/summary for GitHub reviews) before executing; `gS` preserves cursor focus in the active review buffer while scrolling the agent terminal to the bottom.

**Why.** Upstream `toggleterm.nvim`'s `ui.find_open_windows()` scans all tabs for `filetype == "toggleterm"` or `toggle_number` without excluding `hidden = true`, which causes `:ToggleTerm` (`<leader>t`) to become a silent no-op whenever a hidden `Terminal:new` split is visible, while `termopen` truncates command buffer names at 4095 bytes (stripping `;#toggleterm#<id>` on large prompts). Using Neovim's built-in `:terminal` plus on-demand `toggleterm.nvim` loading delivers all user terminal bindings and shading with zero monkey-patching and complete `<leader>t` isolation. Passing cold-start prompts via `-- <prompt>` avoids Claude Code's 1-2 s startup paste-ingestion race where early `\r` bytes arrive in the same read chunk as bracketed paste.

**Consequences.** Zero Rust or protocol changes are needed (`PROTOCOL_VERSION` stays `9`). Closing the agent split via `:q`, `<C-q>`, `<M-q>`, `<C-w>c`, `<C-\>`, or `<leader>A` hides only the window while Claude keeps running; only `:AvaReview close` or exiting the CLI stops the process. Neither `gS` nor `gs` can send anything without explicit confirmation stating how many threads or draft comments will be sent.

**Revisit when.** Upstream `toggleterm.nvim` filters `hidden = true` terminals in `ui.find_open_windows()`, or coding agent CLIs expose a structured non-PTY prompt submission channel for live interactive sessions.

## Batched directory viewed toggling, single-line stream folds, and next-file advancement (`PROTOCOL_VERSION = 10`)

**Decision.** Directory-level viewed toggling (`v` / `gv`), single-line
collapsed viewed files in the full branch diff view, and returning to full diff
view (`gF`, `:AvaReview full`, conditional `"Full Branch Diff"` palette entry) follow
three coordinated rules:

1. **Batched engine + parameterized aliased GraphQL (`PROTOCOL_VERSION = 10`).**
   `setViewed` accepts either `{ "path": string, "viewed": bool }` or
   `{ "paths": string[], "viewed": bool }`. `ReviewSession::set_viewed_paths`
   validates every path atomically before mutating state, skips remote calls
   for linked PR files already in the target state, updates `[local]` files in
   `local.json`, calls `Forge::set_viewed_many` (which packs up to 50 aliased
   `markFileAsViewed`/`unmarkFileAsViewed` mutations per GraphQL request using
   strictly parameterized `$p0`, `$p1`, ... variables), saves once, and emits a
   single `viewedChanged` event.
2. **Header-inclusive manual folding with virtual-text `foldtext()`.**
   In `ava-review.render.stream`, every file with at least one body row emits a
   header-inclusive fold range (`{ first = header_line, last = body_end, closed }`),
   with `closed = true` for viewed files and `closed = false` for unviewed or
   dismissed files (omitting header-only files). Stream windows set local
   `foldminlines = 0`, `fillchars` with `fold: `, and `foldtext()` returning
   `{ { vim.fn.strtrans(getline(v:foldstart):gsub("^▾", "▸")), "AvaReviewFileHeader" } }`
   so any collapsed file renders as one clean `▸ ...` line with no `+-- N lines`
   banner while keeping `h`/`<Left>` (on file headers, retaining normal horizontal
   movement inside file contents), `l`/`<Right>` (on closed folds), and
   `zo`/`zc`/`za` synchronized across split stream panes, preserving window view
   across redraws, and restoring prior window options when opening a real file.
3. **Auto-advance to next unviewed file and conditional full-diff navigation.**
   Marking a file viewed (via `gv` in single-file editor/base buffers, `v`/`gv`
   in the stream, or `v` in the sidebar while that single file is open)
   automatically advances to the next unviewed file in tree display order (with
   wrap-around), or opens the full branch diff view with `"all files viewed"`
   when none remain; unmarking keeps focus on the current file. The `"Full
   Branch Diff"` (`[stream]`) palette entry hides via `command.when(context)`
   while `stream.is_visible(session)` is true, while `gF` (tab-aware on
   unchanged worktree buffers) and `:AvaReview full` always return to the full diff.

**Why.** Looping single-file `setViewed` calls from Lua would spawn N
sequential `gh` subprocesses, save 4 JSON files N times, and trigger N full
stream recomputations on a directory toggle. Folding from the header line with
virtual-text `foldtext()` removes visual noise from collapsed files without
losing `zo` inspection or file-header `]f`/`[f` navigation. Advancing away from
a newly viewed file keeps reviewers moving forward through a PR without extra
keystrokes.

**Consequences.** `PROTOCOL_VERSION` advances to `10`, and toggling a directory
containing both pushed PR files and `[local]` files repaints the sidebar and
visible full diff view once.

**Revisit when.** GitHub introduces a native multi-path `markFilesAsViewed`
GraphQL mutation, or a second frontend needs server-driven directory prefix
expansion directly over RPC.

## Collapsed sidebar directories are local review state

**Decision.** The set of collapsed sidebar directories lives in `local.json`
(`collapsedDirs`) and on every `SessionView`. Each directory and subdirectory
owns an independent collapse entry: collapsing a parent hides its subtree
without modifying child collapse state, so expanding the parent later restores
each child directory's saved state. Auto-expanding removes only the ancestor
directories needed to reveal a file that newly transitions to `DISMISSED`:
either during a successful GitHub pull (when both the forge snapshot and
reconciled state are `DISMISSED` and the previously saved state was not
`DISMISSED`), or when a local disk edit transitions a previously `VIEWED`
local-only file to `DISMISSED`. Re-collapsing a directory that already contains
a `DISMISSED` file stays collapsed across restarts and future syncs or edits;
`UNVIEWED` files, `setViewed`, a queued mark that overrides GitHub, and a failed
pull do not expand anything. Empty collapsed paths are pruned on sync only once
local worktree files have been scanned, and joined lone-child directory rows
honor collapsed intermediate prefixes (clearing swallowed prefixes on expand).

**Why.** Viewed files and local threads already survive a restart. Collapse
was process memory, so every directory opened again. Reopening on unchanged
`DISMISSED` files or `UNVIEWED` files throws away a collapse the reviewer
intentionally made, while expanding only the direct ancestor chain of a newly
dismissed file surfaces code that must be re-reviewed without expanding
unrelated collapsed subdirectories.

**Consequences.** `PROTOCOL_VERSION` advances to `11`. `setCollapsed` is
stdio-only and redraws only the sidebar panel without opening or refreshing the
diff stream. Renames rewrite the paths. Linking a local review unions the two
sets while preserving preexisting PR file states so already-dismissed or
unviewed files do not spuriously expand collapsed directories.

**Revisit when.** A second frontend draws the file tree and needs its own
collapse set per client instead of one set per review.

## The sidebar unviewed filter is session memory

**Decision.** `u` in the sidebar (or clicking the `filter: [u] all files` /
`filter: [u] unviewed only` pill in the sidebar header) toggles a filter that
shows changed files still needing review (`UNVIEWED` and `DISMISSED`) and
directories that contain one. The flag lives on the open review session.
Closing the sidebar with `gP` keeps it. Ending the session clears it. It is not
stored in `local.json` and it is not a `:AvaReview` command.

**Why.** The filter is a lens for the rest of this pass, not review state.
Collapse is remembered because it is how the reviewer organized the tree.
Remembering the lens would hide reviewed files on the next launch with no
fresh signal that the filter was still on. Using `u` instead of `gu` avoids
Neovim's built-in `gu` lowercase operator (`E21` on a `nomodifiable` buffer)
and matches the sidebar's other single-key actions (`v`, `o`, `r`, `a`, `?`).
A dedicated header pill keeps the toggle discoverable and visible even in
narrow sidebars.

**Consequences.** A redraw and a sidebar toggle keep the same rows. A new
session starts with the full tree. The header filter line says
`filter: [u] all files` when off and `filter: [u] unviewed only` (highlighted
with `AvaReviewHunk`) while on, and the tree says `all files viewed` when nothing
remains.

**Revisit when.** Reviewers want the lens remembered per pull request.

## Conversation comments are extmark cards with a `statuscolumn` rail

**Decision.** The Diff summary + Conversation buffer keeps comment bodies as
Markdown lines. Each message is a card: a real header line
(`@login · time (edited) · tags`, `↳ ` on replies) plus blank spacer, note,
reaction, and bottom-edge lines. Card backgrounds and the top and bottom rules
are extmarks, notes (`syncError`, the recoverable-body hint) and reactions are
inline virtual text on blank lines, and the left rail is a window-local
`statuscolumn` that reads a per-line card map. A reply card nests by its rail,
not its text (see "Reply cards nest by their rail, and card lines are painted
background-only", which superseded the first design's indented and reflowed
reply text). The ASCII box (`build_box_lines`) is gone.

**Why.** The box was buffer text in a Markdown buffer: `|` rows parsed as
tables, `____` as thematic breaks, and hard wrapping split lines, so tables and
links inside comments broke. Extmarks are invisible to the parser. A
`statuscolumn` is evaluated per screen row (`v:virtnum`), so wrapped rows keep
the rail at the card's indent, and render-markdown's table borders stay
aligned. Header tags
are bracket-free buffer text because end-of-line virtual text is clipped at the
window edge and Markdown conceals `[...]` (a bot's `name[bot]` shows as
`name (bot)`).

**Consequences.** Repaints (a `threadsChanged` refresh, or a redraw of the
rules after the terminal grew) keep the cursor on its message; outside every
message it keeps its offset after the nearest preceding message, or stays on
the footer, so it never drifts into another card. The top and bottom rules run
`columns` cells and the window clips them, so the view redraws its cached
threads on `VimResized` (and on `BufWinEnter` after the terminal grew while the
buffer was hidden) only when `columns` grew past the painted rule width; a
shrink redraws nothing. Card text keeps `Normal`'s foreground on the card
background, so a colorscheme whose float background contrasts poorly with it
may need `AvaReviewCommentCard` overridden. The card options are set with
`scope = "local"`, which Neovim keeps per buffer in a window, so files and
diffs shown later in the main window keep their own. A background-only
`CursorLine` is drawn beneath the card background, so while `cursorline` is set the gutter draws the cursor line's rail heavy
(`┃`, `┎`). A `statuscolumn` item takes one highlight group, so
`AvaReviewCommentGutter` and `AvaReviewCommentReplyGutter` are derived from the rail and
card groups on every `define_highlights` (which runs on `ColorScheme`), as are
the background-only card line groups. They are not user-overridable: users
restyle cards through the four source groups
`AvaReviewCommentCard`, `AvaReviewCommentReplyCard`, `AvaReviewCommentRail`, and
`AvaReviewCommentReplyRail`. The rail's box-drawing characters assume
`ambiwidth=single`. A body's (or the PR description's) unclosed code fence is
closed, and an unclosed raw `<pre>`, `<textarea>`, `<script>`, or `<style>`
block (opener indented up to three spaces, as in CommonMark) gets its closing
tag. Either closer keeps the opener's indent, so a block inside a list item
ends inside that item: an unindented `</pre>` would end the item instead and
start a new HTML block, so neither block can swallow later cards. Link
reference definitions that no link in the same comment body uses (bots append
them: Vercel's `[vc]: #...` base64 blob wraps into several rows, Supabase adds
`[supa]:...`) are dropped when the body is rendered, since GitHub never shows a
definition and the Markdown buffer would draw it as raw text. A referenced
definition stays because render-markdown needs it to resolve the link. Only
single-line definitions are recognized and labels match case-insensitively
with whitespace collapsed. Every uncertain case keeps the text: a line inside
fenced code (including a fence opened on a list item line), a raw HTML block, a
`$$` math block, or an HTML comment (from `<!--` to `-->`, across lines, as
`render_body` strips them) is never removed, and neither is a definition right
after paragraph text (which it cannot interrupt), one holding `-->`, one with a
bare destination whose parentheses do not balance, one whose label ends in an
escaped `]` or holds non-ASCII characters (`string.lower` folds ASCII only),
or one followed by a title or an indented line, or an indented one followed by
any text (a lazy list continuation). Known limits, all of which keep text: a
definition spread over several lines is never removed, any `[...]` in the body
outside a removable definition (inline link text, code, math, or comments)
counts as a use, and a `<!--` inside inline code is read as an opened comment,
which keeps the definitions after it. The PR description is not rendered
through `render_body`, so its definitions stay.

**Revisit when.** A second frontend draws the conversation.

## Reply cards nest by their rail, and card lines are painted background-only

**Decision.** Reply text starts at the same column as root text. A reply card
shows its nesting only in the five-cell gutter: its rail, top corner, and
bottom edge sit two cells right (`  ╭─ ` before the `↳ @login` header,
`  │  ` beside body lines and every wrapped row or virtual line, `  ╰──`
continued by the bottom rule), in the reply rail color. Reply bodies are
rendered exactly like root bodies: no inline padding, no reflow, and no blank
line added before tables. Card lines are painted with derived background-only
groups (`AvaReviewCommentCardLine`, `AvaReviewCommentReplyCardLine`) that copy only the
background of the source groups `AvaReviewCommentCard` and `AvaReviewCommentReplyCard`.

**Why.** The first design shifted reply text two cells with inline
`virt_text` padding at column 0 and reflowed long reply lines so they would not
wrap. Neovim does not repeat inline padding on soft-wrapped rows, and
render-markdown's virtual lines (rows wider than the window that it conceals
and redraws, and wrapped-cell tables) ignore it, so wide tables, long quotes,
and long URLs in replies broke two cells left of the rest of the reply. Reflow
could not fix those cases (it keeps tables, quotes, and single long tokens
whole) and cost a lot: a Markdown-aware line splitter, table separation,
window width measuring, and a relayout on every resize. Neovim 0.12 has no
per-line continuation indent besides leading buffer whitespace, which would
change the Markdown, so the only alignment that holds on every row is the one
the `statuscolumn` already draws, hence the choice to nest replies by their
rail rather than their text. For colors, a `line_hl_group` applies its
foreground over every character of the line, so a card group
linked to `NormalFloat` (which sets a foreground) flattened the header's
`AvaReviewAuthor` and `AvaReviewMuted` spans and Markdown foreground colors into the plain
body color. Painting lines with a background-only copy keeps every span's
foreground while the source groups stay the one place users restyle cards.

**Consequences.** The nesting is only two cells of gutter, so it is quieter
than the shifted text was; the reply rail color and the `↳` marker carry the
rest. Reply text, tables, quotes, and render-markdown's virtual lines line up
with root text on every row, and reply lines stay as their author wrote them
(yanking a reply copies its real lines). Card text no longer depends on the
window width, so a window resize repaints nothing. The derived card line
groups are recomputed on every `define_highlights` and `ColorScheme`, like the
gutter groups, and are not user-overridable.

**Revisit when.** Neovim gains a per-line continuation indent (for example
`breakindent` counting inline virtual text) and the reply text indent is
wanted again.

## Four-tier Neovim shortcut convention

**Decision.** Neovim keybindings in `ava-review.nvim` follow a binding four-tier
convention codified in `AGENTS.md`: (1) editable review buffers and review-wide
session defaults (`M.defaults.keys` in `lua/ava-review/init.lua`, wired via
`lua/ava-review/keymaps.lua` to `<Plug>(ava-review-*)` mappings in `plugin/ava-review.lua`) use
`g`-prefixed shortcuts (`gc`, `gC`, `gf`, `gp`, `gm`, `gF`, `gv`, `gt`, `gS`, `gs`,
`gP`; never `gg`), with standard Vim bracket-jump pairs (`]x` / `[x`, currently
`]t` / `[t`) as the only non-`g` editor navigation exception and explicitly
approved global tab-aware built-in window-command overrides (currently
`reset_layout = "<C-w>="`, passing straight through to native `<C-w>=` outside
review tabs); (2) `<leader>`
defaults are reserved strictly for top-level panel/modal openers explicitly
requested by the user (Command Palette and Agent Panel:
`palette = "<leader>a"` and `toggle_agent = "<leader>A"`); (3) read-only non-editing surfaces
(`modifiable = false`: sidebar panel, diff stream, PR conversation, thread
popup, cheatsheet, confirm/auth modals, submit preview, wizard menus) allow
bare single-character shortcuts (`v`, `o`, `u`, `r`, `a`, `c`, `e`, `d`, `R`,
`p`, `s`, `+`, `X`, `?`, `q`, `1`/`2`/`3`, `j`/`k`/`h`/`l`) alongside Vim
fold/bracket jumps, review-wide `g`-prefixed keys, and explicitly approved
configurable diff-sidebar-only open shortcuts (`panel_open_tab = "<C-t>"`,
`panel_open_vsplit = "<C-v>"`, `panel_open_split = "<C-x>"` via
`<Plug>(ava-review-panel-open-*)`, never bound in editable buffers); and (4) actions inside
modals and editable text-input boxes use `<C-*>` chords (`<C-s>`, `<C-g>`,
`<C-g>s`, `<C-j>`, `<C-k>`, `<C-u>`, plus standard `<CR>`, `<Tab>`, `<S-Tab>`,
`<C-w>*`, Normal-mode `q`/`<Esc>`, and `<C-x><C-o>`).

**Why.** Editable review buffers are real worktree files where users rely on
their own Neovim bindings, so single-key actions would collide with editing
commands and ad-hoc `<leader>` defaults would silently shadow personal leader
maps. Grouping editor actions under `g` (short for GitHub) keeps the surface
predictable and remappable while reserving `<leader>` strictly for the highest
frequency modal/panel entry points. Read-only plugin surfaces own input
completely, so bare keys maximize exploration speed without risking edits, and
`<C-*>` chords work seamlessly inside Insert-mode modals and prompts.

**Consequences.** A full audit of every keymap module (`plugin/ava-review.lua`,
`lua/ava-review/init.lua`, `lua/ava-review/keymaps.lua`, sidebar, stream, conversation,
popup, cheatsheet, confirm, auth modal, submit modal, reply history, compose
editor, palette, wizard steppers, panel input, agent terminal, and
`crates/cli-tui/src/runner/keys.rs`) confirmed zero non-conforming editor
defaults, with `JPR-4` completing the `<leader>a`/`<leader>A` migration. The
compose float's existing `<M-s>` one-shot alternate-destination submit is
preserved as a grandfathered companion to `<C-s>`, while new modal/text-input
actions must use `<C-*>`. `tests/lua/shortcut_conventions_spec.lua` enforces
Tier 1, Tier 2, explicitly approved window/panel overrides, duplicate-default
checks, and `<Plug>(ava-review-*)` parity on every `just check` while leaving user
`setup({ keys = ... })` overrides unrestricted.

**Revisit when.** A third top-level panel or modal opener is explicitly
requested for a `<leader>` default by the user (which requires updating both
`AGENTS.md` and `APPROVED_LEADER_KEYS` in
`tests/lua/shortcut_conventions_spec.lua`).

## Active comment mode visibility and standalone toggle

**Decision.** The session's sticky default comment mode (`github` vs `local`,
resolved through the pure, dependency-free `lua/ava-review/comments/mode.lua` module
and shared across sibling review tabs on `ReviewCore.compose_destination`)
is surfaced simultaneously in two review UI locations: as a `[github]` or
`[local]` segment in `require("ava-review").statusline()` immediately after the
session prefix (and optional `[read-only]`), and as a dedicated clickable pill
line in the diff sidebar header (`comments: [github] (gm)` /
`comments: [local] (gm)`, or `comments: [local]` in unlinked local reviews)
directly above `filter: [u] ...`. Reviewers can toggle the active mode outside
of a compose box via the Tier 1 `gm` shortcut (`M.defaults.keys.comment_mode`,
`<Plug>(ava-review-comment-mode)`, bound across all review buffers and tab-aware on
non-changed worktree files), by clicking the sidebar header pill, or through
`:AvaReview comment-mode [github | local]` (registered in `lua/ava-review/commands/schema/`
with smart opposite-mode preselection and hidden in the Command Palette during
read-only or unlinked local sessions). Every toggle (including `<C-g>` inside
an open compose float) persists `session.compose_destination` on `ReviewCore`
and immediately refreshes all sibling sidebar panels, open toggleable compose
floats, and `:redrawstatus!`.

**Why.** Relying on the statusline alone would leave comment mode invisible to
reviewers who do not integrate `require("ava-review").statusline()`, while appending a
badge onto the sidebar counts or filter line would overflow narrow 44-column
sidebars. Putting pure mode resolution in a dependency-free `ava-review.comments.mode`
module preserves `ava-review.statusline()`'s zero-cost lazy startup guarantee (never
loading `ava-review.session` or `ava-review.comments.compose`), and calling `:redrawstatus!`
ensures statuslines update immediately even when focus sits inside a floating
compose window.

**Consequences.** New linked PR sessions default to `[github]`; unlinked local
reviews stay locked to `[local]` with clear info feedback pointing to
`:AvaReview sync` and automatically unlock to `[github]` once linked to a PR. Active
comment mode stays session memory (never written to `local.json`), and `<M-s>`
remains a one-shot alternate-destination submit that leaves sticky mode
unchanged.

**Revisit when.** Reviewers ask to persist the default comment mode across
Neovim restarts or configure an initial default in `setup({ comment_mode = ... })`.

## Multi-tab review sessions share one `ReviewCore` and allocate fresh agent sessions (`PROTOCOL_VERSION = 14`)

**Decision.** Multiple Neovim tabs of the same PR or local worktree review share
one `ReviewCore` (`lua/ava-review/session/core.lua`) and one `ava-review serve` engine
process, while `session.by_tab[tab]` stores a lightweight per-tab `TabSession`
facade that proxies review-wide fields (`client`, `view`, `worktree`,
`threads_expanded`, `compose_destination`, `buf_threads`, `local_anchor_marks`,
etc.) to `core` and keeps window/buffer/agent/filter state tab-local. Running
`:tabnew` inside any panel of a ready review tab duplicates the source tab's
layout (sidebar, manual widths, `u` filter, editor splits, and open agent
panel), while each cloned or secondary tab launches an isolated coding-agent
session through `prepareAgentLaunch { fresh = true }` (`PROTOCOL_VERSION = 14`),
which allocates a new RFC 4122 v4 UUID (`isResume = false`) via `next_local_id`
without overwriting `session.json`'s persisted primary `agentSessionId`. Diff
sidebar shortcuts `<C-t>`, `<C-v>`, and `<C-x>` (configurable via
`config.keys.panel_open_*` and `<Plug>(ava-review-panel-open-*)`) open the selected
file, Diff summary, or PR conversation in a duplicated review tab, a `"right"`
vertical split, or a `"below"` horizontal split.

**Why.** Spawning one `ava-review serve` daemon per tab would overwrite
`session.json`'s single daemon socket/PID, double-poll GitHub, contend on
`local.lock`, and lag on review-state sync. Refactoring every Lua view module
from `(session)` to `(shared_session, tab)` would add unnecessary churn across
all view modules and specs. Sharing one `ReviewCore` behind per-tab `TabSession`
facades keeps existing single-tab view signatures intact, gives instant in-memory
fan-out of viewed statuses, collapsed directories (`setCollapsed`), comment mode,
comments, and worktree status with single-shot notifications, keeps `BufWritePost`
single-fire, and preserves shared buffer diff/thread extmarks whenever a sibling
tab still displays the file. Keeping `fresh` UUID allocation in `review-core`
preserves the engine-owns-rules boundary and avoids polluting `session.json`'s
primary `agentSessionId` if a secondary tab launches an agent before Tab 1 does.
Opening sidebar splits always `"right"` / `"below"` keeps split-diff
`[base | file]` pairs adjacent regardless of `'splitright'` / `'splitbelow'`.

**Consequences.** `PROTOCOL_VERSION` advances from `13` to `14`. `:AvaReview close`
and `:tabclose` close only the current tab and stop only that tab's agent
terminal; the shared engine shuts down only when the last tab for that review
closes. Diff layout (`unified`/`split`), active comment mode, and inline thread
expansion (`:AvaReview expand`) remain synced across tabs so shared file buffers never
collide on buffer-level extmarks, while open files, editor splits, manual panel
widths, sidebar `u` filtering, and agent terminals stay independent per tab.
Explicit layout resets (`<C-w>=` / `:AvaReview reset-layout`) clear any pending cloned
width overrides before resetting to configured defaults.

**Revisit when.** Persisting multiple named agent transcripts per PR across
Neovim restarts becomes a requirement.

## Sidebar selection brightness and WCAG-floored, chroma-preserving contrast

**Decision.** The focused left sidebar selection row (`lua/ava-review/views/panel_cursor/`)
brightens `CursorLine.bg` by 5% of remaining OKLab lightness toward white
(`BACKGROUND_BRIGHTEN = 0.05`, down from `0.10`) and adjusts every foreground
fragment, inline overflow extension, and `AvaReviewPanelTooltip` through one shared
helper (`boost_selection_foreground`) calling `contrast.increase_contrast` with
`CONTRAST_BOOST = 0.30`, `min_ratio = 4.5` (WCAG AA normal text), and
`min_chroma_retention = 0.65`.

**Why.** Brightening `CursorLine.bg` by 10% produced a bright grey band on dark
themes that cut text contrast by 25-50% (and left pure white text unable to lift
further), while a 10% multiplicative contrast boost left filenames, green
`AvaReviewViewed`/`AvaReviewAdded` markers, reds, and muted labels washed out on both dark
and light colorschemes. Conversely, raising the contrast boost without chroma
retention pushed already-high-lightness greens (such as Neovim default `#b3f6c0`
and Dracula `#50fa7b`) into the sRGB upper gamut boundary, bleaching green
checkmarks and added counts into white. Because `max(contrast(white, bg),
contrast(black, bg)) >= sqrt(21) ~ 4.583 > 4.5` for every 24-bit sRGB
background, a `4.5:1` floor is achievable on every colorscheme while chroma
retention preserves vivid hues once readability is met, and centralizing
`boost_selection_foreground` in `fragments.lua` removes the duplicated boost
constant in `overflow.lua`.

**Consequences.** Default/white filenames, green viewed/added spans, red removed
spans, and muted directory rows stay legible (`>= 4.5:1`) and true to their hues
on both dark and light themes, and inline overflow extensions and tooltips stay
visually identical to the selected sidebar row. Three-argument callers of
`contrast.increase_contrast(fg, bg, boost)` remain backwards-compatible.

**Revisit when.** Reviewers ask to expose sidebar selection brightness or
contrast boost knobs in `setup()`.

## Public AvandarLabs release and rename to Ava Review (`ava-review.nvim`)

**Decision.** For public publication under the `AvandarLabs` GitHub
organization, the repository and plugin adopt the `AvandarLabs/ava-review.nvim`
slug ("Ava Review", short name "AvaRev"), bumping the workspace and plugin
version in lockstep to `0.9.0`:

- **Neovim command and Lua module:** `:AvaReview` replaces `:Jpr` alongside a
  short command alias `:AvaRev` sharing identical arguments, range handling, and
  command-line completion; the plugin entrypoint moves to `plugin/ava-review.lua`
  and the Lua package moves to `lua/ava-review/` (`require("ava-review")`,
  `:checkhealth ava-review`, `<Plug>(ava-review-*)`, `AvaReview*` highlight
  groups, `ava-review://` buffer URIs, `ava-review-*` filetypes/namespaces, and
  `ava_review_mentions` completion source).
- **Rust binary and environment:** `crates/jpr-review` renames to
  `crates/ava-review` (binary `ava-review`), with environment variables
  `AVA_REVIEW_SOCKET`, `AVA_REVIEW_PR`, and `AVA_REVIEW_WORKTREE_CMD`, and
  XDG state/cache directories under `ava-review`.
- **Personal configuration scrub:** All personal dotfiles and private
  host-configuration sync tasks and checkout paths are removed from
  documentation while preserving generic contributor metadata and project
  tooling (`skills-lock.json` and `docs/product-manager/`).

**Why.** Moving to a public AvandarLabs repository requires consistent public
product naming across installation, commands, binaries, highlights, and
documentation, and removing private host-configuration tasks prevents leaking
personal dotfiles workflows into public docs. Using the `.nvim` suffix in
`ava-review.nvim` paired with `lua/ava-review/` matches Neovim plugin
conventions and preserves exact `lazy.nvim` module auto-detection (`normname`
normalizes both `"ava-review.nvim"` and `"ava-review"` to `"avareview"`).

**Consequences.** Existing local installations migrate by switching their
`lazy.nvim` spec to `"AvandarLabs/ava-review.nvim"`, updating `:Jpr` to
`:AvaReview` (or `:AvaRev`), updating `require("jpr")` to
`require("ava-review")`, and updating any custom `Jpr*` highlight overrides or
`<Plug>(jpr-*)` mappings to `AvaReview*` / `<Plug>(ava-review-*)`.

**Revisit when.** Pre-1.0 compatibility shims are requested by external users
upgrading from an earlier private checkout.

## Milestone 5 prompts use the shared review skills

**Decision.** Start each prompt with the skill token the running agent
recognizes. Pass the checkout and resolved comparison explicitly. These
templates use the same native tokens and targeting rules as the approved
difit-wrapper design.

| Action | Claude Code | Codex | Prompt arguments |
| --- | --- | --- | --- |
| Prepare | `/review-prep` | `$review-prep` | `--repo <worktree> --comparison <comparison>` |
| Critique | `/review-critique` | `$review-critique` | `--repo <worktree> --comparison <comparison>`, with the current checkout as a local diff target |
| Respond | `/review-respond` | `$review-respond` | `--repo <worktree> --comparison <comparison>` and `Handle only threads <id>, <id>.`, followed by the selected thread context |

**Why.** The explicit comparison points the skill at the same shared files
as the viewer. Selected thread IDs limit a response round to the comments
the reviewer sent.

**Consequences.** The skills read and write the shared local state. The
socket and CLI remain available for existing clients and fallback prompts.
Claude slash prompts wait for the terminal to start before they are sent.


## Shared comparison directories and viewer state

Resolve the directory from the origin, canonical Git common directory when
there is no owner/repo, checked-out branch, and comparison. Linked sessions use
`origin/<base>` and keep the GitHub base OID for the viewer diff. Fetch the
matching origin tracking ref when origin is the PR's base repository and
report differences that could affect a skill's diff.

Pin the address while a review is open. Branch and PR base changes pause
scope-dependent writes. Linking and explicit retargeting copy shared progress
to the destination under both directories' locks. A conflicting thread ID
keeps the destination copy, while viewed records use the newer timestamp.
The daemon claims the private directory before writing viewer state. A PR
using an address already assigned to another PR must open on its own checkout
branch, which prevents replaying queued GitHub actions against a new PR. A
linked retarget freezes the source queue and saves a receipt in the same
private file as the destination operations. Retries recognize that receipt
even after the destination has sent its operations. An unlinked review
leaves any saved PR queue alone. The
legacy importer verifies the PR repository before importing a numbered archive.
Inactive legacy directories are archived in the bucket's `.ava-review/`
directory and imported once. Unknown legacy hashes stay null and queued
GitHub intent is carried separately.

## Viewed reconciliation and content hashes

Use SHA-256 of the worktree content for viewed marks in every scope. Where
GitHub still reports VIEWED after an edit, a private hold preserves the local
DISMISSED state until the reviewer re-marks the file or GitHub changes its
state. Pending local operations also take precedence over incoming marks.
External source-local VIEWED and UNVIEWED marks go through the retry queue.

## Staged index navigation

Staged comparisons render HEAD against the index. Their current buffer is
read-only and has a buffer-local `gf` that opens the separate worktree file.
The file-comment palette action and mapping remain available on the index
buffer, and ordinary review buffers keep their configured file-comment key.

## Companion artifacts and the prepared review workflow

The viewer reads the companion files belonging to the pinned review.
The Diff Guide presents groups and progress in a separate read-only buffer,
with a Markdown fallback when the structured guide cannot be used. The
regular sidebar keeps its tree order and counts. Guide badges count open
local and PR threads separately. Progress excludes generated groups.

One 500 ms tick serves canonical state and companion observations. Text is
bounded to 1 MiB. The filesystem adapter takes a direct Unix-only dependency
on the already locked `libc` package for `O_NOFOLLOW | O_NONBLOCK` through
safe `OpenOptionsExt`. These flags prevent a final-component symlink or FIFO
replacement from redirecting or stalling an open. Descriptor checks confirm
the file did not change during the read.

The Markdown stays literal and the PDF action uses the one filename derived
from the pinned identity. The adapter checks that `pdfs/` is a real directory.
Neovim hands the exact PDF path to the system viewer on request.

The finishing workflow uses `review-prep` for the exact comparison and
archives only text-only walkthrough Markdown. Keep the legacy `.difit/`
ignore entry while older tools can still write there. The
[roadmap follow-up](review-protocol-roadmap-status.md#follow-ups) records the
skill-lock change once upstream is published.

## Standalone per-tab coding-agent panels and native Visual `<leader>A` references

**Decision.** `<leader>A` (`keys.toggle_agent`) is bound globally in Normal and
Visual modes through `<Plug>(ava-review-toggle-agent)` and `:AvaReview agent` is
executable outside review sessions. When no review session exists in the current
tab, `lua/ava-review/agent/standalone.lua` manages an isolated per-tab host
outside `ava-review.session.by_tab`, spawning the configured CLI in the tab's
`vim.fn.getcwd()` without `prepareAgentLaunch` RPC, session persistence flags,
or `AVA_REVIEW_*` environment variables, and cleaning up on `TabClosed` and
`VimLeavePre`. In Visual mode (or with an Ex range on `:[range]AvaReview agent`),
`lua/ava-review/agent/reference.lua` formats `[basename:L1-L2](/abs/path:L1-L2)`
references across real files, review base splits, and diff stream buffers, and
`delivery.enqueue_pty_insert` bracketed-pastes the link without submit bytes
through the same `\x1b[?2004h` readiness gate and FIFO queue used by `:AvaReview send`.

**Why.** Keeping standalone tabs out of `session.by_tab` guarantees they never
leak into `statusline()`, review-only commands (`gc`, `sync`, `close`, `panel`),
`<C-w>=` review layout reset, or `:tabnew` review cloning, while reusing the
same `:terminal`, `toggleterm.nvim`, window layout, and PTY delivery machinery.
Routing visual reference pasting through `delivery.lua` eliminates polling loops
and serializes cleanly behind in-flight review dispatches. Visual `ga` remains
unbound by default to preserve Vim's built-in `ga` and the four-tier shortcut
convention; users who want it can map `xmap ga <Plug>(ava-review-toggle-agent)`.

**Consequences.** Zero Rust or protocol changes are needed (`PROTOCOL_VERSION`
stays `16`). Closing a terminal in `agent/terminal.lua:M.close` runs a bounded
`jobwait` (200 ms max) after `jobstop` before deleting the buffer so Neovim 0.11
reaps the PTY child before freeing the terminal struct instead of spinning in
`term_delayed_free`.

**Revisit when.** Cross-session transcript persistence or project-wide shared
standalone agent panels are requested.
