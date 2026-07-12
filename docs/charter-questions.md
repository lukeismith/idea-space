# idea-space — Founder Questions

The 15 questions I can't answer for you. Everything else from the research is covered by the **defaults list at the bottom** — strike anything there you disagree with.

**How to answer:** type on the `Answer:` line. Where options are listed, just name your pick (or write your own). ⭐ marks my recommendation — leaving an answer blank means "go with ⭐".

---

## About you

### 1. Time
How many hours per week can you reliably give this — steady or bursty? Any hard external deadline (runway, job change, event)?
*At 25+ h/wk this is a 6–10 week MVP; at 10 h/wk the same scope is a 4–6 month build.*

Answer: As much as it takes to get this done in a few weeks.

### 2. Day-job legal check
Do you have a day job (or recent contract work) whose agreement contains IP/invention-assignment, non-compete, or moonlighting clauses? Options: no day job · clauses exist but clearly don't reach this app · unsure ⭐ *(if unsure: pull the contract and check before we invest serious time — an invention-assignment clause can mean your employer owns the app)*.

Answer: Nope, I am unemployed, so this can be my job.

### 3. Hardware
What Mac do you develop on (chip + macOS version), and do you own an iPhone 15 Pro or newer (Apple Intelligence-capable)? The free on-device-AI strategy can't be validated without one — if you don't have one, are you willing to buy one (~$800+)?

Answer: I have a macbook pro M1 Max and an iPhone 15 Pro Max.

### 4. Swift today
Your current hands-on level, honestly: (a) zero — never written Swift · (b) tutorials only · (c) can read and modify but never shipped · (d) shipped Swift before.
*Sets how much explanation the build carries and how simple the architecture must stay for you to maintain it alone.*

Answer: I have not worked in Swift before, however, I have 6+ years of professional backend development experience so I do not forsee the learning curve to be a problem at all. I am a quick study.

---

## The user & the pain

### 5. Are you the target user?
Think of your last three project ideas. Where did each one die: (a) never captured · (b) captured, then buried and forgotten · (c) organized but never started · (d) started, then abandoned?
*The stage where your own ideas die is where the hero flow focuses.*

Answer: An even split between stopping in my brain before I had a chance to capture the idea, or in my notes app. I asked some friends and most had similar answers. Once an idea is organized and notated more, peoples success rates seems to improve dramatically. It would be good to double check this hunch with peer review meta analysis studies that have been done. And on a slight tangent, two friends notes that accountability is another great motivator for following through on a project.

### 6. The beachhead
Which flavor of "person with too many project ideas" is v1 for: indie devs / side-project builders · content creators · aspiring entrepreneurs · hobbyist makers & DIY · stay broad? ⭐ *the one you personally belong to and can reach.*

Answer: Let's build the app with the eventual goal of supported all types of audience, but I agree it's good to make the first set of complete features more focused to begin testing early. So for the first fully baked feature set lets target hobby makers and DIY enthusiasts. That should be quite a large market as it could cover anyone who owns a home and needs to do some home improvement (just as on example I can think of now).

### 7. The #1 pain
Complete for that user: "I have plenty of ideas — my real problem is ___."
(a) I lose them before recording them · (b) they pile up in a disorganized graveyard · (c) I can't turn one into a concrete first step · (d) I start but never finish · (e) I can't tell which one deserves my time. ⭐ *(c) or (d) — (a)/(b) is the territory Apple Notes already owns.*

Answer: Honestly, it's a mix of all of the above.

---

## The product

### 8. Capture
When and where do ideas actually hit you (walking, driving, desk, shower, bed), and how do you capture them today (voice, typing, screenshots, not at all)? Then pick the v1 hero modality:
(a) text hero + quick voice capture, photos post-launch ⭐ · (b) voice hero — "talk your idea, get a plan" — with text fallback · (c) text only.

Answer: Let's support text, voice capture, and photos from day one. Those are a core part of any organization tool and only supporting text or voice would be too limiting.

### 9. The dogfood domain
Which ONE domain of project ideas must the AI plan *brilliantly* at launch — the kind your own backlog is full of: software / side projects · creative (writing, video, music) · business ideas · home / DIY / personal?
*A small on-device model with one domain-tuned template beats a generic planner — and "generic planner" is the sherlockable position.*

Answer: Let's start off with home / DIY / personal projects.

### 10. The plan artifact
When the AI turns an idea into a plan, v1 produces: (a) a flat checklist of 5–15 actions · (b) 2–5 milestones with tasks and one highlighted "next action" ⭐ · (c) scheduled tasks with dates that feed reminders.
*This is the core data model — expensive to change after launch.*

Answer: First the model should judge how complicated the project actually is. Once total complexity is estimated, the model can then break out the plan to as many parts as needed. For example, if the plan is painting a wall, it can be a simple checklist. If the plan is redo my kitchen, that will defintiely need milestones with sub tasks.

---

## Strategic bets

