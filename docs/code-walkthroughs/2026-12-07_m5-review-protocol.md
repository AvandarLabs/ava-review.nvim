# Ava Review and agent skills share review files

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>239</td><td>Insertions (+)</td><td>14,057</td></tr>
> <tr><td>Added</td><td>116</td><td>Deletions (-)</td><td>1,091</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+12,966</td></tr>
> </table>

</small>

## 1. Purpose

Ava Review previously saved comments and viewed progress in its own review
directories<sup>G7</sup>. When an agent replied through a shared skill, the reply could
land in a different directory from the one Neovim watched. The viewer and
the skills now open the same review files for the same comparison<sup>G2</sup>.

This change:

- Gives each repository, checkout branch, and comparison<sup>G2</sup> its own review
  directory<sup>G7</sup> and preserves older review progress (§4).
- Lets more than one writer update local threads<sup>G4</sup> without losing intervening
  edits (§5).
- Shares viewed progress while protecting pending GitHub operations (§6).
- Gives Neovim explicit comparison<sup>G2</sup> choices and invokes the native review
  skills (§7).

## 2. Background technical context

```text
lua/
└── ava-review/             (changed)
crates/
├── ava-review/             (changed)
├── review-rpc/             (changed)
├── review-core/            (changed)
├── review-model/           (changed)
├── review-workspace-git/   (changed)
├── review-protocol/        (new)
├── review-store-fs/        (changed)
└── review-forge-github/    (changed)
```

<small>

| Unit | What it is |
| --- | --- |
| lua/ava-review | The Neovim plugin starts the daemon, sends commands, and draws its replies. |
| crates/ava-review | The CLI runs the daemon with its adapters and exposes commands for agents and scripts. |
| review-rpc | The JSON-RPC server handles editor and socket requests and checks for changes. |
| review-core | `ReviewSession` decides how local and GitHub changes affect the active review. |
| review-model | The Rust types for the session, file, and thread views the daemon sends to Neovim. |
| review-workspace-git | The Git adapter reads the branch, origin, index, and files that define the comparison<sup>G2</sup> and state directory. |
| review-protocol | The rules for naming comparison<sup>G2</sup> directories, validating shared JSON, and applying updates. |
| review-store-fs | The filesystem adapter locks shared files and saves viewer records under `.ava-review/`. |
| review-forge-github | The GitHub adapter uses `gh` to read pull request details and send queued actions. |

</small>

## 3. Shape of the solution

Neovim sends actions to the Rust daemon over JSON-RPC [1]. The daemon owns the
live review and uses the same comparison<sup>G2</sup> files as the Python reference helper<sup>G5</sup>
and agent skills. Each writer locks the file it changes. The daemon watches
those files so the editor can show external changes. GitHub pulls and queued
actions pass through separate viewer-owned state [2].

```mermaid
%%{init: {'flowchart': {'wrappingWidth': 190, 'nodeSpacing': 36, 'rankSpacing': 31}}}%%
flowchart TD
    A[Neovim] <-->|commands and views| B[Review daemon]
    D[Shared review files] <-->|reads and locked updates| B
    D <-->|reads and locked updates| E[Review skills<br/>and Python helper]
    B -->|diff inputs| C[Git checkout and index]
    A ~~~ D
```

> *Figure 1a. Neovim displays the daemon's view. The skills update shared
> files directly.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **Neovim** | The editor that displays the review. |

```mermaid
%%{init: {'flowchart': {'wrappingWidth': 175, 'nodeSpacing': 35, 'rankSpacing': 32}}}%%
flowchart TD
    B[Review daemon] <-->|pending operations| F[Private GitHub queue]
    B <-->|PR reads and writes| G[GitHub]
```

> *Figure 1b. GitHub operations run through the daemon and its private queue.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **GitHub** | The remote service that stores pull requests. |
> | **PR** | Pull request. |

For example, a skill can add a local finding while the reviewer marks a
file viewed. The changes reach different files. When both writers edit
threads, the lock makes the second writer read the first writer's committed
document before it writes.

## 4. Each checkout branch and comparison gets its own review directory

### 4.1 The checkout branch and Git comparison determine the address

Ava Review uses `$XDG_STATE_HOME` when it is absolute and falls back to
`$HOME/.local/state`. Ava Review lowercases the origin owner and repository.
For a checkout with no usable owner and repository, it uses a directory
name and a digest derived from the canonical Git common directory [3]. Linked
worktrees for that local repository therefore agree on the repository segment.

