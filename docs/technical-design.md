# idea-space — Technical Design (v1)

*Drafted 2026-07-11 against the resolved charter (`docs/charter.md`). This is the build-facing document: it fixes the project structure, data model, and service seams before week 1 starts. Items marked **✓verify** are SDK-level details to confirm against current Apple documentation during week-1 setup — the design doesn't change if they're slightly off, but code shouldn't assume them untested.*

---

## 0. Principles

1. **Boring architecture.** First solo Swift app: stock SwiftUI patterns, first-party frameworks wherever one exists, exactly four third-party dependencies (§14). No architecture framework (no TCA, no VIPER) — plain SwiftUI views + observable services.
2. **Protocol seams only where the charter demands optionality.** `PlanGenerator` (on-device / template / cloud are swappable), `AdProvider`, `Analytics`. Everything else is a concrete type.
3. **Pure engines.** Anything with logic worth unit-testing — next-action selection, stats/streaks, template instantiation, Markdown export — is a pure function library with no UI or store dependency. This is where the charter's ~15–20% test effort goes.
4. **Value types at the AI boundary.** SwiftData models never flow into prompts; generated drafts never flow directly into the store. `IdeaContext` in, `PlanDraft` out, explicit user acceptance converts a draft into persisted `PlanNode`s.

## 1. Targets & project layout

```
IdeaSpace.xcodeproj
├── IdeaSpace            (app target, iOS 26.0 deployment)
│   ├── App/             entry point, DI container, routing, deep links
│   ├── Features/        Capture, Inbox, Triage, ProjectDetail, PlanEditor, Today,
│   │                    Templates, Stats, Onboarding+Survey, NotesImport, Paywall,
│   │                    Settings, Export
│   ├── Ads/             AdService + AdBannerView (GMA SDK lives ONLY in this target)
│   └── DesignSystem/    tokens, CaptureButton, PlanTreeView, haptics, celebration
├── IdeaSpaceKit         (local Swift package — shared by all targets)
│   ├── Models/          SwiftData schema + VersionedSchema migrations
│   ├── Engines/         NextActionEngine, StatsEngine, TemplateEngine,
│   │                    MarkdownExporter  ← pure, fully unit-tested
│   └── Services/        CaptureService, TranscriptionService, PlanGeneration
│                        (protocol + implementations), EntitlementService,
│                        AnalyticsService, NotificationService, AudioCleanup
├── IdeaSpaceWidget      (WidgetKit extension)
└── IdeaSpaceShare       (share extension)
```

- **App group** (`group.<bundle-id>`) holds the SwiftData store and attachment files so the widget and share extension can read/write the same data.
- Swift 6 language mode with strict concurrency from day one — the compiler catches data races an AI-assisted newcomer won't.
- Xcode current stable (iOS 26 SDK) for the build; re-verify on the iOS 27 GM in September per charter risk #3.

## 2. Data model (SwiftData)

### Entities

