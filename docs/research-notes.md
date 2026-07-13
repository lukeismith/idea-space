# Research Brief: Evidence for Idea-Capture, Planning, and Accountability Mechanics

*Commissioned 2026-07-10 to check the founder hunches from the charter questionnaire (Q5): (1) ideas die before capture or unorganized in a notes app; (2) organizing/notating an idea dramatically improves follow-through; (3) accountability to another person drives finishing. All citations verified against sources.*

## H1: "Ideas die before capture or sit unorganized"

**Supported indirectly, via the intention–behavior gap.** There is no literature on "notes-app abandonment" per se, but the gap between intending and doing is one of the best-quantified phenomena in behavioral science. Sheeran (2002, *European Review of Social Psychology*) found a median **47% of people with positive intentions fail to act** ("inclined abstainers" drive nearly the whole gap). Webb & Sheeran (2006, *Psychological Bulletin*, 132, 249–268; meta-analysis of 47 experiments) showed that even a medium-to-large change in intention (d = 0.66) yields only a small-to-medium change in behavior (d = 0.36). **Confidence: high** (two meta-analytic reviews). Merely capturing an idea is an intention, not a behavior change — capture alone should not be expected to move follow-through.

## H2: "Organizing/concretizing an idea improves follow-through"

**Supported, with a shrinking-effect caveat.** Gollwitzer & Sheeran (2006, *Advances in Experimental Social Psychology*, 38, 69–119; k = 94 tests) found implementation intentions — "if situation Y, then I do X" plans specifying when/where/how — improve goal attainment by **d = 0.65** over goal intentions alone. Boundary conditions: effects require pre-existing goal commitment (planning doesn't create motivation), and work best for initiating action and shielding against distraction. Later, tighter RCT meta-analyses find smaller effects: for physical activity, d ≈ 0.31 post-intervention and 0.24 at follow-up (Bélanger-Gravel et al., 2013, *Health Psychology Review*), with publication-bias concerns noted in the mental-contrasting-plus-implementation-intentions literature. **Confidence: high that the effect is real; expect small-to-medium (d ≈ 0.2–0.4), not "dramatic."**

Locke & Latham (2002, *American Psychologist*, 57, 705–717), summarizing 35 years and hundreds of studies: **specific, difficult goals outperform "do your best" with d ≈ 0.42–0.80**. One of the most replicated findings in organizational psychology. **Confidence: very high.**

Caution for AI-generated plans: the **planning fallacy** (Buehler, Griffin & Ross, 1994, *JPSP*, 67, 366–381) is robust — students predicted 33.9 days for theses that took 55.5. Debiasing works by forcing reference to past experience/reference-class data, not by more detailed plans (more detail can worsen optimism).

## H3: "Accountability to another person drives finishing"

**Supported — but only for *progress reporting*, not goal announcement.**

- Harkin et al. (2016, *Psychological Bulletin*, 142, 198–229; 138 studies, N = 19,951): prompting progress monitoring improves goal attainment **d = 0.40**, and effects were **larger when progress was reported to someone or made public, and when physically recorded**. This is the single strongest evidence for the buddy feature. **Confidence: very high.**
- Commitment devices: Giné, Karlan & Zinman (2010, *AEJ: Applied*, RCT, Philippines) — smokers offered a forfeit-your-deposit contract were ~3 pp more likely to quit at 6 months, persisting at 12; but only **11% take-up**. Halpern et al. (2015, *NEJM*) — deposit contracts beat rewards by ~13 pp among people willing to accept them, but acceptance was **14% vs 90%** for rewards. **Confidence: high; lesson: commitment devices work but almost nobody opts in.**
- **Gail Matthews (Dominican University): treat as anecdote, not evidence.** The "writing goals + accountability = 42%/70% more success" study (N = 267 recruited, ~149 completed; self-reported outcomes) was **never published in a peer-reviewed journal** — only a conference presentation (ATINER) and a university press release. Do not cite it in marketing to a sophisticated audience. Its *direction* happens to match Harkin et al., which is the citable source.

**The contrary evidence:** Gollwitzer, Sheeran, Michalski & Seifert (2009, *Psychological Science*, 20, 612–618, "When Intentions Go Public"): when **identity-relevant intentions** are noticed by others, people work *less* — social acknowledgment creates a premature sense of completion (effect held only for strongly committed people). Pre-replication-crisis multi-study package, so hold it loosely — but it converges with Harkin: **announcing goals can hurt; reporting progress helps.**

## Implications for the app

1. **Don't sell capture; sell conversion.** The pitch and the UX should move ideas from intention to if-then next actions: prompt "when/where/what's the first concrete step" at organization time. Expect meaningful but modest lift (d ≈ 0.3), strongest for users already committed to the idea.
2. **Make plans specific and measurably difficult** (Locke & Latham), and **counteract the planning fallacy**: have AI plans anchor on the user's past completion history or reference-class durations, and pad estimates rather than adding detail.
3. **Buddy design: share progress, not announcements.** Default the buddy notification to *milestone completed / weekly progress report* (Harkin's amplifier), and avoid "Alex just started a goal to become a filmmaker!" broadcasts (Gollwitzer 2009 risk zone — especially for identity-flavored projects).
4. **Physically record progress** in-app (checklists, streaks) — an independent Harkin moderator.
5. **Offer, don't require, hard commitment devices** (stakes/deadlines): highly effective for the ~10–15% who opt in; forcing them kills adoption.
6. **Marketing hygiene:** never cite the Matthews/Dominican or mythical "Yale 1953" study; cite Harkin et al. 2016 and Gollwitzer & Sheeran 2006 instead.

## Sources

[Gollwitzer & Sheeran 2006](https://www.sciencedirect.com/science/chapter/bookseries/abs/pii/S0065260106380021) · [Harkin et al. 2016](https://www.apa.org/pubs/journals/releases/bul-bul0000025.pdf) · [Matthews conference presentation](https://scholar.dominican.edu/psychology-faculty-conference-presentations/3/) and [Dominican summary](https://www.dominican.edu/sites/default/files/2020-02/gailmatthews-harvard-goals-researchsummary.pdf) · [Locke & Latham 2002](https://www-2.rotman.utoronto.ca/facbios/file/09%20-%20Locke%20&%20Latham%202002%20AP.pdf) · [Gollwitzer et al. 2009](https://journals.sagepub.com/doi/abs/10.1111/j.1467-9280.2009.02336.x) · [Webb & Sheeran 2006](http://www.communicationcache.com/uploads/1/0/8/8/10887248/does_changing_behavioral_intentions_engender_behavior_change-_a_meta-analysis_of_the_experimental_evidence.pdf) · [Sheeran & Webb 2016, intention–behavior gap](https://compass.onlinelibrary.wiley.com/doi/abs/10.1111/spc3.12265) · [Bélanger-Gravel et al. 2013](https://www.tandfonline.com/doi/abs/10.1080/17437199.2011.560095) · [Buehler, Griffin & Ross 1994](https://web.mit.edu/curhan/www/docs/Articles/biases/67_J_Personality_and_Social_Psychology_366,_1994.pdf) · [Giné, Karlan & Zinman 2010](https://www.aeaweb.org/articles?id=10.1257/app.2.4.213) · [Halpern et al. 2015](https://pubmed.ncbi.nlm.nih.gov/25970009/)
