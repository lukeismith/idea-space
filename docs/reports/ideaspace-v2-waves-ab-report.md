# idea-space v2 Waves A+B — verification report

**Date:** 2026-07-13
**Milestone:** v2 Waves A+B feature-complete (the app-only v1.1 candidate set from `docs/v2-plan.md`)
**Device:** iPhone 17 Pro Max simulator, iOS 26.5
**Verified at:** `a9bec2c` (branch `phase2-refinement-and-expansion`)
**Result: full clean-install UI suite green (6/6) + Core 208/208 green. One real app bug found and fixed (export share sheet).**

---

## What this milestone contains

- **Contract v2** (purely additive): `IdeaContext.clarifications`, `PlanAssessment`, `PlanGenerating.assessContext(for:)` with a default "sufficient" implementation — `TemplatePlanGenerator` and all pre-existing tests compiled untouched.
- **SchemaV2** (first shipped migration): additive optional `boardX`/`boardY` on `Idea`, lightweight migration stage.
- **Idea Space board** (Inbox retired): pannable cork-board canvas, draggable idea cards, "New" shelf, drag-to-edge triage, list mode retained for accessibility. Tab renamed **Ideas**, title **Idea Space**.
- **Human-first planning**: manual plan builder is the primary empty-plan UI; "Use a template" / "Draft with AI" demoted to secondary actions; master **AI assistance** toggle in Settings; manual plans record `origin: .manual`.
- **Two-phase AI**: assessment pass → up to 3 skippable clarifying questions → generation. Assessment does not consume the Basic AI cap.
- **Notes-import fix**: `SharedPayloadReader` carries text+URL together; `LinkEnrichmentService` (LinkPresentation + best-effort iCloud-notes extraction); guide rewritten around **Send Copy**; remediation card for bare note links.
- **Buddy scaffolding**: `BuddySection`/`BuddyConfig` ship flag-OFF and render nothing (verified by test).
- **Signing**: `DEVELOPMENT_TEAM` pinned in `project.yml`; verified to survive `Scripts/generate.sh` regeneration.

## Test suites

| Suite | Result |
|---|---|
| Core (`Scripts/test-kit.sh`, macOS) | **208 tests / 29 suites — all passed** (v1 baseline was 135/20) |
| UI E2E (clean install, full suite) | **6/6 passed** |

| UI test | Covers | Time |
|---|---|---|
| `test1FullJourney` | onboarding → 3-modality capture → board seed/shelf → idea detail → promote → **manual plan** → **AI draft w/ clarify** → check-offs → Today/stats → library | 204s |
| `test2SettingsAdsPaywall` | AI toggle present+ON, buddy UI absent, tier switch, house ad on/off, paywall | 77s |
| `test3Export` | export → share sheet presents **and stays up** (2s regression guard) | 19s |
| `test4DeepLinks` | `ideaspace://today`, `ideaspace://capture` via Safari | 34s |
| `test5NotesImportGuide` | rewritten guide, load-bearing "Send Copy" instruction | 19s |
| `SmokeTest.testLaunchIsHealthy` | launch sanity | 23s |

31 screenshots in [`Screenshots/v2/`](../../Screenshots/v2/) (`01`–`32`; `08` unused), including the new surfaces: `09-ideas-board`, `10-ideas-list`, `13-manual-plan`, `14-ai-clarify`, `25-settings-ai-toggle`, `32-notes-import-guide`.

## Bugs

**Export share sheet self-dismissed (~1.5s) — found, root-caused, fixed.**
`ExportDataView` attached `.sheet(item:)` to a `Group` of Form rows; SwiftUI replicates the modifier onto every vended row, so one tap created duplicate presenters whose racing presentations tore the sheet down. A latent v1 bug surfaced by v2's Settings layout changes. Fix: the sheet hangs off the Button row alone (`ExportDataView.swift`). The E2E agent that found it had wrapped the failure in a non-strict `XCTExpectFailure`; that mask was removed — `test3Export` asserts strictly again plus a stays-up regression guard. **Process rule reaffirmed: real bugs get fixed, never masked as expected failures.**

## Simulator limitations (unchanged from v1 report)

PHPicker grid selection is out-of-process (no photo idea created; picker appearance verified — plus a settle-delay hardening after an AX-snapshot crash); StoreKit purchase sheet requires launch-from-Xcode (run-action config); deep-link confirmation driven via Safari; transcribing silence yields a plain "Voice memo".

## Commands

```
Scripts/test-kit.sh                       # Core, no simulator
xcodebuild -project IdeaSpace.xcodeproj -scheme IdeaSpace -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' \
  test -only-testing:IdeaSpaceUITests     # full E2E, ~7 min
```

## Not yet in this milestone

Wave C (Go backend `backend/`, buddy client behind flag) and Wave D (adversarial review — **gates the v1.1 release**) per `docs/v2-plan.md` sequencing. Remaining v1 nits (export `.heic` naming, idea-level photos in zip, streak milestone counting) are still open and queued for the Wave D pass.
