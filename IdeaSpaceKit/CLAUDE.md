# CLAUDE.md — IdeaSpaceKit (IdeaSpaceCore)

Core package: SwiftData models, pure engines, services, AI pipeline. Cross-platform (iOS 26 + macOS 26) precisely so `swift test` runs on macOS — never import UIKit/SwiftUI here.

## Schema versioning — read before touching Models/

- `Models/SchemaVersions.swift` holds the version lineage: `SchemaV1`/`SchemaV2` (frozen namespaced copies of the EXACT shapes that shipped — never edit, never extend) → `SchemaV3` (the live top-level classes in `Models/Models.swift`) + lightweight migration stages. New fields → new SchemaVN + stage; never mutate a shipped version in place (two different schemas sharing a version number poisons every future migration).
- CloudKit-compat rules for all models: every property optional or defaulted, no `#Unique`, relationships optional with the inverse declared on exactly one side.
- **Registry corruption hazard**: materializing two same-named `@Model` entity sets in one process (i.e., evaluating the migration plan) corrupts SwiftData's global registry under parallel container creation — casts start resolving "Idea" to the wrong class ~1 in 3 runs. Consequences, all load-bearing:
  - `Persistence.modelContainer(inMemory: true)` deliberately skips the migration plan.
  - Migration tests live in the isolated `IdeaSpaceMigrationTests` target and `Scripts/test-kit.sh` runs TWO processes (`--skip SchemaMigrationTests`, then `--filter SchemaMigrationTests`). Keep it that way; never merge them.
- Typed accessors over raw strings live in `Models/ModelTypes.swift`. `IdeaStatus.archived` is retired — kept only to decode legacy rows; nothing may write it (`IdeaReconciliation` folds them into `.someday`).

## AI pipeline (PlanGeneration/)

- `PlanGeneratorContract.swift` is a FROZEN contract — additive changes only, blessed by the tech lead.
- Flow: `assessContext` (phase 1, may return clarifying questions) → `generatePlan` (phase 2). `PlanContextGate` deterministically forces questions for bare-title ideas — the on-device model's "sufficient" verdict is NOT trusted for sparse context (it has a documented bias). Non-empty `clarifications` releases the gate (prevents question loops; keeps "Just draft it" working).
- Assessment/clarification never consume the Basic AI cap; only draft acceptance does (`EntitlementService.planConsumesAICap`).
- `FoundationModelsPlanGenerator` uses `@Generable` guided generation (no JSON parsing); everything still passes `DraftValidator`. The `#if canImport(FoundationModels)` branch DOES compile on macOS here, so `swift test` type-checks the real SDK mirror types. `TemplatePlanGenerator` (14 bundled DIY templates) is the fallback and also powers the Library.
- Prompt changes: keep `PromptBuilder`'s 4000-char context budget; add EvalHarness cases for behavior changes (sparse cases must draw questions, rich cases must not).

## Services worth knowing before editing

- `LinkEnrichmentService`: PRIVACY BOUNDARY — auto-fetches ONLY share-sourced, bare iCloud-note links; non-persistent WKWebView cookie store; enrichment always ends with a non-nil title so ideas leave the sweep queue. Widening the fetch scope is a founder decision.
- `ImageEnrichment/`: on-device Vision pipeline over photo attachments (same sweep-with-terminal-state pattern as link enrichment — every visited photo ends with non-nil `enrichmentJSON`, even on failure). All stages are local ImageIO/Vision calls: no network, no privacy-copy implications, and it must never touch the Basic AI cap.
- `Entitlements/`: resolution order DEBUG override → pro → trial → basic; `TrialClock` earliest-wins across iCloud KV + UserDefaults; `UsageLedger` month key is Gregorian-pinned.
- Engines (`NextActionEngine`, `StatsEngine`, `PlanCascade`) are pure nonisolated functions over model snapshots — keep them store-free and side-effect-free; that's why they're trivially testable.
- `Services/Social/` is the buddy relay client surface (flag-off via `BuddyConfig`); `SnapshotBuilder.contentHash` length-prefixes titles — keep canonicalization injection-proof.

## Tests

`Scripts/test-kit.sh` from repo root (exports DEVELOPER_DIR itself). Swift Testing (`@Test`/`#expect`), parallel by default — tests must not share mutable global state; in-memory containers via `Persistence.modelContainer(inMemory: true)`. Qualify `IdeaSpaceCore.Attachment` where it collides with `Testing.Attachment`.
