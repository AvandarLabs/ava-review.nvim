#!/usr/bin/env bash
# Verify refresh removes stale schemas and accepts changed fixture sets.
set -euo pipefail
export LC_ALL=C
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
temporary_dir="$(mktemp -d)"
trap 'rm -rf "$temporary_dir"' EXIT
workspace="$temporary_dir/workspace"
source_dir="$temporary_dir/avandar/agent-skills/public-skills/review-protocol"
target_dir="$workspace/crates/review-protocol/tests/fixtures/review-protocol-v1"
mkdir -p "$workspace/scripts/review-protocol" "$source_dir/fixtures" "$target_dir" "$temporary_dir/bin"
cp "$root/scripts/review-protocol/sync-fixtures.sh" "$workspace/scripts/review-protocol/"
cp -R "$root/crates/review-protocol/tests/fixtures/review-protocol-v1/." "$target_dir/"
cp -R "$target_dir/schemas" "$source_dir/"
cp "$target_dir/paths.json" "$target_dir/invalid_expectations.json" "$source_dir/fixtures/"
cp -R "$target_dir/threads" "$target_dir/viewed" "$target_dir/guide" "$source_dir/fixtures/"
touch "$source_dir/SPEC.md" "$target_dir/schemas/stale.schema.json"
rm "$source_dir/fixtures/guide/valid/empty.json" "$source_dir/fixtures/guide/valid/multi-group.json"
printf '#!/usr/bin/env bash\nprintf "test-commit\\n"\n' > "$temporary_dir/bin/git"
chmod +x "$temporary_dir/bin/git"
PATH="$temporary_dir/bin:$PATH" "$workspace/scripts/review-protocol/sync-fixtures.sh" "$temporary_dir/avandar"
test ! -e "$target_dir/schemas/stale.schema.json"
test ! -e "$target_dir/guide/valid/empty.json"
test "$(wc -l < "$target_dir/manifest.sha256" | tr -d ' ')" = 32
test "$(cat "$target_dir/fixture-count")" = 32