```swift
@Model final class Idea {
    var id: UUID = UUID()
    var createdAt: Date = Date.now
    var sourceRaw: String = "text"        // text | voice | photo | share
    var statusRaw: String = "inbox"       // inbox | someday | archived | promoted
    var title: String?
    var body: Data?                       // AttributedString, codable-encoded (§2.3)
    var transcript: String?               // voice captures
    var tags: [String] = []
    @Relationship(deleteRule: .cascade, inverse: \Attachment.idea)
    var attachments: [Attachment]? = []
    var project: Project?                 // set when promoted
}

@Model final class Project {
    var id: UUID = UUID()
    var createdAt: Date = Date.now
    var completedAt: Date?
    var title: String = ""
    var notes: Data?                      // rich text
    var statusRaw: String = "active"      // active | done | archived
    var domainTag: String?                // "diy" etc. — tunes AI prompts
    @Relationship(deleteRule: .cascade, inverse: \PlanNode.project)
    var nodes: [PlanNode]? = []           // top-level nodes have parent == nil
    @Relationship(deleteRule: .cascade, inverse: \Material.project)
    var materials: [Material]? = []
    @Relationship(deleteRule: .cascade, inverse: \Attachment.project)
    var attachments: [Attachment]? = []
    var sourceIdea: Idea?
}

@Model final class PlanNode {              // the plan is a tree; checklist = depth 1
    var id: UUID = UUID()
    var title: String = ""
    var detail: Data?                     // rich text
    var kindRaw: String = "task"          // milestone | task
    var orderIndex: Int = 0
    var isComplete: Bool = false
    var completedAt: Date?
    var effortMinutes: Int?               // padded per planning-fallacy guardrail
    var isPinnedNextAction: Bool = false  // user override for the Today engine
    var parent: PlanNode?
    @Relationship(deleteRule: .cascade, inverse: \PlanNode.parent)
    var children: [PlanNode]? = []
    var project: Project?
}

@Model final class Material {             // DIY materials/tools list
    var id: UUID = UUID()
    var name: String = ""
    var quantity: String?
    var isAcquired: Bool = false
    var project: Project?
}

@Model final class Attachment {
    var id: UUID = UUID()
    var createdAt: Date = Date.now
    var typeRaw: String = "photo"         // photo | audio
    @Attribute(.externalStorage) var data: Data?   // photos: synced via CloudKit
    var localFilename: String?            // audio: on-disk only, NOT synced (§2.4)
    var expiresAt: Date?                  // audio: createdAt + 30d
    var transcriptComplete: Bool = false
    var idea: Idea?
    var project: Project?
}

@Model final class UserProfile {          // singleton row
    var projectKinds: [String] = []
    var structureAppetite: String = "balanced"
    var tone: String = "coach"            // cheerleader | coach | drill-sergeant | facts
    var notificationAppetite: String = "daily"
    var notificationHour: Int = 9
    var firstLaunchAt: Date = Date.now
}

@Model final class UsageLedger {          // Basic-tier AI cap (3 plans/month)
    var monthKey: String = ""             // "2026-07"
    var aiPlanCount: Int = 0
}
```

### 2.1 CloudKit compatibility rules (apply to every entity)

SwiftData + CloudKit mirroring imposes: **every property optional or defaulted; no `#Unique` constraints; every relationship optional with an explicit inverse; no `.deny` delete rules**. Enums are stored as raw `String`s (`statusRaw` + a computed typed accessor) — schema-stable and CloudKit-friendly. **✓verify** the current constraint list in week 1.

### 2.2 CKShare-shapedness (for v2 social)

Every record reachable from a `Project` (nodes, materials, attachments) references only within that project's subtree — no cross-project relationships, ever. A v2 share can then use the `Project` as the share root with no schema migration. Known gap: SwiftData has no first-class CKShare API (**✓verify**); v2 may need `NSPersistentCloudKitContainer` coexistence. That's a v2 implementation cost, not a v1 schema cost — which is exactly why the shape rule is enforced now.

### 2.3 Rich text storage

Notes fields (`Idea.body`, `Project.notes`, `PlanNode.detail`) store a Codable-encoded `AttributedString`, edited with the iOS 26 rich `TextEditor` (**✓verify** API surface). The formatting palette is deliberately restricted — bold, italic, lists, headings — so the Markdown export converter stays a trivial, testable pure function. Cut-order fallback: render/edit as plain text; the stored type doesn't change.

### 2.4 Attachment storage split

- **Photos**: compressed HEIC in `Attachment.data` with `.externalStorage` — SwiftData keeps large blobs out of the store file and CloudKit syncs them as assets.
- **Audio**: file on disk in the app-group container, referenced by `localFilename`, **never synced** — it auto-deletes 30 days after transcription anyway (`AudioCleanup` sweeps expired files on app launch), and only the transcript has long-term value. Saves users' iCloud quota.

### 2.5 Versioning

`VersionedSchema` + `SchemaMigrationPlan` from v1.0 even while there's nothing to migrate — retrofitting versioning after launch is the classic SwiftData trap. Additive-only changes wherever possible (CloudKit can't delete fields).

## 3. Sync

CloudKit **private database** via SwiftData's built-in mirroring (`ModelConfiguration(cloudKitDatabase:)`): no accounts, no server, no custom sync code, offline-first by default. Operational discipline:

- Separate dev/prod CloudKit container environments; **deploy the schema to production before the first TestFlight build** (the classic gotcha — beta users on a prod container with an undeployed schema sync nothing).
- Sync testing needs two physical devices signed into the same Apple ID; the simulator is unreliable for CloudKit.
- No sync-conflict UI in v1: last-writer-wins on scalar fields is acceptable for a single-user private database.

