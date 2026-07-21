# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

idea-space: an iOS "idea-to-action engine" (capture ideas → AI/template/manual plans → daily next actions). Swift 6 strict concurrency, SwiftUI, SwiftData, on-device FoundationModels. iOS 26 minimum, Xcode 26.6. A Go relay backend for the (flag-off) buddy feature lives in `backend/`. Product decisions live in `docs/charter.md`; the current build plan in `docs/v2-plan.md`; per-milestone verification reports in `docs/reports/`.

## Layout — where code goes

- `IdeaSpaceKit/` — **IdeaSpaceCore** package: models, engines, services, AI. Cross-platform (iOS+macOS) so tests run with `swift test` on macOS, no simulator. Never import UIKit here.
- `IdeaSpaceUIKit/` — **IdeaSpaceUI** package: design system + all feature UI. iOS-only; a separate package because `swift test` builds the whole package graph and UIKit imports would break the Core macOS test build.
- `App/`, `Widget/`, `ShareExt/` — thin shells over the packages. Logic goes in Core, not here.
- `UITests/` — XCUITest E2E journey suite (see `UITests/CLAUDE.md`).
- `backend/` — Go relay (see `backend/CLAUDE.md`).

The Xcode project is **generated**: `project.yml` is the source of truth; regenerate with `Scripts/generate.sh` after adding files to App/Widget/ShareExt/UITests (package sources are globbed automatically — no regen needed). Never hand-edit `IdeaSpace.xcodeproj`. `DEVELOPMENT_TEAM` is pinned in `project.yml` so regeneration cannot break on-device signing. Three buddy entitlements (push, Sign in with Apple, associated domains) are commented out in `project.yml` until a paid Apple Developer account exists — a personal team cannot sign them and they block every device build.

## Commands

Every shell that touches Xcode tooling needs this FIRST, as its own command (inline prefixes don't reach `$(xcrun ...)` subshells):

```
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

- Core tests: `Scripts/test-kit.sh` — runs TWO `swift test` processes (main suites, then migration suites). The split is load-bearing; see `IdeaSpaceKit/CLAUDE.md`. Single test: `cd IdeaSpaceKit && swift test --filter <SuiteOrTestName>` (add `--skip SchemaMigrationTests` if filtering broadly).
- UI package compile check (no simulator needed): from `IdeaSpaceUIKit/`: `swift build --triple arm64-apple-ios26.0-simulator --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)"` — parallel agents must pass a unique `--scratch-path`.
- Full app build: `Scripts/build-app.sh <derived-data-suffix>` (unique suffix per parallel consumer).
- E2E suite: `xcodebuild -project IdeaSpace.xcodeproj -scheme IdeaSpace -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' test -only-testing:IdeaSpaceUITests` (~7 min).
- Backend: `cd backend && go vet ./... && go test -race ./...`.

## Hard-won rules (violations have each cost hours)

- **One `xcodebuild` per simulator at a time.** Concurrent runs kill each other's test runners ("Test crashed with signal kill"). Reviewer/builder agents never touch the simulator; one owner runs the E2E gate.
- **`-resultBundlePath` must not already exist** — `rm -rf` it first.
- **Real bugs get fixed, never masked.** No `XCTExpectFailure`/`XCTSkip` around app defects; a masked failure once shipped a broken export.
- **No blocking IPC on the main actor.** `AVAudioSession` activation on main froze the entire app when the audio daemon wedged. Audio/network/server calls run off-main; UI state hops back.
- **Presentation modifiers (`.sheet`/`.alert`/…) never attach to a `Group`/`ForEach` that vends multiple Form rows** — SwiftUI replicates the presenter per row and the duplicates race, tearing the presentation down.
- **The money-path invariant**: only accepting a model-generated draft consumes the Basic AI cap — route any ledger write through `EntitlementService.planConsumesAICap(origin:)` (tested).
- **Privacy boundary**: link enrichment may auto-fetch ONLY shared iCloud-note links. Widening scope (any other automatic network touch of idea content) is a founder decision and must be reflected in the Settings privacy copy.
- Diagnostics like "No such module" / "macro plugin not found" from SourceKit are indexer noise for these packages — trust `swift test`/`xcodebuild`, not the editor gutter.

## Multi-agent workflow (how this repo is built)

Waves of parallel subagents with strict, disjoint folder ownership; contracts/seams are frozen and committed by the tech lead before a wave launches; only the tech lead touches `project.yml` and runs the simulator gate; every wave ends with an adversarial review and a full E2E run from a clean install; a dated verification report goes into `docs/reports/` after every major milestone. Ground rules for agents: `docs/agent-brief.md`.

## Current state (2026-07-13)

v1 shipped (merged to `main`); v1.1 (Waves A–D: Idea Space board, AI-optional, two-phase AI, Notes-import fix, backend-dark) is on `phase2-refinement-and-expansion`. A founder-feedback round (Priority board, shelf removal, Plan-a-Project verbiage, sparse-AI clarification gate, recorder hang fix) is committed WIP at `1c0ff13` — E2E tests 1+2 still need one clean confirming pass. Known deviations behind seams: local StoreKit config (not RevenueCat), house-ad banner (not AdMob), ConsoleAnalytics (not TelemetryDeck), CloudKit off.
