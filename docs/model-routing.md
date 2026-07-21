# Model routing (multi-backend AI planning)

_Core-side design. Contract v4, 2026-07-19._

The app routes AI plan generation across model classes and falls back
progressively, with the deterministic template generator as the permanent floor.
This document is the Core reference for that machinery.

Four external providers can be connected with the user's own API key — Claude
(Anthropic), OpenAI, Google Gemini, and xAI Grok. All four ride the SAME
`.cloud` origin, `PlanGenerating` contract, `PlanContextGate`, `DraftValidator`,
and `ModelRouter`; they differ only in wire format, endpoint, pinned model, and
which `CredentialKey` holds the key. External providers connect by API key only;
subscription sign-in is not offered.

## Architecture: contract → router → backends

Everything flows through one frozen protocol, `PlanGenerating`
(`PlanGeneratorContract.swift`). A generator advertises three routing facts and
does the two-phase work:

- `origin: PlanOrigin` — `.template` / `.foundationModel` / `.cloud` / `.manual`.
- `isAvailable: Bool` — can this backend run _right now_ on this device/account?
- `backendID: ModelBackendID?` — which model class (`.onDevice`,
  `.privateCloudCompute`, `.claude`, `.openAI`, `.gemini`, `.grok`), or `nil`
  for the template floor. (Contract v4 additive change; defaulted to `nil` in a
  protocol extension so templates and test doubles compile unchanged.)

`ModelRouter.chain(from:preference:)` is a pure function that turns the full
candidate list plus the user's `ModelBackendPreference` into the ordered list of
generators to try, best-first. The composition root passes candidates in
priority order:

```
[ClaudePlanGenerator, OpenAIPlanGenerator, GeminiPlanGenerator,
 GrokPlanGenerator, PrivateCloudComputePlanGenerator,
 FoundationModelsPlanGenerator, TemplatePlanGenerator]
```

### Priority order

The automatic order is `[claude, openAI, gemini, grok, pcc, onDevice,
template]`. Rationale: a connected external-provider key is the most capable
option a user has explicitly opted into (the four cloud providers sort among
themselves in that fixed order); PCC (when it exists) is a more capable Apple
model than the small on-device one; the on-device model is always-private and
free; templates never fail. Only backends the user has actually connected
survive the availability filter, so in practice the chain is short.

### Router semantics

- **Availability filter.** Only `isAvailable` backend generators survive. The
  template floor is exempt and is never dropped.
- **`.automatic`** keeps the given priority order (filtered by availability).
- **A pinned preference** (`.onDevice` / `.claude` / `.openAI` / `.gemini` /
  `.grok`) floats that backend to the front _when available_, then keeps the
  remaining available backends in priority order — progressive fallback is never
  lost.
- **A pinned-but-unavailable backend** degrades silently to automatic order.
- **Templates always sort last and are never dropped.** If nothing else is
  available, the chain is exactly `[template]`.

`ModelBackendPreference` (`.automatic` / `.onDevice` / `.claude` / `.openAI` /
`.gemini` / `.grok`) persists in plain `UserDefaults` under
`model.backendPreference`, defaulting to `.automatic` — the same idiom as
`AIAssistPreference`. `privateCloudCompute` is deliberately **absent** from the
preference: a user can't pin a backend that doesn't exist.

## How availability is decided, per backend

| Backend | `isAvailable` is true when… |
|---|---|
| `FoundationModelsPlanGenerator` (`.onDevice`) | `SystemLanguageModel.default.availability == .available` (Apple Intelligence enabled on this device). Always false when FoundationModels can't be imported. |
| `PrivateCloudComputePlanGenerator` (`.privateCloudCompute`) | **Always false** today — honest stub (see below). |
| `ClaudePlanGenerator` (`.claude`) | The `CredentialStore` holds a non-empty `anthropicAPIKey`. |
| `OpenAIPlanGenerator` (`.openAI`) | The `CredentialStore` holds a non-empty `openAIAPIKey`. |
| `GeminiPlanGenerator` (`.gemini`) | The `CredentialStore` holds a non-empty `geminiAPIKey`. |
| `GrokPlanGenerator` (`.grok`) | The `CredentialStore` holds a non-empty `grokAPIKey`. |
| `TemplatePlanGenerator` (`nil`) | Always. The deterministic floor. |

