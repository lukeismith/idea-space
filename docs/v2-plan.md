# idea-space v2 — development plan

**Drafted:** 2026-07-12, from founder direction (this supersedes nothing in the charter except where noted; social scope is charter §6 unchanged).

## Founder decisions driving v2

1. **Backend: Option A** — self-hosted Go binary on a small VPS (Hetzner CX22/CAX11-class), SQLite + Litestream backups, Caddy TLS, direct APNs. The backend is a *social relay only*: private data never leaves the device except projects a user explicitly shares.
2. **AI is optional and extra.** The plan screen becomes human-input-centered; AI assist is a clearly secondary, opt-in action.
3. **Two-phase AI planning.** Phase 1: the model assesses whether the captured context is sufficient and, if not, asks up to a few clarifying questions. Phase 2: plan generation as today, enriched by the answers.
4. **Notes import must extract content.** Shared iCloud Notes links currently land as raw URLs; the app must extract what it can and guide the user when it can't.
5. **"Inbox" becomes the Idea Space.** A visual cork-board surface — ideas as cards the user can shuffle around — not a mail-style list.

## Workstreams

### W1 — Go backend (`backend/` in this repo)

Single Go binary, stdlib `net/http`, SQLite via a CGo-free driver, deployed to one Hetzner VPS (Ashburn) behind Caddy; Litestream streams the DB to Cloudflare R2. Serves `apple-app-site-association` for invite universal links.

Surface (~9 endpoints + 1 worker):
- `POST /v1/auth/apple` — verify Sign in with Apple identity token (Apple JWKS), mint session JWT. No emails or passwords stored.
- `POST /v1/devices` — register APNs device token.
- `POST /v1/shares` · `POST /v1/shares/accept` · `DELETE /v1/shares/:id` — buddy link lifecycle (invite code → universal link).
- `PUT /v1/shares/:id/snapshot` — owner uploads the shared-project projection (title, milestones, completion flags; **no photos in the first slice**).
- `GET /v1/shares` · `GET /v1/shares/:id` — buddy reads.
- `POST /v1/shares/:id/reactions` — canned congratulations.
- Push worker: milestone-completion diff → APNs to buddy; reaction → APNs to owner. Direct HTTP/2 + p8 JWT, no Firebase.

Ops: systemd units, GitHub Actions CI (build + `go test` + `golangci-lint`), UptimeRobot. Deployed dark (feature-flagged in the app) well before the client wave. Running cost ≈ $6/mo flat.

### W2 — Human-first planning + two-phase AI

- **Empty-plan state flips hierarchy**: primary UI is an inline manual plan builder (quick-add steps, add milestone — reusing `PlanEditorView` interaction patterns), with two secondary actions: "Use a template" and "Draft with AI" (shown only when a generator is available). `GeneratePlanCard` is replaced accordingly. Manual plans record `planGenerated(origin: .manual)`.
- **Contract v2** (deliberate revision of the frozen v1 contract):
  - `IdeaContext.clarifications: [Clarification]` (question/answer pairs).
  - `PlanAssessment { isSufficient: Bool, questions: [ClarifyingQuestion] }` (≤3 questions).
  - `PlanGenerating.assessContext(for:) async throws -> PlanAssessment`, with a default `sufficient` implementation so `TemplatePlanGenerator` is untouched.
- **FM implementation**: `@Generable` assessment type mirroring `PlanAssessment`; new `PromptBuilder.assessmentPrompt`. EvalHarness gains sparse-context cases (e.g. "fix the thing in the garage") that must trigger questions, and rich-context cases that must not.
- **Flow**: "Draft with AI" → assess (fast) → if insufficient, a calm Q&A sheet (1–3 short free-text questions, every one skippable, plus "Just draft it") → generate → the existing `DraftReviewSheet`. Assessment never consumes the Basic AI-plan cap; acceptance still does.
- Settings gets a master "AI assistance" toggle (hides assist buttons and suggestion chips entirely) to make "optional" literal.

### W3 — Share/Notes import fix

