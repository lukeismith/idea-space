# Note-taking UX study

**Author:** Product research + iOS engineering pass
**Date:** 2026-07-19
**Founder framing (verbatim):** "Take a deep dive into what other successful notetaking apps do right. Notetaking is not the core of our app, but it is an essential feature, and it feels a bit barebones and disjointed now, how can we improve it?"

A standing constraint frames everything below: idea-space is an **idea-to-action engine** (capture → triage → plan → daily execution), not a notes app. Every proposal here is judged by whether it moves an idea further down that funnel. Where a beloved notes-app feature would pull us toward being "a worse Bear," it is called out as an explicit anti-recommendation rather than a gap.

---

## 1. Executive summary

Notes in idea-space feel barebones and disjointed for a reason that is more structural than cosmetic: **the same conceptual thing — "the prose attached to this item" — is stored three identical ways but edited three different ways, and two of the three surfaces are effectively dead.**

The storage is already good and already unified. `Idea.body`, `Project.notes`, and `PlanNode.detail` are all `Data?` columns holding a Codable-encoded `AttributedString` behind a single shared codec, `RichText` (`IdeaSpaceKit/Sources/IdeaSpaceCore/Models/Models.swift:20,50,72`; `Models/RichText.swift`). The design intent (`docs/technical-design.md:135–137`) is one restricted-palette rich-text type — bold, italic, lists, headings — edited everywhere with the iOS 26 rich `TextEditor`, so that `MarkdownExporter` stays a trivial pure function.

The **editing layer never delivered on that intent**, and it diverged in three incompatible directions:

1. **Ideas cannot be formatted, and cannot be edited at all after capture.** Text capture writes only `bodyPlainText` through a plain-`String` `TextEditor` (`CaptureSheetView.swift:105`, `CaptureService.swift:48–72`); `Idea.body` (the rich field) **is never written anywhere in the codebase** (grep confirms the only writers of `.body` are unrelated). The idea detail view renders the body as a **read-only `Text`** with no editor (`IdeaDetailView.swift:108–121`), so the rich-render branch is dead code and the only way to change an idea's prose is to delete and re-capture it.
2. **Project notes are the one true rich editor** — an iOS 26 `TextEditor(text: Binding<AttributedString>)` (`ProjectSections.swift:162–200`) — but it ships **no formatting affordance of any kind**. There is no toolbar, no keyboard accessory, no markdown-shortcut handling anywhere in the UI package (grep for formatting controls returns nothing). Formatting exists only if the user happens to summon the system selection menu, so it is effectively undiscoverable.
3. **Plan-node detail is a rich field driven by a plain-text control that silently flattens it.** `PlanNodeEditorSheet` reads `node.detail` through `RichText.plainText(from:)` (dropping any formatting on load) and re-encodes it as a plain `AttributedString` on save (`PlanNodeEditorSheet.swift:73,100–107`). Worse, the detail is a **dead-end surface**: it is authored only in that sheet and is never rendered in the plan-tree row (`PlanTreeView.swift` renders checkbox, title, next-action badge, effort — never detail), never shown on the Today card, and **never included in Markdown export** (`MarkdownExporter.planSegments` emits only title, checkbox, and effort). A user can write a note on a task and never see it again.

Two funnel-continuity leaks compound the "disjointed" feeling. When an idea is promoted, `ProjectFactory.promote` copies `idea.body`/`bodyPlainText` into the project notes but **does not carry the voice transcript** (`ProjectFactory.swift:11–26`), so a voice idea's transcribed content is stranded on the now-hidden idea record. And because `Idea.body` is never populated, promotion always seeds `project.notes` from plain text, so the project's rich editor always starts empty of formatting even when the idea "had" some.

**The good news for remediation:** almost every fix is schema-free. The three storage columns already exist as `Data?` AttributedString fields in the live `SchemaV3`, so populating them, surfacing them, and exporting them touches **no SwiftData schema and requires no migration**. The work is a UI-layer consolidation, not a data-model change. The one genuinely dangerous direction — a block/slash editor — is dangerous precisely because it *would* be a schema change, and is listed under anti-recommendations.

The single highest-leverage move is a **cohesion play**: build one shared notes component (rich `AttributedString` editor + a small toolbar that exposes exactly the restricted palette, plus markdown-style shortcuts) and mount the *same* component on all three surfaces. That simultaneously kills the "three different editors" disjointedness, makes ideas editable, gives project notes a discoverable toolbar, and stops the detail field from flattening — while, by construction, keeping the palette inside the bounds that keep `MarkdownExporter` trivial.

---

## 2. Our-state audit (what exists today, cited)

