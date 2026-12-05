# Pure `lazy.nvim` Installation & Bundled Binary Design

## Goal

Make `ava-review.nvim` installable and updatable purely through `lazy.nvim` (and compatible plugin managers) with **zero manual shell steps** and **no `install.sh`**. Adding `"AvandarLabs/ava-review.nvim"` to a user's Neovim configuration must build and wire the `ava-review` Rust engine automatically on install and `:Lazy update`, keep all artifacts self-contained inside the plugin directory, expose `:checkhealth ava-review`, and support the interactive coding-agent CLI subcommands (`ava-review guide`, `ava-review reply`, `ava-review threads`, `ava-review prepass-write`) without polluting `~/.local/bin`.

## Scope

1. **`ava-review.nvim` repository (`0.5.0`):**
   - Root `build.lua` + `lua/ava-review/build.lua` for automatic `lazy.nvim` install/update builds.
   - Plugin-local binary resolution in `lua/ava-review/binary.lua` (with `opts.binary` override preserved for custom paths and headless Lua test fixtures).
   - Automatic `PATH` injection in `lua/ava-review/agent.lua` so coding-agent terminal splits find the bundled `ava-review` binary.
   - `:checkhealth ava-review` (`lua/ava-review/health.lua`) following the standard Neovim binary-plugin convention.
   - Removal of `install.sh`, the `just install` recipe, and the finished Milestone 5 plan file (`docs/superpowers/plans/2026-11-22-ava-review.nvim-m5-polish.md`).
   - Updated error hints and documentation (`README.md`, `docs/architecture.md`, `docs/decisions.md`, `docs/superpowers/specs/2026-11-19-ava-review-nvim-design.md`).

## Architecture & Components

### 1. Root `build.lua` and `lua/ava-review/build.lua`

`lazy.nvim` automatically detects and runs `<plugin_root>/build.lua` inside an async coroutine on plugin install, `:Lazy update`, and `:Lazy build ava-review.nvim` whenever the user has not overridden `build = ...` in their plugin spec.

- **`build.lua` (repo root):**
  - Resolves `plugin_root` dynamically from `debug.getinfo(1, "S").source:sub(2)` without mutating Neovim's global `cwd` (safe under `lazy.nvim` parallel builds).
  - Prepends `plugin_root .. "/lua/?.lua;" .. plugin_root .. "/lua/?/init.lua;"` to `package.path` if `ava-review.build` is not yet on runtimepath during initial install, then delegates to `require("ava-review.build").build_release_binary(plugin_root)`.