For origin `git@github.com:Octo/Widgets.git`, branch `feature/parser`, and
comparison<sup>G2</sup> `staged`, the directory is shaped like
`ava-review/octo/widgets/feature-parser-36cf81e1/staged/`. A Git base ref gets
an `at-<slug>-<hash>` segment. The hash incorporates the original input so
different inputs with the same readable slug can get different directories.
Detached HEAD uses a `detached-<short-commit>` branch name. The PR viewer uses
`origin/<base-branch>` as the shared comparison and GitHub's reported base
commit for its merge-base calculation. The viewer warns if the origin names a different repository, the fetch fails, or the fetched commit differs from the one GitHub reported.

### 4.2 Retargeting copies local progress into the new comparison directory

After the checkout changes branches or GitHub reports a different PR base branch name, the open daemon
continues reading the address it pinned. Writes and skill dispatch pause.
Retargeting<sup>G6</sup> claims the destination, then locks both thread files and both
viewed files in a consistent order. It copies threads by stable ID and
keeps the destination on conflicts. Viewed entries follow the latest
timestamp, with ties retaining the destination entry. For example, when
threads named `loc-17` exist at both addresses with different replies, the
destination thread survives and the viewer warns about the conflict. A
message ID already used by a destination thread also blocks the source
thread from copying. If the merge base changes or cannot be verified, the
daemon checks each LEFT line or range anchor<sup>G1</sup> against the saved text at
the same location. A copied line or range without a verified match is marked
outdated.

The viewer carries its private state to the new address and keeps the
running socket. If a linked review has pending GitHub operations, it freezes
the source queue and records a transfer ID and destination. The destination
saves the operations and its receipt for that ID together in its private
`github.json`. A retry with a receipt skips the source GitHub registry, so
operations the destination already sent stay out of the queue. On reopening,
the source clears its pending operations if it finds the receipt in the
recorded destination under the state root. With no receipt, the source keeps
the queue frozen and tells the reviewer to check out that destination and
retarget<sup>G6</sup>. A PR session with a pending transfer still fetches PR metadata
to detect a changed base branch.

The viewer records the PR's owner, repository, and number in the directory's
private ownership file. Opening another PR at that address fails the
ownership check. To review that second PR, use its own checkout branch.

```mermaid
stateDiagram-v2
    direction TB
    state "Awaiting verified PR base" as Pending
    state "Review pinned<br/>to one address" as Pinned
    state "Writes and dispatch paused" as Paused
    [*] --> Pending
    Pending --> Pinned: Resolve Git identity<br/>and PR base
    Pinned --> Paused: Branch or PR base<br/>label changes
    Paused --> Pinned: Retarget copies<br/>local progress
```

> *Figure 2. A PR daemon can start before verified base metadata arrives. Successful retargeting<sup>G6</sup> pins a destination address and resumes writes.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **PR** | Pull request. |
> | **Git identity** | The repository, checkout branch, and selected comparison<sup>G2</sup> that identify the review directory<sup>G7</sup>. |

### 4.3 Ava Review archives old review folders before importing them

The viewer sweeps the old repository buckets and archives verified inactive
directories under the bucket's `.ava-review/legacy/`. Only a bucket matching
the verified PR repository can supply a numbered PR archive. If the archive
stores PR metadata, the importer also checks its owner, repository, and
number. The importer keeps old thread and message IDs, converts viewed
marks<sup>G8</sup> from local state and queued GitHub viewed operations to the new
shape with unknown hashes, and preserves queued GitHub actions. It writes an
import marker after the shared and private records have been saved. On retry,
existing destination threads and viewed marks stay in place.

## 5. The daemon and skills update the same local threads

Every thread mutation acquires `threads.lock`, loads the current document,
applies a typed change, validates the result, and replaces the file from a
flushed temporary file [4]. The schemas and additional validation check the
shape and cross-field rules [5]. For example, a line anchor<sup>G1</sup> requires equal
start and end values while a diff anchor has no file or line coordinates.

If a helper changes a note while the viewer adds a reply, the locked append
reads the helper's latest note. The applied result also returns the document the store read under the lock, so it can observe an external change even
when the mutation advances the file fingerprint. GitHub threads are
combined with local threads<sup>G4</sup> when building the view. Reactions, promotion
links, and evidence of dispatch are viewer-owned records.

Every 500 ms the daemon checks the shared files' metadata. It compares hashes
of their bytes after metadata changes or a failed read.
Each file has its own read outcome. An unreadable viewed file can surface a
warning while a valid thread edit still reaches the editor. A corrupt or
newer document retains its bytes and cannot be mutated by the engine.