### 2.1 Storage: unified and correct

- **`RichText`** (`Models/RichText.swift`) is a Foundation-only codec. It encodes/decodes an `AttributedString` to `Data`, exposes a `plainText(from:)` helper, and renders Markdown from the standard `inlinePresentationIntent` / `presentationIntent` attribute scope. Attributes outside that scope are dropped on encode and degrade to plain text on Markdown render (`RichText.swift:3–35`). This is the enforcement mechanism for the "restricted palette": it is enforced *at the codec*, not in any UI.
- The three note fields are byte-identical in shape: `Idea.body: Data?` (`Models.swift:20`), `Project.notes: Data?` (`Models.swift:50`), `PlanNode.detail: Data?` (`Models.swift:72`), each with a plain-text mirror where relevant (`bodyPlainText`, `notesPlainText`) for search and AI context.
- Design intent is explicit: "Notes fields (`Idea.body`, `Project.notes`, `PlanNode.detail`) store a Codable-encoded `AttributedString`, edited with the iOS 26 rich `TextEditor`. The formatting palette is deliberately restricted — bold, italic, lists, headings — so the Markdown export converter stays a trivial, testable pure function" (`docs/technical-design.md:137`). The charter reinforces the aesthetic target: "calm, but not sparse … Things 3 / Bear temperament … feature-robust surface" (`docs/charter.md:109`).

### 2.2 The three editors diverge

| Surface | Field | Control | Rich? | Editable after creation? | Formatting UI |
|---|---|---|---|---|---|
| Capture (text) | writes `bodyPlainText` only | `TextEditor(text: $String)` (`CaptureSheetView.swift:105`) | No | n/a (capture) | none |
| Idea detail | `Idea.body` (read) | read-only `Text` (`IdeaDetailView.swift:108–121`) | render-only | **No editor at all** | none |
| Project notes | `Project.notes` | `TextEditor(text: $AttributedString)` (`ProjectSections.swift:174`) | **Yes** | Yes | **none (system menu only)** |
| Plan-node detail | `PlanNode.detail` | `TextField(text: $String)` (`PlanNodeEditorSheet.swift:29`) | flattened | Yes (as plain text) | none |

Concrete consequences:

- **`Idea.body` is vestigial.** No capture path and no edit path writes it. `CaptureService.insertTextIdea` constructs `Idea(source:, bodyPlainText:)` and never sets `body` (`CaptureService.swift:71–72`). Every idea is therefore plain text, and the idea can never be revised — the detail view has confirm/dismiss AI chips, board moves, and a "Plan a Project" button, but no way to fix a typo in the body.
- **Project notes formatting is invisible.** `ProjectNotesSection` correctly binds an `AttributedString` and round-trips it through `RichText.encode`/`decode` (`ProjectSections.swift:183–197`), but nothing tells the user formatting is possible. On a phone, discovering the system text-selection formatting controls is a lottery.
- **Plan-node detail is lossy and hidden.** Load flattens (`RichText.plainText(from: node.detail)`, `PlanNodeEditorSheet.swift:73`); save re-flattens (`RichText.encode(AttributedString(trimmed))`, `:102`). Then the value is shown nowhere: not in `PlanTreeView`, not on the Today next-action card, and not in the Markdown export (`MarkdownExporter.planSegments` walks title/checkbox/effort only). The field is write-only from the user's perspective.

### 2.3 Funnel continuity: where notes vanish across transitions

- **idea → project:** `ProjectFactory.promote` sets `project.notes = idea.body` and `project.notesPlainText = idea.bodyPlainText`, and reparents attachments (`ProjectFactory.swift:14–24`). Because `idea.body` is always nil, the rich notes are seeded from plain text at best. The **voice transcript is not carried** — it stays on the promoted (now list-hidden) idea, invisible on the project.
- **draft → plan:** `ProjectFactory.apply` maps `DraftStep.detail` into `PlanNode.detail` via `RichText.encode(AttributedString(detail))` (`ProjectFactory.swift`, `insertNode`). So the AI *does* populate detail — and then, per §2.2, the app never shows it. The AI's per-step "when/where/first concrete step" implementation-intention text (the charter's d ≈ 0.65 mechanic, `docs/charter.md:47`) is written and then buried.
- **plan → Today:** Today surfaces one next action per project; the row is title + effort. The implementation-intention detail that would make a next action *actionable at a glance* is exactly the thing not shown.

### 2.4 Attachments and transcripts as de-facto notes

