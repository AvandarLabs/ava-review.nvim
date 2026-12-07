# Provenance

These files are byte-identical copies of the Milestone 1 review-protocol
package, `agent-skills/public-skills/review-protocol/` (`schemas/*.schema.json`,
`fixtures/paths.json`, `fixtures/invalid_expectations.json`, and
`fixtures/{threads,viewed,guide}/{valid,invalid}/*.json`) in the `avandar`
repository at commit `ae44e2cb5c9d0da340800f7d84cd78fba37789e9` (the package
last changed in `25ae28a8ece5cd414b375d9d3e4081084978322d`).

Never edit these files by hand. Refresh them only with
`scripts/review-protocol/sync-fixtures.sh <avandar-checkout>`, then update the
commit above. `manifest.sha256` lists one SHA-256 per file and is checked by
`crates/review-protocol/tests/fixture_manifest.rs`. `fixture-count` records the
number of files at the last refresh, so removing a fixture and its hash without
a refresh is detected.