- **`lua/ava-review/build.lua`:**
  - `find_cargo_executable(env_table)`: checks `vim.fn.exepath("cargo")`; if empty (common when Neovim is launched from macOS Dock/GUI without shell `PATH`), checks `$CARGO_HOME/bin/cargo` and `~/.cargo/bin/cargo`.
  - When running inside a coroutine (`coroutine.running()` is non-nil and not the main thread), yields progress (`"Building ava-review (cargo build --release)..."`) for the `lazy.nvim` UI.
  - Runs `{ cargo, "build", "--release", "-p", "ava-review" }` via `vim.system(..., { cwd = plugin_root, env = cargo_env, text = true }):wait()` (ensuring `cargo`'s bin directory is on `env.PATH` so `rustc` is also found in GUI sessions).
  - Verifies `<plugin_root>/target/release/ava-review` (or `.exe` on Windows) exists and is executable; raises `error(...)` with clear remediation (`Install a Rust toolchain from https://rustup.rs and run :Lazy build ava-review.nvim`) if `cargo` is missing or compilation fails.

### 2. Plugin-Local Binary Discovery (`lua/ava-review/binary.lua`)

- **`M.plugin_root()`:** resolves the root of the `ava-review.nvim` checkout from `lua/ava-review/binary.lua`'s own source path (`:p:h:h:h`).
- **`M.default_binary_path(root)`:** returns `<root>/target/release/ava-review` (`.exe` on Windows).
- **`M.get_binary_path_from_config(config, root)`:**
  - If `config.binary` is a non-empty string, returns `config.binary` verbatim (preserving `FAKE_ENGINE` overrides in `tests/lua/*_spec.lua` and explicit user overrides).
  - Otherwise returns `M.default_binary_path(root)`.
- **`lua/ava-review/init.lua`:**
  - `M.defaults.binary = nil` (defaulting to the bundled plugin-local binary via `binary.get_binary_path_from_config(M.config)`).
  - Exposes `M.binary_path()` convenience helper returning the active binary path/command.
- **`lua/ava-review/session/init.lua`:**
  - Uses `jpr().binary_path()` everywhere `jpr().config.binary` was read (`checkout_args`, `M.open` executable check, `spawn_engine`, and `build_handshake_error_from_result`).
  - Updates missing-binary and version-mismatch error messages to instruct the user to run `:Lazy build ava-review.nvim` (never `./install.sh`):
    - Missing binary: `"ava-review binary not found at <path>; run :Lazy build ava-review.nvim"`
    - Version mismatch: `"version mismatch: plugin is <v1> and <bin> is <v2>; run :Lazy build ava-review.nvim"`

### 3. Agent Terminal `PATH` Injection (`lua/ava-review/agent.lua`)

Coding agents launched in `:AvaReview agent`, `:AvaReview send`, and `:AvaReview prepass` invoke `ava-review guide`, `ava-review threads`, `ava-review reply`, and `ava-review prepass-write` by bare command name (`ava-review`).

- `M.build_agent_env_from_session(binary_path, socket, pr_number, current_path)`:
  - Computes `binary_dir = vim.fn.fnamemodify(binary_path, ":p:h")` whenever `binary_path` contains a path separator (`/` or `\`) and is executable.
  - Prepends `binary_dir` to `current_path` (`vim.env.PATH`) if not already the leading entry, returning `{ AVA_REVIEW_SOCKET = socket, AVA_REVIEW_PR = tostring(pr_number), PATH = updated_path }`.
  - Used by `spawn_terminal` in `lua/ava-review/agent.lua` so the bundled `<plugin_root>/target/release/ava-review` is always first on `PATH` inside the agent terminal, even if an older `ava-review` exists elsewhere or `~/.local/bin` has nothing installed.

### 4. `:checkhealth ava-review` (`lua/ava-review/health.lua`)

Standard Neovim healthcheck module reporting:
- Neovim version (`>= 0.11`).
- Bundled/configured `ava-review` binary path, executable status, and `ava-review --version` lockstep check against `require("ava-review").VERSION`.
- External tool checks: `git`, `gh` (and `gh auth status`), and `cargo` (for `:Lazy update` rebuilds).

### 5. Removal of `install.sh` & Documentation Updates

- Delete `install.sh` and remove the `install:` recipe from `justfile`.
- Delete finished `docs/superpowers/plans/2026-11-22-ava-review.nvim-m5-polish.md`.
- Update `README.md` `## Install` so `lazy.nvim` is the sole installation method:
  ```lua
  {
    "AvandarLabs/ava-review.nvim",
    cmd = "AvaReview",
    opts = {},
  }
  ```
  Documenting that `lazy.nvim` automatically runs `build.lua` (`cargo build --release -p ava-review`) on install and `:Lazy update`, and mentioning `:checkhealth ava-review` and `:Lazy build ava-review.nvim`.
- Update `docs/architecture.md` and append a decision entry to `docs/decisions.md` recording the move from standalone `install.sh` to `lazy.nvim` `build.lua` + plugin-local binary discovery and agent `PATH` injection.

## Error Handling

- **Missing Rust toolchain during `:Lazy install` / `:Lazy update`:** `build.lua` fails fast with a clear message naming `cargo` and `https://rustup.rs`.
- **GUI Neovim without `~/.cargo/bin` on `PATH`:** `find_cargo_executable` locates `~/.cargo/bin/cargo` (or `$CARGO_HOME/bin/cargo`) and prepends its directory to `env.PATH` for `cargo build` so `rustc` resolves cleanly.
- **User runs `:AvaReview open` before `build.lua` has run (e.g. local `dir =` dev checkout):** `:AvaReview open` reports the exact missing path and tells the user to run `:Lazy build ava-review.nvim`.
- **Out-of-sync binary after switching git branches locally:** Handshake catches version/protocol mismatch and tells the user to run `:Lazy build ava-review.nvim`.

## Testing

- **`tests/lua/build_and_binary_spec.lua` (new headless Neovim spec):**
  - Default `binary.get_binary_path_from_config` resolves `<plugin_root>/target/release/ava-review` when `config.binary == nil` and honors explicit `config.binary` overrides.
  - `build.find_cargo_executable` finds `cargo` on `PATH` and falls back to `CARGO_HOME` / `~/.cargo/bin` when `PATH` is empty.
  - `build.build_release_binary` invokes `cargo build --release -p ava-review` in `plugin_root` (tested against a temporary fake `cargo` script so unit specs stay sub-second) and errors cleanly when `cargo` fails or produces no executable.
  - `agent.build_agent_env_from_session` prepends the bundled binary directory to `PATH` while preserving `AVA_REVIEW_SOCKET` and `AVA_REVIEW_PR`.
  - `:checkhealth ava-review` (`lua/ava-review/health.lua`) runs without error against fake `vim.health` reporters.
- Update existing `tests/lua/command_spec.lua` and `tests/lua/session_lifecycle_spec.lua` assertions for `config.binary == nil` default, `ava-review.binary_path()`, and `:Lazy build ava-review.nvim` hint text.
- Full `just check` green + end-to-end `:Lazy sync` + `:checkhealth ava-review` verification.