- Photos are first-class on projects (`ProjectPhotosSection`) and ideas, with a Vision enrichment pipeline. Captions are captured at photo time (`CaptureSheetView.swift:234`). These function as visual notes and are handled well.
- Voice transcripts render read-only on the idea detail (`IdeaDetailView.swift:123–144`) and *are* included in idea Markdown export (`MarkdownExporter.ideaSegments`), but they never merge into the note body and never follow the idea into its project. A transcript is a note the app treats as a second-class citizen.

### 2.5 Export flattening

`MarkdownExporter` is the trivial pure function the restricted palette was designed to protect (`Export/MarkdownExporter.swift`). It renders project front matter, notes (`RichText.markdown(from: project.notes)`), the plan tree as headings + GitHub checkboxes, and materials; and ideas as source/date/body/transcript. It is deterministic and golden-testable. **This is a real asset and the binding constraint on every proposal below:** any formatting we let users apply must survive this function without turning it into a parser. Today it holds only because the codec drops unknown attributes — but note the exporter's current *omission* of `PlanNode.detail` is a bug of surface, not of the exporter's purity.

### 2.6 Why it reads as "barebones and disjointed" — the concrete list

1. **Barebones:** the only discoverable text box is a plain capture field; the one rich editor has no visible formatting; ideas can't be edited; nothing shows headings/bold anywhere the user routinely looks.
2. **Disjointed:** three different controls for one storage type; formatting silently survives in one place, silently dies in another; a note you write on a task disappears; a transcript you dictate doesn't follow its idea into the plan; the AI's step detail is authored and then hidden.

---

## 3. Per-app findings (mid-2026 state)

Focus is on transferable **mechanics**, not features for their own sake, and each item is tagged with the funnel purpose it would serve.

### 3.1 Apple Notes (iOS 26)

- **Adaptive, context-aware toolbar.** When you select more than one line, the toolbar morphs to show list, indent/outdent, and block controls; the checklist toggle is surfaced inline at the point of insertion rather than buried in a deeper toolbar, and the cursor stays active while the toolbar reflects the current block type. *Transferable:* progressive disclosure — formatting controls appear when they are relevant (an existing note being edited) and stay out of the way otherwise. Directly maps to keeping capture simple but making the project/idea note editor discoverable.
- **Markdown as an interchange format, not a live syntax.** iOS 26 added Markdown import/export via the share sheet, but Notes deliberately does *not* render raw Markdown syntax while typing — it stays rich, and converts only at import/export. *Transferable:* validates our exact architecture (rich `AttributedString` in the editor, Markdown only at the export boundary). We are already doing the harder-to-get-right thing; we just haven't exposed the editor controls.
- **Checklists as a first-class, low-friction block.** The new-line checklist affordance makes turning a line into a checkable item a single obvious tap. *Transferable:* a note attached to a project is often a mini-checklist ("don't forget the primer"); a one-tap list control serves the "plan the details" moment without a separate feature.

