# Research: open-source local models for on-device photo insight and plan text

*Written 2026-07-19. Author: research engineer. Scope: whether idea-space should adopt an open-source local model — or a different Apple path — for its two AI surfaces, the **photo-insight** pipeline and the **plan-outline text** pipeline, under the app's hard constraints (on-device inference only, iPhone 15 Pro Max and newer, iOS 26 minimum today, App Store distribution, solo-founder maintenance budget).*

*Trigger: the founder tested the current image-enrichment pipeline (Apple Vision classifiers feeding a text-only Apple Foundation Model that composes a one-sentence overview from a Vision-observation digest) and judged that "the on device models do not perform well enough to pull any meaningful insights out of the photo data." He asked for open-source local-model research, describing himself as "somewhat skeptical, but it deserves research," and added the strategic frame: "we could really benefit from a better on device model, so double down into this research… If we can stay one step ahead of apple it could be a true app differentiator."*

---

## Executive summary — the verdict first

**For photo insight, the answer is almost certainly not an embedded open-source model. It is Apple's own Foundation Models framework, which gained native image input at WWDC 2026.** As of the iOS 27 cycle, the on-device system model accepts image attachments directly in a prompt and answers questions about them, using the same `LanguageModelSession` API we already ship for plan generation ([Apple, WWDC26 Apple Intelligence guide](https://developer.apple.com/wwdc26/guides/apple-intelligence/); [Apple, WWDC26 session 241 "What's new in the Foundation Models framework"](https://developer.apple.com/videos/play/wwdc2026/241/)). This directly removes the architectural bottleneck behind the founder's complaint: our current pipeline's language model **never sees the pixels** — it only re-states a lossy digest of Vision labels (see `ImageOverviewGenerator.swift`, which is explicit that "the on-device model is TEXT-ONLY — it never sees the pixels"). No amount of open-source-model shopping fixes that as cleanly as simply handing the photo to a model that can look at it, and Apple now offers exactly that for zero download, zero maintenance, and zero change to our privacy promise.

The one material catch is the gate: **image input requires the iOS 27 SDK, not iOS 26**, and appears to require the new "Advanced" tier of Apple's third-generation on-device model, which ships on high-end devices only ([Blake Crosley, "Foundation Models Image Input in iOS 27"](https://blakecrosley.com/blog/foundation-models-image-input-ios-27); [byteiota](https://byteiota.com/apple-foundation-models-wwdc-2026-multimodal-python-sdk/)). Our AI floor is already iPhone 15 Pro and up (charter §7), and our charter already commits to rebuilding on each fall GM (§11), so raising the minimum from iOS 26 to iOS 27 is a founder decision but not an architectural shock. Whether the iPhone 15 Pro specifically gets the multimodal-capable model tier — versus only iPhone 16/17 — is the single most important thing to verify before committing (see [Unverified items](#unverified-items)).