## External providers (API-key cloud backends)

Every external provider is described once by `ExternalProvider`, the value the
Settings UI drives off (display name, `backendID`, `credentialKey`, key
placeholder, console hint). `ProviderAccount(provider:)` manages connection
state for any of them; the three OpenAI/Gemini/Grok generators share a
`CloudPlanEngine` (the two-phase orchestration) and differ only in their wire
transport.

| Provider (`ExternalProvider`) | Backend | Pinned model | Wire format | Validation endpoint (`GET`) | Key placeholder |
|---|---|---|---|---|---|
| `.claude` | `.claude` | `claude-sonnet-5` | Anthropic Messages API, forced `tool_use` | `api.anthropic.com/v1/models` (`x-api-key` + `anthropic-version`) | `sk-ant-…` |
| `.openAI` | `.openAI` | `gpt-5.6-terra` | OpenAI Chat Completions, `response_format` strict `json_schema` | `api.openai.com/v1/models` (`Authorization: Bearer`) | `sk-…` |
| `.gemini` | `.gemini` | `gemini-3.5-flash` | Gemini `generateContent`, `responseSchema` | `generativelanguage.googleapis.com/v1beta/models` (`x-goog-api-key`) | `AIza…` |
| `.grok` | `.grok` | `grok-4.5` | OpenAI-compatible Chat Completions (shared core) | `api.x.ai/v1/models` (`Authorization: Bearer`) | `xai-…` |

> **Model pins — review each provider release cycle.** Each generator pins its
> model in one place (`<Generator>.modelID`). The IDs above were current as of
> July 2026; revisit them when a provider ships a new flagship.

## Private Cloud Compute: unlock checklist

`PrivateCloudComputePlanGenerator` is an honest stub — `isAvailable` is always
false and every method throws `.modelUnavailable`. No fake behavior. To enable it
when Apple ships support:

1. Join the paid Apple Developer Program — a personal team cannot sign the
   PCC / server-model entitlement.
2. Add the PCC / server-model entitlement to `project.yml` and adopt the
   FoundationModels server-model SDK surface once Apple makes it public.
3. Replace `isAvailable` with a real capability probe and implement the three
   methods against that SDK. The router already prefers PCC over the on-device
   model, so no routing change is needed.

Its `origin` is `.foundationModel` (a PCC draft _is_ an Apple foundation-model
draft and consumes the Basic AI cap the same way); only its `backendID`
distinguishes it.

## Request / structured-output format, per backend

Every cloud backend runs the same two phases over the shared `PromptBuilder`
prompts (respecting the 4000-char context budget), asks the model for
schema-conforming JSON, parses it into the shared `CloudPlanPayload` /
`CloudAssessmentPayload`, and runs every draft through the **same
`DraftValidator`** the on-device path uses. What differs is only how each API is
asked for structured output and where the JSON lands in the response.

- `assessContext` → one call for a `record_assessment` shape (`isSufficient`,
  `questions[{prompt, placeholder?}]`).
- `estimateComplexity` → a **cheap local heuristic** (the same multi-room /
  structural signal the template engine uses); no API call, on every backend.
