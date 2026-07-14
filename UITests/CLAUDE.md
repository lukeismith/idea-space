# CLAUDE.md — UITests (IdeaSpaceUITests)

XCUITest E2E journey suite. This is the release gate: it drives the real app on a simulator from a clean install and screenshots every meaningful screen.

## Running (tech lead only — never from parallel agents)

```
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer   # own command first
xcrun simctl uninstall booted com.lukesmith.ideaspace              # true first-run
xcrun simctl privacy booted grant microphone com.lukesmith.ideaspace
xcrun simctl privacy booted grant photos com.lukesmith.ideaspace
rm -rf <path>/run.xcresult                                         # must not pre-exist
xcodebuild -project IdeaSpace.xcodeproj -scheme IdeaSpace -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' \
  -resultBundlePath <path>/run.xcresult \
  test -only-testing:IdeaSpaceUITests          # ~7 min; narrow with /JourneyTests/test3Export
```

**One xcodebuild per simulator** — concurrent runs kill each other's runners ("Test crashed with signal kill"). xcodebuild's reinstall resets `simctl privacy` grants, so system alerts still appear in-test; `handleSystemAlert` handles them.

## Structure and conventions

- `JourneyTests.swift`: XCTest runs methods alphabetically — `test1FullJourney` creates all app state (onboarding → captures → board → plan → today → library); `test2…`–`test5…` build on it across fresh launches (app data persists). Don't reorder or rename without preserving that ordering.
- `JourneySupport.swift`: helpers — `snap(app,"NN-name")` (keepAlways attachment; stable sortable names), `snapScreen` (whole display — required for out-of-process UI like pickers/share sheets), `goToTab`, `handleSystemAlert`, `tapLeftEdge` (row check-off circles hidden from AX), `hold` (fixed waits — prefer `waitForExistence`).
- Screenshots: export with `xcrun xcresulttool export attachments --path run.xcresult --output-path dir` (UUID files + `manifest.json` mapping names); repo copies live in `Screenshots/` (v1) and `Screenshots/v2/`.
- Failure triage order: per-test summary via `xcresulttool get test-results summary`, the automatic failure screenshot, the "App UI hierarchy" text attachment, then the screen recording (extract frames with AVAssetImageGenerator — `ffmpeg` isn't installed). "Failed to get matching snapshots: Timed out" = the APP's main thread is hung, not a test bug: check for blocking calls on the main actor.

## Simulator limitations (documented; don't fight them)

- PHPicker's photo grid is out-of-process — not queryable; the library path is verified by the picker appearing, no photo idea is created.
- StoreKit config binds to the scheme's RUN action — paywall pricing never loads under `test`; the fallback state is the expected screenshot.
- FoundationModels availability varies by host — plan generation tests accept the AI path or the template fallback (voice transcription of sim silence yields "Voice memo"; also fine).
- `simctl openurl` raises an untappable SpringBoard confirm — deep links are driven through Safari in-test.
- A masked failure is worse than a red suite: never wrap an app defect in `XCTExpectFailure` — fix the app or hand the failure to the tech lead.