Sources: [9to5Mac](https://9to5mac.com/2025/10/16/heres-everything-new-for-apple-notes-in-ios-26/), [MacRumors](https://www.macrumors.com/how-to/ios-import-export-markdown-apple-notes/), [AppleInsider](https://appleinsider.com/inside/ios-26/tips/how-to-import-and-export-markdown-with-apple-notes-in-ios-26).

### 3.2 Bear 2.x

- **Type-markdown-see-rich (markdown-style shortcuts).** You can format by typing Markdown syntax (`# ` for a heading, `- ` for a bullet, `**` for bold) *or* by keyboard shortcut (⌘B/⌘I), and Bear renders it inline. *Transferable:* markdown-style shortcuts are the fastest keyboard-only path to structure on iOS and cost almost nothing to support against an `AttributedString` model. This is the single ergonomic upgrade that most reduces "barebones."
- **A formatting keyboard/bar you can summon on demand.** The `BI~U~` control opens a Formatting Bar (Mac) or Formatting Keyboard (iOS) — a compact, always-reachable affordance rather than a hunt through the selection menu. *Transferable:* exactly the missing piece in our project-notes editor.
- **Restraint that still ships "Copy as Markdown."** Even Bear, a notes-first app, treats Markdown export as a discrete selection-menu action rather than a live-syntax mode, and recently added callouts as a *contained* block type. *Transferable:* the discipline of adding formatting as bounded, exportable primitives — a caution against unbounded rich media.

Sources: [Bear FAQ – Markdown](https://bear.app/faq/how-to-use-markdown-in-bear/), [Markdown Guide – Bear](https://www.markdownguide.org/tools/bear/), [AppPicked review](https://apppicked.com/en/blog/bear-markdown-notes-review).

### 3.3 Craft

- **Slash menu + markdown shortcuts as dual input paths.** Typing `/` reveals block options and text actions; inline Markdown shortcuts do the same from the keyboard. *Transferable (mechanic, not the block model):* offering both a discoverable menu and a keyboard shortcut for the *same* small set of actions is the pattern to copy — but scoped to our four palette items, not Craft's dozen block types.
- **`@`-linking with automatic backlinks.** Typing `@` links to another page, and the linked page shows a backlinks section. *Transferable-but-bounded:* the *idea* of "reference another item from inside a note" is relevant to a funnel (link a note to the idea that spawned it), but the full bidirectional graph is not — see anti-recommendations.
- **Paste-a-URL → rich link preview.** URLs auto-expand into editable link cards. *Transferable:* we already special-case shared-note links (`NoteLinkRemediationCard`); a lightweight, *local-only* link chip in notes would fit without widening the privacy boundary.
- **Export fidelity across PDF/Markdown/TextBundle.** Craft's export keeps structure intact across formats. *Transferable:* reinforces treating Markdown export as a first-class, tested output — which we already do and must protect.

Sources: [MacStories review](https://www.macstories.net/reviews/craft-review-a-powerful-native-notes-and-collaboration-app/), [Craft – Slash menu](https://support.craft.do/hc/en-us/articles/10286898290076-Using-the-Slash-Menu), [Craft – Markdown shortcuts](https://support.craft.do/hc/en-us/articles/360019555597-Markdown-Style-Shortcuts).

### 3.4 Notion (mobile)

- **Quick capture that is explicitly a separate, dumbed-down surface.** Notion's own guidance and community pattern is: capture fast on mobile (home-screen "+" widget, one-thumb entry), then organize later on a richer surface. Reviewers note people *still* reach for a lighter tool to capture and import to Notion afterward. *Transferable — as a caution:* the capture surface should stay minimal (we already got this right — the plain capture box is a feature, not a bug), and the *organize/refine* surface is where formatting belongs.
- **`/turn-into` continuity.** A captured block can be transformed into a heading, to-do, etc. after the fact. *Transferable:* the general principle that a note should be *promotable/refinable* after capture — which is exactly what our read-only idea body prevents today.

Sources: [Notion – slash commands](https://www.notion.com/help/guides/using-slash-commands), [Notion for mobile](https://www.notion.com/help/notion-for-mobile), [Android Police review](https://www.androidpolice.com/replaced-all-my-productivity-tools-with-notion-for-a-month/).

### 3.5 Obsidian (mobile)

- **Live Preview: hide syntax, reveal on cursor.** Formatted text renders inline; the raw Markdown syntax appears only when the cursor enters that span, then hides again. *Transferable:* the interaction model for editing rich text without a separate preview mode — the same feel iOS 26's `AttributedString` `TextEditor` gives us natively.
- **`[[wiki-links]]` and automatic bidirectional backlinks.** The core knowledge-graph mechanic. *Transferable — as an anti-pattern for us:* this is what makes Obsidian a *knowledge base*, i.e. a place notes accumulate and interlink and are *revisited*, which is the opposite of a capture→action funnel. Named here so we consciously decline it.

Sources: [Obsidian – Live preview](https://help.obsidian.md/Live+preview+update), [Lindy review 2026](https://www.lindy.ai/blog/obsidian-review), [Obsidian – edit/read modes](https://obsidian.md/help/edit-and-read).

### 3.6 UpNote

- **Markdown-shortcut-driven rich editing without being a pure-Markdown app.** UpNote interprets Markdown shortcuts to produce rich HTML display, with intuitive keyboard shortcuts — "gets out of the way." *Transferable:* confirms the sweet spot we're targeting — rich under the hood, markdown-fast to drive, no raw syntax on screen.
- **Focus mode.** Hides chrome for distraction-free writing. *Transferable — modestly:* our capture sheet already is a focus surface; not a priority.
- **Deep nested notebooks + tags.** *Transferable — as an anti-pattern:* a parallel filing hierarchy would compete with our board/funnel as the organizing spine. Declined.

Sources: [UpNote site](https://getupnote.com/), [ToolStack review](https://toolstack.io/tools/upnote), [The Nerdy Student review](https://www.thenerdystudent.com/2023/09/upnote-review/).

### 3.7 Things 3 (task-adjacent notes — the closest analogue to us)

- **A notes field on every task *and* every project.** Information lives directly beneath the item it belongs to. *Transferable:* validates our three-field model; the fix is to make our fields behave consistently, not to add more of them.
- **Checklists that are deliberately *not* surfaced upward.** A task's checklist appears when the task is unfolded and is intentionally kept out of the project and Today views so minor steps don't clutter the interface. *Transferable — the key discipline:* notes/detail should be **subordinate to the action**, revealed on demand, never competing with the plan for attention. This is the model for how to surface `PlanNode.detail` (disclosure, not always-on) without turning Today into a wall of prose.
- **Notes hold links and attachments inline.** *Transferable:* a note is allowed to carry a link or a file, but as an aid to *doing the task*, not as a document.

### 3.8 Todoist (descriptions)

- **Descriptions support a *deliberately reduced* Markdown subset.** Bold, italic, links, inline code — but headings, tables, and (in task content) full lists are intentionally omitted because "limited space means it isn't possible to fit" them. *Transferable — directly:* a task-management product consciously restricts its formatting palette for the same reason we do (small surfaces, predictable rendering). This is external precedent that our restricted palette is a correct product decision, not a limitation to apologize for.

Sources: [Todoist – format text](https://www.todoist.com/help/articles/format-text-in-a-todoist-task-e5dHw9), [Markdown Guide – Todoist](https://www.markdownguide.org/tools/todoist/), [Todoist – task description](https://www.todoist.com/help/articles/add-a-task-description-rOryWIHn).

### 3.9 Platform capability we already own (iOS 26)

iOS 26's `TextEditor` gained first-class `AttributedString` support with built-in formatting keyboard shortcuts and menu controls "without any extra work," a two-way `AttributedTextSelection` binding, `transformAttributes(in:)` for programmatic formatting, and an `AttributedTextFormattingDefinition` protocol that lets an app **declare exactly which `AttributedStringKey`s the editor will accept**. That last API is significant for us: it turns our restricted palette from a codec-level cleanup into an *editor-level guarantee* — the editor can be told to accept only bold/italic/lists/headings, so out-of-palette formatting can never be entered in the first place.

Sources: [WWDC25 session 280](https://developer.apple.com/videos/play/wwdc2025/280/), [Hacking with Swift – rich TextEditor](https://www.hackingwithswift.com/quick-start/swiftui/how-to-use-rich-text-editing-with-textview-and-attributedstring), [Create with Swift](https://www.createwithswift.com/using-rich-text-in-the-texteditor-with-swiftui/).

---

## 4. Gap analysis (mapping §3 mechanics onto §2 gaps)

| Our gap (§2) | Best-in-class mechanic (§3) | Serves the funnel because… |
|---|---|---|
| Three inconsistent editors for one storage type | Things 3's single consistent notes field; Apple Notes' one adaptive editor | A consistent "write here" affordance removes the friction of relearning the surface at each funnel stage |
| Project-notes formatting is undiscoverable | Bear formatting keyboard; Apple Notes adaptive toolbar; markdown shortcuts (Bear/UpNote/Craft) | Structure (a quick list, a heading) is how a maturing idea gets planned; it must be reachable |
| Ideas can't be edited after capture | Notion `/turn-into`; Things 3 editable notes | An idea refines between capture and planning; a frozen note forces delete-and-recapture, breaking the funnel |
| `PlanNode.detail` authored then hidden (tree, Today, export) | Things 3 checklists/notes revealed on demand; implementation-intention detail | The "when/where/first step" text is precisely what turns a next action from vague to doable (charter §4) |
| Voice transcript stranded on promoted idea | Things 3 "info lives beneath its item" | The dictated content *is* the idea; it must follow the idea into the project or the plan loses its source |
| No editor-level palette guarantee (codec-only) | iOS 26 `AttributedTextFormattingDefinition` | Locks the export-purity invariant at the UI, not just the codec — cheaper to keep `MarkdownExporter` trivial |
| Notes are a dead end, never a reference | Craft `@`-link / local link chip (bounded) | A note that can point back at its idea keeps the funnel legible without becoming a graph |

The through-line: **our storage already models "one restricted rich note per item"; our UI models three different things.** The gap is a UI-consolidation gap, and it is almost entirely schema-free.

---

## 5. Prioritized proposals (S / M / L)

Sizing is relative engineering effort. Each proposal flags **Schema** (does it touch SwiftData — a one-way door in this repo) and **Palette** (does it bend the restricted-formatting invariant that keeps `MarkdownExporter` a pure function).

### P1 — One shared `NotesEditor` component across idea / project / plan **(COHESION proposal)** — **M**

- **What it is:** a single SwiftUI component wrapping the iOS 26 `TextEditor(text: Binding<AttributedString>)` with (a) a compact formatting toolbar/keyboard accessory exposing **exactly** bold, italic, bulleted list, numbered list, and heading, and (b) an `AttributedTextFormattingDefinition` that constrains accepted attributes to that same set. Mount the identical component on all three surfaces: the idea detail body (replacing the read-only `Text`), `ProjectNotesSection` (replacing the bare `TextEditor`), and the plan-node detail field (replacing the flattening `TextField`).
- **Why it serves the funnel:** this is the direct structural answer to "disjointed." One affordance, learned once, behaves the same whether you are refining a raw idea, fleshing out a project brief, or annotating a task's first step. It also fixes three separate gaps at once (idea uneditable, project formatting invisible, detail flattening) with one build.
- **Files/surfaces:** new component in `IdeaSpaceUIKit/DesignSystem/` (add it to `DesignSystemGallery`); `IdeaDetailView.swift:108–121`; `ProjectSections.swift:162–200`; `PlanNodeEditorSheet.swift:28–31,73,100–107`.
- **Schema:** **None.** All three fields already exist as `Data?` AttributedString in `SchemaV3`. This is the crucial fact — the cohesion fix is a pure UI change.
- **Palette:** **Respected, and strengthened.** Scoping the toolbar and the formatting definition to the four palette items enforces the invariant at the editor, so `MarkdownExporter` stays trivial and gains a second line of defense beyond the codec's attribute-dropping.
- **Watch-outs:** persist-on-change must reuse the existing dirty-check pattern (`ProjectSections.swift:183–192`) to avoid dirtying the model/CloudKit on every visit; keep write-back on the same `onChange`→`onDisappear` save discipline; the plan-node editor lives in a `Form`, so mind the "no presentation modifier on a multi-row Group" rule when adding a keyboard accessory.

### P2 — Make the idea body editable (populate `Idea.body`) — **S**

- **What it is:** replace the read-only body `Text` in `IdeaDetailView` with the P1 editor (or, as a standalone first step, a plain editable `TextEditor` writing both `body` and `bodyPlainText`). Wire the text-capture path to seed `bodyPlainText` as today, but let the detail view be where an idea gets refined before planning.
- **Why it serves the funnel:** triage is a *refinement* step (charter §4 funnel: capture → triage → plan). An idea you cannot edit cannot be sharpened into something plannable; users currently must delete and recapture. This directly removes capture-to-plan friction.
- **Files/surfaces:** `IdeaDetailView.swift:108–121`; keep `bodyPlainText` in sync for search/AI context and for `MarkdownExporter.ideaBody` (`MarkdownExporter.swift:189–192`).
- **Schema:** **None** (`Idea.body` already exists and is currently just never written).
- **Palette:** Respected (uses the P1 palette). If shipped before P1 as a plain editor, it's palette-neutral (plain text only).
- **Note:** this also fixes the promotion seed — once `Idea.body` can hold formatting, `ProjectFactory.promote` (which already copies `idea.body`) carries it forward for free.

### P3 — Surface `PlanNode.detail` in the plan tree, Today, and export — **S**

- **What it is:** render the detail as a subordinate, disclosable subtitle under the task title in `PlanTreeView` (following the Things 3 discipline: revealed on demand, not always-on, so Today stays calm), show it on the Today next-action card when the node is the highlighted action, and add it to `MarkdownExporter.planSegments`.
- **Why it serves the funnel:** the AI already writes the implementation-intention "when/where/first concrete step" into `detail` (`ProjectFactory.insertNode`), which is the charter's d ≈ 0.65 execution mechanic (`charter.md:47`). Surfacing it is the cheapest possible boost to *execution*, the retention surface. Adding it to export closes a silent data-loss hole.
- **Files/surfaces:** `PlanTreeView.swift` (task row, ~`:157–170`); `TodayRootView.swift` (next-action card); `MarkdownExporter.swift:96–124` (`planSegments`).
- **Schema:** **None.**
- **Palette:** Respected. The export addition must go through `RichText.markdown(from: node.detail)` so it stays inside the pure-function contract; add a golden test case (the repo's `MarkdownExporter` is golden-tested — extend it).
- **Watch-out:** keep the Today card restrained — a single line or short disclosure, never a prose dump, or it undermines the "one clear next action" screen.

### P4 — Markdown-style shortcuts + keyboard accessory in the shared editor — **M**

- **What it is:** the ergonomic half of P1 spelled out: interpret `# `→heading, `- `/`* `→bullet, `1. `→numbered item at line start, and support ⌘B/⌘I; provide a small always-reachable formatting accessory above the keyboard (Bear/UpNote pattern) for touch users who don't type syntax.
- **Why it serves the funnel:** structure is how a note becomes a plannable brief (a checklist of sub-considerations, a heading per area). Markdown shortcuts are the fastest keyboard path on iOS; the accessory makes the same actions discoverable by tap — progressive disclosure that keeps simple notes simple.
- **Files/surfaces:** the P1 component only (one place, by design).
- **Schema:** **None.**
- **Palette:** Respected — the shortcuts map 1:1 onto the four palette items and nothing else.
- **Sequencing:** ship as part of, or immediately after, P1.

### P5 — Carry the voice transcript into the project on promotion — **S**

- **What it is:** in `ProjectFactory.promote`, when the source idea has a transcript, append it into `project.notes`/`notesPlainText` (or render a read-only "From the original voice note" block on the project detail). Analogous handling for a photo caption is optional.
- **Why it serves the funnel:** a voice-captured idea's *entire content* is its transcript; today that content is stranded on the hidden idea and absent from the project the user now works in. This is a concrete "disjointed" leak.
- **Files/surfaces:** `ProjectFactory.swift:11–26`; optionally `ProjectDetailView`.
- **Schema:** **None.**
- **Palette:** Respected (transcript is plain text merged into the note).
- **Watch-out:** merge, don't clobber — if `project.notes` already has content (rare at promotion time, but guard anyway), append below a divider rather than overwrite.

### P6 — Local, bounded link chip inside notes — **M** *(optional / lower priority)*

- **What it is:** when a URL is pasted into a note, render a tappable link chip (title from the URL where already available locally), reusing the spirit of the existing `NoteLinkRemediationCard`. Strictly **local**: no automatic network fetch of note content.
- **Why it serves the funnel:** notes routinely hold a reference link (a product to buy, a tutorial to follow); a chip makes it usable at execution time. Craft's paste-to-preview is the model, minus the network.
- **Files/surfaces:** the P1 component; reuse `IdeaLinkClassifier`.
- **Schema:** **None.**
- **Palette:** **Mild bend — flagged.** A link is an `AttributedString` link attribute, which is *outside* the current bold/italic/list/heading scope. Trade-off: links are cheap to render in Markdown (`[text](url)`) so `MarkdownExporter` stays pure with a small, well-contained addition, and Todoist/Craft both treat links as a core allowed primitive even under restricted palettes. **However**, this must be a deliberate founder decision because it is the first widening of the palette. Critically, it must **not** widen the *privacy boundary* — auto-fetching link content is still restricted to shared-iCloud-note links per `LinkEnrichmentService`; a note link chip shows only what is locally derivable. Recommend deferring until P1–P5 land.

**Suggested order:** P1 (+P4 folded in) → P2 → P3 → P5 → P6 (optional, founder call).

---

## 6. Anti-recommendations (do NOT build)

Great notes apps do these well; each would dilute our positioning as an idea-to-action engine.

1. **No block/slash editor (Notion, Craft).** A block model means a new persisted block entity and ordering — i.e. a **SwiftData schema change, which is a one-way door in this repo** — and it would turn `MarkdownExporter` from a pure function into a block-tree serializer. It also invites building *documents*, which is a different product. Our `AttributedString` + restricted palette is the right altitude; keep it.
2. **No `[[wiki-links]]` / bidirectional backlink graph (Obsidian, Craft).** A backlink graph optimizes for *accumulating and revisiting* interlinked knowledge — the antithesis of capture→triage→plan→done, which is a *funnel that empties*. We already have the one link that matters (`idea → project`, via `sourceIdea`). A note graph would encourage hoarding and reward not-acting.
3. **No nested notebooks / tag-based filing system as an organizing spine (UpNote, Bear).** The board and the funnel are our organizing spine. A parallel filing hierarchy would compete with them and split the user's mental model — exactly the "disjointed" complaint, made worse.
4. **No expansion of the formatting palette to colors, highlights, fonts, tables, code blocks, callouts (Bear, UpNote).** Each new primitive is new surface area in the "trivial pure function" export and buys nothing for turning an idea into action. Todoist's deliberately minimal subset is the precedent to cite when saying no.
5. **No always-on prose on Today or the plan tree.** Follow Things 3: detail is subordinate and revealed on demand. Turning the execution surface into a document view would bury the one-clear-next-action retention mechanic (charter §4, §12).
6. **No formatting toolbar on the *capture* sheet.** Capture must stay a zero-friction plain box (charter §4: "fastest path, one tap"; Notion's own users keep capture minimal and organize later). Formatting belongs on the refine/organize surfaces, not the capture surface — that separation *is* the progressive-disclosure win.
7. **No widening of automatic link enrichment to note-pasted URLs.** The privacy boundary (auto-fetch only shared-iCloud-note links) is a founder-level line documented in Settings copy and `LinkEnrichmentService`; a notes link chip must render locally only.

---

## 7. Sources

**Our codebase (audited):**
- `IdeaSpaceKit/Sources/IdeaSpaceCore/Models/Models.swift` — `Idea.body`, `Project.notes`, `PlanNode.detail` storage (:20, :50, :72)
- `IdeaSpaceKit/Sources/IdeaSpaceCore/Models/RichText.swift` — restricted-palette codec + Markdown renderer
- `IdeaSpaceKit/Sources/IdeaSpaceCore/Export/MarkdownExporter.swift` — pure Markdown export; `planSegments` omits `detail`
- `IdeaSpaceKit/Sources/IdeaSpaceCore/Services/ProjectFactory.swift` — promote (notes copy; transcript not carried) + apply (detail populated)
- `IdeaSpaceKit/Sources/IdeaSpaceCore/Services/CaptureService.swift` — text capture writes `bodyPlainText` only
- `IdeaSpaceUIKit/Sources/IdeaSpaceUI/Features/Capture/CaptureSheetView.swift:105` — plain-`String` `TextEditor`
- `IdeaSpaceUIKit/Sources/IdeaSpaceUI/Features/IdeaSpace/IdeaDetailView.swift:108–121` — read-only body render
- `IdeaSpaceUIKit/Sources/IdeaSpaceUI/Features/ProjectDetail/ProjectSections.swift:162–200` — the one rich editor, no toolbar
- `IdeaSpaceUIKit/Sources/IdeaSpaceUI/Features/ProjectDetail/PlanNodeEditorSheet.swift:29,73,100–107` — flattening detail field
- `IdeaSpaceUIKit/Sources/IdeaSpaceUI/DesignSystem/PlanTreeView.swift` — task row (no detail rendered)
- `docs/charter.md` §4, §9, §12; `docs/technical-design.md` §2.3

**Apple Notes (iOS 26):** [9to5Mac](https://9to5mac.com/2025/10/16/heres-everything-new-for-apple-notes-in-ios-26/) · [MacRumors – Markdown import/export](https://www.macrumors.com/how-to/ios-import-export-markdown-apple-notes/) · [AppleInsider](https://appleinsider.com/inside/ios-26/tips/how-to-import-and-export-markdown-with-apple-notes-in-ios-26)

**Bear 2.x:** [Bear FAQ – Markdown](https://bear.app/faq/how-to-use-markdown-in-bear/) · [Markdown Guide – Bear](https://www.markdownguide.org/tools/bear/) · [AppPicked review](https://apppicked.com/en/blog/bear-markdown-notes-review)

**Craft:** [MacStories review](https://www.macstories.net/reviews/craft-review-a-powerful-native-notes-and-collaboration-app/) · [Slash menu](https://support.craft.do/hc/en-us/articles/10286898290076-Using-the-Slash-Menu) · [Markdown shortcuts](https://support.craft.do/hc/en-us/articles/360019555597-Markdown-Style-Shortcuts)

**Notion (mobile):** [Slash commands](https://www.notion.com/help/guides/using-slash-commands) · [Notion for mobile](https://www.notion.com/help/notion-for-mobile) · [Android Police review](https://www.androidpolice.com/replaced-all-my-productivity-tools-with-notion-for-a-month/)

**Obsidian (mobile):** [Live preview](https://help.obsidian.md/Live+preview+update) · [Edit/read modes](https://obsidian.md/help/edit-and-read) · [Lindy review 2026](https://www.lindy.ai/blog/obsidian-review)

**UpNote:** [Official site](https://getupnote.com/) · [ToolStack review](https://toolstack.io/tools/upnote) · [The Nerdy Student review](https://www.thenerdystudent.com/2023/09/upnote-review/)

**Things 3 / Todoist (task-adjacent notes):** [Things 3 review – DPM](https://thedigitalprojectmanager.com/tools/things-3-review/) · [The Sweet Setup – managing tasks in Things](https://thesweetsetup.com/simple-guide-to-managing-tasks-in-things/) · [Todoist – format text](https://www.todoist.com/help/articles/format-text-in-a-todoist-task-e5dHw9) · [Markdown Guide – Todoist](https://www.markdownguide.org/tools/todoist/)

**iOS 26 SwiftUI rich text (feasibility):** [WWDC25 session 280](https://developer.apple.com/videos/play/wwdc2025/280/) · [Hacking with Swift](https://www.hackingwithswift.com/quick-start/swiftui/how-to-use-rich-text-editing-with-textview-and-attributedstring) · [Create with Swift](https://www.createwithswift.com/using-rich-text-in-the-texteditor-with-swiftui/)