- `generatePlan(for:complexity:onProgress:)` → one call for a `record_plan`
  shape (`title`, `complexity`, `milestones[{title, steps[{title, detail?,
  effortMinutes?}]}]`, `materials`, `confidence`), parsed into
  `PlanDraft(origin: .cloud)`. Two progress stages are reported ("Sending your
  idea to <provider>", "Shaping the plan") across the single call.

**Claude** (`ClaudePlanGenerator`, `claude-sonnet-5`) — `POST
/v1/messages` with `x-api-key` + `anthropic-version`, `thinking: {type:
"disabled"}`, and a single **forced tool** (`tool_choice: {type: "tool", name:
…}`) whose `input_schema` mirrors the value type; the `tool_use` block's `input`
is parsed. (Thinking is disabled because forced tool choice is incompatible with
extended thinking.)

**OpenAI / Grok** (`OpenAIPlanGenerator` `gpt-5.6-terra`, `GrokPlanGenerator`
`grok-4.5`) share `OpenAICompatibleTransport` — `POST /v1/chat/completions` with
`Authorization: Bearer`, a system + user message, and `response_format: {type:
"json_schema", json_schema: {name, strict: true, schema}}`. The model returns
the JSON as a **string** in `choices[0].message.content`, which is parsed. With
**strict** schemas the API requires every object to set `additionalProperties:
false` and to list **all** of its properties in `required`; genuinely optional
fields (`detail`, `effortMinutes`, `placeholder`) are therefore modeled as
nullable type unions (`["string", "null"]`) that remain "required", and the
decoder maps a JSON `null` back to `nil`. Only the endpoint, model id, and the
max-tokens field name (`max_completion_tokens` for OpenAI, `max_tokens` for xAI)
differ between the two.

**Gemini** (`GeminiPlanGenerator`, `gemini-3.5-flash`) — `POST
/v1beta/models/<model>:generateContent` with `x-goog-api-key`,
`generationConfig.responseMimeType: "application/json"` plus a `responseSchema`
in Gemini's OpenAPI-style dialect: **no `additionalProperties` key**, and
optional fields use `nullable: true` (and are simply omitted from `required`)
rather than nullable unions. The JSON is the text of
`candidates[0].content.parts[0]`, which is parsed.

Error mapping is identical on every backend: HTTP 401/403 → `.modelUnavailable`;
timeouts / 5xx / parse failures / an unrecognizable envelope →
`.generationFailed(reason)`; `Task` cancellation → `.cancelled`. All networking
runs off-main via `URLSession`; the request timeout is 60s. **API keys and idea
content are never logged.**

`ProviderAccount(provider:)` manages connection state for any provider:
`connect(apiKey:)` validates the key with a cheap `GET /models` before writing it
(a rejected key throws `ProviderConnectionError.invalidKey`; a transport failure
propagates as a `URLError`; either way nothing is written); `maskedKey` renders a
prefix-plus-last-four preview (`sk-ant-…wxyz`); `disconnect()` deletes the key.
Keys live in the Keychain (`KeychainCredentialStore`, `kSecClassGenericPassword`,
service `com.lukesmith.ideaspace.credentials`) behind the `CredentialStoring`
seam, so tests use an in-memory double. The Settings UI distinguishes a transport
problem from a rejected key by type: a thrown `URLError` is "couldn't reach the
provider", a `ProviderConnectionError` is a key/account problem.

### The sparse-context gate stays backend-independent

`PlanContextGate` (the founder-critical fix for bare-title ideas drawing no
clarifying questions) is a pure, model-free guard. It runs in every cloud
backend's `assessContext` (via the shared `CloudPlanEngine`) exactly as it does
on-device: when a context carries nothing beyond a short title, the model's
"sufficient" verdict is overridden and real questions are forced (the model's own
questions when it produced any, otherwise the canned DIY fallback). Switching
backends never changes this behavior.

## Privacy stance

**Only explicit plan generation ever leaves the device.** Assessment and plan
generation via a connected cloud provider send the assembled idea context to that
provider's API using the user's own key. Everything else — coaching, link/image
enrichment, triage-time title/tag suggestions, complexity estimation for the
cloud path — stays on-device by design. Widening what leaves the device is a founder decision
and must be reflected in the Settings privacy copy.

## Entitlements: what `planConsumesAICap` does with `.cloud` today

`EntitlementService.planConsumesAICap(origin:)` **returns `true` for `.cloud`**
today — a cloud-generated draft (from any provider) is treated exactly like an
on-device foundation-model draft: accepting it consumes one unit of the Basic
monthly AI cap. `.template` and `.manual` do not. This is the money-path
invariant (a model-generated draft, from any model backend, costs one cap unit
on acceptance), and it is pinned by `AICapPolicyTests`. The policy keys on
`origin`, so adding new `.cloud` providers changed nothing here.

## Authentication: API key only

External providers connect by API key only; subscription sign-in is not offered.
Each provider's key is validated against its `GET /models` endpoint and stored in
the Keychain behind `CredentialStoring`. Keys are pay-as-you-go and billed by the
provider (see each `ExternalProvider.consoleHint` for where to create one).
