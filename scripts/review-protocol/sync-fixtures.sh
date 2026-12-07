#!/usr/bin/env bash
# Recopies the M1 review-protocol schemas and fixtures from an avandar checkout.
set -euo pipefail
export LC_ALL=C
shopt -s nullglob
usage() {
  cat <<'HELP'
Copy review-protocol schemas and fixtures and regenerate their SHA-256 manifest.
Usage: sync-fixtures.sh <avandar-checkout>
       sync-fixtures.sh -h | --help
Example: scripts/review-protocol/sync-fixtures.sh /path/to/avandar
HELP
}
for argument in "$@"; do
  if [[ "$argument" == '-h' || "$argument" == '--help' ]]; then usage; exit 0; fi
done
if [[ $# -ne 1 ]]; then
  usage >&2
  echo '  ⚠️ Provide the path to an avandar checkout.' >&2
  exit 2
fi
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
source_dir="$1/agent-skills/public-skills/review-protocol"
target_dir="$root/crates/review-protocol/tests/fixtures/review-protocol-v1"
if [[ ! -f "$source_dir/SPEC.md" ]]; then
  echo "❌ $source_dir is not the review-protocol package" >&2
  echo '  ⚠️ Provide a valid avandar checkout.' >&2
  exit 1
fi
echo 'Syncing review-protocol fixtures...' >&2
mkdir -p "$target_dir/schemas"
rm -f "$target_dir/schemas"/*.schema.json
for schema in "$source_dir"/schemas/*.schema.json; do
  cp "$schema" "$target_dir/schemas/"
done
cp "$source_dir/fixtures/paths.json" "$source_dir/fixtures/invalid_expectations.json" "$target_dir/"
for kind in threads viewed guide; do
  for validity in valid invalid; do
    mkdir -p "$target_dir/$kind/$validity"
    rm -f "$target_dir/$kind/$validity"/*.json
    for fixture in "$source_dir/fixtures/$kind/$validity"/*.json; do
      cp "$fixture" "$target_dir/$kind/$validity/"
    done
  done
done
(
  cd "$target_dir"
  find . -type f -name '*.json' | LC_ALL=C sort | sed 's|^\./||' | while read -r path; do
    shasum -a 256 "$path"
  done > manifest.sha256
  wc -l < manifest.sha256 | tr -d " " > fixture-count
)
commit="$(git -C "$1" rev-parse HEAD)"
echo "✅ Synced from $1 at $commit; update PROVENANCE.md with that commit" >&2
