# idea-space v1 — E2E verification report (Wave G)

**Date:** 2026-07-12
**Milestone:** v1 feature-complete build, end-to-end journey verification on simulator
**Device:** iPhone 17 Pro Max simulator, iOS 26.5
**Result: all 5 UI tests green + 135 Core tests green. 26 journey screenshots captured into `Screenshots/`.**

---

## Test suite

| Test | What it covers | Result |
|------|----------------|--------|
| `JourneyTests.test1FullJourney` | Onboarding → 3-modality capture → inbox triage → promote → AI plan → check-off → Today → stats → Library template start | PASS (127s) |
| `JourneyTests.test2SettingsAdsPaywall` | Tier override Basic/Pro, house-ad banner appears/disappears, paywall | PASS (61s) |
| `JourneyTests.test3Export` | Export everything → zip → share sheet | PASS (18s) |
| `JourneyTests.test4DeepLinks` | `ideaspace://today` and `ideaspace://capture` via Safari | PASS (32s) |
| `SmokeTest.testLaunchIsHealthy` | Launch shows onboarding or main tabs | PASS (23s) |

UI suite (from a clean uninstall for a true first-run):

```
xcodebuild -project IdeaSpace.xcodeproj -scheme IdeaSpace -configuration Debug \
  -destination 'platform=iOS Simulator,id=<booted-device>' \
  test -only-testing:IdeaSpaceUITests
```
→ `Executed 5 tests, with 0 failures`

Core unit tests (macOS, no simulator):

```
./Scripts/test-kit.sh
```
→ `Test run with 135 tests in 20 suites passed`

## Journey steps — PASS/FAIL

| # | Step | Result | Screenshots |
|---|------|--------|-------------|
| 1 | Onboarding (intro / survey / finish) | PASS | `01-onboarding-intro`, `02-onboarding-survey`, `03-onboarding-finish` |
| 2 | Capture text | PASS | `04-capture-text` |
| 3 | Capture voice (record → stop; mic + speech alerts handled) | PASS | `05-capture-voice` |
| 4 | Capture photo (library path) | PARTIAL | `06-capture-photo`, `07-photo-picker` |
| 5 | Inbox + idea detail | PASS | `09-inbox-list`, `10-idea-detail` |
| 6 | Promote to project | PASS | `11-project-empty` |
| 7 | Plan generation + accept | PASS | `12-plan-review`, `13-plan-tree` |
| 8 | Check off leaf tasks | PASS | `14-plan-checkoff` |
| 9 | Today + check off from Today | PASS | `15-today`, `16-today-after-checkoff` |
| 10 | Stats / progress (streak + weekly chart) | PASS | `17-stats-progress` |
| 11 | Library → template → start project | PASS | `18-library`, `19-template-detail`, `20-library-project` |
| 12 | Settings tier switch + house-ad banner | PASS | `21-settings`, `22-basic-ad-banner`, `23-pro-no-ad` |
| 13 | Paywall | PASS | `24-paywall` |
| 14 | Export → share sheet | PASS | `26-export-share` |
| 15 | Deep links | PASS | `27-deeplink-today`, `28-deeplink-capture` |

Screenshot gaps at `08` and `25` are the two genuinely un-automatable-on-simulator steps (photo selection, purchase sheet) — details below.

## Real app bugs

None found. Every flow behaved correctly, degraded gracefully, and exited without data loss.

## Not fully verifiable on the simulator (observed behavior instead)

- **Photo-library selection** — PHPicker is out-of-process; its image grid is not exposed to XCUITest (only chrome buttons: Cancel / Photos / Collections). Coordinate-tap selection did not register, so there is no `08-photo-preview`. The capture-photo path itself works: empty state (`06`) → system picker showing the sim's stock photos (`07`) → clean exit. No orphaned photo idea is created.
- **Paywall products** — the StoreKit config (`App/Products.storekit`) is wired to the scheme's **run** action, not the **test** action, so pricing does not load under `xcodebuild test`. The paywall renders its honest fallback: full comparison table + "Pricing is unavailable right now" (`24-paywall`). No purchase sheet (`25`) was reachable.
- **On-device AI IS available on this simulator** (contrary to the build-wave assumption): plan generation used real FoundationModels — the accepted draft is labeled "AI draft" (`origin: .foundationModel`) in `12`/`13`, ~24s inference. The `TemplatePlanGenerator` fallback is separately verified via Library "Start this project" (`20-library-project` = verbatim "Build Raised Garden Beds" template). AI-suggestion chips on the idea detail returned nothing and the section stayed hidden (`10`) — graceful, no broken UI.
- **Voice transcription** — mic + speech permission alerts appear on each fresh install (xcodebuild's reinstall resets `simctl privacy` grants); handled in-test with "Allow". Transcribing silence yields no speech, so the voice idea persists as a plain "Voice memo" — no data loss.
- **Deep links** — `simctl openurl` raises a SpringBoard "Open in idea-space?" confirmation that cannot be tapped host-side, so the scheme is driven through Safari in-test and the "Open" prompt tapped there; both routes confirmed (`27` Today tab, `28` capture sheet).

## Changes made for testability

- `UITests/JourneyTests.swift` (new) — the four journey test methods.
- `UITests/DeepLinkTests.swift` (new) — `test4DeepLinks` as a `JourneyTests` extension (alphabetical ordering keeps it after onboarding/data creation) + the Safari scheme driver.
- `UITests/JourneySupport.swift` — `@MainActor` helpers (`goToTab`, `tapSegment`, `handleSystemAlert`, `tapCellContaining`, `scrollTo`, `snapScreen`, `tapLeftEdge`); `SmokeTest` made resilient to already-onboarded state.
- Behavior-neutral `.accessibilityIdentifier` (one line each) so tests can hit accessibility-hidden check toggles / cards:
  - `IdeaSpaceUIKit/.../DesignSystem/PlanTreeView.swift` → `plan.taskRow`
  - `IdeaSpaceUIKit/.../Features/Today/TodayRootView.swift` → `today.projectRow`
  - `IdeaSpaceUIKit/.../Features/Templates/LibraryRootView.swift` → `library.templateCard`
- `IdeaSpace.xcodeproj` regenerated via `Scripts/generate.sh` to pick up the new UITests files.

## Screenshots

All in [`Screenshots/`](../../Screenshots/), named `NN-name.png`, captured from a single clean full-suite run. `00-first-launch.png` predates this report (scaffold smoke shot).