```mermaid
stateDiagram-v2
    direction TB
    state "Watch the shared file" as Watch
    state "Read and validate<br/>changed bytes" as Read
    state "Publish the changed view" as Publish
    [*] --> Watch
    Watch --> Read: File metadata changes
    Read --> Publish: Valid new document
    Publish --> Watch: Remember the<br/>new fingerprint
```

> *Figure 3a. An external writer reaches Neovim after the daemon reads
> valid new bytes.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **Fingerprint** | The file metadata and content digest the daemon uses to recognize a change. |

```mermaid
stateDiagram-v2
    direction TB
    state "Watch the shared file" as Watch
    state "Read and validate<br/>changed bytes" as Read
    state "Keep the last valid view" as Keep
    [*] --> Watch
    Watch --> Read: File metadata changes
    Read --> Keep: Read or validation fails
    Keep --> Watch: Surface a file warning<br/>and retry
```

> *Figure 3b. A file that fails validation leaves its last valid view
> available.*

## 6. Viewed marks follow the file the reviewer saw

The shared record stores a state, an optional disk content hash, an update
time, and the writer's source. To mark a PR file viewed, the viewer hashes
the disk bytes when available and queues the GitHub mutation. A pending
local mutation takes priority over a GitHub update. A dismissal hold<sup>G3</sup>
blocks incoming VIEWED until GitHub reports a different state. If GitHub
reports a non-VIEWED state for a local VIEWED mark<sup>G8</sup> whose hash still matches,
the viewer queues the mark again. Changed external records with a local
source queue a mutation when they mark a file in the active PR VIEWED or
UNVIEWED.

```mermaid
stateDiagram-v2
    UNVIEWED --> VIEWED: Mark viewed
    VIEWED --> DISMISSED: A known disk hash changes
    DISMISSED --> VIEWED: Reviewer marks<br/>current bytes
    DISMISSED --> UNVIEWED: Reviewer unmarks or GitHub reports unviewed
```

> *Figure 4. The reviewer or GitHub can set a fresh viewed mark<sup>G8</sup>. A different
> disk hash dismisses a prior mark with a known hash.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **UNVIEWED** | The file has no active viewed mark<sup>G8</sup>. |
> | **VIEWED** | The file has a current viewed mark<sup>G8</sup>. |
> | **DISMISSED** | A prior viewed mark<sup>G8</sup> stopped applying after the file changed. |
> | **GitHub** | The remote service that reports pull request review state. |

Suppose GitHub reports VIEWED for a file whose saved hash represents
`validate(old_input)`. The reviewer edits it to `validate(new_input)`.
The viewer writes DISMISSED, preserves the prior hash, and shows the sidebar
dot beside the file (Figure 5). It records a private hold while GitHub reports
VIEWED. Once GitHub changes its state, the viewer can adopt it. A fresh viewed mark<sup>G8</sup> records the edited
bytes. This check also runs when a local review reopens after an offline
edit. Staged review marks still hash the disk content.

## 7. Neovim displays the selected Git comparison

`.` compares HEAD to the worktree. `working` compares the index to the
worktree. `staged` compares HEAD to the index. A base ref compares its merge
base to the worktree. Untracked files can appear in the comparisons<sup>G2</sup> that
include the worktree.

![Staged review with a paused comparison and finding badge](assets/2026-12-07_m5-staged-review.png)

> *Figure 5. The left sidebar shows the paused branch, thread version
> warning, and dismissed file dot. The staged index text and the
> high-severity finding are on the right.*

The index buffer is read-only. `gf` opens the separate disk file, and the
palette can attach a file comment when the staged review is writable.

**Send Local Threads<sup>G4</sup> to Agent** passes the selected IDs to `review-respond`.
**Run Agent Pre-Pass** invokes `review-critique` against the current checkout.
**Prepare Review Guide** invokes `review-prep`. Claude receives slash commands
through its terminal. Codex receives dollar-prefixed mentions. Each prompt
passes the exact repository and comparison<sup>G2</sup>. The compatibility CLI commands
`guide`, `reply`, and `prepass-write` remain available when the native skills
are unavailable.

![Neovim comparison picker, agent commands, and retarget command](assets/2026-12-07_m5-review-palette.png)

> *Figure 6. The comparison<sup>G2</sup> picker chooses the Git versions to review. The
> palette offers commands for the active or paused review.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **A** | **Review Current Worktree**, with the comparison<sup>G2</sup> choices. |
> | **B** | **Ava Review Commands** with the agent commands for an active review. |
> | **C** | **Retarget<sup>G6</sup> Review to Current Branch** in a paused review. |

## 8. Decisions

