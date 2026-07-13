# idea-space — Project Charter

*Drafted 2026-07-10 from the founder questionnaire (`docs/charter-questions.md`) and the market research report; the open ⚑ decisions were resolved with the founder on 2026-07-11 (see §13). This is the reference document for every build decision.*

---

## 1. Mission

**Help people with more project ideas than follow-through capture every idea the moment it strikes, and turn the ones that matter into plans they actually finish.**

One-line positioning: an **idea-to-action engine**, not a notes app. Apple Notes stores ideas; idea-space *moves* them — through a funnel of capture → triage → plan → daily execution → done.

## 2. Why this can win

- **The funnel is the moat.** Capture, transcription, and summarization are sherlocked territory (Apple Notes + Apple Intelligence). The defensible wedge is everything after capture: promotion of an idea into a project, an AI-generated plan calibrated to project complexity, a daily "next action" surface, and (later) accountability between friends.
- **The founder is the user — and the science backs the thesis, with nuance.** Your own ideas die at capture and in the notes graveyard; your friends report the same. The published evidence (full brief: `docs/research-notes.md`) confirms the direction: ~47% of positive intentions never become action (Sheeran 2002), concretizing an idea into if-then/when-where plans improves follow-through (d ≈ 0.3–0.65, Gollwitzer & Sheeran 2006), and progress monitoring boosts attainment (d = 0.40) — *more* when progress is reported to someone and physically recorded (Harkin et al. 2016, N ≈ 20k). Two cautions: the lift is meaningful but not "dramatic," and it requires existing commitment — planning doesn't create motivation.
- **Zero-marginal-cost AI.** Apple Foundation Models (on-device + Private Cloud Compute) at $0 inference, under the 15% Small Business Program, on hardware you already own (M1 Max / iPhone 15 Pro Max).

## 3. Target user

**v1 beachhead: hobby makers, DIY and home-improvement people** — anyone with a backlog of "redo the kitchen / build the raised beds / fix the fence" projects. Large market (every homeowner), underserved by dev-flavored productivity tools, and photo-heavy — which justifies the three-modality capture decision.

The app is *built* broad (nothing in the data model is DIY-specific) but *tuned* narrow: AI plan templates, onboarding examples, App Store screenshots, and ASO keywords all speak DIY/home for launch. New domains (creative, business, software) become tuned template packs post-launch.

**The pain, in the user's voice:** "I have plenty of ideas — my real problem is everything after having them." You answered "all of the above" (losing, burying, not starting, not finishing, not choosing). The product serves the whole funnel, but marketing leads with the differentiated half: **"from idea to done"** — because capture alone is the commoditized half.

## 4. The product (v1)

### Capture — all three modalities from day one *(your call, overriding my text-first default)*
- **Text**: fastest path, one tap from app open; share extension accepts text/links from anywhere.
- **Voice**: one-tap record, on-device transcription; audio auto-deletes 30 days after transcription.
- **Photo**: camera or library; essential for DIY (the broken thing, the inspiration shot, the paint chip, measurements).
- All three land in one **Inbox** as untriaged ideas. A home-screen widget offers instant capture + shows today's next action.

### The funnel
1. **Inbox** — every capture starts here, unsorted, zero friction.
2. **Triage** — keep (promote to project) / someday (parked) / archive. AI suggests titles and tags as confirm/dismiss chips, never silently.
3. **Project** — a promoted idea. Holds the plan, attachments, notes, progress.
4. **Plan** — AI-generated (section 5), fully editable, checkable.
5. **Today** — the retention surface: one suggested next action per active project. This is the screen a retained user opens every morning.
6. **Done / archive** — completed and killed projects leave the active space (funnel, not library).

