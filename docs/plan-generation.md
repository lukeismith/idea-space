# Plan generation — the on-device pipeline

This document explains how idea-space turns a captured idea into an executable
plan using the on-device foundation model. It is written for two audiences: the
founder (a backend developer who is new to Swift) and future agents who will
extend this code. If you only read one section, read
[The staged pipeline](#the-staged-pipeline) — that is the part that changed most
recently and the part that governs plan quality.

All of the code lives in `IdeaSpaceKit/Sources/IdeaSpaceCore/PlanGeneration/`.
Nothing here imports UIKit, so every pure piece (`PromptBuilder`,
`DraftValidator`, `PlanContextGate`, and the staged assembly) is unit-tested on
macOS with `swift test`, without a simulator and without ever calling the real
model.

---

## Why this design exists

The on-device model is small. When it was handed a single "write me the whole
plan" prompt for a big, vague, or multi-month project, it did one of two bad
things: it hallucinated confident nonsense, or it drowned the plan in minutiae.
The founder's complaint was that outputs were "too varied, sometimes unhelpful",
and that bigger asks produced "strange advice".

The goal of a plan in this product is a **high-level outline of the steps a
person would actually take** — not a micro-managed task tree. Two design levers
push the model toward that:

1. **Split a complex request into several small calls**, each in its own fresh
   session. Apple's Foundation Models guidance is explicit that the on-device
   model has roughly a 4096-token context window *per session*, and that
   splitting a complex task across multiple `LanguageModelSession` instances
   gives each step a clean window and sharper focus. We map the project's arc
   first (beginning, middle, end), then draft each phase separately.
2. **Keep every prompt and every schema small.** Prompts stay imperative and at
   most three short paragraphs; the `@Generable` result types carry a reasoning
   field first (scratch space so the model thinks before it fills real fields)
   and hard `count` bounds so it cannot run away.

---

## The two-phase UX flow (assess → clarify → generate → review → accept)

Before any plan is drafted, the app runs a lightweight **assessment** phase, so
it can ask for missing facts instead of guessing. The whole user-visible flow is:

```mermaid
flowchart TD
    Start["User taps Plan a Project"] --> Assess["assessContext(for:)"]
    Assess --> Gate{"PlanContextGate:<br/>bare title, no numbers,<br/>no body/transcript/photo?"}
    Gate -- "Yes (too sparse)" --> Force["Force 1-3 concrete questions<br/>(model, or canned fallback)"]
    Gate -- "No" --> ModelJudge{"Model verdict:<br/>sufficient?"}
    ModelJudge -- "Insufficient" --> Ask["Show clarifying questions"]
    ModelJudge -- "Sufficient" --> Estimate
    Force --> Ask
    Ask --> Answered["User answers<br/>or taps Just draft it"]
    Answered --> Estimate["estimateComplexity(for:)"]
    Estimate --> Generate["generatePlan(for:complexity:onProgress:)"]
    Generate --> Review["DraftReviewSheet:<br/>edit / rename / delete"]
    Review -- "Accept" --> Accept["ProjectFactory.apply<br/>+ consume AI cap once"]
    Review -- "Cancel" --> Discarded["Record declined, no cap"]
```

The important, non-obvious part is the **gate**. `PlanContextGate` is a pure,
model-free guard that sits *in front of* the model's own sufficiency verdict.
The assessment prompt deliberately biases the model toward "sufficient" (so the
user can always just draft), but that bias backfires on a bare title like
"Paint the door": the small model trusts the bias and asks nothing, even though
there is nothing concrete to plan from. So `PlanContextGate.requiresClarification`
deterministically overrides the model when the context is only a short title
(≤ 6 words, no digits, no meaningful body, no transcript, no photo caption). In
that case we do **not** trust the model's verdict — we force it to produce one to
three concrete questions, and if it still returns none (or errors), we serve
three canned DIY questions. Once the user has answered *or* skipped (any
non-empty `clarifications`, or the explicit "Just draft it"), the gate goes quiet
forever for that request, which is what prevents an infinite question loop.

Assessment and clarification **never** consume the AI cap. Only accepting a
generated draft does (see [Invariants](#invariants-do-not-break-these)).

---

## The staged pipeline

`FoundationModelsPlanGenerator.generatePlan(for:complexity:onProgress:)` is the
real entry point. The older `generatePlan(for:complexity:)` simply forwards to it
with no progress handler, so there is exactly one code path.

The complexity estimate (from the separate `estimateComplexity` call) decides the
shape:

- **Simple** → a single small focused call, reported as one stage
  ("Sketching your checklist"). This is the pre-existing flow, unchanged in
  spirit: one right-sized request for a flat checklist of 5–15 steps.
- **Complex** → **four** calls, each in its own fresh `LanguageModelSession`:

| Stage | Progress copy | Call | Produces |
|------:|---------------|------|----------|
| 1 / 4 | "Mapping the journey" | outline call (greedy sampling) | `FMPhaseOutline`: a title + exactly three phases (beginning, middle, end), each a short title and one-sentence goal |
| 2 / 4 | "Planning the beginning" | phase call | `FMPhaseSteps`: 2–6 high-level steps for the beginning phase |
| 3 / 4 | "Planning the middle" | phase call | `FMPhaseSteps`: 2–6 steps for the middle phase |
| 4 / 4 | "Planning the finish" | phase call | `FMPhaseSteps`: 2–6 steps for the end phase |

Each phase call is given the **full three-phase outline** (all titles and goals,
with its target phase marked by an arrow), so every phase is drafted with the
whole arc in view and the phases connect instead of repeating each other. Only
the first phase's prompt asks for the implementation-intention framing (when /
where / first concrete action), because the first step of the beginning phase is
the first step of the whole plan.

### Sequence

```mermaid
sequenceDiagram
    participant UI as ProjectDetailView
    participant Gen as FoundationModelsPlanGenerator
    participant S1 as Session 1 outline
    participant S2 as Session 2 beginning
    participant S3 as Session 3 middle
    participant S4 as Session 4 end
    participant DV as DraftValidator

    UI->>Gen: generatePlan(complexity: .complex, onProgress)
    Gen-->>UI: progress 1/4 "Mapping the journey"
    Gen->>S1: respond(outlinePrompt, FMPhaseOutline, greedy)
    S1-->>Gen: title + 3 phases (begin/middle/end)
    Gen-->>UI: progress 2/4 "Planning the beginning"
    Gen->>S2: respond(phasePrompt[0] + full arc, FMPhaseSteps)
    S2-->>Gen: 2-6 steps
    Gen-->>UI: progress 3/4 "Planning the middle"
    Gen->>S3: respond(phasePrompt[1] + full arc, FMPhaseSteps)
    S3-->>Gen: 2-6 steps
    Gen-->>UI: progress 4/4 "Planning the finish"
    Gen->>S4: respond(phasePrompt[2] + full arc, FMPhaseSteps)
    S4-->>Gen: 2-6 steps
    Gen->>Gen: assembleDraft(title, phases, phaseSteps)
    Gen->>DV: validate(draft)
    DV-->>Gen: sanitized PlanDraft (3 milestones ⇒ complex)
    Gen-->>UI: PlanDraft (origin .foundationModel, confidence 0.8)
```

Progress is reported when each stage **starts**, so the determinate progress bar
in `GeneratingOverlay` advances honestly and never reaches 1.0 until the review
sheet replaces it. The handler is `@Sendable` and may fire off the main actor, so
the UI hops back to `@MainActor` before touching view state.

### Assembly

`FoundationModelsPlanGenerator.assembleDraft(title:phases:phaseSteps:requested:)`
is a pure, model-free `static func`. It zips the three outline phases with their
step arrays into three ordered milestones, sets `origin = .foundationModel` and
`confidence = 0.8`, passes the requested complexity through, and hands the result
to `DraftValidator`. Because it takes plain value types (`PlanPhaseOutline`,
`[[DraftStep]]`) rather than the model's `@Generable` types, it is unit-tested
directly with hand-written inputs — no model, no simulator.

The staged path leaves the draft's `materials` list empty by design: instead of a
separate global materials list, the DIY phase prompt asks the model to name
specific materials and tools *inline in the relevant step's detail*, where they
are actually used. (The simple single-call path still produces a materials list,
because `FMGeneratedPlan` has that field.)

---

## Context-window budget

Every call shares one ~4096-token session window across four things: the session
**instructions** (tone/voice), the **prompt** (task rules + idea summary), the
injected **schema** for the `@Generable` result, and the model's **response**.
If the sum overflows, generation fails outright. A rough rule of thumb is ~4
characters per token.

Splitting the complex request into fresh sessions is what keeps each call
comfortably inside the window: the outline call spends its window on *mapping*,
and each phase call spends its window on *one phase* rather than the whole
project. The single-call path had to fit instructions + full idea + full
milestone/step schema + a large multi-milestone response into one window, which
is exactly where the small model started to buckle.

| Call | Idea-summary budget | Also carries | Result schema | Sampling |
|------|--------------------:|--------------|---------------|----------|
| Simple (single call) | 4000 chars (~1000 tok) | clarifications, shape + granularity + DIY + padding rules | `FMGeneratedPlan` (title, complexity, 1–5 milestones, ≤30 materials) | default |
| Outline (stage 1) | 4000 chars (~1000 tok) | clarifications | `FMPhaseOutline` (reasoning, title, exactly 3 phases) — tiny | greedy |
| Phase (stages 2–4) | **2000 chars** (~500 tok) | the full 3-phase outline, clarifications, per-phase rules | `FMPhaseSteps` (reasoning, 2–6 steps) — small | default |

The two budget constants live in `PromptBuilder`: `summaryCharacterBudget = 4000`
(single-call and outline) and `stagedSummaryCharacterBudget = 2000` (phase calls,
tighter because each one also spends window on the outline it carries). Both use
head-keeping truncation at a word boundary — captures front-load the actual idea,
so the head is what matters.

**Why greedy sampling on the outline only.** `GenerationOptions(sampling: .greedy)`
makes the outline deterministic run-to-run. The phase skeleton is the biggest
lever on the "outputs too varied" complaint, and every later stage builds on it,
so a stable arc stabilizes the whole plan. The phase calls keep default sampling
so individual phases still read naturally. If on-device grading shows the phase
steps are *also* too varied, extending greedy sampling to the phase calls is a
one-line change in `FoundationModelsPlanGenerator.runStage`'s `options` argument.

### The `@Generable` result types

Following Apple's guidance, each result type puts a **reasoning field first** so
the model has somewhere to think before it commits to real fields, keeping stray
reasoning out of the actual plan. Schemas are kept small with `count` bounds.

```swift
@Generable struct FMPhase        { title (≤6 words); goal (one sentence) }
@Generable struct FMPhaseOutline { reasoning; title (≤6 words); phases: [FMPhase] .count(3) }
@Generable struct FMPhaseSteps   { reasoning; steps: [FMGeneratedStep] .count(2...6) }
@Generable struct FMGeneratedStep{ title; detail?; effortMinutes? .range(1...600) }
```

---

## Invariants (do not break these)

1. **The contract is frozen; changes are additive only.** The seam lives in
   `PlanGeneratorContract.swift` and is blessed by the tech lead. Its history:
   - **v1** — `estimateComplexity` + `generatePlan(for:complexity:)`; `IdeaContext`
     in, `PlanDraft` out. SwiftData models never enter a prompt; drafts never
     enter the store without explicit user acceptance.
   - **v2** — added the two-phase assessment: `assessContext`, `ClarifyingQuestion`,
     `Clarification`, `PlanAssessment` (questions capped at three). Generators
     without an assessor default to "sufficient".
   - **v3** — added `PlanGenerationProgress`, `PlanGenerationProgressHandler`, and
     `generatePlan(for:complexity:onProgress:)`. The default implementation
     forwards to the v1 entry point as a single stage, so single-call generators
     (templates, test doubles) conform for free. `FoundationModelsPlanGenerator`
     overrides it as its real, staged entry point.
2. **The AI cap is consumed exactly once, at acceptance, keyed on origin.**
   A staged run makes four model calls, but that is still **one** cap unit. The
   ledger is only touched in the UI's accept path, routed through
   `EntitlementService.planConsumesAICap(origin:)`, and only when
   `origin == .foundationModel`. The generator itself must **never** touch
   `EntitlementService`. Assessment and clarification never count.
3. **`DraftValidator` is the last word on structure.** It caps at 5 milestones
   and 15 steps each, drops empty steps/milestones, forces a single-milestone
   plan to a flat checklist (empty title), names any blank milestone in a
   multi-milestone plan, and — critically — derives the final `complexity` from
   the resulting structure, never from what the model claimed. A three-phase
   staged draft therefore validates as `.complex`. Everything that reaches the
   store or the eval sheet passes through it.
4. **Templates are the permanent fallback.** `TemplatePlanGenerator` (14 bundled
   DIY templates) requires no model, powers the Library, and is the
   fallback whenever the model is unavailable or generation fails. The wired
   order in `AppEnvironment.live()` is
   `[FoundationModelsPlanGenerator(), TemplatePlanGenerator()]`.

---

## Failure handling

**Per-stage retry.** Inside the complex pipeline, `runStage` runs each call in a
fresh session and retries **once** on a non-cancellation failure — the retry gets
its own fresh session, and therefore its own clean window. A second failure
throws `PlanGenerationError.generationFailed`, naming the stage that failed. The
pipeline either returns a complete three-phase plan or throws; it never returns a
plan missing a phase. (Guided generation guarantees each phase carries 2–6 steps,
so no phase is silently emptied and dropped by the validator.) The simple path is
faithful to the old single call and does **not** retry.

**Cancellation.** `Task.isCancelled` is checked between stages and mapped to
`PlanGenerationError.cancelled`; the `respond` call is itself cancellation-aware
within a stage. Cancellation is never retried. The UI treats both
`CancellationError` and `PlanGenerationError.cancelled` as a silent user-initiated
stop — never an error banner.

**Fallback to templates.** When the model is unavailable
(`SystemLanguageModel.availability != .available`) or generation throws,
`ProjectDetailView` degrades to the template path (`beginTemplateAutoMatch`):
it auto-matches the closest template above threshold, or opens the template
picker. That path never consumes the AI cap. The same template path backs the
secondary "use a template" button and the AI-off gate.

---

## Grading changes with the eval harness

`EvalHarness.swift` is the debug grading tool. It runs the active generator over
a fixed fixture set and renders a Markdown sheet for side-by-side review. The
ship bar is unchanged: **at least 8 of 10 plans the founder would genuinely
execute with at most minor edits.**

- `EvalFixtures.ideas` holds 23 real-flavored ideas: 20 DIY captures plus three
  **founder-pain** cases (a vague multi-month podcast, an ambitious full-backyard
  garden build, and a weekend birdhouse business). Those three are big, vague, or
  multi-month on purpose, so they classify complex and exercise the four-call
  staged path.
- `EvalRunner.run` flows through the real (now staged) `generatePlan`, so on a
  device the sheet shows exactly what the staged pipeline produces. Each plan now
  prints a `**Structure:**` line with the **per-milestone step counts**, so you
  can see at a glance whether a complex plan reads as three phases of a small,
  high-level 2–6 steps each — rather than one giant list or a pile of minutiae.
- `EvalRunner.runAssessment` grades the phase-1 assessor separately over sparse
  and rich fixtures: every sparse idea must draw one to three concrete questions,
  every rich idea must pass as sufficient.

To grade on a real device, run the eval screen (it needs a device with an
available on-device model — the harness reports `available: false` in the sheet
header when the model is missing) and read the Markdown output. The same fixtures
double as regression tests: the pure prompt builders and the assembly are
asserted in `swift test` (`StagedGenerationTests`, `PromptBuilderTests`,
`EvalRunnerTests`, `ContractV2Tests`, `DraftValidatorTests`), but only a real
device exercises the model itself, because `swift test` never calls it.

**What to grade first on device:** whether the three-phase outlines for the big
founder-pain fixtures are sensible arcs (not three restatements of the same
thing), whether each phase's 2–6 steps stay high-level, and whether greedy
sampling has made the outlines stable across repeated runs. If phase steps still
feel too varied, try extending greedy sampling to the phase calls (see
[Context-window budget](#context-window-budget)).