## 4. Capture pipeline

One funnel entry: `CaptureService.capture(_ input: CaptureInput) -> Idea` where `CaptureInput` is `.text(String)`, `.voice(URL)`, `.photo(Data, caption: String?)`, or `.shared(NSItemProvider payload)`. Every path lands an `Idea` with `status == .inbox`.

- **Text**: capture sheet one tap from anywhere (persistent toolbar button), keyboard up immediately.
- **Voice**: one-tap record (`AVAudioSession`) → async on-device transcription via the iOS 26 `SpeechAnalyzer`/`SpeechTranscriber` API (**✓verify** exact types). Idea appears in Inbox instantly with a "transcribing…" state; a retry queue handles failures; audio gets `expiresAt = now + 30d`.
- **Photo**: camera or `PhotosPicker`; downscale + HEIC-compress before storing; optional caption.
- **Share extension**: accepts text, URLs, and images; writes directly into the shared store; the guided **Notes-import flow** (onboarding card + Settings entry) is pure UX teaching users to share notes out of Apple Notes — there is no Notes API.
- **Widget**: shows today's next action (from the shared store) + a capture deep-link button via App Intents.

**Cross-process caveat:** three processes touch one store. Writes from extensions are picked up by the app on foreground (refetch on `scenePhase` change), and the app calls `WidgetCenter.reloadTimelines` after relevant writes. Live cross-process change notification is not guaranteed (**✓verify** current SwiftData behavior) — the refetch-on-foreground pattern doesn't depend on it.

## 5. Plan generation (AI)

### 5.1 The seam

```swift
struct IdeaContext {   // value type — built from an Idea, never the model itself
    let text: String; let transcript: String?; let photoSummary: String?
    let domainTag: String?; let profile: ToneProfile
}
enum Complexity { case simple, complex }
struct PlanDraft {     // value type — becomes PlanNodes only on user acceptance
    var title: String; var complexity: Complexity
    var milestones: [DraftMilestone]   // 1 milestone with N steps == flat checklist
    var materials: [String]; var confidence: Double
}
protocol PlanGenerator {
    func estimateComplexity(for idea: IdeaContext) async throws -> Complexity
    func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft
}
```

### 5.2 Implementations (charter §5 phases)

| Implementation | Phase | Notes |
|---|---|---|
| `TemplatePlanGenerator` | A (and permanent fallback) | Keyword/embedding match against the template library (§7), fills the closest template. Deterministic, testable, works on every device. |
| `FoundationModelsPlanGenerator` | B/C | `@Generable`-annotated `PlanDraft` mirror via guided generation — schema-valid output guaranteed, no JSON parsing. Checks `SystemLanguageModel.availability` and falls back to templates when unavailable. Prompts must respect the small on-device context window (~4k tokens, **✓verify**); tone conditioned by the survey profile. |
| `CloudPlanGenerator` | C, only if FM fails the bar | Claude/GPT-class model, Pro-gated. **Flag:** calling a cloud LLM API from-device requires shipping a key — not acceptable — so this path implies a minimal proxy (e.g., a single Cloudflare Worker). That cost/privacy decision is deferred to Phase C per the charter; nothing in v1 depends on it. |

### 5.3 Eval harness (week 4 ship-bar test)

A debug-only screen + a fixture file of ~20 real DIY ideas from your backlog. Runs the active `PlanGenerator`, writes each draft to Markdown for side-by-side grading. Ship bar: **8/10 plans you'd genuinely execute with at most minor edits.** The same fixtures become regression tests for prompt changes.

- Suggestion chips (title/tags at triage) are a separate, smaller `SuggestionService` — same availability check, same confirm/dismiss-only UX rule.
- Photo *understanding* (Vision + FM image input) comes after the core loop and is on the cut list.

## 6. Today, next actions, stats & streaks

