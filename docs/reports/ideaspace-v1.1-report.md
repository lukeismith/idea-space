# idea-space v1.1 — release-readiness report (Waves C + D)

**Date:** 2026-07-13
**Milestone:** v1.1 release candidate — Waves A+B consolidated through adversarial review (Wave D) + backend feature-complete (Wave C, ships dark)
**Verified at:** `dc73d39` + this report's commit, branch `phase2-refinement-and-expansion`
**Result: all gates green. v1.1 (app-only) is release-ready pending founder device testing.**

---

## Gates

| Gate | Result |
|---|---|
| Core suites (`Scripts/test-kit.sh`, two isolated processes) | **210 tests / 30 suites + 3 migration tests — green, 5 consecutive flake-free runs** |
| UI package (iOS simulator triple) | Build complete |
| Backend (`go vet`, `gofmt`, `go test -race ./...`) | 41 test funcs (55 w/ subtests) green |
| Full E2E, clean install, iPhone 17 Pro Max / iOS 26.5 | **6/6 passed** (journey 192s incl. real on-device AI draft) |

## Wave D — what the adversarial review caught and what was done

**HIGH · SchemaV2 was in-place, not versioned → implemented properly.** The wave had added `boardX`/`boardY` inside SchemaV1 (still 1.0.0, no stage). Now: frozen namespaced `SchemaV1` (the exact shipped shape), `SchemaV2` (2.0.0) as the current models, a lightweight migration stage, and a **faithful shipped-v1-store migration test** proving lossless upgrade (nil board fields, relationships intact, restamp, clean second open). The test lives in an isolated process (`IdeaSpaceMigrationTests` via two-phase `test-kit.sh`) because materializing both schema versions corrupts SwiftData's global entity registry under parallel container creation — a sharp edge now documented in three places.

**MEDIUM · Privacy boundary on link enrichment → narrowed + disclosed.** Auto-enrichment fetched ANY shared bare URL on every foreground, contradicting "your ideas never leave your devices," with no off switch. Now: only shared **iCloud-note** links are auto-fetched (unambiguous import intent), `enrich()` self-guards on source, the WebView uses a non-persistent cookie store, and the Settings promise discloses the shared-note fetch. Founder may widen scope later — it's a one-guard change, deliberately conservative for v1.1.

**MEDIUM · Money-path invariant untested → pinned behind a seam.** "Assessment/clarify/template/manual never consume the Basic cap; only accepting a model draft does" now lives in `EntitlementService.planConsumesAICap(origin:)` with a 4-case test; `acceptDraft` routes through it.

**UI bugs (found+fixed by review):** adding a manual step under a completed milestone left the milestone stale-complete (cascade reconcile added); double-tapping "Draft with AI" cancelled its own assessment and orphaned the spinner (re-entry guard added).

**Hardening:** buddy snapshot `contentHash` length-prefixes titles (delimiter injection could skip a PUT); dead `AIGateSheet(remaining:)` param removed; preview copy de-Inboxed.

**Verified clean by review:** money path (cap checked pre-assessment, consumed exactly once on acceptance), buddy features fully flag-OFF with negative UI tests, no other Group-attached presenters (the export-bug pattern), no masked or weakened tests anywhere, board drag math (drag-end writes, no off-canvas loss, idempotent seeding), AI toggle hides every entry point.

## Deferred (reported, judged shippable)

- Journey test falls back to templates if on-device AI errors (AI success isn't hard-asserted — environmental on simulators).
- Board card count is a soft assertion (voice capture can fail to engage on cold sims; the specific idea is still hard-checked in list mode).
- Paywall/caps copy stays AI-centric even with the AI toggle off (product-call, cosmetic).
- `AIAssistPreference` isn't observable — a live project view updates its AI buttons on next render, not instantly (low).
- Export markdown has `# Ideas` + `## Ideas` doubled heading (cosmetic).
- `ShareViewController` assumes text never rides on the same provider as a URL — needs one real-device Notes share to confirm (below).

## Wave C — backend (ships dark)

Go relay in `backend/`: SIWA JWKS auth + session JWTs, devices, share lifecycle, ≤64KB snapshot PUT/GET, canned reactions, durable push outbox with retry/backoff, per-user rate limiting, GDPR `DELETE /v1/me`, AASA + universal-link endpoints, embedded migrations, systemd/Caddy/Litestream/CI, deploy runbook. **Founder account items before dark deploy:** domain, Hetzner box, R2 bucket (optional), Apple Developer (SIWA on the App ID + APNs `.p8`).

## Founder device-test checklist (the last v1.1 gate)

1. Install v1.1 over your live v1 data — first launch runs the SchemaV1→V2 migration for real (it's test-proven, but yours is the store that matters).
2. Share a note from Apple Notes via **Send Copy** (text should land as an idea) and via **Collaborate** (link should enrich into the note text, or show the remediation card).
3. Launch from Xcode → paywall shows live pricing; test purchase.
4. Play with the board on real touch — drag feel, shelf, triage edges.

## Commands

```
Scripts/test-kit.sh                                  # Core + migration (two processes)
cd backend && go test -race ./...                    # relay
xcodebuild -project IdeaSpace.xcodeproj -scheme IdeaSpace -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' \
  test -only-testing:IdeaSpaceUITests                # full E2E, ~7 min
```