- **Address shared files by comparison<sup>G2</sup>.** Skills can write the same files without starting a viewer. An upstream protocol that required a daemon for every writer would make a daemon-assigned address viable.
- **Give one daemon ownership of its private GitHub queue.** Two PRs that resolve to the same address need separate checkout branches. A queue with per-PR keys and transactional multi-writer replay would allow sharing the private directory.
- **Keep both shared copies on retarget<sup>G6</sup>.** A move would break a skill still using the original comparison<sup>G2</sup>. The viewer could move instead if every writer participated in the same address handoff.
- **Keep the compatibility socket.** Existing agent commands still reach the same locked write path while installed skills use shared files directly. Once supported callers all write through the protocol, the agent socket can be retired.
- **Poll file fingerprints on the existing daemon ticker.** An event watcher would add a new dependency and delivery path. A measured response-time or polling-cost problem would justify revisiting it.
- **Hold disk dismissals locally.** Sending an unmark would lose GitHub's distinction between a previous review and no review. A GitHub mutation for a real dismissal could replace the hold.

## 9. Scope boundaries

The viewer can invoke the skills that prepare review artifacts. Displaying
the artifacts in Neovim belongs to Milestone 6. The automated checks for
the shared protocol and queue use local Git data and forge fakes.

## 10. Sources

[1] [Engine wire protocol](../protocol.md)

[2] [Shared state and engine adapters](../architecture.md#state-on-disk)

[3] [Review state and comparison decisions](../decisions.md)

[4] [Concurrent shared store tests](../../crates/review-store-fs/tests/canonical_concurrency.rs)

[5] [Shared protocol schema parity tests](../../crates/review-protocol/tests/schema_parity.rs)

[6] [GitHub queue handoff test](../../crates/review-store-fs/tests/private_store.rs)

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. From the plugin checkout, run the workspace checks.

   ```sh
   just check
   ```

2. Build the engine and use that build with the plugin and the CLI commands
   below.

   ```sh
   just build
   ```

3. In a disposable Git checkout with a committed text file, create a second
   branch at the same commit. Change a line, stage the change, then edit the
   same line again without staging it.
4. In Neovim open **Review Current Worktree**, choose **Staged vs HEAD**,
   and open the changed file.
   - **Before this change:** The picker offered auto-detection or a custom base ref.
   - **Now:** The staged review shows the index text in a read-only buffer.
     Press `gf` to open the disk text.
5. Return to the changed file's row in the review sidebar. Select **Add
   Review Comment**, choose **File-Level Comment**, and save a local note.
   From the disposable checkout, run the following command and record the
   note ID.

   ```sh
   ava-review threads --local --comparison staged
   ```

6. Switch to the second branch outside the viewer. Wait for the paused
   line, then choose **Retarget<sup>G6</sup> Review to Current Branch**. Run the same
   command again and confirm the note has the same ID in the new scope.
7. Run the queued viewed-operation regression from the plugin checkout.
   It simulates the destination removing an already accepted operation,
   then verifies that a retry leaves it absent and reopening clears the
   source's queue and transfer marker [6].

   ```sh
   cargo test -p review-store-fs --test private_store retrying_a_queue_handoff_cannot_replay_operations_the_target_dropped
   ```

8. Run the opt-in reference-helper suite from the plugin checkout. Set
   `AVANDAR_CHECKOUT` to the absolute path to a local upstream Avandar
   checkout that contains the helper. The tests compare exact path output,
   exchange shared JSON in both directions, check live thread and viewed
   notifications, and verify that cleanup preserves the legacy archive.

   ```sh
   AVA_REVIEW_M1_HELPER="$AVANDAR_CHECKOUT/agent-skills/public-skills/review-protocol/tools/review_store.py" \
     cargo test -p ava-review --test helper_interop -- --ignored
   ```

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Anchor | The code location or entire diff a review thread refers to. LEFT refers to the old side. |
| **G2** Comparison | The selection of two Git file versions for review, such as HEAD and the index. |
| **G3** Dismissal hold | A flag that keeps a stale GitHub VIEWED result from overriding a local disk dismissal. |
| **G4** Local thread | A conversation stored in the shared thread file, including reviewer and agent messages. |
| **G5** Reference helper | The Python tool used by the review skills to address and update shared files. |
| **G6** Retarget | The reviewer action that copies progress to the comparison<sup>G2</sup> the checkout now shows. |
| **G7** Review directory | The folder the viewer and skills derive from the repository, checkout branch, and comparison<sup>G2</sup>. |
| **G8** Viewed mark | A record of whether a file has been reviewed. When present, the content hash describes the saved worktree bytes at the time of the mark. |

</small>