- **`NextActionEngine`** (pure): for each active project, first incomplete leaf in depth-first plan order unless a node `isPinnedNextAction`. Today = one action per active project, ordered by pinned-first then staleness. Next actions render with the implementation-intention framing (when/where/first concrete step) per charter §4.
- **`StatsEngine`** (pure, derived — nothing extra persisted): project progress = completed/total leaves; streak = consecutive calendar days (user's timezone) with ≥1 completion; simple weekly-completions history. Surfaced on Today and per-project. Evidence hook: physically recording progress is an independent attainment booster (Harkin 2016).
- Check-off writes `completedAt`, fires haptics, updates the widget; project completion triggers the celebration moment + rating prompt.

## 7. Template library

- Templates ship as **versioned JSON resources in the app bundle** (not SwiftData — they're content, not user data): id, title, keywords, complexity, milestones/steps, materials, effort ranges.
- `TemplateEngine` (pure) instantiates a template into a `PlanDraft` — the same acceptance path as AI drafts, so the plan editor doesn't know or care where a draft came from.
- Dual duty: user-browsable starter library (~12–15 DIY templates at launch: paint a room, raised beds, bathroom refresh, fence repair, garage organization…) **and** the corpus behind `TemplatePlanGenerator`. This is why the charter marks the library non-cuttable.
- Template packs for new domains (creative, business, software) are a post-launch content play with zero schema work.

## 8. Monetization: entitlements, trial, caps, ads

### 8.1 Entitlement resolution (`EntitlementService`)

```
RevenueCat "pro" entitlement active  → .pro
else if now < firstLaunch + 7 days   → .trial   (full Pro experience)
else                                 → .basic
```

- `firstLaunchAt` persists in `NSUbiquitousKeyValueStore` (mirrored to UserDefaults) so reinstalling doesn't reset the trial. Determined abusers can still dodge this; accepted — no accounts is the bigger win.
- RevenueCat: single "pro" entitlement, monthly ($4.99) + annual ($29.99) products, custom SwiftUI paywall. Small Business Program is App Store Connect-side config.

### 8.2 Basic caps

- **3 active projects**: promoting a 4th prompts archive-or-upgrade. Enforced at the promotion action, counted live.
- **3 AI plans/month**: `UsageLedger` row per month, synced (so the cap survives reinstall), checked before invoking any `PlanGenerator` except templates — template instantiation is always free.
- Export is never gated.

### 8.3 Ads (Basic only, non-personalized)

- Google Mobile Ads SDK, **app target only**, behind an `AdProvider` protocol so it stays removable.
- **Never initialized unless entitlement == `.basic`** — trial and Pro users never execute SDK code (startup perf + privacy).
- Non-personalized-only via the SDK's NPA configuration → no ATT prompt (**✓verify** current GMA config mechanism + its privacy-manifest/label impact in week 6).
- Placement: one adaptive banner slot (`AdSlotView`) on Inbox and project list only. Structurally absent from capture, plan editor, Today, and onboarding — the views simply don't include the slot.

## 9. Notifications

One type, opt-in (asked during the survey, not at first launch): a daily next-action digest at `UserProfile.notificationHour`. Local notifications only — content pre-rendered from `NextActionEngine` with survey-tone copy, scheduled ~7 days ahead and re-rolled on every foreground. Deep-links to Today. No push infrastructure in v1.

## 10. Export

`MarkdownExporter` (pure): each project → one Markdown file (YAML front matter, plan tree as nested checklists with completion state, materials, flattened notes) + an attachments folder; inbox/someday ideas → `ideas.md`. Zipped with ZIPFoundation, delivered via `ShareLink`. Round-trip-tested: export fixtures are golden files in the test suite. This is the "easy to leave" trust pitch — it ships in v1 and is never paywalled.

## 11. Design system

- Stock-first SwiftUI + a token layer (semantic colors, type ramp, spacing) so "calm, not sparse" is enforced by the palette, not by hiding features.
- Two signature components get real investment: **CaptureButton** (the identity gesture) and **PlanTreeView** (milestone/task tree with satisfying check-off physics — sensory feedback APIs, spring animations).
- Celebration on project completion (confetti + haptic crescendo) doubles as the `SKStoreReviewController` rating-prompt trigger.
- Dark mode and Dynamic Type from day one — cheaper than retrofitting, and review-score insurance.

## 12. Analytics & privacy

TelemetryDeck (privacy-first, no device tracking), events carry **no user content, ever**:

| Event | Payload |
|---|---|
| `capture_created` | modality |
| `idea_triaged` | destination (project/someday/archive) |
| `plan_generated` | engine (template/fm/cloud), complexity, accepted? |
| `step_completed` / `project_completed` | complexity |
| `trial_started` / `paywall_viewed` / `subscribed` | plan (monthly/annual) |
| `ad_impression` | surface |

Privacy manifest (`PrivacyInfo.xcprivacy`) maintained from week 1, including required-reason API declarations; the GMA SDK's own manifest merges in — check the aggregated App Store privacy label before submission. Crash monitoring via **MetricKit + Xcode Organizer** (no third-party crash SDK — keeps the label clean); the 99.5% crash-free gate is measured across the TestFlight beta.

## 13. Testing & quality

Swift Testing (not XCTest) for unit suites — all in `IdeaSpaceKit` where the logic lives:

- Model invariants + migration smoke tests; plan-tree operations (reorder, indent, cascade-complete, next-action stability).
- `NextActionEngine`, `StatsEngine` (streak edge cases: timezone shifts, DST, gap days), `TemplateEngine`.
- `EntitlementService` matrix (trial expiry boundaries, cap enforcement, ledger month rollover).
- `PlanDraft` validation + draft→`PlanNode` conversion; Markdown export golden files.
- FM prompts: the week-4 eval fixtures double as regression tests.

Manual QA: a written checklist per feature (capture ×3 modalities ×{app, share ext}, sync across two devices, trial expiry, ad visibility per tier, export/reimport sanity). UI ships on trust per the charter's hybrid-ownership rule; you line-review models, sync, entitlements, and the AI pipeline.

## 14. Third-party dependencies (complete list)

| Package | Why | Risk posture |
|---|---|---|
| RevenueCat `purchases-ios` | Subscriptions without StoreKit-server plumbing | Industry default; behind `EntitlementService` |
| Google Mobile Ads | Basic-tier ads (charter §8) | Isolated to `Ads/`, never initialized for trial/Pro |
| TelemetryDeck SDK | Privacy-first analytics | Trivial to remove; behind `Analytics` protocol |
| ZIPFoundation | Export zipping (no first-party ZIP API) | Tiny, mature |

Everything else is first-party: SwiftUI, SwiftData, CloudKit, FoundationModels, Speech, Vision, WidgetKit, App Intents, MetricKit.

## 15. Technical risks & week-1 verification list

| # | Risk | Hedge |
|---|---|---|
| 1 | On-device FM quality misses the 8/10 bar (charter's top risk) | `PlanGenerator` seam; templates are a shippable fallback, not vaporware — they're already v1 scope |
| 2 | SwiftData lacks CKShare support when v2 needs it | Share-shaped records now (§2.2); `NSPersistentCloudKitContainer` coexistence is the known escape hatch |
| 3 | Cross-process store weirdness (widget/share ext) | Refetch-on-foreground pattern; no dependency on live cross-process notifications |
| 4 | iOS 27 GM churn in September | Deployment target stays 26; rebuild + regression on the GM before submission |
| 5 | CloudKit schema not deployed to prod before TestFlight | Explicit week-7 checklist item |
| 6 | GMA SDK degrades the privacy label more than expected even in NPA mode | Week-6 label audit; ads are removable by design if the trade turns bad |

**Week-1 ✓verify list** (each is flagged inline above): SwiftData+CloudKit constraint list · SwiftData CKShare status · rich `TextEditor`/`AttributedString` API surface · `SpeechAnalyzer` types · FM context window + `@Generable` details · SwiftData cross-process behavior · GMA NPA configuration.

## 16. Mapping to the build plan (charter §10)

| Week | This document's sections |
|---|---|
| 1 | §1 project layout · §2 full schema + versioning · §3 container setup · capture (text) + Inbox/Triage from §4 |
| 2 | §4 voice + photo paths · §2.3 rich-text editor · plan editor over §2 `PlanNode` tree |
| 3 | §6 engines + Today · widget + share extension (§1, §4) · Notes-import flow · §9 notifications |
| 4 | §5 in full: eval harness → FM generator vs ship bar · suggestion chips · survey → `UserProfile` |
| 5 | §7 template library · §6 stats & streaks surfaces · empty states |
| 6 | §8 entitlements, trial, caps, paywall, ads · §10 export · settings |
| 7 | §12 label audit · §13 QA checklist · CloudKit prod deploy (§15.5) · TestFlight |
| 8–9 | Beta iteration · ASO/name · submission on iOS 27 GM (§15.4) |
