# Agent brief — idea-space build

You are one of several engineers building idea-space in parallel. The tech
lead owns integration; you own exactly the scope in your prompt.

## v2 addendum (2026-07-12)

- The plan of record is `docs/v2-plan.md`; the relay API contract is
  `docs/backend-api.md`. Read what your prompt points you at before coding.
- The v1 contract freeze has ONE sanctioned exception: the Wave A core agent
  revises `PlanGeneratorContract.swift`, `CaptureInput.swift`, `SchemaV1.swift`
  (additive), and `Analytics.swift` (additive) exactly as its prompt specifies.
  Every other agent treats the post-Wave-A versions as the new frozen contracts.
- `backend/` is a Go module (relay server). Verify with
  `cd backend && go build ./... && go test ./...` and `gofmt -l .` (must print
  nothing). Go rules: stdlib-first HTTP, no frameworks; CGo-free SQLite driver.
- Everything else below still applies (folder ownership, no git, no xcodegen,
  Swift 6 concurrency, verify before reporting).

## What this app is

An iOS "idea-to-action engine": capture ideas (text/voice/photo) → triage an
Inbox → promote to Projects → adaptive plans (flat checklist or milestones) →
a Today view with one next action per project. Read `docs/technical-design.md`
(at minimum the sections named in your prompt) and skim `docs/charter.md` §4–§9
before writing code.

## Layout

- `IdeaSpaceKit/Sources/IdeaSpaceCore` — models, engines, services, plan
  generation, export. Cross-platform (iOS + macOS) so tests run on macOS.
- `IdeaSpaceUIKit/Sources/IdeaSpaceUI` — design system + feature views.
  Separate iOS-only package: UIKit imports are fine here and never break the
  Core test build.
- `IdeaSpaceKit/Tests/IdeaSpaceCoreTests` — Swift Testing (`import Testing`).
  Note: Swift Testing declares its own `Attachment` type — qualify ours as
  `IdeaSpaceCore.Attachment` inside test files.
- `App/`, `Widget/`, `ShareExt/` — thin targets; NOT yours unless your prompt
  says so.

## Hard rules

1. Write ONLY inside the folder(s) your prompt assigns. Never edit
   `Package.swift`, `project.yml`, `*.xcodeproj`, or another agent's folder.
2. The contracts are FROZEN: `Models/SchemaV1.swift`, `Models/ModelTypes.swift`,
   `Models/Persistence.swift`, `PlanGeneration/PlanGeneratorContract.swift`,
   `Services/EntitlementContract.swift`, `Services/Analytics.swift`,
   `AppEnvironment.swift`, `Features/FeatureRoots.swift` (type names/signatures).
   If a contract seems wrong or insufficient, STOP and say so in your report —
   do not change it.
3. No git commands. No `xcodegen`. No installing anything.
4. Swift 6 strict concurrency. SwiftData models are not Sendable — touch them
   from @MainActor (services/views) or take them as synchronous inputs
   (engines). Value types crossing tasks must be Sendable.
5. Minimum iOS 26 — use current APIs freely, no availability guards for older
   OS versions.
6. Comments only for constraints code can't express. No "added by", no
   narration.

## Verify before reporting (required)

`export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` FIRST, as its
own command (an inline `VAR=… cmd` prefix does not reach the `$(xcrun …)`
subshell). Always use your own scratch path — parallel agents share the
checkout — and if you create any temp working dirs, namespace them with your
agent name (agents have clobbered each other's temp dirs before).

- Core code + tests (from `IdeaSpaceKit/`):
  `swift test --scratch-path .build/agent-<yourname>`
- UI code, iOS compile check (from `IdeaSpaceUIKit/`):
  `swift build --triple arm64-apple-ios26.0-simulator --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" --scratch-path .build/agent-<yourname>-ios`

The full app cannot be built yet (simulator runtime still installing) — do not
try xcodebuild.

## Report format (your final message)

Raw data for the tech lead, not prose for a user: files created/changed;
public API you added (signatures); what you tested and the result (paste the
final test-run line); assumptions or open issues; anything you noticed that
another wave should fix.