**For plan-outline text, keep what we have.** The staged `@Generable` Foundation Models pipeline (`docs/plan-generation.md`) is already at the ship bar of 8/10 acceptable plans. The tempting differentiator here is an Apple **LoRA adapter** trained on curated DIY-plan exemplars, and it is a real quality lever, but the maintenance economics are hostile to a solo founder: an adapter is tied to one specific system-model version and must be retrained for every OS update, the training toolkit already got version-locked out of iOS 27, and it needs a special entitlement plus a 32 GB Apple-silicon Mac ([Apple, Foundation Models adapter training](https://developer.apple.com/apple-intelligence/foundation-models-adapter/)). Shelve it as a documented future lever, not a now-investment. An embedded open text LLM is the weakest option of all here — it would be a 2 GB download and a thermal/maintenance liability to match a free framework we already ship.

**On the strategic question — "stay one step ahead of Apple":** be honest with the founder. On *raw on-device model quality*, that edge is not durable. Multimodal understanding, OCR/barcode tool-calling, on-device RAG, and a general model runtime are all things Apple just shipped or is actively shipping; each fall release tends to erase a hand-rolled model edge rather than leave room beside it. The durable moat is the one the charter already names (§2): the funnel, the DIY tuning, the domain-specific structure and product judgment layered *on top of* whatever model is underneath. The right posture is to ride Apple's model as a free, private, yearly-improving rising tide, and spend the differentiation budget where Apple will not go.

**Recommended next step (cheapest first):** a macOS command-line harness over ~20 of the founder's real fixture photos. Run it in two stages — first an open-VLM sanity check that is available *today* to falsify or confirm the core "pixels beat digest" hypothesis, then the real iOS 27 Foundation Models multimodal harness once the SDK is installable. Details and effort estimates in [Recommendation](#recommendation-and-the-cheapest-validation-spike).

---

## Per-question findings

### A. Apple Foundation Models is now multimodal — and the OS gate is iOS 27

This is the highest-priority finding and it likely dominates the entire photo-insight decision.

**What shipped.** At WWDC 2026, the Foundation Models framework gained multimodal prompts. Apple's own WWDC26 Apple Intelligence guide states: "Multimodal prompts let you pass images alongside text so your app can reason about visual content, and Vision framework tools like OCR and barcode readers are available for your model to call directly, all on-device" ([Apple](https://developer.apple.com/wwdc26/guides/apple-intelligence/)). Session 241 shows the API is a direct extension of what we already use — you add an `Attachment` next to the text in the same `session.respond` prompt builder, with no separate vision pipeline, no model swap, and no new session type ([Apple, session 241](https://developer.apple.com/videos/play/wwdc2026/241/)):

```swift
let response = try await session.respond {
    "What animal is this?"
    Attachment(UIImage(named: "photo.jpg")!)
}
```

Supported attachment sources are `UIImage`, `NSImage`, `CGImage`, Core Image types, `CVPixelBuffer`, and file URLs; the model accepts any size and aspect ratio, with the only stated caveat that larger images consume more tokens and add latency ([Apple, session 241](https://developer.apple.com/videos/play/wwdc2026/241/)). Apple also exposes new built-in, Vision-backed tools the model can call — an `OCRTool` and a `BarcodeReaderTool` — plus a Spotlight-powered local RAG search tool.

**The model behind it.** The image capability rides on Apple's third-generation on-device model ("AFM 3 Core Advanced"), a 20-billion-parameter model with a sparse architecture that activates only 1–4 billion parameters per request and streams weights from flash rather than holding them all in RAM (Instruction-Following Pruning) ([Apple Machine Learning Research, "Introducing the Third Generation of Apple's Foundation Models"](https://machinelearning.apple.com/research/introducing-third-generation-of-apple-foundation-models)). Apple reports that on image-understanding tasks, human raters preferred AFM 3 Core over the previous generation "more than 61 percent of the time" — an internal, self-reported figure, not an independent benchmark.

**The gate — verified.** Image input requires the **iOS 27 SDK, not iOS 26**. Two independent secondary sources state this plainly: Blake Crosley's write-up says the feature "arrives in iOS 27" and is reached "once you are on the iOS 27 SDK" ([blakecrosley.com](https://blakecrosley.com/blog/foundation-models-image-input-ios-27)), and byteiota adds the device dimension: multimodal input "requires AFM 3 Core Advanced, the new 20-billion parameter sparse model that ships on high-end devices only … iPhone 15 Pro and above," with iPhone 14 restricted to text-only ([byteiota](https://byteiota.com/apple-foundation-models-wwdc-2026-multimodal-python-sdk/)). Apple's session 241 transcript discusses iOS 27 features and notes that context-size/token-counting APIs arrived in iOS 26.4, but the transcript excerpt available to me did not pin the multimodal minimum to an OS number in Apple's own words — the iOS 27 gate is therefore corroborated by two credible secondary sources rather than a direct Apple quote, which is good enough to plan on but worth a one-line confirmation against the official API availability annotations when the SDK is installable.

**What this means for us.** Our AI features already require an Apple-Intelligence-capable iPhone 15 Pro and up (charter §7), which matches the reported multimodal device floor, so we do not lose users we were serving. Our charter already carries "September iOS release churn" as a known risk with the mitigation of rebuilding on the current beta SDK and verifying on the GM (§11). Moving the deployment minimum from iOS 26 to iOS 27 is a founder decision, but it is the natural, low-cost path: a framework we already integrate, no binary weight, no download, no new privacy surface, and it fixes the root cause of the founder's complaint (a language model that could not see the photo). This option dominates the photo-insight decision unless on-fixture quality disappoints.

**Quality versus small open VLMs — unverified.** I could not find any public head-to-head test comparing Apple FM image understanding to small open vision-language models. Apple's only public numbers are internal preference rates (AFM 3 Core preferred over its predecessor >61% of the time on image understanding; AFM 3 Cloud Pro a 14% image-task gain over the prior cloud model — [Apple ML Research](https://machinelearning.apple.com/research/introducing-third-generation-of-apple-foundation-models)). This gap is exactly what the validation spike is designed to close on our own photos rather than on someone else's benchmark.

### B. Weights distribution — settled, if we ever ship an embedded model

This was fully researched previously; I reuse those citations and treat it as established. It matters because it removes "how would we even distribute a 1–3 GB model" as an objection to the embedded-model options, so the decision can rest on merit rather than logistics.

- On-Demand Resources (ODR) is deprecated as of the iOS 27 cycle ([Apple](https://developer.apple.com/help/app-store-connect/reference/app-uploads/on-demand-resources-size-limits/)). Its successor is **Background Assets**, and WWDC 2025 session 325 explicitly names "update on device machine learning models" as a use case ([Apple, WWDC2025 session 325](https://developer.apple.com/videos/play/wwdc2025/325/)).
- Apple-hosted managed asset packs (iOS 26+) include **200 GB of free hosting per membership** ([Apple](https://developer.apple.com/help/app-store-connect/reference/app-uploads/apple-hosted-asset-pack-size-limits)).
- App binary caps are 4 GB uncompressed and 80 MB executable ([Apple](https://developer.apple.com/help/app-store-connect/reference/app-uploads/maximum-build-file-sizes/)), so a large model ships as a downloaded asset, not in the binary.
- Self-hosted `URLSession` model downloads are Apple-sanctioned ([Apple, "Downloading and compiling a model on the user's device"](https://developer.apple.com/documentation/coreml/downloading-and-compiling-a-model-on-the-user-s-device)) and do not violate guideline 2.5.2, because weights are data, not executable code. A content-free weights download does not weaken an "on-device inference" privacy promise.
- Shipping precedents exist: Draw Things (~2 GB post-install download), WhisperKit (lazy first-use model download), and the broad GGUF local-LLM app category.

**Interpretation:** distribution is a solved problem, not a blocker. It just is not, on its own, a reason to *prefer* an embedded model when a zero-download framework path exists.

### C. Apple's LoRA adapter toolkit — a real text-quality lever with a brutal maintenance tax

This is the most credible way to make our *text* outputs better than Apple's stock model without leaving Apple's runtime, so it deserves a fair hearing — and a fair accounting of its cost.

**How it works.** Apple ships a Python "Foundation Models adapter training toolkit" that trains a LoRA (Low-Rank Adaptation) adapter on top of the frozen on-device model. Reported specifics: rank-32 LoRA, roughly 160 MB per adapter, deployed to devices via Background Assets ([datawizz.ai summary](https://datawizz.ai/blog/apple-foundation-models-framework-benchmarks-and-custom-adapters-training-with-datawizz); [scouzi1966/AFMTrainer](https://github.com/scouzi1966/AFMTrainer)). Because it keeps the base model and our `@Generable` guided generation, it would be a pure quality upgrade to plan text with no new runtime and no change to the privacy story.

**The costs, which are the whole story for a solo founder:**

1. **Adapters are version-locked to one base model.** Apple's documentation states that "each adapter is compatible with a single specific system model version … you will need to train a different adapter for every version of the system model" ([Apple, adapter training](https://developer.apple.com/apple-intelligence/foundation-models-adapter/)). Every time Apple updates the on-device model — which now happens at least yearly, plus point releases — a shipped adapter can stop working until retrained. This is a recurring treadmill, not a one-time cost.
2. **The toolkit itself just got deprecated across an OS boundary.** Version 26.0.0 is described as the last release of that toolkit and is explicitly incompatible with iOS/iPadOS/macOS/visionOS 27 and later ([Apple, adapter training](https://developer.apple.com/apple-intelligence/foundation-models-adapter/)). That is a live demonstration of the maintenance treadmill: the tooling churns with the OS.
3. **Production requires a special entitlement.** Shipping an adapter needs `com.apple.developer.foundation-model-adapter`, requested by the Apple Developer Program Account Holder ([Apple](https://developer.apple.com/apple-intelligence/foundation-models-adapter/)). Training and local testing do not need it, so we can experiment freely, but production is gated.
4. **Training hardware.** An Apple-silicon Mac with 32 GB+ of memory or a Linux GPU box, plus Python 3.11+. The founder's M1 Max qualifies for experimentation.

**Verdict:** worth prototyping to *understand* the quality ceiling, but not worth shipping now. Recommend gating any adopt decision on two conditions being true at once: (a) on-device eval shows FM text quality — not our prompt scaffolding — is the actual bottleneck for plan outlines, and (b) Apple stabilizes the adapter-toolkit cadence enough that a solo maintainer is not retraining several times a year. Today neither condition holds.

### D. Small-VLM landscape (mid-2026) — capable, but each is a maintenance liability we would own

If FM multimodal quality disappoints on our fixtures, an embedded open VLM is the fallback that lets a model see pixels on iOS 26 too. The landscape is genuinely strong at small sizes, but every entry here is a model *we* would convert, quantize, download, thermally budget, and keep working across OS updates — alone. See the [landscape table](#table-1--small-vision-language-models-mid-2026). The most relevant points:

- **Apple's own FastVLM and MobileCLIP2** are the natural first look because they are Apple-published and Apple-silicon-tuned. FastVLM (CVPR 2025; 0.5B / 1.5B / 7B) claims up to 85× faster time-to-first-token than LLaVA-OneVision-0.5B with a 3.4× smaller vision encoder, and the 0.5B tier is described as fast enough for live UI on modern iPhones ([Apple ML Research, "FastVLM"](https://machinelearning.apple.com/research/fast-vision-language-models)). MobileCLIP2 is an **embedding/retrieval** model, not a generative captioner — it is the right tool for "find similar photos" and duplicate detection (which maps onto our existing `featurePrint` stage), not for writing an insight sentence.
- **Third-party small VLMs** worth knowing: SmolVLM2 (256M / 500M / 2.2B, Apache-2.0 — the cleanest license); Moondream2 (1.8B) with a Moondream 3 preview (9B MoE / 2B active); Google Gemma 3 / 3n (1B–27B, multimodal from ~4B, but under the Gemma license with use restrictions rather than a clean OSI license); Qwen2.5-VL-3B and the newer Qwen3-VL 2B (strong OCR/document reading, but check the Qwen/Tongyi license terms per variant); and Liquid AI's LFM2-VL-3B, which reportedly outperforms Qwen2.5-VL-3B on SEEDBench and RealWorldQA but ships under Liquid's custom "LFM Open License" ([Liquid AI](https://www.liquid.ai/blog/lfm2-vl-3b-a-new-efficient-vision-language-for-the-edge)).
- **License is a real gating factor.** Apache-2.0 (SmolVLM2) and MIT are clean for commercial App Store use; the Gemma, Qwen/Tongyi, and LFM custom licenses each carry conditions that a solo founder must actually read before shipping, not assume away.

**The honest problem** is not capability — a 2–3B VLM that sees pixels will beat our current text-only-over-digest pipeline. The problem is that adopting one converts a *someone-else-maintains-it* dependency (Apple's framework) into a *we-maintain-it* dependency, right when Apple has made the maintained path free. The bar for taking that on should be "FM multimodal measurably failed our fixtures," and we have not tested that yet.

### E. Small text LLMs versus Apple FM for structured outlines — no reason to switch

For plan text specifically, the candidates are Qwen3 (1.7B / 4B), Llama 3.2 3B, and Phi-4-mini. On-device throughput reports are noisy and inconsistent across sources — one puts Phi-4-mini around 35 tok/s and Llama 3.2 3B around 45 tok/s on an iPhone 15 Pro, while another reports far lower iPhone 17 Pro figures (13–22 tok/s), which suggests the numbers depend heavily on runtime, quantization, and thermal state rather than being stable model constants ([Local AI Master](https://localaimaster.com/blog/small-language-models-guide-2026); [promptquorum](https://www.promptquorum.com/power-local-llm/mobile-llm-models-phi4-gemma-smollm)). Treat all published tok/s as directional only.

The decisive point is **structured output**. Our pipeline leans entirely on Apple's `@Generable` guided generation to guarantee a valid plan shape with no JSON parsing (`docs/plan-generation.md`; `FoundationModelsPlanGenerator`). The open-model equivalent is grammar-constrained decoding: **llama.cpp has mature GBNF grammar support** that masks invalid tokens at every step to guarantee the output matches a formal grammar, whereas **MLX has no equivalent in its core stack** and needs an external enforcer bolted on ([medium/hannecke decision framework](https://medium.com/@michael.hannecke/choosing-an-on-device-llm-runtime-on-apple-silicon-a-decision-framework-beyond-benchmarks-2449067b8b67)). So an embedded text model *can* match our structure guarantee, but only by adopting llama.cpp and re-implementing constraint plumbing that `@Generable` already gives us for free. Given that FM plan text is already at the 8/10 ship bar, there is no quality deficit here to justify a 2 GB download and a maintenance burden. Keep FM.

### F. iOS runtimes maturity — usable, but they argue *for* staying on Apple's framework

If we ever do embed a model, the runtime picture is clear enough:

- **App Store distribution rules out daemon-based runtimes.** Ollama runs as a separate process and cannot ship inside an App Store app; the viable options are an embedded framework — **mlx-swift** (Apple's MLX with Swift bindings) or an **embedded llama.cpp** XCFramework, which ships prebuilt for iOS and is usable from Swift without compiling from source ([ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp); [swiftpackageindex llama](https://swiftpackageindex.com/ggml-org/llama.cpp)). Wrapper packages like LocalLLMClient and SpeziLLM smooth the integration.
- **Thermals favor the Neural Engine for sustained work.** Independent benchmarking frames it as "the GPU wins the sprint, the Neural Engine wins the marathon": GPU runtimes (MLX, LiteRT-LM) lose 50%+ of throughput within ~60 seconds of sustained decode, while Core ML on the ANE barely throttles and draws roughly half the power (12.7 W vs ~24.7 W), so it overtakes the GPU on long jobs ([MLBoy / rockyshikoku, Medium](https://rockyshikoku.medium.com/iphone-on-device-llm-the-gpu-wins-the-sprint-the-neural-engine-wins-the-marathon-ce34839774a2)). For bursty, single-photo or single-plan calls this matters less, but it is a real constraint if we ever batch-enrich a photo library.
- **Core ML VLM conversion is nontrivial but demonstrated.** The community CoreML-LLM toolchain runs Qwen3-VL 2B on the ANE with a stateful KV cache at ~24 tok/s and a ~256 MB physical footprint on iPhone 17 Pro ([john-rocky/CoreML-LLM](https://github.com/john-rocky/CoreML-LLM)). "Demonstrated by a community project" is exactly the kind of dependency a solo founder should be wary of owning.
- **Apple is absorbing this layer.** The iOS 27 Foundation Models framework is moving toward a general model runtime that "works against the protocol, not against Apple's models": developers can swap among the Apple on-device model, Private Cloud Compute, third-party cloud models (Claude, Gemini), and reportedly even a "local open-weights model running through Core AI or MLX," with "Dynamic Profiles" to swap models/tools/instructions mid-session ([ivanmagda, "Foundation Models, Year Two"](https://ivanmagda.dev/posts/wwdc26-foundation-models-year-two/); [Apple WWDC26 guide](https://developer.apple.com/wwdc26/guides/apple-intelligence/)). If that "local open-weights through the framework" path matures, it would let us stay behind Apple's protocol (which our `PlanGenerator` design already mirrors) even in the unlikely event we adopt an open model — but the details are early and unverified, so do not plan on it yet. The routing to cloud models (Claude/Gemini) is opt-in and would violate our on-device privacy promise if used, so it is not for us regardless.

---

## Landscape tables

### Table 1 — small vision-language models (mid-2026)

| Model | Params (variants) | Type | License | On-device notes | Source |
|---|---|---|---|---|---|
| **Apple FM (AFM 3 Core Advanced)** | 20B sparse, 1–4B active | Generative VLM via FM framework | Apple platform (no download) | iOS 27 SDK; high-end devices (reported iPhone 15 Pro+); zero maintenance | [Apple ML](https://machinelearning.apple.com/research/introducing-third-generation-of-apple-foundation-models), [byteiota](https://byteiota.com/apple-foundation-models-wwdc-2026-multimodal-python-sdk/) |
| **Apple FastVLM** | 0.5B / 1.5B / 7B | Generative VLM | Apple sample license (check) | 0.5B "fast enough for live UI"; up to 85× faster TTFT vs LLaVA-OneVision-0.5B | [Apple ML](https://machinelearning.apple.com/research/fast-vision-language-models) |
| **Apple MobileCLIP2** | S0–S4 | Image/text **embedding** (not captioning) | Apple sample license | Retrieval/similarity; S4 ≈ SigLIP-SO400M at half params; 2.5× lower latency than DFN ViT-L/14 on iPhone 12 Pro Max | [fastvlm.net](https://fastvlm.net/mobileclip2) |
| **SmolVLM2** | 256M / 500M / 2.2B | Generative VLM | **Apache-2.0 (clean)** | Smallest practical captioners; 500M a good size/quality trade | [arXiv 2504.05299](https://arxiv.org/html/2504.05299v1) |
| **Moondream 2 / 3** | 1.8B / 9B MoE (2B active) | Generative VLM | Apache-2.0 (2) | Moondream 3 preview Sep 2025; strong for size | (search) HF Moondream |
| **Gemma 3 / 3n** | 1B–27B (multimodal ~4B+) | Generative VLM | **Gemma license (use restrictions)** | 4B has 128k context, 140+ languages | [HF vlms-2025](https://huggingface.co/blog/vlms-2025) |
| **Qwen2.5-VL-3B / Qwen3-VL 2B** | 2B / 3B | Generative VLM | **Qwen/Tongyi license (check per variant)** | Strong OCR/document reading; Qwen3-VL 2B runs on ANE at ~24 tok/s via CoreML-LLM | [Qwen HF](https://huggingface.co/Qwen/Qwen2.5-VL-3B-Instruct), [CoreML-LLM](https://github.com/john-rocky/CoreML-LLM) |
| **LFM2-VL-3B (Liquid AI)** | 1.6B / 3B | Generative VLM | **LFM Open License (custom)** | Beats Qwen2.5-VL-3B on SEEDBench/RealWorldQA (vendor benchmark) | [Liquid AI](https://www.liquid.ai/blog/lfm2-vl-3b-a-new-efficient-vision-language-for-the-edge) |

*All third-party sizes are ~1.5–3 GB downloads at typical 4-bit quantization; all published latencies are runtime- and thermal-dependent and should be treated as directional.*

### Table 2 — small text LLMs for structured plan outlines

| Model | Params | License | Grammar-constrained output | Notes | Source |
|---|---|---|---|---|---|
| **Apple FM (on-device)** | 3B-class dense (2025 gen) | Apple platform | **`@Generable` guided generation (built in)** | What we ship today; already at 8/10 ship bar | `docs/plan-generation.md` |
| Qwen3 1.7B / 4B | 1.7B / 4B | Apache-2.0 (most) | via llama.cpp GBNF | Strong reasoning for size | [dev.to Qwen3](https://dev.to/best_codes/qwen-3-benchmarks-comparisons-model-specifications-and-more-4hoa) |
| Llama 3.2 3B | 3B | Llama license | via llama.cpp GBNF | ~2.1 GB @ 4-bit | (search) |
| Phi-4-mini | ~3.8B | MIT (clean) | via llama.cpp GBNF | Reasoning-leaning | [promptquorum](https://www.promptquorum.com/power-local-llm/mobile-llm-models-phi4-gemma-smollm) |
| SmolLM2 1.7B | 1.7B | Apache-2.0 | via llama.cpp GBNF | Fastest tok/s of the group | [Local AI Master](https://localaimaster.com/blog/small-language-models-guide-2026) |

### Table 3 — on-device runtimes for an embedded model (only relevant if we ever embed one)

| Runtime | App Store shippable | Grammar/constraints | Thermals | Verdict |
|---|---|---|---|---|
| **Apple FoundationModels** | Yes (built in) | `@Generable` (native) | Apple-managed | Preferred; zero download |
| llama.cpp (embedded XCFramework) | Yes | **GBNF (mature)** | GPU/CPU; throttles on long jobs | Best embedded option for structured text |
| mlx-swift | Yes | External enforcer only | GPU; sprints then throttles | Fast start, weak on constraints |
| Core ML / ANE (CoreML-LLM) | Yes | Community toolchain | **Best sustained (ANE, ~half power)** | Best for batch, hardest to convert |
| Ollama | **No (daemon)** | GBNF | n/a | Not distributable |

---

## Decision matrix — two use cases × six approaches

Scored for idea-space's constraints: privacy (on-device only), device floor, App Store viability, and **solo-founder maintenance**. "Fit" is a rough verdict, not a benchmark.

### Use case 1 — photo insight

| Approach | Sees pixels? | Privacy | OS / device | Download | Maintenance | Fit |
|---|---|---|---|---|---|---|
| **Keep Vision-only (+ text FM over digest)** | No | Clean | iOS 26 | None | Low | **Fails the founder's bar today** — root cause is the model never sees the photo |
| **Apple FM multimodal** | **Yes** | Clean | **iOS 27**, iPhone 15 Pro+ (verify) | None | **Near-zero** | **Recommended primary** |
| **FM + LoRA adapter** | Only if base model does | Clean | iOS 27 | ~160 MB asset | **High (retrain per OS)** | Not for photo insight (adapters tune text behavior, not add vision) |
| **Embedded open VLM** | Yes | Clean | Works on iOS 26 | 1.5–3 GB | **High (we own it)** | Fallback only if FM multimodal fails fixtures |
| **Embedded text LLM** | No | Clean | — | 2 GB | High | Wrong tool (no pixels) |
| **Hybrid (Vision pre-filter + FM multimodal)** | Yes | Clean | iOS 27 | None | Low | **Sensible refinement of the primary** — keep Vision for cheap OCR/barcode/similarity, hand pixels to FM for insight |

### Use case 2 — plan-outline text

| Approach | Quality vs today | Privacy | OS / device | Download | Maintenance | Fit |
|---|---|---|---|---|---|---|
| **Keep FM staged `@Generable`** | Baseline (already at bar) | Clean | iOS 26 | None | Low | **Recommended — keep** |
| **Apple FM multimodal** | Same text, + can read a captured sketch/photo of a space | Clean | iOS 27 | None | Near-zero | Nice adjacency once on iOS 27 (plan from a photo of the room) |
| **FM + LoRA adapter (DIY-plans)** | Potentially higher | Clean | iOS 27 | ~160 MB | **High (retrain per OS)** | Future lever; gate on eval + toolkit stability |
| **Embedded open VLM** | n/a | Clean | — | 1.5–3 GB | High | Wrong tool |
| **Embedded text LLM (llama.cpp + GBNF)** | Parity at best | Clean | iOS 26 | 2 GB | High | Not worth it — matches a free framework we already ship |
| **Hybrid** | — | — | — | — | — | No compelling hybrid for text |

---

## Recommendation and the cheapest validation spike

**Recommendation, in priority order:**

1. **Photo insight → adopt Apple FM multimodal on iOS 27** as the primary path, keeping the existing on-device Vision pipeline as (a) the deterministic fallback when the model is unavailable and (b) a cheap pre-filter, since dedicated Vision OCR/barcode/feature-print stages remain more precise and token-cheaper than asking the language model to do everything. Apple even now exposes OCR and barcode reading as FM tools, so the architectures converge. Plan to raise the deployment minimum from iOS 26 to iOS 27 at the fall GM — a founder decision, consistent with charter §11's rebuild-on-GM commitment, and it costs us no users below our existing iPhone 15 Pro AI floor.
2. **Plan text → keep the staged FM `@Generable` pipeline.** Do not embed a text model. Document the DIY-plans LoRA adapter as a future quality lever, revisited only when eval proves FM text is the bottleneck *and* Apple's adapter toolkit cadence has stabilized.
3. **Do not embed an open VLM or LLM now.** Reconsider the embedded VLM only if the spike below shows FM multimodal failing the founder's bar on his own photos.

**The cheapest validation spike — a macOS command-line harness over ~20 fixture photos, run in two stages.** This mirrors our existing `EvalHarness` philosophy (`docs/plan-generation.md`) and never touches a simulator or a device.

- **Stage 0 — open-VLM hypothesis check, available *today* (~1 day).** Before the iOS 27 SDK is even installable, run FastVLM-0.5B (and, for a second data point, Qwen2.5-VL-3B) via MLX or llama.cpp on the founder's M1 Max over ~20 of his real fixture photos, and dump each model's one-sentence insight next to our current Vision-digest output for side-by-side grading. This does not test the production path; it tests the *hypothesis* — "the problem is that our model never sees the pixels." If even a 0.5–3B open VLM that sees pixels clearly clears the founder's bar, we can be confident Apple's much larger 20B multimodal model will too, and the iOS 27 path is de-risked before we install anything. If *no* small VLM clears the bar on these photos, that reframes the problem (the photos may be genuinely hard, or the founder's bar may need the cloud), which is worth knowing early and cheaply.
- **Stage 1 — the real FM multimodal harness (~0.5–1 day, once the iOS 27 SDK / macOS 27 is installable).** Foundation Models runs on macOS too, so a tiny macOS command-line tool can load the same ~20 photos and call `session.respond { promptText; Attachment(nsImage) }`, dumping the model's insight beside both our current digest output and the Stage-0 open-VLM outputs. The founder grades all three columns with the same 8/10 bar he uses for plans. This is the decisive test of the recommended path and requires zero model downloads.

Total effort to a confident decision is roughly **1.5–2 focused days**, most of it reusable harness code. No iOS/UI work, no simulator, no App Review exposure until a direction is chosen.

---

## The founder's strategic question: is "stay one step ahead of Apple" durable?

Answered directly, because he asked directly.

**On raw on-device model quality, no — that edge is not durable, and each iOS release is more likely to erase it than to leave room beside it.** The evidence is in this very report: in a single WWDC cycle Apple added native multimodal image input, OCR and barcode tool-calling, on-device RAG, a 20B sparse on-device model, an adapter-training path, and a general model runtime with provider swapping. A solo founder maintaining an embedded 2–3B VLM — converting it, quantizing it, budgeting its thermals, re-testing it every OS update, reading each model's bespoke license — is racing a company that ships a larger, better-integrated, hardware-tuned, zero-download model to every capable iPhone for free. That is a race to lose on quality, battery, and time.

**But the founder's own charter already located the real moat, and it is not the model (§2): "the funnel is the moat."** Capture, transcription, summarization, and now photo understanding are explicitly "sherlocked territory." The defensible layer is everything the app does *around* the model: the idea-to-action funnel, the DIY-domain tuning, the implementation-intention framing that the research base supports, the accountability-buddy loop, and the curated template and plan content. Apple will not build a DIY idea-to-action engine; it will build a better general model that our engine can consume for free.

**Where a small, focused edge *can* persist** is precisely at that seam — a domain-tuned adapter or prompt-scaffold that encodes DIY-plan expertise Apple's general model has no reason to specialize for. Even there, though, the durable asset is the *curated training data and product judgment*, not the raw capability, and the adapter treadmill (retrain per OS version) makes owning it expensive. So the honest reframing to offer the founder is this: "one step ahead of Apple on on-device model quality" is not a durable differentiator and is an expensive place to spend a solo maintenance budget; "one step ahead on what we do with the model inside this specific funnel" is exactly where the charter already says the moat lives. Ride Apple's model as a rising tide — free, private, improving every fall — and spend the differentiation budget on the funnel, the DIY domain, and accountability, where Apple will not follow.

---

## Sources

**Apple primary:**
- WWDC26 Apple Intelligence guide — multimodal prompts, Vision tools, general model runtime: https://developer.apple.com/wwdc26/guides/apple-intelligence/
- WWDC26 session 241, "What's new in the Foundation Models framework" — image `Attachment` API, supported types, token/latency caveat: https://developer.apple.com/videos/play/wwdc2026/241/
- Apple ML Research, "Introducing the Third Generation of Apple's Foundation Models" — 20B sparse model, IFP, image-understanding preference figures: https://machinelearning.apple.com/research/introducing-third-generation-of-apple-foundation-models
- Apple ML Research, "FastVLM: Efficient Vision Encoding for Vision Language Models": https://machinelearning.apple.com/research/fast-vision-language-models
- Apple, Foundation Models adapter training — LoRA toolkit, version lock, entitlement, per-version retraining: https://developer.apple.com/apple-intelligence/foundation-models-adapter/
- Apple, Background Assets / weights distribution (Finding B): WWDC2025 session 325 (https://developer.apple.com/videos/play/wwdc2025/325/), ODR deprecation (https://developer.apple.com/help/app-store-connect/reference/app-uploads/on-demand-resources-size-limits/), Apple-hosted asset packs (https://developer.apple.com/help/app-store-connect/reference/app-uploads/apple-hosted-asset-pack-size-limits), build size limits (https://developer.apple.com/help/app-store-connect/reference/app-uploads/maximum-build-file-sizes/), Core ML model download (https://developer.apple.com/documentation/coreml/downloading-and-compiling-a-model-on-the-user-s-device)

**Secondary / community:**
- Blake Crosley, "Foundation Models Image Input in iOS 27" — iOS 27 gate: https://blakecrosley.com/blog/foundation-models-image-input-ios-27
- byteiota, "Apple Foundation Models WWDC 2026: Multimodal + Python SDK" — iOS 27 gate, device tier (iPhone 15 Pro+): https://byteiota.com/apple-foundation-models-wwdc-2026-multimodal-python-sdk/
- Ivan Magda, "Foundation Models, Year Two: From On-Device API to General LLM Runtime": https://ivanmagda.dev/posts/wwdc26-foundation-models-year-two/
- Liquid AI, "LFM2-VL-3B" — small VLM benchmarks/license: https://www.liquid.ai/blog/lfm2-vl-3b-a-new-efficient-vision-language-for-the-edge
- SmolVLM paper (Apache-2.0): https://arxiv.org/html/2504.05299v1
- Hugging Face, "Vision Language Models 2025": https://huggingface.co/blog/vlms-2025
- Qwen2.5-VL-3B model card: https://huggingface.co/Qwen/Qwen2.5-VL-3B-Instruct
- MLBoy / rockyshikoku, "iPhone on-device LLM: the GPU wins the sprint, the Neural Engine wins the marathon" — thermals/power: https://rockyshikoku.medium.com/iphone-on-device-llm-the-gpu-wins-the-sprint-the-neural-engine-wins-the-marathon-ce34839774a2
- john-rocky/CoreML-LLM — ANE VLM conversion, Qwen3-VL 2B: https://github.com/john-rocky/CoreML-LLM
- Michael Hannecke, "Choosing an On-Device LLM Runtime on Apple Silicon" — llama.cpp GBNF vs MLX, daemon/App Store: https://medium.com/@michael.hannecke/choosing-an-on-device-llm-runtime-on-apple-silicon-a-decision-framework-beyond-benchmarks-2449067b8b67
- ggml-org/llama.cpp (iOS XCFramework, GBNF): https://github.com/ggml-org/llama.cpp
- scouzi1966/AFMTrainer (adapter-training GUI): https://github.com/scouzi1966/AFMTrainer
- Local AI Master, "Best Small Language Models 2026": https://localaimaster.com/blog/small-language-models-guide-2026

---

## Unverified items

1. **The exact multimodal device floor.** Secondary sources say AFM 3 Core Advanced (the multimodal-capable model) runs on "iPhone 15 Pro and above" ([byteiota](https://byteiota.com/apple-foundation-models-wwdc-2026-multimodal-python-sdk/)), but a 20B sparse model that streams from flash may in practice require more RAM than the iPhone 15 Pro's 8 GB and could be limited to iPhone 16/17-class devices. **This is the single most important item to confirm before committing**, because it determines how much of our installed base gets the fixed photo-insight feature. Verify against Apple's per-symbol availability annotations and `SystemLanguageModel` availability reporting on real devices when the iOS 27 SDK is installable.
2. **The iOS 27 minimum in Apple's own words.** The iOS 27 gate for image input is corroborated by two credible secondary sources and is consistent with Apple's WWDC26 framing, but I did not find a direct Apple sentence pinning "image input requires iOS 27." Confirm from the `FoundationModels` API availability annotations in the iOS 27 SDK.
3. **FM image-understanding quality versus small open VLMs.** No public head-to-head benchmark exists; Apple's numbers are internal preference rates only. This is exactly what Stage 0/1 of the validation spike measures on our own fixtures.
4. **"Local open-weights model through the Foundation Models framework."** The claim that iOS 27's framework can run a local open-weights model through "Core AI or MLX" behind Apple's Language Model protocol comes from one secondary source and is described there as possibly landing only by GM ([ivanmagda](https://ivanmagda.dev/posts/wwdc26-foundation-models-year-two/)). Do not plan on it until confirmed.
5. **On-device tok/s figures.** All throughput numbers in this report are runtime-, quantization-, and thermal-dependent and disagree across sources; treat them as directional, not as model constants.
6. **Per-model license terms.** The Gemma, Qwen/Tongyi, and LFM "open" licenses each carry conditions that must be read in full against commercial App Store distribution before any of those models is shipped. Only Apache-2.0 (SmolVLM2, SmolLM2, most Qwen3 text tiers) and MIT (Phi-4-mini) are unambiguously clean.
