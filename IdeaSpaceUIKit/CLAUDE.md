# CLAUDE.md — IdeaSpaceUIKit (IdeaSpaceUI)

iOS-only package: design system + all feature UI. It exists separately from IdeaSpaceKit so UIKit imports can never break the Core macOS test build. Depends on IdeaSpaceCore via `.package(path: "../IdeaSpaceKit")`.

## Verify

No unit tests here — the gate is compiling for the iOS simulator triple, from this directory:

```
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer   # own command first
swift build --triple arm64-apple-ios26.0-simulator --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)"
```

Parallel agents: add a unique `--scratch-path`. Behavior is verified by the E2E suite (`UITests/`), which only the tech lead runs.

## Structure

- `DesignSystem/` — `Theme` tokens (spacing/fonts/colors), reusable components (`PlanTreeView`, `CaptureButton`, `EmptyState`, `AdSlotView`, `BoardDropZone`, …) and `DesignSystemGallery` (add new components to the gallery). Calm, warm-paper aesthetic; respect `Reduce Motion` on every animation (prefer opacity/shadow changes over motion when it's on).
- `Features/<Slice>/` — one folder per feature slice (IdeaSpace board, Capture, ProjectDetail, Today, Templates, Onboarding, Settings, Paywall, Export, NotesImport). Feature roots keep frozen public signatures (`CaptureSheetView()`, `PaywallView()`, `ProjectDetailView(project:)`, …) so cross-feature references always compile.
- `AppEnvironment.live()` wires the seams: entitlements, `[FoundationModelsPlanGenerator(), TemplatePlanGenerator()]`, `HouseAdProvider` (stand-in for AdMob behind `AdProviding`), ConsoleAnalytics. Swap implementations at the seam, never inline.

## Rules that came from real bugs

- **Never attach `.sheet`/`.alert`/`.confirmationDialog` to a `Group`/`ForEach` vending multiple Form rows** — the modifier replicates onto every row and the duplicate presenters race, dismissing the presentation (~1.5s flash). Hang presentations off exactly one view.
- **No blocking IPC on the main actor** — `AVAudioSession` activation/deactivation runs in detached tasks (`VoiceRecorder`); a wedged audio server must degrade to "didn't engage," never a frozen UI.
- `AdSlotView` self-gates on entitlement — mount it unconditionally; it renders `EmptyView` for Trial/Pro.
- Board (`Features/IdeaSpace/`): three boards keyed by `IdeaStatus` (.inbox = "Idea Space", .priority, .someday). Positions persist via `Idea.boardX/boardY`; writes happen on drag-END only; `BoardLayout` is pure math (deterministic per-UUID scatter/rotation — keep it store-free). Moves between boards nil the position so cards re-scatter. Every board action must stay reachable in list mode (accessibility parity) and via VoiceOver custom actions.
- User-facing verbiage: "Plan a Project" (never "Promote"); the tab is "Idea Space". Internal identifiers keep their old names.
- Debug affordances testers rely on: Settings tier override (`debug.entitlementOverride`), the AI-assistance master toggle (`AIAssistPreference` — plain UserDefaults, not observable; views re-read it on render).