### The plan artifact — adaptive complexity *(your design, and it's a good one)*
The AI first **estimates project complexity**, then shapes the plan to match:
- *Simple* ("paint the bedroom wall") → flat checklist of 5–15 steps.
- *Complex* ("redo the kitchen") → 2–5 milestones, each with sub-tasks.
- Every plan, regardless of shape, always exposes **one highlighted next action** — that's what feeds Today. Next actions are framed as implementation intentions where possible (*when/where/first concrete step*, the d ≈ 0.65 mechanic), not vague to-dos.
- DIY tuning: plans can include a materials/tools list and rough effort estimates. **Planning-fallacy guardrail:** effort estimates get padded and, once history exists, anchored to the user's actual past completion times — more plan detail does *not* mean better estimates (Buehler et al. 1994).
- Data model supports both shapes from day one (a plan is a tree; a checklist is a tree of depth one) so this is schema-cheap but prompt-critical.

### Personalization survey *(your idea, adopted)*
A short onboarding survey (~4 questions: what kinds of projects, how much structure you want, what tone helps — cheerleader vs. drill sergeant vs. just-the-facts, notification appetite). Answers condition every AI interaction and notification. This replaces a single fixed app voice and becomes part of the paid tier's "it gets me" value.

### Scope additions *(confirmed 2026-07-11 — founder chose to grow v1)*
- **Stats & streaks** — per-project progress plus completion streaks, surfaced on Today; physically recording progress is an independent attainment booster (Harkin 2016).
- **Starter template library** — browsable, pre-built DIY plan templates (paint a room, raised beds, bathroom refresh…). The same template content backs `TemplatePlanGenerator`, the AI fallback engine (§5), so the marginal cost is small.
- **Rich-text notes** — formatted notes (bold, lists, headings) on ideas and projects via the iOS 26 rich text editor; export flattens to Markdown.
- **Guided Notes import** — an onboarding/settings flow that walks users through share-sheet import from Apple Notes (there is no public Notes API; the share extension is the mechanism).

### v1 non-goals (narrowed 2026-07-11)
iPad/Mac/Watch layouts, collaboration (see §6), Android/web — all out. Template library, rich-text editing, and Notes import moved into v1 scope above.

## 5. AI strategy — phased *(your call: core first, AI second)*

- **Phase A (build):** the entire funnel works with **zero AI** — manual capture, manual triage, manual plan editing. The app must be a competent manual tool first; this also gives every user on any device a working product.
- **Phase B (evaluate):** once the core loop works, run the Foundation Models evaluation: your real DIY backlog through on-device generation — complexity estimation, plan generation, transcription cleanup, photo understanding. Ship bar: **8 of 10 plans you would genuinely execute with at most minor edits.**
- **Phase C (decide):** if on-device passes → ship it, free, private. If it partially passes → constrain to structured templates where it's reliable. If it fails → evaluate Claude/GPT-class cloud planning as the Pro-tier engine (per-user cost gated behind the subscription).
- **Architecture consequence:** the planning engine sits behind a protocol (`PlanGenerator`) from day one — on-device, PCC, cloud, and "canned template" are interchangeable implementations. This costs ~a day now and makes Phase C a swap, not a rewrite.
- Because you deferred AI validation rather than spiking it in week 1, the schedule carries this as its **top risk** (§11) — if on-device quality disappoints in week 4, the cloud path adds cost/privacy decisions late. The protocol layer is the hedge.

## 6. Social & accountability — v2, architected for now *(confirmed 2026-07-11)*

Your extra ideas (shared projects, accountability buddies, milestone notifications, congratulations) are genuinely strong — accountability was also the motivator your friends independently named, and it's a moat Apple won't copy into Notes. But full social in v1 collides with three things: the few-weeks timeline, the no-accounts/no-backend architecture, and the App Store reality that social features add moderation, privacy, and abuse-handling obligations.