### 11. The AI fallback (the plan's single point of failure)
Small on-device models are weakest at exactly this kind of multi-step planning. If Apple's free model can't produce plans worth shipping, which do you authorize?
(a) constrain the feature — AI fills structured plan templates; stays free and fully private ("your ideas never leave your device" becomes the marketing hook) · (b) hybrid — a paid cloud model (Claude/GPT-class) powers planning on the subscription tier; real per-user cost, and the privacy story softens to "on-device whenever possible" ⭐ · (c) delay launch until Apple's models improve.

Answer: Let's focus on getting the core non-AI features of the app working first. Then we can test out how well the on device models do, then if needed and warrented, we can explore integrating claude or GPT class models.

### 12. The 18-month horizon
If this works, which are realistically in play: Android · web app · sharing/collaboration · none ⭐?
*"None" buys the fastest all-Apple architecture (CloudKit sync, no accounts, no server to run). Any "yes" means I design a portable backend now — roughly +2 weeks and a monthly bill.*

Answer: Let's keep this an iOS exclusive app. App development is still on the new side for me, so I don't want to overcomplicate it with cross platform compatibility.

### 13. Money
Model: (a) freemium — generous free tier, subscription unlocks unlimited AI planning + daily guidance, direct purchase with no trial ⭐ · (b) hard paywall right after the onboarding demo · (c) everything free for a few days, then subscribe.
Price tier: budget $2.99/mo · mid $4.99/mo, $29.99/yr ⭐ · premium $7.99+/mo.
*Either way, a new user generates their first AI plan from their own idea before ever seeing the paywall.*

Answer: Everything free for a few days, then subscribe if you want the full feature set, but you can keep using the basic app in a minimally ad supported tier that still has plenty of useful tooling. We don't want to drive people away if they don't pay, but we do want to incentize people to pay some money for the pro version.

---

## Taste & goals

### 14. Design & voice
Name 2–3 iOS apps whose feel you'd be proud to match (react to: Things 3, Bear, Flighty, Craft, Structured, Todoist) and one popular app whose feel you want to avoid. One-word direction: calm-minimal · playful-energetic · dense-pro-tool. App voice: silent utility · encouraging coach ⭐ · firm accountability partner (streaks, "you said you'd start this").

Answer: I think we should have a quick survey that the user completes when they get the app which can inform any AI interactions with the type of support the user wants. This way the app responses can be individualized and more helpful to unique people.

### 15. What makes this a win
Which is #1 for you (and which would you sacrifice first): meaningful revenue · learning to ship iOS end-to-end · solving your own idea-overload · a portfolio credential? And the one 6-month-post-launch number you'd be genuinely satisfied with (e.g., $500 MRR · 100 paying subscribers · 5,000 downloads · "I use it every day").

Answer: I want to create a functional app the people find useful. If thousands downloaded it and I could make meaningful revenue that would be AWESOME, but I don't want to get ahead of myself.


### PLEASE NOTE EXTRA IDEAS FROM THE DEVELOPER ARE HERE:

1) We should integrate a social aspect of the app. If two friends both have the app they could do the following social actions: a) Create a shared project where they both expect to be working on it and edit it. b) share the project with a friend but just as an accountability buddy type system, the friend can keep an eye on the overall progress of the project, and recieve notifications when their friend completes major project milestones. c) If any of your friends in the app finish a big project, a notification will be sent to you where you can congratulate them.

---

## Defaults I'll adopt unless you strike them

**Product shape** — a processing *funnel*, not a permanent library: inbox → triage → promote idea to project → plan → done/archive. Execution lives **in-app** (a "Today" view showing one next action per active project) — that's the retention loop and the answer to "why not just Notes?"

**AI behavior** — suggestions appear as provisional confirm/dismiss chips (never silent filing); plans generate in one tap with an optional "refine with questions" path; the AI never merges, archives, or deletes without confirmation; nudges are strictly opt-in, one notification type at launch. Week 1 starts with a 3–5 day spike: 15–20 of your real ideas through Apple's Foundation Models, graded before app code is written. Ship bar: 8 of 10 plans you'd genuinely execute.

**Architecture** — SwiftUI + SwiftData + CloudKit private database; no user accounts; offline-first; devices without Apple Intelligence unsupported in v1. Voice audio auto-deletes 30 days after transcription. Markdown/ZIP export ships in v1 ("easy to leave" is part of the trust pitch).

**Scope** — iPhone-only, plus a home-screen widget and share extension. No iPad/Mac/Watch, no collaboration, no template library in v1. If we fall behind: photos, AI clustering, and stats get cut first; the capture → plan → check-off loop is untouchable.

**Quality** — unit tests on the core loop (~15–20% of schedule), 99.5% crash-free gate, 1–2 week TestFlight beta (~30 testers from the target niche) before public launch.

**Business ops** — paywall live at launch (retrofitting one breeds 1-star reviews); Small Business Program (15% commission); no third-party trackers — privacy-first analytics only (TelemetryDeck-class); sell as individual unless you say otherwise.

**Launch** — quiet soft-launch when ready (~this fall), bank ratings and ASO signal, then a coordinated "new year, new projects" push in January. English-only v1. "idea-space" treated as a placeholder name pending keyword research.

**Working style** — hybrid code ownership: you review the load-bearing core (data model, sync, subscriptions, AI pipeline), generated UI ships on trust. Fixed date, flexible scope.
