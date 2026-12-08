# Standardized Review Protocol Roadmap Status

Tracking integrated progress in `ava-review.nvim` for the six-milestone
decoupling roadmap.

## Milestone Status

| Milestone | Scope | Repository | Status | Integrated Revision | Artifacts | Verification Evidence |
| --- | --- | --- | --- | --- | --- | --- |
| M1-M3 | Canonical XDG protocol, `apps/difit-wrapper` lift-and-shift, and split public skills (`review-prep`, `review-critique`, `review-respond`) | `avandar` | Complete | Merged upstream on `avandar` `develop` | Upstream `avandar` specs, plans, and M3 walkthrough | Upstream suites passing |
| M4 | Adapt `apps/difit-wrapper` to the M1 schemas, XDG layout, and M3 skills | `avandar` | Complete | `2958ed65` on `avandar` `develop` | Upstream `avandar` M4 spec, plan, and walkthrough | Upstream Rust, frontend, live difit, and lint suites passing |
| M5 | Adapt `ava-review.nvim` to the M1 schemas, XDG layout, and M3 skills | `ava-review.nvim` | Complete | `cacee3d6` | [M5 Spec](superpowers/specs/2026-12-07-review-protocol-m5-design.md), [M5 Plan](superpowers/plans/2026-12-07-review-protocol-m5.md), [M5 Walkthrough](code-walkthroughs/2026-12-07_m5-review-protocol.md) | `just check` (fmt, clippy pedantic+nursery, full workspace Rust tests, all Lua specs), `just build`, 4/4 `helper_interop` tests against canonical `review_store.py`, `avandar-code-review`, Superpowers final review, and independent Initial walkthrough |
| M6 | Optional companion artifact UI in `ava-review.nvim` (M6a), legacy `/diff-review` retirement and `.difit/` cleanup in `avandar` (M6b) | `ava-review.nvim` + `avandar` | Complete | `a581ef54` (M6a in `ava-review.nvim`), `07679193` (M6b in `avandar`) | [M6a design](superpowers/specs/2026-12-07-companion-artifacts-ui-m6-design.md), [M6a plan](superpowers/plans/2026-12-07-companion-artifacts-ui-m6.md), [M6a walkthrough](code-walkthroughs/2026-12-07_m6-companion-artifacts-ui.md); upstream `avandar` M6b spec, plan, and walkthrough | Integrated `main` (M6a) verified: `just check`, `just build`, canonical helper interoperability 4/4, real `review-prep` companion interoperability 1/1, `avandar-code-review`, independent final review with fixes verified, and independent `review-prep` walkthrough. Upstream `avandar` `develop` (M6b) integrated and verified |

## Follow-ups

The legacy `diff-review` skill is replaced by `review-prep`, `review-critique`,
and `review-respond`, installed from `AvandarLabs/avandar` and recorded in
`skills-lock.json`. To reinstall them:

```sh
npx skills remove diff-review
npx skills add AvandarLabs/avandar --skill review-prep review-critique review-respond --agent claude-code cursor opencode codex
```