**Decision (confirmed 2026-07-11 — all social moved to v2):**
- **v1 and v1.x point releases**: no social. But the data model is built **CKShare-compatible** (CloudKit's native record-sharing, the same machinery Apple Notes collaboration uses), so sharing later doesn't require a schema migration or a custom server.
- **v2, first slice**: **accountability buddy** — share a project read-only with one friend; they get milestone-completion notifications and can send a canned congratulation. This is the smallest, highest-value slice of the social idea, and it needs no content feed or moderation surface.
- **v2, later slices**: shared/co-edited projects and the friends-finished-project feed, if buddy retention data justifies it.
- **Evidence-based design rule for all of it: share *progress*, never *announcements*.** Reporting progress to someone is the amplifier the meta-analysis found (Harkin 2016); broadcasting that a friend *started* a goal can reduce their effort via premature sense of completion (Gollwitzer 2009). So buddies see milestones completed — the app never announces "Alex started a new project."

## 7. Architecture

| Layer | Choice | Note |
|---|---|---|
| UI | SwiftUI, iOS 26 SDK, iPhone-only | Stock-first components + 1–2 signature custom elements (capture button, plan view) |
| Data | SwiftData, offline-first | Tree-shaped plan model; attachments on disk, references in store |
| Sync | CloudKit private database | $0 hosting, no accounts, no server; CKShare-ready for §6 |
| AI | FoundationModels framework behind `PlanGenerator` protocol | On-device primary; PCC for heavier calls; cloud implementation only if Phase C requires |
| Speech | Apple Speech / SpeechAnalyzer on-device transcription | Audio auto-delete after 30 days |
| Vision | Vision + FM image input for photo ideas | Post-core-loop |
| Subscriptions | RevenueCat | Trial + subscription + tier gating |
| Ads | Google Mobile Ads (AdMob), non-personalized only | Basic tier only, browse surfaces only; SDK never initialized for trial/Pro users; no ATT prompt |
| Analytics | TelemetryDeck-class privacy-first only | No third-party trackers; clean privacy label |
| Export | Markdown/ZIP of everything, in v1 | "Easy to leave" trust pitch |

Minimum iOS: **26** *(confirmed 2026-07-11)* — a single-SDK build with no availability-gating; FoundationModels and SpeechAnalyzer require it anyway. AI features need an Apple Intelligence-capable iPhone (15 Pro and up); the manual core works on any iOS 26 device (roughly iPhone 11 and newer). Widget + share extension ship in v1.

## 8. Monetization *(your model — ads decision resolved 2026-07-11)*

- **Intro period:** every new user gets the **full Pro experience free for 7 days** (implemented app-side, no card required, no App Store trial mechanics). The first AI plan from their own idea happens well before any paywall.
- **After 7 days:** choose **Pro** or continue on **Basic** — nobody gets locked out of their data.
  - **Basic (free forever):** unlimited capture in all three modalities, manual organization and planning, up to 3 active projects, 3 AI plans/month, export always.
  - **Pro — $4.99/mo or $29.99/yr:** unlimited AI planning and re-planning, unlimited active projects, Today-view intelligence and personalized coaching, personalization survey depth, (later) accountability buddy.
- **Ads on Basic *(confirmed 2026-07-11 — founder overruled the deferral)*:** the Basic tier is minimally ad-supported. Rules: a single banner/native slot on browse surfaces only (Inbox, project list) — **never** on capture, the plan editor, or Today; no interstitials, no video. Google Mobile Ads SDK serving **non-personalized ads only**: no App Tracking Transparency prompt, no cross-app tracking on the privacy label, and the SDK initializes only for Basic users after the intro period (trial and Pro users never load it). Removing ads is part of the Pro upgrade pitch. Ad revenue at launch scale will be negligible — ads are a tier differentiator, not a revenue line.
- Small Business Program (15% commission) from day one. Paywall (tier gate) live at launch.

## 9. Design & voice

- Direction: **calm, but not sparse** *(confirmed 2026-07-11)* — Things 3 / Bear temperament in color, motion, and typography, paired with a feature-robust surface: functionality stays visible and discoverable, project views carry real density (plan tree, progress, attachments, materials), and capability is never hidden behind minimalist chrome.
- The *app chrome* stays calm and quiet; the *AI voice* is personalized per the onboarding survey (coach ↔ accountability partner ↔ silent utility).
- Delight budget: real haptics and satisfying check-off physics on the core loop; celebration moment on project completion (also the rating-prompt trigger).

## 10. Build plan — ~7 weeks to TestFlight, ~9 to submission *(re-baselined 2026-07-11 for the §4 scope additions)*

You're full-time ("as much as it takes, a few weeks"). Zero Swift today, but 6+ years backend and AI-assisted development make this realistic. Fixed date, flexible scope.

| Week | Deliverable |
|---|---|
| 1 | Xcode/enrollment setup · SwiftData model (Idea, Project, Plan tree, Attachment, rich-text storage, template schema) · text capture · Inbox + triage |
| 2 | Voice capture + on-device transcription · photo capture · promote-to-project · plan editor (manual) · rich-text notes editor |
| 3 | Today view + next-action logic · widget + share extension · guided Notes-import flow · notifications (one type, opt-in) |
| 4 | **AI phase**: Foundation Models eval against the ship bar · complexity-adaptive plan generation (DIY-tuned) · confirm/dismiss suggestion chips · personalization survey |
| 5 | Starter template library (doubles as the AI fallback content) · stats & streaks · empty states |
| 6 | RevenueCat: intro period, tiers, paywall · AdMob (non-personalized) on Basic · export · settings · polish, haptics |
| 7 | Internal QA vs 99.5% crash-free gate · TestFlight beta (~30 DIY-niche testers) · App Store assets |
| 8–9 | Beta iteration · ASO keyword research + name decision · submission |

Cut order if behind: **AI clustering → rich-text notes (fall back to plain text) → guided Notes-import flow (raw share-sheet import stays) → stats/streaks → photo *understanding* (photo capture itself stays) → widget**. Untouchable: capture (all three) → plan → check-off loop. The template library is *not* cuttable — it doubles as the Phase A/C fallback engine (§5).

Quality: unit tests on the core loop (~15–20% of effort — data model, plan tree, AI output parsing, entitlements); manual UI QA; hybrid code ownership (you review data/sync/AI/subscription code line-by-line, UI ships on trust).

## 11. Risks

1. **On-device model quality** (top risk, moved later by phasing AI to week 4) — hedge: `PlanGenerator` protocol, template-constrained fallback, cloud option gated to Pro.
2. **Three-modality capture scope** — hedge: shared capture pipeline, photo *understanding* is the cuttable part, not photo capture.
3. **September iOS release churn** — we build on the current beta SDK and verify on the GM before submission.
4. **Sherlocking** — the funnel + DIY tuning + (v2) buddy system are the layers Notes won't replicate.
5. **First mobile app, solo** — hedge: stock-first UI, boring architecture, tests on the load-bearing core, TestFlight strangers before public launch.
6. **Launch timing** — fall soft-launch banks ratings and ASO signal; the coordinated push waits for the January "new year, new projects" window.

## 12. Success measures

Per your answer, the bar is **a functional app people genuinely find useful** — revenue is upside, not the definition of success.
- North star: **weekly active planners** (users completing ≥1 plan step per week).
- Health checks at month 3: D7 retention ≥20% among activated users; a steady trickle of organic downloads from DIY keywords; qualitative signal (reviews, buddy requests, feedback emails) that plans feel genuinely useful.
- Revenue expectation (from the market research): $500–$1K MRR within 6 months of the January push would be a strong result for this category; treat anything more as the flywheel catching.

## 13. Open items

1. ~~Veto window~~ — **resolved 2026-07-11**: all social (accountability buddy included) moves to v2 · Basic tier ships with minimal, unobtrusive ads (the deferral was overruled — see §8) · design direction is calm but feature-robust (§9) · trial confirmed at 7 days.
2. **App name** — "idea-space" confirmed as the working placeholder until week-7 ASO keyword research; we'll shortlist keyword-driven candidates then.
3. ~~Research validation~~ — **done**, see `docs/research-notes.md`; implications folded into §2, §4, and §6. One marketing note: never cite the Gail Matthews "written goals" study (unpublished, self-reported) — cite Harkin et al. 2016 and Gollwitzer & Sheeran 2006 instead.