Root cause (found in review): `SharedPayloadReader` gives URL absolute precedence, and Apple Notes' **Collaborate** share hands the app an icloud.com link — the note text never arrives. Fix in three layers:

1. **Payload fix**: extend `CaptureInput.sharedURL` to carry accompanying text; when both text and URL arrive, keep both (idea body = text, link attached). An icloud.com/notes URL with text present → text-first.
2. **Best-effort link extraction** (new `LinkEnrichmentService`): for any shared URL, fetch title/description via LinkPresentation; for icloud.com/notes links additionally attempt a WKWebView render-and-extract — works for "anyone with the link" shares, **cannot work for invite-only collaboration links** (auth-gated; no public Notes API). Enrichment updates the idea in place after capture, like voice transcription does.
3. **Remediation UX**: an idea whose body is an icloud.com/notes link renders a dedicated card in the detail view — "This is a shared-note link" — with *Open in Notes* and a pointer to the guide. `NotesImportGuideView` is rewritten to steer users to **Send Copy** (which shares the actual text) instead of Collaborate, since that path is 100% reliable.

### W4 — The Idea Space (board)

- **Rename**: tab label "Ideas", screen title "Idea Space" (drops "Inbox" everywhere, including the share-extension confirmation "Saved to Inbox" and guide copy).
- **Board**: a pannable canvas of idea cards — text snippet, photo thumbnail, or waveform + transcript snippet — freely draggable, position persisted; slight deterministic card rotation (seeded from id) for the cork-board feel, respecting Reduce Motion. New ideas drop into an "unsorted" shelf and can be dragged out. Triage: drag to edge zones (Promote / Someday / Archive) plus the existing context menu; Someday and Archived live behind a chip filter as today.
- **List mode stays** as a toggle (accessibility, Dynamic Type XXL, VoiceOver linear navigation) — the board is the default, not the only way.
- **SchemaV2** (first shipped migration): additive optional `boardX`/`boardY` on `Idea`, lightweight `VersionedSchema` stage, CloudKit-compatible.
- Design-system additions: `IdeaCard`, board background texture, drop-zone affordances; gallery entries.

### W5 — Buddy client (depends on W1)

Sign in with Apple, share-invite flow (ShareLink → universal link → accept), owner-side snapshot push on plan changes, buddy read-only project view, reaction sending, push handling. Settings privacy copy updated: "…unless you export them **or share a project with a buddy**."

## Sequencing

| Wave | Contents | Ships as |
|---|---|---|
| A | Contract v2 + SchemaV2 + `SharedPayloadReader`/`CaptureInput` fix + rename plumbing ∥ backend scaffold (auth, devices, CI, deploy dark) | — |
| B | Board UI · two-phase AI + human-first plan flow · link enrichment + guide rewrite + remediation UI · AI master toggle | **v1.1** (app-only; TestFlight early) |
| C | Backend feature-complete + deployed ∥ buddy client (W5) | **v2.0** |
| D | Adversarial review + extended E2E journeys (board drag, clarify flow, share fixtures, buddy loop) + milestone report per convention | gates each release |

Recommendation embedded here: items 2–5 have no backend dependency, so they ship as **v1.1** while the backend hardens — testers get the visible improvements weeks earlier, and social risk stays isolated in v2.0.

Cut order if timeline pressure hits: buddy client (backend ships dark) → board polish (rename + list view keep shipping) → WKWebView note extraction (payload fix + guide rewrite keep shipping — they solve most of the real-world cases).

## Risks and honest limits

- **Invite-only iCloud note links are not extractable** by any app (auth-gated, no API). The guide rewrite (Send Copy) is the primary fix; extraction is best-effort gravy. Set expectations in the UI, never spin forever.
- **Two-phase AI adds latency** to the assist path (assessment call before generation). Mitigate: prewarm on button reveal, keep the assessment prompt tiny, and let "Just draft it" skip questions.
- **Board + SwiftData**: position writes on drag-end only (never during drag); cull off-screen cards if idea counts grow large.
- **Contract/schema revisions** are one-way doors — Wave A lands them first and alone, so every later wave builds on stable ground (v1's wave discipline, kept).
