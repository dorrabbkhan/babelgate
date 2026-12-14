# Decisions & deviations log

One entry per decision or per task that deviated from the plan or spec. Newest at the bottom.

> Renamed llm-proxy → babelgate in v1.1; older entries keep the old name.

## 2026-10-26: roadmap brainstorm

- Audience order: individuals and self-hosting developers (Phases 1–2), then teams (Phase 3), then an
  optional hosted control plane (Phase 4). adnymics is not a pilot or target.
- Flawless experiences: Claude Code on anything; any OpenAI-format app on any backend; one endpoint for
  many providers.
- Roadmap shape: hook first (v1.1 streaming + tools + launch), then gateway (v1.2), then visibility
  (v1.3). Gateway-first and translation-first were rejected (spec §5).
- Licence: Apache-2.0 core with a CLA; team governance in a separate private commercial package on a
  public plugin API; paid tier gated on 3 committed teams.
- Repo visibility: the core stays public (already is); the team package and any hosted control plane are
  private. Announcement waits for v1.1.
- Capacity: part-time, agent-driven; S/M/L sizes as in NeoPhylo.
- Found during exploration, to fix in v1.0.1: the Ollama adapter omits `stream` when the client does, so
  Ollama streams NDJSON while `http-client` expects JSON. Not yet confirmed against a live Ollama.

## 2026-10-26: agent and conductor setup

- Mirrors NeoPhylo: AGENTS.md (agent rules), CLAUDE.md (conductor), CONDUCTOR-SETUP.md,
  `.devin/skills/llm-proxy-{task,review}`, `.claude/commands/{conduct,run-plan,inbox}`,
  `.claude/settings.json`, `scripts/conductor/`, `scripts/llm-proxy-loop.sh`, `docs/conductor/`.
- Adapted to this repo: the oracle is `tests/fixtures/` + `tests/contracts/__snapshots__/`, guarded by
  `scripts/ci/fixture-guard.sh`; added rules on adapter independence, canonical/schema lockstep, no
  network in `npm test`, and never logging prompts or keys. Branches are `v<version>/task-<N>-<name>`.
- `scripts/check.sh` added (quick: fixture guard + typecheck + `vitest --changed`; full: guard,
  typecheck, all tests, build). `npm run typecheck` added to package.json.
- Plan mapping in the skills is by filename pattern (`llm-proxy-<version>-plan`), so new plans need no
  skill edits.
- The conductor's permissions additionally deny `npm publish`, `docker push` and `npm run test:live`
  (spends paid API credit).
- No CI exists until v1.0.1; until then the conductor's "wait for green" falls back to the local
  `./scripts/check.sh`.

## v1.0.1 Task 1: live smoke suite — E1 and E10 confirmed live

- `npm run test:live` run 2026-10-27 against a real Ollama (`ollama version is 0.40.11`,
  `qwen3:0.6b` pulled). The run reached Ollama at `localhost:11434` through the host HTTP proxy
  (`NODE_USE_ENV_PROXY=1`, `no_proxy` cleared) because the agent sandbox cannot bind to host
  localhost directly — no code or config changes for that, it's an artefact of the dev environment.
- Result: 8 tests, **4 failed (chat round trips), 4 passed (model lists)** — the expected pre-fix
  state.
- **E1 confirmed:** `openai`/`anthropic`/`ollama` source → `ollama` chat each failed
  `500 TRANSFORM_ERROR` "Cannot read properties of null (reading 'message')": the adapter omits
  `stream`, Ollama replies with NDJSON, `res.json()` yields `null`, `toCanonicalResponse` crashes.
- **E10 confirmed:** `gemini` source → `ollama` chat failed `502` with upstream
  `404 model 'gemini-pro' not found`: the path's model is ignored and the adapter hard-codes
  `gemini-pro`.
- Model lists pass in every source dialect and `LIVE_OLLAMA_MODEL` (`qwen3:0.6b`) is among the ids.
- Resolved ambiguities (not in the plan): cheap default live models for opt-in paid targets
  (`gpt-4o-mini`, `gemini-2.0-flash`, `claude-3-5-haiku-latest`); OpenAI live requests use
  `max_tokens: 16` (still accepted by gpt-4o-mini and by more OpenAI-compatible gateways than
  `max_completion_tokens`); `useTarget` keeps a pre-set `<TARGET>_API_BASE_URL` so a gateway
  endpoint can be injected via env.

## v1.0.1 Task 2: Ollama `stream: false`, strict 2xx JSON, Gemini model from path

- Live run (`npm run test:live`, 2026-10-27, Ollama 0.40.11, `qwen3:0.6b`, via the host HTTP proxy with
  `NODE_USE_ENV_PROXY=1` and `no_proxy` cleared — same sandbox constraint as Task 1, no code changes for
  it): **8/8 pass** — all four source-format chat round trips and all four model lists against `ollama`.
- **Files outside the Files block:**
  - `src/transformers/adapters/index.test.ts` (new): the task's Files block named no home for the
    `PROVIDER_ROUTES`/`modelFromPath` tests or the per-adapter "request without stream sends no streaming
    flag" tests (openai/anthropic/gemini), so they live beside the code they cover.
  - `tests/live/chat.live.test.ts`: live-run finding the suite exists to catch — `qwen3:0.6b` is a
    thinking model; its `thinking` output consumed the whole 16-token budget (`num_predict`), leaving
    `message.content` empty for the openai/anthropic sources (verified directly: `num_predict` 16/64/128
    → `content: ""`, `done_reason: length`; 256 → `"Yes"`). The suite now passes `max_tokens: 512` via
    `chatCall`'s `extra` **only for `target === 'ollama'`** (free, local). The spec §3.5 `max_tokens ≤ 16`
    cap is scoped to paid-provider calls and is unchanged for paid targets.
- Deviations and notes:
  - `ollama.toCanonicalRequest` now maps `stream: false` → absent (only `stream === true` survives).
    Required for the contract round-trip idempotency check once `fromCanonicalRequest` emits
    `stream: false` by default; canonical treats absent and `false` identically (§3.2 checks `=== true`).
  - `http-client.requestJson` rethrows its own `UpstreamError`s inside the attempt loop so the new
    non-JSON-2xx error (and the retries-exhausted 429/503 error) propagates instead of being rewrapped as
    `Upstream unreachable`; this preserves the message and `upstreamStatus`.
  - `UpstreamResponse` gained `contentType` per Interfaces → Produces.
  - Wire-format evidence: Ollama `/api/chat` defaults `stream` to `true`
    (ollama.com api docs, confirmed live in Task 1's NDJSON failures); Gemini selects streaming by
    endpoint (`:streamGenerateContent`), not a body field.
  - `bodyPreview` on the non-JSON-2xx `UpstreamError` is attached only outside production because
    error-handler logs `err.context` in all environments; whether a non-production preview should
    exist at all is left to the owner (spec §3.1 vs Global Constraints privacy).

## v1.0.1 Task 3: CanonicalError and adapter error functions, with fixtures

- Doc sources for the provider error shapes (spec §3.3 table verified against each), read 2026-10-27:
  - OpenAI: https://developers.openai.com/api/docs/guides/error-codes and
    https://developers.openai.com/api/docs/guides/rate-limits (type/code values), plus
    https://github.com/openai/openai-openapi/blob/master/openapi.yaml (ErrorResponse schema and the
    verbatim `InferenceRateLimited`/`InferenceServiceUnavailable`/404 examples used in the parse fixtures).
  - Anthropic: https://platform.claude.com/docs/en/api/errors (shape, type table, verbatim not_found
    example) and https://platform.claude.com/docs/en/api/rate-limits (verbatim rate_limit example); the
    `model: <id>` not_found message is documented in
    https://github.com/anthropics/skills/blob/main/skills/claude-api/shared/error-codes.md.
  - Gemini: https://ai.google.dev/gemini-api/docs/generate-content/api-errors (gRPC error format,
    status table, verbatim 400 INVALID_ARGUMENT body); the real 429 RESOURCE_EXHAUSTED and 404
    NOT_FOUND bodies are corroborated in Google's own SDK repo googleapis/python-genai issues #1427
    and #2087.
  - Ollama: https://docs.ollama.com/api/errors (shape `{"error": string}` + status semantics,
    verbatim 500 bodies) and https://github.com/ollama/ollama/blob/main/docs/openapi.yaml
    (ErrorResponse schema, verbatim 413 example); the 404 `model '<name>' not found` message format is
    verified in Ollama's own source (server/routes.go).
- Kind → provider type choices where spec §3.3's table names the provider's type vocabulary but not
  the kind (recorded per the standing rule; named mappings unchanged):
  - OpenAI: request_too_large → `invalid_request_error` (OpenAI has no 413-specific documented type);
    unsupported → `invalid_request_error` (client-side capability problem, like real
    `unsupported_parameter` errors); upstream → `api_error`; unavailable → `service_unavailable_error`
    (documented for 503/`server_is_overloaded`); timeout → `api_error`; internal → `api_error`.
  - Gemini: upstream → `INTERNAL` (UNAVAILABLE is reserved for the `unavailable` kind; 502 is a
    server-error class, matching gRPC `INTERNAL` for unexpected server failures).
- Parse-fixture provenance notes: OpenAI docs publish the error schema and per-status type/code/
  message fields rather than complete JSON bodies for most errors; the verbatim spec examples
  (slow_down, server_is_overloaded, project_not_found) plus the community-documented real
  `model_not_found` body were used. For Ollama, docs give the verbatim 500/413 bodies and document
  404/429 semantics; the 429 message in the fixture follows the documented description.
- `toCanonicalError` returns `status` = the canonical status for the derived kind (e.g. upstream 529
  → kind `unavailable`, status 503), matching §3.3's status mapping; Task 4's `toClientError` applies
  the remaining upstream→client policy on top. Messages pass through from the provider body shape and
  the fallback is `Upstream <provider> returned <status>`; `toCanonicalError` never throws.
- `canonical.types.ts` and `canonical.schema.ts` changed together in this commit (CanonicalErrorKind,
  CanonicalError, ProviderAdapter.to/fromCanonicalError, canonicalErrorSchema) as required.
- Note: `openai.adapter.ts` already exceeded the ~400-line file guideline on main (440 lines) before
  this task; the error functions were added to it per the task's Files block rather than split out —
  a split is a good candidate for a follow-up cleanup.
- Owner-approved fixes from the PR #3 review (owner decision 2026-10-27):
  - Anthropic `timeout` kind renders as `timeout_error` (Anthropic's documented 504 type), departing
    from the spec §3.3 table which grouped it under `api_error`; §3.3's provider table was updated in
    the same commit.
  - Gemini `API_KEY_INVALID` in `error.details[]` (`google.rpc.ErrorInfo`) maps to kind
    `authentication` (status 401). Reason: Gemini rejects a bad key with 400, so without this Task 4's
    mapping would tell the client its own key is invalid (D1). Task 4's `toClientError` must map from
    the target adapter's canonical kind, not only the raw status.
  - `docs/superpowers/specs/2026-10-26-llm-proxy-v1.0.1-design.md` (§3.3 provider table) is outside
    the task's Files block; edited here to record the owner decision.

## v1.0.1 Task 4: Error wiring — source middleware, dialect rendering, upstream mapping

- Resolves the open `bodyPreview` question from Task 2 (owner decision 2026-10-27, PR #2):
  `bodyPreview` stays in `err.context` outside production and is carried into the non-production
  response `details` on provider paths (`{ ...dialectBody, details: { bodyPreview } }`), and is
  never written to any log line — the error handler no longer logs `err.context` for
  `UpstreamError` at all. `upstreamBody` is likewise kept as a field (for the §3.3 warn-line
  summary) but removed from `context`, so it can no longer reach `details` or a log line.
- `toClientError` decides the credentials case from the target adapter's canonical kind
  (`authentication`/`permission` → 502 credentials message), not the raw upstream status — per the
  owner decision on PR #3 (option 3b), so a Gemini 400 + `API_KEY_INVALID` reply becomes
  `Upstream gemini rejected the proxy's credentials (400)` with no Gemini-specific branch.
- Upstream 5xx other than 503/529 → client 502 `upstream`, per the spec §3.3 table — this
  intentionally overrides `kindFromStatus(500) → internal` for the upstream path: a 500 from the
  provider is an upstream condition, not a proxy bug.
- Log suppression for auth failures covers statuses other than 401/403: the warn line carries no
  upstream message whenever the client error is `upstream` kind on a sub-500 status, which only
  arises from the credentials rule (e.g. Gemini's 400 `API_KEY_INVALID`). This satisfies the
  owner requirement that the API_KEY_INVALID upstream message reach neither client body nor logs.
- `Retry-After` is passed through whenever the upstream sent it (the table only names 429, but
  the passthrough is applied for any status — it is equally meaningful on 503).
- `proxy.service` only applies `toClientError` to `UpstreamError`s carrying an `upstreamStatus`
  ≥ 400. The non-JSON-2xx error carries upstreamStatus 200 and keeps its own message; timeouts and
  transport failures carry no upstreamStatus and keep their unchanged 504/502 rendering.
- `/v1beta/models/:generateContent` (empty model from `modelFromPath`) now returns a clean
  `invalid_request` 400 before any upstream call — the optional item from the PR #2 review.
  `modelFromPath` returning `undefined` (no `:` in the path, e.g. bare `POST /v1beta/models`) keeps
  the existing fallback to `parsed.data.model`.
- `resolveSource` reads `req.path` (set from the URL, before the body parser) and never throws —
  a broken config leaves `sourceApi` unset and errors keep the generic shape.
- The "Unhandled error" log line no longer serializes `err` wholesale: body-parser errors carry
  the raw request body on `err.body` and echo a fragment of it in `err.message` (prompt text).
  Non-ProxyError errors now log whitelisted fields only (`errType`, message, stack), and
  `entity.*` errors log only `body-parser error: <type>` — pinned by the "malformed request body
  is not echoed into the log" test.
- Test notes: `tests/integration/errors.test.ts` sets `UPSTREAM_RETRIES=0` so 429/503 take the
  last-attempt path immediately without backoff sleeps (retry behaviour itself is covered in
  http-client.test.ts). Log capture spies on the real pino logger methods and serializes the call
  arguments with a circular-safe stringify — pino's own serialization decides nothing here beyond
  the argument object, and the pretty transport runs in a worker thread whose fd writes cannot be
  intercepted in-process.
- Files outside the Files block: `src/middleware/request-logger.ts` (+ test) — pre-existing leak
  since v1.0: pino-http's default serializers logged client credential headers and `?key=` URLs;
  fixed here per owner decision 2026-10-27 (PR #4, option a).

## v1.0.1 follow-up: live default model `qwen2.5:0.5b`

- Owner decision 2026-10-27 (PR #5 comment, "option 2"): the live suite's default Ollama model
  changes from `qwen3:0.6b` (D5) to `qwen2.5:0.5b`, a small non-thinking model. `qwen3:0.6b` stays
  available opt-in via `LIVE_OLLAMA_MODEL`.
- Reason: `qwen3:0.6b` is a thinking model; it sometimes spends the whole token budget on
  `thinking`, leaving `content` empty and making the `'openai' → 'ollama' chat round trip` live
  test intermittently red — confirmed in the PR #5 review (1 failure in 3 runs). Task 2's
  `max_tokens: 512` for Ollama targets only reduced, not eliminated, the flake.
- Change surface: `tests/live/live.helpers.ts` default; the same default named in the v1.0.1 spec
  (§1.3, §3.5, §3.7, D5 row) and plan (header, Task 1 interfaces, Tasks 7 and 9) so later tasks
  pull the new model.
- Follow-up for v1.1: the proxy currently drops the `thinking` field from Ollama responses;
  surfacing it (e.g. as reasoning content) is a v1.1 item, not fixed here.

## v1.0.1 Task 5: Streaming refusal and unsupported Gemini methods

- `isSupportedPath` returns `true` for a path that doesn't parse to `<m>:<method>` (no `:` in the
  tail, e.g. bare `POST /v1beta/models`). The spec's refusal rule is scoped to the `<m>:<method>`
  form, and `modelFromPath` already falls back to the body model for such paths — refusing them
  would be a behaviour change the spec doesn't name.
- Ollama-source requests without `stream` stay non-streaming (Task 2's absent → `stream: false`
  mapping is untouched). `stream: false` is accepted from every source; only an explicit `true`
  or the Gemini `:streamGenerateContent` endpoint triggers the 501.
- Files outside the Files block:
  - `src/transformers/adapters/anthropic.adapter.ts` (+ `anthropic.adapter.test.ts`) — required:
    the Anthropic adapter dropped the incoming `stream` field, so `canonical.stream` could never
    be `true` for an Anthropic client and the task's
    `"anthropic stream:true → 501"` test could not pass. Added the same `stream === true`
    passthrough the Ollama adapter uses (absent/false identical in canonical).
  - `src/utils/errors.test.ts` — unit test for the new `NotSupportedError` (501, kind
    `unsupported`).
  - `src/transformers/adapters/index.test.ts` — unit tests for the new `isStreamPath` /
    `isSupportedPath` route functions.

## v1.0.1 Task 7: CI workflows — Ollama model cache outside the workspace

- Deviations from the plan's literal Step 2 (`.github/workflows/live.yml`):
  - The model cache lives at `/home/runner/.ollama-models` (the ubuntu-latest runner's home)
    bind-mounted into the `ollama/ollama` service as `/root/.ollama` — not `~/.ollama` and not
    inside `github.workspace`. Inside the workspace, `actions/checkout` could clean or replace
    the directory the running service is bound to. The `actions/cache` `path:` is the same
    literal path. Docker creates the host dir as root when the service starts, so a
    `sudo mkdir -p` + `sudo chown -R "$USER"` step runs before the cache step (the restore runs
    as `runner`), and an `if: always()` step at the end re-chowns so the post-job cache save
    can read the root-owned files the pull wrote. Restoring after service start is safe:
    Ollama reads model files at request time from the same bind-mounted directory.
  - Added a "Wait for Ollama" readiness step (60 s timeout, `curl /api/tags` every 2 s) before
    `docker exec ... ollama pull`; the service needs a moment to start listening.
  - `gh workflow run live.yml --ref <branch>` returned 404 before merge: GitHub only dispatches
    workflows that exist on the default branch, so the owner triggers the first live run after
    this PR merges.

## v1.0.1 Task 8: Licence, CLA and contributor docs

- `contributor-assistant/github-action` pinned to `v2.6.1`, the latest release.
  The upstream repository was archived on 2026-03-23 (read-only; releases remain
  functional) — noted for the owner alongside decision D2.
- `cla-signatures` branch must pre-exist: the action stores signatures through
  `repos.createOrUpdateFileContents`, and an empirical probe against the API
  confirmed that endpoint returns 404 `Branch <name> not found` when the branch
  is missing (it cannot create branches). Creating the branch is listed as an
  owner action in the PR — per the action's README, the branch must exist but
  must NOT contain `signatures/cla.json` (the action creates the file itself).
- The `pull_request_target` workflow has no `actions/checkout` step and sets
  explicit minimal permissions; only `secrets.GITHUB_TOKEN` is used.
- Inside the moved "Adding a provider" section in CONTRIBUTING.md, the
  `ProviderAdapter` method list was extended with `toCanonicalError` /
  `fromCanonicalError` (added in Task 3) so the moved text matches the current
  interface. The section is otherwise verbatim from README.md.
- Files outside the Files block:
  - `README.md` — replaced the "Adding a provider" section with a link to
    `CONTRIBUTING.md#adding-a-provider`, as the task requires the section to
    move. No other README changes (Task 9 owns the rest).
- Owner decisions on PR #9 (2026-10-27):
  - The CLA legal text is approved by the owner; the `# DRAFT — requires owner
    review` marker was removed, so `CLA.md` is final.
  - The owner email (`dorrabbk@gmail.com`) stays in `CLA.md` as the Project
    Owner contact.
  - `contributor-assistant/github-action` is pinned by commit SHA
    (`ca4a40a7d1004f18d9960b404b97e5f30a505a08`, tag `v2.6.1`) because the
    upstream repository was archived on 2026-03-23.
  - The `cla-signatures` branch was created from main `fc0be60` on the owner's
    request (the action requires the branch to pre-exist).

## v1.0.1 Task 9: README, CHANGELOG, version 1.0.1, roadmap status

- Files outside the Files block: `package-lock.json` was **regenerated**
  (`npm install --package-lock-only --ignore-scripts`), going beyond the
  Files block's "version field only" — the lockfile on main was stale
  against `package.json` (root still `ISC`, provider SDKs under
  `dependencies`, lingering `@types/uuid`/`yaml` entries, no `engines`).
  The regeneration only moved `dev` flags, removed those stale entries
  and synced root license/engines/version — **no resolved version
  of any package changed** (verified in the diff). `npm ci` afterwards
  installs cleanly (295 packages).
- README quick-start verified verbatim 2026-10-27 against a real Ollama
  (`qwen2.5:0.5b` already pulled): OpenAI-format curl without `stream` →
  200 `chat.completion`. Run through the host HTTP proxy
  (`NODE_USE_ENV_PROXY=1`, `no_proxy` cleared) because the agent sandbox
  cannot reach host localhost directly — same constraint as Tasks 1–2,
  no code or doc changes for it; request/response pasted in the PR.
- README claims checked against the code, not copied from the plan: the
  error mapping table comes from `src/services/upstream-errors.ts`, the
  four auth styles from `src/middleware/require-api-key.ts`, the live
  env vars from `tests/live/live.helpers.ts`, and the test count is now
  "~700" (709 on main) — the roadmap status line's "315 tests" was
  updated inside that line as part of the v1.0.1 status change.
- CHANGELOG `[1.0.1]` links to the releases/tag URL
  (`.../releases/tag/v1.0.1`) — no prior tag exists to compare from; the
  owner creates the tag after merge and adjusts the `2026-10-27` header
  date if the merge is later.
- Owner decision (2026-10-27, PR #5) applied to docs: an Ollama-format
  request that omits `stream` is answered non-streaming — stated in
  README's Known limitations and CHANGELOG's Changed, with "send
  `"stream": false` explicitly" and the 501-until-v1.1 note.
- Fix round 1 (PR #10 review): `CONTRIBUTING.md` edited to remove the
  stale "still in owner review" CLA wording — outside this task's Files
  block, recorded here.

## v1.0.1 summary — deviations recorded across the version

One line each; details in the task entries above. Task PRs: 1→#1, 2→#2,
3→#3, 4→#4, 5→#5, 6→#6, follow-up→#7, 7→#8, 8→#9, 9→this PR.

- Task 1 (PR #1): chose cheap default live models for opt-in paid targets
  (`gpt-4o-mini`, `gemini-2.0-flash`, `claude-3-5-haiku-latest`), OpenAI
  live `max_tokens: 16`, `useTarget` keeps a pre-set `<TARGET>_API_BASE_URL`.
- Task 2 (PR #2): files outside the Files block (`adapters/index.test.ts`,
  `chat.live.test.ts` Ollama `max_tokens: 512`); Ollama adapter maps
  `stream: false` → absent for contract idempotency; `http-client`
  rethrows its own `UpstreamError`s; `bodyPreview` kept non-production
  only (left for the owner, resolved in Task 4).
- Task 3 (PR #3): kind→provider-type picks where §3.3 didn't name the kind
  (OpenAI `invalid_request_error`/`api_error`/`service_unavailable_error`,
  Gemini `INTERNAL`); owner-approved changes: Anthropic `timeout_error`,
  Gemini `API_KEY_INVALID` → `authentication`, spec §3.3 table edited in
  the same commit; `openai.adapter.ts` already over ~400 lines.
- Task 4 (PR #4): `upstreamBody` removed from `err.context`;
  `bodyPreview` deliberately stays in `err.context` outside production
  and is surfaced in non-production `details`, but is never logged
  (owner decision, PR #2); `toClientError` keys on the parsed kind, not raw status; all
  upstream 5xx except 503/529 → 502; `Retry-After` passes through on any
  status; `resolveSource` never throws; unhandled-error log whitelists
  fields; `request-logger` credential redaction (outside the Files block).
- Task 5 (PR #5): `isSupportedPath` returns true for unparseable paths;
  Anthropic adapter gained `stream === true` passthrough. Files outside
  the Files block: `src/transformers/adapters/anthropic.adapter.ts` plus
  three modified test files (`anthropic.adapter.test.ts`,
  `src/utils/errors.test.ts`, `src/transformers/adapters/index.test.ts`).
- Task 6 (PR #6): no deviations recorded.
- Follow-up (PR #7): live default Ollama model `qwen3:0.6b` →
  `qwen2.5:0.5b` per owner decision (thinking flake); spec and plan
  updated to match; Ollama `thinking` drop noted as a v1.1 follow-up.
- Task 7 (PR #8): live.yml model cache moved to `/home/runner/.ollama-models`
  bind-mounted into the service (workspace caching was unsafe); added a
  wait-for-Ollama step; first live run is owner-triggered after merge
  because `workflow_dispatch` only exists on the default branch.
- Task 8 (PR #9): CLA action pinned by SHA `v2.6.1` (upstream repo
  archived); `cla-signatures` branch must pre-exist (owner created it);
  CONTRIBUTING's adapter method list extended with the Task 3 error
  functions; README's "Adding a provider" replaced by a link (outside
  the Files block); CLA text owner-approved and finalized.
- Task 9 (this PR): `package-lock.json` regenerated beyond "version field
  only" (see this task's entry); roadmap status line's stale "315 tests"
  corrected to ~700 inside the line; CHANGELOG links to the tag URL
  (no prior tag to compare from).

## v1.1 Task 1: rename to babelgate

- `fromCanonicalModelList`'s `owned_by` fallback is now `"babelgate"` (was
  `"llm-proxy"`) — a client-visible wire change on the OpenAI model list.
- Agent tooling deliberately keeps the llm-proxy name for v1.1 (plan Task 1
  exclusion list): `.devin/skills/**`, `.claude/**`, `scripts/llm-proxy-loop.sh`,
  `scripts/conductor/**`, `CLAUDE.md`, `AGENTS.md`, `CONDUCTOR-SETUP.md`, and
  past specs/plans/decisions.
- Files outside the Files block: `CHANGELOG.md` (release/compare URLs moved to
  the new repo name — required by the task's `git grep llm-proxy` check);
  `src/transformers/adapters/openai.adapter.test.ts` (the new `owned_by` test,
  per Step 1).
- `docs/roadmap.md`'s link to the roadmap design spec was reworded to a
  date-based pointer: the spec file keeps its `llm-proxy` name (past spec files
  are excluded from the rename), so the literal filename could not stay without
  failing the task's grep check.

## v1.1 Task 2: canonical stream events and stream utilities

- Canonical changes (spec §3.1), all mirrored in `canonical.schema.ts`:
  `CanonicalStreamEvent` replaces `CanonicalStreamChunk`/`CanonicalDelta`
  (both had no users; `canonicalStreamChunkSchema` removed with them);
  `CanonicalRequest.toolChoice`, `CanonicalConfig.contextWindow`,
  `CanonicalMessage.isError`; `StreamDecoder`, `StreamEncoder`,
  `StreamEncoderContext`, `IdGenerator`; `ProviderAdapter` gains
  `createStreamDecoder`/`createStreamEncoder` and `toCanonicalResponse`
  gains an optional `ids?: IdGenerator` (existing two-arg implementations
  still satisfy the interface).
- `createStreamDecoder` takes `ids?: IdGenerator` per the plan's Interfaces
  block; spec §3.1's sketch omits it — the plan is authoritative.
- All four adapters stub `createStreamDecoder`/`createStreamEncoder` with
  `NotSupportedError` and the existing 501 message, so `proxy.service`'s
  stream branch (Task 4) keeps returning 501 until Tasks 4–7 land.
- `createSseParser` drops an event with no `data:` field (bare `event:` /
  comment-only blocks) and dispatches a still-buffered event at `end()`;
  `createLineSplitter`/`takeLines` key on "\n" and strip a trailing "\r",
  which also covers `\r\n` split across chunks.
- `parseToolArguments` treats a whitespace-only string like `""` (→ `{}`,
  valid); valid JSON that isn't an object (arrays, scalars) gets the
  `_invalid_arguments` wrapper.
- `reassembleStream` enforces the spec §3.1 rules strictly (sequential
  `tool_call_start` indexes from 0, deltas/ends only on open calls, usage at
  most once, nothing after `message_end`/`error`); violations raise
  `TransformError`, an `error` event raises a `ProxyError` carrying the
  event's status and kind as its code.
- `createIdGenerator` uses a random base64url suffix (`call_<12 chars>`);
  `sequentialIds` stays `call_0`, `call_1`, … for deterministic tests.
- `createUtf8Decoder` flushes on an empty `Uint8Array` (a truncated trailing
  character becomes U+FFFD); decoders call it from `end()`.

## v1.1 Task 3: stream fixture corpus

- `tests/fixtures/streams/` holds raw provider stream bytes plus a `<case>.json`
  (`source`, `date`, `model`, `expectedEvents`, `nonStreaming`) per case.
  `tests/contracts/stream-fixtures.test.ts` validates them; decoding the bytes is
  exercised by the decoder tasks (4–7).
- Sources: Ollama cases recorded live (`npm run record:streams`,
  ollama 0.40.11, `qwen2.5:0.5b`); Anthropic cases verbatim from
  docs.claude.com streaming examples; OpenAI `text` verbatim from the
  API-reference streaming example and `tool_call` from the recorded
  gpt-4o stream in `openai/openai-go`'s `streamaccumulator_test.go`;
  Gemini cases from recorded `streamGenerateContent?alt=sse` exchanges in
  `google/adk-go` httprr traces and a `googleapis/js-genai` test recording
  (Google-published captures — real provider bytes, per spec §4.1's
  "documented examples verbatim, or owner-recorded" fallback).
- Omissions (no documented/recorded provider bytes found; wire-format claims
  without evidence are not allowed):
  - `openai`: `parallel_tool_calls`, `after_tool_result`, `max_tokens`,
    `error` — current docs only show Responses-API streaming for tool calls;
    needs owner-recorded fixtures.
  - `anthropic`: `parallel_tool_calls`, `after_tool_result`, `max_tokens` —
    the streaming docs publish text, tool_use and error examples only.
  - `gemini`: `max_tokens`, `error` — no recorded MAX_TOKENS or in-stream
    `{"error":…}` exchange found in Google's published captures.
  - `ollama`: `error` — per https://docs.ollama.com/api/errors a mid-stream
    error is an NDJSON `{"error":"…"}` line after normal chunks, with the
    HTTP status left at 200; a decoder never sees a 404. The first
    recording was a pre-stream 404 `application/json` body — the
    non-streaming JSON-error path (plan Review Focus #4), not decoder
    input — so the case was removed. Needs an owner recording of a real
    mid-stream error.
- Edits to captured bytes, disclosed: the OpenAI `tool_call` capture drops the
  second synthetic `choices:[]` usage chunk the SDK authors added for a
  token-details accumulator test (real streams emit exactly one). The OpenAI
  `text` doc example's literal `: Intermediate chat completion chunks
  omitted.` comment line is kept verbatim (it also exercises comment
  handling); no chunks were invented. The Gemini `tool_call` `.sse` is
  re-serialized `data:` framing around the recording's verbatim JSON payload.
- Conventions the decoder tasks must follow (resolved ambiguities, spec §3.1
  rules leave these open):
  - Generated IDs come from `sequentialIds()` in emission order: when the wire
    has no message ID (Ollama), `message_start.id` draws `call_0` first; tool
    call IDs use the wire `id` when present (OpenAI `call_…`, Anthropic
    `toolu_…`, Ollama `call_…`) and draw `call_0`, `call_1`, … when absent
    (Gemini; the wire `responseId` is used for `message_start.id` there).
  - Empty `content`/argument strings produce no `text_delta`/`tool_call_delta`
    event (e.g. OpenAI's opening `{"role":"assistant","content":""}` chunk).
  - Gemini and Ollama send tool arguments as objects on the wire:
    `argumentsDelta` is `JSON.stringify` of the wire `args`/`arguments`
    object (key order preserved), and `stream-fixtures.test.ts` checks the
    concatenated deltas against the wire bytes.
  - `anthropic/error`'s event list is error-only (no `message_start`):
    the documented example (docs.claude.com 'Error events') shows only the
    error event itself, so decoders emit it as-is.
  - `usage` is emitted once, before `message_end`: Anthropic merges
    `message_start.usage.input_tokens` with `message_delta`'s cumulative
    `output_tokens`; Gemini takes the last chunk's cumulative `usageMetadata`;
    OpenAI takes the single `choices:[]` usage chunk; Ollama the `done:true`
    line's `prompt_eval_count`/`eval_count`.
  - `message_end.finishReason` is canonical: Anthropic `tool_use`, OpenAI
    `tool_calls`, and a Gemini/Ollama stream ending in tool calls all become
    `tool_call`; Ollama `done_reason:"length"` becomes `length`.
- `nonStreaming` twins are embedded only where the current adapters produce an
  equal canonical response on `message`/`finishReason`/`usage`
  (ollama `text` and `after_tool_result` — recorded with `temperature:0`, and
  gemini `text` where the single chunk is itself a complete
  `GenerateContentResponse`). They are `null` for tool cases (tool mapping
  lands in Tasks 8–10) and for ollama `max_tokens` (the non-stream adapter maps
  `done` to `"stop"` and ignores `done_reason:"length"` — follow-up).
- Files outside the Files block: none (the `<case>.nonstreaming.json` twins
  are inside the created `tests/fixtures/streams/` tree, which the Files block
  covers as `<case>.{sse|ndjson}` plus `<case>.json`; the extra twin files are
  recorded provenance for the embedded `nonStreaming` bodies).

## v1.1 Task 3b: recorded stream fixtures

- Owner-requested follow-up to Task 3: record the missing cases live instead of
  relying on published captures. `scripts/record-streams.ts` now supports all
  four providers (gated on `OPENAI_API_KEY`/`ANTHROPIC_API_KEY`/`GEMINI_API_KEY`;
  base URLs from `<PROVIDER>_API_BASE_URL`, public defaults otherwise; model
  overrides `RECORD_OPENAI_MODEL`/`RECORD_ANTHROPIC_MODEL`/`RECORD_GEMINI_MODEL`/
  `RECORD_OLLAMA_MODEL`). `RECORD_PROVIDERS` and `RECORD_CASES` filter the run;
  existing files are never overwritten unless `RECORD_OVERWRITE=1`.
- `expectedEvents` are generated programmatically from the recorded bytes by
  `scripts/stream-fixture-decode.ts` (verified: it reproduces every existing
  fixture's expectedEvents exactly). Anything the Task 3 conventions don't
  cover throws and prints `STOP:` instead of guessing.
- Recorded this run (2026-10-27):
  - `ollama/error` — qwen2.5:0.5b, ollama 0.40.11. A real mid-stream error:
    HTTP 200, normal NDJSON chunks, then `{"error":"an error was encountered
    while running the model: unexpected EOF"}` (docs.ollama.com/api/errors
    shape). Trigger: the llama runner was stopped mid-generation
    (`OLLAMA_MIDSTREAM_KILL`, default `docker exec ollama pkill -f
    llama-server`). The wire carries no status/code; the canonical error is
    `internal`/`500` — the same failure returned pre-stream would be an HTTP
    500, so `kindFromStatus(500)` applies.
  - `gemini/max_tokens` — gemini-3.5-flash-lite (`RECORD_GEMINI_MODEL`;
    the script default `gemini-2.5-flash` now returns 404 "no longer
    available to new users" on this API key). `finishReason: MAX_TOKENS`
    mid-stream → canonical `length`. The `nonStreaming` twin matched on
    message/finishReason/usage and is embedded.
- Still omitted (recorded evidence impossible this run):
  - `openai`: `parallel_tool_calls`, `after_tool_result`, `max_tokens`,
    `error` — the key is set but the account has no credit: every case got a
    pre-stream HTTP 429 (`credit_balance_exhausted`), which is the normal
    JSON-error path, not a stream fixture.
  - `anthropic`: `parallel_tool_calls`, `after_tool_result`, `max_tokens` —
    same: pre-stream HTTP 400 (credit balance too low).
  - `gemini/error`, `openai/error` — no deterministic way to make either
    provider send an in-stream `{"error":…}` on a 2xx stream is known; every
    error trigger probed (invalid tool configs, unsupported modalities,
    exhausted quota) returned a pre-stream non-2xx. The script defines no
    `error` case for them; fabricating or splicing bytes is not allowed.
- Provenance note: `message_start`/`tool_call_start` keep the provider's
  response-object IDs verbatim (`chatcmpl-…`, `msg_…`, `responseId`), as the
  existing fixtures do. Only response bodies are recorded — no request
  headers, API keys, org IDs or `request_id`/`x-request-id` values enter the
  files.
- Files outside the Files block: `scripts/record-streams.ts` extended for
  openai/anthropic/gemini (owner-requested follow-up); split for the ~400-line
  rule into `scripts/record-streams-cases.ts` (per-provider endpoints and case
  definitions) and `scripts/stream-fixture-decode.ts` +
  `scripts/stream-fixture-events.ts` (wire bytes → `expectedEvents` /
  `nonStreaming` matching).

## v1.1 Task 3b fix: OLLAMA_MIDSTREAM_KILL is opt-in

- `OLLAMA_MIDSTREAM_KILL` no longer defaults to `docker exec ollama pkill -f
  llama-server`. `npm run record:streams` never kills a process unless the
  variable is explicitly set; without it the ollama `error` case is skipped
  with a log line naming the variable.
- When set, the command is run once, mid-stream (after the first stream lines
  arrive), to induce a real in-stream error. `pkill -f llama-server` stops
  EVERY model runner in the container — set it only against an Ollama
  instance dedicated to recording.
- Ollama fixture `source` now names the server version, matching the other
  recorded fixtures: `recorded: ollama <version>, <model> (via npm run
  record:streams<; note>)`. The script queries `GET /api/version` for it and
  skips ollama entirely when the base URL doesn't answer.

## v1.1 Task 3b fix: openai and anthropic recorded cheaply

- The owner added $5 credit to both accounts and asked to spend as little as
  possible. `record-streams.ts` gained `RECORD_TWINS` (restrict non-streaming
  twin calls to the named cases; `RECORD_TWINS=max_tokens` here — tool-case
  twins can't be embedded until Tasks 8–10) and now logs upstream request
  counts per provider at the end of a run.
- Model choice (one probe each, per the owner's budget): `gpt-4.1-nano` and
  `claude-3-5-haiku-latest` each got exactly one request and returned HTTP 404
  on these keys; fell back to `gpt-4o-mini` and `claude-haiku-4-5` (the other
  owner-named candidates) — accepted.
- Token caps: `max_tokens` case stays ≤16 (openai 5, anthropic 8); all other
  recorded cases ≤200 — openai `parallel_tool_calls` gained `max_tokens:128`,
  anthropic `parallel_tool_calls` dropped 512→192; `after_tool_result` was
  already 64/128.
- Recorded 2026-10-27 (raw bytes verbatim, `expectedEvents` generated by
  `scripts/stream-fixture-decode.ts`; `source` now reads `recorded: <provider>
  API, <model> (via npm run record:streams)`, the owner-requested format —
  applied to openai/anthropic/gemini prefixes for uniformity with ollama):
  - `openai/parallel_tool_calls` — gpt-4o-mini, two `get_weather` calls
    (Paris, London), finish `tool_calls` → `tool_call`.
  - `openai/after_tool_result` — gpt-4o-mini, text reply after the tool
    result, finish `stop`.
  - `openai/max_tokens` — gpt-4o-mini, `finish_reason:"length"` → `length`;
    twin matched on message/finishReason/usage and is embedded.
  - `anthropic/parallel_tool_calls` — claude-haiku-4-5, two `tool_use`
    blocks (Paris, London), `stop_reason:"tool_use"` → `tool_call`.
  - `anthropic/after_tool_result` — claude-haiku-4-5, text reply, `end_turn`
    → `stop`.
  - `anthropic/max_tokens` — claude-haiku-4-5, `stop_reason:"max_tokens"` →
    `length`; twin matched and is embedded.
- Upstream requests made (hard cap was 15 per provider): openai=5,
  anthropic=5 (each: 1 failed model probe + 3 streamed calls + 1 twin).
  Every case produced the expected shape on the first attempt — no prompt
  retries were needed.
- Still omitted: `openai/error` (no real in-stream trigger known — per the
  owner, not attempted) and `gemini/error` (same; no Gemini case defined).
- Files outside the Files block: none new — `scripts/record-streams.ts` and
  `scripts/record-streams-cases.ts` were already declared in the Task 3b
  entry; the `date` parameter they no longer use was removed from the three
  provider setups and `providerSetups`.

## v1.1 Task 4: postStream, streaming pipeline, route, OpenAI decoder/encoder

- Spec sections implemented: §3.2 (pipeline, postStream, idle timeout,
  client-disconnect abort, in-stream errors, completion log), §3.3 OpenAI row
  (decoder/encoder, usage chunk gated on `stream_options.include_usage`,
  `data: {"error":…}` + `data: [DONE]`).
- Files outside the Files block: `.env.example` (documents the new
  `UPSTREAM_STREAM_IDLE_MS` env var) and `tests/integration/errors.test.ts`
  (Step 1 names the replacement — the openai→openai `stream:true` 501 case is
  now covered by `stream.test.ts`; kept listed here because the Files block's
  Modify list omits it).
- Fix round 1 added `src/services/stream-pipeline.test.ts` (new — the
  prescribed unit test pinning "nothing is encoded after a terminal event";
  the Files block has no pipeline test file) and modified
  `src/services/http-client.test.ts` (postStream unit tests: the msw layer
  can't observe an undici body abort, so the headers-only timeout is pinned
  by stubbing `fetch` and asserting the signal stays un-aborted once headers
  resolve). Both are test files for code inside the block.
- The OpenAI decoder parses `data:` lines individually rather than via strict
  SSE block dispatch: the recorded `tool_call.sse` fixture (openai-go stream
  capture) carries bare `data:` lines with no blank-line separators, and every
  OpenAI `data:` line is a complete JSON payload anyway. Comment/`event:`/
  blank lines are ignored. A stream that ends without `[DONE]` (or with a
  chunk that fails JSON.parse) ends in an `error` event, per §3.2.
- `stream-sdk.test.ts` serves the encoded bytes over a real loopback
  `http.createServer` instead of msw: the OpenAI SDK cancels the response
  reader when it sees `[DONE]`, and that cancellation never resolves on msw's
  synthetic response stream (iteration hangs). Loopback only — no external
  network in `npm test`.
- `stream-decoders.test.ts` runs "every split point" verbatim for fixtures ≤
  4 KB (the plan's bound) and a deterministic ~150-point sample for larger
  recordings — `openai/tool_call.sse` is 74 KB, so an exhaustive split loop
  would be quadratic in decode time.
- Pre-headers non-2xx in `postStream` throws an `UpstreamError` carrying the
  upstream status and parsed body, so proxy.service's `toClientFacing` renders
  exactly the same client error as the JSON path.

## v1.1 Task 5: Anthropic stream decoder/encoder

- Spec sections implemented: §3.3 Anthropic row (event-typed SSE
  decoder/encoder, thinking/signature deltas and ping dropped,
  `input_json_delta.partial_json` → `tool_call_delta`, error events via
  `toCanonicalError`), §3.4 (buffered tool arguments → one
  `input_json_delta`, `_invalid_arguments` wrapper on parse failure).
- Wire-format source checked 2026-10-27:
  https://docs.claude.com/en/api/messages-streaming ("Streaming
  Messages" — event flow `message_start` → `content_block_*` →
  `message_delta` → `message_stop`, `ping` anywhere, `event: error`
  mid-stream; `usage.output_tokens` cumulative in `message_delta`;
  `input_json_delta.partial_json`) and
  https://docs.claude.com/en/api/errors (error `type` ↔ HTTP status
  table used for the decoder's in-stream error mapping:
  `overloaded_error` → 529 → kind `unavailable`, matching the error
  fixture; `billing_error`/`conflict_error` also mapped, unknown types
  fall back to 500).
- `message_end` is emitted on `message_stop`, not `message_delta`:
  `message_delta` only holds the stop reason and cumulative usage.
  Otherwise a stream cut between `message_delta` and `message_stop`
  would emit `message_end` and could not end in an `error` event —
  Review Focus #2 names `message_stop` as the terminal marker.
- Wire `content_block` indices are assigned at emission time, so they
  stay contiguous even when canonical tool events interleave
  (canonical `index` keys the buffer, per §3.1 rule 5); the first call
  to reach `tool_call_end` gets the next content-block index.
- `message_start`'s `message.usage` is `{input_tokens: 0,
  output_tokens: 0}` — the real input count only arrives with the
  canonical `usage` event and lands in `message_delta.usage`
  (`input_tokens` included there too, matching the recorded
  `parallel_tool_calls` fixture and giving SDK `finalMessage()` the
  correct totals).
- `mapFinishReason`/`mapToAnthropicStopReason` are reused as-is from
  the adapter, so unlisted stop reasons (`stop_sequence`, `pause_turn`,
  `refusal`, `model_context_window_exceeded`, `container` deltas)
  follow the non-streaming mapping (default `stop` / `end_turn`).
- Errors before the first byte and retry/timeout behaviour are
  unchanged — they flow through Task 4's `postStream` + `toClientError`
  path, verified by `stream.test.ts` and the remaining 501 rows.
- `errors.test.ts` now filters the `stream:true → 501` rows on a
  STREAMING_ADAPTERS set (openai + anthropic) — replaced rows:
  anthropic→anthropic, anthropic→openai, openai→anthropic, each now
  covered by a named case in `tests/integration/stream.test.ts`.
- Fix round: the encoder's `tool_call_end` now calls `closeText()`
  before emitting `content_block_start{tool_use}` — a text_delta that
  arrived while a call was buffered used to leave its block open across
  the tool block (Anthropic never overlaps content blocks); and
  `message_end`/`error` are terminal — `encode()` writes nothing after
  them.

## v1.1 Task 6: Ollama stream decoder/encoder

- Spec sections implemented: §3.3 Ollama row (NDJSON decoder/encoder —
  `message.content` → `text_delta`, `message.tool_calls` whole →
  start + one `JSON.stringify(arguments)` delta + end, `done:true` →
  `usage` + `message_end`, `{"error":"…"}` → `error` via
  `toCanonicalError`), §3.4 (arguments buffered per canonical `index`
  until `tool_call_end`, `parseToolArguments` → `{}` for empty,
  `_invalid_arguments` wrapper for invalid).
- Wire-format source checked 2026-10-27:
  https://docs.ollama.com/api/chat (NDJSON stream shape — `model`,
  `created_at`, `message{role:"assistant",content}`, `done:false`
  chunks; `message.tool_calls[].function.{name,arguments}`;
  `message.thinking` for think models; final line `done:true`,
  `done_reason`, `prompt_eval_count`, `eval_count`) and
  https://github.com/ollama/ollama/blob/main/docs/api.md ("Chat
  request (Streaming with tools)" example). The recorded 0.40.11
  corpus additionally carries `id` and `function.index` on tool calls
  the docs don't show — the decoder uses the wire `id` when present
  and the encoder emits both fields (fixtures are the oracle).
- `message_start.id` draws from the injected `ids` — Ollama has no
  message id (Task 3 convention: `call_0` under `sequentialIds()`).
- `done_reason` → canonical finishReason: a stream that ended in tool
  calls reports `tool_call` (Ollama itself leaves `done_reason:"stop"`
  there); `"length"` → `length`, `"stop"` → `stop`, anything else →
  `unknown`. The encoder maps back: only canonical `length` stays
  `"length"`, everything else → `"stop"` (the two values Ollama
  documents).
- Mid-stream `{"error":"…"}` → `toCanonicalError(500, …)` = canonical
  `internal`/500 — the wire carries no status, so the same failure
  returned pre-stream (HTTP 500) applies, matching the recorded
  `error` fixture.
- The encoder emits nothing for `message_start` (Ollama opens with the
  first content line) and nothing after `message_end`/`error` —
  terminal guard pinned by a named test.
- `errors.test.ts` STREAMING_ADAPTERS gained `ollama` — replaced
  `stream:true → 501` rows: openai→ollama, anthropic→ollama,
  ollama→ollama, ollama→openai, ollama→anthropic; each streaming pair
  is covered by `stream.test.ts` or the generated contract rows.
- Files outside the Files block: `src/services/proxy.service.test.ts`
  — the two `stream:true → 501` unit cases pinned the openai→ollama
  pair, which now streams by design (spec §1.2 F1); they were
  re-pointed at the openai→gemini pair (gemini is the remaining stub
  until Task 7) so the refusal path stays covered.
- Fix round 1 (owner-requested):
  - `tests/contracts/stream-sdk.test.ts`: module-level
    `currentContentType` is reset to `"text/event-stream"` in a
    `beforeEach`; ollama cases still override to
    `application/x-ndjson` — no case depends on test order.
  - Decoder shape guards: a line that parses as JSON but isn't a
    plain object (number, string, array, `null`) and a
    `message.tool_calls` that isn't an array both emit the same
    canonical `upstream` error as an undecodable line and finish the
    stream — previously the first produced a spurious `message_start`
    (`null` threw) and the second threw from `feed()`.
  - Decoder: a string `function.arguments` passes through verbatim as
    `argumentsDelta` (it is already the JSON encoding); objects keep
    `JSON.stringify`, missing stays `"{}"`.
  - Encoder: calls open at `message_end` flush in ascending canonical
    index as `message.tool_calls` lines just before the `done:true`
    line (one `logger.warn` naming only the count); before an `error`
    event they are dropped (one warn naming the count). A
    `tool_call_delta`/`tool_call_end` for an index that never had
    `tool_call_start` now `logger.warn`s (event type and index only)
    instead of dropping silently; output unchanged.

## v1.1 Task 7: Gemini stream decoder/encoder

- Spec sections implemented: §3.3 Gemini row (SSE `data:` frames of
  `GenerateContentResponse`; text parts → `text_delta`, `functionCall`
  parts → start + one `JSON.stringify(args)` delta + end, last
  `usageMetadata` → `usage` at finish, `finishReason` → `message_end`,
  `{"error":{code,message,status}}` frame → `error`), §3.4 (arguments
  buffered per canonical `index` until `tool_call_end`, `args` via
  `parseToolArguments`).
- Wire-format source checked 2026-10-27:
  https://ai.google.dev/api/generate-content#method:-models.streamgeneratecontent
  and the same page's `GenerateContentResponse`, `Candidate`,
  `FunctionCall`, `UsageMetadata` and `FinishReason` references —
  `candidates[].content.parts[].{text,functionCall{name,args,id}}`,
  `finishReason` values, `usageMetadata.{promptTokenCount,
  candidatesTokenCount,totalTokenCount}`, `responseId`, `modelVersion`
  all verified against the docs, not only the fixtures.
- `message_start.id` = the wire `responseId`, `model` =
  `modelVersion` (fixture convention). Tool-call ID = `functionCall.id`
  when present, else the injected `ids` (`call_0`, …). A stream ending
  in function calls reports `tool_call` even though the wire
  `finishReason` is `STOP` (as the recorded corpus shows);
  `MAX_TOKENS` → `length`, `SAFETY`/`RECITATION` → `content_filter`.
- Decoder shape guards (matching the ollama/anthropic convention): a
  payload that isn't a plain object, a `candidates`/`content.parts`
  that isn't an array, or a `functionCall` that isn't an object → one
  `upstream` error event, never a throw. A stream ending without
  `finishReason` ends in an `error` event. No `error` fixture exists
  in Google's published captures (recorded in "v1.1 Task 3"), so the
  error-frame case is built inline in stream-decoders.test.ts.
- Encoder: `ctx.query.alt === "sse"` → `data: <response>\r\n\r\n`
  frames (`text/event-stream` — the CRLF framing the real API uses and
  the SDK's `^data: (.*)(\n\n|\r\r|\r\n\r\n)` regex accepts); otherwise
  a streamed JSON array (`[`, `,\r\n` separators, `]`) with content
  type `application/json` — the `]` still closes after an `error`
  element so the body stays valid JSON. Elements carry `responseId`
  (echoed from `message_start`) and `modelVersion` =
  `ctx.requestedModel`. One candidate element per `text_delta` and per
  completed `functionCall` — a single `functionCall` part per element,
  which is what the installed `@google/generative-ai` 0.24.1 SDK's
  `aggregateResponses` composes correctly (its per-candidate `newPart`
  accumulator merges multi-part candidates). `functionCall.id` is
  written back (documented optional field) so `decode(encode(events))`
  keeps the call IDs.
- `streamRequestPath` on the Gemini chat route →
  `/v1beta/models/<m>:streamGenerateContent?alt=sse` — the only
  provider whose upstream stream endpoint differs from its chat path
  (spec §3.1; the route field itself landed in Task 4).
- The v1.0.1 streaming-refusal path is gone: all four adapters stream.
  The `stream:true`/`:streamGenerateContent` → 501 rows in
  errors.test.ts and the three refusal cases in
  proxy.service.test.ts were replaced by streaming assertions (the
  old → new mapping is listed in the PR). `proxy.service` sets
  `canonical.stream = true` when the stream branch is entered via
  `isStreamPath` — a Gemini `:streamGenerateContent` request carries
  no body flag, and targets that signal streaming in the body
  (openai `stream_options`, anthropic/ollama `stream:true`) need it.
  Without this, `gemini source → openai/anthropic target` silently
  proxied non-streaming upstream bodies through the stream pipeline.
- Files outside the Files block: `src/services/proxy.service.test.ts`
  — the two `stream:true → 501` cases PR #18 re-pointed at a gemini
  target plus the `:streamGenerateContent` refusal case pinned the
  refusal path this task removes; each was rewritten as a streaming
  assertion (named in the task instruction as required).
- Fix round 1 (owner-requested):
  - `mapFinishReason` maps `BLOCKLIST`, `PROHIBITED_CONTENT`, `SPII`
    and `IMAGE_SAFETY` to `content_filter` alongside
    `SAFETY`/`RECITATION` — all four verified 2026-10-27 against the
    FinishReason enum at
    https://ai.google.dev/api/generate-content#FinishReason.
    `IMAGE_SAFETY` is in the doc but absent from the installed
    `@google/generative-ai` 0.24.1 enum, so the adapter test casts
    it. No other mapping changed (STOP, MAX_TOKENS, the default and
    the encode direction are untouched).
  - Encoder: a `tool_call_start` for an index that is already open
    `logger.warn`s (event type and index only — no names, ids or
    arguments, matching the unknown-index warn) and keeps the first
    call's buffer; the duplicate start is ignored.
  - Decoder: `end()` sets `finished` when it emits the "Upstream
    stream ended without completing" error — a second `end()` or any
    later `feed()` emits nothing.
  - Decoder: a non-object member inside `candidates` or inside
    `content.parts` emits the same `upstream` "Upstream sent an
    undecodable stream chunk" error as the array-shape guards instead
    of being skipped.

## v1.1 Task 8: tool calling for OpenAI and Ollama (non-streaming)

Spec §3.4 rows implemented: OpenAI `tools[].function` ↔ canonical `tools`,
`tool_choice` ↔ `toolChoice` (all four forms), `tool_calls`/`tool_call_id`
already existed for messages and responses. Ollama `tools` pass through,
`message.tool_calls` ↔ canonical `toolCalls` (arguments object ↔ JSON
string), `role:"tool"` results ↔ `tool_name`, and the `toolChoice` gate.

Ambiguities resolved (Ollama):
- Call ids: wire `id` kept when present, `ids()` drawn when absent —
  same rule as the stream decoder and "v1.1 Task 3" conventions. On
  encode the adapter writes `id` and `function.index`, mirroring the
  recorded Ollama 0.40.11 wire shape (the SDK type omits both fields).
- `toCanonicalRequest` has no injected generator, so request-decode
  generated ids come from a local `sequentialIds()` (`call_0`, `call_1`,…
  in emission order) — deterministic and unique within the request.
- `tool_name` pairing on decode: Ollama results carry only the tool's
  name; each `role:"tool"` message is paired with the earliest
  unconsumed earlier assistant call of that name (FIFO). An unmatched
  tool message keeps `tool_name` as its `toolCallId` so the
  information survives and a later Ollama encode fails with the
  spec-required ValidationError naming it. On encode the lookup is by
  canonical `toolCallId`; no match → ValidationError naming the id only.
- `toolChoice`: `auto` (or absent) passes through; anything else throws
  `ValidationError` → 400. The `<value>` in the message is the string
  itself (`"required"`, `"none"`) or `JSON.stringify` of an object form,
  e.g. `Ollama does not support tool_choice "{"type":"function",...}"`.
- `finishReason`: `message.tool_calls` present → `tool_call` (the stream
  decoder's `sawToolCalls` rule); `fromCanonicalResponse` encodes
  canonical `tool_call` as `done:true, done_reason:"stop"` — what
  recorded Ollama tool-call answers carry.
- A string `arguments` on the wire passes through verbatim; objects are
  `JSON.stringify`d; encode uses `parseToolArguments` (`{}` for empty,
  `{ "_invalid_arguments": "<raw>" }` + a warn line without arguments).

Ambiguities resolved (OpenAI): non-function entries in `tools`
(e.g. `type:"custom"`) and `tool_choice` forms with no canonical
equivalent (`allowed_tools`, `custom`) throw `ValidationError` naming
the type rather than being silently dropped. `strict` on a function
tool and other fields canonical cannot express are dropped — follow-up.

Owner decision (2026-10-27, option a): mapping tools necessarily changed
the recorded tool-dropping snapshot; the approval allowed updating
exactly `Adapter golden fixtures > openai > request fixtures > tools →
canonical matches snapshot 1` (gained `tools` only — the fixture carries
no `tool_choice`). Updated via `npx vitest run
tests/contracts/fixtures.test.ts -u -t '<exact test name>'` in its own
commit `test: update tool snapshots (owner-approved, option a)`; no
other snapshot entry and no fixture file changed.

Files outside the Files block:
`tests/contracts/__snapshots__/fixtures.test.ts.snap` (the one entry
above, owner-approved) and `docs/decisions.md` (this entry).

Fix round 1:
- `src/transformers/adapters/ollama.tools.ts` (new, 180 lines) —
  file outside the Files block: the Ollama tool-call conversion and
  name-resolution helpers moved out of `ollama.adapter.ts`
  (477 → 388 lines) for AGENTS.md rule 7 (single-purpose, ~400
  lines), same pattern as `gemini.tools.ts` /
  `anthropic.messages.ts`. Imported only by `ollama.adapter.ts`;
  `ollama.stream.ts` is untouched (it takes
  `toCanonicalError`/`fromCanonicalError` from the adapter). No
  behaviour change.
- OpenAI `function.strict` and `parallel_tool_calls` have no
  canonical equivalent (`parallel_tool_calls` is a spec non-goal):
  still dropped, now with a `logger.debug` naming only the field —
  `Dropping tool field "strict" (no canonical equivalent)` and
  `Dropping request field "parallel_tool_calls" (no canonical
  equivalent)`, the same pattern Task 9 uses for Anthropic's
  `disable_parallel_tool_use`. The request is not rejected.
- OpenAI `type:"custom"` entries in `message.tool_calls` were
  silently filtered on both decode paths, leaving `toolCalls: []`
  under a `tool_call` finish. Request decode now throws
  `ValidationError` → 400 `invalid_request` in the OpenAI dialect;
  response decode throws `UpstreamError` → status 502, canonical
  kind `upstream` — the unrepresentable shape came from the
  upstream, not the client (so not 400) and it is not a proxy bug
  (so not 500 `internal`): the same kind the stream decoders emit
  for undecodable upstream chunks. Both messages name only the
  type, never call names or arguments.
- Ollama encode builds the call-id → name lookup while walking the
  messages, so a tool message resolves only against an assistant
  call that precedes it in the request; a result whose call appears
  only later hits the existing ValidationError naming the id.
- Tests added: `openai strict and parallel_tool_calls are dropped
  with a debug log naming the field`, `openai custom tool_call in a
  request → 400 naming the type`, `openai custom tool_call in a
  response → error naming the type`, `ollama tool message resolves
  only against an earlier assistant call`, `ollama decode pairs two
  same-name results with their calls in order`, `ollama unmatched
  tool_name is kept and fails on Ollama encode`, `ollama string
  arguments pass through verbatim`.

## v1.1 Task 9: tools for Anthropic (non-streaming)

Spec §3.4 (Anthropic messages). Non-streaming `tools` / `tool_choice` /
`tool_use` / `tool_result` mapping in `anthropic.adapter.ts`;
`anthropic.stream.ts` untouched (Task 5 already streams tool_use).

- `tools[]` ↔ canonical tools: `{name, description, input_schema}` ↔
  `{type:"function", function:{name, description, parameters}}`.
  `input_schema` passes through unchanged (spec §3.4: only Gemini
  rewrites schemas). On encode `input_schema` defaults to
  `{"type":"object"}` when canonical `parameters` is absent (the
  Messages API requires an object schema).
- `tool_choice` ↔ `toolChoice`: `auto`→`auto`, `any`→`required`,
  `none`→`none`, `{type:"tool",name}`→`{type:"function",
  function:{name}}`, and back.
- `disable_parallel_tool_use` has no canonical field: **dropped with a
  debug log naming only the field** (`tool_choice`
  `disable_parallel_tool_use` has no canonical equivalent). Not a 400 —
  the choice itself still maps; only the parallel-use hint is lost.
- `tool_use.input` on encode is `parseToolArguments(arguments).args`:
  `{}` for empty, the `{ "_invalid_arguments": "<raw>" }` wrapper plus
  a warn log (without the arguments) for unparseable input. On decode
  `arguments` is `JSON.stringify(input)`.
- `tool_result` decode: a user message with N `tool_result` blocks → N
  canonical `role:"tool"` messages in order, then one user message for
  any remaining text/image blocks (spec §3.4). `tool_result.content`:
  a string passes through; an array's **text blocks join with `"\n"`**.
  Any non-text block in `tool_result.content` (image, document, …) →
  `ValidationError` naming the block type → 400 in the Anthropic
  dialect (`invalid_request_error`). Canonical tool results carry no
  images, so this is never a silent drop.
- `is_error` ↔ `isError`: decode maps only `is_error === true` to
  `isError: true`; encode **omits `is_error` unless `isError ===
  true`** (Anthropic's documented default is false).
- Encode merges each run of consecutive canonical tool messages into
  ONE user message of `tool_result` blocks; an assistant message's text
  precedes its `tool_use` blocks.
- `tools[]` entries that are server-side toolsets (no `name` — e.g.
  `browser_toolset_*`) → `ValidationError` naming the tool type; named
  built-in tools map by `name`/`description` (no `input_schema` → no
  `parameters`).
- Canonical tool messages with array content keep their parts on
  encode (`tool_result.content` accepts text/image blocks); other
  adapters only produce string tool content, so this path is
  theoretical.
- Wire-format source checked 2026-10-27: Anthropic Messages API and
  Tool use docs (docs.claude.com / docs.anthropic.com —
  `tools[].{name,description,input_schema}`, `tool_choice` types
  `auto`/`any`/`tool`/`none`, `tool_use{id,name,input}`,
  `tool_result{tool_use_id,content,is_error}`, `stop_reason:"tool_use"`).
- **Owner decision (2026-10-27, option a):** exactly two existing
  contract snapshot entries updated, purely additive —
  `anthropic > request fixtures > tools → canonical matches snapshot 1`
  gained `tools` (the fixture has no `tool_choice`, so no `toolChoice`),
  and `anthropic > response fixtures > tool_use → canonical matches
  snapshot 1` gained `message.toolCalls`. Updated via targeted
  `vitest -t` runs only; committed separately as `test: update tool
  snapshots (owner-approved, option a)`.
- File split (AGENTS.md rule 7): the message/content/tool conversion
  layer moved to `src/transformers/adapters/anthropic.messages.ts`
  (~317 lines; the adapter would otherwise be ~660). The adapter
  imports it one-way; it depends only on `src/types` and `src/utils`,
  same as `anthropic.stream.ts`.
- Files outside the Files block: `docs/decisions.md` (this entry —
  required by the task to record the mapping choices and the owner
  approval),
  `src/transformers/adapters/anthropic.messages.ts` (the split above),
  and `tests/contracts/__snapshots__/fixtures.test.ts.snap` (the two
  entries above, per the owner decision).
## v1.1 Task 10: Gemini tools (non-streaming) + toGeminiSchema

- Spec sections implemented: §3.4 Gemini row —
  `tools[].functionDeclarations` ↔ canonical `tools` (parameters
  through `toGeminiSchema` on encode); `toolConfig.functionCallingConfig`
  ↔ `toolChoice` (`AUTO`/`MODE_UNSPECIFIED`→`auto`, `NONE`→`none`,
  `ANY`→`required`, `ANY`+`allowedFunctionNames:[n]`→function choice;
  `ANY` with >1 allowed names has no canonical equivalent →
  ValidationError); `functionCall` parts ↔ `toolCalls`
  (`functionCall.id` when present, else injected `ids()`; `id` dropped
  on encode); canonical tool messages → `functionResponse` parts
  (`name` resolved from the matching assistant call in the same
  request; content sent as a JSON object when it parses as one,
  otherwise `{ "content": "<string>" }`; consecutive tool messages
  share one `user` turn; no matching call → ValidationError).
- `toGeminiSchema` allow-list (read 2026-10-27 from
  https://ai.google.dev/api/generate-content#Schema — the Schema
  object moved there from caching#Schema): `type`, `format`, `title`,
  `description`, `nullable`, `enum`, `maxItems`, `minItems`,
  `properties`, `required`, `minProperties`, `maxProperties`,
  `minLength`, `maxLength`, `pattern`, `example`, `anyOf`,
  `propertyOrdering`, `items`, `minimum`, `maximum` — the documented
  fields minus `default`. The doc lists `default` as accepted and
  ignored ("included here and ignored so that developers who send
  schemas with a `default` field don't get unknown-field errors");
  Owner decision (2026-10-27, option a): drop it anyway, keep the
  plan's test verbatim. Recursion into `properties.*`, `items` and
  `anyOf` at every depth; the input is never mutated.
- `Type` case: `type` is passed through verbatim (lowercase
  JSON-Schema values such as `"object"`/`"string"`). The enum table
  lists uppercase names (`STRING`, `OBJECT`, …, plus `NULL`), but
  Google's own `FunctionDeclaration.parameters` /
  `parametersJsonSchema` examples on the same page use lowercase
  (`"type": "object"`, `"type": "string"`, `"type": "integer"`), as
  does the function-calling guide example — lowercase is what those
  documented examples send for this field, so no case mapping.
- `functionCallingConfig.mode: "VALIDATED"` (Mode enum on
  https://ai.google.dev/api/caching#Mode, read 2026-10-27) has no
  canonical equivalent: decode throws ValidationError naming the mode
  (400 in the Gemini dialect); encode never emits it.
- Owner decision (2026-10-27, option a) — contract snapshots:
  approved updating exactly one entry,
  `Adapter golden fixtures > gemini > request fixtures > tools →
  canonical matches snapshot 1` (gains `tools`; the fixture has no
  `toolConfig`, so no `toolChoice`), in its own commit
  `test: update tool snapshots (owner-approved, option a)`.
- Files outside the Files block: none —
  `tests/contracts/__snapshots__/fixtures.test.ts.snap` is the
  owner-approved snapshot update above.
- Fix round 1:
  - Decode: `callIds` was `Map<name, id>`, so a second call to the same
    function overwrote the first and parallel same-name calls got each
    other's results. Now a FIFO queue of pending call ids per name
    (`PendingCallIds`); `functionResponse.id` still wins when present
    (consuming its queue entry); a response with no pending call → the
    existing "no matching function call" ValidationError.
  - Decode: `tools[]` entries with keys other than
    `functionDeclarations` (`codeExecution`, `googleSearch`,
    `googleSearchRetrieval`, …) were silently dropped →
    ValidationError `Gemini tool type "<key>" is not supported` (400),
    consistent with the VALIDATED / multi-name ANY handling.
  - File outside the Files block: `src/transformers/adapters/gemini.tools.ts`
    (new, 339 lines) — the whole tool request/response mapping moved
    out of `gemini.adapter.ts` (734 → 551 lines) for AGENTS.md rule 7
    (single-purpose, ~400 lines); imported only by `gemini.adapter.ts`,
    same pattern as `gemini.schema.ts` / `gemini.stream.ts`. No
    behaviour change beyond the two fixes above.
  - Tests added: `gemini parallel calls to the same function keep
    their own results`, `gemini functionResponse id wins over name
    order`, `gemini non-function tool entry → 400 naming the tool
    type`, `gemini ANY with several allowedFunctionNames → 400` (the
    last covers already-implemented behaviour).

## Conductor: act as the babelgate-conductor GitHub App (owner request, 2026-10-28)

- **What:** the conductor and every Devin session act on GitHub as the GitHub App
  `babelgate-conductor[bot]` (app 5508146, installed on this repository only), not as the
  owner. `scripts/conductor/app-token.sh` mints 1-hour installation tokens from a private key
  kept outside the repo (`~/.config/babelgate-conductor/`); `scripts/conductor/bin/gh` and
  `bin/git-credential-babelgate` fetch a fresh token per call; `app-env.sh` (sourced by
  `devin.sh`, `status-comment.sh`, `as-app.sh`, `start.sh`) sets them up and authors commits as
  the bot. The owner's own shell is unaffected. Same setup as NeoPhylo's conductor, with a
  separate app so a session in one repository holds no key for the other.
- **Permissions:** Contents, Pull requests, Issues read/write; Actions, Checks, Commit
  statuses, Metadata read. No Administration, Workflows, Secrets or Environments. **Actions is
  read-only** because `live.yml` runs with provider API keys and a dispatch executes the
  dispatched branch's code; CI reruns and dispatches are therefore the owner's, and suspected
  flakes are rerun locally (CLAUDE.md "GitHub identity").
- **Why:** under the owner's account the owner could not approve agent PRs (GitHub forbids
  self-approval), received no notifications for escalations, and `/inbox` could not tell owner
  commands from agent comments by author.
- **Owner-only settings** (`docs/conductor/rulesets/apply.sh`, run by the owner): `main` keeps
  its required `check` and `CLAAssistant` checks and gains one Code Owner approval not by the
  last pusher; `v*` tags only by the owner.
- **`.github/CODEOWNERS`:** new, `* @dorrabbkhan`, so every PR needs the owner.
- **`/inbox`:** a command counts only from `dorrabbkhan` with association OWNER; comments by
  the bot are never commands. `status-comment.sh` edits only the bot's own sticky comment.
- **CLA:** the CLA workflow's allowlist (`dorrabbkhan,*[bot]`) already exempts the app; its
  commits are the owner's agents acting on the owner's behalf.

## Conductor: SessionStart hook sets the app identity (owner request, 2026-10-28)

- **What:** `.claude/settings.json` gains a SessionStart hook running
  `scripts/conductor/session-env.sh`, which writes absolute `export` lines (git identity and
  credential helper, the `gh` wrapper first on PATH, `CONDUCTOR_ACTOR`) to `$CLAUDE_ENV_FILE`. Every
  Claude Code session opened in this repo therefore acts as `babelgate-conductor[bot]`, however it
  was started; `start.sh` stays but is optional. On a machine without the app's config the
  hook writes nothing. CLAUDE.md and CONDUCTOR-SETUP.md describe it, with the fallback check
  (`printenv CONDUCTOR_ACTOR` empty → use `as-app.sh`).
- **Why:** in a plain `claude` session, the conductor's own `gh` calls (escalations, /inbox
  acknowledgements) went out as the owner, who gets no notification for their own comments.
- **Shell:** export lines rather than sourcing `app-env.sh`, which is bash-only; the owner's
  shell is zsh. Verified with a fresh headless session: commits authored by the bot.

## v1.1 Task 11: Claude Code essentials

- **`token-estimate.ts` lives in `src/utils/`, not `src/services/`** (Files-block
  deviation): the Anthropic stream encoder needs `estimateInputTokens` for
  `message_start.usage.input_tokens`, and adapter files may only import
  `src/types/`, `src/utils/` and own-provider helpers. A `src/services/` home
  would be unimportable there; services may import utils, so
  `src/utils/token-estimate.ts` (+ `src/utils/token-estimate.test.ts`) serves
  both `count_tokens` (proxy.service) and the encoder.
- **The `message_start` estimate is derived inside the encoder** as
  `estimateInputTokens(toCanonicalRequest(ctx.sourceRequest))` — the same body
  the service decoded, re-run through the pure converter. Passing a precomputed
  number would need a new field on `StreamEncoderContext`, which the task notes
  reserve as an owner-level interface change; `sourceRequest` is the existing
  context field that already carries the client's request (the same channel
  `openai.stream.ts` uses for `stream_options`). `canonical.types.ts` is
  unchanged and `message_delta` still carries the real upstream counts.
- **Files outside the Files block:** `src/transformers/adapters/anthropic.messages.ts`
  (block-level drop/ValidationError logic — the message-decode layer the
  adapter delegates to) and `src/transformers/adapters/anthropic.stream.ts`
  (the `message_start` estimate and the thinking-delta drop logs). Both are
  own-provider helper files under the same import rules as `anthropic.adapter.ts`.
- **`src/routes/proxy.ts` was listed as "modify" but needed no change:**
  `result.headers` was already applied before both the JSON and stream paths,
  so the `x-babelgate-token-estimate` header flows through unchanged.
- **`estimateInputTokens` counts system text once.** Every adapter keeps the
  system text in both `systemPrompt` and a `system`-role message; a literal
  "system prompt + all message text" formula double-counts it (live check: a
  26-char request estimated 11 tokens instead of 7). When `systemPrompt` is
  set, `system`-role messages are skipped; when it is absent their text counts
  as message text.
- **`count_tokens` route ordering:** the route precedes the `/v1/messages`
  chat route in `PROVIDER_ROUTES.anthropic` — routes match by `startsWith` in
  order, and the two share the prefix.
- **Ambiguities resolved:** an invalid `MODEL_MAP` entry is an empty pattern,
  an empty model or no `=` (per trimmed entry; `MODEL_MAP` unset/blank → no
  rules); glob `*` matches an empty run but the literals around it stay
  (`x-*-z` does not match `x-z`); `TARGET_CONTEXT_WINDOW` must be a positive
  integer (`ConfigurationError` otherwise); forwarding and completion log
  lines carry both `model` (mapped, upstream-bound) and `requestedModel`
  (client's name) per §3.5 "logs show both".

## v1.1 Task 12: property tests + launch-pair matrix

- **`decode(encode(events))` is asserted event by event** against `wireNormalForm(provider, events)` —
  the exact sequence each wire can carry — with the reassembled `{message, finishReason, usage}` kept
  as an additional end-to-end check. The normal form rewrites only what the wire genuinely cannot
  carry, each rule documented with the encoder/decoder line it comes from: Anthropic/Gemini/Ollama
  collapse each call to `[tool_call_start, one tool_call_delta =
  JSON.stringify(parseToolArguments(args).args), tool_call_end]` at the position of its `tool_call_end`
  (the plan's named exception; non-tool events between start and end keep their order); OpenAI moves
  `tool_call_end`s to just before the trailing usage/`message_end` in start order (its decoder closes
  calls at the finish chunk), moves `usage` to just before `message_end` (emitted at `[DONE]`), and
  drops empty `tool_call_delta`s (the decoder only emits non-empty `function.arguments`); Ollama
  replaces `message_start.id` with the decoder-generated `"call_0"` and always reports usage.
  Everything else — message ids, text-delta boundaries, interleaved deltas, ids, names and raw
  argument strings — round-trips verbatim. The reassembled check still compares tool arguments in wire
  form (raw JSON string for OpenAI, `parseToolArguments`-normalized object for the others, covering
  the `_invalid_arguments` wrapper). `ARGS_POOL` includes `""` so the empty-arguments edge
  (Review Focus 5: Anthropic/Gemini/Ollama clients get `{}`) is exercised. This also feeds fully
  interleaved deltas to every encoder — the §3.1-rule-5 buffering the other tests only exercise for
  Anthropic.
- **Generated sequences stay inside what every wire can carry:** tool-call ends in index order
  (out-of-order ends would renumber decoded calls — a wire limitation, not a canonical one);
  `finishReason` is `tool_call` exactly when calls exist else `stop`/`length`; `usage.totalTokens` is
  always input+output (Anthropic and Ollama recompute it); and usage is always generated for
  Anthropic/Ollama, whose wire streams always carry counts (their decoders emit a usage event even when
  the encoder saw none).
- **`tests/mocks/upstreams.ts`**: `streamCase` now also drives non-stream replies via exported
  `nonStreamBody(provider)`, built on the exported `nonStreamSource(provider)` selector so the
  matrix's expectations come from the same oracle the mock serves. Resolution order: `"text"` → the
  recorded `responses.basic`; a named fixture response (`openai.tool_call`, `anthropic.tool_use`); the
  recorded non-streaming twin (`<case>.nonstreaming.json`, then the `<case>.json` `nonStreaming`
  field); last, the case's documented `expectedEvents` reassembled and re-encoded in the provider's
  dialect. The derive path exists because no recorded parallel-tool-calls non-stream body exists for
  OpenAI/Anthropic/Gemini (fixtures are owner-only changes); it uses only oracle `expectedEvents` plus
  the provider's own encoder.
- **Non-stream matrix expectations are oracle-only:** when the mock serves a recorded body the
  expectation parses that recording; on the derive path it is `reassembleStream(expectedEvents)`
  directly — never re-parsed from the adapter-derived body — and each cell asserts the exact call
  count, names and distinct ids (`tool_call` → 1, `parallel_tool_calls` → 2, text cases → 0 calls and
  non-empty text) so a misconfigured or zero-call mock cannot pass vacuously.
- **Ollama tool-case twins stay out of the twin property** because `<case>.nonstreaming.json` is a
  separate live recording whose call ids differ from the stream's — Ollama keeps the wire tool-call
  ids (`ollama.tools.ts`; only the message id is a generated UUID), so the differing ids are real and
  the fixtures mark `nonStreaming: null`.
- **Files outside the Files block:** `docs/decisions.md` (this entry; the task's Files block lists only
  the two new test files and `tests/mocks/upstreams.ts`).
- **`tests/integration/stream-pairs.test.ts` is ~640 lines and `tests/contracts/stream-properties.test.ts`
  ~645 — above the ~400 guideline.** The generated-matrix test files in this suite already run past that
  (`stream-sdk.test.ts` 1170, `stream.test.ts` 701, `stream-decoders.test.ts` 471); each file is still
  single-purpose, so splitting wasn't done. Task 17 can lift the source/target dialect helpers out when
  it widens the matrix to 16 pairs.

## v1.1 Task 13: CLI + presets

- **`package.json`:** added only `bin` (`babelgate` → `dist/cli.js`) and `files`
  (`dist`, `README.md`, `LICENSE`, `NOTICE`). `name`, `version`, `publishConfig`
  and scripts untouched; `dist/cli.js` gets its `#!/usr/bin/env node` shebang
  from `src/cli.ts` (tsc preserves it).
- **`src/index.ts`:** the server bootstrap moved into an exported
  `startServer(): Promise<Server>` guarded by `require.main === module`, so
  importing it (as `src/cli.ts` does) opens no socket. `npm start`,
  `npm run dev` and the Docker `CMD ["node", "dist/index.js"]` still run the
  module directly and behave exactly as before, including the
  "Invalid configuration" fatal on bad env and the graceful-shutdown handlers
  (now registered inside `startServer`, so CLI-started servers get them too).
- **Ambiguities resolved:**
  - "User env wins" counts a key as set only when its value is non-empty —
    `loadConfig` already treats `""` as unset for every var it reads, and a
    `.env` copied from `.env.example` (`SOURCE_API=` blank) must not disable a
    preset.
  - `MODEL_MAP` is emitted only when `--model` is passed; a model-less
    `claude-*=` rule would be invalid. `--model` has no effect under the
    `openai-apps` preset (spec names no mapping there).
  - `--base-url` targets `<TARGET>_API_BASE_URL`, falling back to a valid
    `TARGET_API` in the env when `--target` isn't passed; it throws naming
    `--base-url` when neither exists.
  - `--port` flows through `PORT`, so the port `clientInstructions` prints is
    always the resolved `config.port` the server actually bound.
  - `main` catches parse/startup failures, prints the message to stderr and
    sets `exitCode = 1`; upstream keys are never accepted as flags or printed
    (only the client-facing `PROXY_API_KEY` appears in the export lines, per
    spec §3.6).
- **Review fixes:**
  - `startServer` now calls `app.listen(port)` with no callback and resolves
    on `server.once("listening")` / rejects on `server.once("error")`.
    Express 5 registers a passed callback on both `listening` and `error`,
    so on EADDRINUSE the callback ran and `resolve(server)` won — the
    process printed the export lines (or nothing, for `node dist/index.js`)
    and exited 0 with nothing listening. The same silent-exit behaviour
    existed on `main` for `npm start` / the Docker CMD since the
    `startServer` refactor; it is now fixed for both entry points. The
    SIGTERM/SIGINT handlers are registered only after `listening`, not on a
    failed bind.
  - The claude-code `UPSTREAM_TIMEOUT_MS=600000` preset value keys off the
    effective target — `--target`, else a valid `TARGET_API` in the env —
    via a shared `effectiveTarget` helper, exactly as `--base-url` already
    resolved it. Previously only `args.target === "ollama"` counted, so
    `TARGET_API=ollama` in the env got no timeout.
  - Two stderr warnings were added before the server starts (via
    `console.error`, never the logger, names only — never env values): one
    naming the env keys that overrode preset/flag values
    (`overriddenKeys(args, env)`), and one for `--preset claude-code`
    without `--model` and no `MODEL_MAP` in the env (claude-* model names
    are forwarded unchanged).
  - The printed export lines follow the resolved `config.sourceApi`, not
    `args.preset`: if the user's env overrides `SOURCE_API` (e.g.
    `SOURCE_API=openai` with `--preset claude-code`) the lines for the
    source that actually runs are printed, via a small source→preset
    mapping that reuses `clientInstructions` unchanged.
- **Files outside the Files block:** `docs/decisions.md` (this entry; the
  task's Files block lists `src/cli.ts`, `src/cli.test.ts`, `package.json` and
  `src/index.ts`).

## v1.1 Task 15: live streaming/tools suite + Claude Code edit gate

- **OpenRouter base URL is `https://openrouter.ai/api`, not the plan's
  `https://openrouter.ai/api/v1` (plan defect).** Upstream URLs are built by
  plain concatenation — `${targetBaseUrl}${requestPath}` in
  `proxy.service.ts` — and the OpenAI request path already carries `/v1`
  (`/v1/chat/completions`). With `/api/v1` the upstream URL would be
  `/api/v1/v1/chat/completions`. OpenRouter's documented endpoint is
  `https://openrouter.ai/api/v1/chat/completions`
  (https://openrouter.ai/docs/api-reference/overview), so the base must be
  `https://openrouter.ai/api`. Applied in `liveTargets()`/`useTarget`
  (`tests/live/live.helpers.ts`) and in
  `scripts/gates/claude-code-edit.sh` (`--base-url https://openrouter.ai/api`).
- **`.github/workflows/live.yml` is not in this commit.** The conductor app
  has no Workflows permission, so the one-line env addition
  (`OPENROUTER_API_KEY: ${{ secrets.OPENROUTER_API_KEY }}` on the
  "Run the live suite" step) is attached to the PR description as a patch
  for the owner to apply.
- **`"openrouter"` is a `LiveTarget`, not a `Provider`** — the union type
  lives in `tests/live/live.helpers.ts`; no `src/` type changed. It borrows
  the OpenAI provider: `useTarget` sets `TARGET_API=openai` with the
  OpenRouter base URL and `OPENROUTER_API_KEY`, and restores the real
  `OPENAI_API_KEY`/`OPENAI_API_BASE_URL` for other targets so the borrowed
  credentials can't leak into real `openai` cases in the same process.
- **Forced tool call covers both sources** on the openrouter target:
  OpenAI `tool_choice: "required"` and Anthropic `tool_choice: {"type":"any"}`
  — both map to canonical `"required"`, which the OpenAI adapter sends
  upstream as `"required"` (OpenRouter forwards `tool_choice` per
  https://openrouter.ai/docs/api-reference/overview; Anthropic documents
  `type:"any"` as "must use a tool" at
  https://docs.anthropic.com/en/api/messages).
- **Gate flags from `claude --help` 2.1.311:** `-p`,
  `--permission-prompts none` (denies anything that would prompt),
  `--allowedTools "Edit" "Write" "Bash(npm test)"` (file edits and
  `npm test` only), `--strict-mcp-config` and `--setting-sources local`
  (the temp dir has no `.claude`, so user/project/MCP config can't widen
  the tool set). `ANTHROPIC_API_KEY`/`ANTHROPIC_MODEL` are unset for the
  run so the printed `ANTHROPIC_BASE_URL`/`ANTHROPIC_AUTH_TOKEN` decide
  routing; the auth token is the client-facing proxy token the CLI prints.
- **`OLLAMA_API_BASE_URL` default in the gate:** env-config requires
  `<TARGET>_API_BASE_URL` for the selected target, so the ollama run
  supplies `http://localhost:11434` when the env doesn't set it.
- **Files outside the Files block:** `vitest.config.ts` (added
  `scripts/gates/fixtures/**` to the vitest exclude — the edit-task
  fixture's failing `sum.test.js` is picked up by vitest's default include
  and would break `npm test`), `docs/decisions.md` (this entry),
  `.github/workflows/live.yml` (patch only, see above — not committed).

### Fix round 1 (review of PR #31)

- **Stale live stream case replaced (owner-approved expected-value
  change).** `tests/live/errors.live.test.ts`:
  `"$source → $target stream:true → 501 in source dialect"` →
  `"$source → $target stream:true → 200 stream in source dialect"` —
  asserts status 200, the source's streaming content type (SSE for
  openai/anthropic/gemini, NDJSON for ollama) and a terminal event in the
  source dialect (`data: [DONE]`, `data: {"type":"message_stop"}`,
  last-frame `candidates[0].finishReason === "STOP"`, `done: true`
  NDJSON line), mirroring `tests/integration/stream.test.ts`. Gemini
  still signals streaming in the path — the case uses
  `:streamGenerateContent?alt=sse`. `UNSUPPORTED_CHECKS` removed
  (nothing else used it). The file is outside the task's Files block.
  Owner sign-off: Dorrabb Khan, 2026-10-28 — 501→200 live stream case approved.
- **OpenRouter `streams text` token budget:** the case relied on
  `chatCall`'s 16-token `max_tokens` default, which can truncate before
  a text delta or usage; the `openrouter` target now gets the same 512
  budget as `ollama`. The other openrouter cases (`accepts tool
  definitions`, `forced tool call`) already set explicit budgets.
- **Files outside the Files block (fix round 1):**
  `tests/live/errors.live.test.ts` (expected-value change above),
  `.gitignore` (`!/scripts/gates/fixtures/**` negation after the `*.js`
  rule — the PR's own follow-up note; the gate fixture's `.js` files no
  longer need force-add), `docs/decisions.md` (this entry).

### Edit gate run (owner decision on D3, 2026-10-28)

- **D3 deviation: the PR #31 gate ran on OpenRouter
  `poolside/laguna-s-2.1:free`, not on `qwen3-coder:30b` or
  `qwen/qwen3-coder`.** `scripts/gates/claude-code-edit.sh openrouter
  poolside/laguna-s-2.1:free` → `GATE PASS` in 36 s (Claude Code 2.1.311,
  run on the owner's machine with `CLAUDE_CODE_MAX_OUTPUT_TOKENS=16000`).
  This shows Claude Code completing the edit task through babelgate on a
  real remote model; it does not cover the Qwen models D3 names. What
  was tried:
  - **Local `qwen3-coder:30b`:** doesn't fit the owner's laptop (30 GB
    RAM, no usable GPU, CPU-only Ollama in Docker). Loading it hit a
    global OOM: llama-server reached 17 GB RSS — Ollama's fit check
    projected 7.5 GB host memory and left out the 13.4 GB `CPU_REPACK`
    buffer — and systemd-oomd killed GNOME Shell. The owner has no
    machine large enough, so a local 30B run is not planned.
  - **Local `qwen2.5-coder:7b` (tried as a lighter stand-in):** `GATE
    FAIL` after 500 s. Memory was fine (≥ 13 GB free throughout), but
    CPU prompt processing ran at ~34 tokens/s, so a ~10.5k-token Claude
    Code request takes ~5 min before the first byte; the first call
    hit the 300 s stream idle timeout (D5, unchanged) and the one reply
    that completed emitted its tool call as text in a ```json block,
    not a native tool call (the "local models call tools unreliably"
    risk in the spec). No babelgate defect found.
  - **OpenRouter `qwen/qwen3-coder` (paid):** the owner's key has only
    a small remaining budget. OpenRouter rejected the request before
    the model ran (Claude Code's default 65 536 `max_tokens` exceeded
    the 40 000 tokens the key could afford); `qwen/qwen3-coder:free`
    returns 404 "This model is unavailable for free". babelgate
    forwarded `max_tokens` unchanged, as it should. 16-token live
    requests to the paid model succeed, so a capped rerun
    (`CLAUDE_CODE_MAX_OUTPUT_TOKENS` below the key's budget) may pass.
- **OpenRouter `qwen/qwen3-coder` (the D3 model) also passed:**
  `CLAUDE_CODE_MAX_OUTPUT_TOKENS=8000 scripts/gates/claude-code-edit.sh
  openrouter` → `GATE PASS` in 14 s (Claude Code 2.1.311, owner's
  machine, 2026-10-28).
- **`CLAUDE_CODE_MAX_OUTPUT_TOKENS`** caps Claude Code's requested
  output budget; the gate script passes the caller's environment
  through, so no script change was made. Keys with a spend limit need it.
- **Ollama path: Claude Code gate not run; accepted risk (owner
  decision).** Every route to a capable model on Ollama was blocked:
  local `qwen3-coder:30b` doesn't fit and local `qwen2.5-coder:7b` is
  too slow on CPU (above), and Ollama Cloud needs paid credits
  (`qwen3-coder:480b-cloud` → 400 "retired on July 15, 2026";
  `glm-5.3-flash:cloud` → 400 "Add usage credits"). The cloud runs did
  confirm the error path: upstream 400s reached Claude Code through
  babelgate intact. What the gate checks is covered in two halves:
  Claude Code end to end through babelgate by the OpenRouter pass
  above, and the Ollama adapter against a real Ollama server by the
  live suite (`qwen2.5:0.5b`, nightly in CI). Not covered: Claude Code
  ↔ Ollama on a capable model; rerun `scripts/gates/claude-code-edit.sh
  ollama <model>` when credits or a GPU are available.
- **Local live-suite run, owner's machine, 2026-10-28:** 66 passed,
  24 failed (90). Every `ollama`-target case passed, including all 10
  streaming and tool cases in `stream.live.test.ts`. The 24 failures
  are test-suite defects, not babelgate defects, and go to fix round 2:
  - 8 `anthropic`-target and 8 `gemini`-target cases: the default live
    models are retired upstream (`claude-3-5-haiku-latest` → 404;
    `gemini-2.0-flash` → 404 "no longer available").
  - 4 `openrouter` cases from the `gemini`/`ollama` sources:
    `chatCall` sets no output limit for those dialects
    (`tests/live/live.helpers.ts`), so OpenRouter assumes 65 536 tokens
    and rejects on credit; the `openai`/`anthropic` sources send
    `max_tokens: 16` and pass.
  - 4 `openrouter` "unknown model → 404" cases: OpenRouter answers an
    unknown model with 400 "is not a valid model ID", not 404; the
    expected status is wrong for this target (an expected-value change,
    needs owner approval).
- **Before Task 16 / the release:** the nightly live suite's OpenRouter
  cases need credit on `OPENROUTER_API_KEY`.
- **Gemini target merged without a clean live rerun:** the `gemini`
  chat and stream cases failed only on the free-tier quota (429) and a
  503 "high demand"; `gemini-3.8-flash` itself resolves (the model-list
  cases pass). Run the gemini target live once on a fresh quota or a
  paid tier before the release.
- Owner sign-off: Dorrabb Khan, 2026-10-28 — D3 deviation accepted
  (OpenRouter gate passed on qwen/qwen3-coder; Ollama Claude Code gate
  not run, accepted risk); merging without the Gemini live rerun.

### Fix round 2 (owner live run)

The owner's `npm run test:live` on 2026-10-28 (66 passed, 24 failed) —
every failure a live-suite defect, not a babelgate defect — fixed as:

- **Retired default live models** (`DEFAULT_LIVE_MODELS` in
  `tests/live/live.helpers.ts`; `LIVE_<TARGET>_MODEL` overrides
  unchanged): `anthropic`: `claude-3-5-haiku-latest` → `claude-haiku-5-5`
  (upstream 404 `not_found_error`); `gemini`: `gemini-2.0-flash` →
  `gemini-3.8-flash` (upstream 404 "no longer available"). The README
  live-suite bullet naming the same defaults was updated to match.
- **`chatCall` output limit for the gemini and ollama sources:**
  `generationConfig.maxOutputTokens: 16` and `options.num_predict: 16`
  respectively — with no limit OpenRouter assumes 65 536 tokens and
  rejects on credit (400 "more credits, or fewer max_tokens"). Caller
  `generationConfig`/`options` in `extra` merge over the defaults, so
  explicit budgets still win. Request bodies only; no assertions
  changed.
- **OpenRouter unknown model → 400 (owner-approved expected-value
  change).** `tests/live/errors.live.test.ts` "unknown model" case:
  `404` + `NOT_FOUND_CHECKS` for every target → `400` +
  `INVALID_REQUEST_CHECKS` for the `openrouter` target only (OpenRouter
  answers an unknown model with 400 "is not a valid model ID";
  https://openrouter.ai/docs/api-reference/errors); every other target
  keeps 404 + `NOT_FOUND_CHECKS` unchanged. Not a provider-pair special
  case — a test expectation for a target whose upstream status differs;
  no `src/` change. Owner sign-off: Dorrabb Khan, 2026-10-28 —
  OpenRouter unknown model → 400 approved.
- **Files outside the Files block (fix round 2):** `README.md`
  (live-suite default model names), `docs/decisions.md` (this entry).

## v1.1 Task 16: README, recipes, CHANGELOG, `1.1.0` · OWNER GATE

- **Demo GIF is a marked slot, not a file.** `docs/assets/demo.gif` does
  not exist; the README carries an HTML-comment slot
  (`<!-- OWNER: add docs/assets/demo.gif ... -->`) the owner fills from
  the OpenRouter gate run before merge. No binary and no rendering
  broken image link was committed.
- **CHANGELOG release date confirmed.** `## [1.1.0] - 2026-10-28` is the
  final release date (owner-confirmed in fix round 1). Tag `v1.1.0` and
  `npm publish` with 2FA remain owner steps.
- **OpenRouter base URL documented as `https://openrouter.ai/api`** in
  README and recipes, matching the Task 15 correction — babelgate
  appends `/v1/chat/completions` itself.
- **Known limitations state the D3 deviation plainly:** the Claude Code
  edit gate passed on OpenRouter (`qwen/qwen3-coder`,
  `poolside/laguna-s-2.1:free`), and the Claude Code ↔ Ollama path on a
  capable model (`qwen3-coder:30b`) was never run. README and the
  claude-code recipe say exactly that — they do not claim a local gate
  pass — and they warn that local models may call tools unreliably and
  CPU-only machines can hit `UPSTREAM_STREAM_IDLE_MS`.
- **No live-verification claims for Gemini.** The Gemini target had no
  clean live run (free-tier 429/503), and Gemini/Ollama sources are not
  live-verified — stated in README, CHANGELOG and decisions.
- **`CLAUDE_CODE_MAX_OUTPUT_TOKENS` documented** in the Claude Code
  recipe and README (spend-limited OpenRouter keys reject Claude Code's
  default output budget; the gate passed with 8 000/16 000).
- **Every documented flag, env var and printed line was checked against
  the code** (`src/cli.ts`, `src/config/env-config.ts`,
  `scripts/gates/claude-code-edit.sh`, `tests/live/live.helpers.ts`) and
  the CLI was run locally to confirm the `--help` text and the exact
  `export …` lines it prints.
- **Files outside the Files block:** none.
- **Fix round 1:** CHANGELOG footer gains `[1.1.0]` → compare
  `v1.0.1...v1.1.0` and `[Unreleased]` now compares `v1.1.0...HEAD`; the
  `2026-10-28` release date is final (owner-confirmed, placeholder
  wording removed); README "Running from source" uses `npm ci`.

## v1.1 hotfix 1.1.1 (out of plan): `npx babelgate` crashes on start

- **Bug (owner-reproduced on published 1.1.0):** `cd ~ && npx -y
  babelgate@1.1.0 --help` crashes with `Error: unable to determine
  transport target for "pino-pretty"` thrown from
  `dist/utils/logger.js`. Separately, dotenv 17's
  `◇ injected env (0) from .env // tip: …` banner prints on every start
  and pollutes the CLI's `export` lines.
- **Cause:** `src/utils/logger.ts` configured the `pino-pretty`
  transport whenever `NODE_ENV !== "production"`, but `pino-pretty` is a
  devDependency — absent in an npm/npx install. The Docker image was
  unaffected (`NODE_ENV=production`).
- **Why CI missed it:** every check ran with devDependencies installed,
  so `pino-pretty` always resolved and the packed tarball was never
  exercised the way `npx` runs it (no devDeps, `NODE_ENV` unset).
- **Fix (owner-approved scope, no dependency change):**
  `loggerOptions(env, canResolve)` exported from `src/utils/logger.ts`;
  the pretty transport is used only when not production AND
  `require.resolve("pino-pretty")` succeeds (try/catch), otherwise plain
  JSON to stdout. Level logic unchanged. `dotenv.config({ quiet: true })`
  in `src/config/env-config.ts` (dotenv 17 `quiet`, verified in
  node_modules).
- **Smoke test:** `scripts/ci/smoke-pack.sh` builds, `npm pack`s,
  installs the tarball with `--omit=dev` into a clean dir outside the
  repo, and runs the bin the way npx does: `--help` must exit 0 with the
  usage line and no `injected env`; a real start must answer `/health`
  and print the `export ANTHROPIC_BASE_URL=…` line, also banner-free.
  Wired into `scripts/check.sh` full mode after `npm run build`, so CI
  (which runs `./scripts/check.sh`) covers it.
- **Publish guard (publishing-config change, owner approval flagged in
  the PR):** `prepublishOnly: ./scripts/check.sh` in package.json.
- **Renumbering:** the plan's Task 18 release becomes `1.1.2` (the plan
  file itself is not edited).
- **Files changed (all outside any plan Files block):**
  `src/utils/logger.ts`, `src/utils/logger.test.ts`,
  `src/config/env-config.ts`, `scripts/ci/smoke-pack.sh` (new),
  `scripts/check.sh`, `package.json`, `package-lock.json`,
  `CHANGELOG.md`, `docs/decisions.md`.
- **Owner release steps after merge:** tag `v1.1.1`, `npm publish
  --access public` (prepublishOnly runs the full check + smoke),
  `npm deprecate babelgate@1.1.0`, verify `npx -y babelgate@1.1.1
  --help`. Suggested (not committed — the conductor app has no
  Workflows permission): add a `./scripts/ci/smoke-pack.sh` step before
  the docker job's build in `.github/workflows/release.yml`.

## v1.1 Task 17: full 16-pair streaming × tools matrix

- **Change:** `tests/integration/stream-pairs.test.ts` replaces
  `LAUNCH_PAIRS` with `ALL_PAIRS` (all 16 ordered provider pairs) ×
  {text, tool_call, parallel_tool_calls, after_tool_result} ×
  {stream, non-stream} — 128 cells, all green.
- **Adapter fixes needed: none.** Every cell passed against the
  adapters as shipped on main; the only changes were to the test
  harness itself, which previously supported just the openai and
  anthropic source dialects.
- **Harness additions (same file, inside the Files block):**
  - Source dialects for `ollama` and `gemini`: request builders
    (`toolResultRequest`, `clientRequest`), and `clientJsonReply` /
    `clientStreamReply` parsers (Ollama NDJSON; Gemini SSE parts).
  - Ollama has no `requests.tools` fixture; its `tools[]` is
    OpenAI-shaped (spec §3.4), so the test reuses the recorded OpenAI
    array wrapped in an Ollama-dialect request.
  - Gemini clients request `:streamGenerateContent?alt=sse` — without
    `alt=sse` the wire form is a streamed JSON array (spec §3.3), and
    the matrix asserts the SSE form.
  - `assertToolsForwarded` reads Gemini `tools[].functionDeclarations`;
    `assertToolResultForwarded` reads Gemini `contents[].parts`
    (`functionCall` / `functionResponse`, string results wrapped as
    `{ "content": "<string>" }` per spec §3.4) and Anthropic `tool_use`
    content blocks, and now also pins `tool_result.tool_use_id` to the
    client's call id for the anthropic target.
- **Assertion semantics resolved by the oracle and spec §3.4:**
  - Call ids are not compared for cells touching Gemini: the recorded
    Gemini upstream sends none, so canonical ids are generated and can
    differ from the oracle's; and the Gemini client side treats
    `functionCall.id` as optional on the wire (the Gemini API
    documents `FunctionCall.id` as optional). For cells touching
    Gemini, names/args/count still compare exactly; client-id
    distinctness still asserted wherever the source dialect carries
    ids.
  - `parallel_tool_calls` count is pinned per oracle:
    `PARALLEL_CALL_COUNTS` — openai/anthropic/ollama recorded 2 calls,
    gemini recorded 3 (`sum` × 3). The fixture is authoritative.
- **Follow-up:** the Gemini non-stream encoder (`functionCallPart` in
  `src/transformers/adapters/gemini.tools.ts`) omits `functionCall.id`
  while the stream encoder (`gemini.stream.ts`) sends it; the Gemini
  API documents the field as optional. Aligning the two encoders is a
  follow-up, out of scope for this task.

## v1.1 Task 18: Gemini and Ollama sources live; release 1.1.2

- **Renumbering:** the plan names this release `1.1.1`, but `1.1.1` was
  already shipped as an out-of-plan hotfix (see "v1.1 hotfix 1.1.1"),
  so the Task 18 release is `1.1.2` — `package.json`,
  `package-lock.json` (root entries only) and `CHANGELOG.md`
  (`## [1.1.2]`, compare link added).
- **Live suite:** `tests/live/stream.live.test.ts` sources extended to
  `gemini` and `ollama` for the stream-text and tool-definitions cases,
  against the same targets (local Ollama always; OpenRouter when
  `OPENROUTER_API_KEY` is set). Gemini streams SSE
  (`:streamGenerateContent?alt=sse`); the Ollama source streams NDJSON,
  so the suite gained an NDJSON parse path (`parseWireEvents` wraps each
  line as a data-only event; `postRaw` collects the
  `application/x-ndjson` body, which supertest leaves out of `res.text`).
- **Ollama forced tool call: not expressible.** Ollama's chat API has
  no tool-choice field (`docs/api.md`), so the forced-tool-call case is
  filtered out for the ollama source rather than faked — its tool case
  only asserts definitions are accepted with a well-formed reply, which
  is what the plan asks. Gemini's forced case uses
  `toolConfig.functionCallingConfig.mode: "ANY"` and asserts a
  `functionCall` part with a `name` and an `args` object.
- **Assertion shape:** per-source helpers (`tokenBudget`, `askForWeather`)
  emit each dialect's own field names (`generationConfig.maxOutputTokens`,
  `options.num_predict`, `contents[].parts`); the openai/anthropic cases
  keep their existing assertions unchanged.
- **Files outside the Files block:** `docs/decisions.md` (this entry —
  the task requires recording the deviation here).
- **Owner release steps after merge:** tag `v1.1.2`, `npm publish
  --access public`, verify `npx -y babelgate@1.1.2 --help`.

### Fix round 1 — Ollama-source `stream` default (owner decision 2026-10-29, ships in 1.1.2)

- **Owner decision:** fix the Ollama-source `stream` default in this
  PR. Ollama's `POST /api/chat` streams NDJSON when `stream` is omitted
  (api.md: "stream: if false the response will be returned as a single
  response object"; default true); babelgate's Ollama source only
  streamed on an explicit `stream: true`.
- **Change:** in `toCanonicalRequest`
  (`src/transformers/adapters/ollama.adapter.ts`),
  `request.stream !== false` now maps to canonical `stream: true` —
  omitted or `true` streams, explicit `false` is the only opt-out.
  Nothing else moved: `proxy.service.ts` already streams on canonical
  `stream === true`; `fromCanonicalRequest` still sends an explicit
  `stream` value upstream; no route changes and no provider-pair
  branch.
- **New tests:** `ollama.adapter.test.ts` — omitted `stream` →
  canonical `stream === true`, explicit `stream: false` → no canonical
  stream (the `stream: true` case was already covered).
  `tests/integration/stream.test.ts` — `POST /api/chat` with no
  `stream` field → 200 `application/x-ndjson` ending in `done: true`;
  with `stream: false` → a single `application/json` object.
- **Test expectations updated for the new default** — each adds an
  explicit `stream: false` to keep the single-object path it asserts;
  no assertion was weakened:
  - `tests/integration/pairs.test.ts` — the pair matrix sends
    `{...requests.basic, stream: false}` for the ollama source (was
    `requests.basic` with no flag → previously a JSON object, now a
    stream).
  - `tests/integration/proxy.test.ts` — "Ollama → OpenAI transforms
    ollama request and returns ollama response" sends
    `{...requests.basic, stream: false}` (was `requests.basic`).
  - `tests/integration/stream-pairs.test.ts` — `clientRequest` sends
    `stream: false` for ollama-source non-streaming cells (was: flag
    omitted for all non-streaming cells).
  - `tests/integration/errors.test.ts` — `SOURCE_CALL.ollama` carries
    `stream: false` (was `requests.basic`), keeping the error matrix
    on the non-streaming upstream path it asserts.
  - `tests/live/chat.live.test.ts` — the ollama-source chat round
    trip sends `stream: false` (was: no flag).
  - `tests/live/stream.live.test.ts` — "accepts tool definitions"
    sends `stream: false` for the ollama source (was: no flag);
    "streams text" now *omits* `stream` for the ollama source so the
    live run exercises the documented default, and its stale comment
    was replaced with the api.md cite.
  - `tests/live/errors.live.test.ts` — deliberately unchanged: the
    unknown-model case asserts a 404 in the source dialect, which the
    stream and non-stream paths render identically.
- **Contract snapshot pending owner action:** the four ollama
  request-fixture snapshots in
  `tests/contracts/__snapshots__/fixtures.test.ts.snap` (`basic`,
  `system`, `params`, `multimodal` → canonical) each gain
  `"stream": true`. Only the owner may touch fixtures/snapshots or run
  `vitest -u`; reported via the fix-round STOP for the owner to
  regenerate.
- **Files outside the Files block (fix round):**
  `src/transformers/adapters/ollama.adapter.ts`,
  `src/transformers/adapters/ollama.adapter.test.ts`,
  `tests/integration/stream.test.ts`,
  `tests/integration/pairs.test.ts`,
  `tests/integration/proxy.test.ts`,
  `tests/integration/stream-pairs.test.ts`,
  `tests/integration/errors.test.ts`,
  `tests/live/chat.live.test.ts`,
  `README.md` and `docs/recipes/openai-sdk.md` (stale description of
  the old Ollama-source default),
  `docs/decisions.md` (this entry).
  (`tests/live/stream.live.test.ts` and `CHANGELOG.md` are inside the
  task's Files block.)

## v1.1 follow-ups

### Live anthropic-source chat budget 16 → 512 (2026-10-29)

- `chatCall` in `tests/live/live.helpers.ts` now sends
  `max_tokens: 512` for the `anthropic` source (was 16). The live
  `anthropic → anthropic` chat case intermittently returned empty
  text: claude-haiku-5-5 can spend a 16-token budget on reasoning
  before it emits a text block. This mirrors the existing 512-token
  carve-out `chat.live.test.ts` already applies when the ollama
  target runs a thinking model, and `stream.live.test.ts` applies
  for ollama/openrouter targets.
- Anthropic source only: openai/gemini/ollama defaults stay at 16,
  no assertions changed, and caller-provided `extra` still merges
  over the default. Owner-approved 2026-10-29.

### Gemini non-stream response encoder sends `functionCall.id`
(owner-approved fix for the Task 17 follow-up, 2026-10-29)

- **Resolved:** the Task 17 follow-up above is done. The non-stream
  response encoder (`fromCanonicalResponse` in
  `src/transformers/adapters/gemini.adapter.ts`) now emits
  `functionCall{id, name, args}` — the same shape the stream encoder
  sends — so a Gemini client that echoes `functionResponse.id` back
  gets ids from both streaming and non-streaming replies.
  `FunctionCall.id` is a documented optional field
  (ai.google.dev/api/generate-content#FunctionCall: "If populated,
  the client to execute the functionCall and return the response
  with the matching id").
- **How:** `functionCallPart` in `gemini.tools.ts` gained an
  `{ includeId }` option (default off). `fromCanonicalResponse`
  passes `includeId: true`; `fromCanonicalRequest` keeps the
  default, so the canonical → Gemini *request* wire shape is
  byte-identical — request snapshots unchanged.
- **New tests:** `gemini.adapter.test.ts` — the non-stream response
  encoder carries `functionCall.id`, and the request encoder still
  omits it.
- **Files outside the Files block:**
  `tests/integration/stream-pairs.test.ts` (comment updates only —
  the header, the Gemini `clientJsonReply` comment and the ids-on-
  wire note described the old one-sided encoder; no assertion
  changed), `docs/decisions.md` (this entry).

### README demo GIF (2026-10-29)

- `docs/assets/demo.gif` (32 s, ~229 KB) is now embedded at the top of
  README.md. It shows `claude -p` (Claude Code print mode, like the
  release gate) fixing the gate fixture's failing `sum` test — file
  edit plus `npm test` — through `npx babelgate --preset claude-code`
  running on OpenRouter's free `poolside/laguna-s-2.1:free` model.
- The model's thinking time is cut from the recording (the tape waits
  off-camera for the answer), which the README caption states.
- Re-record with `OPENROUTER_API_KEY=... scripts/demo/record-demo.sh`
  (VHS tape: `scripts/demo/demo.tape`); the script resolves the repo
  root via `git rev-parse --show-toplevel`, so it works from any clone.

## Agent tooling and planning docs renamed llm-proxy → babelgate (2026-10-29)

- **Renamed paths (git mv):** `.devin/skills/llm-proxy-task/` → `.devin/skills/babelgate-task/`,
  `.devin/skills/llm-proxy-review/` → `.devin/skills/babelgate-review/`,
  `scripts/llm-proxy-loop.sh` → `scripts/babelgate-loop.sh`,
  `docs/superpowers/plans/2026-10-2{6,7,9}-llm-proxy-v{1.0.1,1.1,1.2}-plan.md` → the same names with
  `babelgate`, `docs/superpowers/specs/2026-10-26-llm-proxy-roadmap-design.md` →
  `2026-10-26-babelgate-roadmap-design.md`, `docs/superpowers/specs/2026-10-26-llm-proxy-v1.0.1-design.md`
  → `2026-10-26-babelgate-v1.0.1-design.md`. The skills' plan mapping is now
  `babelgate-<version>-plan`; invocations are `/babelgate-task` and `/babelgate-review`; the
  `.claude/settings.json` allow rule is `Bash(scripts/babelgate-loop.sh:*)`.
- **`llm-proxy` → `babelgate` in text repo-wide** — including forward-looking names (`@babelgate/team`,
  `babelgate-team`, `babelgate.yaml` in the roadmap spec) and spec/plan titles.
- **Exceptions kept** (changing them would make the statement false or rewrite history):
  `docs/decisions.md` entries before this one and `CHANGELOG.md`; lines that describe the rename itself
  or the npm-name collision (v1.1 spec "renamed from `llm-proxy`", F8 "The npm name `llm-proxy` belongs
  to another project", the v1.1 plan's Task 1 rename-scope lines and header note, the roadmap spec's open
  question about "llm-proxy" being a crowded name); the v1.0.1 plan's historical task text (NOTICE name,
  `github.com/dorrabbkhan/llm-proxy`, the `does-not-exist-llm-proxy` model name in its live-test step).
- **Local paths:** the conductor's prompt/output directory is now `~/babelgate-conductor` and the local
  clone path `~/babelgate` (CLAUDE.md, CONDUCTOR-SETUP.md, `.claude/commands/`, `devin.sh`).
- **`tests/live/errors.live.test.ts`:** `UNKNOWN_MODEL` input `'does-not-exist-llm-proxy'` →
  `'does-not-exist-babelgate'` — an input model name, not an expected value; nothing else in the file changed.
- **Conductor/Devin setup fixes (v1.2 session problems):**
  - `scripts/conductor/devin.sh`: output dir `~/babelgate-conductor`; the default repo root is resolved
    from the script's own location (`git -C "$(dirname "$0")" rev-parse --show-toplevel`), not a
    hard-coded home path.
  - `scripts/conductor/notify.sh`: notification title "babelgate conductor".
  - `scripts/babelgate-loop.sh`: state dir `babelgate-loop`; falls back to `${TMPDIR:-/tmp}` when
    `${XDG_RUNTIME_DIR}` is unset or not writable (Devin's read-only XDG_RUNTIME_DIR killed every v1.2 watch).
  - `.claude/commands/{conduct,run-plan,inbox}.md`: this Claude Code version numbers command arguments
    from `$0`; each file gained an `Arguments as typed: $ARGUMENTS` line and updated argument hints.
  - `.devin/skills/babelgate-review/SKILL.md`: step 6 notes the review session runs as the
    babelgate-conductor GitHub App (not the owner's account); step 4 allows `package-lock.json` only when
    the task's Files block lists `package.json`/`package-lock.json`, else a lockfile change FAILs.
  - `docs/conductor/standing-notes.md` gained a Devin-sandbox paragraph (npm cache EROFS, XDG_RUNTIME_DIR).
  - Added `docs/conductor/notes/v1.2/task{2,4,5}.md` per-task conductor notes.

## v1.2 Task 1: behaviour-neutral refactor — registry, explicit inputs, split proxy.service

- **Moved code** (spec §3.1, G7): `buildAuthHeaders` → `authHeaders(entry)` in
  `src/routing/registry.ts`; the glob matcher (`globToRegExp` → `globMatch`) →
  `src/routing/rules.ts` (re-exported from `utils/model-map.ts` so existing
  imports keep working); the non-streaming chat body → `src/services/chat.service.ts`;
  the streaming body → `src/services/chat-stream.service.ts`; the model-list body →
  `src/services/models.service.ts`. `proxy.service.ts` keeps the provider-path
  pre-check, route match on `config.sourceApi`, the Gemini unsupported-method check,
  decode + schema validation, the empty-path-model check, `count_tokens`, `planRoute`
  and dispatch.
- **`toClientFacing` moved to `src/services/attempt-targets.ts`**, not kept in
  `proxy.service.ts`: all three services need it and keeping it in the entry file
  would have created a `proxy.service` ↔ services import cycle. `attempt-targets.ts`
  also gained `canonicalForTarget` — the canonical copy carrying the routed model
  and the target entry's `contextWindow` (spec §3.1: unset → field unset; the
  decoded request is never mutated).
- **`Config` → `GatewayConfig` / `EnvConfig`** (spec §3.1): `getConfig()` returns
  `GatewayConfig`; `loadConfig()` returns `EnvConfig`, which keeps the v1.1 fields
  (`targetApi`, `targetApiKey`, `targetBaseUrl`, `modelMap`, `targetContextWindow`)
  so `env-config.test.ts` is untouched. **`sourceApi` stays on `GatewayConfig` as a
  temporary field** — Task 2 removes it for request-path detection.
- **Env-only mode** builds one `ProviderEntry` named after `TARGET_API` (also
  `routing.defaultProvider`); `MODEL_MAP` entries become ordered `RouteRule`s to
  it — identical resolution order to v1.1's `applyModelMap`.
- **Scope limits kept:** `planRoute` implements spec §3.3 steps 3–4 only (rule
  match, then default — explicit/alias/`when`/`fallback` are Task 3);
  `attemptTargets` tries `plan.targets[0]` only and rethrows (Task 5 adds
  fallback); the model list serves only the default provider (Task 6 merges).
- `index.ts` startup log is `{port, defaultProvider, providers: names()}` — the
  API key is never logged.
- **Files outside the Files block:** none.

## v1.2 Task 2: detectSource — all formats on one port, SOURCE_API retired

- **Step 0 evidence (spec §3.2):** `anthropic-version` is unconditional, not
  tied to auth or endpoint — `@anthropic-ai/sdk@0.132.1`
  `node_modules/@anthropic-ai/sdk/client.js:842` puts
  `'anthropic-version': '2023-06-01'` in the default header object every
  request builds. Claude Code's gateway docs likewise list
  `anthropic-version` among the headers Claude Code includes on API
  requests (https://code.claude.com/docs/en/llm-gateway-protocol, read
  2026-10-30). The spec's `x-api-key`/`Authorization` tie-break is
  therefore not needed; `GET /v1/models` resolves to anthropic iff the
  header is present.
- **`detectSource(method, path, headers)`** in `src/routing/detect-source.ts`
  is pure — it scans `PROVIDER_ROUTES` for every provider matching
  method + pathPrefix; `anthropic-version` selects anthropic only among
  matches, otherwise the first match wins. `detectSourceMiddleware()`
  replaced `resolveSource()` at the same mount point (before the body
  parser and auth) so their errors render in the detected dialect.
  `ProxyRequestOptions.source?: Provider` carries it to `proxyRequest`;
  undefined → null → 404. `GatewayConfig.sourceApi` removed.
- **`SOURCE_API` retired:** `loadConfig()` requires only `TARGET_API`
  (message now `"TARGET_API environment variable is required"`); a set
  `SOURCE_API` is never validated — `INVALID_API` included — and lands
  in `EnvConfig.deprecatedEnv`; `getConfig()` logs the spec's one
  `warn` line. `cli.ts` presets no longer emit `SOURCE_API`; export
  lines come straight from `args.preset` (`presetForSource` deleted).
- **Named expected-value changes (owner approval), old → new:**
  - `claude-code.test.ts` `"count_tokens on a non-anthropic source is 404"`
    → `"count_tokens is answered whatever the configured target"`: 404 →
    200 + `x-babelgate-token-estimate: true`, still no upstream call.
  - `env-config.test.ts` required-vars message:
    `"SOURCE_API and TARGET_API environment variables are required"` →
    `"TARGET_API environment variable is required"`.
  - `env-config.test.ts` `"should throw error when SOURCE_API is not a
    valid provider"` → `"SOURCE_API is ignored and reported as
    deprecated"`: throw → success, `deprecatedEnv` `["SOURCE_API"]`.
  - `env-config.test.ts`: five `expect(config.sourceApi)` lines removed.
  - `cli.test.ts`: `SOURCE_API` dropped from the two `presetEnv` expected
    objects; override list `["SOURCE_API","TARGET_API","MODEL_MAP",
    "UPSTREAM_TIMEOUT_MS"]` → `["TARGET_API","MODEL_MAP",
    "UPSTREAM_TIMEOUT_MS"]`.
  - `resolve-source.test.ts` deleted; its four path cases carried into
    `detect-source.test.ts`; `"never throws when the config is broken"`
    dropped (detectSource reads no config).
- **Approved by the owner, conductor escalation option A:**
  - `pairs.test.ts` GET /models: `source === "anthropic"` now sends
    `anthropic-version: 2023-06-01` (assertions unchanged).
  - `pairs.test.ts` `"returns 404 when path does not match source
    provider"` deleted (spec §3.8: other formats' paths now answer; 404
    coverage stays in `"returns 404 for GET chat paths"` and
    `proxy.test.ts` `"returns 404 for unmapped paths"`).
  - `proxy.service.test.ts`: each `proxyRequest()` call passes
    `{ source: "<provider>" }` matching its path; assertions unchanged;
    dead `process.env.SOURCE_API` lines removed.
- **Approved by the owner, conductor escalation option A
  (2026-10-30):** `detectSource` reads no config, so errors on
  `/v1/chat/completions` now render in the openai dialect (spec §3.2).
  - `src/app.test.ts` `"returns 413 for bodies over MAX_BODY_SIZE"`:
    `error.code` `"PAYLOAD_TOO_LARGE"` → `"request_too_large"`.
  - `src/app.test.ts` `"rejects proxy requests with 401 when key is set
    and missing/wrong"`: `error.code` `"UNAUTHORIZED"` →
    `"authentication"`. No other assertion in that file changes.
- **Deviation from spec §3.2 tie-break (owner-requested 2026-10-30):**
  `GET /v1/models` resolves to anthropic when `anthropic-version` OR
  `x-api-key` is present (header names case-insensitive, any value);
  the spec's fallback "`x-api-key` present AND `Authorization` absent
  → anthropic" becomes "`x-api-key` present → anthropic", because
  Claude Code ≥ 2.1.248 sends both credential headers on discovery.
  Evidence: the Claude Code gateway docs ("Model discovery → Request
  and response",
  https://code.claude.com/docs/en/llm-gateway-protocol, read
  2026-10-30) list only `Authorization`, `x-api-key` and
  `ANTHROPIC_CUSTOM_HEADERS` on `GET /v1/models?limit=1000` — no
  `anthropic-version` — while OpenAI SDKs authenticate with
  `Authorization: Bearer` only.
- **Files outside the Files block:** `tests/integration/pairs.test.ts`,
  `src/services/proxy.service.test.ts` and `src/app.test.ts` (the
  owner-approved adaptations above); `.env.example` and
  `src/transformers/adapters/index.ts` (comment-only) — both
  owner-requested 2026-10-30.

## v1.2 Task 3: rules and the full `planRoute`

- **Spec §3.3 complete:** `planRoute` now resolves explicit
  `provider/model` → alias → rules (`match` + `when`) → default.
  `parseTarget` (in `rules.ts` per the file map) splits on the first
  `/` only, and only when the prefix is a registered provider name —
  case-sensitive — and the rest is non-empty, so model names may carry
  `/` and `:`. `targets` is the matched target plus its `fallback`
  list in file order; explicit, alias and default plans carry one
  target. `proxy.service` computes `estimateInputTokens` once, shares
  it between `count_tokens` and routing, and passes
  `new Set(registry.names())` as the provider-name set.
- **`applyModelMap` kept** (the plan's Files block says remove it):
  removing it would delete three existing assertions in
  `model-map.test.ts`, which Step 5 says stay unchanged; owner
  decision, conductor escalation option 2A (2026-10-31): keep it for
  now; remove it in a later cleanup task, where the owner approves
  deleting the three `model-map.test.ts` cases. Nothing routes
  through it —
  `MODEL_MAP` becomes `RouteRule`s in `env-config` (Task 1) and
  `planRoute` matches on them directly. `git diff main --
  src/utils/model-map.test.ts` is empty.
- **Review Focus 4 pinned on the plan's exact path:** the named test
  uses `POST /v1beta/models/ollama%2Fqwen3:generateContent`
  (non-streaming), asserting the Ollama upstream receives `qwen3` and
  the reply's `modelVersion` is `ollama/qwen3`. A streamed twin
  (`:streamGenerateContent`, JSON-array elements) is kept as an extra
  case.
- **Files outside the Files block:** `src/transformers/adapters/
  gemini.adapter.ts` — `fromCanonicalResponse` now emits
  `modelVersion: response.model`. The named Review Focus 4 test can
  only observe the reply model through `modelVersion`, the field the
  real API returns on every `GenerateContentResponse` and our stream
  encoder already sends on every element; the non-streaming encoder
  simply lacked it. Round-trip and fixture contracts are unaffected
  (`toCanonicalResponse` ignores the field). Approved by the owner,
  conductor escalation option 1A (2026-10-31): a named exception to
  the Global Constraint 'adapters do not change' — the Review Focus 4
  test needs the reply model, and `modelVersion` is the documented
  output field (Google `GenerateContentResponse`; recorded fixture
  `tests/fixtures/streams/gemini/max_tokens.nonstreaming.json`).

## v1.2 Task 4: YAML config, schema, discovery, routing table

- **`yaml@2.9.1`** added via `npm install yaml@^2` (latest 2.x, zero
  dependencies — D6, owner gate). `package-lock.json` also records the
  root `"bin": {"babelgate": "dist/cli.js"}` entry — npm's own
  normalization of the existing package.json field, not a hand edit.
- **`setConfigPath` lives in `env-config.ts`**, not `yaml-config.ts`:
  the Produces block does not pin a file, it feeds `getConfig()`'s
  discovery, and `resetConfig()` clears it alongside `_config` so tests
  start clean. `resolveConfigPath`, `loadYamlConfig` and
  `ignoredEnvKeys` are in `yaml-config.ts` per the file map.
- **`getConfig()` warns only when `ignoredEnvKeys` is non-empty**
  (spec: "one startup warn naming those that are set" — nothing set,
  nothing to name), same pattern as the `deprecatedEnv` warn.
- **Duplicate keys surface through `parseDocument({uniqueKeys: true})`**
  `doc.errors`; the message embeds the offending line, so
  `duplicate-map-key.yaml` and `duplicate-alias.yaml` both name their
  key (`default`, `fast`). The spec's "duplicate alias" is therefore a
  YAML-level error, not a separate registry check.
- **Extra fixtures beyond the plan's pinned list** (new files only,
  nothing existing touched): `missing-key-field.yaml` covers the spec
  §3.5 schema rule "`api_key_env` required unless type is ollama" — the
  plan's eight invalid files map the six named startup errors but not
  this schema violation; `discovery/babelgate.yaml` gives the
  `./babelgate.yaml` discovery step a `cwd` to find.
- **Files outside the Files block:** none.

## v1.2 Task 5: Fallbacks, `x-babelgate-*` headers, route log line

- **`Hop` moved to `routing/route-log.ts`** and re-exported from
  `services/attempt-targets.ts`: the spec §3.4 `hops` shape belongs to
  the log record, and keeping it in routing avoids a
  routing → services import (`route-log.ts` would otherwise import a
  service for one type). `AttemptResult.hops` and the existing tests
  are unaffected.
- **`ctx.hops` out-param on `attemptTargets`**: the plan pins hops in
  the route log record but `AttemptResult` exists only on success —
  the loop fills a caller-provided array (the same array it returns),
  so services can emit the §3.4 record on failure too ("one info line
  per chat request": the failing record has `hops` and no `winner`,
  which is why `winner?` is optional).
- **Failed-hop `status`** is `err.upstreamStatus` on `http_error`
  hops only — timeouts and transport failures carry no status, per the
  record's `status?` field.
- **A pre-upstream failure is not a hop**: `hopOutcome` returns
  `undefined` for non-`UpstreamError`s (validation/transform/encode),
  so the attempt is not recorded in `hops` — the request never left.
  It still fails immediately with `x-babelgate-attempts` per the
  plan's "else, and on the last target" rule.
- **`responseHeaders` is attached only to `ProxyError`s**: a non-proxy
  error thrown out of the loop keeps no headers (the client-abort path
  rethrows before that point anyway, per the plan's signal-first
  ordering).
- **Gateway tests write a temp YAML** at
  `tests/integration/.tmp-gateway.yaml` (deleted in `afterEach`):
  `tests/fixtures/config/` is the fixture oracle and the Files block
  names no new fixtures; `BABELGATE_CONFIG` + `resetConfig()` load it.
- **`401 → no fallback` expects client status 502**, not 401: the §3.3
  credentials rule renders "upstream rejected the proxy's key" as
  `upstream`/502 in every client dialect — a 401 would wrongly blame
  the client's own key. The pinned assertions (one attempt, header) are
  unchanged.
- **Files outside the Files block:** `src/services/proxy.service.test.ts`
  — the "logs token usage metrics on completion" case asserted the
  pre-§3.4 "Request completed" fields (`targetApi`, `model`,
  `upstreamDurationMs`), which the spec-pinned `RouteLogRecord`
  replaces; the assertion now checks the same metrics in the new
  shape. No expected value loosened — `inputTokens`/`outputTokens`/
  `finishReason` assertions are identical.

## v1.2 Task 6: Merged model list and cache

- **Merge order follows spec §3.6 verbatim:** aliases as bare names,
  then the default provider's models bare, then every other
  provider's models as `<provider>/<model>` — ids prefixed on the
  canonical list before the single source-adapter encode, so Gemini
  clients see `models/<provider>/<model>`. First occurrence wins on a
  duplicate id (checked on the final emitted id). Glob routes are
  never listed.
- **`createModelListCache(ttlMs = 60_000, now = Date.now)`** returns a
  `{get, set, clear}` cache keyed on provider name + base URL;
  `proxyModelList` uses a module-level instance, `resetModelListCache()`
  clears it for tests. Fresh strictly inside the TTL: an entry fetched
  at t is served at t + 59 999 and refetched at t + 60 000. Successful
  fetches only — a rejected fetch leaves no entry, so the next call
  refetches. No `NODE_ENV` special-casing and no test bypass.
- **All-providers-fail returns the default provider's error through
  the same `toClientFacing` path as v1.1** — same status and dialect,
  no `x-babelgate-partial` header. With one provider and no aliases
  the merged list is byte-identical to the v1.1 list (verified by the
  unchanged existing model-list tests).
- **Failed-provider warn line** carries `{requestId, provider,
  outcome, status?}` — `outcome` via `hopOutcome` ("http_error" /
  "timeout" / "transport", "error" for a non-upstream failure) and
  `status` only for HTTP errors. No keys, no body text.
- **`tests/mocks/upstreams.ts` needed no changes**: Task 5 already
  added `GET ${OPENAI2_BASE_URL}/v1/models`, which the merged-list
  tests reuse as the second OpenAI-type provider.
- **Existing test file change**: `tests/integration/gateway.test.ts`
  (inside this task's Files block) gained a `resetModelListCache()`
  call in its file-level `beforeEach` — the module-level cache would
  otherwise let a list cached by one case mask a later case's dead
  provider. No existing assertion or expected value changed.
- **`src/services/proxy.service.ts`, listed under Modify in the Files
  block, needed no change**: `proxyModelList`'s signature and the
  dispatch were already what §3.6 requires.
- **Files outside the Files block:** none.

## v1.2 Task 7: CLI --config flag and endpoints block

- **"With a config file loaded" (§3.7) means any resolved file, not only
  `--config`**: `main` runs `resolveConfigPath(args.config, process.env,
  process.cwd())` before `startServer`, so `--target`, `--model` and
  `--base-url` also fail ("defined by the config file", exit 1) when the
  file comes from `BABELGATE_CONFIG` or `./babelgate.yaml`. `parseCliArgs`
  covers the explicit `--config` combination only, since it is pure.
- **Config mode is a parameter, not a global**: `presetEnv` and
  `overriddenKeys` take a third optional `configMode` argument (default
  `false`, so every existing call keeps its signature and behaviour).
  With `configMode` the only flag that maps to env is `--port` → `PORT`
  (§3.5 applies `PORT` with YAML); presets set no routing env and the
  "no --model given" hint is suppressed.
- **With a config file, `--preset` only selects the export lines**
  (§3.7): `clientInstructions` is unchanged; in config mode the preset
  contributes no env values, and `main` still prints its `export` lines
  after start. Without a preset, `main` prints `endpointLines(port)` then
  `formatRoutingTable(getConfig())` on stdout — `index.ts` also logs the
  table via pino, so it appears twice; intentional per §3.5/§3.7.
- **Files outside the Files block:** `docs/conductor/notes/v1.2/task8.md`
  (conductor note, added at the owner's request on PR #50): the Gemini
  endpoint line `…/v1beta` is checked against the Gemini SDK docs in
  Task 8 and changed only if the SDKs append the API version themselves.

## v1.2 Task 8: Examples, recipes, README, GPU runbook

- **Gemini endpoint line changed to `http://localhost:<port>`** (owner
  decision, 2026-11-02, PR #50 / `docs/conductor/notes/v1.2/task8.md`):
  the check confirmed every current Gemini SDK appends the API version
  to its base URL itself, so the §3.7 `…/v1beta` line would produce
  `…/v1beta/v1beta/…` → 404 when pasted into an SDK. Evidence (checked
  2026-11-02):
  - `@google/genai` JS (SDK_VERSION 2.32.0):
    `src/_api_client.ts` `getRequestUrlInternal` builds
    `[baseUrl, apiVersion].join('/')` and `constructUrl` appends the
    path — `apiVersion` defaults to `v1beta` for the Gemini API
    (`GOOGLE_AI_API_DEFAULT_VERSION`), so `httpOptions.baseUrl` must be
    the bare host. `models.generateContent` then calls
    `POST <baseUrl>/v1beta/models/<model>:generateContent`.
    <https://github.com/googleapis/js-genai/blob/main/src/_api_client.ts>
  - `@google/generative-ai` 0.24.x (the older SDK, in
    `node_modules`): `url = ${baseUrl}/${apiVersion}/${model}:${task}`,
    same composition.
  - `google-genai` Python: `_api_client.py::_build_request` joins
    `base_url` with `f'{api_version}/{path}'` (`api_version='v1beta'`
    for the Gemini API) whenever `api_key` is set. Caveat: a custom
    `base_url` *without* `api_key` is used verbatim (no path appended —
    the documented gateway-proxy mode; `force_append_path` in
    python-genai PR #1701). babelgate docs always show a key, so the
    versioned path is appended.
    <https://github.com/googleapis/python-genai/blob/main/google/genai/_api_client.py>
- **`src/cli.ts` and `src/cli.test.ts` are outside Task 8's Files
  block**, changed per that owner decision: `endpointLines` Gemini line
  `…/v1beta` → bare port, and the `"endpoint lines"` test's expected
  string updated (still an exact `toEqual` match). This departs from
  spec §3.7's literal `Gemini …/v1beta` wording; the spec itself is
  unchanged per the owner's instruction.
- **`examples/multi-provider.yaml` is the spec §3.9 "Ollama + OpenRouter
  + Anthropic + aliases" shape** — two aliases (`fast`, `smart`) and
  three routes so each provider is reachable by glob as well as
  explicitly. `openrouter` `base_url` is `https://openrouter.ai/api`
  (not `/api/v1`): babelgate joins `base_url` + `/v1/…`, matching the
  gate script's comment and `docs/recipes/claude-code.md`.
- **Provider table rows labelled "live-tested"** are OpenRouter (the
  v1.1/v1.2 release gate ran `qwen/qwen3-coder` through it) and Ollama
  (launch target, nightly live suite); all others are "from provider
  docs" with the doc URL and the 2026-11-02 check date, per the plan.
- **README edits beyond the new section** are the lines the v1.2
  behaviour made false: `SOURCE_API` marked deprecated, env-only rows
  tagged "env-only", the "one pair per instance" bullet replaced by the
  §2.2 limitations (no hot reload, no overall deadline), the
  source-detection step rewritten, and the CLI usage block synced to
  `--help`.
- **Files outside the Files block:** `src/cli.ts`, `src/cli.test.ts`
  (owner decision above). Everything else is inside it.

## v1.2 Task 9: Live-suite gateway cases

- **`useYamlConfig(yaml)` in `tests/live/live.helpers.ts`** writes the
  YAML to a `mkdtemp` dir, sets `BABELGATE_CONFIG` and calls
  `resetConfig()`; the returned cleanup restores the previous
  `BABELGATE_CONFIG`, resets the config cache again and removes the
  temp dir. `BABELGATE_CONFIG` (not `--config`/`setConfigPath`) drives
  discovery so the in-process `app` picks the file up on the next
  request — a live YAML overrides every `useTarget()` env.
- **The OpenRouter case is wrapped in
  `if (process.env.OPENROUTER_API_KEY)`**, matching the live suite's
  conditional-inclusion convention (`liveTargets()`) — no `.skip`,
  `skipIf` or `runIf` anywhere, and a console line reports the skip.
- **Catch-all rule `*` → `ollama/<LIVE_OLLAMA_MODEL>`** (not the bare
  `default:`) answers the short-prompt half of the long-context case,
  so the requested model name never has to exist on the Ollama host.
- **The dead provider is `type: openai` on `http://127.0.0.1:9`** with
  a dummy `api_key_env` (`BABELGATE_LIVE_DEAD_KEY`) — connection
  refused is a transport failure, fallback-eligible; `x-babelgate-*`
  headers assert provider `ollama` and `attempts: 2`.
- **Not run locally**: no Ollama on this machine; per the plan the
  owner runs `npm run test:live` and pastes the summary in the PR.
- **Files outside the Files block:** none.

## v1.2 Task 10: Release gates · OWNER REVIEW

- **`scripts/gates/claude-code-edit.sh` is outside the Files block**,
  changed per the plan's Gate 2 instruction ("if the gate script cannot
  pass `--config` through, extend it in this task"): it could not — the
  CLI rejects `--target`/`--model`/`--base-url` with a config file — so
  a `config <path-to-yaml> [model-label]` mode now runs
  `node dist/cli.js --config <path> --preset claude-code --port <port>`.
  The `ollama` and `openrouter` modes are unchanged; health wait,
  export-line parsing, `claude` invocation, output lines and
  `GATE PASS`/`GATE FAIL` are identical. Verified offline:
  `--config examples/claude-code-hybrid.yaml --preset claude-code`
  serves `/health` and prints the `export ANTHROPIC_BASE_URL=` /
  `export ANTHROPIC_AUTH_TOKEN=` lines the script greps (dummy
  `OPENROUTER_API_KEY`, 2026-11-02); `bash -n` clean, `shellcheck` not
  installed in this environment. `CLAUDE_CODE_MAX_OUTPUT_TOKENS` is not
  unset anywhere in the script and reaches `claude`.
- **`docs/gates/gpu-ollama.md` corrections (static read):** the host
  prep now pulls `qwen2.5-coder:7b` as well — Gate 2's
  `claude-*haiku*` route targets it with **no fallback** — and disk
  headroom is ~30 GB; a VRAM note covers both models staying resident.
  New sections give the exact commands for Gate 2 (config mode; needs
  Ollama at the YAML's hard-coded `http://localhost:11434` with both
  models, plus `OPENROUTER_API_KEY`; provider per request visible via
  `x-babelgate-provider` / the route log line) and Gate 3
  (`GEMINI_API_KEY` + reachable Ollama).
- **No gate has been run.** Gate runs are owner-only (Global
  Constraints) and this environment has no GPU, no Ollama and no
  OpenRouter/Gemini key — results below are placeholders for the owner
  to fill in on this branch.
- **Files outside the Files block:** `scripts/gates/claude-code-edit.sh`
  (reason above) and `docs/conductor/notes/v1.2/task11.md` — the
  conductor note telling Task 11 to flag the pending gates in its PR
  body (owner decision above). `docs/decisions.md` and
  `docs/gates/gpu-ollama.md` are inside it.
- **Fix round 1:** `config` mode now prints a routing summary after the
  Claude Code run — request counts by `winner` and `reason`, plus the
  multi-hop (fallback) count, parsed from the JSON route log lines
  (`NODE_ENV=production` on the spawned babelgate; `ollama`/`openrouter`
  modes unchanged). It replaces the runbook's tail-the-log recipe: the
  temp dir is deleted on exit. Arg validation order was also restored
  (usage/exit 2 before key and file checks) and `config` resolves a
  relative YAML path against the caller's cwd. `NODE_ENV=production` in
  config mode also turns off the dev-only canonical schema validation
  (src/services/chat.service.ts:115, models.service.ts:212) and enables
  production error-detail hiding (error-handler.ts:107), so config-mode
  gate runs use production behaviour while the `ollama`/`openrouter`
  modes keep the default — accepted because the route log must be JSON
  to summarise.

### Gate results — Gate 3 PASS; Gates 1–2 deferred to v1.3

The owner deferred the gate runs to release time (2026-11-02, PR #53,
no GPU host yet): the gates block the `v1.2.0` tag, not this PR, and
the results below are recorded before tagging.

- **Gate 1 (Claude Code ↔ Ollama GPU):** `DEFERRED to v1.3` (owner
  decision, 2026-11-03 — no GPU host; not run for v1.2.0) —
  `scripts/gates/claude-code-edit.sh ollama qwen3-coder:30b`;
  Claude Code version `<version>`, model `<model>`, GPU `<gpu>`,
  duration `<duration>`, cost `<cost>`, date `<date>`.
- **Gate 2 (Claude Code ↔ hybrid config):** `DEFERRED to v1.3` (owner
  decision, 2026-11-03 — no GPU host; not run for v1.2.0) —
  `scripts/gates/claude-code-edit.sh config examples/claude-code-hybrid.yaml`;
  Claude Code version `<version>`, providers used `<winner counts from
  the script's routing summary>`,
  duration `<duration>`, cost `<cost>`, date `<date>`.
- **Gate 3 (Gemini live):** `PASS` (owner run, 2026-11-03) —
  `GEMINI_API_KEY=<key> OLLAMA_API_BASE_URL=<url> npm run test:live`,
  on `main` at `519f8e0`, Gemini paid tier, model `gemini-3.8-flash`,
  local CPU Ollama (Docker) `qwen2.5:0.5b`. `gemini`-target cases
  passed: 16 / 16, 0 failed — chat round trip ×4, `stream:true` → 200
  stream ×4, model list ×4, unknown model → 404 ×4 (sources openai,
  anthropic, gemini, ollama). Whole suite: 90 passed / 11 failed; all
  11 failures are on the `openrouter` target (not part of this gate):
  openrouter.ai returned HTTP 504 "The operation was aborted" and 429
  "Provider returned error" for `qwen/qwen3-coder` (the owner's
  OpenRouter account has no paid credits); babelgate rendered them
  correctly in each source dialect.
  Confirmed upstream: after the owner added OpenRouter credit (account was `is_free_tier: true`), an
  OpenRouter-only re-run on `main` (`npx vitest run --config vitest.live.config.ts -t "openrouter"`,
  2026-11-03) passed 44 / 44 openrouter cases (57 others skipped by the filter).
  Earlier attempts not counted as
  gate runs: free-tier key rate-limited (5 RPM, 504s); run 1 on the
  paid key 91 / 10 — two stale live tests (anthropic-source model list
  without `anthropic-version`; 16-token budget spent on thinking by
  `gemini-3.8-flash`, confirmed directly against Google: `MAX_TOKENS`,
  `thoughtsTokenCount 11`), fixed in PR #55.

## v1.2 Task 11: CHANGELOG, roadmap, 1.2.0 · OWNER GATE

- **Release gates still `PENDING — owner run`.** The Task 10 entry above
  records all three gates (Claude Code ↔ Ollama GPU, Claude Code ↔
  hybrid config, Gemini live) as `PENDING` — deferred to release time by
  the owner (2026-11-02, PR #53, no GPU host yet). They block the
  `v1.2.0` tag, not this PR: the PR body lists each pending gate with
  its runbook command under "Release gates pending — tag blocked", and
  the PENDING lines, CHANGELOG and roadmap are left factual — no gate
  results claimed, nothing removed or reworded.
- **Version `1.2.0`** set in `package.json` and the two root
  `"version"` entries of `package-lock.json` only (per the Files block);
  dependency versions untouched.
- **CHANGELOG `## [1.2.0] - 2026-11-03`** with the plan's sections —
  Added (one port for all formats, routing, aliases, `min_input_tokens`,
  fallbacks, merged model list, `babelgate.yaml`, `--config`,
  `x-babelgate-*` headers), Changed (other formats' paths answer instead
  of 404; `count_tokens` answered whatever the target), Deprecated
  (`SOURCE_API`, removed in 2.0), Known limitations (spec §2.2: no hot
  reload, no overall deadline, no `/api/show`/`/api/version`/
  `/api/generate`). The date is the PR date; the tag lands after the
  owner records the gate results.
- **Roadmap status line** per the plan: "v1.2 released … Next: v1.3",
  Last revised 2026-11-03.
- **Files outside the Files block:** none.
- **Release gates at tag time (owner decision, 2026-11-03).** Gate 3
  PASS (recorded in the Task 10 entry). Gates 1 and 2 (Claude Code ↔
  GPU Ollama `qwen3-coder:30b`; Claude Code ↔
  `examples/claude-code-hybrid.yaml`) were not run: the owner deferred
  them to v1.3 (no GPU host) and releases `1.2.0` without them. The
  tag is no longer blocked by gates. Runbook for the next release:
  `docs/gates/gpu-ollama.md` (rented GPU host, ≥ 24 GB VRAM — ≥ 32 GB
  recommended for Gate 2 — over an SSH tunnel).
- **Extra end-to-end evidence (not a release gate).** Owner run,
  2026-11-03, on this branch: `scripts/gates/claude-code-edit.sh
  openrouter` → `GATE PASS` — Claude Code 2.1.317, `qwen/qwen3-coder`
  on OpenRouter, duration 19 s. Claude Code fixed the edit-task
  fixture through babelgate 1.2.0 and the fixture's `npm test` passed.
  This is the v1.1 OpenRouter edit gate, not Gate 1 or 2 (both remain
  deferred to v1.3).

## v1.2 follow-ups

### Live suite: gate 3 fixes (2026-11-03)

Owner-approved 2026-11-03 (conductor conversation). Fixes found by
Release Gate 3 (v1.2 plan Tasks 10/11): the owner's paid-Gemini live
run scored 91 pass / 10 fail. Two causes, both fixed under
`tests/live/` only — no `src/` changes, no fixture or snapshot
changes, no assertion removed or weakened.

- **A — the anthropic-source model list must identify itself as
  Anthropic.** All five `'anthropic' → <target> model list` cases
  failed with `expected undefined to be 'model'` at
  `tests/live/live.helpers.ts:315` (`body.data[0].type`). Since v1.2
  Task 2, `src/routing/detect-source.ts` treats `GET /v1/models` as
  anthropic only when the request carries `anthropic-version` or
  `x-api-key` (spec §3.2); the live case sent a bare GET, which is
  answered in OpenAI format (in v1.1 `SOURCE_API` decided the format,
  so the case passed then). Real Anthropic clients always send one of
  those headers (Anthropic SDK: `anthropic-version`; Claude Code:
  `x-api-key`), so the `chat.live.test.ts` model-list case now sets
  `anthropic-version: 2023-06-01` when `source === 'anthropic'`.
  Other sources are unchanged.
- **B — 512-token budget for the `gemini` target (thinking model).**
  Five gemini-target cases failed: `openai`/`gemini`/`ollama → gemini`
  chat round trip (`expected '' to be truthy`,
  `chat.live.test.ts:59`) and `gemini`/`ollama → gemini`
  `stream:true → 200 stream in source dialect`
  (`expected 'MAX_TOKENS' to be 'STOP'`, `errors.live.test.ts:119`;
  `expected 1 to be greater than 1`, `errors.live.test.ts:124`). The
  owner confirmed the upstream behaviour directly against Google:
  `POST …/v1beta/models/gemini-3.8-flash:generateContent` with
  `maxOutputTokens: 16` → `finishReason: MAX_TOKENS`,
  `thoughtsTokenCount: 11`, `candidatesTokenCount: 1` — the model
  spends the 16-token budget on thinking. Same failure mode and fix
  as commit 87c45df (anthropic source 16 → 512, owner-approved
  2026-10-29) and the existing 512 carve-outs for thinking-model
  targets. The `chat round trip` case in `chat.live.test.ts` and the
  `stream:true` case in `errors.live.test.ts` now send a 512-token
  budget in each source's own dialect
  (`max_tokens` / `generationConfig.maxOutputTokens` /
  `options.num_predict`) when `target === 'gemini'`; every other
  target keeps 16, and the STOP/MAX_TOKENS expectations are
  unchanged.
- **`tokenBudget` moved** from `stream.live.test.ts` to
  `tests/live/live.helpers.ts` and exported so all three live files
  share one implementation (the gemini-source stream case builds its
  body from `chatCall('gemini', …)` directly, so the budget is passed
  there too).
- **Not run locally:** `npm run test:live` needs the owner's keys;
  the live files typecheck and the full `./scripts/check.sh` gate
  passes.
- **Files outside the Files block:** none — `tests/live/*` and
  `docs/decisions.md` only.

## v1.3 Task 1 — Gemini CLI shape recording (2026-11-04)

`scripts/gates/record-gemini-cli.sh` ran Gemini CLI **0.66.0**
(google-genai-sdk 1.30.0, `npx @google/gemini-cli`) against
`record-shapes.ts` in front of babelgate, in a temp copy of the
edit-task fixture with `GEMINI_API_KEY=dummy`,
`GOOGLE_GEMINI_BASE_URL=http://localhost:<recorderPort>`, a scratch
`HOME` (selectedType `gemini-api-key`) and
`GEMINI_CLI_TRUST_WORKSPACE=true`. Recorded JSONL:
`tmp/gemini-cli-records/20261104-161147.jsonl` (+ `-162127`,
`-160551` runs and a plain-prompt session against a stub).

**Target deviation:** the plan names `ollama`/`openrouter` targets;
neither was available on the conductor machine (no ollama, no
`OPENROUTER_API_KEY`). A real Gemini upstream was — `GEMINI_API_KEY`
in `.env` works, so the script gained a third mode
`gemini [model]` (`--target gemini --base-url
https://generativelanguage.googleapis.com`, `MODEL_MAP="*=<model>"`).
Node fetch honours env proxies only with `NODE_USE_ENV_PROXY=1`
behind this sandbox's egress proxy; the script makes no network
assumptions itself.

**Recorded endpoints (every distinct method path):**

- `POST /v1beta/models/gemini-3.5-flash-lite:generateContent` —
  non-streaming helper calls (model router), no query params.
- `POST /v1beta/models/gemini-3.1-pro-preview:streamGenerateContent`
  and `…/gemini-3.8-flash:streamGenerateContent` — every chat turn,
  always `?alt=sse` (server-sent events), `Accept` streaming.
- **No `:countTokens` and no `embedContent`** in v0.66.0 — neither the
  edit task (which died early, see below) nor a completed
  plain-prompt session called them. `:countTokens` is still
  implemented per the plan's pre-approval.

**Chat body shape:** top-level `contents`, `systemInstruction`
(`{parts:[{text}], role:"user"}`), `tools[].functionDeclarations[]`,
`generationConfig`. generationConfig carries `temperature`, `topP`,
`topK`, `thinkingConfig {includeThoughts, thinkingLevel}`; the router
call adds `responseMimeType` + `responseJsonSchema`.
`thinkingConfig` has no canonical slot — silently dropped today
(lossy but non-fatal; noted as a limitation, not fixed here).

**User-Agent:** `GeminiCLI-tui/0.66.0/<model> (<os>; <arch>;
terminal)` — spec §3.4's `GeminiCLI` substring matches it as
`gemini-cli`. Companion header `x-goog-api-client:
google-genai-sdk/<v> gl-node/<v>`; key travels in `x-goog-api-key`
(E9 confirmed).

**Proven gaps:**

1. **`parametersJsonSchema` (in scope per Step 3 — alias decode).**
   Every `functionDeclarations[]` entry uses `parametersJsonSchema`,
   never `parameters`. The decoder read only `parameters` → all
   tool schemas were dropped upstream-side; the model then emitted
   an `update_topic` call missing the required `strategic_intent`
   argument ("Error executing tool update_topic"). Decode alias only,
   no canonical type touched — the plan's own Step-3 example.
2. **`thoughtSignature` (out of scope — owner decision).** History
   `functionCall` parts carry `id` and a sibling `thoughtSignature`
   (first call of a parallel batch only, matching Google's docs);
   `functionResponse` parts carry `id`. The adapter drops
   `thoughtSignature`; Gemini-3.x upstreams then 400 the first
   tool-history turn: "Function call is missing a thought_signature
   in functionCall parts" (seen on `gemini-3.8-flash` and
   `gemini-3.5-flash-lite`; `gemini-2.5-flash(-lite)` are retired on
   this API key). `CanonicalToolCall` has no slot for it — a
   canonical change, reserved for Task 3. Options for the owner:
   (a) emit Google's documented `skip_thought_signature_validator`
   placeholder on unsigned `functionCall` parts in the gemini
   request encoder — encoder-only, no canonical change, unblocks
   the CLI now at documented quality cost ("last resort" per
   ai.google.dev/gemini-api/docs/thought-signatures); (b) carry real
   signatures in a separate task (canonical change, e.g. inside the
   Task-3 window); (c) document as a limitation. Recommended: (a)
   now + (b) as a follow-up — Gemini→Gemini tool use is broken on
   every 3.x model until one of them lands.
3. **`thinkingConfig` / `responseJsonSchema` passthrough** — dropped
   like every unknown `generationConfig` key; lossy, not fatal.
   Needs canonical fields to fix → same owner-decision bucket, but
   lower stakes (requests still 200).

**Run did not complete:** the edit task died on the thoughtSignature
400 at its second turn — `gemini edit task: FAIL` is the expected
state until the owner decides on gap 2. Steps 4–7 (countTokens,
`parametersJsonSchema`, `engines`, tests) pause at the Step-3 scope
check pending that decision.

**Continuation (2026-11-04, owner decisions on PR #58):** the owner
chose (a) for both escalations — the gemini request encoder emits
`thoughtSignature: "skip_thought_signature_validator"` on every
outgoing `functionCall` part (documented placeholder, part-level
sibling of `functionCall`,
https://ai.google.dev/gemini-api/docs/thought-signatures — field name
and exact value confirmed against the recorded wire shape), and
`:countTokens` is implemented per the plan's Interfaces with an
expected-value change approved for
`tests/integration/errors.test.ts:728-766` only (decision 2a).

**Blocked on further expected-value approvals** (STOP reported, not
implemented): the thoughtSignature placeholder changes the gemini
request encoder's output shape, so `gemini.adapter.test.ts`
"gemini functionResponse finds the name from history" (the
`contents[1].parts[0]` `toEqual`) and "gemini request encoder still
omits functionCall.id" (the `contents[0].parts[0]` `toEqual`) need
`thoughtSignature` added to their expected parts; and `:countTokens`
makes `proxy.service.test.ts` "gemini :countTokens → NotSupportedError
'countTokens is not supported'" obsolete (the call now returns 200
`{totalTokens}` locally). Both are outside the approved
errors.test.ts scope, so they wait for the owner. The approved
errors.test.ts edits (countTokens dropped from the `it.each`,
tunedModels case → `embedContent`) land with the implementation.

**Landed this round:** the `parametersJsonSchema` alias in
`toCanonicalTools` (decoder only — `parameters` wins when both are
present, matching what the encoder writes), `engines.node` `>=22.13`
(owner-gated `package.json` change, flagged in the PR),
`tests/integration/gemini-cli.test.ts` (embedContent → 501 case and
the recorded-shape `parametersJsonSchema` case; the countTokens and
placeholder cases were written, shown failing for the expected
reasons — 501 UNIMPLEMENTED and no field — and removed pending the
approvals above), and the `detect-source` countTokens guard.

**Continuation 2 (2026-11-04, approvals on PR #58):** the expected-
value changes blocked above were approved by the owner on PR #58 and
landed with the implementation:

- `tests/integration/errors.test.ts` — `countTokens` dropped from the
  `:method → 501` `it.each` (`embedContent` stays); the tunedModels
  case now uses `:embedContent` (still 501).
- `src/services/proxy.service.test.ts` — rewritten as "gemini
  :countTokens is answered locally with {totalTokens}": 200
  `{totalTokens: n}` (n > 0), the estimate header, no upstream call.
- `src/transformers/adapters/gemini.adapter.test.ts` — the two
  encoded `functionCall` parts gain
  `thoughtSignature: "skip_thought_signature_validator"`;
  `functionCall.id` stays omitted.

No other existing expectation, fixture or contract snapshot changed.
`record-gemini-cli.sh gemini gemini-3.8-flash` re-ran the edit task
end-to-end: **PASS** (spec E13), where the earlier run died on the
thought_signature 400.

**Implementation notes:** `ProviderRoute` gained `matchesPath` (a
claim test beyond the prefix — the gemini `count_tokens` route
shares the chat route's `/v1beta/models` prefix, precedes it, and
claims only `<model>:countTokens`) and `countTokensBody` (the
dialect reply: `{totalTokens}` for gemini, `{input_tokens}` for
anthropic). `functionCallPart` gained a `thoughtSignature` option;
only `fromCanonicalRequest` passes the placeholder — the response
and stream encoders are unchanged. `GeminiFunctionCallPart` was
added to `gemini.types.ts` next to the other REST shapes the SDK
lacks. Live check: `POST /v1beta/models/gemini-3.8-flash:countTokens`
→ `200 {"totalTokens":63}` with `x-babelgate-token-estimate: true`;
`:embedContent` still 501.

- **Files outside the Files block:** `src/transformers/adapters/
  gemini.tools.ts` — the Step-3-approved `parametersJsonSchema` alias
  lives in the tool-declaration decoder, and `functionCallPart`'s
  `thoughtSignature` option sits beside it; the Files block names no
  adapter tool file. `src/transformers/adapters/gemini.adapter.ts`
  (the request-encoder call site that passes the placeholder) and
  `src/types/gemini.types.ts` (the `GeminiFunctionCallPart` wire
  type) carry the rest of decision 1a.
  `tests/integration/errors.test.ts`,
  `src/services/proxy.service.test.ts` and
  `src/transformers/adapters/gemini.adapter.test.ts` hold the
  expected-value changes approved by the owner on PR #58.
- **Follow-ups:** Carry real `thoughtSignature` through canonical
  (owner decision 1b, follow-up task in the Task 3 window).
  `thinkingConfig`/`responseJsonSchema` passthrough (needs canonical
  fields — owner-decision bucket, lower stakes).

**v1.3 Task 1 follow-ups (after PR #58)** — the owner's three
non-blocking review notes, landed on `v1.3/task-1-followups`
(2026-11-04):

- **Lockfile engines sync** — `package-lock.json`'s root
  `packages[""].engines.node` now reads `>=22.13` to match
  `package.json`. The line is the owner's own commit `09c56dd`
  ("Update package-lock.json"), cherry-picked onto this branch so
  the owner stays its author; `git diff origin/main --
  package-lock.json` is that one line.
- **`:countTokens` accepts the `generateContentRequest` form** —
  `models.countTokens` bodies take either `contents[]` or a full
  `GenerateContentRequest` under `generateContentRequest`, with
  `contents` ignored when it is set (googleapis proto
  `google/ai/generativelanguage/v1beta/generative_service.proto`,
  `CountTokensRequest`; REST doc https://ai.google.dev/api/tokens).
  The gemini `count_tokens` route gained `countTokensRequest`,
  which unwraps `generateContentRequest` before decode so the
  estimate counts the same input the same body sent to
  `:generateContent` would — route-level, no provider-pair branch
  in `proxy.service.ts`, no canonical change.
- **`countTokensBody` is now a type-level requirement** —
  `ProviderRoute` is a discriminated union on `kind`; only the
  `count_tokens` variant carries `countTokensBody` (required) and
  `countTokensRequest` (optional). The non-null assertion in
  `proxy.service.ts` is gone; a `count_tokens` route without
  `countTokensBody` no longer typechecks.

## v1.3 Task 2 — Per-provider output-token cap (2026-11-05)

- **`ProviderEntry.maxOutputTokens` is set by conditional spread** in
  both loaders (`yaml-config.ts`, `env-config.ts`), not
  `maxOutputTokens: value | undefined`: `yaml-config.test.ts`'s
  existing "valid full file" case asserts entries with
  `toStrictEqual`, which fails on a key that is present-but-undefined.
  Same reason `context_window` handling was left as is.
- **`TARGET_MAX_OUTPUT_TOKENS` joined `ignoredEnvKeys`** between
  `TARGET_CONTEXT_WINDOW` and `SOURCE_API`: it is env-only per spec
  §3.3, so a loaded YAML should warn that it is ignored, exactly like
  `TARGET_CONTEXT_WINDOW`.
- **The cap is applied in `canonicalForTarget` via
  `maxTokensClampOf`**, the plan's Produces name kept verbatim for
  Task 5 (`trace.maxTokensClamp`): `{from, to}` when a requested
  `maxTokens` was reduced, `{to}` when the cap filled an unset one,
  `undefined` when there is no cap or the request was already under
  it. `config` is copied before `maxTokens` is written — the decoded
  canonical is never mutated.
- **Invalid-cap YAML cases run from `mkdtemp` files**, not new
  `tests/fixtures/config/*.yaml` fixtures: keeps the diff inside the
  task's Files block and the fixture tree untouched (the guard allows
  new files, but the plan names only the three test files).
- **Files outside the Files block:** none.

## v1.3 Task 3 — Canonical cache hints, system parts, cached usage (2026-11-05)

Spec §3.2 (interface change), E2, E3, D9. `canonical.types.ts` and
`canonical.schema.ts` changed together.

**Type diff:**
- `CanonicalCacheHint { ttl?: "5m" | "1h" }` added; `cache?` on
  `CanonicalContentPart` and `CanonicalTool`.
- `CanonicalRequest.systemPrompt?: string | CanonicalContentPart[]`
  (was `string`); parts are text-only, enforced by
  `canonicalRequestSchema` via an array refine (`"system prompt parts
  must be text"`).
- `CanonicalUsage` gains optional `cacheReadTokens` / `cacheWriteTokens`
  (int, nonnegative); `inputTokens` is ALL input, cached included.
- `src/transformers/system-text.ts` (new): `systemText(system)` flattens
  `string | CanonicalContentPart[] | undefined` → `string | undefined`.

**Wire fields (checked against provider docs, 2026-11-05):**
- Anthropic `cache_control: {type:"ephemeral", ttl?:"5m"|"1h"}` on
  content blocks, tools and system blocks, and usage fields
  `cache_creation_input_tokens` / `cache_read_input_tokens` —
  https://platform.claude.com/docs/en/build-with-claude/prompt-caching and
  https://docs.claude.com/en/api/messages (also confirmed in
  @anthropic-ai/sdk@0.132.1 types: `CacheControlEphemeral`,
  `Usage.cache_*_input_tokens: number | null`).
- OpenAI `usage.prompt_tokens_details.cached_tokens` /
  `cache_write_tokens` — https://platform.openai.com/docs/guides/prompt-caching
  and https://openrouter.ai/docs/guides/best-practices/prompt-caching
  (confirmed in openai@7.30.1 `CompletionUsage.PromptTokensDetails`).
- DeepSeek `usage.prompt_cache_hit_tokens` → `cacheReadTokens` when
  `prompt_tokens_details` is absent —
  https://api-docs.deepseek.com/guides/kv_cache (not in the OpenAI SDK
  type; added as `OpenAICompatibleUsage` in `src/types/openai.types.ts`).
- Gemini `usageMetadata.cachedContentTokenCount` → `cacheReadTokens` —
  https://ai.google.dev/api/generate-content#UsageMetadata. Confirmed by
  the field's presence in @google/generative-ai@0.24.1 `UsageMetadata`
  and in recorded stream fixtures (a doc check; no live Gemini key
  available for a live-response check).
- Ollama: no cache mapping (`prompt_eval_cached_count` deliberately not
  decoded — spec §3.2, Ollama reuses its KV cache itself).

**Semantics implemented:**
- Decode: `cache_control` on text/image parts, custom tools and system
  blocks → `cache` (absent ttl → `{}`, the wire default 5m). Any system
  block with `cache_control` turns `systemPrompt` into parts (the system
  message gets the same parts value); without hints the joined string is
  produced exactly as before. `cache_control` on spots canonical still
  can't carry (tool_use/tool_result blocks and their nested content,
  server-side tools, non-text system blocks) keeps the 'Dropping
  "cache_control" fields' debug line — the generic `hasCacheControl`
  scan was narrowed to `hasUncarriedCacheControl` so carried spots no
  longer log.
- Encode: `cache` → `cache_control: {type:"ephemeral", ttl?}` on
  Anthropic text/image blocks, tools and system blocks; a parts
  `systemPrompt` emits a `TextBlockParam[]`, a string stays a string.
  The single-text-block collapse to a string is skipped when the block
  carries a hint. The 4-breakpoint cap is Task 4's scope, not this one.
- Usage: Anthropic decodes `inputTokens = input_tokens + read + write`
  and encodes `input_tokens = max(0, inputTokens − read − write)` plus
  both cache fields; OpenAI/Gemini `prompt_tokens`/`promptTokenCount`
  already include cached tokens so `inputTokens` passes through.
  Cache fields are emitted only when present and non-zero — no-hint
  traffic produces byte-identical usage objects.
- Streams: Anthropic `message_start`/`message_delta` cache fields are
  carried into the canonical `usage` event; the OpenAI `choices:[]`
  usage chunk and Gemini `usageMetadata` gain/keep the same fields; the
  Anthropic stream encoder splits them back in `message_delta`.

**Resolved ambiguity:** the plan writes `systemText` joins parts with
`"\n"` but parenthetically says it is "the same separator the Anthropic
decoder uses for system arrays today; confirm and keep" — and spec §3.2
says "no other system-prompt behaviour changes". Today's decoder joins
with `"\n\n"` (`anthropic.adapter.ts`, 'system array joins with blank
line'), so `systemText` keeps `"\n\n"`.

**Fixture change (owner-approved 2026-11-05, option A):**
`tests/fixtures/streams/openai/tool_call.json` `expectedEvents` gained
`"cacheReadTokens": 20` on its one `usage` event — the `.sse` wire bytes
are unchanged (the recorded usage chunk's synthetic
`prompt_tokens_details.cached_tokens: 20` now decodes per spec §3.2).
Nothing else in the file changed; no other fixture or snapshot was
touched. `scripts/ci/fixture-guard.sh` flags this file by design; the PR
is titled `[OWNER REVIEW]`.

**Files outside the Files block:**
- `src/transformers/adapters/anthropic.cache.ts` (new) — AGENTS.md
  rule 7: the §3.2 helpers (`toCacheHint`, `toCacheControl`,
  `AnthropicWireUsage`, `anthropicUsageToCanonical`,
  `canonicalUsageToAnthropic`, `toCanonicalSystem`, `toAnthropicSystem`,
  `hasUncarriedCacheControl`) live here so `anthropic.adapter.ts` (385)
  and `anthropic.messages.ts` (372) stay under ~400 lines.
- `src/utils/token-estimate.ts` — `req.systemPrompt?.length` no longer
  compiles against the `string | CanonicalContentPart[]` union; it now
  reads `systemText(req.systemPrompt)?.length` (no behaviour change).
- `tests/fixtures/streams/openai/tool_call.json` — the owner-approved
  fixture change above.

**Files block entries that needed no change:**
`ollama.stream.ts` (no cache fields are ever decoded or emitted for
Ollama — asserted by the new "no cache fields ever emitted" tests),
`src/utils/stream-reassemble.ts` (usage passes through by reference, so
the new fields ride along), `src/types/gemini.types.ts` (the SDK
`UsageMetadata` already declares `cachedContentTokenCount`).

**Fix round 1 (review):** the encoders also read system text from the
system-role *message*, not only `systemPrompt` — OpenAI emitted
`content: ""` for hinted parts (system text dropped), Ollama joined
them with `"\n"`, and Gemini's message fallback ignored array content.
All three now flatten the system message's content through
`systemText` too; hints still drop on non-Anthropic targets (Task 4).

**Fix round 2 (review):** Ollama's `systemText` path now applies only
when a system message's parts carry a `cache` hint; unhinted system
parts keep main's `"\n"` join, so no unhinted system-prompt behaviour
changes (§3.2). OpenAI side effect, disclosed: its encoder's system
message still flattens array content via `systemText`, so an
OpenAI-format client's *unhinted* array system content — which main
encoded as `content: ""` (text dropped) — now arrives as its text
joined with `"\n\n"`; a pre-existing drop fixed as a side effect, code
unchanged.

## v1.3 Task 4 — Cache-hint encoding flags, encoder stability, cached-usage pair matrix (2026-11-05)

- **`ProviderEntry.cacheHints` (YAML `cache_hints`) is set by
  conditional spread** in `yaml-config.ts`, same reason as Task 2's
  `maxOutputTokens`: `yaml-config.test.ts`'s "valid full file" case
  asserts entries with `toStrictEqual`, which fails on a
  present-but-undefined key. The plan names no env-only-mode key, so
  none was added — env mode keeps hints stripped.
- **Hint stripping happens in `canonicalForTarget`** (adapters stay
  config-free per spec §3.2): every `cache` is removed unless
  `entry.type === "anthropic"` or `entry.cacheHints === true`. When a
  system prompt's or system message's parts lose their hints they
  collapse to `systemText`'s `"\n\n"` join — the same string the
  decoder produced and the encoders emit — so the strip changes no
  prompt text. Hinted arrays elsewhere (user/assistant/tool messages,
  tools) keep their shape minus `cache`. Ollama strips silently;
  OpenAI/Gemini targets log one `logger.debug` line per request
  (Task 6 turns it into a `cache_control_dropped` note).
- **The Anthropic 4-breakpoint cap is a post-pass** over the encoded
  request (`limitCacheBreakpoints` in `anthropic.cache.ts`): it
  collects `cache_control` holders in Anthropic's walk order —
  `tools` → `system` → `messages` (including `tool_result` content
  blocks one level down) — keeps the last 4 and deletes the rest;
  one `logger.debug` line reports the count (Task 6 turns it into a
  `cache_limit` note).
- **The OpenAI encoder emits `cache_control: {type:"ephemeral", ttl?}`**
  on every part carrying a canonical hint, on `tools[]` at top level,
  and on the system message as a **one-part content array** (the
  plan's wording). A single part can mark only one breakpoint, so the
  **last** hinted part's cache value wins — it covers the most prompt;
  interior hints collapse into it. Recorded because multi-part
  systems with differently placed hints lose precision here either
  way.
- **Two existing OpenAI adapter expectations changed** (flagged, not
  loosened): the §3.2 hinted-system cases previously asserted the
  hinted system message encoded to a plain string. Task 4's spec
  mandates emitting `cache_control` when canonical carries a hint, so
  both now assert the one-part content array. All other expected
  values — fixtures, snapshots, existing tests — are unchanged.
- **Stability findings:** the 4 request encoders were already
  deterministic and prefix-stable on main (400 seeded cases pass
  unmodified — no non-determinism fix was needed). The generator caps
  hints at 4 per request and appends only user/assistant turns: a
  bare tool message legitimately merges into Anthropic's previous
  tool-result user block and a hinted appended turn could push an
  earlier breakpoint past the cap — wire rules, not instability.
- **Mock design:** `tests/mocks/upstreams.ts` `cachedUsage` replies
  are hand-written provider wire shapes (not adapter output) so the
  matrix reads the documented wire fields — Anthropic
  `cache_read_input_tokens`/`cache_creation_input_tokens`, OpenAI
  `prompt_tokens_details.cached_tokens`/`cache_write_tokens`, Gemini
  `cachedContentTokenCount`, Ollama totals only.

**Files outside the Files block:**
- `src/transformers/adapters/anthropic.cache.ts` — `limitCacheBreakpoints`
  belongs with the §3.2 cache-conversion helpers Task 3 created here;
  `anthropic.adapter.ts` stays under ~400 lines.
- `src/config/yaml-config.test.ts` — a new case pinning `cache_hints`
  parsing; the task's Test list doesn't name it, but Task 2 set the
  precedent for config-key cases living here.

## v1.3 Task 5 — RequestTrace, client id, middleware, emitTrace, log sink (2026-11-05)

- **Scope opens only for chat routes.** `observeMiddleware` runs after
  `requireApiKey` and calls `findSourceRoute(source, method, path)`;
  when the matched route's `kind !== "chat"` there is no scope at all
  (model lists, count_tokens, unmatched provider paths). This makes
  spec §3.1's "only chat requests produce traces" structural rather
  than incidental, and keeps `currentTrace()` undefined inside
  non-chat handlers for Task 6's `recordNote`/`snapshot`. Chat-route
  requests rejected before `planRoute` (unsupported Gemini method,
  validation, empty path model) create a trace that is simply never
  finished — no emit, matching "pre-route rejections are not traced".
- **`finishTrace` outside a scope is a no-op.** The update carries no
  `requestId`/`sourceApi`, so there is no fallback "Request completed"
  line for direct service calls — the v1.2 tests that asserted it now
  run inside `runWithTrace`. A second `finishTrace` for the same trace
  is a no-op (WeakSet in emit.ts), so an error path plus the stream's
  `finally` can never double-emit (Review Focus 1).
- **Moved route-log tests.** v1.2 had no `route-log.test.ts`; the two
  tests asserting the "Request completed" line moved instead:
  `proxy.service.test.ts`'s "logs token usage metrics on completion" →
  `src/observe/sinks/log.test.ts` (same assertions, wrapped in
  `runWithTrace`), and `gateway.test.ts`'s "route log line has no
  prompt text" → `tests/integration/observe.test.ts` as "log line has
  no prompt text" (same assertions, same GATEWAY_YAML routing).
- **status/httpStatus/errorType conventions.** A stream that ends on a
  canonical `error` event is `status: "error"` with `httpStatus` 200
  (headers were already flushed) and `errorType` = the event's
  canonical kind; a client abort mid-stream is `status: "aborted"`,
  `httpStatus` 200, no `errorType`; a client abort before any response
  is `status: "aborted"`, `httpStatus` 499 (nginx's client-closed
  convention) via `errorTraceFields` in `attempt-targets.ts`, which
  also maps errors to the *client-facing* canonical status/kind
  (`err.toCanonical()`), not `ProxyError.statusCode` — an upstream 400
  is recorded as 400/`invalid_request`, matching what the error
  handler renders.
- **`maxTokensClamp` records the winning hop's clamp** only
  (`maxTokensClampOf(canonical, result.entry)`); all-fail requests
  carry none. `ttfbMs` is set when the first stream chunk is yielded
  (JSON replies: when the encoded body is ready, computed against
  `trace.startedAt`).
- **The log line is built field-by-field**, never by spreading the
  trace — so `userAgent` (a header), `bodies`, `notes` and `repairs`
  cannot leak into it; `diagnostics` goes in as codes only. All
  v1.2 `RouteLogRecord` fields keep their names and values; the new
  fields are exactly the plan's list: `client`, `status`,
  `httpStatus`, `cacheReadTokens`, `cacheWriteTokens`, `costUsd`,
  `ttfbMs`, `totalMs`, `diagnostics`.
- **Sink registry.** The log sink is the module-level default in
  `emit.ts`, so a fresh module graph (tests' `vi.resetModules`)
  re-registers exactly once; `resetSinks()` clears sinks and the warn
  throttle for tests. `emitTrace(trace, now)` takes an injectable
  clock for the one-warn-per-60 s-per-sink test. `bodies` is stripped
  via one shared destructure per emit for every sink except
  `body-ring`/`usage-store` (spec §3.1.1).
- **Trace.ts carries Task 6/9's types now** (`TranslationNote`,
  `ToolCallDiagnostic`, `ToolCallRepair`, `BodySnapshot`,
  `BodySnapshots`) — `RequestTrace` needs them for its spec §3.1
  fields; Task 6/9 will import rather than redeclare them (their
  entries in later Files blocks shrink accordingly).
- **Gemini CLI UA** uses the recorded pattern verbatim:
  `GeminiCLI-tui/0.66.0/<model> (<os>; <arch>; terminal)` → the
  `GeminiCLI` substring → `gemini-cli` (Task 1 record). Playground
  requests reach `playground` through the `x-babelgate-client` header
  override — no special case.

**Files outside the Files block:**
- `src/services/attempt-targets.ts` — `errorTraceFields`, the shared
  status/httpStatus/errorType helper both chat services' error paths
  need (kept beside `toClientFacing`, the file's error-mapping home).
- `src/services/proxy.service.test.ts` and
  `tests/integration/gateway.test.ts` — the two route-log tests were
  *removed* here as part of the sanctioned move (assertions unchanged
  in their new homes).
- `src/observe/sinks/log.test.ts` — the moved test's new home plus the
  sink's own field-shape case; `src/observe/trace.test.ts` covers
  `newTrace` defaults (both fall under the Test list's
  `src/observe/*.test.ts`).

**Fix round 2 (owner-requested, 2026-11-05)** — two paths that reached
`planRoute` but emitted no trace:

- **Encoder creation moved inside the traced try.**
  `adapters[source].createStreamEncoder(...)` in
  `chat-stream.service.ts` ran before the `try` around
  `attemptTargets`, so a throw there skipped `finishTrace` entirely.
  It is now the first statement inside the same try — still created
  once, before the first hop — so the existing catch emits the trace
  (`hops` is still `[]`) and rethrows. Client-visible behaviour is
  unchanged (same 500 TRANSFORM_ERROR rendering).
- **Never-iterated stream: `result.stream.finish(clientStatus)`.** A
  throw in the route between `proxyRequest` and the `for await`
  (setHeader/flushHeaders) left the `chunks` generator suspended at
  start, and a suspended-start async generator's `return()` does NOT
  run its `finally` (verified on Node 24: resolves `{done:true}`
  without entering the body) — so the suggested
  `chunks.return(undefined)` alone could not finish the trace. The
  smallest correct mechanism: the generator's `finally` body moved
  into `finish(clientStatus?)`, which the generator's `finally` still
  calls and which `ProxyResult.stream` also exposes; the route's catch
  calls it on every error path (`finish()` when the client aborted →
  "aborted"; `finish(res.statusCode)` when headers already went out;
  `finish(mapped.toCanonical().status)` on the `next(err)` path —
  Express 5 dispatches the error handler asynchronously, so the
  rendered status is computed the same way the handler computes it).
  Exactly-once is unchanged:
  `finishTrace`'s WeakSet dedupes a second call on an
  already-finished stream. `httpStatus` when never iterated: 499 on
  client abort (the owner decision — a client abort before any
  response stays 499), else the status the client received; once
  iterated it is the 200 that was flushed, as before. Side benefit:
  `finish()` also aborts the won upstream request that a
  never-iterated stream would otherwise leave open.

**Files outside the Files block (fix round 2):**
- `src/routes/proxy.ts` — the never-iterated gap only exists in the
  route's catch; the `finish()` calls live there (plus hoisting
  `result` out of the try).
- `src/services/proxy.service.ts` — `ProxyResult.stream` gained the
  `finish(clientStatus?)` member; `chunks` stays
  `AsyncIterable<string>`.

## v1.3 Task 6 — Translation notes, body snapshots, body ring (2026-11-06)

- **Note codes and paths (spec §3.5).** The 8 adapter drop sites (E6),
  the Task 4 breakpoint-limit line, and the Task 4 `stripCacheHints`
  line (its own decisions entry already promised the note) map to:

  | site | code | stage | path |
  |---|---|---|---|
  | anthropic `thinking` field | `thinking_dropped` | decode | `thinking` |
  | anthropic `metadata` field | `metadata_dropped` | decode | `metadata` |
  | anthropic uncarried `cache_control` | `cache_control_dropped` | decode | `cache_control` |
  | anthropic thinking/redacted_thinking blocks | `thinking_dropped` | decode | `messages[i].content[j]` |
  | anthropic `disable_parallel_tool_use` | `disable_parallel_tool_use_dropped` | decode | `tool_choice.disable_parallel_tool_use` |
  | anthropic stream thinking/signature blocks+δ | `stream_block_dropped` | decode | the wire block/delta type |
  | anthropic >4 breakpoints (encode) | `cache_limit` | encode | `cache_control` |
  | openai `parallel_tool_calls` | `parallel_tool_calls_dropped` | decode | `parallel_tool_calls` |
  | openai tool `strict` | `tool_strict_dropped` | decode | `tools[i].function.strict` |
  | `canonicalForTarget` hint strip | `cache_control_dropped` | encode | — (adapter = target provider type) |

  For a content array filtered before conversion (tool_result/tool_use
  split out first), `content[j]` is the index in the converted block
  list — usually the wire index. `stream_block_dropped` `path` is the
  dropped wire type (`thinking`, `redacted_thinking`, `thinking_delta`,
  `signature_delta`) since a stream event has no JSON path.
- **`recordNote(note, message)` also writes the debug line** — every
  converted site passes its original `logger.debug("Dropping …")`
  sentence verbatim (the breakpoint-limit line keeps the dropped
  count); the derived `Dropping "<path-or-code>" (<adapter> <stage>:
  <code>)` line is only the fallback for a site with no message. No
  existing expected value or assertion changed.
- **`snapshot()`'s "ring enabled" gate is per-request.** `proxyRequest`
  sets `trace.bodies = { target: [] }` only when a trace scope exists
  (chat routes only) and `getBodyRing()` is non-undefined
  (`observe.inspectorBuffer` > 0); `snapshot()` writes only into an
  existing `bodies`. This keeps `context.ts` config-free — adapters may
  import `recordNote`/`snapshot` without transitively importing config
  (Global Constraint: adapters stay config-free).
- **`getBodyRing()` reads `observe.inspectorBuffer` per call** so
  `INSPECTOR_BUFFER=0` disables capture even once the singleton exists;
  a non-zero size never recreates it (size changes need a restart).
  `emitTrace` strips `bodies` for every sink not named `body-ring` /
  `usage-store` — the inspector never sees headers.
- **`GatewayConfig.observe` is required** (`ObserveConfig` with
  `inspectorBuffer` for now; Task 7 extends it). `INSPECTOR_BUFFER` is
  parsed by `parseInspectorBuffer` in env-config and applied in both
  env and YAML mode (env wins, §3.11); the `observe:` YAML section
  itself arrives in Task 7.
- **Snapshots are taken where the stages already exist:**
  `source` = the parsed client body before decode; `canonical` = the
  validated canonical request; `target[]` = each encoded upstream body
  (inside the attempt callback, so a fallback records each hop);
  `response.wire` = the upstream JSON body (snapshotted before decode
  so a throwing decode still leaves it) or, for streams, the tapped
  upstream text; `response.canonical` = the decoded response (JSON) or
  `reassembleStream(observed)` with `model` set to the requested name —
  a stream that ended mid-flight or on an `error` event doesn't
  reassemble and simply has no canonical snapshot.
- **The stream wire tap** is decided once at pipeline start
  (`tapWire = currentTrace()?.bodies !== undefined`): with the ring off
  (`INSPECTOR_BUFFER=0`) there is no decoder, no accumulation and no
  snapshot — the tap does zero work, and `finish` likewise skips
  `reassembleStream`, which only feeds the `response.canonical`
  snapshot. When on, it accumulates decoded upstream text only until
  it passes `STREAM_WIRE_CAP_BYTES`, flushes the incremental UTF-8
  decoder at end, and snapshots in the pipeline's `finally` — partial
  captures on abort/error are kept; the client stream is untouched
  (asserted: tail chunks and `[DONE]` still arrive). The 1 MB /
  256 KB caps are byte caps (1 048 576 / 262 144); over-cap values are
  replaced by the first cap bytes as a string + `truncated: true`,
  with the cut backed off to a UTF-8 character boundary so a snapshot
  never exceeds the cap and never ends in U+FFFD.
- **No existing assertion changed:** the openai adapter test's
  `'"strict"'` expectation and every other expected value on main are
  byte-identical; no fixture, snapshot or wire expected value changed.

**Files outside the Files block:**
- `src/config/yaml-config.ts` — `GatewayConfig.observe` is required and
  `INSPECTOR_BUFFER` applies in YAML mode too (env scalars win, §3.11).
- `src/config/env-config.test.ts` — pins the `INSPECTOR_BUFFER`
  default (50), the 0-disable and the non-negative-integer error.
- `src/services/models.service.test.ts` — its `gatewayConfig` helper
  builds a `GatewayConfig` literal and needed the required `observe`.
- `src/services/attempt-targets.ts` — the Task 4 `stripCacheHints`
  debug line becomes the `cache_control_dropped` note, as Task 4's own
  decisions entry recorded.
- `src/services/attempt-targets.test.ts` — the strip-site's note case
  ("one adapter test per site" — this site lives in services).
- `src/transformers/adapters/anthropic.adapter.test.ts` and
  `openai.adapter.test.ts` — the per-site note cases Step 1 names
  (`"each drop site records its code"`); the Test list's named files
  cover context, ring and integration only.

## v1.3 Task 7 — Usage store, migrations, retention, `observe:` config, Docker volume (2026-11-06)

- **`DatabaseSync` on the newest Node checked: no warning.** On Node
  24.22.0 (the newest available locally) `new DatabaseSync(":memory:")`
  prints nothing — `node:sqlite` is stable on the 24 line, so the name
  is not deprecated and no ExperimentalWarning is emitted. On 22.x the
  warning still fires: the Docker image's Node 22.23.4 prints the
  one-time `ExperimentalWarning` for `node:sqlite` when it is not
  filtered (the Step 4 run showed 0 such lines with the filter
  installed). The filter therefore stays unconditional — it is the
  only thing standing between a 22.x user and a stderr line — while
  being a no-op on 24.
- **The warning filter wraps `process.emit`, not `process.on`.** A
  `process.on("warning")` listener cannot suppress the default print:
  Node's own warning printer is a `warning` listener registered at
  bootstrap, so it runs before any user listener and writes to stderr
  regardless. Intercepting `process.emit` drops the matching `warning`
  event before any listener — including the printer — sees it, so
  nothing reaches stderr. The predicate swallows ONLY an
  `ExperimentalWarning` whose message mentions SQLite; every other
  event and warning passes through untouched. It is installed once by
  `installSqliteWarningFilter()` in `src/observe/sqlite.ts`, called
  from `cli.ts` and `index.ts` before the store can load, and again
  inside `openDatabase` for direct callers.
- **Schema and queries.** The `requests`/`bodies`/`schema_version`
  DDL is spec §3.4 verbatim at `schema_version` 1; migrations are
  forward-only and each runs in a transaction. `provider`/`model`
  columns store the *winning* hop (last hop with `outcome === "ok"`;
  NULL when nothing won) so `usage(group: "model")` and
  `usage(group: "provider")` price and count the winner, never a
  failed first hop. `unpriced` counts rows with `cost_usd IS NULL` —
  unknown price is never conflated with $0 (D8). The cursor is
  `[startedAt, id]` base64url-encoded, paged by
  `(started_at, id) DESC` keyset; a bad cursor raises
  `ValidationError`.
- **Resilience (Review Focus 2).** Open/migrate failures disable the
  sink with one warning naming the path and the fix
  (`getUsageStore()` → undefined, never retried until restart).
  A locked DB surfaces as `SQLITE_BUSY` after the 200 ms
  `DatabaseSync` `timeout`, rolls the batch back, drops it with a
  warn-throttled (60 s) log, and the store keeps serving on the next
  flush. `bodies` cascade-delete works because `node:sqlite`
  enables `PRAGMA foreign_keys` by default — asserted by
  `"retention deletes old rows and their bodies"`.
- **`UsageStore.pruneBefore`** is one method beyond the plan's
  `TraceSink & UsageQueries & { flush; close }` — it is the seam
  `startRetention` calls (typed minimally there as
  `{ pruneBefore(cutoffMs) }`).
- **`~` in `usage_db` expands to the user's home** (`expandHome` in
  env-config.ts): SQLite does not understand `~`, and the §3.11
  default is `~/.babelgate/usage.db`.
- **`observe:` env-wins semantics.** `parseObserve(env, yaml)` is
  shared by `loadConfig` and `loadYamlConfig`; every observe key with
  an env counterpart lets env win, matching v1.2's rule. The env-only
  keys (`metrics`, `ui`, `uiAllowRemote`, `uiAllowedHosts`) are parsed
  now because `ObserveConfig` names them all; they are consumed by
  Tasks 10–12. `wouldCostReference` is YAML-only per §3.11.

**Files outside the Files block:**
- `src/observe/sinks/usage-queries.ts` — split out of
  `usage-store.ts` (478 → ~260 + ~210 lines) for AGENTS.md rule 7
  (single-purpose, ~400 lines): the read path (`RequestRow`,
  `UsageGroup`, `UsageQueries`, `createUsageQueries`) is a separate
  module; `usage-store.ts` re-exports the types so the plan's import
  surface is unchanged.
- `src/services/models.service.test.ts` — its `gatewayConfig` helper
  builds a `GatewayConfig` literal and needed the new required
  `observe` fields.
- `tests/integration/observe.test.ts` — the `"unusable db never
  breaks serving"` test's "app answers chat 200" half (Review Focus 2)
  is an end-to-end assertion and lives in the integration suite; the
  sink-level halves are in `usage-store.test.ts`.

## v1.3 Task 8 — Prices, cost, live prices, would-have-cost (2026-11-07)

- **Bundled table:** `src/cost/prices.json` generated from LiteLLM
  `model_prices_and_context_window.json` at commit
  `77b4644523c20e8338f1986d88d24a5c6ed22b3a` (main @ 2026-11-06),
  3 322 chat-mode models, via the task's own `buildPriceTable`
  transform. Doc reference: LiteLLM repo
  (https://github.com/BerriAI/litellm, MIT — notice added to NOTICE);
  OpenRouter `pricing` field names (`prompt`, `completion`,
  `input_cache_read`, `input_cache_write`, string USD/token) per
  https://openrouter.ai/docs/api-reference/list-available-models.
- **LiteLLM has no `openrouter/` keys** in this snapshot — an
  OpenRouter provider is priced by `live_prices: true` (its own
  `/models` `pricing` block) or a `prices:` override, never by the
  bundled table. The bundled "provider-prefixed key" retry exists for
  `gemini/` only, exactly as the plan's Interfaces spell it.
- **Pricing happens inside `finishTrace`** (`priceTrace` in emit.ts):
  it resolves the winner's `ProviderEntry` from `getConfig().registry`
  and the winning model from the last hop with `outcome === "ok"`, so
  aliases, explicit names and `:`-bearing model ids can never leak
  into the lookup (Review Focus 4). The whole step is wrapped in
  try/catch — a missing config or any lookup failure leaves the trace
  unpriced; it can never break the response.
- **Semantics where the spec is silent:** a request with no winning
  hop (every target failed) or no usage at all stays `costUsd: null`
  — unknown is never conflated with $0 (D8), and a failed upstream
  may still have consumed tokens we cannot see. Partial usage that
  arrived before an abort/error IS priced ("totals computed"). A
  successful JSON reply without usage is not estimated — §3.6 names
  the estimate for streams only; every provider returns usage on JSON
  replies, so a missing one stays `null` rather than a silent
  estimate.
- **Stream estimate:** `estimated` only when `status === "ok"` AND no
  `usage` event arrived — `estimateInputTokens(canonical)` for input,
  new `estimateOutputTokens(observed)` (chars/4 over text + tool-call
  argument deltas, mirroring how the input estimate counts tool
  arguments) for output; `costEstimated: true` rides the same
  TraceFinish flag the formula sets for missing cache prices.
- **`would_cost_reference` is resolved at price time, not load time:**
  parseTarget against the registry; an unresolvable value simply
  skips `wouldCostUsd`. Validating it at load would break the Task 7
  test that loads an `observe:` section naming a provider that is not
  configured.
- **`config.prices` is optional on `GatewayConfig`** so env-only mode
  and existing test literals need no change; lookup order is record
  order (YAML map order), matching "first hit wins" like routes.
- **The model-list cache now stores the raw body** (`getRawModelList`,
  same 60 s TTL, successful fetches only) and `proxyModelList`
  decodes per provider on read — `pricing` survives to live-price
  lookups while the client-facing merge is byte-identical. `source`
  (the request's API dialect) is passed through to the upstream-fetch
  log line; live-price fetches fall back to the ambient trace's
  `sourceApi`.
- **One existing assertion updated:** `"one trace per chat request"`
  expected `costUsd: null` for an ollama winner — now `costUsd: 0`
  with `priceSource: "local"`. That is the task's own feature landing
  (§3.6 step 2: ollama → local $0), not a weakened assertion; the
  rest of that case is untouched.
- **update:prices script:** `npm run update:prices -- <commit>`
  fetches via global `fetch`; the pure `buildPriceTable` is exported
  for the fixture test. In this sandbox the script's fetch had no
  egress, so the table was produced by downloading the file once with
  curl and running the same `buildPriceTable` + write path — the
  script itself is unchanged and the output is what it would have
  written.

**Files outside the Files block:**
- `src/config/env-config.ts` — `GatewayConfig.prices` (optional) and
  the `PriceOverride` interface; `lookupPrice`'s `config` parameter
  is typed `GatewayConfig`, so the field has to live there.
- `src/services/chat-stream.service.ts` — computes the §3.6 stream
  estimate and passes it + `costEstimated` into `finishTrace`
  (emit.ts cannot see the canonical request or the stream's text).
- `src/utils/token-estimate.ts` — `estimateOutputTokens`, the output
  side of the chars/4 estimate the spec's token-estimate owns.
- `src/observe/emit.test.ts` — one case covering pricing inside
  `finishTrace` at unit level.
- `src/config/yaml-config.test.ts` — parse coverage for the new
  `live_prices`/`local`/`prices:` keys (project rule: tests ship with
  the code they test).
- `tests/fixtures/prices/litellm-sample.json` — the 5-model LiteLLM
  sample Step 1 names (new file, no existing fixture touched).
- `scripts/update-prices.test.ts` — Step 1's `update-prices.test.ts`;
  placed beside the script it tests.
- **Fix round 1 (PR #71):** `finishTrace` no longer awaits pricing —
  `priceTrace` runs in the background and the trace is emitted when
  it settles, still priced before emit (a rejected lookup emits it
  unpriced). A cold `live_prices` model-list fetch can take the full
  upstream timeout, and Global Constraints forbid sink I/O on the
  request path; the function is now synchronous (`void`), so
  remaining `await finishTrace(...)` call sites are harmless no-ops.
  Tests that read traces right after a response now wait for the emit
  (`waitForTraces` / `vi.waitFor`) with assertions unchanged. Also:
  negative live prices (OpenRouter's `"-1"` for dynamically priced
  models) are treated as absent — a negative `prompt`/`completion`
  drops the live row so the lookup falls back to bundled (§3.6
  3→4); a negative cache price falls back to `input` at compute time.

## v1.3 Task 9 — Tool-call diagnostics and opt-in repair (2026-11-07)

- **Diagnostics and repairs reach the trace through the ambient
  scope** (`currentTrace()` push), the same pattern `recordNote`
  established for `notes` in Task 6 — `TraceFinish`/`emit.ts` is
  untouched, which also removes any overwrite hazard: the stream
  transform pushes repairs and held-call diagnostics mid-stream,
  before `finishTrace` runs. "diagnostics/repairs into finishTrace"
  is satisfied because they sit on the trace it emits.
- **`diagnoseArguments` treats `""` as `{}`** — the providers' "no
  arguments" convention `parseToolArguments` already encodes — so an
  empty argument string is never `invalid_json` (though a declared
  `required` list still makes it `missing_required`).
- **`fenced_json` requires JSON inside the fences**: a fence around
  non-JSON is `invalid_json` — the spec's condition is "JSON inside
  markdown fences".
- **`unknown_tool` fires whenever the call's name is absent from the
  request's `tools`** — including a request that declared no tools at
  all (the name is then trivially "not in the request's tools").
- **`repairArguments` never runs on parseable input** — the first
  check is `JSON.parse`, so for any valid JSON (including
  non-objects) it returns undefined; a repaired result must still
  parse to an object or nothing is applied (partial repairs are
  never shipped).
- **The stream transform sits AFTER the recording decoder**, so
  `observed` — and the reassembled response finish() diagnoses —
  keeps the original arguments, as §3.7 requires ("Diagnostics are
  computed on the original arguments").
- **Stream reassembly now runs unconditionally in `finish()`** (was
  gated on the ring): §3.7 needs the reassembled response for
  diagnostics either way. `snapshot()` still no-ops when the ring is
  off, so ring-off streams do no capture work beyond the reassemble
  itself.
- **Held-at-end calls are released unrepaired** — a truncated stream
  gets no repair pass — with an argument-shape diagnostic when one
  applies (a held call whose text happens to parse to an object needs
  none). Released per index in index order before `message_end`/`error`.
- **`repairArguments` lives in `tool-diagnostics.ts`** — the plan's
  Interfaces list the two produced files without assigning each
  function; diagnose and repair are §3.7's two halves and the
  non-stream path uses both, while `tool-repair-stream.ts` holds the
  canonical-event transform.
- **`repair_tool_calls` is YAML-only** (no env var): the task's Files
  block does not name `env-config.ts`, and the flag is per-provider
  in the registry, so env-only mode simply never enables repair.
- **`src/observe/trace.ts` needed no type changes** — Task 5 already
  declared `ToolCallDiagnostic`/`ToolCallRepair` exactly as the
  Interfaces spell them; the edit only drops the "(Task 9)" comments.
- **The inspector's `response.canonical` shows the ORIGINAL arguments
  on both paths** — non-stream snapshots a deep copy taken before the
  repair loop rewrites the decoded response (the stream path already
  reassembles the pre-transform `observed` events); the repair itself
  is recorded on `trace.repairs`.

## v1.3 Task 10 — `/metrics` Prometheus endpoint (2026-11-07)

- **New runtime dependency `prom-client@15.1.3`** (plan Tech Stack; latest
  stable, published 2024-06-27). `registry.metrics()` is async in v15 —
  the route awaits it.
- **`prom-client` is deprecated on npm** ("prom-client has been replaced
  by @prometheus-io/client"; registry change 2026-08-25;
  `@prometheus-io/client` was at 0.16.1, pre-1.0). Owner decision
  (2026-11-07, PR #73): keep `prom-client@15.1.3` for v1.3; follow-up
  after 1.3.0: evaluate moving to `@prometheus-io/client` once it is
  stable. Metric names and the text exposition don't depend on the
  library, so a later swap doesn't change `/metrics` for scrapers.
- **The metrics sink is created lazily** by `getMetricsSink()` — the
  `/metrics` route, the `incAux` call sites and `reportSinkError` all go
  through it, so `METRICS=off` means no prom-client objects exist at
  all. `registerSink` is now idempotent so the singleton re-registers
  after `resetSinks()` instead of silently detaching (sinks registered
  during an `emitTrace` iteration are a no-op duplication risk, not a
  bug).
- **`reportSinkError` lives in `emit.ts`** (owner decision): it calls
  `getMetricsSink()?.incSinkError` inside a try/catch — `METRICS=off` or
  an unconfigured environment makes it a no-op, and it can never throw
  inside `emitTrace`'s own catch. The store/retention modules import
  only `emit.ts`, never `metrics.ts` or `prom-client`.
- **`provider`/`model` labels come from the routed hop** — the winning
  hop when one exists, else the last attempted (spec: "the routed
  model, never the raw requested string"). A trace with zero hops
  (failure before the attempt loop) emits empty provider/model labels.
- **`babelgate_fallbacks_total` counts fallback edges**: each hop
  attempted after a failure increments `{from_provider: <previous
  hop>, outcome: <this hop's outcome>}` — the spec names the labels but
  not the counting rule; pairwise edges keep "did falling back from X
  work" answerable.
- **`babelgate_tool_call_repairs_total`'s `code` is the repair step**
  (`strip_fence`/`extract_object`/`trailing_comma`), parallel to the
  failures counter's diagnostic codes.
- **Tokens/cost count the winning hop only; `babelgate_unpriced_requests_total`
  increments only when a winner exists and `costUsd` is null** — an
  unrouted request has no routed model to label, and a failed request
  is counted by status, not as unpriced.
- **`capLabel` keeps a process-wide 100-value budget per label name**;
  `resetMetricsSink()` clears it for test isolation (same pattern as
  `resetUsageStore`).
- **Files outside the Files block:** `src/observe/sinks/usage-store.ts`
  and `src/observe/retention.ts` — the owner decision for Review Focus
  2 requires `reportSinkError("usage-store")` at the batch-dropped
  catch, the retention catch and the `getUsageStore()` disable path
  (failures that never reach `emitTrace`); `emit.test.ts` was not
  touched — existing tests still pass unchanged.

## v1.3 Task 11 — OpenTelemetry traces (2026-11-07) · OWNER GATE

- **New runtime dependencies** (plan Tech Stack; consistent
  2026-10-06 release family, every version ≥ 7 days old):
  `@opentelemetry/api@1.9.1` (api 1.10.0 is out but
  `sdk-trace-base@2.12.0` peers `>=1.3.0 <1.10.0`),
  `@opentelemetry/sdk-trace-base@2.12.0`,
  `@opentelemetry/resources@2.12.0`,
  `@opentelemetry/exporter-trace-otlp-http@0.223.0`. The
  0.300.0/3.x generation was skipped: it was published 2026-11-05
  (under 7 days) and `sdk-trace-base` has no 3.x stable — it was
  split into `sdk-trace` (3.x) plus a shim (2.12.x), so the named
  package pins the 2.x family. Follow-up: revisit when
  sdk-trace-base ships a 3.x stable or the plan switches to
  `@opentelemetry/sdk-trace`.
- **Semconv pin (Step 0):** verified every spec §3.8 attribute name
  against `open-telemetry/semantic-conventions-genai`
  `docs/gen-ai/` at `e6658f14c9d9ea0760825f029cb82e7673f48fab`
  (2026-11-06, newest commit touching docs/gen-ai on 2026-11-07).
  No renames; all four provider names (`openai`, `anthropic`,
  `gcp.gemini`, `ollama`) are well-known `gen_ai.provider.name`
  values there.
- **The sink is registered in `index.ts`** when
  `OTEL_EXPORTER_OTLP_ENDPOINT` is set — `createOtelSink` is the only
  place the @opentelemetry packages are imported (dynamic import;
  the module's other OTel references are type-only, so `import
  otel.ts` alone loads nothing). A sink that cannot initialize warns
  and disables itself. `BasicTracerProvider` + `envDetector` honour
  the standard `OTEL_*` variables (sampling, `OTEL_SERVICE_NAME`,
  `OTEL_RESOURCE_ATTRIBUTES`); the exporter reads
  `OTEL_EXPORTER_OTLP_*` itself. The provider is NOT registered as
  the global tracer provider — babelgate does not hijack a host
  app's tracing.
- **Span timing is reconstructed, not measured** (spec: spans are
  built after the fact). Server span = `[startedAt,
  startedAt + totalMs]`; each hop span = `[cursor, cursor + hop.ms]`
  chained from `startedAt`, because `Hop` records only `ms` — the
  decode/plan time before the first attempt folds into the first
  hop's span. Exception: when `trace.stream` is true the winning
  hop's `ms` is only time-to-headers (`postStream` resolves at the
  upstream headers), so its span ends at `startedAt + totalMs` —
  the request end, same as the server span — per the GenAI
  client-span convention that the span covers the call until the
  response is fully received. All other hops, and every hop of a
  non-stream trace, still chain by `ms`; an aborted stream ends the
  winner's span at request end too, with no ERROR status. Note:
  `span.end(ms)`/`startTime: ms` treat numbers below
  `performance.timeOrigin/2` as relative clock readings, so tests
  must use realistic epoch timestamps.
- **Attribute placement** (spec lists the names, not the split):
  `gen_ai.*` on the CLIENT hop spans (`gen_ai.request.model` = the
  hop's routed model; `gen_ai.response.model` = the hop model, the
  only responder we know); the SERVER span repeats request-level
  facts (`gen_ai.request.model` = the requested string, usage,
  finish reasons, winner's provider name). `babelgate.provider` =
  the configured provider NAME on each hop span and the winner on
  the server span (the type already goes in `gen_ai.provider.name`);
  `babelgate.fallback_hops` = `hops.length - 1` (0 for direct or
  unrouted requests); `babelgate.cost_usd` only when `costUsd` is
  non-null (a local $0 row emits `0`, a distinct value from
  absent).
- **Trace usage/finish facts belong to the winning hop only**: the
  last hop with outcome `ok` gets `gen_ai.usage.*`,
  `gen_ai.response.finish_reasons`, `gen_ai.response.model` and
  `gen_ai.request.max_tokens`; failed hops get `error.type`
  (upstream HTTP status for `http_error`, else the outcome name
  `timeout`/`transport`) and ERROR status. `gen_ai.request.max_tokens`
  is `maxTokensClamp.to` — the trace only carries the request's
  max_tokens when a clamp applied, so the attribute is absent
  otherwise.
- **`traceparent` becomes the remote parent** by storing the raw
  header on `trace.parentTraceparent` in observeMiddleware (spec
  name for the field), then `parseTraceparent` → `setSpanContext` —
  no global propagator needed. W3C validity rules applied
  (lowercase hex, version ≠ `ff`, non-zero ids; only the sampled
  flag is propagated). Nothing is injected upstream.
- **Aborted requests are not span errors**: `error.type` / ERROR
  status only for `status: "error"` — a client disconnect is a
  cancellation, not a server fault.
- **Content is never exported**: the sink reads only the §3.8 field
  list; `bodies` is already stripped by emitTrace, and
  `OTEL_INSTRUMENTATION_GENAI_CAPTURE_CONTENT` is deliberately
  ignored (sentinel test).
- **Tests use a `RecordingExporter`, not `InMemorySpanExporter`** —
  the latter's `shutdown()` clears its span list, which would erase
  the flushed batch before assertions.
- **The JS OTLP/HTTP exporter posts `application/json`** (not
  protobuf) to `/v1/traces` — verified end-to-end against a local
  receiver with a real request (incoming traceparent → child server
  span → hop span, all attributes exported). The plan's Jaeger
  screenshot step stays with the conductor — Docker cannot run in
  this sandbox.
- Owner decision (2026-11-08, PR #74): the four @opentelemetry
  dependencies are accepted as pinned (api 1.9.1, sdk-trace-base
  2.12.0, resources 2.12.0, exporter-trace-otlp-http 0.223.0);
  revisit the 3.x generation after 1.3.0.
- `server.port` is not emitted: semconv marks it conditionally
  required with `server.address`, but spec §3.8 does not list it;
  the spec wins. Candidate for a later spec revision.
- An incoming `traceparent` with the sampled flag off yields
  non-recording spans (parent-based sampling, OTel default), so
  nothing is exported for that request.
- **Files outside the Files block:** none.

## v1.3 Task 12 — `/ui/api` + access control (2026-11-08)

- **`src/config/env-config.ts` needed no change** though the Files block
  names it: `UI`, `UI_ALLOW_REMOTE` and `UI_ALLOWED_HOSTS` were
  already parsed by `parseObserve` in Task 7 (env-only keys, no YAML
  `observe:` counterparts — spec §3.11 names env vars for these
  four).
- **`traceStarted(requestedModel)`** is the emit.ts `started` hook:
  `onTraceStarted(listener)` subscribes, `traceStarted` reads the
  ambient trace and fires `{id, client, sourceApi, requestedModel,
  startedAt}`. It is invoked at the one point the model is known —
  `proxyRequest` right after `modelFromPath ?? canonical.model`,
  before `planRoute`, so `/live` shows the request in flight before
  the first upstream call. Listeners are try/catch'd: a hook never
  affects a response; `resetSinks()` clears them.
- **`finished` reuses the sink fan-out** rather than a second hook:
  live.ts registers a `"live"` `TraceSink` — not in `BODY_SINKS`, so
  emitTrace hands it the bodies-stripped copy — and maps trace →
  `RequestRow` via the shared `traceToRow` in
  `src/observe/sinks/usage-queries.ts` (`provider` = `trace.winner`,
  `model` = last `ok` hop's model) — the same mapping the usage
  store inserts. A disabled usage store does not affect the feed.
- **Files outside the Files block:** `src/services/proxy.service.ts`
  — one line calling `traceStarted(requestedModel)`. Required
  because the started event carries `requestedModel`, which only
  exists after the body is decoded; the observe middleware (the
  other candidate call site) only knows the placeholder. No other
  pipeline file was touched. Fix round 2 added
  `src/middleware/require-api-key.ts` (export `safeEqual`, imported
  by ui-api/access.ts), `src/observe/sinks/usage-queries.ts` and
  `src/observe/sinks/usage-store.ts` (the shared `traceToRow`) —
  refactors removing duplicated logic, no behaviour change.
- **Error payloads** are `{error: {code, message}}` from the
  routes themselves (codes: `VALIDATION_ERROR` 400, `FORBIDDEN` 403,
  `NOT_FOUND` 404); UI=off answers the global 404's exact body
  (`{error: {message, code, status}}`) so a probe cannot tell the UI
  exists. Key failures are 403 (the plan's only non-400/404 status);
  the SPA treats 401/403 alike (Task 13's contract).
- **The accepted key styles are a subset of the proxy's**: Bearer
  and `x-api-key` only — `?key=` and `x-goog-api-key` are not
  accepted on `/ui/api`, per spec §3.9's wording and to keep keys
  out of URLs/logs.
- **The Host check compares the port-stripped hostname**
  (case-insensitive) against `localhost`, `127.0.0.1`, `[::1]` or
  `UI_ALLOWED_HOSTS` (an entry with a port matches the full Host
  header too). A missing Host is refused. Only these three literal
  loopback names — not `*.localhost` or other `127/8` addresses —
  match the spec list.
- **Envelopes the spec table left open:** list →
  `{rows, nextCursor?}` (the `UsageQueries` return verbatim);
  detail → `{row, bodies, reason?}` per the plan's interface;
  usage → `{groups}` with each `UsageGroup` plus `cacheHitRatio`
  (`cacheRead/input`, null at 0 input — `inputTokens` include
  cached tokens per §3.6's formula); plan → the `RoutePlan` itself.
  `limit` defaults to 50, max 500 (400 above: the store read is
  synchronous); `from`/`to` default to all
  time; `group` defaults to `day`.
- **A disabled usage store answers empty** (`{rows: []}`,
  `{groups: []}`, 404 on detail): the Requests and Usage screens
  load with USAGE_STORE=off.
- **Dry-run plans pass `estimatedInputTokens: 0`**: without a body
  there is no estimate, so a `when.min_input_tokens` rule never
  matches — documented on the route.
- **Tests are colocated (`src/ui-api/*.test.ts`) and self-contained**:
  `tsconfig.json` `rootDir: ./src` bars imports of `tests/mocks` and
  `tests/fixtures`, so each file carries a minimal local msw ollama /
  catch-all counter instead of the shared upstream mocks.
- **Verified live**: `ts-node src/index.ts` against a stub ollama —
  chat → `/requests` row → detail bodies (all four stages) →
  `/usage`, `/routing`, `/routing/plan`, `/live` (started+finished
  SSE), and the three refusals (missing header 403, foreign Host
  403, OPTIONS with no access-control-allow-* headers). Transcript
  in the PR.

## v1.3 Task 13 — UI scaffold, Requests + Inspector (2026-11-08) · OWNER GATE

- **New dev dependencies, pinned to latest stable on 2026-11-08:**
  `preact@11.2.0`, `vite@8.3.6`, `@preact/preset-vite@2.10.6`,
  `happy-dom@21.0.4`, `@playwright/test@1.65.0` (all `^`-ranged in
  package.json; exact versions resolved in package-lock.json).
  vitest 3.2.4's vite range (`^5 || ^6 || ^7`) doesn't cover vite 8,
  so the UI build uses vite 8.3.6 while vitest keeps its own nested
  vite 7 — that is why `ui/vitest.config.ts` configures esbuild's
  `jsxImportSource: preact` directly instead of loading the preset
  plugin (the plugin would run under the wrong vite major). It also
  pins `root` to `ui/`; without it `--config ui/vitest.config.ts`
  runs the whole server suite a second time.
- **Files outside the Files block:** `ui/src/components/AuthPrompt.tsx`
  — the 401/403 UI the plan's Interfaces require ("the key prompt or
  the access hint text") is shared by both screens, so it lives in
  one component rather than duplicated JSX. `ui/e2e/mock-server.ts`
  (the tiny server the Interfaces block names for reusing
  `tests/mocks/upstreams.ts`) and the colocated
  `ui/src/screens/*.test.tsx` files (the block's `ui/src/*.test.ts(x)`
  glob reads as top-level only; colocation matches the repo's
  src/*.test.ts convention). `src/app.test.ts` — the `UI=off` static
  route needed a server-side test; the plan's test list covers the UI
  unit tests only. `.gitignore` + `.dockerignore` — Playwright writes
  `test-results/` (pinned to `ui/test-results/` via `outputDir`);
  keeping build artifacts out of git and the image is part of the
  scaffold this task owns.
- **`vite build ui`, not `vite build -c ui/vite.config.ts`:** root
  positional arg picks up `ui/vite.config.ts` and `ui/index.html`
  with `outDir: "../dist/ui"`, `base: "/ui/"`, `emptyOutDir: true`
  verbatim from the plan.
- **`tsc -p ui` checks `ui/src` + the config files only.** `ui/e2e/`
  is excluded: mock-server.ts imports `tests/mocks` (outside the ui
  root) and runs through `ts-node --project tsconfig.json
  --transpile-only` — `--project` pins the root tsconfig because
  `ui/tsconfig.json`'s ESNext module setting otherwise makes
  ts-node reparse the e2e file as ESM (learned the hard way: the
  first smoke run 502'd on exactly that).
- **The "not retained" message is the spec §3.9 copy verbatim**,
  including the literal "N" — `/ui/api` exposes no inspector-buffer
  size to substitute, and the task pins the exact copy.
- **Live updates use `fetch` + manual SSE parsing, not EventSource**:
  EventSource cannot send `x-babelgate-ui: 1`, which access.ts
  requires on every `/ui/api` route. Reconnect is exponential
  backoff 0.5 s → 30 s; a 401/403 reports once and stops (a saved
  key may fix it, blind retrying cannot).
- **`/ui` static mount reads `getConfig()` per request** (same
  pattern as uiAccess) so `UI=off` + `resetConfig()` takes effect
  without rebuilding the app; the fallback answers index.html for
  any GET miss (SPA hash routes) and defers to the global 404 for
  non-GET or a missing build.
- **Screenshots:** produced by the Playwright smoke run but not
  committed (no binaries in the repo); reproduction steps are in the
  PR description for the conductor to capture.
- **Docker step: run by the conductor** (sandbox cannot run docker).
  `COPY ui ./ui` lands before `RUN npm run build`; `.dockerignore`'s
  `dist` exclusion is fine since `vite build` recreates `dist/ui`
  inside the stage.
- **Fix round 1 (PR #77), files outside the Files block:**
  `src/ui-api/static.ts` + `src/ui-api/static.test.ts` — the `/ui`
  static mount moved out of `src/app.ts` into `uiStatic(config, uiDir)`
  so the no-key loopback rule (spec §3.9 Access, "others get 403 with
  a hint") can be tested with a fake socket address the same way
  `access.test.ts` does. `ui/src/api.test.ts` — the plan's
  `ui/src/*.test.ts(x)` glob covers it; created for the SSE backoff
  test. Behaviour changes in the same commit: `/ui` now calls `next()`
  for `/api` paths (an unmatched `/ui/api` gets the JSON 404, not
  index.html), the static mount applies the loopback/`UI_ALLOW_REMOTE`
  rule when no key is set, live `started`/`finished` inserts are
  filtered with the server's exact-match semantics (pending rows hide
  while a provider or status filter is set), and the live reconnect
  backoff now starts at 500 ms as documented (was 1000 — `attempt++`
  ran before the delay).

## v1.3 Task 14 — UI Usage + Routing screens (2026-11-09)

- **"Stacked bars of cost per day" resolved as paid + would-have-
  paid:** `/ui/api/usage` only supports single-dimension groups
  (`day | model | provider | client`), so the day×group matrix the
  plan's wording could imply (cost per day stacked by model/client)
  is not available from the API — extending it would have meant a
  Task 12 surface change outside this task's Files block. The daily
  bar instead stacks `costUsd` (what was paid) on `wouldCostUsd`
  (what the local rows would have cost at the reference price, spec
  §3.6) — the only cost split the API exposes — so each day's stack
  reads as spend + savings and matches the "saved ≈ $X" headline.
  The model/client group-by drives the totals table; tokens per day
  are the LineChart series.
- **Files outside the Files block:** `ui/index.html` — the plan
  requires "CSS-variable colours for light and dark" and light+dark
  PR screenshots, but the only palette was dark and every style lives
  in index.html's `<style>` block. Added a
  `@media (prefers-color-scheme: light)` palette, moved the hardcoded
  status and JSON-tree colours onto variables (`--ok`, `--err`,
  `--warn`, `--json-*`) so both schemes stay consistent, defined
  `--series-1..6` for chart series in both palettes, and added the
  `.panel`, `.legend`, `svg.chart`, `.usage-totals`, `h2` and
  `header a.active` rules the new screens use. No markup or script
  changed.
- **X-axis edge labels anchored `start`/`end`** on the LineChart: the
  first and last day sit exactly on the viewBox edge, where centred
  text clips (seen in the first screenshot pass).
- **Group-by is `model | client` only**, as the plan names (the API
  also accepts `provider`; left out to stay on the named interface).
- **Screenshots (light and dark):** produced locally with Playwright
  against the built app + mock upstreams — reproduction steps in the
  PR description; not committed (Task 13 precedent: no binaries in
  the repo).
- **Fix round 1 (PR #78): unpriced groups never render "$0.0000".**
  When every request in a group or range is unpriced the cost and
  saved figures show "—" (there is no priced sum; $0 would claim one),
  and partial groups show "$X + N unpriced" instead of a bare dollar
  figure. `saved` gets the same treatment because an unpriced request
  has no reference price either — "saved ≈ $0.0000" would imply the
  value was computed. Behaviour change in `ui/src/screens/Usage.tsx`
  (`fmtCost` shared by the group table and the totals line); the
  "unpriced requests are never summed as $0" test now asserts the
  cell text and the absence of "$0.0000", plus a partial-group case.
- **Fix round 1 (PR #78), files outside the Files block:**
  `src/ui-api/static.ts` (Task 13 code) — the SPA fallback passed an
  absolute index.html path to `res.sendFile`; send()'s dotfiles check
  then rejected any install path containing a dot segment (~/.nvm,
  ~/.npm/_npx, ~/.local) and `/ui/<client route>` 404'd. Now
  `sendFile("index.html", { root: uiDir })` so the check sees only the
  filename. New `src/ui-api/app.test.ts` — a supertest case against a
  real express app serving a `…/.hidden/ui` dir (the static.test.ts
  sendFile fake cannot see this failure; its call-args assertion was
  updated to the new signature).
- **Fix round 2 (PR #78): three owner-reviewed items.** Axis labels
  moved out of the viewBox-stretched `<svg>` into an `.axis-labels`
  HTML strip under each chart — SVG text scaled with the page width
  (~20px at 1280px); the strip is a fixed 12px like the legend at any
  container width, positioned by percentage so each label still sits
  under its bar/point, and the LineChart edge anchoring is kept via
  the first/last span's inline transform. The usage range is now
  exactly `days` UTC calendar days ending today (`from` = 00:00:00Z
  of today − (days−1), `to` = now, computed once and shared by the
  /usage queries and fillDays) — "7 days" was rendering 8 slots
  because `to − 7d` floors to the previous UTC day. `RoutingInfo`
  types `prices` as `{ target: string; price?: Price; source?:
  PriceSource }[]` with `Price`/`PriceSource` exported from
  `ui/src/api.ts` matching src/cost/price-table.ts; the Routing
  screen's local `Price` interface and `as` cast are gone.
- **Fix round 2 (PR #78), files outside the Files block:**
  `ui/src/api.ts` — the typed `/routing` prices contract lives beside
  the other /ui/api types (`ui/index.html` was already declared in
  this entry for the palette/rules work).

## v1.3 Task 15 — Playground (API + screen) (2026-11-09)

- **`sourceApi` for playground rows is `"playground"`** — the task
  names `client: "playground"` but nothing the spec or plan says
  what a canonical-in request's source dialect is. `RouteLogRecord
  .sourceApi` widened to `Provider | "playground"` (trace.ts
  `newTrace`, emit.ts `TraceStarted` with it; only the log field,
  metrics label, OTel span name and the `source_api` TEXT column
  consume it — a `Provider | "playground"` log/log-label value).
  `models.service`'s `source?: Provider` params widened the same way
  because they receive `currentTrace()?.sourceApi`. The `source`
  body stage is intentionally not captured for playground requests
  (there is no source dialect distinct from canonical); the
  inspector shows "not captured".
- **Per-model trace scope lives inside `streamCanonical`.** An
  async generator's body sees the AsyncLocalStorage context of
  whichever frame calls `next()` (verified on Node 22: creation
  context does not survive), so the returned iterable re-enters
  `runWithTrace` on every pull and on the early-close `return()`.
  Request ids are `${req.id}:${index}` — `requests.id` is a PRIMARY
  KEY so the 2–4 models need distinct ids that still group under
  the spawning request.
- **`done`'s `usage`/`costUsd`/`ms` come from the emitted trace,**
  not re-computed in the route: the winning provider/model only
  exists inside the pipeline, and `costUsd` exists only after
  finishTrace's background pricing. A `playground` sink resolves a
  per-requestId waiter registered before iteration (emit is ≥1
  microtask after finishTrace; 65 s cap so a sink fault can't hold
  the SSE open). The error path sends `event: error` immediately
  without waiting — its trace still emits normally.
- **stream-pipeline refactor:** `runStreamPipeline` was an
  upstream→decode→encode loop; the playground needs the middle of
  it, so the read/idle/wire-tap/termination core is now
  `streamCanonicalEvents` (`AsyncGenerator<CanonicalStreamEvent>`)
  and `runStreamPipeline` is the encoder wrapper. Byte-for-byte
  identical wire behaviour (abort emits no tail, terminal events
  cut mid-batch, failure kinds/messages unchanged). The same
  extraction shares the attempt callback and the finish-trace
  block between `proxyChatStream` and `streamCanonical`.
- **Fix-round splits (rule 7):** `chat-stream.service.ts` had grown
  to 507 lines, so the shared streaming helpers live in
  `src/services/stream-attempt.ts` (`attemptStreamTarget`,
  `observedDecoder`, `finishStreamTrace`, `stampTtfb`,
  `UpstreamAttempt`) and the playground entry lives in
  `src/services/canonical-stream.service.ts` (`streamCanonical`,
  `StreamCanonicalContext`) — `chat-stream.service.ts` keeps the
  plan's `streamCanonical` export contract via a re-export (helpers
  in a third module so there is no import cycle). `ui/src/api.ts`
  had grown to 455 lines, so `streamPlayground` and its
  request/handlers types moved to `ui/src/playground-api.ts`
  (`uiFetch`/`parseSseChunk` exported from `api.ts`). Pure moves,
  no behaviour change.
- **Files outside the Files block:** `src/services/stream-pipeline.ts`
  and `src/services/models.service.ts` (above);
  `src/services/stream-attempt.ts` and
  `src/services/canonical-stream.service.ts` (the rule-7 split
  above); `src/routing/route-log.ts`,
  `src/observe/trace.ts`, `src/observe/emit.ts` (the `sourceApi` union);
  `ui/src/api.ts` (`streamPlayground` — EventSource cannot send
  `x-babelgate-ui`, so a fetch+reader SSE client like `streamLive`;
  later moved to `ui/src/playground-api.ts` under the same rule-7
  split); `ui/src/main.tsx` (`#/playground` route + nav); `ui/index.html`
  (`.pg-*` column/form styles — all styles live in its `<style>`).
- **Sandbox note:** `npx playwright install chromium` cannot write
  `~/.cache/ms-playwright`; `scripts/ci/ui-smoke.sh` was run with
  `PLAYWRIGHT_BROWSERS_PATH=.claude/ms-playwright` (the existing
  local install) — PASS. `smoke-pack.sh` run with the standing-notes
  npm proxy/cache env — SMOKE PASS.

## v1.3 Task 16 — Privacy canary; recipes, examples, README, architecture doc (2026-11-09)

- **The canary passed on arrival** — no owning-sink fixes were needed.
  `tests/integration/privacy-canary.test.ts` plants four distinct
  sentinels (prompt, tool argument, completion, provider key) with
  every sink on — log, body-ring, usage-store (`:memory:`), metrics,
  an OTel sink with a recording in-memory exporter, and the live SSE
  feed on a real listener — and asserts all four are absent from the
  serialized log output, `/metrics`, exported spans, `/ui/api/live`,
  `/ui/api/routing`, `/ui/api/requests` rows and the `requests` table,
  while the content canaries are present in `getBodyRing()` and, only
  with `LOG_BODIES=true`, the `bodies` table. The key is absent
  everywhere including the ring (headers are never captured).
- **Log-surface check serializes the emitted form, not the raw call
  args.** `pino-http` passes the live Express `req`/`res` objects to
  the child logger; pino's serializers (whitelisted fields, credential
  headers redacted) decide what reaches the wire — `req.body` is never
  logged. Inspecting raw args would flag `req.body` as a false leak, so
  the test applies `stdSerializers.req/res/err` to each logged arg
  before searching (mirroring what pino emits). This is a faithful
  approximation of the log output: serializers run per-child, and the
  spy sees pre-serialization args.
- **`docs/architecture.md` was created, not modified** — the plan's
  Files block says "Modify" and spec §3.11 says it "gains the observe
  layer", but no such file existed on main (no architecture doc has
  ever been committed). It now documents the whole pipeline with the
  observe layer, the sink table, `/ui/api` access control and the
  testing layout.
- **"A Task 13/14 screenshot" resolved as a committed PNG** —
  `docs/assets/ui-requests.png` (the Requests screen, dark, captured
  from the real UI by the conductor's Playwright run; the untracked
  `.claude/ui-shots/` copy is the same file). `docs/assets/` already
  holds `demo.gif`, so this follows repo convention; Task 13's "no
  binaries" note covered smoke-test artifacts, not a docs asset the
  plan explicitly requires.
- **`examples/multi-provider.yaml` is intentionally unchanged** — the
  task's verbatim changes name `examples/claude-code-hybrid.yaml` only;
  `src/config/examples.test.ts` still loads both.
- **The existing `"endpoint lines"` assertion gained the `UI` row**
  (`toEqual` kept exact) — the new output demands it; the new case
  `"endpoint lines include the UI"` asserts the line by name.
- **Files outside the Files block:** `docs/assets/ui-requests.png`
  (above). Everything else matches the block.
- **Fix round 1:** two doc-accuracy defects — the gemini-cli recipe's
  endpoint table implied 0.66.0 calls `:countTokens` (the Task 1
  recording saw only `:streamGenerateContent` and `:generateContent`;
  rows now say "not called by 0.66.0"), and the observability recipe's
  `docker run` passed `--config` after the image name (no ENTRYPOINT —
  it replaces the CMD and fails to start); now `-e BABELGATE_CONFIG=…`
  before the image.
- **Follow-ups:** none — Task 17's gate files and Task 18's CHANGELOG
  are their own tasks.

## v1.3 Task 17 — Live-suite cases; release gates A, A-cache, B, C (2026-11-09) · OWNER REVIEW

- **What shipped:** `tests/live/observe.live.test.ts` (three cases —
  `gemini countTokens against babelgate`, no upstream needed; the
  OpenRouter `anthropic/claude-haiku-4.5` cache-read pair under
  `OPENROUTER_API_KEY`; and the conductor's Gemini 3.x
  parallel-functionCall case under `GEMINI_API_KEY`),
  `scripts/gates/observe-check.ts` (the gates' observability half),
  `scripts/gates/gemini-cli-edit.sh` (gate B), the `OBSERVE_CHECK`
  wiring in `scripts/gates/claude-code-edit.sh`,
  `examples/claude-code-openrouter.yaml` (gate A),
  `examples/gate-c-hybrid.yaml` (gate C), and the retirement
  of `docs/gates/gpu-ollama.md` per D10.
- **OBSERVE_CHECK semantics** (resolved): `OBSERVE_CHECK=1` runs
  `observe-check.ts --base <url> --client claude-code --since <start>`
  after the edit task; any other value is appended as extra flags
  (A-cache runs `OBSERVE_CHECK="--expect-cache-read"`). In `config`
  mode the script derives flags from the YAML so the plan's gate
  commands produce the plan's flag lists: `live_prices: true` →
  `--expect-cost`, two or more providers → `--expect-providers` in
  file order, `would_cost_reference` → `--expect-saved`. `cache_hints`
  is deliberately NOT derived: gate C's OpenRouter target
  (`qwen/qwen3-coder`) reports no cache reads, so deriving
  `--expect-cache-read` would fail a healthy run. `gemini-cli-edit.sh`
  runs the check unconditionally with `--client gemini-cli` (gate B's
  command shows no OBSERVE_CHECK and expects `OBSERVE PASS`).
- **`--since <epoch-ms>` and `USAGE_DB=<temp>`:** "a row exists for
  `--client` since start" is made exact two ways — the gate scripts
  always point `USAGE_DB` at a temp file (so the owner's real
  `~/.babelgate/usage.db` is untouched) and pass the gate's start
  time as `--since`. `--since` is an addition to the named interface;
  every named flag is implemented verbatim.
- **Expectation semantics:** `--expect-cost` = some client row has
  `costUsd` non-null; `--expect-cache-read` = some row has
  `cacheReadTokens > 0`; `--expect-providers a,b` = each name appears
  as a row's `provider`; `--expect-saved` = some row has `wouldCostUsd`
  non-null. The inspector check requires all four stages on the latest
  row's body (`source`, `canonical`, ≥1 `target`, `response`).
- **Gate C config (owner decision, PR #81, option 2):** gate C runs
  `examples/gate-c-hybrid.yaml` — `claude-*haiku*` → CPU Ollama
  `ollama/qwen2.5-coder:3b`, `claude-*` →
  `openrouter/qwen/qwen3-coder` with the 3b as the outage fallback,
  and `would_cost_reference` set. The shipped
  `examples/claude-code-hybrid.yaml`, its recipe and the README hybrid
  block are unchanged, so they keep showing local-first routing and
  `min_input_tokens`. This deviates from the plan's gate C command,
  which names `claude-code-hybrid.yaml`. Revised 2026-11-13 (owner
  decision, PR #81): Claude Code 2.1.322 requests `claude-opus-5-5`
  for every call, background calls included, so the `claude-*haiku*`
  rule never matched and no request reached Ollama. Gate C now routes
  by estimated input size: `claude-*` with `min_input_tokens: 4000` →
  `openrouter/qwen/qwen3-coder` (3b fallback), other `claude-*` →
  `ollama/qwen2.5-coder:3b`. The shipped `examples/claude-code-hybrid.yaml`
  has the same dead haiku rule: follow-up, not changed here.
- **Live check from PR #58 (decision 1a):** `parallel tool calls in
  history are accepted` sends a Gemini-format request — a model turn
  with two `get_weather` functionCalls and matching functionResponses
  as the last content (the validated current turn) —
  to `gemini → gemini` on `liveModel('gemini')` (a 3.x id). Expected:
  200. Result: 200 on `gemini-3.8-flash` (owner live run, 2026-11-13).
- **Files outside the Files block:** `examples/claude-code-openrouter.yaml`
  (created — the plan's Step 2 names it), `examples/gate-c-hybrid.yaml`
  (gate C's config — owner decision, PR #81, option 2),
  `scripts/gates/observe-check.test.ts`
  (rule: tests ship with the code they test — pure checks over
  `evaluateObservations`/`metricTotal`, no network).
- **Gate runs (owner, to be recorded):**
  - **Live suite:** `npm run test:live` — `72 passed / 72 (2026-11-13,
    sequential: npx vitest run --config vitest.live.config.ts
    --no-file-parallelism). openai and anthropic targets skipped: their
    keys in .env return 401 upstream. All three new observe cases
    passed, incl. "parallel tool calls in history are accepted" on
    gemini-3.8-flash (200). A parallel (default) run had 12
    OpenRouter-only failures (504 after 30 s, 429 "Provider returned
    error", one "operation was aborted"); the same tools request took
    0.7–1.2 s direct and 3.7 s through babelgate with a byte-identical
    upstream body, and the sequential re-run passed 37/37 openrouter
    cases: load on OpenRouter's qwen3-coder providers, not babelgate.`
  - **Gate A:** `OBSERVE_CHECK=1 scripts/gates/claude-code-edit.sh config
    examples/claude-code-openrouter.yaml`, `CLAUDE_CODE_MAX_OUTPUT_TOKENS`
    unset → `GATE PASS + OBSERVE PASS (7 rows, providers: openrouter).
    Claude Code 2.1.322, openrouter/qwen/qwen3-coder, 37 s, 7 requests,
    0 fallbacks.`
  - **Gate A-cache:** same file edited to `anthropic/claude-haiku-4.5`
    + `cache_hints: true`, `OBSERVE_CHECK="--expect-cache-read"` →
    First run: `FAIL 2026-11-13 (edit task passed; --expect-cache-read:
    no row has cache_read_tokens > 0). Cause: Claude Code's moving cache
    breakpoint sits on tool_result blocks, which babelgate dropped
    (requests 3–10: 4 cache_control markers in, 1 out; one cache write
    of 11 403 tokens on request 2, no reads). Fix in a separate
    [OWNER REVIEW] PR; rerun pending.` Then, on the fix:
    `PASS 2026-11-13 on PR #82 head ac3b736 (cache hints on tool
    results): GATE PASS + OBSERVE PASS with --expect-cache-read.
    Claude Code 2.1.322, openrouter/anthropic/claude-haiku-4.5 with
    cache_hints: true, 17 s, 6 requests, 0 fallbacks. The earlier FAIL
    (same day, before the fix) stays recorded: Claude Code's moving
    breakpoint on tool_result blocks was dropped.`
  - **Gate B:** `scripts/gates/gemini-cli-edit.sh openrouter
    qwen/qwen3-coder` → `GATE PASS + OBSERVE PASS (13 rows for
    gemini-cli, provider openai = OpenRouter via the OpenAI adapter).
    Gemini CLI 0.68.0, qwen/qwen3-coder, 145 s.`
  - **Gate C:** `ollama pull qwen2.5-coder:3b` first, then preload
    `curl localhost:11434/api/generate -d '{"model":"qwen2.5-coder:3b","keep_alive":"30m"}'`,
    then `OBSERVE_CHECK=1 scripts/gates/claude-code-edit.sh config
    examples/gate-c-hybrid.yaml` → `PASS 2026-11-13 with size routing:
    GATE PASS + OBSERVE PASS (providers: ollama, openrouter). Claude
    Code 2.1.322, 258 s, 6 requests: 5 → openrouter/qwen/qwen3-coder
    (rule:0, min_input_tokens 4000), 1 → ollama/qwen2.5-coder:3b
    (rule:1), 0 fallbacks. Required step: preload the model first
    (curl localhost:11434/api/generate -d
    '{"model":"qwen2.5-coder:3b","keep_alive":"30m"}'); on a cold CPU
    model the background call took longer than Claude Code's -p
    session and was aborted (route log status "aborted", no row served
    by ollama). First runs: FAIL with the haiku-name rule (no haiku
    requests), then FAIL cold (aborted).`
  - **Cost:** `OpenRouter spend for all 2026-11-13 runs (live suite,
    gates, diagnostics): qwen/qwen3-coder $0.0896,
    anthropic/claude-haiku-4.5 $0.287.`
- **Not run here:** the live suite and the gates themselves — this
  sandbox has no API keys, Ollama, `claude` or `gemini` CLI. The owner
  runs them and fills in the results above.

## v1.3 Task 17a — Cache hints on tool results (2026-11-13) · OWNER REVIEW

Off-plan fix approved by the owner (PR #81, option 1) after the gate
A-cache run showed Claude Code's moving breakpoint — which sits on the
last `tool_result` block or inside its `content` — was dropped at
decode (`cache_control_dropped`), so the agent loop never read the
cache.

- **Canonical shape (interface change):** `CanonicalMessage.cache?:
  CanonicalCacheHint`, documented `role: "tool"` only — other roles
  already carry hints on their content parts and `tools[]`/system have
  their own shapes. This is the smallest shape that round-trips: a
  tool message's `content` stays a `string`, no part-array reshaping
  on either side, and the hint has exactly one home per tool result.
  `canonical.schema.ts` moved in the same commit.
- **Decode precedence:** the block-level `cache_control` on a
  `tool_result` wins — it ends the whole result — else the LAST hinted
  nested text block (Claude Code's breakpoint sits on the last block).
  Extra hints beyond the one carried still fire
  `cache_control_dropped` (`hasUncarriedCacheControl` counts hinted
  positions per tool_result; >1 is uncarried).
- **Encode:** the hint goes back onto the `tool_result` block itself
  (never onto nested content), so `limitCacheBreakpoints` counts it in
  the same walk; the cap test proves a tool-result hint is one of the
  "last 4" kept. The OpenAI encoder emits a hinted tool message as
  `content: [{type: "text", text, cache_control}]` — OpenAI's
  ChatCompletionToolMessageParam allows `string | ChatCompletionContentPartText[]`
  and OpenRouter forwards block-level markers to Anthropic
  interchangeably; unhinted tool messages stay a plain string,
  byte-identical to before.
- **Open question answer (why requests 3–10 had neither read nor
  write):** unit evidence (the `claude-code.test.ts` pair case):
  anthropic decode → openai encode keeps the system text and tools
  byte-stable across turns, and the one surviving marker lands on the
  system message — a single `cache_control` on the joined system text,
  however many system blocks were hinted. So the surviving breakpoint
  covered only the system prefix; the 11 403-token write in request 2
  was recorded at a longer breakpoint boundary (tools/messages, which
  still went upstream that request). Anthropic only creates or reads
  cache entries at marked boundaries at or above the model's minimum
  cacheable length, and the moving tool_result marker — the one
  covering the growing bulk — was dropped, leaving a marker on a
  prefix that was likely below the minimum or not previously written
  at that boundary. Provider drift is also possible: OpenRouter's
  sticky routing pins a provider only after a cache hit is observed,
  and none ever was. What we cannot verify in-process: whether Claude
  Code's own system text is byte-stable across requests (our encoding
  of it is). Correction (conductor): Anthropic's cache prefix order is
  tools → system → messages, so the surviving system marker covered
  tools + system (~11k tokens), above Haiku 4.5's 4 096 minimum;
  'below the minimum' does not explain the pre-fix requests 3–10. Not
  investigated further: with the fix, gate A-cache reads the cache.
- **Wire evidence:** OpenAI Chat Completions reference —
  `ChatCompletionToolMessageParam.content` is "string or array of
  ChatCompletionContentPartText"; "For tool messages, only type `text`
  is supported" (https://developers.openai.com/api/reference/resources/chat).
  OpenRouter Prompt Caching docs — "Place `cache_control` directly on
  individual content blocks" and "The block-level markers are
  interchangeable: a text block marked with Anthropic-style
  `cache_control` gets a `prompt_cache_breakpoint` when routed to a
  supporting OpenAI model" (https://openrouter.ai/docs/features/prompt-caching).
- **Base:** stacked on `v1.3/task-17-release-gates` (PR #81, open) —
  the Files block names `tests/live/observe.live.test.ts`, which exists
  only on that branch; the code changes apply identically on main.
- **Files outside the Files block:** `tests/integration/claude-code.test.ts`
  (the named pair test — the Files block says "the matching *.test.ts
  files" and claude-code.test.ts is the Claude-Code-shaped request
  suite), `tests/contracts/canonical.schema.test.ts` (schema case for
  the new message field — required by the canonical-change rule),
  `src/transformers/adapters/gemini.adapter.test.ts` /
  `ollama.adapter.test.ts` (the named "unchanged output" proofs).
  `src/transformers/adapters/anthropic.adapter.ts` was named but needed
  no change: the note hook and the cap call already live there and
  both helpers changed inside `anthropic.cache.ts`/`anthropic.messages.ts`.
- **Not run here:** the new live case `openrouter anthropic model
  reports cache reads across a tool loop` — no API keys in the
  sandbox; the owner runs `npm run test:live`.
- **Owner live runs (2026-11-13):** `openrouter anthropic model
  reports cache reads across a tool loop` passed (4.2 s) together
  with `openrouter anthropic model reports cache reads`; gate
  A-cache passed on this branch (see the Task 17 entry).

## v1.3 Task 18 — CHANGELOG, roadmap, 1.3.0 (2026-11-13) · OWNER GATE

- **Bundled prices refreshed** (`src/cost/prices.json`, committed
  separately as `chore: refresh bundled prices`): LiteLLM
  `model_prices_and_context_window.json` at commit
  `77b4644523c20e8338f1986d88d24a5c6ed22b3a` (3 322 chat models,
  bundled 2026-11-06, Task 8) → `6a1f81b9f8bd365718e781c50141fd3164721dbb`
  (3 423 chat models, BerriAI/litellm HEAD on 2026-11-13). Diff: 103
  models added, 2 removed, 18 price rows changed among the 3 320
  models present in both. Fetch needed `NODE_USE_ENV_PROXY=1` — the
  script's plain `fetch` does not read proxy env vars in this sandbox;
  the script itself is unchanged.
- **Version `1.3.0`** set via `npm version 1.3.0 --no-git-tag-version`:
  `package.json` and the two root `"version"` entries of
  `package-lock.json` only; nothing else in the lockfile moved
  (verified with `git diff`).
- **CHANGELOG `## [1.3.0] - 2026-11-13`** with the plan's sections —
  a "See what's happening" summary paragraph, then Added (request
  trace, `/ui` + Inspector + Playground, SQLite usage store, cost,
  `/metrics` + OTel, tool-call diagnostics and opt-in repair,
  output-token cap, cache mapping incl. the PR #82 tool-result carry,
  Gemini CLI entry point and `:countTokens`, new `observe:`/provider
  config keys and env defaults), Changed (`engines >=22.13`;
  cached-token usage fields in replies when providers report them;
  unsupported Gemini methods return 501), Known limitations (spec
  §2.2: no explicit Gemini cache / `prompt_cache_key`, no content in
  OTel, UI single-user, no runtime price fetch). Compare links:
  `[Unreleased]` → `v1.3.0...HEAD`, `[1.3.0]` → `v1.2.0...v1.3.0`.
- **Roadmap** per the plan and conductor notes: status "v1.3 released …
  Next: v1.4", Last revised 2026-11-13, v1.3 size (M) → (L), and the
  "Carried over from v1.2: release Gates 1–2" bullet removed — retired
  by D10; gates A, A-cache, B and C passed 2026-11-13 (Task 17 entry).
- **Files outside the Files block:** `src/cost/prices.json` — the
  task's own Step 1 names it ("run `npm run update:prices`, commit
  separately"); it is outside the Modify list, recorded here for
  completeness. No other files outside the block.
- **Owner steps after merge** (in the PR body, not done here): tag
  `v1.3.0`, `npm publish --access public`, the GHCR image, verify
  `npx -y babelgate@1.3.0 --help` and that `/ui` loads.

## v1.4 Task 1 — Codex traffic recording (2026-11-13)

`scripts/gates/record-codex.sh` added per the plan's Interfaces:
`--upstream <baseUrl>` (default `https://openrouter.ai/api/v1`),
`record-shapes.ts` in front of the upstream with **no babelgate in the
loop** (Codex → recorder → native Responses), a scratch `CODEX_HOME`
whose `config.toml` sets `model = "qwen/qwen3-coder"`,
`model_provider = "rec"` with `base_url =
"http://localhost:<port>/v1"`, `wire_api = "responses"`,
`env_key = "OPENROUTER_API_KEY"`, `requires_openai_auth = false`, plus
`approval_policy = "never"` and `sandbox_mode = "danger-full-access"`
(the gemini recorder's `--yolo` equivalent — a sandbox-denied run
records nothing), a temp copy of `scripts/gates/fixtures/edit-task`,
and `codex exec --skip-git-repo-check` (the temp copy is not a git
repo). The script prints the JSONL path and `codex --version` and,
like `record-gemini-cli.sh`, re-runs the fixture's `npm test` and
reports edit-task PASS/FAIL.

**Recorder wiring deviation worth noting:** `record-shapes.ts` joins
`<forwardBase>` + the request path, and Codex's `base_url` is fixed at
`…/v1`, so it POSTs `/v1/responses`. Forwarding to `--upstream`
verbatim would double the version segment (`/api/v1/v1/responses`),
so the script passes `--upstream` minus its trailing `/v1` as the
forward base — `/v1/responses` then lands at `<upstream>/responses`
(`https://openrouter.ai/api/v1/responses` for the default; verified
locally for `openrouter.ai/api/v1`, `api.openai.com/v1`,
`host:port/v1` and a trailing-slash variant).

**Recording pending — owner step.** The task environment has no
`codex` binary on PATH and no `OPENROUTER_API_KEY` (verified
2026-11-13), which is the plan's Step-2 STOP condition, so Steps 2–4
did not run: `tests/fixtures/codex/recording.jsonl`,
`tests/fixtures/codex/turns.json`, the §1.2 E12+ evidence rows and the
OpenRouter Anthropic-endpoint check (`POST /api/v1/messages`,
`anthropic/claude-haiku-4.5`, thinking enabled — decides gate B's
config) are still open. Owner step: install Codex CLI, export
`OPENROUTER_API_KEY`, run `scripts/gates/record-codex.sh` on this
branch and attach the JSONL; a follow-up session then derives
`turns.json` and the E12+ rows. *(Resolved — see "Continuation"
below.)*

**Fix round (2026-11-13):** the conductor's run hung — `record-shapes.ts`
called `http.request` with `protocol: "https:"`, which throws
synchronously inside the request handler, crashed the recorder on the
first Codex request, and Codex retried the dead recorder forever.
Fixes: `record-shapes.ts` now picks `https.request`/`http.request` by
the forward base's protocol (unsupported schemes fail at startup),
rewrites the forwarded `Host` header to the forward base's host (CDNs
reject the client's `localhost:<port>`), and on an upstream `'error'`
answers the client `502` + a short text body with one log line instead
of crashing (verified locally: `http:` stub → one JSONL line and the
stub saw `Host: 127.0.0.1:<stub port>`; unreachable
`https://127.0.0.1:1` → two `502`s, recorder stayed up).
`record-codex.sh` runs `codex exec` under `timeout -k 30
"${CODEX_TIMEOUT_S:-900}"` with stdin `</dev/null`, exits 1 with
`RECORD FAIL: no requests recorded` + recorder/codex log tails when
the JSONL is missing or empty, and reads `OPENROUTER_API_KEY` from
`./.env` (via dotenv itself, only that variable) when it is not
exported. **Files outside the Files block:** `scripts/gates/
record-shapes.ts` (the interface the task consumes, modified to
support `https:` forward bases — extended again in fix round 2 with
the opt-in `RECORD_KEEP_ENUMS=1` allowlist below) and `scripts/gates/
check-openrouter-anthropic.sh` (Step 3 as a reusable script — prints
status, `type`, `stop_reason`, `error.type` and per content block its
`type` + non-empty-`signature` boolean/length; doc URLs in its
header).

**Fix round 2 (2026-11-13): conductor run 1 + allowlist mode.** The
conductor ran `record-codex.sh` on this branch (1969c39): codex-cli
0.169.0, 75 s, edit task PASS, 12 JSONL lines, every request
`POST /v1/responses` → `200` `text/event-stream`, no key recorded
(copy at `tmp/codex-records/conductor-run1.jsonl`, gitignored). Step 3
is done — `check-openrouter-anthropic.sh` on OpenRouter's `/messages`
for `anthropic/claude-haiku-4.5` returned `status: 200`,
`type: message`, `stop_reason: end_turn`, `content[0]` a `thinking`
block with a signature (`sig_len=468`), `content[1]` `text` without
one: OpenRouter returns signed thinking blocks in Anthropic format.
Codex also printed `warning: Model metadata for qwen/qwen3-coder not
found. Defaulting to fallback metadata` — under fallback metadata
there was no `apply_patch` and no `reasoning.effort`, so
`record-codex.sh` gained `--model <slug>` (default unchanged) and now
echoes that warning line into its summary.

**What run 1 settles from shapes alone** (values were `<string:N>`;
enum confirmation is pending run 2):

- Codex calls only `POST /v1/responses` — 12 requests, no
  `GET /v1/models`, no other path.
- Top-level request keys (all 12, same set): `model, stream, input,
  tools, tool_choice, parallel_tool_calls, reasoning, store, include,
  prompt_cache_key, client_metadata` — no `text`, no
  `previous_response_id` in this run.
- `reasoning` had only `summary` (no `effort`) — consistent with
  fallback metadata.
- Request header names: `accept, authorization, content-length,
  content-type, host, originator, session-id, thread-id, user-agent,
  x-client-request-id, x-codex-beta-features, x-codex-turn-metadata,
  x-codex-window-id`.
- `tools[]` per request: 7 entries `{type, name, description, strict,
  parameters}`, 1 entry `{type, name, description, tools}` — a
  namespace tool with its own `tools[]` — and 1 entry `{type,
  external_web_access}` (likely `web_search`; to be confirmed by the
  allowlist run).
- Input items by key set: `{type, id, role, content}` and `{type, id,
  role, content, status}` (messages), `{type, id, call_id, name,
  arguments, status}` (`function_call`), `{type, call_id, output}`
  (`function_call_output`). No reasoning input items under fallback
  metadata.

`record-shapes.ts` gained the opt-in `RECORD_KEEP_ENUMS=1` mode for
the re-record (4th-arg-free env var; default output byte-identical to
v1.3): keep-listed enum strings verbatim, `user-agent` reduced to
product tokens, and for `text/event-stream` replies
`sseEvents`/`sseOrder` from `event:` names only — verified locally
against a stub SSE upstream (`response.created` ×1,
`response.output_text.delta` ×2, `response.completed` ×1;
`format.definition`, `encrypted_content`, arguments and prompt text
stayed `<string:N>`).

**Fix round 3 (2026-11-13):** the conductor's `RECORD_KEEP_ENUMS=1`
re-record showed `sseEvents: {}` / `sseOrder: []` on every reply —
OpenRouter's Responses stream carries the event type only inside each
`data:` JSON payload (no `event:` lines), where Codex's parser reads
it. `sseSummary` now names each SSE block by its `event:` line when
present, else the payload's string `type` (`[DONE]` skipped;
non-JSON/typeless payloads count as `"<untyped>"`; a
`content-encoding` of gzip/br/deflate is decoded first, failure →
`"<encoded:…>"`); verified locally against stubs (event+data,
data-only, gzip, corrupt gzip, malformed).

**Continuation (2026-11-13): Steps 2 and 4 done.** The conductor
re-ran `record-codex.sh` on this branch with codex-cli **0.169.0** →
OpenRouter, `RECORD_KEEP_ENUMS=1`, edit task PASS on both models.
Three recordings (gitignored copies under `tmp/codex-records/`):
`conductor-run3-qwen.jsonl` (`--model qwen/qwen3-coder`, 14 requests —
Codex warned `Model metadata for qwen/qwen3-coder not found.
Defaulting to fallback metadata`), `conductor-run3-gpt-6-luna.jsonl`
(`--model openai/gpt-6-luna`, a bundled-catalog slug once the
`openai/` namespace is stripped, 2 requests) and
`conductor-run2-gpt-6-luna.jsonl` (an earlier luna run, 5 requests,
request shapes only — recorded before the SSE-from-`data:` fix).
`tests/fixtures/codex/recording.jsonl` is the qwen run verbatim (the
shape v1.4 targets); `tests/fixtures/codex/
recording-responses-lite.jsonl` is the luna run verbatim, kept for
reference. **Files outside the Files block:** `tests/fixtures/codex/
recording-responses-lite.jsonl` (the plan names only
`recording.jsonl`; the second shape needs a home for Task 14's catalog
work).

**What the recordings show** (shapes only; values are `<string:N>`
unless the allowlist kept them):

- **Endpoints:** every request in all three runs is `POST
  /v1/responses` → `200` `text/event-stream` — 16 requests in the
  committed fixtures (`recording.jsonl` 14,
  `recording-responses-lite.jsonl` 2), plus a 5-request shape-only
  run kept out of the repo. No `GET /v1/models`, no other path, no
  query keys.
- **Two request shapes, selected by Codex's models-manager lookup**
  (spec E12): a slug miss gets *fallback metadata* (the qwen run); a
  catalog slug gets the *responses-lite* shape (the luna runs).
  Top-level keys, fallback: `model, stream, input, tools,
  tool_choice, parallel_tool_calls, reasoning, store, include,
  prompt_cache_key, client_metadata`. Catalog: the same minus
  `tools`, plus `text`. Neither shape sends `previous_response_id`
  or `max_output_tokens`.
- **Shared fields (both shapes):** `include:
  ["reasoning.encrypted_content"]`, `tool_choice: "auto"`, `stream`,
  `store` and `parallel_tool_calls` booleans, `prompt_cache_key` a
  36-char string, `client_metadata` keys `root_turn_id, session_id,
  thread_id, turn_id, x-codex-installation-id,
  x-codex-turn-metadata, x-codex-window-id`.
- **Fallback `tools[]`** (9 entries, identical on all 14 requests):
  `type: "function"` ×7 — `exec_command`, `write_stdin`,
  `request_user_input`, `view_image`, `get_goal`, `create_goal`,
  `update_goal`; `type: "namespace"` ×1 — `multi_agent_v1` with its
  own `tools[]` of 5 nested function tools (`spawn_agent`,
  `send_input`, `wait_agent`, `resume_agent`, `close_agent`);
  `type: "web_search"` ×1 — `{type, external_web_access}`.
  **`apply_patch` is absent on fallback** — no `custom` tool at all.
- **Fallback `reasoning` = `{summary: "auto"}`** — no `effort`, and
  no `text` key at all.
- **Catalog (responses-lite) request:** `reasoning: {effort:
  "medium", context: <string:9>}` (a `context` field the fallback
  never sends), `text: {verbosity: "low"}`, and **no top-level
  `tools`** — tools ride in an `additional_tools` input item
  (`{type, id, role, tools}`, always `input[0]`) holding three
  `namespace` tools: `functions` (4 nested: `exec` — `type:
  "custom"`, `format: {type: "grammar", syntax: "lark", definition}`
  — plus `wait`, `request_user_input`, `request_user_input_async`),
  `collaboration` (6 function tools: `followup_task`,
  `interrupt_agent`, `list_agents`, `send_message`, `spawn_agent`,
  `wait_agent`) and `clock` (1: `sleep`). `apply_patch` is absent
  under this catalog too — the only custom tool recorded is `exec`.
- **Input item types, fallback:** `message`, `function_call`,
  `function_call_output` only — every `function_call` (all named
  `exec_command`, 91 items across the run) is resent verbatim next
  turn with its `function_call_output`; no `reasoning` items
  (fallback reasoning is summary-only). Keys: `message` `{type, id,
  role, content[, status]}`; `function_call` `{type, id, call_id,
  name, arguments, status}`; `function_call_output` `{type, call_id,
  id, output}`.
- **Input item types, catalog:** `additional_tools`, `message`,
  `reasoning`, `custom_tool_call`, `custom_tool_call_output` — no
  `function_call`/`function_call_output` at all: every tool call is a
  `custom_tool_call` `{type, id, call_id, name, namespace, input,
  status}` (name `exec`, `namespace` a 9-char string) with a
  `custom_tool_call_output` `{type, call_id, id, output}`.
  **`reasoning` items `{type, id, content, summary,
  encrypted_content}` are resent on later turns with
  `encrypted_content` present** — the round-trip §3.3's envelope
  assumes. Assistant `output_text` messages also carry `phase`
  (`<string:10>`).
- **SSE events, fallback replies:** `response.created`,
  `response.in_progress`, `response.output_item.added` ×2,
  `response.content_part.added`, `response.output_text.delta`
  (×4–80), `response.output_text.done`, `response.content_part.done`,
  `response.output_item.done` ×2,
  `response.function_call_arguments.delta`,
  `response.function_call_arguments.done`, `response.completed` —
  13 of 14 replies; the last reply was text only (one output item,
  no `function_call_arguments.*`). Every event seen is in spec E2's
  parser list — none outside it. E2 events not seen on this run:
  `response.failed`, `response.incomplete`,
  `response.reasoning_summary_part.*`,
  `response.reasoning_summary_text.*`, `response.reasoning_text.*`,
  `response.refusal.*`.
- **SSE events, catalog replies (run 3):** `response.created`,
  `response.in_progress`, `response.output_item.added`,
  `response.custom_tool_call_input.delta` (×30, ×42),
  `response.custom_tool_call_input.done`, `response.output_item.done`,
  `response.completed` — all in E2's list; same unseen set as above
  plus `content_part.*`, `output_text.*` and
  `function_call_arguments.*` (these replies produced only a custom
  tool call). Run 2 predates the `data:`-payload fix, so its
  `sseEvents` are `{}`.
- **Headers/UA:** `user-agent: codex_exec/0.169.0` on every request;
  header names `accept, authorization, content-length,
  content-type, host, originator, session-id, thread-id,
  x-client-request-id, x-codex-beta-features,
  x-codex-turn-metadata, x-codex-window-id` — the catalog runs add
  `x-openai-internal-codex-responses-lite`.
- **`turns.json`** is `recording.jsonl` **lines 1–3** (consecutive):
  the edit-task prompt whose reply ended in a `function_call`
  (`response.function_call_arguments.done` in its `sseEvents`), the
  next request carrying that `function_call` +
  `function_call_output`, and one more round —
  `{codexVersion: "0.169.0", turns: […bodyShapes…]}`.

Step 3's result stands as recorded above (OpenRouter `/messages`
returns a signed `thinking` block — gate B can use the Anthropic
format).

**Step 4 scope check — owner decisions (PR #87 comments, this
session): A + 2a.** The recording surfaced the one thing §2.2 had
deferred — **responses-lite** (`additional_tools`, `custom_tool_call`
items, the `x-openai-internal-codex-responses-lite` header) — which
§2.2 scoped out "unless the Task 1 recording shows Codex sending it
to a custom provider"; the luna runs do exactly that. The owner
decided:

- **A:** v1.4 targets Codex's **fallback-metadata** request shape —
  what every non-OpenAI model name sends (top-level `tools` with
  function tools, the `multi_agent_v1` namespace tool and
  `web_search`; `reasoning {summary}`; no `apply_patch`). Tasks 3/5
  add `namespace` tools: flattened to function tools on the bridge
  and raised back on the way out (naming is the builder's call,
  recorded in that task). Gates A/B (Task 14) set
  `model_reasoning_effort` and ship a `model_catalog_json` in
  `examples/` so `apply_patch` (custom, Lark grammar) and reasoning
  are on. The **responses-lite** shape is **pass-through only** in
  v1.4 — a recorded limitation on the bridge. Open question for Task
  14: this bundled-catalog run *was* responses-lite, so if a gate
  catalog entry triggers it, Task 14 must set it to the classic
  shape or STOP.
- **2a:** fix round 3 approved (the `sseSummary` `data:`-payload fix
  above).

## v1.4 Task 2: canonical reasoning/custom-tool/responseFormat types; `currentAttempt`; Gemini `thoughtsTokenCount`

- Canonical interface changes (spec §3.2, all in one commit per rule 4): `CanonicalRequest.responseFormat`
  (`json_schema`/`json_object`) and `parallelToolCalls`; `CanonicalConfig.reasoning`
  (`effort` enum incl. `xhigh`, `summary`, `budgetTokens`); `"reasoning"` content parts with
  `origin`/`redacted`, `signature` on reasoning and text parts; `CanonicalTool` becomes a
  function/custom union (custom tools carry `name`, optional `description` and a `text`/`grammar`
  format); `CanonicalToolCall.signature`/`custom`; `CanonicalUsage.reasoningTokens`;
  `reasoning_delta`/`reasoning_signature` stream events; `tool_call_start` gains `custom`/`signature`.
  Fix round 1 adds `reasoning_start {index, origin, redacted?}` — it opens a reasoning block the way
  `tool_call_start` opens a tool block, carrying the block-scoped data the per-delta events can't:
  unsigned stream reasoning (OpenAI-compatible/Ollama `reasoning_content`, spec §3.3) has no signature,
  so without it the Task 8 Responses envelope would get reasoning parts with no origin; and Anthropic
  `redacted_thinking` arrives as a content block with only `data`, so a signature alone couldn't mark
  the reassembled part `redacted` for Task 7's re-encode.
- **Union narrowing ripples (all required by the `CanonicalTool` union):** the four adapters that
  encode `tools[]` (anthropic.messages, openai.adapter, gemini.tools, ollama.tools) and
  `tool-diagnostics.ts` now narrow on `tool.type === "function"` and reject `type: "custom"` with a
  `ValidationError` — custom tools are lowered by `canonicalForTarget` in Task 5, so one reaching an
  encoder is a bug. `tool-diagnostics` also maps custom tools by `t.name` for `unknown_tool`.
- **New stream-event ripples:** the four target stream encoders (anthropic/gemini/ollama/openai
  `.stream.ts`) drop `reasoning_start`/`reasoning_delta`/`reasoning_signature` — replay to a target
  lands in its own task; reasoning a target can't take is dropped (spec §3.3). `token-estimate.ts` counts reasoning
  deltas as output (billed output per §3.2). `stream-reassemble.ts` folds reasoning events into
  reasoning content parts ahead of reply text — a block's `origin` and `redacted` come from its
  `reasoning_start`; `reasoning_delta`/`reasoning_signature` without a prior `reasoning_start` for
  that index, or a duplicate `reasoning_start`, fail like the tool-call index checks — and carries
  `custom`/`signature` from `tool_call_start` onto the reassembled call.
- **Attempt context (spec §3.2):** `runWithAttempt`/`currentAttempt` live beside `recordNote` on a
  separate `AsyncLocalStorage` in `observe/context.ts` — `{providerName, upstreamModel}` ambient for
  encode, upstream call and decode of every attempt, including fallback hops and the winning
  non-stream decode (`chat.service.ts`). Streaming (`stream-attempt.ts`) wraps each hop's callback and
  re-enters the attempt scope inside the decoder's `feed`/`end`, since those run later in the
  pipeline's async context rather than inside the attempt callback.
- **Gemini `thoughtsTokenCount` (spec §3.2/E9,
  ai.google.dev/api/generate-content#UsageMetadata):** decode adds it to `outputTokens` and reports
  it as `reasoningTokens` (only when > 0); encode splits it back —
  `candidatesTokenCount = outputTokens − reasoningTokens`, `thoughtsTokenCount` re-emitted when > 0.
  The bundled `@google/generative-ai` SDK type predates the field, so usage paths keep the existing
  optional-field signature; tests cast the response shape.
- **Owner-approved fixture change (D7, notes/v1.4/task2.md):** `tests/fixtures/streams/gemini/text.json`
  outputTokens 1 → 34 + `reasoningTokens` 33; `parallel_tool_calls.json` outputTokens 54 → 131 +
  `reasoningTokens` 77 (the `.sse` recordings already carried `thoughtsTokenCount`; the expected JSONs
  now assert it). No `.sse` or other expected values touched. CI fixture guard is red until the owner
  sets `ALLOW_FIXTURE_CHANGE` — expected state.
- **Files outside the Files block:**
  - `tests/contracts/stream-sdk.test.ts`: the Gemini encode-side `usageMetadata` assertions asserted
    `candidatesTokenCount === outputTokens`; updated to expect the D7 split
    (`outputTokens − reasoningTokens`, `thoughtsTokenCount` when non-zero). Required by the canonical
    usage change, not a fixture edit.
  - `src/transformers/adapters/{anthropic,gemini,ollama,openai}.stream.ts`,
    `src/transformers/adapters/{anthropic.messages,openai.adapter,gemini.tools,ollama.tools}.ts`,
    `src/observe/tool-diagnostics.ts`, `src/utils/token-estimate.ts`: union-narrowing and
    new-event exhaustiveness fallouts listed above — typecheck-forced by the canonical type change.
  - `src/transformers/adapters/openai.adapter.test.ts`: one assertion narrowed to
    `type === "function"` before reading `.function.name` (same assertion, union-safe).
  - `src/services/attempt-context.test.ts` (new): the "each fallback hop runs in its own attempt"
    tests — the Files block named no home for the service-level context tests.
  - `tests/contracts/stream-reasoning-drop.test.ts` (new, fix round 1): pins that all four
    non-Responses encoders drop `reasoning_start`/`reasoning_delta`/`reasoning_signature` — the
    wire bytes equal the same stream without them (Global Constraints).

## v1.4 Task 3: Responses adapter — types, request/response, errors, source detection, `type: responses`, stateful 400s

- **Fifth provider `responses`** (spec §3.1): `Provider` gains `"responses"`; `PROVIDER_ROUTES.responses` = `POST /v1/responses` and `POST /responses`. `type: responses` behaves like `openai` for `base_url`/key/model-list (`GET <base>/models`) per the plan. Env-only mode `TARGET_API=responses` with `RESPONSES_API_BASE_URL`/`RESPONSES_API_KEY`.
- **Stateful refusals before routing** (spec §2.2): `proxy.service` rejects, in the Responses envelope, `previous_response_id`/`conversation`/`store: true` → 400 `unsupported_parameter` naming the field, and every non-create method under `/v1/responses*`/`/responses*` (GET/DELETE `/:id`, `POST /compact`) → 404 `not_found`. `detect-source.ts` claims the whole `/v1/responses` prefix so these refusals carry the Responses dialect even on paths the route table doesn't serve.
- **Responses-lite is pass-through only in v1.4 (owner decision, notes/v1.4/task3.md) — recorded limitation:** on the bridge, the lite markers `additional_tools` input items, message `phase`, `reasoning.context`, and namespaced `custom_tool_call`/`custom_tool_call_output` input items are each a 400 `unsupported_parameter` naming the item, before routing. Pass-through to a Responses-native upstream is Task 10 (the plan's pass-through task; Task 9 is structured output). The lite 400s are applied before routing in proxy.service today, so Task 10 must scope them to the bridge (not a `type: responses` target).
- **`UnsupportedParameterError`/`NotFoundError` (`src/utils/errors.ts`):** the Responses 400 envelope needs `code`/`param`; `UnsupportedParameterError.toCanonical()` sets the optional `code`/`param` fields on the canonical error and the Responses `fromCanonicalError` renders them (see the canonical interface change below).
- **Canonical interface change (owner decision 2B, PR #90, 2026-11-13):** `CanonicalError` gains two optional fields so the Responses error envelope (`{error: {message, type, param, code}}`, https://platform.openai.com/docs/guides/error-codes) can carry them without a cast. `src/types/canonical.types.ts` — `CanonicalError` gains `/** Machine-readable error code for dialects whose envelope has one (e.g. "unsupported_parameter"); never prompt text */ code?: string;` and `/** Request field the error names (e.g. "previous_response_id"); never a value */ param?: string;`. `src/types/canonical.schema.ts` — `canonicalErrorSchema` gains `code: z.string().optional()` and `param: z.string().optional()` (still a plain `z.object`). Other dialects' envelopes are byte-identical: openai/anthropic/gemini/ollama render `kind`/`message` exactly as before.
- **Encode emits `store: false`** on every request (the stateless marker per §2.2) and response echoes `parallel_tool_calls: true`, `tool_choice: "auto"`, `tools: []` (SDK-required response fields; the request's actual values aren't carried on canonical responses).
- **Decode:** `instructions` and `system`/`developer` messages → `systemPrompt`; `function_call`/`function_call_output` items round-trip via `call_id`; remote `input_image` URLs are a 400 `unsupported_image_url` (the plan's Task 3 Interfaces block mandates the 400 — new behaviour for the responses dialect only; the other adapters degrade remote URLs and are unchanged); `input_text`/`output_text`, `tool_choice` (4 forms), `max_output_tokens`, `temperature`, `top_p`, `stream`, `parallel_tool_calls` map to canonical. `namespace` tools parse and drop with a note (lowering is Task 5); `web_search` drops as a built-in tool note; `prompt_cache_key`, `client_metadata`, `metadata`, `safety_identifier`, `user`, `service_tier`, `text`, `include`, `reasoning`, `truncation`, `background`, `prompt`, `stream_options`, `top_logprobs`, `moderation` drop with `field_dropped` notes (Tasks 6/8/9 own `reasoning`/`include`/`text.format`).
- **File split (rule 7):** the codec would have made `responses.adapter.ts` ~920 lines, so it is split as spec §3.1 anticipated — `responses.adapter.ts` (adapter object, request/response entry points, model list, errors, streaming stubs), `responses.items.ts` (input/output item codec), `responses.tools.ts` (function/built-in/namespace tool + tool_choice codec; Task 5 grows it for custom tools), `responses.response.ts` (the Response object codec). Each sibling keeps its own 4-line `note()` rather than sharing, matching the existing one-adapter-per-directory convention.
- **Streaming stub:** `createStreamDecoder`/`createStreamEncoder` throw `NotSupportedError` ("lands in Task 4"); `observe.test.ts` excludes the `responses` + `stream` generated case until then.
- **Wire-format sources cited in code/mocks (Global Constraints):** request fields — https://platform.openai.com/docs/api-reference/responses/create; Response object, usage, `incomplete_details` — https://platform.openai.com/docs/api-reference/responses/object; error envelope — https://platform.openai.com/docs/guides/error-codes; model list — https://platform.openai.com/docs/api-reference/models/list; SSE event names (`response.output_text.delta`, `response.completed`) — https://platform.openai.com/docs/api-reference/responses-streaming; field typings — `openai` npm 7.30.1 `resources/responses/responses.d.ts`; Codex-only fields (`client_metadata`, `namespace` tools' recorded usage) — `codex-rs/core/src/client.rs` (`build_responses_request`) at Codex 0.169.0 + `tests/fixtures/codex/recording.jsonl`. `cache_write_tokens`, `access_programs` and `client_metadata` are evidenced by the SDK typings / recording only, not the API reference.
- **Fixture-guard expected red:** `tests/contracts/__snapshots__/fixtures.test.ts.snap` gained 8 snapshot entries for the new `tests/fixtures/responses.json` fixtures (append-only — zero existing entries changed, verified via `git diff` on the snapshot). The new fixture files themselves are additions, not modifications. All other checks pass; the snapshot additions are approved by the owner (1A, PR #90, 2026-11-13) and the owner lifts the CI fixture guard by applying the `fixtures-approved` label (`.github/workflows/ci.yml`).
- **Files outside the Files block:**
  - `src/utils/errors.ts` — the two error classes above.
  - `src/routing/registry.ts` — `authHeaders` gains a `responses` case (OpenAI-compatible bearer).
  - `src/observe/genai-attributes.ts`, `src/observe/sinks/otel.test.ts` — `responses` → semconv `"openai"` (OpenAI-family API).
  - `src/cli.ts` — provider enum/`Record<Provider>` completions.
  - `tests/mocks/upstreams.ts` — `responses` mock upstream, captured-request/provider records (`npm test` stays offline).
  - `tests/integration/{pairs,observe,errors}.test.ts`, `tests/contracts/{errors,canonical.schema,fixtures,encoder-stability,stream-decoders,stream-fixtures,stream-properties}.test.ts`, `tests/live/{live.helpers,errors.live}.test.ts` — `Record<Provider,…>` keys and fixture maps extended for the fifth provider; stream contract suites register `responses` only where a decoder exists (Task 4).
  - `tests/fixtures/errors/responses.json` (new) — error fixture for the contract suite.

## v1.4 Task 4: Responses stream decoder + encoder (SSE ↔ canonical)

- **File split (rule 7):** the two codecs together would be ~730 lines, so the decoder lives in `responses.stream.decode.ts` and the encoder in `responses.stream.encode.ts` (spec §3.1, §3.7, E2); the adapter object just wires them, and the Task 3 `NotSupportedError` stubs are gone. The decoder reads the event type from the `data:` payload's `type` field first and the SSE `event:` line only as a fallback — E19/OpenRouter sends no `event:` lines, and this is how Codex's own parser behaves. `data: [DONE]` is accepted as an optional trailer; after it or at bare EOF without a terminal `response.completed`/`incomplete`/`failed`/`error`, the canonical stream ends in an `error` event.
- **Decoder:** `response.created`/`in_progress` → `message_start`; a `function_call` `output_item.added` → `tool_call_start` (state keyed by `item_id` and `output_index`, remapped to canonical indexes); `function_call_arguments.delta` → `tool_call_delta`, `output_item.done` → `tool_call_end`; `output_text.delta` → `text_delta`. Terminal `response.completed`/`incomplete` reconcile `output[]` items whose content never streamed: a `message` item is skipped only when its `item_id` already emitted text (via `output_text.delta` or `output_text.done`), not merely because `output_item.added`/`done` announced it, while a `function_call` item is skipped once the stream carried it — so delta-only or object-only upstreams still yield their content exactly once, and an announced-but-contentless message item still yields its terminal text. They then close open calls, emit `usage` then `message_end` (`incomplete_details.reason` `max_output_tokens`/`content_filter` → `length`/`content_filter`). `response.failed`/`error` → canonical `error` (carrying the Responses error envelope `code` when present), never `message_end`. Part lifecycle events (`content_part.*`) carry no deltas and are no-ops; reasoning-item and custom-tool-call events log-and-skip — Tasks 5/8 own them.
- **Encoder:** one SSE frame per canonical event, `event:` + `type` in the payload and a 0-based `sequence_number` (+1 per frame) on every frame. `message_start` → `response.created` + `response.in_progress`; text opens a `message` output item (`output_item.added` → `content_part.added` → `output_text.delta`×N → the `.done`s); tool calls are buffered per canonical index and emitted whole at `tool_call_end` in index order — output items never interleave (an open text item closes first and re-opens after the call). `message_end` → `response.completed` (`incomplete` for `length`/`content_filter`, `failed` for `error`), carrying the emitted `output[]`, the client-requested model (`ctx.requestedModel`), and usage held until the terminal event. `error` mid-stream → `response.failed` with `response.error {code, message}`.
- **Response object inside stream frames:** `response.created`/`in_progress` carry a skeleton (`output: []`, `status: in_progress`); terminal frames carry the full object with `output_text`, `error`, `incomplete_details` and `usage`.
- **Per-fixture wire-format sources** (Global Constraints: every event name/field cites https://platform.openai.com/docs/api-reference/responses-streaming — "the reference" — and/or `codex-rs/codex-api/src/sse/responses.rs` at Codex 0.169.0 — "the parser"; "the recording" = `tests/fixtures/codex/recording.jsonl` `sseEvents`; the Response object body cites https://platform.openai.com/docs/api-reference/responses/object — "the object ref"):
  - `tests/fixtures/streams/responses/text.sse`: `response.created`, `response.in_progress`, `response.output_item.added` (message), `response.content_part.added`, `response.output_text.delta`, `response.output_text.done`, `response.content_part.done`, `response.output_item.done` — all documented in the reference; the same order/counts are in the recording. Terminal `response.completed` body per the object ref (`status`, `output`, `usage`, `incomplete_details`).
  - `tests/fixtures/streams/responses/tools.sse`: `response.output_item.added` (function_call), `response.function_call_arguments.delta`, `response.function_call_arguments.done`, `response.output_item.done` — all in the reference; order/counts in the recording.
  - `tests/fixtures/streams/responses/parallel_tool_calls.sse`: same function-call event set as tools.sse, two sequential output items — the reference's parallel-tool-calls note and the recording's counts.
  - `tests/fixtures/streams/responses/incomplete.sse`: `response.incomplete` with `incomplete_details.reason: max_output_tokens` — reference + object ref.
  - `tests/fixtures/streams/responses/failed.sse`: `response.failed` with `response.error {code, message}` — reference + object ref; the plain `error` event (used by OpenRouter-style upstreams) is also handled per the reference.
- **Files outside the Files block:**
  - `src/transformers/adapters/responses.response.ts` — `toResponsesUsage` is now exported so the stream encoder reuses the same usage envelope (`input_tokens`/`output_tokens`/`total_tokens` + details) as the unary path; one-line change.
  - `src/transformers/adapters/responses.adapter.test.ts` — the adapter's own unit suite gains the streaming block (the Files block's "contract/integration tests" line covers the contract registrations; these are the same-file unit tests every stream codec gets).
  - `tests/integration/observe.test.ts` — the Task 3 exclusion of `responses` + `stream` generated cases (a 501 stub then) was removed now that the codec exists; adds trace coverage.
- **`tests/fixtures/codex/recording.jsonl`:** inspected (read-only) — it contains summarized `sseEvents` counts, not raw stream bytes, so the conductor's "decode the real recording" test does not apply; the recorded event order/counts were used as fixture-shape evidence instead.

## v1.4 Task 4 follow-up: Responses stream leftovers (PR stacked on Task 4)

Three non-blocking leftovers from the Task 4 review; no fixture, snapshot or expected-value changes.

- **Decoder: full `arguments` after partial deltas** (`responses.stream.decode.ts`): a `.done` event's
  `arguments` is the call's full arguments, not a repeat of the deltas — when it starts with the
  streamed text and is longer, the decoder emits one `tool_call_delta` with the remaining suffix, so
  the joined deltas are the arguments exactly as sent (canonical rule 3); equal emits nothing; a
  non-prefix mismatch keeps the streamed deltas and logs a debug line naming only the event type and
  call index (never the arguments — privacy rule). Applies to `response.function_call_arguments.done`
  and `response.output_item.done` via one `settleArguments` helper. Sources:
  https://platform.openai.com/docs/api-reference/responses-streaming (`function_call_arguments.done`,
  `output_item.done` carry the full `arguments`).
- **Encoder: `usage` on every terminal response** (`responses.stream.encode.ts`): the terminal
  `response` object (`completed`/`incomplete`/`failed`) always carries a `usage` key — the usage
  object when canonical usage arrived, `null` otherwise; a `failed` response keeps usage that
  already arrived. Sources: https://platform.openai.com/docs/api-reference/responses/object
  (`usage` is a nullable Response field) and `codex-rs/codex-api/src/sse/responses.rs` at
  Codex 0.169.0 (`Response.usage` is `Option<ResponseUsage>`).
- **Encoder: one Response-object field set** (`responses.response.ts` → `responses.stream.encode.ts`):
  `toResponsesResponseObject` (exported) builds the single field set — `id`, `object`, `created_at`,
  `status`, `incomplete_details`, `model`, `output`, `output_text`, `error`, `instructions`,
  `metadata`, `access_programs`, `parallel_tool_calls`, `temperature`, `tool_choice`, `tools`,
  `top_p`, `store`, `usage` — used by `fromCanonicalResponse`, the stream `response.created`/
  `in_progress` skeleton and the terminal object. Side effect on the unary path: a canonical
  response with no usage now emits `usage: null` instead of omitting the key (nullable per the
  object reference above; re-decode is unchanged — `null` yields no canonical usage).
- **Follow-up noted, not done:** the same suffix rule could apply to `response.completed`/
  `incomplete` `output[]` items for calls still open (a stream that sends partial deltas and skips
  both `.done` events keeps the partial arguments today). Out of the named handlers' scope.

## v1.4 Task 6: Reasoning config mapping, all adapters

- **Canonical → wire, per target (spec §3.3):** `src/transformers/reasoning-effort.ts` (new) carries
  `EFFORT_LADDER` (`none|minimal|low|medium|high|xhigh`), `nearestSupported` (nearest level at or
  below the request on the ladder, `none` if nothing lower qualifies) and `budgetFor` (spec's
  starting budgets minimal 1024 / low 2048 / medium 8192 / high 24576 / xhigh 32000, `none` → 0) —
  pure, no provider names; each adapter holds its own supported sets.
- **Responses:** the only decoder that produces `config.reasoning` — `reasoning.effort` (the six
  canonical levels pass; `max`, the one documented level above the ladder, → `xhigh` +
  `reasoning_effort_lowered`; unknown strings → `field_dropped`), `reasoning.summary`/`generate_summary`
  (any set value → `summary: true`), and `include` containing `reasoning.encrypted_content` (marks the
  request reasoning-capable even with no `reasoning` object; other `include` values keep their
  `field_dropped` note). Encode mirrors it: `reasoning: {effort, summary:"auto" when summary}` +
  `include: ["reasoning.encrypted_content"]`; `budgetTokens` → `reasoning_budget_dropped`.
  Malformed inputs keep 1.3's `field_dropped` notes instead of dropping silently (fix round 2):
  a non-object `reasoning` → `reasoning`, a non-string `reasoning.effort` → `reasoning.effort`,
  a non-array `include` → `include` — field path only, no values in the message.
  Sources: https://developers.openai.com/api/docs/guides/reasoning and the `openai` SDK's
  `Shared.Reasoning`/`ReasoningEffort` typings (7.30.1).
- **OpenAI Chat:** `reasoning_effort` passes the canonical ladder verbatim — the Chat Completions
  reference (https://developers.openai.com/api/reference/resources/chat) documents the
  none/minimal/low/medium/high/xhigh set as model-dependent, so no model list is kept.
  `budgetTokens`/`summary` → `reasoning_budget_dropped`/`reasoning_summary_dropped`.
- **Anthropic:** `ADAPTIVE_MODELS` (prefix list in `anthropic.adapter.ts`) = the models that accept
  `thinking: {type:"adaptive"}` per the per-model thinking table on
  https://platform.claude.com/docs/en/build-with-claude/thinking-troubleshooting — Fable 5.x,
  Mythos 5.x/Preview, Opus 5.x, Sonnet 5.x, Haiku 5.x, Opus 4.8/4.7/4.6, Sonnet 4.6. Those get
  `thinking: {type:"adaptive"}` + `output_config.effort` (levels per
  https://platform.claude.com/docs/en/build-with-claude/effort; `xhigh` exists only on the listed
  subset so Sonnet 4.6/Opus 4.6/Mythos Preview lower to `high` + `reasoning_effort_lowered`;
  `minimal` has no wire level → thinking omitted + `reasoning_effort_lowered`; `none` → no
  thinking). All other models get legacy extended thinking
  `thinking: {type:"enabled", budget_tokens}` per
  https://platform.claude.com/docs/en/build-with-claude/extended-thinking — minimum budget 1024,
  `budgetTokens ?? budgetFor(effort)` (no effort and no budget → thinking stays off), and
  `max_tokens` raised to budget+1024
  when it would not exceed the budget (`max_tokens_raised`, numbers only). `summary` → dropped.
  Fix round 2 (docs-verified): `claude-opus-4-5` leaves `ADAPTIVE_MODELS` — the
  thinking-troubleshooting table marks it extended-only (`"adaptive"` → 400) while the effort doc
  names it "the only extended-thinking-only model that supports effort", paired with
  `budget_tokens`; `EXTENDED_EFFORT_MODELS` encodes that: legacy `thinking.enabled` + budget (and
  the `max_tokens` raise) plus `output_config.effort` for its level set low/medium/high
  (`xhigh` → `high` + `reasoning_effort_lowered`; `minimal` → no level emitted, `reasoning_effort_lowered`,
  the 1024 budget still applies). Also fix round 2: `{effort:"none", budgetTokens:X}` on the
  legacy path now records `reasoning_budget_dropped` instead of dropping silently.
- **Gemini:** `THINKING_LEVEL_MODELS` (prefix list in `gemini.adapter.ts`) — the generateContent
  reference marks `thinkingLevel` "Recommended for Gemini 3 or later models. Use with earlier
  models results in an error" (https://ai.google.dev/api/generate-content#ThinkingConfig), so
  2.5-class models get `thinkingBudget` instead; the Interactions API table does list 2.5 levels,
  but babelgate speaks generateContent. `levels` per model = the thinking doc's per-model table
  (https://ai.google.dev/gemini-api/docs/thinking#thinking-levels); `xhigh` exists only on
  `gemini-4-hydrogen`. Unsupported efforts → `nearestSupported` + `reasoning_effort_lowered`;
  below the model's floor (incl. `none`, which has no wire off) → floor level +
  `reasoning_effort_clamped`. Budget path: `budgetTokens ?? budgetFor(effort)`, `none` → 0
  (thinking off), no effort and no budget → no `thinkingBudget` at all (thinking stays off —
  fix round 1 changed the previous `-1` dynamic default). `summary` → `includeThoughts` (same
  reference) on both paths, including when thinking is off.
  Fix round 2 (docs-verified): `THINKING_BUDGET_MODELS` keeps the per-model `thinkingBudget`
  ranges and off-switches from the 2.5 budget table on
  https://ai.google.dev/gemini-api/docs/thinking ("Thinking budgets", generateContent variant) —
  2.5 Pro 128–32768 cannot disable, 2.5 Flash/Flash Preview 0–24576, 2.5 Flash Lite/Lite Preview
  512–24576, Robotics-ER 1.6 Preview 0–24576 (`gemini-robotics-er-1.6` prefix). A budget over the
  maximum clamps down, under the minimum raises up (`reasoning_budget_clamped`, numbers only);
  `0` on a `canDisable` model and `-1` (dynamic) pass through. `effort:"none"` on 2.5 Pro emits
  no `thinkingBudget` at all (`0` is not legal there) + `reasoning_effort_raised` (levels only);
  an accompanying `budgetTokens` gets `reasoning_budget_dropped`. Unlisted models keep the raw
  encoding.
- **Ollama:** `think` per https://docs.ollama.com/capabilities/thinking and
  https://docs.ollama.com/api/chat — no `think` field when reasoning is requested without an
  effort (a budget alone keeps `think: true`),
  `false` for `none` (and `minimal`, floor-below-`low`, + `reasoning_effort_lowered`), level
  strings `low`/`medium`/`high` pass through, `xhigh` → `"high"` + `reasoning_effort_lowered`.
  `/api/show` advertises per-model supported strings; the encode cannot query it, so the
  documented legacy set is used.
- **No effort means no thinking (fix round 1, owner-approved):** every target enables thinking
  only on an explicit `effort` or `budgetTokens` — a `reasoning` config with neither (the Codex
  fixture's `summary`-only case) emits no `thinking`/`output_config` (Anthropic, adaptive and
  legacy), no `think` (Ollama) and no `thinkingBudget`/`thinkingLevel` (Gemini; `includeThoughts`
  still carries `summary`). Previously the no-effort case switched thinking on by default
  (adaptive `thinking:{type:"adaptive"}`, legacy `budget_tokens:8192`, `think:true`,
  `thinkingBudget:-1`) — a cost the client didn't ask for, plus Anthropic's thinking-in-tool-loop
  rule, would hit Codex tool loops before Task 8's continuity guard exists. An explicit
  `budgetTokens` alone keeps the previous behaviour on each target.
- **Non-Responses sources:** unchanged — OpenAI `reasoning_effort`, Anthropic `thinking`, Gemini
  `thinkingConfig`, Ollama `think` decode to no `config.reasoning` and the encoded upstream body
  to every target is byte-identical to v1.3 (asserted in the adapter tests).
- **Notes carry levels/numbers only** — `max_tokens_raised` and the effort notes name levels and
  budgets, never prompt/completion content.
- **Files outside the Files block — `tests/contracts/__snapshots__/fixtures.test.ts.snap` (owner-approved,
  fix round 1):** the `codex → canonical` golden gains `"reasoning": {"summary": true}` under
  `config` because the committed codex fixture carries `reasoning: {summary:"auto"}` + `include`,
  and this task makes the decoder produce `config.reasoning`.
- **Existing test updated (Files block test file):** `responses.adapter.test.ts`
  "dropped fields are noted, never sent" — `reasoning`/`include` leave the dropped list and now
  assert the decode→encode round-trip, matching the task's new decode semantics.
- **Existing tests updated (fix round 1):** three tests that asserted the old thinking-on default
  now assert off — Anthropic "reasoning {} sends no thinking field" (was "reasoning without effort
  enables thinking on extended models", `budget_tokens: 8192`), Ollama "reasoning {} sends no
  think field" (was "becomes think true"), Gemini "reasoning {} sends no thinkingConfig on a 2.5
  model" (was "enables dynamic thinking", `thinkingBudget: -1`). New "no effort leaves thinking
  off" tests assert the exact encoded body for the summary-only case on Anthropic adaptive +
  legacy, Gemini 2.5 + 3.x, Ollama, OpenAI and Responses (which keeps `summary: "auto"`).

## v1.4 Task 5: Custom tools, built-in tools, namespace tools, `parallelToolCalls` (spec §3.6, E3, E13, E14)

- **Canonical changes (types + schema, same commit):** `CanonicalToolCall.function`
  gains optional `namespace?: string`; `tool_call_start` stream events gain
  `namespace?: string` (and already had `custom?: boolean`). Codex 0.169.0's router
  (`codex-rs/core/src/tools/router.rs`, `ToolName::new`) matches calls on the
  explicit `{name, namespace}` pair — a flat `ns__leaf` name alone never routes —
  so the raised call must carry `namespace` end-to-end. **Approved canonical
  change made in this task (owner, conductor session 2026-11-14, PR #95
  option B):** `CanonicalTool` gains a third variant
  `{type:"namespace", name, description?, tools, cache?}` whose `tools` are
  `CanonicalFunctionTool | CanonicalCustomTool` leaves — function tools per
  `tests/fixtures/codex/recording.jsonl`, and custom tools too: a
  `{type:"custom"}` leaf inside a namespace is real Codex traffic
  (`tests/fixtures/codex/recording-responses-lite.jsonl`, namespace
  "functions" holds the custom `exec` tool). Namespaces do not nest (no
  evidence in the Codex source).
- **Namespace tools ride canonical as the variant:** a Responses
  `{type:"namespace", name, description, tools}` decodes to the
  `type:"namespace"` variant and re-encodes natively on Responses targets;
  non-Responses targets get the leaves flattened (below). A custom leaf
  flattens AND lowers — `ns__leaf` with the one-string `input` parameter —
  and its call raises back to `{name: leaf, namespace: ns, custom: true}`;
  `custom_tool_call` therefore also carries `namespace` on decode and
  encode, matching `function_call` (the lite recording shows the field on
  real calls).
- **Flattened naming:** `<namespace>__<leaf>` (separator `__`), sanitized to
  `[a-zA-Z0-9_-]` and capped at 64 chars — valid under every target's rule:
  OpenAI Chat `^[a-zA-Z0-9_-]{1,64}$` (function-calling guide), Anthropic
  `^[a-zA-Z0-9_-]{1,128}$` (tool-use docs), Gemini the same 64-char charset
  (function-declaration docs), Ollama accepts any string. Names over 64 shorten to
  `<prefix>-<8-hex FNV-1a of the full name>` — deterministic, so the raise map
  replays exactly. A flattened name colliding with a top-level tool gets a `__N`
  suffix + `tool_name_collision` note. Raise-back uses ONLY the map this
  request's lowering produced — never a name-string guess (owner instruction).
- **Custom tools:** lower to a same-named function with the grammar verbatim in a
  fenced `Input format (<syntax>):` block and one required `input` string param
  (spec §3.6). Calls unwrap `{input}` back to `custom: true`; unparseable or
  non-`{input}` arguments pass raw with `custom_input_unparsed`. Raw custom input
  is never JSON-diagnosed or repaired (diagnostics and both repair paths skip
  `custom: true`; the stream transform sits before the repair transform).
- **Built-ins:** the §2.2 set drops with `builtin_tool_dropped` (path `tools[i]`);
  a `tool_choice` naming one becomes `"auto"` with a note. `web_search` (E14)
  follows §3.6 on the bridge.
- **`parallelToolCalls`:** OpenAI Chat and Responses emit `parallel_tool_calls`
  verbatim; Anthropic folds `false` into `tool_choice.disable_parallel_tool_use`
  on the tool-using `tool_choice` forms — `auto` (synthesized when absent),
  `any` and `tool` — per
  https://docs.claude.com/en/docs/agents-and-tools/tool-use/implement-tool-use
  and the SDK's ToolChoice types. `{type:"none"}` has no such field (fix
  round 2): with no tool use the flag means nothing, so it is dropped
  silently. Gemini and Ollama have no field → `field_dropped` note.
  A `tool_choice` naming a custom tool re-encodes on Responses targets as
  `{type:"custom", name}` (Responses create reference + openai 7.30.1 SDK
  `ToolChoiceCustom`; fix round 2).
- **Wire-format sources cited in code comments:** OpenAI Responses API reference
  (`tools[].type:"custom"`, `format{text|grammar,syntax,definition}`,
  `custom_tool_call{call_id,name,input,namespace?}`,
  `custom_tool_call_output`, stream `response.custom_tool_call_input.delta`/`.done`
  riding `response.output_item.added`/`.done`), and `codex-rs/core/src/client.rs` +
  `tools/router.rs` at 0.169.0 against `tests/fixtures/codex/recording.jsonl`.
- **Files outside the Files block:** the Responses codec is split — the plan's
  `responses.adapter.ts`/`responses.stream.ts` names resolve to
  `responses.tools.ts`, `responses.items.ts`, `responses.response.ts`,
  `responses.stream.decode.ts`, `responses.stream.encode.ts`. Also:
  `gemini.adapter.ts` + `ollama.adapter.ts` (the `parallelToolCalls`
  `field_dropped` notes — the Files block names only openai/anthropic for it),
  `src/types/canonical.types.ts` + `canonical.schema.ts` (the `namespace` field),
  `src/utils/stream-reassemble.ts` (carry `namespace`/`custom` through
  reassembly), `src/services/stream-attempt.ts` + `canonical-stream.service.ts`
  (the custom transform is wired before repair; `observedDecoder` takes the
  canonical request), `src/services/attempt-targets.test.ts` (the
  `canonicalForTarget` lowering pins).
- **Contract snapshot (owner-approved, fix round 1):** `codex → canonical
  matches snapshot 1` in `tests/contracts/__snapshots__/fixtures.test.ts.snap`
  gained the `multi_agent_v1` namespace variant — additive only, hand-edited;
  `exec_command` and the `web_search` drop are unchanged. The committed codex
  fixture carries a real `namespace` tool (E13); Task 3 recorded it dropped,
  decode now carries it.

## v1.4 Task 9: Structured output, all five adapters (spec §3.5, Review Focus 5)

- **No canonical changes.** `CanonicalResponseFormat` and the
  `responseFormat` request field already exist (Task 2) with `name`
  required on `json_schema` (`tests/contracts/canonical.schema.test.ts`);
  nothing in `canonical.types.ts` or `canonical.schema.ts` moved.
- **Fixed default name for nameless wire formats.** Anthropic
  `output_config.format`, Gemini `responseJsonSchema`/`responseSchema`
  and Ollama `format` carry a schema but no name, so their decoders
  supply the constant `"response"`
  (`DEFAULT_RESPONSE_FORMAT_NAME` in `src/transformers/response-format.ts`)
  — fixed, never derived from schema/request/model content. The
  encoders on those dialects never send `name`; the OpenAI Chat and
  Responses encoders send the canonical `name` they decoded.
- **Wire fields, per-field doc evidence** (each cited in a code comment
  at the encode/decode site too):
  - OpenAI Chat `response_format` — `{type:"json_schema",
    json_schema:{name,schema,strict?,description?}}`,
    `{type:"json_object"}`, `{type:"text"}` (default, decoded silently):
    https://platform.openai.com/docs/api-reference/chat/create
  - Responses `text.format` — same shape set, `{type:"text"}` default:
    https://platform.openai.com/docs/api-reference/responses/create
    (+ openai 7.30.1 SDK `ResponseTextConfig`/`ResponseFormatTextConfig`).
    `text`'s other keys (`verbosity` — Codex sends it) are untouched and
    keep the existing `field_dropped` note on `text`.
  - Anthropic `output_config.format` — `{type:"json_schema", schema}`:
    https://platform.claude.com/docs/en/build-with-claude/structured-outputs
    (+ SDK `OutputConfig.format`). The GA field name is `output_config.format`;
    the older beta `output_format` + `structured-outputs-2025-11-13`
    header is superseded and GA needs **no beta header**. `format` merges
    into the `output_config` object Task 6's `effort` writes — never
    overwrites it. `json_object` throws `UnsupportedResponseFormatError`
    → canonical `unsupported_response_format` → 400, because Anthropic
    has no schemaless JSON mode. `strict`/`description` have no wire
    slot (schema conformance is inherent to the grammar-constrained
    decode) → `field_dropped` notes.
  - Gemini `generationConfig` — `responseJsonSchema` (JSON Schema),
    `responseSchema` (OpenAPI-subset), `responseMimeType`:
    https://ai.google.dev/api/generate-content#GenerationConfig and
    https://ai.google.dev/gemini-api/docs/structured-output .
    `responseJsonSchema` is the preferred decode source; a lone
    `responseSchema` decodes the same way. Encode emits
    `responseJsonSchema` + `responseMimeType:"application/json"`
    (`json_object` → the MIME type alone). `responseMimeType:"text/plain"`
    is the documented default → no format; other values note-drop.
    The v1.2 tool-parameter sanitiser `toGeminiSchema` is never applied
    to response schemas — the schema passes through by reference.
  - Ollama `format` — a schema object for structured output or the
    string `"json"` for schemaless JSON:
    https://docs.ollama.com/capabilities/structured-outputs and
    https://docs.ollama.com/api/chat . Encode emits the schema object
    verbatim in `format` (`json_object` → `"json"`); any other `format`
    value note-drops on decode.
- **Schema identity.** The encoded upstream body holds the same schema
  object reference as the canonical request — never cloned, normalized
  or rewritten anywhere (deep-frozen `$ref`/`$defs`/`anyOf`/`minimum`/
  `additionalProperties:false` schemas pass through on all five
  dialects, pinned by the per-adapter tests).
- **Review Focus 5 (400 before first byte while streaming).** A
  streaming Responses request whose Gemini upstream answers 400 before
  the first byte surfaces as an HTTP 400 JSON body in the Responses
  error envelope — never `text/event-stream` — with trace status
  `error`, exactly one hop (`x-babelgate-attempts: 1`), and no fallback
  (400 ∉ `FALLBACK_STATUSES`). Existing services already do this; the
  new integration test pins it.
- **Schemas are content.** Notes and telemetry carry paths/types only;
  no schema text is logged anywhere (privacy rule unchanged).
- **Files outside the Files block:**
  - `src/transformers/response-format.ts` (new) — shared helpers
    (`isSchemaObject`, `DEFAULT_RESPONSE_FORMAT_NAME`,
    `noteDroppedFormatExtras`) so five adapters don't each re-implement
    schema-object narrowing and the dropped-extras note. Like
    `system-text.ts`/`reasoning-effort.ts`, it holds no provider
    knowledge — every helper takes the adapter name.
  - `src/utils/errors.ts` — `UnsupportedResponseFormatError extends
    ValidationError` with canonical code `unsupported_response_format`,
    needed for the Anthropic `json_object` 400 (no other file exposes a
    400 carrying a custom canonical code).
  - `src/types/gemini.types.ts` is inside "matching src/types/*.types.ts"
    — it gained `GeminiGenerationConfig` (SDK `GenerationConfig` +
    `responseJsonSchema`, a REST field the SDK omits).

## v1.4 Task 10: Responses pass-through (spec §3.4)

- **File split (rule 7)** — the single `passthrough.ts` the Files
  block names would be ~800 lines, so the wire relay lives in
  `src/services/passthrough-relay.ts` (SSE block re-framing,
  lifecycle `response.model` restore, `DecompressionStream`
  content-encoding handling, the upstream-header relay policy and
  `PassthroughObservation`); `passthrough.ts` keeps the routing
  predicate, lite-marker check, request-body build, unary/stream
  attempts and the trace finishes.
- **Predicate** — `isPassthrough(source, entry)` is true only for
  `source === "responses" && entry.type === "responses"`. Selection
  happens per attempt inside `attemptTargets` (a `type: responses`
  entry relays; a non-responses entry — including a fallback —
  bridges through the Responses adapter unchanged).
- **Request body** — `passthroughTargetBody` shallow-copies the
  client's body, rewrites `model` to the routed model and applies the
  same `max_output_tokens` clamp `canonicalForTarget` produces
  (`maxTokensClampOf`). The client's object is never mutated; every
  other field — `reasoning`, built-in/custom/namespace tools,
  `include`, `metadata`, `text`, responses-lite markers, unknown
  fields — reaches the upstream untouched.
- **Lite-marker 400s moved per-attempt** — Task 3 rejected
  responses-lite markers (`additional_tools`, message `phase`,
  `reasoning.context`, namespaced `custom_tool_call*`) pre-routing,
  unconditionally. Task 10 moves that check into
  `assertBridgeableBody`, invoked only by bridged attempts, so a
  `type: responses` entry relays them (that's the point of
  pass-through; owner decision §2.2) while a bridged target still
  gets the same 400 `unsupported_parameter` naming the item —
  identical error, now thrown per-attempt. `UnsupportedParameterError`
  is not fallback-eligible, so it ends the plan immediately exactly
  as the old pre-routing throw did.
- **Deferred boundary validation (new)** — `canonicalRequestSchema`
  requires `messages.min(1)`, but a valid upstream-bound Responses
  request may decode to zero canonical messages (`input: []`, or
  input holding only items canonical can't express). For a responses
  source the schema failure is now *deferred*: proxy.service keeps
  the decoded canonical (routing estimate + trace only) and carries
  the `ValidationError` on `ChatInput.deferredValidation`; a bridged
  attempt throws it before encoding, a pass-through attempt never
  sees it. Other sources still throw at the boundary — nothing
  changed for them.
- **Response relay** — unary: the upstream JSON is sent back with
  only top-level `model` restored to the client's model (a shallow
  copy; non-object bodies relay verbatim). Stream:
  `relayResponsesStream` re-frames at SSE event boundaries — only
  the five lifecycle events (`response.created`, `.in_progress`,
  `.completed`, `.incomplete`, `.failed` per
  https://platform.openai.com/docs/api-reference/responses-streaming)
  are JSON-parsed so `response.model` can be restored; their frames
  are re-rendered keeping non-`data:` lines (`event:`, `id:`
  comments). Every other byte — deltas, `data: [DONE]`, CRLF,
  whitespace, unknown events — is verbatim. Event type comes from
  the payload `type` first, the `event:` line only as fallback —
  Codex's own precedence (`codex-rs/codex-api/src/sse/responses.rs`
  at 0.169.0), which is what OpenRouter-shaped streams (no `event:`
  lines) need.
- **Relay buffering** — only up to one event boundary: a complete
  event in a chunk is emitted before the next upstream read, so
  deltas reach the client with no extra delay.
- **Header policy** — upstream response headers are relayed except:
  hop-by-hop headers (RFC 7230 §6.1, plus whatever the upstream's
  `connection` header names), `content-length` (stale once
  `response.model` is restored), `content-encoding` (the body handed
  to the client is already decoded), and `content-type` (carried on
  the stream descriptor instead, so the route sets it after the
  service headers). `x-babelgate-*` headers are added as usual.
- **Content-encoding** — undici transparently decompresses yet keeps
  the `content-encoding` header; a recorder/bare-socket upstream may
  hand over still-compressed bytes. The relay sniffs magic bytes
  (`1f 8b` gzip / `78` deflate) when the header claims an encoding:
  still-compressed → `DecompressionStream`; already-decoded →
  verbatim. No header → verbatim.
- **Mid-stream failure** — upstream close before a terminal
  lifecycle event, a read error, or an idle timeout synthesizes a
  `response.failed` frame (built by `toResponsesResponseObject`, the
  same shape the bridged encoder emits) and ends the client stream —
  §3.7's "no fallback after bytes flowed", in-stream. A bare `error`
  SSE event relays verbatim and marks the trace failed.
- **Trace** — `RequestTrace.passthrough?: boolean` is set only on
  relayed requests (absent elsewhere — no existing trace shape
  changes, verified by the unchanged observe/contract suites). A
  pass-through trace drops the `canonical` body stage and clears
  decode notes (they describe transforms that never ran); stages
  are source → target → `response.wire`. Usage and finishReason come
  from the terminal event's `response` run through the responses
  adapter's own `toCanonicalResponse` — pure observation, so the
  field map can't drift from the bridge; usage counts only on
  `response.completed`. `finishPassthroughTrace` emits exactly once
  across ok / pre-iteration failure / mid-stream error / client
  abort (before and after `response.completed` — usage already seen
  survives an abort). Diagnostics run on the decoded tool calls;
  `repair_tool_calls` never touches relayed bytes.
- **Abort** — the client abort signal is OR'd into the upstream
  request (`AbortSignal.any`); on abort the relay cancels the
  upstream reader and ends quietly — trace `status: "aborted"`,
  `httpStatus: 200` if headers already went out, 499 before the
  first chunk.
- **Files outside the Files block:**
  - `src/services/http-client.ts` — `UpstreamResponse` and
    `UpstreamStreamResponse` gain `headers?: Record<string,string>`
    (and the stream response `contentType?`) so the relay can apply
    the header policy above. Additive; bridged callers ignore them.
  - `tests/integration/privacy-canary.test.ts` — the conductor
    instructions require extending the v1.3 canary to a pass-through
    request (sentinel body never reaches logs/metrics/live feed; the
    body ring is the only place it may appear).

## v1.4 Task 7: Reasoning parts + signatures — Anthropic `thinking`/`redacted_thinking`, Gemini `thought`/`thoughtSignature` (spec §3.3, E7, E8)

- **Files outside the Files block:**
  - `src/transformers/reasoning-origin.ts` (new) — the origin rule
    (`decodeOrigin(model)` → the ambient attempt's providerName +
    upstreamModel, or `{provider:"", model}` outside one, per the
    plan's Task 7 convention; `originMatchesCurrent` /
    `signatureMatchesCurrent` for encode-side checks). Anthropic and
    Gemini adapters may not import each other, so the shared rule
    sits in a provider-neutral transformer module, same precedent as
    `reasoning-effort.ts` and `response-format.ts`.
- **Decode origin** — inside an attempt, decoders tag reasoning
  parts and signatures with `{provider: attempt.providerName,
  model: attempt.upstreamModel}` (the configured provider *name*,
  not the wire type, so two providers of one type never exchange
  signatures); outside one — unit tests, the fixture harness — the
  plan's `{provider: "", model}` convention. D7's fixture signature
  therefore carries `provider: ""`.
- **Wire-format evidence (provider doc URLs)** —
  - Anthropic `thinking {thinking, signature}` and
    `redacted_thinking {data}`:
    https://platform.claude.com/docs/en/build-with-claude/extended-thinking
    — the URL the code and test comments cite; that page defers the
    response-shape detail to the Thinking page (`signature` at
    `.../build-with-claude/thinking#thinking-encryption`,
    `redacted_thinking`'s `data` at
    `.../build-with-claude/thinking#redacted-thinking-blocks`).
  - Anthropic stream `thinking_delta` / `signature_delta`: the
    streaming section of the same doc set,
    https://platform.claude.com/docs/en/build-with-claude/thinking#streaming-thinking
    (a thinking block streams `thinking_delta`s inside
    `content_block_delta`, then one `signature_delta` just before
    `content_block_stop`).
  - Gemini `thought: true`:
    https://ai.google.dev/gemini-api/docs/thinking; part-level
    `thoughtSignature` and the `skip_thought_signature_validator`
    placeholder: https://ai.google.dev/gemini-api/docs/thought-signatures
    (unsigned current-turn functionCall parts 400 with "missing a
    `thought_signature`"). Both pages' generateContent variant is
    the same URL under `?generate-content=true`; the code comments
    cite the base URL.
- **Text-part `thoughtSignature` dropped on decode (deviation)** —
  §3.3 names "a text part's `thoughtSignature` → that text part's
  signature", and the encode side honours signed text parts
  (`thoughtSignature` re-attached to the same part). But the
  canonical stream has no event for a signature on a *text* part —
  the stream event set was fixed in Task 2, and `reasoning_signature`
  belongs to a reasoning block's index. The recorded `max_tokens`
  fixture carries exactly this shape (a `thoughtSignature` on a
  streamed text part) and the twin contracts
  (`stream-fixtures.test.ts`, `stream-properties.test.ts`) pin
  stream-reassembled == non-stream-decoded messages, so attaching
  it in the non-stream decoder would break an oracle test that may
  not change. Both Gemini decoders therefore drop text-part
  signatures — stream: once per stream, non-stream: per part — with
  a `reasoning_dropped` decode note. The doc backs the drop on
  non-`functionCall` (text) parts: returning those signatures is
  only recommended, never validated — "Returning these signatures
  is **recommended** to ensure the model maintains high-quality
  reasoning, especially for complex instruction following or
  simulated agentic workflows" and "**Validation**: The API does
  **not** strictly enforce validation. You won't receive a
  blocking error if you omit them, though performance may
  degrade."
  (https://ai.google.dev/gemini-api/docs/thought-signatures,
  "Signatures in non `functionCall` parts"). A canonical event for
  text-part signatures is follow-up work if Codex traffic needs it.
- **Encode requires a matching signature** — a reasoning part is
  reinserted only when it carries a signature whose origin matches
  the current attempt; anything else (foreign origin, unsigned
  reasoning, or no ambient attempt at all — `currentAttempt()` is
  the same source `decodeOrigin` consults, so encode outside an
  attempt drops everything) falls back to `reasoning_dropped`
  (encode note, path `reasoning` for a dropped part, `signature`
  for a dropped artefact on a carried part/call). Anthropic's wire
  shape makes this strict: a `thinking` block without its signature
  is invalid on replay, and `redacted_thinking` *is* its `data` —
  so the canonical part → `{thinking, signature}` or
  `{redacted_thinking, data: signature.data}` respectively.
  Signatures on Anthropic text parts and tool calls have no wire
  field at all — always `reasoning_dropped` (they're only legal on
  Gemini). Gemini reasoning emits `{text, thought: true,
  thoughtSignature}` on the same part position it arrived on; a
  signed functionCall sends its real signature, while an unsigned
  or foreign-signed call keeps the v1.3
  `skip_thought_signature_validator` placeholder (Gemini 3.x 400s
  unsigned history calls — E8).
- **Positions preserved** — Anthropic decodes thinking blocks into
  reasoning parts at their wire index inside the content array, so
  encode reinserts a thinking block in front of the text or
  tool_use block it preceded (tool_use still appends after the
  content blocks, which is where the wire requires thinking to sit
  anyway). `reassembleStream` already places streamed reasoning
  parts ahead of reply text, matching the recorded wire order —
  thinking precedes the reply on both providers.
- **String-vs-parts content** — both response decoders keep
  `message.content` a joined string whenever no reasoning parts
  exist (unchanged shape for all existing traffic and every
  fixture); it becomes a parts array only when reasoning is present
  — the same rule `reassembleStream` applies, so stream and
  non-stream decodes stay equal under the twin contracts.
- **Reasoning indices** — stream decoders use a dedicated index
  namespace for reasoning blocks (canonical rule 6): Anthropic
  re-keys wire `content_block` indices to sequential reasoning
  indices on `content_block_start{thinking|redacted_thinking}`
  (`thinking_delta` → `reasoning_delta`, `signature_delta` →
  `reasoning_signature`; a redacted block's `data` arrives complete
  in the start event and emits `reasoning_start{redacted:true}` +
  `reasoning_signature` together); Gemini opens one per
  `thought:true` part. The drop-note coverage in
  `stream_block_dropped` moved to `server_tool_use` — genuinely
  undecodable now that thinking blocks decode.
- **Client-visible rule kept** — `fromCanonicalResponse` on both
  adapters renders only text parts from a parts array (Global
  Constraints: non-Responses clients never see reasoning), and the
  stream encoders' blanket drop of reasoning events is unchanged
  (pinned by the global stream-encoder contract).
- **D7 fixture** — the owner-approved change adds the recorded
  `thoughtSignature` to the first `tool_call_start` in
  `tests/fixtures/streams/gemini/parallel_tool_calls.json` with
  origin `{provider: "", model: "gemini-2.5-flash"}` — the
  outside-attempt convention the fixture harness produces. CI's
  expected red is "FIXTURE GUARD FAILED … all other checks passed".

## v1.4 Task 7a: Gemini text-part signatures — canonical `text_signature` stream event (spec §3.3, issue #99)

- **Canonical change (owner-approved, #99)** — exactly one new stream
  event, `{type: "text_signature"; signature: CanonicalReasoningSignature}`,
  added to `canonical.types.ts` and `canonical.schema.ts` together.
  It carries the signature of the text part currently being streamed
  (the last one a `text_delta` opened), never text. No other canonical
  change; the PR is titled `[OWNER REVIEW]`. This closes the Task 7
  deviation "Text-part `thoughtSignature` dropped on decode".
- **Reassembly rule** — `reassembleStream` accumulates text as a list
  of parts: a `text_delta` appends to the current part, or opens a new
  one when the current part is already signed ("a non-empty text part
  following a signed one starts a new text part", so a signature never
  moves to other text); a `text_signature` signs the current part, or
  opens an empty one when there is none or it is already signed —
  Gemini can sign an empty final text part (max_tokens.sse), and one
  wire part carries at most one signature, so a second signature
  belongs to a new part (ambiguity resolved: the plan names only the
  no-part case; the already-signed case follows the same one-
  signature-per-part rule). When any text part is signed,
  `message.content` becomes a parts array — the same rule reasoning
  parts already applied — otherwise it stays the joined string, so
  unsigned traffic and every other fixture are byte-identical.
- **Decoders** — non-stream: a `thoughtSignature` on a text part sets
  that part's `signature` and `hasSignedText` makes the same
  parts-array call; stream: it becomes a `text_signature` event right
  after the part's `text_delta`, or alone when the part's text is
  empty. Task 7's `reasoning_dropped` decode note for text parts is
  removed; a `thoughtSignature` on a part kind canonical still can't
  sign (e.g. `inlineData`) is still dropped with a `reasoning_dropped`
  note (once per stream / per part). Wire-format evidence:
  https://ai.google.dev/gemini-api/docs/thought-signatures ("Signatures
  in non `functionCall` parts": returning them is recommended, not
  validated). The Gemini request encoder needed no change — Task 7's
  `convertToParts` already returns a matching-origin text signature as
  `{text, thoughtSignature}`.
- **Client-visible rule kept** — every client stream encoder ignores
  `text_signature` (dropped beside the reasoning events) and every
  client response encoder emits no text signature, so non-Responses
  clients get byte-identical v1.3 output (Global Constraints); pinned
  by `stream-reasoning-drop.test.ts`'s `"client encoders ignore
  text_signature"` per non-Responses format.
- **Files outside the Files block:**
  - `src/transformers/adapters/anthropic.stream.ts`,
    `openai.stream.ts`, `ollama.stream.ts`,
    `responses.stream.encode.ts` — each stream encoder's drop group
    gains `case "text_signature"`. Required: an unhandled event falls
    through `encode()` and would corrupt the wire bytes; the task's
    `"client encoders ignore text_signature"` test covers all four
    (plus Gemini, in the Files block).
  - `tests/contracts/stream-sdk.test.ts` — the `"gemini SDK parses
    encoded <case>"` loop compared the SDK's `text()` to
    `expected.message.content`, which is now a parts array for
    `max_tokens`; the assertion now joins the content's text parts —
    the same text the client encoder emits — so nothing is loosened
    (the signature is ignored by the client encoder, which is what the
    test encodes).
- **D8 fixture (owner-approved, #99)** — `max_tokens.json`'s
  `expectedEvents` gains one `text_signature` event after the second
  `text_delta`, origin `{provider: "", model: "gemini-3.5-flash-lite"}`,
  `data` the `.sse` recording's `thoughtSignature` verbatim. Nothing
  else in the file (or any other fixture/snapshot) changed. CI's
  expected red is "FIXTURE GUARD FAILED … all other checks passed".
- **Twin contracts (owner-approved)** — the `.sse` and `nonStreaming`
  bodies are separate recordings with different signatures, so the
  twin `toEqual` in `stream-fixtures.test.ts` and
  `stream-properties.test.ts` compares copies where `signature.data`
  on text parts is replaced by a constant — presence and origin still
  exact, and each recording's exact `data` stays asserted on its own
  (stream via `expectedEvents`; non-stream via the new
  `"max_tokens nonStreaming text signature decoded verbatim"` test).
  No other assertion changed.

## v1.4 Task 8: reasoning envelope + passback (OpenAI/Ollama/Responses); Anthropic continuity guard

- **Envelope (`responses.envelope.ts`, new):** `packEnvelope`/`unpackEnvelope`
  per the task's Interfaces — `"bg1." + base64url(JSON{v:1, reasoning, signatures})`,
  `undefined` when the encoded JSON exceeds 1 048 576 bytes or the input isn't a
  valid `bg1.` payload. No runtime deps (`Buffer` base64url).
- **Responses items (`responses.items.ts`):** `InputDecodeState` buffers
  `reasoning` input items (unpacked `encrypted_content`) until the following
  assistant item attaches them; signatures resolve by `toolCallId`, else
  `textIndex` within that turn. Trailing envelopes resolve against the
  *preceding* assistant run (`attachIndex`) so multi-turn Codex bodies decode.
  Non-`bg1.` `encrypted_content` → `reasoning_dropped` (spec §3.3). Encode side:
  `toReasoningItem(message, id, clientFacing)` emits one `reasoning` item before
  the message/function_call items it explains — `summary` text parts plus
  `encrypted_content` when the pack fits; over the cap the item goes out without
  it + `reasoning_dropped` (`envelope_too_large`). Upstream-bound encoding
  origin-filters parts/signatures; client-facing response encoding keeps them.
- **Responses stream:** decoder emits `reasoning_start`/`reasoning_delta`/
  `reasoning_signature` for `reasoning` output items (summary text + packed
  envelope signature); encoder emits the spec §3.3 event order
  (`output_item.added` → `reasoning_summary_part.added` →
  `reasoning_summary_text.delta`* → `.done` → `output_item.done` with
  `encrypted_content` on the part done).
- **OpenAI-compatible:** `message.reasoning_content`/`message.reasoning` and the
  same delta fields decode to reasoning parts (`decodeOrigin(model)`); encode
  writes `reasoning_content` back on assistant messages that carry parts —
  reached only when `reasoning_passback` kept them (below). Field names per
  DeepSeek https://api-docs.deepseek.com/guides/reasoning_model and OpenRouter
  https://openrouter.ai/docs/use-cases/reasoning-tokens.
- OpenAI/Ollama non-stream client encoders render text parts (also fixes the
  Task 7/7a Gemini-upstream path).
- **Ollama:** `message.thinking` ↔ reasoning part, same decode origin;
  `think`/`thinking` wire shape unchanged. Signatures have no Ollama wire slot —
  always stripped for the target.
- **`reasoning_passback`:** `ProviderEntry.reasoningPassback?: boolean` ⇐ YAML
  `reasoning_passback` (gateway schema + `yaml-config.ts`). `canonicalForTarget`
  strips reasoning parts and all signatures for `openai`/`ollama` targets unless
  the entry opts in (`reasoning_dropped` note) — adapters stay config-free.
- **Anthropic continuity guard:** after `applyReasoning`, if `thinking` is
  enabled and the last assistant turn with `toolCalls` has no reasoning part
  matching the current origin **with** a matching signature, `thinking` (and an
  effort-only `output_config`) is removed + `reasoning_dropped`
  (`thinking_disabled_no_prior_block`).
- **Files outside the Files block:** `tests/contracts/stream-decoders.test.ts` —
  the D9 change below.
- **D9 (owner-approved 2026-11-15, PR #102, option 1):**
  `tests/contracts/stream-decoders.test.ts`
  `"ollama decoder ignores thinking"` (added 2026-10-27, commit `572d9c8`,
  pre-Task-2 reasoning parts) was renamed `"ollama decoder maps thinking to
  reasoning events"` and its expected events now include `reasoning_start` +
  `reasoning_delta` (index 0, origin `{provider:"", model:"qwen3:0.6b"}` per the
  non-attempt convention) before the `text_delta`, keeping `toEqual` and the
  byte-identical NDJSON input. The decoder's real order matched the approved
  expectation exactly (message_start → reasoning_start → reasoning_delta →
  text_delta → usage → message_end).

## v1.4 Task 11: pair matrix 5×5; structured output per target; multi-turn Codex replay

- **All changed files are inside the task's Files block**
  (`tests/integration/pairs.test.ts`, `tests/integration/stream-pairs.test.ts`,
  `tests/mocks/upstreams.ts`, `tests/integration/codex.test.ts`,
  `tests/integration/privacy-canary.test.ts`, this file). No adapter or service
  code changed — Step 2 permits wiring/mock fixes only, and every failure found
  was wiring.
- **Mocks (`upstreams.ts`):** `reasoningReply[provider]` and
  `structuredReply[provider]` opt-ins, reset in `afterEach`. `reasoningReply`
  plants a provider-native reasoning block carrying an ordinal-marked signature
  on each captured request (Gemini `thought`+`thoughtSignature`, Anthropic
  `thinking`+`signature`, OpenAI `reasoning_content`, Ollama `thinking`,
  Responses `reasoning` item + `encrypted_content`); `structuredReply` answers
  the request's schema with a conforming object. Each field cites its provider
  doc in a comment, per the task.
- **`cachedUsageStreamText("responses")` fix:** the synthetic stream ended its
  terminal `response.completed` frame with a single `\n`, not the blank line
  that terminates an SSE event. The pass-through relay (correctly, per the SSE
  spec) treated it as unterminated and appended `response.failed`. The mock now
  emits the trailing blank line; no relay code changed.
- **Streamed cached-usage expectation for `responses` sources:** the Responses
  wire always emits `input_tokens_details` (`openai` SDK
  `ResponseUsage.input_tokens_details`), so a count the target dialect could
  not carry arrives as `0`, not absent — the same rule
  `pairs.test.ts:expectCachedUsage` already pins non-streamed. The streamed
  matrix now expects `?? 0` for a responses source; other sources' expectations
  are unchanged.
- **Codex replay hydration:** `tests/fixtures/codex/turns.json` masks values as
  `<string:N>` / `<number:N>`; the replay hydrates them, replaces each echoed
  prior-turn block (assistant `message` + `function_call`) with the *live*
  items from that turn's response — so turn 2/3 carry the real bg1 envelopes —
  and rewrites `function_call_output.call_id` to the live call id. `reasoning`
  gains `effort:"medium"` over the recorded `{summary:"auto"}` so the
  target-side reasoning encoders engage.
- **Codex replay runs both non-streamed and streamed** (Codex always sends
  `stream:true`, spec §1.2 E1 — `codex-rs/core/src/client.rs`
  `build_responses_request`): the same `replayBody` drives a `stream:false`
  pass and a `stream:true` pass that resends the `item` of every
  `response.output_item.done` event (what Codex's parser accumulates, spec §1.2
  E2 — `codex-rs/codex-api/src/sse/responses.rs`). `reasoningReplyStream`
  serves the streamed twin of `reasoningReplyBody` for the dialects whose
  streams carry signatures: Gemini `:streamGenerateContent?alt=sse` `data:`
  frames — a `{text, thought:true, thoughtSignature}` part, a `functionCall`
  part with its own `thoughtSignature`, then `finishReason:"STOP"` +
  `usageMetadata` (https://ai.google.dev/gemini-api/docs/thought-signatures,
  https://ai.google.dev/api/generate-content#method:-models.streamgeneratecontent);
  Anthropic `message_start` → `content_block_start{thinking}` →
  `thinking_delta` → `signature_delta` → `content_block_stop` →
  `content_block_start{tool_use}` → `input_json_delta` → `content_block_stop`
  → `message_delta` (`stop_reason:"tool_use"` + usage) → `message_stop`
  (https://platform.claude.com/docs/en/build-with-claude/extended-thinking
  "Streaming thinking", https://docs.anthropic.com/en/api/messages-streaming).
- **Privacy canary:** four new sentinels (reasoning text, thought signature,
  custom tool input, schema content) asserted absent from the log stream,
  `/metrics`, OTel spans, `/ui/api/live`, `/ui/api/routing` and `requests`
  while present in the bodies ring/table.

## v1.4 Task 12: UI inspector + usage store `reasoning_tokens` (spec §3.4, §1.3)

- **Files outside the Files block:**
  - `src/observe/trace.ts`, `src/observe/emit.ts` — the plan's
    "`trace.usage.reasoningTokens`" is realised as the flat
    `RequestTrace.reasoningTokens?: number` (the trace carries token
    counts as flat fields — `cacheReadTokens`/`cacheWriteTokens`
    precedent), admitted through `TraceFinish`. Filled at every
    `finishTrace` call site that already passes usage:
    `chat.service.ts` (unary), `stream-attempt.ts` (bridged streams,
    which also covers the playground's canonical-stream service) and
    `passthrough.ts` (both pass-through finishes — unary and stream,
    from the observed `response.completed` usage).
  - `src/services/chat.service.ts`, `src/services/stream-attempt.ts`,
    `src/services/passthrough.ts` — the call sites above (one line
    each: `reasoningTokens: usage?.reasoningTokens`).
- **`src/ui-api/requests.ts` needed no change** — the new row fields
  flow through `listRequests`/`getRequest` untouched.
- **Migration 2 gained `passthrough INTEGER`** alongside the plan's
  `reasoning_tokens` ALTER: the Requests-list badge must survive
  restarts and config edits, and the provider's `type` at request time
  is only knowable then — re-deriving it in the UI API from the
  registry would lie about rows written under an older config. NULL =
  not pass-through, matching `RequestTrace.passthrough`'s absent-by-
  default semantics; `RequestRow.passthrough?: boolean` is likewise
  emitted only when true, so non-relay rows' JSON is unchanged.
- **Inspector display form** — every stage snapshot is walked before
  render (and before `structuralDiff`): canonical reasoning parts
  collapse to a labelled `reasoning` block with the origin rendered
  `provider/model`; canonical signatures render
  `<signature: N bytes, origin provider/model>`; wire-level
  `signature`/`thoughtSignature` strings render `<signature: N bytes>`;
  `encrypted_content` renders `<envelope: N bytes>` for the `bg1.`
  envelope and `<encrypted_content: N bytes>` for an upstream blob —
  the bytes never reach the DOM.
- **Streamed `response.wire` masking** (fix round 1): a streaming
  request snapshots the raw upstream stream as a *string*, so the
  object walk never saw it. A keyless string that holds a stream is
  now masked line by line before render: SSE `data:` payloads and
  NDJSON lines that parse as JSON go through the same display form
  and are re-encoded; `event:` lines, blanks, `data: [DONE]` and
  unparseable payloads pass through. The same round masks Anthropic
  `redacted_thinking.data` parent-aware (`type ===
  "redacted_thinking"` only — other `data` keys are ordinary
  content). The masking walk moved to the new
  `ui/src/screens/inspector-display.ts` (file outside the Files
  block): the fix pushed `Inspector.tsx` past the ~400-line
  single-purpose limit, and the display form is a pure transform
  with no Preact dependency.
- **Pass-through stages** — §3.4's "source and target stages (no
  canonical stage, marked 'pass-through')": the canonical column is
  omitted on `row.passthrough`, the target stage diffs against the
  source (showing the `model` rewrite), and a `pass-through` badge
  appears in the meta line and in the Requests list's routed cell.
- **Cut-off final stream line masked** (fix round 2): a client abort
  or the `STREAM_WIRE_CAP_BYTES` cut can end the wire snapshot
  mid-line, leaving a partial JSON payload that may hold the first
  bytes of a `signature`/`thoughtSignature`/`encrypted_content`. In
  `displayStreamText` the last non-blank line now renders
  `data: <truncated: N bytes>` (SSE, N = UTF-8 bytes of the payload
  after `data:`) or `<truncated: N bytes>` (NDJSON, N = UTF-8 bytes of
  the line) when it fails to parse; interior unparseable `data:` lines
  still pass through, `data: [DONE]` as a last line is unchanged, and
  an NDJSON body whose *earlier* line fails to parse still returns the
  text verbatim (it isn't NDJSON).
- **Stream masking scoped to the snapshot's own string** (fix round 3):
  the round-1 keyless-string branch masked every unkeyed string, so
  plain strings nested in bodies — array elements like
  `required: ["city"]` or `include: ["reasoning.encrypted_content"]` —
  rendered `<truncated: N bytes>`. `displayStreamText` now runs only
  on `snapshot.value` when it is itself a string (a raw stream is
  never nested); nested and array-element strings render unchanged.
  `displayStreamText` also treats text as NDJSON only with at least
  two non-blank lines: a lone line that doesn't parse as JSON ("Bad
  Gateway") renders verbatim, a lone line that parses as JSON is still
  masked. The SSE path, the truncation rule, and keyed masking are
  unchanged.

## v1.4 Task 13: Codex recipe, examples, README, architecture doc, launch draft (spec §3.8)

- **Files outside the Files block:** `src/cli.ts` — its `--help` text (and
  the README's verbatim quote of it) named only four upstream key env vars
  although `responses` has been a valid `TARGET_API` since Task 3;
  `RESPONSES_API_KEY` added. One string line; the help test asserts only
  `--config`/`BABELGATE_CONFIG`/`./babelgate.yaml`, so no test change.
- **`docs/recipes/README.md` skipped** — no such file exists; the recipes
  directory has no index (the README links each recipe directly), so the
  plan's "(if it indexes recipes)" condition does not apply.
- **`examples/codex-anthropic.yaml` uses OpenRouter's Anthropic endpoint**
  (`type: anthropic`, `base_url: https://openrouter.ai/api`, model
  `anthropic/claude-haiku-4.5` — the cheapest current Claude model with
  thinking): Task 1's check proved that endpoint returns signed thinking
  blocks for it (E18), and one `OPENROUTER_API_KEY` then covers both this
  example and `codex-openrouter.yaml`. The header documents the
  direct-Anthropic alternative (`https://api.anthropic.com`,
  `claude-haiku-4-5`, `ANTHROPIC_API_KEY`).
- **`"codex examples parse"` sits in `tests/contracts/test-config.test.ts`
  per the Files block** even though `src/config/examples.test.ts` already
  loads every `examples/*.yaml`: the new test pins the three files by name
  plus the provider `type` each recipe claims (gemini / anthropic /
  responses), which is what gates A–C depend on.
- **README staleness fixes in the same pass:** the "Reasoning/thinking is
  not mapped … planned for v1.4", "`parallel_tool_calls` is ignored" and
  "all four adapters" bullets were contradicted by this release; each now
  scopes to the non-Responses sources or says five. `--target` and the
  `--help` quote gained `responses`/`RESPONSES_API_KEY` to match cli.ts.
- **`endpointLines` in cli.ts has no Responses row** — deliberate for this
  task: Codex's entry point is `~/.codex/config.toml`, not printed export
  lines, so the README describes it in prose after the verbatim endpoint
  block. Follow-up: consider adding the row in Task 15 if a printed line
  is wanted.
- **Launch draft is 550 words** (spec asks ≤ 600), headline "Codex on
  Gemini and Claude", marked as an owner-reviewed draft.

**Fix round 1 — `costUsd: null` on every codex-anthropic.yaml row.** The
conductor's live run returned 200 with reasoning, but no cost. Cause: a
`type: anthropic` provider fetches its model list with `x-api-key` +
`anthropic-version`, and OpenRouter's Anthropic-format endpoint answers
`GET https://openrouter.ai/api/v1/models` in Anthropic shape — paged (20
rows), `{id, display_name, created_at, type}`, no `pricing` — and
`anthropic/claude-haiku-4.5` isn't on the page. So `live_prices: true`
found nothing, and the bundled table has `claude-haiku-4-5`, not the
OpenRouter catalog id. `src/cost` and the adapters were not touched: the
example drops `live_prices` and carries a top-level `prices:` override
(the bundled claude-haiku-4-5 row, `{input: 1, output: 5, cache_read:
0.1, cache_write: 1.25}`) with a comment noting the override can go on a
direct Anthropic key. The `"codex examples parse"` contract test now
also runs `lookupPrice` on each example's `*` target with
`getRawModelList` stubbed to an empty list (live step can't answer, no
network in npm test): codex-anthropic.yaml must price as "override",
codex-gemini.yaml as "bundled"; codex-openrouter.yaml is skipped with a
comment since it relies on live prices by design. `docs/recipes/codex.md`
notes where each example's cost comes from, and the launch draft's gate
sentence is marked `[pending gates A/B/C, Task 14]` instead of claiming
a past result.

## v1.4 Task 14: live-suite cases; `codex-edit.sh`; gates A, B, C · OWNER REVIEW

- **Files outside the Files block:**
  - `examples/codex-model-catalog.json` — owner decision A (PR #87): the
    gate's Codex model name (`babelgate`) must resolve to catalog
    metadata, or Codex sends fallback shape (no `apply_patch`, no
    `reasoning.effort` — spec §1.2 E12). One `ModelsResponse`-shaped
    entry with `apply_patch_tool_type: "freeform"` and
    `use_responses_lite: false`, so Codex emits a top-level `tools`
    list containing a `custom` `apply_patch` (Lark grammar) and no
    `x-openai-internal-codex-responses-lite` header.
  - `scripts/gates/record-codex.sh` — gained `--catalog <json>`,
    `--effort <level>` and `--dry-run` so the conductor can record
    once with the catalog and confirm that shape before the gates
    (owner decision A's "unproven" check). The scratch config.toml
    generation is now a shared `write_config_toml` used by the run
    and the dry path; the recorded config is unchanged without the
    new flags.
- **Codex source evidence (codex-cli 0.169.0, tag `rust-v0.169.0`):**
  - `codex-rs/config/src/config_toml.rs`: `model_catalog_json:
    Option<AbsolutePathBuf>` ("Optional path to a JSON model
    catalog"), `model_reasoning_effort: Option<ReasoningEffort>`,
    `web_search: Option<WebSearchMode>` (`disabled`/`cached`/
    `indexed`/`live`), `approval_policy`, `sandbox_mode`.
  - `codex-rs/core/src/config/mod.rs`: `load_catalog_json` parses the
    file as `ModelsResponse` (`{models: Vec<ModelInfo>}`, ≥1 entry)
    and it "replaces the bundled catalog for the current process".
  - `codex-rs/protocol/src/openai_models.rs`: `ModelInfo` — the entry
    carries every field without a serde default or `Option` (`slug`,
    `display_name`, `supported_reasoning_levels`, `shell_type`,
    `visibility`, `supported_in_api`, `priority`,
    `support_verbosity`, `truncation_policy`,
    `experimental_supported_tools`). Enum values used:
    `ConfigShellToolType::unified_exec`, `ModelVisibility::list`,
    `ApplyPatchToolType::freeform` (only variant),
    `TruncationMode::bytes`. `use_responses_lite` defaults false but
    is set explicitly per the owner decision.
  - `codex-rs/models-manager/src/manager.rs`:
    `StaticModelsManager::get_model_info` →
    `find_model_from_candidates` = longest-prefix then namespaced
    suffix; `babelgate` matches slug `babelgate`.
  - `codex-rs/models-manager/src/model_info.rs` +
    `codex-rs/core/src/session/mod.rs`: base instructions =
    `config.base_instructions` else
    `render_model_instructions(model_info)` =
    `model_messages.instructions_template`; a catalog model without
    one warns and runs with empty instructions, so the entry embeds
    `codex-rs/models-manager/prompt.md` (the fallback's
    `BASE_INSTRUCTIONS`, 20 903 bytes) verbatim.
  - `codex-rs/core/src/client.rs`: `use_responses_lite == false` →
    `create_tools_raw_json_for_responses_api` (top-level `tools`) and
    `add_responses_lite_header` is skipped;
    `codex-rs/core/src/tools/spec_plan.rs`:
    `apply_patch_tool_type.is_some()` registers the `apply_patch`
    handler — `spec.rs` maps `Freeform` to
    `create_apply_patch_freeform_tool` (custom tool, Lark grammar).
- **`codex-edit.sh`:** `config <yaml>` mode only (the interface names
  no other). Follows `claude-code-edit.sh`: fixture copy, build,
  babelgate `--preset openai-apps --config <yaml>` (prints the client
  export lines; the token becomes `BABELGATE_KEY` for `env_key`),
  `codex exec --skip-git-repo-check` under `timeout -k 30
  ${CODEX_TIMEOUT_S:-900}` with a scratch `CODEX_HOME`, fixture
  `npm test`, `GATE PASS`/`GATE FAIL`, and `OBSERVE_CHECK` →
  `observe-check.ts --client codex` with the same config-derived
  flags. Env knobs per the owner decision: `CODEX_MODEL` (default
  `babelgate` — the catalog slug), `CODEX_MODEL_CATALOG` (default
  `examples/codex-model-catalog.json`; empty omits the key),
  `CODEX_REASONING_EFFORT` (default `medium`; empty omits),
  `CODEX_EDIT_DRY_RUN=1` prints the generated config.toml and exits
  before babelgate/Codex start. `npm test` and the codex run get a
  throwaway `npm_config_cache`/`HOME` like record-codex.sh.
- **`observe-check.ts`:** `--expect-no-note <code>` (repeatable) fails
  when any row since start carries that note code; rows expose
  `notes[].code` and `passthrough` from the usage store.
  `--expect-passthrough` requires every row to be pass-through. New
  cases in `observe-check.test.ts`.
- **`codex.live.test.ts`:** one describe per §4.4 target — Gemini
  bridge (`GEMINI_API_KEY`), Anthropic bridge (direct
  `ANTHROPIC_API_KEY`, else OpenRouter's `/api/v1/messages` endpoint
  per E18 via env-mode `TARGET_API=anthropic` borrowing
  `OPENROUTER_API_KEY`), OpenRouter `type: responses` pass-through
  (`OPENROUTER_API_KEY`, env-mode `TARGET_API=responses`). The five
  §4.4 cases each: plain, stream (`event: response.created`/
  `response.completed` lines), tools (`tool_choice: "required"` so a
  call is guaranteed), three-turn tool loop with reasoning (200 every
  turn; each turn echoes the prior output items — the bg1 envelopes
  included), structured output (`text.format` json_schema,
  `JSON.parse` + exact field values). `live.helpers.ts` gained
  `useOpenRouterAnthropic`/`useOpenRouterResponses` with real-env
  restore, mirroring the openai borrow pattern.
- **Recording/network step: run by the conductor** —
  `scripts/gates/record-codex.sh --model babelgate --catalog
  examples/codex-model-catalog.json --effort medium` once before the
  gates; expected: a top-level `tools` list containing a `custom`
  `apply_patch` and no `x-openai-internal-codex-responses-lite`
  header. If the catalog can't give that shape, STOP for an owner
  decision (options: gate without apply_patch; support responses-lite
  on the bridge; something else).

**Gate results** (run by the owner on 2026-11-16 on branch `v1.4/task-14-codex-gates`, codex-cli 0.169.0, `model = "babelgate"`, `model_reasoning_effort = "medium"`, `examples/codex-model-catalog.json`; numbers copied from the `codex-edit.sh` output). `codex-edit.sh` does not print a cost figure; `--expect-cost` asserted that every gate had at least one priced row (`cost_usd` present):

| Gate | Codex version | Model (config) | Duration | Cost | Result |
|---|---|---|---|---|---|
| A (Gemini bridge, `codex-gemini.yaml`, `--expect-cost --expect-no-note reasoning_dropped`) | 0.169.0 | `gemini/gemini-3.8-flash` | 28s, 9 requests, 0 fallbacks | priced (`--expect-cost` pass) | **GATE PASS**, **OBSERVE PASS** (9 rows, gemini) at `11d31b3`. An earlier run at `10f9ff8` also passed (27s, 8 rows). |
| B (Anthropic bridge, `codex-anthropic.yaml`, `--expect-cost --expect-no-note reasoning_dropped`) | 0.169.0 | `anthropic/anthropic/claude-haiku-4.5` (OpenRouter `/api/v1/messages`, E18) | 21s, 8 requests, 0 fallbacks | priced (`--expect-cost` pass) | **GATE PASS**, **OBSERVE PASS** (8 rows, anthropic) at `11d31b3`. First run (before the guard fix): GATE FAIL, `reasoning_dropped` from turn 3; see the entry below. |
| C (OpenRouter `type: responses` pass-through, `codex-openrouter.yaml`, `--expect-cost --expect-passthrough`) | 0.169.0 | `openrouter/qwen/qwen3-coder` | 24s, 10 requests, 0 fallbacks | priced (`--expect-cost` pass) | **GATE PASS**, **OBSERVE PASS** (10 rows, openrouter, all pass-through) at `11d31b3`. First run: GATE FAIL, observe-check required a canonical stage (fixed in `fba4caf`). |

- Catalog-shape recording (pre-gate check above, conductor, 2026-11-16,
  `record-codex.sh --model babelgate --catalog examples/codex-model-catalog.json --effort medium`):
  1 request recorded (OpenRouter then 400'd the unknown model id `babelgate`, as expected);
  top-level tools with custom apply_patch: **yes** (`custom:apply_patch`, `format: grammar/lark`);
  responses-lite header absent: **yes** (no `additional_tools` input item);
  `reasoning: {effort: medium, summary: auto}`, `include: ["reasoning.encrypted_content"]`.
- Live suite (`tests/live/codex.live.test.ts` only, conductor, real keys, at `10f9ff8` and again at `11d31b3`):
  `summary: Tests 16 passed (16)`: Gemini bridge, Anthropic bridge (direct `ANTHROPIC_API_KEY`) and
  OpenRouter pass-through, five cases each, plus the offline shape pin. The full `npm run test:live` was not run.

### Continuity guard checks the loop start (owner decision 2026-11-16, PR #108 gate B)

- **Evidence (conductor, codex-cli 0.169.0, `examples/codex-anthropic.yaml`):**
  gate B's Codex edit passed, but every request from turn 3 on
  carried `reasoning_dropped@thinking_disabled_no_prior_block`. Codex
  resends the bg1 reasoning item every turn (recorded); Claude Haiku
  4.5 thinks only at the START of a tool loop — turn 1
  `[thinking(signed), text, tool_use]`, later loop steps
  `[text, tool_use]` (no interleaved thinking on Haiku 4.5). The Task
  8 `applyContinuityGuard` checked the LAST assistant message with
  `toolCalls`, which from turn 3 has no thinking block, so thinking
  was deleted for the rest of the session.
- **Doc basis (fetched 2026-11-16, quoted verbatim):**
  - https://platform.claude.com/docs/en/build-with-claude/thinking,
    "Thinking with tool use": "**A tool-use loop is one assistant
    turn.** From the model's perspective, an assistant turn ends only
    when Claude completes its full response, which might include
    multiple tool calls and results." And: "In extended (manual)
    mode, the API additionally enforces that the final assistant turn
    of a thinking-enabled request starts with a thinking block."
  - https://platform.claude.com/docs/en/build-with-claude/extended-thinking,
    "Turn structure in manual mode": "the final assistant turn of a
    thinking-enabled request must start with a thinking block".
- **Change:** `applyContinuityGuard` still finds the last assistant
  message with `toolCalls`, then walks backward over the contiguous
  tool loop (assistant/tool messages, stopping at the first user or
  system message) and applies the unchanged own-origin test
  (`reasoning` part with attempt origin + matching `signature`) to
  the EARLIEST assistant message in that span — the loop start.
  Deletion of `thinking`/`output_config.effort` and the
  `reasoning_dropped`/`thinking_disabled_no_prior_block` note are
  unchanged. Spec §3.3's "last assistant turn with tool_use" is read
  as Anthropic's assistant turn: the whole tool loop.
- **Files outside the Files block (owner decision 2026-11-16, option
  1 — the "task says so" exception, scoped to this fix only):**
  - `src/transformers/adapters/anthropic.adapter.ts` — the
    loop-start walk and doc comment described above.
  - `src/transformers/adapters/anthropic.adapter.test.ts` — five new
    cases in `describe('continuity guard (v1.4 spec §3.2)')`:
    thinking kept when the loop starts with an own block and a later
    step has none; kept across an assistant text message inside the
    loop; fires when the loop start has no own block even if the
    last step does; fires for a new loop after a user message; fires
    when the loop starts with a foreign block. Existing tests
    unchanged (each ends its loop with a new user message).
- **Follow-up:** the conductor reruns the Codex live file and the
  owner reruns gate B.

## v1.4 Task 15 — CHANGELOG, roadmap, 1.4.0 (2026-11-16) · OWNER GATE

- **Bundled prices refreshed** (`src/cost/prices.json`, committed
  separately as `chore: refresh bundled prices`): LiteLLM
  `model_prices_and_context_window.json` at commit
  `6a1f81b9f8bd365718e781c50141fd3164721dbb` (3 423 chat models,
  bundled 2026-11-13, v1.3 Task 18) → `9a1e3bde9453f9b1316790fc51e6c098d9447d7b`
  (3 430 chat models, BerriAI/litellm `main` HEAD on 2026-11-16).
  Diff: 7 models added, 0 removed, 1 price row changed among the
  3 423 models present in both. As in v1.3, the fetch needed
  `NODE_USE_ENV_PROXY=1` — the script's plain `fetch` does not read
  proxy env vars in this sandbox; the script itself is unchanged.
- **Version `1.4.0`** set via `npm version 1.4.0 --no-git-tag-version`:
  `package.json` and the two root `"version"` entries of
  `package-lock.json` only; nothing else in the lockfile moved
  (verified with `git diff`).
- **CHANGELOG `## [1.4.0] - 2026-11-16`** with the plan's sections —
  a "Codex on any model" summary paragraph, then Added (Responses API
  source and target, Codex entry point + recipe/examples/gates + live
  suite, pass-through to Responses-native upstreams, reasoning carried
  for Codex incl. the bg1 envelope / origin binding / continuity guard,
  custom tools, structured output across all five formats,
  `type: responses` + `TARGET_API=responses`, `reasoning_passback`,
  `parallel_tool_calls`, Inspector reasoning view), Changed (Gemini
  thinking tokens now counted in `output_tokens` and cost; canonical
  `reasoningTokens` carried to replies and the usage store), Known
  limitations (spec §2.2: stateless Responses only — the 400/404
  rejections; built-in OpenAI tools dropped on the bridge, forwarded on
  pass-through; reasoning carried only for Responses clients;
  Responses Lite / `additional_tools` not translated; reasoning never
  crosses providers). Compare links: `[Unreleased]` →
  `v1.4.0...HEAD`, `[1.4.0]` → `v1.3.0...v1.4.0`.
- **Roadmap** per the plan: status "v1.4 released … Next: v1.5", Last
  revised 2026-11-16, v1.4 size (M) → (L) — the version shipped an
  envelope format, a fifth adapter and pass-through beyond the
  roadmap's one-line sketch — and the v1.5 reasoning bullet now notes
  that carrying reasoning for non-Responses source formats moved there
  from v1.4's scope (spec §2.2).
- **Files outside the Files block:** none — all five modified files
  (`CHANGELOG.md`, `package.json`, `package-lock.json`,
  `docs/roadmap.md`, `src/cost/prices.json`, `docs/decisions.md`) are
  named in the task's Files block.
- **Owner steps after merge** (in the PR body, not done here): tag
  `v1.4.0`, `npm publish --access public` (staged-version visibility
  can take ~20 min), the GHCR image via the tag, verify
  `npx -y babelgate@1.4.0 --help` and that `/ui` loads.

## v1.5 Task 0a: judge script, waits, trimmed output, usage report (spec §3.0.1–3.0.5)

- **Files outside the Files block:**
  - `scripts/conductor/usage-report.sh` — the plan's Interfaces block names
    `usage-report.sh` as the entry point ("run via
    `scripts/conductor/usage-report.sh`") and Task 0b Consumes it, but it is
    missing from Task 0a's Create list. Thin `npx ts-node` wrapper matching
    `judge.sh`.
  - `scripts/conductor/diff-parse.ts`, `scripts/conductor/judge-checks.ts` —
    AGENTS.md rule 7 split: diff parsing and the nine checks pulled out of
    `judge.ts` (would have been ~550 lines). `judge.ts` keeps the CLI/report
    runner.
  - `scripts/conductor/fixtures/judge/claimed-clean.out.md` and
    `scripts/conductor/fixtures/judge/claimed-mismatch.out.md` —
    seeded Devin-session outputs for the `diff-stat` check; the Files
    block's `fixtures/judge/*.diff` glob only covers the diff seeds.
  - `scripts/conductor/fixtures/usage/sess-conduct/subagents/agent-x.jsonl` —
    subagent sidechain-log seed for `usage-report` (fix round 1); the Files
    block's `fixtures/usage/*.jsonl` glob only covers top-level files.
- `docs/conductor/usage-baseline-2026-11-16.md` was not committed in the task
  session (`~/.claude/projects/` is outside the repository and not readable
  from the Devin sandbox, and synthetic numbers must never stand in for the
  real baseline). The conductor ran `usage-report.sh --since 2026-11-04` on
  the real logs and handed back `tmp/usage-baseline.json`/`.txt`; the doc was
  written from that JSON in fix round 2 and regenerated in fix round 3 after
  the digit-only task-id fix attributed the two `taskN` placeholder sessions
  to real tasks, restricted to `^v1\.[34]-task[0-9]` (30 sessions).
- Fix round 2 (usage-report): the task-id regexes now require a digit start
  (`/conduct v1.4 N` / `v1.4-taskN` template placeholders → `unattributed`),
  `--version` takes a comma list, a `summary` block rolls up per version plus
  `total` (the version of a task is its `vX.Y` prefix; `unattributed` is its
  own row), and the sessions table prints the first 8 id characters.
- Fix round 3 (wait-ci): the check-registration poll runs the required
  `gh pr checks <PR> --json name --jq length` and falls back to
  `gh pr view <PR> --json statusCheckRollup --jq '.statusCheckRollup | length'`
  — the packaged gh 2.46 has no `--json` on `pr checks` (added in gh 2.50), so
  the named command alone could never see a check on this machine. The
  failure listing likewise parses the plain `gh pr checks <PR>` table with
  `awk -F'\t' '$2=="fail"'` instead of `--json name,bucket,link`, for the
  same gh 2.46 reason.
- Interface additions beyond the plan's list, for offline tests: `judge.ts`
  `--title` (owner-gate without a `gh` call) and `--report-dir` (report dir
  override in tests); `usage-report.ts` `--projects-dir` /
  `CLAUDE_PROJECTS_DIR` so tests run on synthetic logs under
  `scripts/conductor/fixtures/usage/`. Default projects dir derives the slug
  from the repo's absolute path (`/` → `-`).
- Resolved interpretations: a **rename-only or binary file entry FLAGS the
  checks that can't run on it** (assertions/skips for test files, secrets
  always, adapter-independence outside `src/config/`), per Review Focus 5 —
  never a silent PASS on uninspectable content. `assertions` flags when a
  hunk removes more `expect(` lines than it adds, and when an exact matcher
  (`toEqual`/`toStrictEqual`/`toBe`) is swapped for a partial one in the same
  hunk. `secrets` flags file:line but never echoes the matched material.
  "Opus-only and total columns" is rendered as two per-task tables (all
  models; opus only).

## v1.5 Task 0b: lean context, headless per-task runs, log reader (spec §3.0.2–3.0.6, D7)

- **Context measurements.** Before (conductor on main `beace8b`, Claude Code
  2.1.322, plain `claude -p "/context"`, model opus 5.5): **32.7k** first-turn
  tokens — system prompt 2.8k · system tools 17.2k · MCP tools 586 · MCP
  server instructions 2.3k · memory files 2.7k (project CLAUDE.md 2.5k, user
  CLAUDE.md 96, MEMORY.md 114) · skills 5.8k · messages 1.3k. Deferred (loaded
  on demand): MCP tools 29.9k (claude.ai connectors Atlassian, Claude Data,
  Claude Docs, Meetings), system tools 23.1k. In T3 Code conductor sessions
  the median is 45.8k; the ~13k difference is host-injected (`t3-code` MCP
  tools/instructions and orchestration text) that project settings cannot
  remove. After (conductor on this PR branch with `disableBundledSkills` and
  `skillOverrides` dropped, same measurement): **28.9k** first-turn tokens —
  system prompt 2.8k · system tools 18.1k · custom agents 68 · memory files
  3.0k · skills 4.9k · messages 10; MCP tools, MCP server instructions and
  deferred MCP tools 0. The ≤ 30k target is met for the plain CLI; T3 Code
  adds its ~13k host injection on top (≈ 42k expected there), which project
  settings cannot remove.
- **`.claude/settings.json` removals** (key semantics per
  <https://code.claude.com/docs/en/settings> and
  <https://code.claude.com/docs/en/settings-reference>; connector behaviour
  per <https://code.claude.com/docs/en/mcp#disable-claude-ai-connectors>):
  - `"disableClaudeAiConnectors": true` — stops fetching/connecting all
    claude.ai connectors (Atlassian, Claude Data, Claude Docs, Meetings).
    Measured saving −2.9k first-turn tokens (586 MCP tools + 2.3k server
    instructions); the 29.9k of deferred connector tools is gone too.
  - `"enabledPlugins": {"superpowers@synced": false}` — disables only the
    synced `superpowers` plugin (16 skills; name verified in its
    plugin.json). Measured saving −1.3k.
    `syncClaudeAiPlugins`/`syncClaudeAiSkills` are user/local/managed-scope
    only — a repository cannot set them (settings-reference
    §syncClaudeAiPlugins), so the per-plugin key is used in the committed
    project file instead.
  - Tried and dropped — `"disableBundledSkills": true` and `"skillOverrides"`
    (graphify, docs, docx, google-workspace, import-memory, morning, pdf,
    pptx, skill-creator, xlsx: "off"). The conductor measured the branch per
    key (`claude -p "/context"`, Claude Code 2.1.322, opus 5.5, each number
    reproduced twice):

    | settings on the branch | first-turn total | system tools | skills |
    |---|---|---|---|
    | all four keys | 35.1k (worse than 32.7k before) | 29.1k | 178 |
    | − `disableClaudeAiConnectors` | 38.0k | 29.1k | 178 (+ MCP 586, instructions 2.3k) |
    | − `enabledPlugins` | 36.4k | 28.1k | 1.1k |
    | − `skillOverrides` | 35.1k | 26.9k | 2.4k |
    | − `disableBundledSkills` | 28.9k | 20.3k | 2.7k |
    | − `disableBundledSkills` and `skillOverrides` | 28.9k | 18.1k | 4.9k |

    Bisecting `skillOverrides` per skill showed why: turning off the bundled
    `workflow-authoring` skill alone adds +6.2k to system tools (probably
    the Workflow tool description inlines its reference when that skill is
    off — cause inside Claude Code not confirmed); every other skill turned
    off moves ~2–4 hundred tokens from "Skills" into "System tools", net
    ≈ 0. So `skillOverrides` saved nothing and `disableBundledSkills` cost
    6.2k. Both keys are removed; `graphify` and the claude.ai-synced skills
    stay on (net ≈ 0 to hide).
  - Not set: `allowedMcpServers` (an empty array blocks all user-added
    servers, but could also block a host-injected `--mcp-config` server such
    as `t3-code` — too risky for the conductor host) and
    `disabledMcpjsonServers` (the repo's `.mcp.json` is untracked and the
    server names can't be enumerated here; add names if the re-measurement
    shows leftover MCP tools).
- **`run-plan.sh` resolutions:** the Task Index is parsed by header name
  (`#`, `Conductor`) so extra columns can sit anywhere; `from`/`to` select a
  contiguous range by table position; `Opus`/`Sonnet` map to
  `--model opus|sonnet`, anything else is an error. `headless-tools.txt`
  keeps `#` comment lines (the file documents itself) and run-plan.sh strips
  them before `paste -sd,`. `RESULT:` is read per the spec: the log's last
  non-empty line is a RESULT only if it starts with `RESULT: `, and only if
  the session actually appended to the log — the script records the line
  count before the session and stops with "no new RESULT: line" when the
  log did not grow (a stale `RESULT: READY` from an earlier run no longer
  lets a crashed session slip through). A PR that is `CLOSED` without merge
  stops the run like FAILED. `RUN_PLAN_POLL_S` overrides the 300 s merge
  poll and `RUN_PLAN_DIR` the `~/babelgate-conductor` session dir (both for
  offline tests).
  Verified offline: `DRY_RUN=1 PLAN_FILE=scripts/conductor/fixtures/run-plan/
  v1.4-task-index-with-conductor.md run-plan.sh v1.4 15 15` prints the
  `claude -p "/conduct v1.4 15" --model sonnet --allowedTools "…"` line and
  exits 0; the real `claude -p` runs are the conductor's (no `claude` CLI in
  the Devin sandbox).
- **Files outside the Files block:**
  `scripts/conductor/fixtures/run-plan/v1.4-task-index-with-conductor.md` —
  the plan's dry-run step requires "a test copy of the v1.4 index with a
  Conductor column"; conductor fixtures live under
  `scripts/conductor/fixtures/` (Task 0a pattern).

## v1.5 Task 1 — recordings: Claude Code + Gemini SDK thinking, Claude Code media, Ollama Anthropic gaps (2026-11-16)

Three recorder scripts per the plan's Interfaces; all run
`record-shapes.ts` in front of the upstream with `RECORD_KEEP_ENUMS=1`
(the Anthropic and Gemini evidence needs `type`/`source.type`/block-type
enum values verbatim — everything else stays `"<string:len>"` shapes, so
signatures, prompt text, completions and keys never reach the JSONL).
No babelgate in the loop: the client is recorded against the native
endpoint, same as `record-codex.sh` (v1.4 Task 1).

- **`scripts/gates/record-claude-code.sh thinking|media`.** Claude Code
  → recorder → `--upstream` (default `https://openrouter.ai/api`, so
  `POST /v1/messages` lands at `/api/v1/messages` — the endpoint
  `check-openrouter-anthropic.sh` proved returns signed thinking
  blocks). `ANTHROPIC_BASE_URL` points at the recorder,
  `ANTHROPIC_AUTH_TOKEN` carries `OPENROUTER_API_KEY` (forwarded as
  `authorization: Bearer`, which is what OpenRouter's Anthropic
  endpoint accepts; `ANTHROPIC_API_KEY` is unset so no `x-api-key`
  competes), `ANTHROPIC_MODEL` defaults to `anthropic/claude-haiku-4.5`.
  `thinking` runs the edit-task fixture with
  `MAX_THINKING_TOKENS=1024` (the SDK env knob that turns extended
  thinking on for every request; 1024 is the API minimum) — the second
  and later bodies show whether thinking blocks and signatures come
  back unchanged. `media` runs in a scratch dir with a generated 2-page
  PDF (`pdftotext` verified: 2 pages, valid xref) and serves a
  generated 1×1 PNG on a second local port (`RECORD_PNG_URL` overrides
  it with a public URL) — the recorded block `type`s and `source.type`s
  answer how Claude Code sends a URL image and a PDF. The client flags
  mirror `claude-code-edit.sh` (`-p`, `--permission-prompts none`,
  `--strict-mcp-config`, `--setting-sources local`) plus a scratch
  `HOME` so the owner's `~/.claude` state stays out of the recording.
- **`scripts/gates/record-gemini-sdk.ts`.** Drives the real
  `@google/generative-ai` 0.24.1 SDK (already a devDependency — no
  manifest change; the plan's "one plan-approved devDependency" was
  already satisfied on main) through `startChat` with
  `thinkingConfig: {thinkingBudget: 1024, includeThoughts: true}` —
  untyped in 0.24.1 but sent verbatim in `generationConfig` (cast, doc
  cited in the code). `baseUrl` points the SDK at the recorder, which
  forwards to `https://generativelanguage.googleapis.com` (env
  `GEMINI_BASE_URL` overrides — with a non-default base a missing key
  becomes `dummy` for stub runs). The scripted loop asks for two
  sequential calls (`lookup_timezone` → `get_time`) so request 2 and 3
  show the SDK's history carry-over of `thought` parts and
  `thoughtSignature` — verified end-to-end against a local stub: three
  `POST /v1beta/models/gemini-2.5-flash:generateContent` lines,
  `contents` growing 1→3→5, `thought:"<bool>"` and
  `thoughtSignature:"<string:N>"` parts present verbatim on turns 2–3.
- **`scripts/gates/probe-ollama-anthropic.sh [baseUrl]`** (default
  `http://localhost:11434`, model `PROBE_MODEL` default
  `qwen3-coder:30b`). Six probes printing `<probe> <status> <note>`:
  `tool_choice_any`, `count_tokens` (`POST /v1/messages/count_tokens`),
  `cache_control` (ephemeral system block), `url_image`
  (`source.type:"url"`, `PROBE_PNG_URL` default
  `https://httpbin.org/image/png`), `pdf_base64` (same generated
  2-page PDF), `stream_usage` (SSE event names + whether `usage` rides
  the stream). Notes are enum-only: `error.type`, `type`,
  `stop_reason`, content block types, usage key names, SSE event names.
  Verified end-to-end against a local stub Ollama (all six lines and
  the SSE parse exercised). A 4xx/5xx answer is a measurement (the
  expected gaps), never a script failure; the script fails only when
  Ollama is unreachable or a probe can't be sent.

**Recording pending — conductor step.** Verified offline: `bash -n`
both shell scripts, `tsc --noEmit` the ts one, the fake-client run of
`record-claude-code.sh media` end-to-end through the real recorder
(PDF + PNG generation, env wiring, JSONL shape), the Gemini SDK script
end-to-end against a stub upstream (above), and the Ollama probe
end-to-end against a stub. The sandbox lacked `claude`/`ollama` and
upstream network, so per the conductor's instruction Steps 2–4 did not
run: `tests/fixtures/recordings/{claude-code-thinking,gemini-sdk-thinking,claude-code-media}.jsonl`
and the spec §1.2 E13+ rows are still open. Conductor step: run the
three scripts on this branch and hand the output under `tmp/` for the
follow-up session that writes the E13+ entries and fixtures. (The
Devin sandbox this ran in did have a readable `.env` with
`OPENROUTER_API_KEY`/`GEMINI_API_KEY` present — noted in case the
conductor prefers to run the recordings from a similar session.)

**Files outside the Files block:**
`scripts/gates/record-claude-code.test.ts` (added in fix round 1) —
offline regression test for the variadic `--allowedTools` argv bug
that swallowed the prompt positional on the conductor's first real
run;
`docs/superpowers/specs/2026-11-16-babelgate-v1.5-design.md` —
spec §1.2, in the Files block as "spec §1.2" (named here so the
mechanical check passes; E13–E16 appended there in the fix rounds).
`docs/decisions.md` is the other Modify entry.
`package.json`/`package-lock.json` unchanged —
`@google/generative-ai@^0.24.1` was already a devDependency on main.

**Fix round 1 (2026-11-16, PR #115)** — two bugs found only on the
conductor's real run, one reviewer finding, and the recording evidence
(E13–E16) landed:

- **`record-claude-code.sh` prompt swallowed.** `--allowedTools` is
  variadic (`<tools...>`); the prompt passed as a trailing positional
  after it was consumed as a tool name — Claude Code exited "Input
  must be provided either through stdin or as a prompt argument when
  using --print" and only the `HEAD /api/hello` probes reached the
  recorder. `-p` is now out of `claude_args`; the call is
  `claude -p "$prompt" <flags...> --allowedTools ...` with a comment
  explaining the variadic flag. Regression coverage:
  `scripts/gates/record-claude-code.test.ts` runs `media` mode offline
  (fake `CLAUDE_BIN` that mimics the variadic parse and fails when no
  prompt positional survives + a stub upstream) — verified it fails on
  the old argv order and passes on the new one. **File outside the
  Files block:** that test file.
- **`record-gemini-sdk.ts` — `startChat()` abandoned.** Real-run
  findings: `gemini-2.5-flash` answers 404 (retired — default is now
  `gemini-3.8-flash`, the live suite's slug) and the legacy SDK's
  `chat()` sends function-response turns with `role:"function"`, which
  Gemini 3.x rejects (`400 Role 'function' is not supported. Please
  use a valid role: user, model.` — roles per
  https://ai.google.dev/api/generate-content#Resource:Content). The
  script now keeps `contents` itself: the model's candidate content is
  appended unchanged (what `startChat` carried — keeps `thought`,
  `thoughtSignature` and the functionCall `id`), and each
  functionResponse goes back in a `role:"user"` turn echoing the
  call's `id` when present (`functionResponse.id`:
  https://ai.google.dev/api/generate-content — untyped in 0.24.1, so
  via casts). Verified against a local stub: 3 generateContent
  requests, all 200, contents 1→3→5, `role:"user"` on the response
  turns, `id` echoed, `thoughtSignature` preserved on the model parts.
  Errors now print through `describeError` (name + `status`/`statusText`
  when present + message with `key=` redacted, 300 chars) in both the
  inner and outer catch — the bare `err.name` hid the 400. Reviewer
  fix: the spawned recorder gets only `PATH`, `HOME` and
  `RECORD_KEEP_ENUMS`, not `...process.env` post-dotenv.
- **Wire-format doc URLs (plan Global Constraint).** Cited in script
  comments and here: Ollama's Anthropic surface
  https://docs.ollama.com/api/anthropic-compatibility (E7); Anthropic
  Messages API https://platform.claude.com/docs/en/api/messages
  (`tool_choice`, `stream:true` SSE events) and
  .../api/messages/count_tokens; prompt caching
  https://platform.claude.com/docs/en/build-with-claude/prompt-caching;
  vision `source.type` url/base64/file
  https://platform.claude.com/docs/en/build-with-claude/vision; PDF
  `document` blocks
  https://platform.claude.com/docs/en/build-with-claude/pdf-support;
  extended thinking (`thinking` blocks, `signature`)
  https://platform.claude.com/docs/en/build-with-claude/extended-thinking;
  OpenRouter's Anthropic endpoint
  https://openrouter.ai/docs/api/api-reference/anthropic-messages/create-a-message
  (already in check-openrouter-anthropic.sh); Claude Code env vars
  (`MAX_THINKING_TOKENS`, `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`,
  `ANTHROPIC_MODEL`) https://code.claude.com/docs/en/env-vars; Gemini
  `thinkingConfig`/`thoughtSignature`
  https://ai.google.dev/gemini-api/docs/thinking; Gemini
  `generateContent` (Content roles, `functionCall.id`,
  `functionResponse.id`, `thoughtSignature`)
  https://ai.google.dev/api/generate-content and the function-calling
  loop https://ai.google.dev/gemini-api/docs/function-calling. All
  fetched and confirmed 2026-11-16.
- **Recordings (conductor ran the scripts on this branch; shapes-only,
  grep-verified free of keys/base64 runs).**
  `tests/fixtures/recordings/claude-code-thinking.jsonl` — Claude Code
  2.1.322, `claude -p`, `ANTHROPIC_BASE_URL` → recorder → OpenRouter
  `/api/v1/messages`, `anthropic/claude-haiku-4.5`,
  `MAX_THINKING_TOKENS=1024`: 10 lines (2 `HEAD /api/hello`
  connectivity probes answered 404, then a tools-less side request
  with `thinking:{type:"disabled"}` and an `output_config` JSON-schema
  format, then 7 loop requests). Every loop request carries
  `thinking:{type:"enabled",budget_tokens,display:"<string:7>"}` —
  `display` is an extra field Claude Code sends (7-char string, exact
  value not recorded). Prior assistant turns come back as
  `{type:"thinking",thinking:"" (0 chars),signature:"<string:N>"}`,
  one per turn, signature lengths 804, 660, 544, 536, 736, 564, all
  blocks kept in order on every later request (none dropped while
  messages grow 3→13; per-turn signature length constant). Caveat:
  shapes-only proves presence, order and length — not byte-identity;
  no compaction occurred, so drop-on-compaction is "not observed".
  `tests/fixtures/recordings/claude-code-media.jsonl` — 9 lines, same
  setup: no URL image and no `document` block; Claude Code read the
  PDF and PNG with its Read tool and sent them as base64 `image`
  blocks inside `tool_result` content (2-page PDF → two images of
  22,980 and 22,916 chars at `messages[4].content[1].content[1..2]`;
  PNG → one 92-char image at `messages[10].content[0].content[0]`;
  `tool_reference` blocks also ride `tool_result` content). Consequence
  recorded on E14 for Tasks 6/7. Scope check (Step 3): not a client
  rewriting reasoning — no STOP.
- **Still outstanding after fix round 1.** `gemini-sdk-thinking.jsonl`:
  the Devin sandbox had no direct route to
  generativelanguage.googleapis.com (the recorder's raw
  `https.request` does not use the HTTP proxy), so the real run was
  again a conductor step — resolved in fix round 2 below. Ollama
  probes: the conductor's machine has no `ollama` binary — E16 records
  "not measured, owner decision pending"; the Task 9 note stands.

**Fix round 2 (2026-11-16, PR #115)** — the conductor ran the fixed
`record-gemini-sdk.ts` for real on this branch: three
`POST /v1beta/models/gemini-3.8-flash:generateContent`, all 200
(RECORD PASS).
`tests/fixtures/recordings/gemini-sdk-thinking.jsonl` was committed
unchanged from `tmp/` (shapes-only; scanned once for key/value-like
content — clean). What it shows, now on E15:
`generationConfig.thinkingConfig {thinkingBudget, includeThoughts}` on
every request; each model turn is exactly ONE part — `functionCall
{name,args,id}` (`id` 25 chars, then 23) with a `thoughtSignature`
sibling field (200 chars both times); the functionResponse rides a
`role:"user"` turn echoing the `id`. NO `thought:true` text part came
back in any turn even with `includeThoughts:true` — the script appends
the candidate content unchanged, so that is what the API returned;
caveat: one short run on `gemini-3.8-flash`. The signatures survive
because the script passes the candidate's parts back unchanged — the
legacy `chat()` path was not usable (`role:"function"` → 400, fix
round 1). Only the Ollama probes remain outstanding.

**Fix round 3 (2026-11-16, PR #115)** — the conductor ran
`scripts/gates/probe-ollama-anthropic.sh` for real against the owner's
Dockerised Ollama 0.40.11 (`PROBE_MODEL=qwen3:0.6b`, the live suite's
model; output in `tmp/ollama-probe.txt`). Results, now on E16:
`tool_choice:{type:"any"}` → 200 (`stop_reason=tool_use`, content
types `thinking,tool_use`); `POST /v1/messages/count_tokens` →
**404** — not served by Ollama 0.40.11; ephemeral `cache_control` on a
system block → 200, usage keys
`input_tokens|cache_read_input_tokens|output_tokens` (no
`cache_creation_input_tokens`); image `source.type:"url"` → **400**
`invalid_request_error`; base64 `document` → 200 — caveat: accepted
is not supported, the 0.6B text model's reply (a `thinking` block,
`stop_reason=max_tokens`) cannot show the PDF was used, so it may be
silently dropped; `stream:true` → 200, events `message_start,
content_block_start, content_block_delta, content_block_stop,
message_delta, message_stop`, `usage` rides the stream. A `thinking`
block came back although the probe did not ask for thinking (qwen3
thinks by default on this endpoint); single run on a 0.6B model — a
larger model's tool/thinking output may differ. **Note for Task 9:**
candidate `ollama-anthropic` preset gaps from this measurement are
`count_tokens` (404) and `url_images` (400 — the gateway must fetch
URL images to base64); `tool_choice` (`any` accepted) and
`prompt_cache` (`cache_control` accepted) need no gap fix;
`documents` needs a decision (accepted but unproven); `stream_usage`
is not a gap (usage rides the stream)
(https://docs.ollama.com/api/anthropic-compatibility). Docs-only
commit — E16 and this entry; nothing remains outstanding from Task 1.

## v1.5 Task 2 — canonical media change; shared envelope module (spec §3.2.1, E2, E3) · OWNER REVIEW

- **Canonical changes (types + schema, same commit).** Type diff:
  `CanonicalImage` goes from `{data: string; mimeType: M}` to the union
  `{data: string; mimeType: M; url?: never} | {url: string; mimeType?: M;
  data?: never}` — exactly one of `data`/`url`. New exported alias
  `CanonicalImageMimeType` (`"image/jpeg" | "image/png" | "image/gif" |
  "image/webp"`) carries the union the plan writes inline twice; needed so
  the four decode sites that cast a provider mime string
  (`anthropic.messages.ts`, `openai.adapter.ts`, `gemini.adapter.ts`,
  `responses.items.ts`) keep a required-`mimeType` target —
  `CanonicalImage["mimeType"]` is now `M | undefined` by construction.
  New `CanonicalDocument = {data?: string; url?: string; mimeType:
  "application/pdf" | "text/plain"; name?: string}` (exactly one of
  `data`/`url`, schema-enforced); `CanonicalContentPart.type` gains
  `"document"` with `document?: CanonicalDocument`.
- **Schema refinements.** `imageSchema` is a `strictObject` union of the
  two variants (strict so `{data, url}` fails instead of stripping a
  key). `documentSchema` is `strictObject` + an exactly-one-of refine.
  Content parts: `document` payload required on `type:"document"` and
  absent elsewhere (mirrors the `reasoning` refines); the signature
  refine now covers `image` **and** `document` parts — the rule it
  names ("signature only on text and reasoning parts") is unchanged.
  Messages: `document` parts are only allowed on `role:"user"`
  (mirrors "reasoning only on assistant") — the plan pins "document on
  assistant invalid"; user-only also keeps them off `system` (text-only
  there) and `tool` (spec §3.2.1 scopes tool content to text+image).
  Ambiguity resolved: the plan names only the assistant case; the
  tighter rule was chosen because every decode source for documents is
  user-turn input (OpenAI `file`, Anthropic `document`, Responses
  `input_file`, Gemini `inlineData` PDF — §3.2.2).
- **Envelope moved, unchanged.** `packEnvelope`, `unpackEnvelope`,
  `EnvelopePayload`, `ENVELOPE_PREFIX`, `ENVELOPE_CAP_BYTES` move
  verbatim to `src/transformers/reasoning-envelope.ts` (spec §3.1: the
  envelope generalizes to Anthropic/Gemini clients in Task 4).
  `responses.envelope.ts` now only re-exports; its test file is
  untouched and still passes.
- **Files outside the Files block:** `anthropic.messages.ts`,
  `openai.adapter.ts`, `gemini.adapter.ts`, `responses.items.ts`,
  `ollama.adapter.ts` — the `CanonicalImage` union is a compile-time
  interface change: `image.data`/`image.mimeType` are now optional at
  the type level, so the five encode sites gain a `data === undefined`
  guard that throws `ValidationError` naming `"url"`/`"data"` (never a
  silent `data:undefined` byte), and the four decode casts move to the
  new alias. No url-variant is produced by any decoder yet; real
  fetch/inline and per-target `MEDIA_SUPPORT` refusals are Task 6 scope.
- **Tests.** `tests/contracts/canonical.schema.test.ts` gains a
  `v1.5 canonical media` describe: `url image valid`, `image with both
  data and url invalid`, `document pdf by data valid`, `document with
  neither data nor url invalid`, `tool message with image part valid`,
  `document part on assistant message invalid`. `existing requests
  still valid` (fixture sweep) is unchanged and still passes; no
  fixture or snapshot was touched.

## v1.5 Task 3 — reasoning request config for every source; `reasoning: false` (spec §3.1, D5/D6)

- **Decoder mappings (§3.1 request table).** Anthropic
  `thinking:{type:"enabled",budget_tokens}` → `{effort:
  effortForBudget(b), budgetTokens: b}`; `{type:"adaptive"}` +
  `output_config.effort` → `{effort}`; `{type:"disabled"}` →
  `{effort:"none"}`. Chat `reasoning_effort` → `{effort}`. Gemini
  `thinkingConfig.thinkingLevel`/`thinkingBudget`/`includeThoughts` →
  `effort`/`budgetTokens`/`summary` (level wins when both level and
  budget arrive). Ollama `think: true|string|false` → `medium`/`effort`/
  `none`. New `effortForBudget` in `reasoning-effort.ts` is `budgetFor`'s
  floor; `< 1024` → `"minimal"` per the plan, never `"none"` (off has
  its own wire shape).
- **Ambiguities resolved.** (a) `adaptive` without `output_config.effort`
  and every other unmapped `thinking` shape (`enabled` without a numeric
  budget, `between_tools`, `null` and other non-object values) keep the
  v1.4 `thinking_dropped` note — §3.1's table maps only the named
  shapes. (b) `"max"` effort
  (present in both SDK vocabularies: `OutputConfig.effort` and
  `Shared.ReasoningEffort`) lowers to `xhigh` with the Responses
  decoder's `reasoning_effort_lowered` convention; other unknown levels
  keep `field_dropped` on the field path. (c) `reasoning:false` records
  exactly v1.4's notes: only Anthropic's `thinking` carried one
  (`thinking_dropped`, `stage:"decode"`); Chat `reasoning_effort`,
  Gemini `thinkingConfig` and Ollama `think` were silently ignored in
  v1.4, so none is recorded for them. (d) The `/ui` playground path
  (`canonical-stream.service.ts`) passes no policy source — a canonical
  request's own `config.reasoning` stays honoured, matching v1.4.
- **`reasoning: false` note exception (owner-accepted 2026-11-17,
  option 1 on #118).** Decoders record level-normalisation notes at
  decode, before the per-attempt policy runs, and the trace cannot
  retract them. So under `reasoning: false`, a `"max"` level (Chat
  `reasoning_effort`, Anthropic `output_config.effort`) still records
  `reasoning_effort_lowered`, and an unknown level string (Chat
  `reasoning_effort`, Gemini `thinkingConfig.thinkingLevel`, Ollama
  `think`) still records `field_dropped`. v1.4 recorded neither.
  Upstream bodies stay byte-identical to v1.4. These notes describe
  the client's request, not the routed provider.
- **Evidence (fix round 1).** Every reasoning field name cited against
  the provider's doc: Anthropic `thinking` —
  https://platform.claude.com/docs/en/build-with-claude/extended-thinking;
  Anthropic `output_config.effort` —
  https://platform.claude.com/docs/en/build-with-claude/effort; OpenAI
  Chat `reasoning_effort` —
  https://platform.openai.com/docs/api-reference/chat/create#chat-create-reasoning_effort;
  Gemini `thinkingConfig` —
  https://ai.google.dev/api/generate-content#ThinkingConfig; Ollama
  `think` — https://docs.ollama.com/capabilities/thinking. The
  `xhigh`/`max` level values were confirmed in the installed SDK types
  (`@anthropic-ai/sdk` `messages.d.ts` `OutputConfig.effort`; `openai`
  `shared.d.ts` `ReasoningEffort`).
- **`reasoning: false` (D6 opt-out).** New optional `reasoning` key on
  provider entries (`gateway.schema.ts` `z.boolean().optional()`, absent
  = true) → `ProviderEntry.reasoning` →
  `applyReasoningPolicy` (new `src/services/reasoning-policy.ts`) inside
  `canonicalForTarget`, per attempt before encode: strips
  `config.reasoning` on a copy, records the source's v1.4 note. The
  Responses source is exempt (it mapped reasoning in v1.4 too).
- **Files outside the Files block:**
  `src/routing/registry.ts` (`ProviderEntry.reasoning` field — the plan's
  interface names `entry.reasoning`, whose type lives here),
  `src/services/stream-attempt.ts` (`attemptStreamTarget` gains an
  optional `policySource` param forwarded to `canonicalForTarget` — the
  stream path encodes upstream bodies there; the playground caller
  passes none), `src/config/yaml-config.test.ts` (covers the new
  `reasoning` provider key parse).
- **Tests.** Per decoder: one case per §3.1 row plus the D5 rewrites
  (`"thinking request field maps to config.reasoning"` and the three
  "produces no config.reasoning, body unchanged" tests → "maps to
  config.reasoning, encoded for every target", same per-target literal
  bodies). `reasoning-effort.test.ts` gains `budget 24576 → high`,
  `budget 500 → minimal`. New `reasoning-policy.test.ts`:
  `reasoning:false reproduces v1.4 note and body` (4 sources × 5
  targets, notes and byte-identical bodies vs the v1.4 canonical),
  `responses source unaffected`, `reasoning unset or true keeps the
  mapped config`. No fixture or snapshot touched.
- **Live check.** `npm run dev` + a local Ollama stub: Anthropic
  `thinking:{enabled,budget_tokens:2048}` reached the upstream as
  `"think":"low"`; with `reasoning: false` the upstream body had no
  `think` and the trace logged `thinking_dropped` (request/response in
  the PR).

## v1.5 Task 4 — reasoning passback to Anthropic and Gemini clients via `bg1.` envelopes (spec §3.1)

- **Scope.** Anthropic and Gemini *client* replies now carry reasoning:
  canonical reasoning parts emit as `thinking`/`redacted_thinking`
  blocks (Anthropic) and `{text, thought: true}` parts (Gemini), and
  every signature rides a shared `bg1.` envelope
  (`src/transformers/reasoning-envelope.ts`) instead of the raw
  provider field. Client requests decode envelopes back into canonical
  reasoning parts plus text/tool-call signatures; raw non-`bg1.`
  carriers drop with `reasoning_dropped` and their content path.
- **Conductor calls (owner notes `docs/conductor/notes/v1.5/task4.md`,
  2026-11-17).** (a) Anthropic/Gemini canonical client replies use
  `bg1.` envelopes even when the originating provider is Anthropic or
  Gemini — raw signatures are only for pass-through (the
  upstream-bound request encoders still emit same-origin signatures in
  the provider's own fields). (c) A raw client-provided signature —
  `thinking.signature`, `redacted_thinking.data`, or any part-level
  `thoughtSignature` that is not a valid `bg1.` envelope — is dropped
  with `reasoning_dropped`, never interpreted or relayed.
- **Anthropic encode.** Each reasoning part's envelope holds that part
  plus the text/tool-call signatures positioned after it and before
  the next reasoning part ("signatures up to the next reasoning
  part"). A turn with signatures but no reasoning emits one leading
  `thinking` block with empty `thinking` carrying the envelope. An
  envelope over the 1 MiB cap emits the block with an empty
  `signature`/`data` and records `reasoning_dropped`
  (`path:"reasoning"`). The stream encoder emits
  `content_block_start{thinking}` → `thinking_delta`… → exactly one
  `signature_delta` (the envelope) → `content_block_stop`, and a
  redacted part as a `redacted_thinking` block whose `data` is the
  envelope.
- **Gemini encode.** The turn's envelope (all reasoning parts and
  signatures) rides the first thought part's `thoughtSignature`, or
  the first `functionCall` part's when there is no thought part —
  matching how the Gemini API attaches `thoughtSignature` to the first
  part of a turn. The stream encoder emits each closed reasoning block
  as one `{text, thought:true}` part whose `thoughtSignature` is the
  per-block envelope; a functionCall part carries buffered text
  signatures plus its own in an envelope.
- **D5 extension (owner-approved).** In
  `tests/contracts/stream-reasoning-drop.test.ts` the
  `it.each(PROVIDERS)` case `"%s: reasoning block mid-stream leaves
  the wire bytes unchanged"` now iterates only `openai` and `ollama`
  (`TEXT_ONLY_PROVIDERS`); Anthropic and Gemini were replaced by exact
  tests asserting events/bytes and unpacked envelope contents. The
  `text_signature` case is unchanged. Per the same note, existing
  tests that pinned reasoning being dropped were changed only to
  assert the new behaviour at least as exactly — none deleted, none
  weakened.
- **Changed tests (name · full path).**
  - `"%s: reasoning block mid-stream leaves the wire bytes unchanged"` —
    `tests/contracts/stream-reasoning-drop.test.ts` (provider list
    `openai`/`ollama` only, per D5).
  - Replaced (assert the new behaviour at least as exactly):
    - `"thinking content block with envelope decodes to reasoning"`
      (was `"thinking content block records thinking_dropped with its
      path"`) — `src/transformers/adapters/anthropic.adapter.test.ts`
    - `"anthropic client receives thinking with envelope signature"`
      (was `"anthropic client never receives thinking"`) —
      `src/transformers/adapters/anthropic.adapter.test.ts`
    - `"gemini client receives thought parts with envelope"` (was
      `"gemini client never receives thought parts"`) —
      `src/transformers/adapters/gemini.adapter.test.ts`
  - Added:
    - `"anthropic: reasoning block streams as thinking deltas with an
      envelope signature_delta"` and `"gemini: reasoning block streams
      as a thought part with an envelope thoughtSignature"` —
      `tests/contracts/stream-reasoning-drop.test.ts`
    - `"raw anthropic signature from client dropped with note"`,
      `"thinking text without an envelope drops with a note"`,
      `"redacted_thinking with envelope decodes to a redacted
      reasoning part"`, `"envelope round-trips to identical canonical
      parts"`, `"turn with signatures but no reasoning gets a leading
      empty thinking block"`, `"thinking_delta and signature_delta
      encoded in order"`, `"fallback mid-session drops foreign
      envelope"` — `src/transformers/adapters/anthropic.adapter.test.ts`
    - `"gemini envelope round-trips to identical canonical parts"`,
      `"signatures with no thought part land on the first
      functionCall"`, `"raw thoughtSignature from client dropped with
      note"`, `"thought part without an envelope drops with a note"` —
      `src/transformers/adapters/gemini.adapter.test.ts`
    - `"three-turn loop on a mocked Gemini thinking upstream carries
      reasoning every turn"` —
      `tests/integration/claude-code.test.ts`
- **Files outside the Files block:** none. No fixture or contract
  snapshot changed.
- **Real-request evidence.** The mocked three-turn Claude Code loop in
  `tests/integration/claude-code.test.ts` carries thought
  parts/signatures through a Gemini-thinking upstream across turns
  with no `reasoning_dropped` in the trace. A live request/response
  pair for the PR body needs provider keys — run by the conductor.
- **Task 1 recording evidence (conductor's calls (a) and (c), spec
  §3.1 Step 3).**
  `tests/fixtures/recordings/claude-code-thinking.jsonl` shows later
  Claude Code requests echoing the prior turn's `thinking.signature`
  back unchanged (`sig-in-request`), and
  `tests/fixtures/recordings/gemini-sdk-thinking.jsonl` shows the same
  for `thoughtSignature` — the client returns the field verbatim, so a
  `bg1.` envelope carried in it round-trips losslessly on the next
  turn.
- **Wire-format doc citations (opened 2026-11-17, all reachable).**
  Anthropic `thinking`/`redacted_thinking` blocks, `signature` and
  `redacted_thinking.data`:
  `https://platform.claude.com/docs/en/build-with-claude/extended-thinking`
  (which defers block shapes and signatures to
  `https://platform.claude.com/docs/en/build-with-claude/thinking`,
  also opened — its response example shows a `thinking` block's
  `signature` passed back unchanged in multi-turn conversations).
  Anthropic `thinking_delta`/`signature_delta`:
  `https://docs.anthropic.com/en/api/messages-streaming` (redirects to
  `https://platform.claude.com/docs/en/build-with-claude/streaming` —
  documents `thinking_delta`, one `signature_delta` before
  `content_block_stop`, and `redacted_thinking` arriving whole with no
  deltas). Gemini part `thought: true` and `thoughtSignature`:
  `https://ai.google.dev/gemini-api/docs/thinking` (generateContent has
  no dedicated thought blocks; signatures are part metadata) and
  `https://ai.google.dev/gemini-api/docs/thought-signatures`; the part
  fields themselves are defined at
  `https://ai.google.dev/api/generate-content#Part` (`thought`:
  "Indicates if the part is thought from the model";
  `thoughtSignature`: "An opaque signature for the thought so it can
  be reused in subsequent requests"). The URLs now sit in code
  comments at each emit/decode site:
  `src/transformers/adapters/anthropic.adapter.ts`
  (`fromCanonicalResponse`),
  `src/transformers/adapters/anthropic.messages.ts` (`extractContent`),
  `src/transformers/adapters/anthropic.stream.ts` (encoder header,
  `content_block_start`/`content_block_delta` decode),
  `src/transformers/adapters/gemini.adapter.ts`
  (`fromCanonicalResponse`, `extractContentParts`, functionCall-part
  envelope decode), `src/transformers/adapters/gemini.stream.ts`
  (`flushReasoning`, `toolCallChunk`).
- **Fix round 1 (PR #120, 2026-11-17) — stream parity with the
  non-streaming encoders.**
  - `src/transformers/adapters/anthropic.stream.ts`: signatures still
    pending at `message_end` now emit one trailing `thinking` block
    (`thinking: ""`, one `signature_delta` with a `bg1.` envelope
    whose `reasoning` is `[]`) before `message_delta` — the mirror of
    the leading-block rule; `reasoning_dropped` remains only for the
    `error` path and the 1 MiB cap. A `text_signature` now closes the
    open wire text block (the next canonical text part starts a new
    wire block, as non-stream emits one block per part), and one with
    no open text part emits an empty `{type:"text", text:""}` block so
    the envelope `textIndex` counts the text parts the client echoes
    back.
  - `src/transformers/adapters/gemini.stream.ts`: `message_end` now
    flushes still-open tool calls before `dropPendingSigs()` so their
    `functionCall` parts carry the pending signatures, and a
    `text_signature` opening a fresh empty part emits `{text: ""}` —
    real per the recorded `max_tokens.sse`, which signs an empty
    final part.
  - Changed tests (name · full path):
    - `"%s: client encoders ignore text_signature"` —
      `tests/contracts/stream-reasoning-drop.test.ts` — now iterates
      `SIG_NO_WIRE_PROVIDERS` (`openai`/`gemini`/`ollama`); Anthropic
      moved to an exact case because a `text_signature` now emits
      bytes (closes the signed block, signs a fresh empty one, and
      rides a trailing envelope). Replaced by
      `"anthropic: text_signature closes the text block and rides a
      trailing envelope"`, which asserts the exact event order, the
      two wire text blocks, and the unpacked trailing envelope.
    - Added: `"streamed signatures after the last reasoning block
      ride a trailing thinking block"`, `"streamed signed text parts
      emit one wire text block each"`, `"streamed text_signature with
      no open text part emits an empty text block"` —
      `src/transformers/adapters/anthropic.adapter.test.ts`;
      `"streamed signatures after the last reasoning block ride the
      flushed functionCall"`, `"streamed signed text parts emit one
      wire part each"`, `"streamed text_signature with no text part
      emits an empty text part"` —
      `src/transformers/adapters/gemini.adapter.test.ts`. Each
      streamed round trip (wire output reassembled into the client's
      echoed assistant turn, decoded by `toCanonicalRequest`) is
      asserted `toEqual` against the non-stream `fromCanonicalResponse`
      twin.

## v1.5 Task 5 — reasoning out for Chat and Ollama clients (spec §3.1, conductor's call (b))

- **Scope.** Chat and Ollama *client* replies now carry reasoning
  text: canonical non-redacted reasoning parts emit as
  `message.reasoning_content` / `delta.reasoning_content` (Chat) and
  `message.thinking` / streamed `message.thinking` fragments
  (Ollama), text joined `\n\n` in the non-streaming encode. Client
  requests echoing `reasoning_content` / `thinking` on an assistant
  message drop it with `reasoning_dropped` at
  `messages[i].reasoning_content` / `messages[i].thinking`
  (conductor's call (b): text with no origin can never be sent on).
  Signatures are never emitted on either format; a signature on a
  content part, a tool call, or a stream event now records
  `reasoning_dropped` (`path: "signature"`) on the client-facing
  encode — the same note the upstream-bound encoders already made.
- **Ambiguities resolved.** (a) The client-facing encoders do not
  origin-check reasoning parts — the reply's reasoning is text only
  (no signature can ride along), matching the `clientFacing`
  convention of `toReasoningItem`. (b) Redacted reasoning emits
  nothing (no readable text) and no note, matching the
  upstream-bound `reasoningContent`/`thinkingText` helpers' silent
  skip; on streams a redacted block's stray deltas are suppressed
  by index. (c) A reasoning part with `text: ""` or no text is
  skipped rather than joined, so `reasoning_content`/`thinking` is
  never an empty string. (d) An empty or non-string returned
  `reasoning_content`/`thinking` field records no drop note —
  nothing meaningful was carried.
- **Wire-format doc citations.** Chat `reasoning_content` (request
  and `delta` forms): https://api-docs.deepseek.com/guides/reasoning_model
  and https://openrouter.ai/docs/use-cases/reasoning-tokens — already
  cited at the v1.4 decode/emit sites, now cited at the response
  encoders too. Ollama `thinking` on `message`:
  https://docs.ollama.com/api/chat and
  https://docs.ollama.com/capabilities/thinking.
- **Changed tests (name · full path) — pins of the old drop
  behaviour, each now asserting the new emitted field at least as
  exactly:** `'openai client gets the text when the upstream
  reasons'` → `'chat client receives reasoning_content'` —
  `src/transformers/adapters/openai.adapter.test.ts`;
  `'ollama client gets the text when the upstream reasons'` →
  `'ollama client receives thinking'` —
  `src/transformers/adapters/ollama.adapter.test.ts`;
  `'%s: reasoning block mid-stream leaves the wire bytes
  unchanged'` — `tests/contracts/stream-reasoning-drop.test.ts` —
  removed entirely (every client encoder now emits reasoning; the
  Task 4 owner note held `openai`/`ollama` back "until Task 5") and
  replaced in the same file by the exact byte-asserting twins
  `'openai: reasoning block streams as reasoning_content deltas,
  signature never emitted'` and
  `'ollama: reasoning block streams as message.thinking fragments,
  signature never emitted'` (exact frame/line order, usage frame,
  `done` line and signature non-emission — the Task 4
  anthropic/gemini treatment), plus the task-named cases
  `'chat stream emits reasoning_content deltas first'` and
  `'ollama stream emits thinking'` in
  `tests/contracts/stream-decoders.test.ts` (the Files block names
  that file for the new stream cases). The `text_signature`
  byte-identical case is unchanged: a signature still produces no
  wire bytes on openai/gemini/ollama;
  `'openai client via gemini keeps the answer text'` → `'openai
  client via gemini receives reasoning_content and the answer
  text'` — `tests/integration/codex.test.ts` (the signature
  non-emission assertion is kept verbatim).
- **Files outside the Files block:**
  `tests/contracts/stream-reasoning-drop.test.ts` (the task's wire
  change makes its mid-stream byte-identical case unsatisfiable;
  exact byte-asserting twins live in the same file),
  `tests/integration/codex.test.ts` (a Chat-client integration test
  pinning the old "no reasoning in the reply" behaviour).
- **Live check.** `npx ts-node src/index.ts` against a local Ollama
  stub answering with `message.thinking`: `/v1/chat/completions`
  replied `message.reasoning_content` (streamed
  `delta.reasoning_content` chunks before content) and `/api/chat`
  replied `message.thinking` (streamed `message.thinking`
  fragments); a client-echoed `reasoning_content` never reached the
  upstream body (request/response in the PR).

## v1.5 Task 6 — media: URL images, documents, fetch guard, refusals (spec §3.2.2, E4, Review Focus 1 and 4)

- **`MEDIA_SUPPORT` per adapter** (`MediaSupport` in
  `src/services/media-inline.ts`; `toolMessageImages` values are
  Task-7 placeholders pending its doc pass — Task 6 only needs the
  field to exist):
  - `anthropic` {imageUrl, documentData, documentUrl, toolMessageImages: true}
    — image `source.type: "url"|"base64"`
    https://platform.claude.com/docs/en/build-with-claude/vision;
    document `source.type: "url"|"base64"|"text"`
    https://platform.claude.com/docs/en/build-with-claude/pdf-support;
    tool_result image blocks
    https://platform.claude.com/docs/en/build-with-claude/tool-use.
  - `openai` {true, true, false, false} — `image_url.url` takes remote
    URLs https://platform.openai.com/docs/guides/images-vision; `file`
    carries `file_data` bytes only, no URL slot
    https://platform.openai.com/docs/guides/pdf-files.
  - `gemini` {true, true, true, false} — `inlineData` bytes and
    `fileData.fileUri` URLs for images and PDFs
    https://ai.google.dev/api/generate-content#Part.
  - `ollama` {false, false, false, false} — `images[]` is base64 only,
    no URL or document slot https://docs.ollama.com/api/chat.
  - `responses` {true, true, true, false} — `input_image.image_url`
    remote URLs; `input_file` `file_data`/`file_url`
    https://platform.openai.com/docs/guides/pdf-files.
- **Decode keeps URLs as URLs (§3.2.2, E4).** OpenAI `image_url` http(s)
  → `{url}` image (the `[Image: <url>]` text placeholder is gone — D5);
  `file{file_data}` → document (`data:` URL or raw base64 → PDF default;
  `file_id` refused — no fetchable bytes); `input_audio` → loud 400 (no
  canonical audio part). Anthropic `image.source.url` → `{url}` image;
  `document` `base64`/`text`/`url` sources → document (`content`/`file`
  sources → 400); an image source that is neither usable base64 nor url
  now throws instead of emitting an empty text part. Gemini
  `inlineData` (image or `application/pdf`/`text/plain`) and
  `fileData.fileUri` decode to images/documents; other inlineData mimes
  → 400. Responses `input_image.image_url` non-`data:` → `{url}` image;
  `input_file` `file_data`/`file_url` → document (`file_id` → 400).
- **Encode.** URL-capable targets emit the URL unchanged (OpenAI
  `image_url.url`, Anthropic `source.type:"url"`, Gemini
  `fileData.fileUri`, Responses `input_image.image_url` /
  `input_file.file_url`); byte slots emit base64 (OpenAI
  `file.file_data` as a `data:` URL, Anthropic `source.type:"base64"`,
  Gemini `inlineData`, Responses `file_data`). A `text/plain` document
  becomes a text part for every target — media-inline converts it
  first; the encoders' own text/plain handling is the defensive path
  for a direct encode. Unknown Responses message parts now 400 rather
  than emitting an empty `input_text` (the Task-2 open item).
- **`inlineMediaForTarget` + services.** Per attempt, after
  `canonicalForTarget` shaping and before `fromCanonicalRequest`:
  `MEDIA_SUPPORT[entry.type]` decides pass-through vs fetch-and-inline
  vs refuse. A part the target cannot take at all, `media.fetch:false`
  when bytes are needed, or a `MediaFetchError` → `ValidationError`
  naming `messages[i].content[j]` and the attempt's provider (a 400 in
  the source's dialect, no fallback hop). A `MediaFetchError` with
  `reason:"timeout"` → `ProxyError(504)` instead: Review Focus 4 wants
  a slow host "504-mapped", and a plain `ProxyError` is not an
  `UpstreamError`, so it is no route outcome and no fallback.
- **`fetchMedia` (SSRF guard, Review Focus 1).** `http:`/`https:` only;
  injected resolver (system DNS default) checks EVERY resolved address
  — a public/private mix is refused as rebinding — and every redirect
  hop (max 3) re-resolves and re-checks; the request's `lookup` pins
  the checked address so connect never re-resolves. Private =
  loopback, RFC-1918, link-local+metadata, CG-NAT, ULA/site-local,
  reserved/doc ranges and the v6 mapped/compatible/NAT64 forms, unless
  `allowPrivate`. The other v6 transition prefixes that embed a v4 —
  6to4 `2002::/16` (RFC 3056) and Teredo `2001:0000::/32` (RFC 4380) —
  are refused wholesale rather than decoded. 20 MB cap enforced on
  `content-length` AND mid-stream
  (the body streams; the byte after the cap aborts — never buffered
  unbounded); 15 s total deadline across hops. Aborting destroys the
  response stream once headers arrived (the request itself only
  pre-response): it tears down the connection without leaving a
  parser/socket race on late bytes — and keeps msw's mock socket
  assertion-free in tests. `Accept-Encoding: identity` is sent, but a
  gzip reply is still decoded defensively. Bytes are returned to the
  caller only; the URL, never the bytes, may appear in errors/logs.
- **`media:` config.** Top-level `media: {fetch, allow_private}`
  (`gateway.schema.ts` strictObject) → `GatewayConfig.media`
  (optional so tests can build configs field by field; loaders always
  set it). `MEDIA_FETCH` / `MEDIA_ALLOW_PRIVATE` env vars win over the
  YAML keys in both loaders; defaults `fetch:true`,
  `allow_private:false`. `MEDIA_DEFAULTS` in `media-inline.ts` covers
  hand-built configs in tests.
- **Ambiguities resolved.** (a) The responses decoder's
  `unsupported_image_url` refusal (a Task-3 interim guard) pinned the
  same class of placeholder behaviour as OpenAI's `[Image: <url>]` —
  the §3.2.2 decode table replaces both, so its test changed the same
  way D5 pre-approves, asserting decode-to-url-image as exactly as the
  old test asserted the 400. (b) `GatewayConfig.media` is optional
  rather than required: existing tests build `GatewayConfig` literals
  field by field, and the loaders always produce the block anyway.
  (c) msw intercepts `http.request` only when it is called as a module
  property — media-fetch keeps `http.request`/`https.request`
  namespace calls (a destructured `import { request }` captured the
  pre-patch original and bypassed every handler). (d) `file_id` /
  `input_file.file_id` are stored-file references the proxy cannot
  resolve — refused loudly rather than silently dropped.
- **Files outside the Files block:**
  `src/transformers/adapters/index.ts` (aggregates the five adapters'
  `MEDIA_SUPPORT` into the provider-keyed record the services read),
  `src/transformers/index.ts` (re-exports `MEDIA_SUPPORT` beside
  `adapters` for the services),
  `src/services/stream-attempt.ts` (the streaming encode site —
  `attemptStreamTarget` is shared by `chat-stream.service.ts` and
  `canonical-stream.service.ts`, so the one `inlineMediaForTarget`
  call covers both stream paths),
  `src/transformers/adapters/anthropic.adapter.test.ts`,
  `src/transformers/adapters/openai.adapter.test.ts`,
  `src/transformers/adapters/gemini.adapter.test.ts`,
  `src/transformers/adapters/ollama.adapter.test.ts`,
  `src/transformers/adapters/responses.adapter.test.ts` (Step 1's
  per-adapter decode/encode cases; the Files block names no test files
  but Step 1 requires them),
  `src/config/yaml-config.test.ts` (covers the new `media:` section:
  keys map, defaults, env wins, unknown keys rejected),
  `.env.example` (documents `MEDIA_FETCH` / `MEDIA_ALLOW_PRIVATE` beside
  the other env keys).
- **Live check.** `npx ts-node src/index.ts` (env mode, ollama target,
  `MEDIA_ALLOW_PRIVATE=true`) + a local stub serving `/api/chat` and a
  PNG: an OpenAI-dialect `image_url` http URL was fetched and reached
  the upstream as Ollama `images[]` base64; a `file` PDF to the same
  target returned a 400 `invalid_request_error` naming
  `messages[0].content[0]` and the target (request/response in the PR).

## v1.5 Task 7 — images in tool messages (spec §3.2.1, §3.2.2; E14)

- **Canonical home, no schema change.** Tool messages already carry
  `content: string | CanonicalContentPart[]` (Task 2). Decoders now
  return the parts array instead of flattening to text when the wire
  carries media; text-only results keep decoding to the plain string
  they always did (byte-identical round-trips for the common path).
- **Anthropic** (`src/transformers/adapters/anthropic.messages.ts`).
  `tool_result.content` arrays decode block by block: text blocks
  become text parts, image blocks become image parts via
  `imageSourceToPart` (shared with user-message decode; base64 and
  `url` sources both). Content with no image blocks still joins to a
  string; any other block type (document, tool_reference, …) stays a
  400 naming the type — tool messages carry text and image parts
  only, per §3.2.1 and the Task 6 owner note. Encode was already
  generic (`toToolResultBlock` routes through
  `convertToAnthropicContent`, which emits image blocks). Nested
  `cache_control` hints keep the existing convention — promoted to
  the tool message's `cache` when on text blocks (`toolResultHint`),
  noted `cache_control_dropped` otherwise.
- **Responses** (`src/transformers/adapters/responses.items.ts`).
  `function_call_output.output`/`custom_tool_call_output.output`
  arrays decode `input_text`/`output_text` → text parts and
  `input_image` → image parts (`toCanonicalImage` — data URLs decode
  to bytes, remote URLs stay URLs). `input_file` is a loud 400 naming
  the part and path — documents have no canonical slot on a tool
  message (previously it dropped with a note; refusing is the §3.2.2
  direction for real content). Unknown part types keep the noted
  drop. Encode (`toToolOutput`): text-only output keeps the plain
  string form; an image part switches `output` to the documented
  array of `input_text`/`input_image` items
  (`image_url` data URL or remote URL, `detail: "auto"`), matching
  `ResponseFunctionCallOutputItemList`
  (https://platform.openai.com/docs/api-reference/responses/create).
  A `document` part reaching the encoder is a 400.
  `MEDIA_SUPPORT.responses.toolMessageImages: true`.
- **Gemini** (`src/transformers/adapters/gemini.tools.ts`,
  `src/types/gemini.types.ts`). `functionResponse.parts` (new
  `GeminiFunctionResponseMediaPart` type — `inlineData`/`fileData`
  with `displayName`, `mediaProcessing` tolerated) decodes image
  media to image parts appended after the response text; non-image
  mimes are a 400 naming the mime and call. `{"$ref": displayName}`
  subobjects inside `functionResponse.response` are stripped before
  textification — they point at the media parts, so leaving them
  would duplicate the media as pointer text; the `{content}` unwrap
  and JSON-stringify text semantics are otherwise unchanged.
  `toolResultResponse` (encode) now throws on media parts instead of
  filtering them out. `MEDIA_SUPPORT.gemini.toolMessageImages` stays
  **false**: multimodal function responses are documented for the
  Gemini 3 series only
  (https://ai.google.dev/gemini-api/docs/function-calling#multimodal);
  decoding is honest (a Gemini source can send them), but re-encoding
  to a Gemini target is not a documented standard-endpoint
  capability — media-inline refuses with path + target instead of
  forwarding blindly. A Gemini 3 target can flip the flag later.
- **OpenAI** (`src/transformers/adapters/openai.adapter.ts`).
  `image_url` parts in tool messages already decoded through the
  shared content-part path; the encoder previously flattened any
  tool-message parts array to text (or `""`) — now a media part
  reaching the encoder is a `ValidationError`. `toolMessageImages`
  stays false: `ChatCompletionToolMessageParam` content is text
  parts only
  (https://platform.openai.com/docs/api-reference/chat/create).
- **Ollama** (`src/transformers/adapters/ollama.adapter.ts`).
  `toolMessageImages` stays false — `images` is a message-level
  base64-only slot with no documented placement on tool messages
  (https://docs.ollama.com/api/chat); the encoder would otherwise
  have emitted `images[]` on a `tool` message. Now a media part
  reaching encode is a `ValidationError`.
- **`src/services/media-inline.ts`.** The Task-6 refusal check is
  the enforcement point — `role === "tool"` image parts hit
  `Unsupported media at messages[i].content[j] for target "<name>"`
  when `toolMessageImages` is false; encoder refusals above are
  defence-in-depth for direct adapter use.
- **Ambiguities resolved.** (a) Responses `input_file` in tool
  output: refused (400) rather than note-dropped — real content,
  no canonical slot; text-only array outputs still decode to a
  string. (b) Gemini `$ref` pointers: stripped from the text rather
  than surfaced as pointer strings — the referenced media decode to
  image parts in order. (c) Gemini target support: refused per the
  Gemini-3-only doc status, decode implemented so Gemini→other
  translations carry the media. (d) Anthropic non-text/non-image
  tool_result blocks (e.g. `tool_reference`, seen in Claude Code's
  media recording) keep their 400 — no canonical equivalent yet.
- **Files outside the Files block:**
  `src/transformers/adapters/gemini.tools.ts` (functionResponse
  decode/encode lives here, not in gemini.adapter.ts),
  `src/types/gemini.types.ts` (`GeminiFunctionResponse.parts` wire
  type — Task 7 needs the field to decode it),
  `src/transformers/adapters/responses.adapter.ts` (`MEDIA_SUPPORT`
  value flip),
  `src/transformers/adapters/anthropic.adapter.test.ts`,
  `src/transformers/adapters/openai.adapter.test.ts`,
  `src/transformers/adapters/gemini.adapter.test.ts`,
  `src/transformers/adapters/responses.adapter.test.ts`,
  `src/services/media-inline.test.ts` (Step 1's tests; the Files
  block names no test files but the task requires them).
- **Live check.** Real request/response against `npm run dev` with a
  local stub upstream — in the PR body.

## v1.5 Task 8 — same-format pass-through for Anthropic and Chat; `passthrough:` key (spec §3.3, D6)

- **Predicate.** `isPassthrough(source, entry)` is
  `source === entry.type && (entry.type === "responses" ||
  entry.passthrough === true)` — a `type: responses` entry relays
  unconditionally (the v1.4 rule); an `anthropic`/`openai` entry
  relays only when the new `passthrough` key opts it in. The flag
  never crosses formats, and an absent key keeps every same-format
  anthropic/openai route on the canonical path. Task 9's `preset`
  will imply the key when it is absent; this task owns only the key.
- **Schema scope.** `gateway.schema.ts` accepts `passthrough` only
  on `type: anthropic` and `type: openai` provider entries — a
  `responses` entry passes through anyway and no gemini/ollama relay
  exists, so the key on any other type is a startup error naming the
  field (the same strict-schema pattern as `api_key_env`).
- **Request body.** `passthroughTargetBody` is the client's bytes
  with `model` rewritten and the entry's own max-tokens field
  carrying the clamp `maxTokensClampOf` computes: `max_output_tokens`
  (responses), `max_tokens` (anthropic), and on chat whichever of
  `max_completion_tokens`/`max_tokens` the client sent (`max_tokens`
  when neither did). `stream_options.include_usage` and every other
  field relay untouched.
- **Relay refactor.** `passthrough-relay.ts` is now a dialect-neutral
  SSE engine (`relayUpstreamStream` + `RelayDialect`): which events
  carry a restorable `model`, which types are terminal/error, the
  synthesized failure frame and an optional observation decoder come
  from the dialect descriptor. The header relay policy, first-byte
  fallback contract, idle timeout, abort handling, wire tap and
  gzip sniffing are unchanged. `passthrough-dialects.ts` holds the
  three descriptors: responses (the five lifecycle events, bare
  `error`, `response.failed` synthesis — byte-identical to v1.4),
  anthropic (`message.model` restored in `message_start` only,
  `message_stop` terminal, `event: error`, `api_error` frame via the
  adapter's own `fromCanonicalError`), chat (every chunk's `model`
  restored, `data: [DONE]` terminal and verbatim, `{"error":{…}}`
  frames, failure synthesis = the bridged encoder's error line +
  `[DONE]`). Its `failedFrame`s go through each adapter's
  `fromCanonicalError` / `toResponsesResponseObject`, so a mid-flight
  failure reaches the client in exactly the shape the bridged
  encoder emits.
- **Observation.** `PassthroughObservation` gains `events?:
  CanonicalStreamEvent[]`: the anthropic/chat relays feed every
  relayed byte through the source's own stream decoder
  (`createObserver`), so the trace's usage, finish reason and tool
  calls come from the adapter's existing field map — no second
  wire-format field map anywhere. Both decoders hold usage until the
  wire terminator (`message_stop` / `[DONE]`), so a cut stream
  contributes nothing. Responses keeps the v1.4 channel
  (`terminal.response` through `toCanonicalResponse`); unary replies
  of all three dialects decode through `adapters[entry.type]
  .toCanonicalResponse`, wrapped so an unreadable relay body cannot
  fail the response the client already has. Diagnostics run on the
  decoded calls; `markPassthrough` still clears the routing decode's
  notes and removes the `canonical` ring stage.
- **Two engine fixes the dialects exposed.** (a) The drain loop now
  checks the abort signal between SSE blocks — a multi-event
  upstream chunk no longer flushes whole after Ctrl-C (the v1.4
  responses test streams were one block per chunk, so the gap never
  fired). (b) A final SSE event without its blank-line terminator
  (both new fixtures end on a bare `\n`) is classified at EOF — it
  may be the terminal event — instead of relayed unclassified and
  followed by a spurious synthesized failure.
- **count_tokens.** `proxy.service.ts` moves the local count_tokens
  answer behind `planRoute` and calls `passthroughCountTokens`: the
  first plan target that is a same-format pass-through entry WITH a
  count_tokens upstream route (`PROVIDER_ROUTES[entry.type]` —
  anthropic's `POST /v1/messages/count_tokens`, whose `requestPath`
  `adapters/index.ts` now names) gets the body verbatim with `model`
  rewritten and its real count relayed with `x-babelgate-*` headers;
  the first non-relayable target answers the §3.5 chars/4 estimate
  exactly as v1.5 did before this task. Forwarded hops run through
  `attemptTargets`, so the usual fallback contract applies and a
  non-2xx upstream is client-facing. Anthropic count_tokens requests
  carry no trace scope (observeMiddleware opens one only for chat
  routes) — nothing changes there.
- **First-byte rule.** Unchanged: `passthroughStreamAttempt` resolves
  only after the upstream 2xx arrives, so a failure before the first
  client byte falls back to the next target — which bridges through
  canonical when its format differs. After the first byte the relay
  owns the stream: mid-flight failures synthesise the dialect's own
  error frame, never a retry.
- **Ambiguities resolved.** (a) Usage on anthropic/chat streams is
  read from the observer decoder's canonical `usage` event rather
  than a dialect field map — the plan's field names
  (`message_start.usage.input_tokens`, `message_delta.usage
  .output_tokens`, the `choices: []` usage chunk honouring
  `stream_options.include_usage`) are exactly what the existing
  decoders already produce. (b) The anthropic stream encoder's
  message_start `usage` estimate note does not apply on
  pass-through — the upstream's real `message_start` is relayed
  verbatim.
- **Files outside the Files block:**
  `src/services/passthrough-dialects.ts` (new — the three dialect
  descriptors and the task-named `relayAnthropicStream` /
  `relayChatStream` / `relayResponsesStream`; `passthrough.ts` and
  `passthrough-relay.ts` were already at the ~400-line rule-7 cap),
  `src/services/passthrough-trace.ts` (new — the observation→trace
  finishes `finishPassthroughUnary` / `finishPassthroughTrace` and
  their `observeBody` / `observeStreamEvents` helpers, moved
  verbatim out of `passthrough.ts` when this task pushed it past
  the cap; `passthrough-relay.ts` sits at 460 lines — engine +
  header policy + shared types, the split went as far as the
  dialect/relay seam allows),
  `src/routing/registry.ts` (`ProviderEntry.passthrough` — the
  internal type the yaml mapping fills),
  `src/transformers/adapters/index.ts` (anthropic count_tokens route
  `requestPath` points at the real upstream endpoint so a
  pass-through can forward it),
  `tests/mocks/upstreams.ts` (anthropic `/v1/messages/count_tokens`
  mock returning `{input_tokens: 1234}` — required by the no-network
  rule for the new forwarding tests).
- **Live check.** Real request/response against `npm run dev` with a
  local stub upstream — in the PR body.

## v1.5 Task 9 — gaps vocabulary, `patchGaps`, provider presets (spec §3.3, E5, E7, E16)

- **Vocabulary.** `src/config/provider-presets.ts` defines
  `GAPS = ["tool_choice","count_tokens","prompt_cache","url_images",
  "documents","stream_usage"]` and `PROVIDER_PRESETS` for the five
  shim endpoints. `gaps:`/`preset:` validate in
  `gateway.schema.ts`; `yaml-config.ts` merges each preset
  (type/base_url/api_key_env/gaps) and lets every explicit key
  override it — `gaps:` replaces the preset's whole list, and a
  preset implies `passthrough: true` when the key is absent (D6).
  `gaps` is valid only on `anthropic`/`openai` entries (the only
  formats with a shim); an `api_key_env` stays required unless the
  type is `ollama` or the preset declares a keyless endpoint —
  `ollama-anthropic` and `lmstudio-anthropic` are the two keyless
  ones. An unknown `preset` fails at config load as an ordinary
  schema error.
- **Preset values (each cites its provider docs; `verified` is the
  check date):**
  - `ollama-anthropic` → `http://localhost:11434`, gaps
    `count_tokens`, `url_images`, `documents` — from E16's measured
    probe (Ollama 0.40.11, `probe-ollama-anthropic.sh`, 2026-11-16):
    count_tokens 404, url image 400. `documents` is the deliberate
    decision E16 asked for: a base64 document returned 200 on a
    text model, which is "accepted, not supported" — it may be
    silently dropped, so the preset refuses documents in the
    client's dialect instead. `tool_choice` (`any` → 200,
    `stop_reason=tool_use`), `prompt_cache` (`cache_control`
    accepted) and `stream_usage` (usage rides the stream) measured
    working and are not declared.
    Docs: https://docs.ollama.com/api/anthropic-compatibility
  - `lmstudio-anthropic` → `http://localhost:1234`, gaps
    `count_tokens`, `prompt_cache`, `url_images`, `documents` — the
    docs list exactly one endpoint (`POST /v1/messages`) with text,
    streaming and `tool_choice` examples; nothing else is
    documented, so the four unproven gaps are declared (each fix is
    honest: local estimate, strip with note, fetch+inline, refuse).
    Docs: https://lmstudio.ai/docs/developer/anthropic-compat
    (verified 2026-11-17)
  - `deepseek-anthropic` → `https://api.deepseek.com/anthropic`,
    `DEEPSEEK_API_KEY`, gaps `count_tokens`, `prompt_cache` — the
    published compatibility table lists `cache_control` as Ignored
    on every block kind and no count_tokens endpoint exists;
    `tool_choice` (all four values), `source.type:"url"` images,
    `document` blocks (`file`/`text` sources) and streamed usage
    are documented supported.
    Docs: https://api-docs.deepseek.com/guides/anthropic_api
    (verified 2026-11-17)
  - `glm-anthropic` → `https://api.z.ai/api/anthropic`,
    `ZAI_API_KEY`, gaps `count_tokens`, `prompt_cache`,
    `url_images`, `documents` — the docs describe the coding
    endpoint for Claude Code-style clients but publish no
    field-level compatibility table and no count_tokens endpoint,
    so the four unproven gaps are declared.
    Docs: https://docs.z.ai/devpack/tool/others
    (verified 2026-11-17)
  - `kimi-anthropic` → `https://api.moonshot.ai/anthropic`,
    `MOONSHOT_API_KEY`, gaps `count_tokens`, `prompt_cache`,
    `url_images`, `documents` — the Messages schema accepts only
    `ms://<file_id>` image URLs (no http(s) URLs), documents
    in-`messages` `cache_control` markers being ignored, defines no
    `document` block, and serves no count_tokens endpoint;
    `tool_choice` and streaming are documented.
    Docs: https://platform.kimi.ai/docs/api/messages
    (verified 2026-11-17)
- **`patchGaps` lives in each pass-through-capable adapter**
  (`anthropic.adapter.ts`, `openai.adapter.ts`): format knowledge
  only — strips `tool_choice` (`tool_choice_dropped` note unless
  the choice is the bare API default), strips `cache_control`
  (one `cache_control_dropped` note per stripped position),
  refuses document blocks with a `ValidationError` naming the
  block's JSON path (400 in the source's dialect), reports
  url-bearing image leaves as `needsMedia` JSON paths, and — on
  the chat format — sets `stream_options.include_usage` for the
  `stream_usage` gap. The service runs it twice: pass one
  strips/refuses and collects `needsMedia`; `applyGapFixes` fetches
  each leaf through media-fetch's SSRF guard, writes a
  `{data, mimeType}` placeholder and pass two renders it in the
  format's own inline shape (`{type:"base64",…}` source /
  `data:` `image_url`), adding a `url_image_inlined` note — so
  format knowledge never leaves the adapter. The input body is
  never mutated.
- **Fixes outside the body.** A `count_tokens` gap suppresses the
  count_tokens forward in `passthroughCountTokens` — proxy.service's
  §3.5 chars/4 estimate answers with the estimate header and a
  `count_tokens_estimated` note (E5's mechanism). A `stream_usage`
  gap whose upstream still sends no usage estimates input/output
  with `estimateInputTokens`/`estimateOutputTokens` at
  `finishPassthroughTrace`, sets `costEstimated` and adds a
  `usage_estimated` note. `markPassthrough` now sweeps only
  decode-stage notes — gap fixes record with stage "encode" and
  survive on the trace.
- **Ambiguities resolved.** (a) `tool_choice`'s "required/named"
  note covers every non-default choice, including `none` —
  dropping `none` would silently re-enable tool use. (b)
  `prompt_cache` strips `cache_control` from nested positions only —
  every path except the top-level `cache_control` key, which stays
  in the body untouched with no note. The earlier reasoning
  (Anthropic clients never send a top-level marker, so a recursive
  strip was safe) was wrong for Kimi, whose documented extension IS
  the request-level field: Kimi's schema honours a top-level
  `cache_control` while markers inside `messages` are ignored
  (https://platform.kimi.ai/docs/api/messages, read 2026-11-17).
  Recorded per owner decision in chat 2026-11-17; covered by
  "cache_control stripped with note" and "top-level cache_control
  survives the prompt_cache gap" in
  `src/services/gap-fixes.test.ts`. (c) The `needsMedia` second
  pass renders the placeholder, which keeps the byte-destination
  knowledge in the adapter; `applyGapFixes` never learns a format
  shape.
  (d) A preset's `passthrough` implication honours an explicit
  `passthrough: false` — explicit keys always win.
- **Files outside the Files block:**
  `src/routing/registry.ts` (`ProviderEntry.gaps`/`preset` — the
  internal fields the yaml mapping fills),
  `src/transformers/adapters/index.ts` (`PATCH_GAPS` registry
  beside `MEDIA_SUPPORT`),
  `src/transformers/index.ts` (re-exports `PATCH_GAPS`),
  `src/services/passthrough-trace.ts` (`stream_usage` estimate and
  the note sweep — the trace finish is the only place reply-side
  usage lands).
- **Live check.** Real request/response against `npm run dev`
  with a local stub upstream — in the PR body.

## v1.5 Task 9 follow-up — measured `lmstudio-anthropic` gaps; `probe-anthropic-shim.sh` (2026-11-18)

Off-plan follow-up to Task 9 (PR #127), owner-approved in chat
2026-11-18: replace the docs-derived `lmstudio-anthropic` gap list with
the measured one, and commit the probe script that produced it.

- **Probe.** `scripts/gates/probe-anthropic-shim.sh` (new; the
  conductor's `tmp/` staging copy committed unchanged except one header
  line — it generalizes `probe-ollama-anthropic.sh` for any
  Anthropic-compatible endpoint: `BASE` and `MODEL` required, `API_KEY`
  optional). Run by the conductor on 2026-11-18 as
  `BASE=http://localhost:1234 MODEL=<model> scripts/gates/probe-anthropic-shim.sh`
  against LM Studio's headless server (`POST /v1/messages`), two
  models: `ibm/granite-4-micro` (3B, text-only) and `qwen/qwen3-vl-8b`
  (vision). Shape-only output — `<probe> <HTTP status> <shape>` lines:
  error types and truncated error messages, content-block types, usage
  key names, SSE event names; never prompt bodies, completions or
  keys. Raw output (gitignored):
  `tmp/probe-lmstudio-granite-4-micro.txt`,
  `tmp/probe-lmstudio-vision.txt`.
- **Result table** ("same" = identical shape on both models):

  | probe | granite-4-micro | qwen3-vl-8b |
  |---|---|---|
  | baseline | 200 ok | same |
  | tool_choice_any | 200, plain text, `stop_reason=max_tokens` (full 256-token budget), no `tool_use` | same |
  | tool_choice_none | 200, text | same |
  | count_tokens | HTTP 200, body error "Unexpected endpoint or method. (POST /v1/messages/count_tokens)" | same |
  | cache_control_system | 200 | same |
  | cache_control_toplevel | 200 | same |
  | url_image | 400 invalid_request_error "model does not support vision" (base64 refused identically → model-caused, inconclusive) | 200 — the URL was fetched and used (a follow-up question about https://httpbin.org/image/png, a pig, answered "Pig") |
  | pdf_base64 | 400 invalid_request_error `request.messages.0.content.0.type: Invalid discriminator value. Expected 'text' \| 'image' \| 'tool_result'` | same |
  | stream_usage | 200; `message_start.usage` and `message_delta.usage` both `input_tokens,output_tokens,cache_read_input_tokens` | same |

- **What each verdict changes** in the preset
  (`src/config/provider-presets.ts` — gaps now
  `["count_tokens","documents","tool_choice"]`, `verified` now
  2026-11-18):
  - `count_tokens` stays declared: LM Studio answers the route HTTP
    200 with a body error, so the §3.5 local-estimate fix still
    applies.
  - `documents` stays declared: the `document` block type is rejected
    outright (400), not "accepted, maybe silently dropped" as on
    Ollama — the error also pins the accepted user-content block
    types: `text`, `image`, `tool_result`.
  - `prompt_cache` removed: `cache_control` was accepted on a system
    block and at the top level on both models, so the strip-with-note
    fix is no longer needed.
  - `url_images` removed: qwen3-vl-8b fetched the `source.type:"url"`
    image and answered a question about its content, so the endpoint
    does the fetch itself; granite's 400 was the model's ("model does
    not support vision" — a base64 image was refused identically), not
    the endpoint's.
  - `tool_choice` declared: `{type:"any"}` with a tool defined
    returned plain text on both models — LM Studio appears to ignore
    the field. Fix: field dropped with a `tool_choice_dropped` note,
    Task 9's mechanism.
  - `stream_usage` was never declared; confirmed: usage rides
    `message_start` and `message_delta` on the documented message_*
    events.
- **Caveats.**
  - `tool_choice` is "probable", not proven: both models answered
    `tool_choice:{type:"any"}` with plain text. The probe cannot
    distinguish "the endpoint dropped the field" from "the model
    cannot be made to call a tool"; either way the client's
    `tool_choice` is not honoured, so the gap is declared.
  - `cache_control` was accepted, but whether LM Studio actually
    caches is unknown: usage only ever shows
    `cache_read_input_tokens`, never `cache_creation_input_tokens`.
  - granite-4-micro is text-only, so its image 400s are model-caused;
    the `url_images` verdict rests on qwen3-vl-8b. The `documents` 400
    is a schema rejection before the model runs, so it holds for both.
  - Single run on one LM Studio build; a different version or a model
    with real tool support may behave differently.
- **Files block:** `src/config/provider-presets.ts`,
  `src/services/gap-fixes.test.ts`,
  `scripts/gates/probe-anthropic-shim.sh`, `docs/decisions.md`.
  Files outside the Files block: none.

## v1.5 Task 9 follow-up — measured `glm-anthropic` gaps; `semantic-check-shim.sh` (2026-11-18)

Off-plan follow-up to Task 9 (PR #127) and the LM Studio follow-up
(PR #128), owner-approved in chat 2026-11-18 ("merged continue", after
the probe results below were reviewed): replace the docs-derived
`glm-anthropic` gap list with the measured one, and commit the
semantic check that produced part of the evidence.

- **Correction.** The preset comment called
  `https://api.z.ai/api/anthropic` "the GLM Coding Plan endpoint";
  z.ai's own key-management page
  (https://docs.z.ai/devpack/notice/api-key-management.md) lists it as
  the general Anthropic Messages endpoint for standard
  (non-Coding-Plan) keys, and the probes ran on a standard free-tier
  key (pricing: https://docs.z.ai/guides/overview/pricing.md).
- **Probes.** `scripts/gates/probe-anthropic-shim.sh` (committed in
  PR #128) plus `scripts/gates/semantic-check-shim.sh` (new; the
  conductor's `tmp/` staging copy committed unchanged except one
  header line — where the probe prints response shapes, the semantic
  check asks questions only the real content can answer, to tell
  "used" from "silently dropped"). Run by the conductor on
  2026-11-18 as
  `BASE=https://api.z.ai/api/anthropic MODEL=<model> API_KEY=<key> scripts/gates/probe-anthropic-shim.sh`
  and the same env against `scripts/gates/semantic-check-shim.sh`,
  three models: `GLM-4.5-Flash` and `GLM-4.7-Flash` (text-only),
  `GLM-4.6V-Flash` (vision). Raw output (gitignored):
  `tmp/probe-glm-45.txt`, `tmp/semantic-glm-47.txt`.
- **Result table** (`529` = `overloaded_error` [1305]; the free tier
  returned it intermittently, and `GLM-4.6V-Flash` returned it on
  every probe except `count_tokens` even after retries, so the vision
  column has no data):

  | probe | GLM-4.5-Flash | GLM-4.7-Flash | GLM-4.6V-Flash |
  |---|---|---|---|
  | baseline | 200, `thinking` block | 200 (intermittent 529s) | 529 |
  | tool_choice_any | 200, thinking+text, `stop_reason=end_turn`, no `tool_use` | 529 | 529 |
  | count_tokens | 200 `{"input_tokens":0}` | same | same (the only probe it answered) |
  | cache_control_system | 200 | 200 | 529 |
  | cache_control_toplevel | 200 | 200 | 529 |
  | url_image | 200 | 200; semantic check answered "Panda" for httpbin's pig PNG — a guess (text-only model) | 529 |
  | pdf_base64 | 200 | 200; semantic check: "I am unable to read the contents of the link provided ... signed link with an expiration time" | 529 |
  | stream_usage | 200; events `message_start,ping,content_block_start,content_block_delta,content_block_stop,message_delta,message_stop`; `message_start.usage=input_tokens,output_tokens`; `message_delta.usage=input_tokens,output_tokens,cache_read_input_tokens,server_tool_use,service_tier` | — | 529 |

  Quoted lines from the raw output (`tmp/probe-glm-45.txt`,
  `tmp/semantic-glm-47.txt`):
  - `count_tokens 200 ok keys=input_tokens input_tokens=0`
  - `tool_choice_any 200 ok content_types=thinking,text stop_reason=end_turn usage_keys=input_tokens,output_tokens,cache_read_input_tokens,server_tool_use,service_tier`
  - `url_image 200 answer="Panda"`
  - `pdf_text 200 answer="I am unable to read the contents of the link provided. The URL contains a signed link with an expiration time, and I cannot access the internet to retrieve the "`
- **What each verdict changes** in the preset
  (`src/config/provider-presets.ts` — gaps now
  `["count_tokens","documents","tool_choice","url_images"]`,
  `verified` now 2026-11-18):
  - `count_tokens` stays declared: the endpoint answers HTTP 200 with
    `{"input_tokens":0}` on all three models — answered without a
    model call, always 0. A client would trust a wrong number, so the
    §3.5 local-estimate fix still applies.
  - `documents` stays declared: a base64 `document` block returned
    200 on `GLM-4.7-Flash`, but the semantic check shows the endpoint
    turns the PDF into a signed URL the model cannot open ("I am
    unable to read the contents of the link provided"). Accepted but
    unusable — refusing in the client's dialect beats a silent
    failure. Not tested on the vision model.
  - `prompt_cache` removed: `cache_control` on a system block and at
    the top level returned 200 on `GLM-4.7-Flash` and `GLM-4.5-Flash`
    — accepted, not a gap.
  - `tool_choice` declared (probable): `{type:"any"}` with a tool
    defined returned 200 with thinking + text,
    `stop_reason:end_turn`, no `tool_use` block on `GLM-4.5-Flash`.
    Fix: field dropped with a `tool_choice_dropped` note, Task 9's
    mechanism.
  - `url_images` stays declared: accepted (200 on both text models)
    but unproven — `GLM-4.7-Flash` answered "Panda" for httpbin's pig
    PNG (a guess; a text-only model cannot have used the image) and
    the vision model never answered. Retest on `GLM-4.6V-Flash` when
    capacity allows.
  - `stream_usage` was never declared; confirmed: usage rides
    `message_start` and `message_delta` on the standard message_*
    events.
- **Caveats.**
  - The free tier is saturated: intermittent 529 `overloaded_error`
    ([1305]); `GLM-4.6V-Flash` returned 529 on every probe except
    `count_tokens`, even after retries, so it contributed no data.
  - `tool_choice` is "probable", not proven: the probe cannot
    distinguish "the endpoint dropped the field" from "the model
    cannot be made to call a tool"; the `GLM-4.7-Flash` baseline was
    overloaded, so the verdict rests on `GLM-4.5-Flash`.
  - `prompt_cache` was removed on acceptance only: whether z.ai
    actually caches is unproven — usage shows
    `cache_read_input_tokens` but never `cache_creation_input_tokens`.
  - `GLM-4.5-Flash` emits `thinking` content blocks by default
    (reasoning on): not a gap; noted for Task 4's reasoning handling
    only.
  - The probe key was a throwaway free-tier key; single run on
    2026-11-18. Paid tiers or other GLM models may behave
    differently.
- **Files block:** `src/config/provider-presets.ts`,
  `src/services/gap-fixes.test.ts`,
  `scripts/gates/semantic-check-shim.sh`, `docs/decisions.md`.
  Files outside the Files block: none.
## v1.5 Task 9 follow-up — `tool_choice` gap keeps `{type:"none"}`; proven `tool_choice` results (2026-11-18)

Off-plan follow-up to Task 9 (PR #127) and its two measured follow-ups
(PRs #128, #129), stacked on `v1.5/glm-preset-measured`. Owner decision
in chat 2026-11-18 ("follow your reco" → option A below; option B was
offered and not chosen): the `tool_choice` gap fix must not delete
`{type:"none"}`.

- **Reversal.** Task 9's ambiguity (a) — "`none` earns the
  `tool_choice_dropped` note because dropping it would silently
  re-enable tool use" — is still true for `any`/named (a dropped
  forced or named choice reverts to the `auto` default and re-enables
  the call the client asked to force), but it is wrong for `none` on
  endpoints that honour it: deleting `none` silently re-enables tool
  use there, and sending `none` is never worse than deleting it on
  endpoints that ignore it (GLM ignores it anyway — table below). The
  fix is now: `{type:"none"}` / `"none"` stays in the body with no
  note; the bare API default (`{type:"auto"}` / `"auto"`) is deleted
  silently, as before; every other choice (`any`, `tool`/named,
  `auto` with extra keys, `required`, `{type:"function"}`) is deleted
  with one `tool_choice_dropped` note at path `tool_choice`, as
  before. The OpenAI `patchGaps` gets the same rule for Chat
  Completions values — same gap name, same meaning, no provider
  checks.
- **Probe.** `scripts/gates/tool-check-shim.sh` (new; the conductor's
  `tmp/` staging copy committed unchanged except one header line — it
  complements `probe-anthropic-shim.sh`, which prints shapes, while
  this measures whether the upstream honours `tool_choice`: a control
  plus `any`/named/`none` requests). Run by the conductor on
  2026-11-18 as
  `BASE=http://localhost:1234 MODEL=qwen/qwen3-vl-8b scripts/gates/tool-check-shim.sh`
  (two runs: the first at the default `MAX_TOKENS=1024`, then
  `MAX_TOKENS=200 TIMEOUT_S=400 ONLY="any_say_hi named"` after the two
  forced requests timed out at curl level) and
  `BASE=https://api.z.ai/api/anthropic MODEL=GLM-4.5-Flash API_KEY=<key> scripts/gates/tool-check-shim.sh`.
  Shape-only output — block types, tool names, `stop_reason`; never
  completions or keys. Raw output (gitignored):
  `tmp/tool-lmstudio.txt`, `tmp/tool-lmstudio-forced.txt`,
  `tmp/tool-glm-45.txt`.
- **Result table** (control = "What time is it? Use the tool." with a
  `get_time` tool and no `tool_choice`):

  | request | LM Studio `qwen/qwen3-vl-8b` | z.ai `GLM-4.5-Flash` (standard free-tier key) |
  |---|---|---|
  | direct (control) | `tool_use=get_time` | `tool_use=get_time` |
  | `any` ("Say hi.") | text only, no `tool_use` (stop `max_tokens`, 200 tokens) | text only, no `tool_use` (`end_turn`) |
  | named `get_time` ("Say hi.") | text only, no `tool_use` | text only, no `tool_use` |
  | `none` + direct question | text only, no `tool_use` → HONOURED | `tool_use=get_time` → IGNORED |

  Quoted lines from the raw output:
  - `tmp/tool-lmstudio.txt` (`max_tokens=1024`,
    2026-11-18T10:55:38Z):
    `direct 200 blocks=tool_use tool_use=get_time stop_reason=tool_use`,
    `any_say_hi curl-failed`, `named curl-failed`,
    `none_direct 200 blocks=text tool_use=NONE stop_reason=end_turn`
  - `tmp/tool-lmstudio-forced.txt` (`max_tokens=200`,
    2026-11-18T12:52:31Z):
    `any_say_hi 200 blocks=text tool_use=NONE stop_reason=max_tokens`,
    `named 200 blocks=text tool_use=NONE stop_reason=max_tokens`
  - `tmp/tool-glm-45.txt` (`max_tokens=1024`,
    2026-11-18T13:15:49Z):
    `direct 200 blocks=thinking,text,tool_use tool_use=get_time stop_reason=tool_use`,
    `any_say_hi 200 blocks=thinking,text tool_use=NONE stop_reason=end_turn`,
    `named 200 blocks=thinking,text tool_use=NONE stop_reason=end_turn`,
    `none_direct 200 blocks=thinking,text,tool_use tool_use=get_time stop_reason=tool_use`
- **What it changes.** `tool_choice` is now PROVEN on both presets:
  the control passed (each model can call tools), and the forced/named
  requests still returned plain text, so the field is ignored — the
  earlier "probable, not proven" caveat is resolved. The gap stays
  declared on both presets; the `lmstudio-anthropic` and
  `glm-anthropic` comments now say proven and record that `none` is
  honoured by LM Studio and ignored by GLM. Both adapters' `patchGaps`
  keep `none` in the body so an upstream that honours it (LM Studio)
  sees the client's suppression.
- **Option B (considered, not done).** A separate `tool_choice_none`
  gap whose fix strips `tools` when the client asks for `none` —
  considered and not done by the owner (owner decision in chat
  2026-11-18, option A chosen).
- **Files block:** `src/transformers/adapters/anthropic.adapter.ts`,
  `src/transformers/adapters/openai.adapter.ts`,
  `src/config/provider-presets.ts`, `src/services/gap-fixes.test.ts`,
  `scripts/gates/tool-check-shim.sh`, `docs/decisions.md`.
  Files outside the Files block: none.

## conductor tooling — judge files-block matches bare root files (2026-11-18)

Conductor tooling, owner-reviewed — no plan task or Files block applies, so
the changed files are listed here by full path:

- **Files outside the Files block:**
  - `scripts/conductor/judge-checks.ts` — `filesBlockPatterns` resolved a
    bare file name only against "the nearest full path before it on the
    line", so Task 11's Files line ("`scripts/check.sh`, `package.json`,
    `.gitignore`, `README.md`") made the root `package.json` read as
    `scripts/package.json` and falsely FLAGged `files-block`/`owner-gate`
    on a legitimate in-block diff. A bare name now also matches the repo
    root, and root-looking names (leading dot, or
    .json/.md/.yaml/.yml/.toml/.sh) match in any directory.
  - `scripts/conductor/judge.test.ts` — regression case "bare root files
    after a full path match the Files block" built from the Task 11 Files
    line; asserts `files-block` PASS and that `owner-gate` still FLAGs
    `package.json` (the flag is for the conductor to read, not to
    disappear).
- Trade-off recorded in the code comment: over-matching is deliberate — a
  missed FLAG on a same-named file in another directory is far less
  harmful than a false FLAG on every task whose Files line mixes full
  paths and bare root files.

## v1.5 Task 11 — generated compatibility matrix (spec §3.4)

- **Files outside the Files block:**
  - `tests/mocks/upstreams.ts`: the URL-image cells need a media host
    for `media-fetch` to hit — added `MEDIA_URL`/`MEDIA_PNG_B64` and a
    matching msw handler per the standing "mock new upstream behaviour
    in tests/mocks/upstreams.ts" rule. The URL is a public-IP literal
    (`http://93.184.216.34/pic.png`): `isIP` skips name resolution
    entirely, so the SSRF guard still runs but no DNS lookup leaves
    the box and msw intercepts the HTTP hop (`npm test` stays
    offline).
  - `tests/integration/matrix-features.test.ts` (new): home of the
    five new feature describes (reasoning, URL image, document,
    tool-result image, pass-through). The task's "(record cells; add
    … cases)" also required the `recordMatrixCell` calls to land in
    `pairs.test.ts`/`stream-pairs.test.ts`, which they did; putting
    ~430 more lines of new cases there too would push both files
    further past the ~400-line single-purpose rule, so the cases live
    in their own file beside them.
- **Interface deviation:** the plan names `vitest.config.ts`
  (`globalTeardown`), but vitest 3.2.4 has no `globalTeardown` option —
  `globalSetup` is the only hook, and its module's `teardown` export
  is vitest's run-once-after-tests hook (verified against
  `node_modules/vitest`'s `loadGlobalSetupFiles`). So the config holds
  `globalSetup: "tests/matrix/matrix-report.ts"`; that module's
  `setup` wipes `.out/` before workers and `teardown` merges the
  workers' `cells-<pid>-<worker>.jsonl` files (recorded per process
  because cells are recorded inside test workers) into
  `.out/matrix.json` after the suite — the interface's "teardown
  writes `tests/matrix/.out/matrix.json`" is honoured.
- **`--check` compares cells, not bytes:** the committed
  `docs/compatibility.md` is re-parsed into cells and compared to the
  report's cells; a badge/link/title refresh ("header-only change")
  can't fail CI, matching the spec's "a new client release never
  makes main's CI red by itself". A cell difference exits 1 with a
  unified diff of committed vs regenerated.
- **Cell vocabulary chosen:** `note` = works with a caveat,
  `fail` = the dialect cannot express it or the target refuses it.
  Notes: `no_signature` (Chat/Ollama clients get reasoning text but no
  signature round trip — conductor's call b), `inlined` (byte-only
  Ollama target: URL fetched and inlined), `canonical` (pass-through
  cell on a cross-format pair — served by the canonical path).
  Fails: `no url field`, `no document field`, `no tool-image field`
  (source dialect can't express), `no document target`,
  `no tool-image target` (400 refusal naming the field),
  `no passthrough` (Gemini/Ollama have no same-format shim — the
  schema rejects `passthrough: true` there).
- **Wire-format evidence:** every request shape reuses the dialect
  fields the adapters already document (OpenAI `image_url`/`file`,
  Anthropic `image`/`document`/`tool_result`, Gemini
  `fileData`/`inlineData`, Responses `input_image`/`input_file`); the
  new msw media handler is a fixed `image/png` GET — the fetch
  mechanism under test, not a provider shape.
- **`stream-pairs.test.ts` recording:** each matrix case records the
  cell(s) it proves — `text` → `plain`/`stream`, the tool cases →
  `tools`/`stream_tools` — so the four baseline features and
  `structured` (pairs.test.ts) come from the existing tests; the
  five new features from `matrix-features.test.ts`.
- **`"na"` cell status (owner-requested, 2026-11-18):** a deliberate
  addition to the plan's `recordMatrixCell` interface — `MatrixStatus`
  is now `"pass" | "note" | "fail" | "na"`, rendered as `n/a <reason>`.
  `na` is used ONLY where the source (client) format cannot express the
  input at all — `no url field` (Ollama's URL-image row: `images` is
  base64-only), `no document field` (Ollama's document row),
  `no tool-image field` (the Gemini and Ollama tool-image rows: no
  media slot in their tool-result shapes). It is not a gateway failure
  and must not read like one on the public page. Cells where the
  gateway receives the input and refuses it stay `fail`
  (`no document target`, `no tool-image target`, `no passthrough`),
  and the cross-format pass-through cells stay `note canonical` — the
  pair is served by the canonical path, which is a caveat, not an
  inexpressible input. `--check` parses and compares `n/a` cells like
  any other status, so a `✗`↔`n/a` drift fails the gate.

## v1.5 Task 10 — embeddings, OpenAI format inbound (spec §3.6)

- **Files outside the Files block:**
  - `tests/mocks/upstreams.ts`: the embeddings upstreams need msw
    handlers — added `EMBED_VECTOR`/`EMBED_PROMPT_TOKENS` and a
    `POST /v1/embeddings` handler on both openai hosts, an
    `/api/embed` handler on the ollama host, and a
    `:batchEmbedContents` branch inside the existing
    `/v1beta/models/*` gemini handler (msw matches it by URL).
    Per the standing "mock new upstream behaviour in
    tests/mocks/upstreams.ts" rule; `npm test` stays offline.
- **No PROVIDER_ROUTES entry — dispatch lives in the route.** The
  task's Files block lists only `src/routes/proxy.ts` and
  `src/routing/detect-source.ts` as modifications, so embeddings
  paths never join the route table: `detect-source.ts` claims
  `/v1/embeddings` and `/embeddings` as `openai` (the source format
  for the error envelope; claimed for every method — a non-POST
  falls through to the normal 404), and `proxy.ts` dispatches POSTs
  on them to `embeddings.service.ts` before `proxyRequest`. The
  consequence: `observe.middleware` scopes only `kind === "chat"`
  routes, so `proxyEmbeddings` creates the request trace itself
  (`clientId` + `traceparent` from the request headers) — the same
  `newTrace` the middleware would have built. `observe/middleware.ts`
  and `src/transformers/adapters/index.ts` stay untouched.
- **`encoding_format` is encoded at the edge for every target.** The
  spec's "encoded by babelgate" is literal: the upstream is always
  asked for float vectors and `float32LeBase64` (explicit
  `Buffer.writeFloatLE`, not platform-endian `Float32Array.buffer`)
  produces the base64 in the client reply. On an `openai` target the
  forwarded body's `encoding_format` is therefore normalized to
  `"float"`; OpenAI's `user` and other extra fields still forward via
  the raw source body (the plan's "forwarded body").
- **Gemini usage is read from `usageMetadata.promptTokenCount` when
  present, estimated when absent.** `batchEmbedContents`'s reply
  (`{embeddings: [{values}], usageMetadata?}`) documents an optional
  `EmbeddingUsageMetadata.promptTokenCount`
  (https://ai.google.dev/api/embeddings) — `decodeResponse` maps it
  when it is a number. Only when the reply omits it do the client
  usage block and the trace's `inputTokens` fall back to the
  per-input chars/4 estimate, with a `usage_estimated` note and
  `costEstimated: true` on the trace. Ollama's `prompt_eval_count`
  and OpenAI's `prompt_tokens` map directly.
- **Tokenized inputs refused.** OpenAI also accepts `input` as
  integer arrays (pre-tokenized); the minimal contract is text only
  (`EmbeddingRequest.input: string[]`), so those are a 400
  `VALIDATION_ERROR`, not silently mishandled.
- **501 for `anthropic`/`responses` targets is thrown inside the
  attempt** (`NotSupportedError` before any upstream call), so it
  obeys chat's rule for transform-layer errors: immediate, no
  fallback — same as `UnsupportedResponseFormatError`. The
  `x-babelgate-attempts` header still reports the attempt count.
- **Embeddings take the normal trace/metrics path**, not
  `incAux` — that counter is for locally answered endpoints
  (models/count_tokens) and its union type stays unchanged.
- **Wire-format evidence:** OpenAI request/response
  (https://platform.openai.com/docs/api-reference/embeddings/create
  and …/embeddings/object), Gemini `batchEmbedContents`
  (https://ai.google.dev/api/embeddings, googleapis
  `generative_service.proto` `BatchEmbedContentsRequest/Response` —
  per-request `model: "models/<m>"` and `outputDimensionality`),
  Ollama `/api/embed` (https://docs.ollama.com/api/embed —
  `dimensions`, `prompt_eval_count`).

## v1.5 Task 12 — weekly client-release replay (spec §3.4, E8)

- **Two runs per client, by the Files block.** The interface names
  `claude-code-edit.sh`/`codex-edit.sh` for the gate run "and records
  each client's requests via `record-shapes.ts`", but the Files block
  modifies neither edit script — they have no recorder hook. So the
  replay runs each client twice weekly: the edit-task gate verbatim
  (`config examples/claude-code-openrouter.yaml` /
  `examples/codex-openrouter.yaml`, the bridge), then a recorded pass
  through `record-claude-code.sh`/`record-codex.sh` (the existing
  record-shapes drivers) pointed at a babelgate `client-replay.sh`
  starts itself — client → record-shapes → babelgate → OpenRouter,
  the same bridge path as the gate. A weekly second run is cheaper
  than an interface change to a tested gate script.
- **Recorded-pass provenance matches each fixture's own run.** Codex
  records with `--model qwen/qwen3-coder` and no `--catalog`/`--effort`
  (fallback metadata) — the exact invocation that produced
  `tests/fixtures/codex/recording.jsonl`; the catalog's apply_patch
  shape would show as "added" against it. Claude records in `thinking`
  mode, matching `tests/fixtures/recordings/
  claude-code-thinking.jsonl`. Through the bridge the upstream can't
  return thinking blocks, so `thinking`/`signature` shapes may show as
  *removed* — removals never fail the diff.
- **`shape-diff.ts` compares shape, not values.** Added/removed sets
  per file: request keys (`request <METHOD> <PATH>`, `query <k>`, and
  every `bodyShape` key path incl. array markers), tool types
  (`type`/`name` verbatim values of `tools[]` elements, nested
  namespace `tools[]` included), input item types (verbatim `type`
  values of `input[]`, `content[]`, `system[]` elements) and SSE
  event types (`sseEvents` keys). Exit 1 on any addition, never on a
  removal. Deliberately excluded: `headerNames` (conditional headers
  like `x-stainless-retry-count` appear only on retried requests — a
  flaky upstream would file a false-positive `client-replay` issue
  weekly), `userAgent`, `status` and all values — a model-slug or
  string-length change is not a shape change.
- **The patch** adds cron `0 6 * * 1`, a `client-replay` job gated
  `if: github.event.schedule == '0 6 * * 1' || github.event_name ==
  'workflow_dispatch'`, and `if: github.event.schedule != '0 6 * * 1'`
  on the existing `live` job — without that guard the Monday cron
  would also run the paid live suite (twice on Mondays); the daily
  `0 3 * * *` cron and `workflow_dispatch` still run it. Dispatch is
  included on `client-replay` so the owner can verify the job after
  applying the patch rather than waiting a week. Job permissions are
  `contents: read` + `issues: write`; the failure step force-creates
  the `client-replay` label, then opens one issue
  (`--body-file tmp/client-replay/summary.md`, title with
  `versions.txt`) only when no open `client-replay` issue exists —
  otherwise a persistent regression files a duplicate every week.
- **Summary contract:** `client-replay.sh` always writes
  `$REPLAY_OUT_DIR/summary.md` (default `tmp/client-replay/`) —
  versions, gate results, full diff output — plus `versions.txt` for
  the issue title, and appends the summary to `$GITHUB_STEP_SUMMARY`
  when set. Exit 1 on any gate/record failure or added shape; exit 2
  on usage errors.
- **Offline verification** (recording/network step is the
  conductor's): `shape-diff.test.ts` covers the four pinned cases;
  `client-replay.sh` was exercised end-to-end in the sandbox with
  fake `claude`/`codex` binaries (the `record-claude-code.test.ts`
  technique) — babelgate start, recorder interposition, JSONL
  capture, diff and summary all verified; `git apply --check` passes
  on the patch and the patched `live.yml` parses as YAML with the
  expected jobs/permissions.

## v1.5 Task 13 — supply-chain release patch (spec §3.5)

- **Owner decision (2026-11-18): npm publish and GitHub releases stay
  manual.** The owner publishes to npm and creates GitHub releases by
  hand, never from CI. So spec §3.5's npm provenance and CI-attached
  SBOM are intentionally not delivered; the signed GHCR image is the
  only part that ships. The patch therefore changes only the `docker`
  job — there is no `npm-publish` or `release` job, no `NPM_TOKEN`, and
  no `gh release create` in CI. (An earlier version of the patch added
  those jobs; the owner overrode the Task 13 interface and the fix
  round removed them.)
- **Why provenance is dropped, not relocated.** `npm publish
  --provenance` mints a Sigstore bundle from the publishing job's OIDC
  token, which only exists inside a trusted CI builder
  (https://docs.npmjs.com/generating-provenance-statements). A manual
  `npm publish` from the owner's machine cannot produce one, so the
  tarball simply carries npm's ordinary registry signature
  (https://docs.npmjs.com/about-registry-signatures) — what
  `npm audit signatures` actually checks.
- **Permissions: least privilege per job, minimal top level.** Nothing
  in the workflow writes contents, so the top-level block drops to
  `contents: read` (its `packages: write` moved into the only job that
  needs it). `docker` gets `contents: read` + `packages: write` +
  `id-token: write` (keyless cosign mints the Fulcio certificate from
  the job's OIDC token — https://docs.sigstore.dev/cosign/signing/overview/);
  `smoke-pack` keeps `contents: read`.
- **Cosign is pinned like the rest of the docker job.**
  `sigstore/cosign-installer@756fe2d2… # v4.1.3` (the release tag's
  commit SHA, fetched from the GitHub API —
  https://github.com/sigstore/cosign-installer). `cosign sign --yes
  ghcr.io/dorrabbkhan/babelgate@${{ steps.build.outputs.digest }}`
  signs the pushed manifest digest (`id: build` added;
  `steps.build.outputs.digest` is a documented
  docker/build-push-action output) — one signature covers both tags
  because they share the manifest.
- **SBOM and dependency count verified verbatim in the sandbox.**
  `npm sbom --sbom-format cyclonedx --omit dev` exits 0 and emits a
  CycloneDX 1.5 document (https://docs.npmjs.com/cli/commands/npm-sbom);
  `npm ls --omit=dev --all --parseable | tail -n +2 | wc -l` prints
  106. Under the owner's manual-release decision these are the commands
  the maintainer runs at release time: `npm ci && npm sbom
  --sbom-format cyclonedx --omit dev > babelgate-<version>.cdx.json`,
  then attach the file to the GitHub release by hand and put the count
  in the notes' `Runtime dependencies: <n>` line — all documented in
  `SECURITY.md`.
- **SECURITY.md "Verifying releases"** keeps the `cosign verify`
  command unchanged (`--certificate-identity-regexp` pinned to
  `release.yml@refs/tags/v.*`,
  `--certificate-oidc-issuer https://token.actions.githubusercontent.com`;
  flag names per
  https://github.com/sigstore/cosign/blob/main/doc/cosign_verify.md),
  describes `npm audit signatures` truthfully as a registry-signature
  check rather than provenance, and marks the SBOM and dependency
  count as maintainer-manual steps with the exact commands.
- **Files changed:** `docs/conductor/patches/v1.5-task13-supply-chain.patch`
  (regenerated from a real edit of `.github/workflows/release.yml` in a
  scratch copy — `git apply --check` against origin/main's file passes
  and the patched file parses as YAML), `SECURITY.md`,
  `docs/decisions.md`. `.github/workflows/release.yml` itself stays
  untouched (workflow files are only ever changed by the owner applying
  a patch, E8).

## v1.5 Task 12 follow-up — client-replay diagnostics (2026-11-18)

- **Why:** the first real `client-replay` dispatches showed only the
  summary table — each gate/record log stayed in a `mktemp` dir that
  died with the runner, so a FAIL had no visible reason and the new
  recordings were lost — and once a `client-replay` issue was open,
  later failures were silently skipped by the dedupe check, leaving a
  stale issue body.
- **`client-replay.sh` delegates diagnostics to a helper.** After the
  summary it calls `scripts/gates/client-replay-artifacts.sh`, which
  stages `claude.jsonl`, `codex.jsonl`, the four sub-run logs and
  `summary.md` into `tmp/client-replay/` (the workflow's upload path,
  fixed regardless of `REPLAY_OUT_DIR`), then prints the last 40 lines
  of every FAIL sub-run's log inside `::group::<name> log (tail)` /
  `::endgroup::` markers — never the whole log. The key is never
  staged or printed: a staged file containing `$OPENROUTER_API_KEY`
  is dropped (`grep -F`), a tail containing it is withheld.
- **Files outside the Files block:** `scripts/gates/
  client-replay-artifacts.sh` — the diagnostics logic lives in a
  single-purpose helper so the offline test
  (`scripts/gates/client-replay-artifacts.test.ts`, the task's
  optional "test file next to the script") can exercise it with a
  scratch work dir and a fake key, the `record-claude-code.test.ts`
  spawn technique. `client-replay.sh` itself cannot run offline (it
  installs real client releases and calls a real upstream).
- **The patch** (`docs/conductor/patches/
  v1.5-replay-diagnostics.patch`, a real `git diff` of
  `.github/workflows/live.yml` — not applied; the app cannot push
  workflow files) adds an `actions/upload-artifact@v4` step
  (`if: always()`, name `client-replay-${{ github.run_id }}`, path
  `tmp/client-replay/`, `retention-days: 14`) and rewrites the failure
  step's dedupe: an open `client-replay` issue gets a comment per
  failing run (`gh issue comment <n> --body-file <body>`) instead of a
  silent skip, and the shared body file — summary + the run URL
  `$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/
  $GITHUB_RUN_ID` — is also the new-issue body. `--jq '.[0].number //
  empty'` makes "no open issue" an empty string rather than the
  literal `null` the `grep -q .` check would have matched. Job
  permissions stay `contents: read` + `issues: write`; no new pins
  beyond the `@v4` convention the job already uses.
- **Offline verification** (the replay itself stays the conductor's
  recording/network step): `client-replay-artifacts.test.ts` covers
  staging, FAIL-only group tails bounded at 40 lines, key-drop /
  tail-withhold and missing-file tolerance — all green;
  `git apply --check` passes on the patch and the patched `live.yml`
  parses as YAML with the expected steps and permissions.

## v1.5 Task 14 — Antigravity CLI spike follow-ups (owner-extended scope)

- **Owner extension (2026-11-18):** the owner instructed "follow your
  recos for all and add them to same PR", extending Task 14 past its
  "report only, no product code" plan scope. Added in this PR:
  - **`thinkingBudget` decode fix** in `src/transformers/adapters/
    gemini.adapter.ts` (decode only — `canonical.types.ts` and
    `canonical.schema.ts` untouched). Per
    https://ai.google.dev/api/generate-content#ThinkingConfig,
    `thinkingBudget: -1` (dynamic — the provider chooses) decodes to no
    `budgetTokens` and no budget-derived effort (a `thinkingLevel` in
    the same object still wins); `thinkingBudget: 0` (thinking off)
    decodes to `reasoning.effort = "none"` unless a `thinkingLevel`
    was also sent; any other negative or non-integer value keeps the
    existing `field_dropped` note style and is dropped, never thrown.
    Positive budgets are unchanged.
  - **Recipe** `docs/recipes/antigravity-cli.md` (API-key mode via
    `modelProvider: "gemini"` + `GOOGLE_GEMINI_BASE_URL`,
    `customModelsConfig` for non-Gemini names verified on agy 1.5.11,
    Limits and a neutral Terms note), indexed in `README.md`.
  - **Gate** `scripts/gates/record-antigravity-cli.sh` (clone of
    `record-gemini-cli.sh` for `agy`, recording under `tmp/`, never
    `tests/fixtures/`) plus an offline `*.test.ts` in the
    `record-claude-code.test.ts` pattern. Recording/network step: run
    by the conductor.
  - **`docs/roadmap.md`**: the v1.6 "only if the owner says so" line
    replaced with adoption (terms question stayed with the owner;
    decided in the round-2 paragraph below).
- **Terms decision (round 2, 2026-11-18):** the owner delegated the
  call to the conductor — "follow your recos to make the best
  decision; check the terms yourself perhaps" — and the conductor
  read the primary sources on 2026-11-18: antigravity.google/terms
  (§6 and its preamble; no effective date on the page),
  antigravity.google/docs/install ("Authenticate" section),
  google-antigravity/antigravity-cli issue #1493 (staff statement by
  manirajc, 2026-11-12; issue closed 2026-11-17) and issue #514
  (open). Reading (ours, not legal advice): §6 prohibits reaching
  Google's OAuth-backed service through third-party tools — "using
  third party software, tools, or services to access the Service"
  "is a breach of this Agreement" — while API-key mode never opens
  an account session, is documented by Google, and is described by
  Google staff as governed by the respective API and Google Cloud
  terms, not §6. Supported scope: **API-key mode only** — API-key
  mode plus `GOOGLE_GEMINI_BASE_URL` pointing at one's own gateway
  is a documented use and the only mode the recipe supports;
  babelgate is never run behind signed-in/consumer OAuth `agy` (it
  can't be redirected anyway, and §6 plus the staff statement forbid
  wrapping it — `agy acp` headless included — in third-party
  harnesses). Unverified gaps: Google has made no statement on
  routing that endpoint to a non-Google model, and the Gemini API /
  Google Cloud terms themselves were not read.
- **Live pass (round 3, 2026-11-18):** the conductor ran
  `scripts/gates/record-antigravity-cli.sh gemini` against real
  Gemini with the owner-installed agy 1.5.11; three findings.
  (1) `--yolo` does not exist in agy — it prints its usage and sends
  no request (the first run recorded only `/health`); agy's flag is
  `--dangerously-skip-permissions` (`agy --help`) — the "inherited
  from Gemini CLI" comment was wrong. (2) The script's default
  `gemini-2.5-flash` is retired — Google answered 404 "no longer
  available to new users"; the `gemini` target's default is now
  `gemini-3.8-flash`. Both fixed in the script, with the offline
  test's fake `agy` now exiting non-zero with "Usage of agy:" on any
  flag outside {`-p`, `--print`,
  `--dangerously-skip-permissions`, `--model`, `--output-format`,
  `--version`}. (3) With `gemini-3.8-flash` upstream agy got a 200
  SSE stream with a `run_command` functionCall, then failed `json:
  cannot unmarshal string into Go struct field .candidates.0.content
  .parts.0.thoughtSignature of type []uint8: illegal base64 data at
  input byte 3` — babelgate emitted the `bg1.` envelope raw, but
  `thoughtSignature` is a bytes field (proto3 JSON: standard padded
  base64) and `bg1.` is not base64 (its `.` is byte 3). The owner
  decided 2026-11-18: "Fix in this PR".
  - **Design** (Gemini path only; `canonical.*`, the Anthropic and
    Responses adapters, and the shared `reasoning-envelope.ts`
    pack/unpack contract are untouched): new adapter-local module
    `src/transformers/adapters/gemini.signature.ts`.
    `toGeminiSignature(envelope)` is standard padded base64 of the
    `bg1.…` UTF-8 bytes — a Go client decodes it and re-encodes the
    same string on the next turn, a TS client echoes it verbatim.
    `fromGeminiSignature(s)` returns `bg1.`-prefixed input unchanged
    (**legacy compat: envelopes issued before this change stay
    accepted**), otherwise base64-decodes leniently (Node accepts
    the standard and URL-safe alphabets and missing padding — covers
    the Python SDK), returns the decoded `bg1.` text, or returns
    `s` unchanged so the "not a bg1. envelope" drop path and its
    notes behave exactly as before. `toGeminiSignature` is applied
    at every `packEnvelope` emit site (`gemini.adapter.ts`
    non-stream; `gemini.stream.ts` `flushReasoning` and
    `toolCallChunk`); `fromGeminiSignature` wraps the two request
    decode sites. The 1 MiB `ENVELOPE_CAP_BYTES` stays on
    `packEnvelope`'s output — base64 adds about a third. Doc cite:
    https://ai.google.dev/api/generate-content#Part today reads
    "**thoughtSignature**: `string` — Optional. An opaque signature
    for the thought so it can be reused in subsequent requests."
    (the "A base64-encoded string" wording the fix brief quoted is
    not on the current page; the bytes typing is confirmed by the
    Go genai SDK's `[]uint8` unmarshal and the live failure).
  - **Changed existing tests** (same or stronger exactness — every
    assertion still unpacks the exact envelope payload, nothing was
    weakened):
    - `src/transformers/adapters/gemini.adapter.test.ts` —
      `gemini client receives thought parts with envelope`,
      `signatures with no thought part land on the first
      functionCall`, `streamed signatures after the last reasoning
      block ride the flushed functionCall`, `streamed signed text
      parts emit one wire part each` (all now unwrap the emitted
      signature via `fromGeminiSignature` before `unpackEnvelope`).
    - `tests/contracts/stream-reasoning-drop.test.ts` —
      `gemini: reasoning block streams as a thought part with an
      envelope thoughtSignature` (same unwrap).
    - `tests/integration/matrix-features.test.ts` — the gemini cell
      of `reasoning reply reaches every client` (`/^bg1\./` →
      standard-base64 match plus full `unpackEnvelope` payload).
    - `scripts/gates/record-antigravity-cli.test.ts` —
      `writes agy settings, passes the prompt and records the
      request` (fake `agy` rejects unknown flags like the real one;
      asserts `--dangerously-skip-permissions` present and `--yolo`
      absent).
    - New tests: `gemini.signature.test.ts` (six cases incl. the
      Go-client round trip), `non-stream response carries the
      envelope as standard base64` and `stream carries the envelope
      as standard base64` (thought part, functionCall part, and the
      still-open call flushed before the final chunk) in
      `gemini.adapter.test.ts`, and `envelope thoughtSignature
      round-trips through a Gemini-3-style upstream` (verbatim and
      Go-style re-encoded echoes; turn-2 upstream carries the
      original upstream signatures) in
      `tests/integration/gemini-cli.test.ts`. Tests feeding a raw
      non-`bg1.` or legacy `bg1.` signature inbound are unchanged —
      they now prove the foreign and legacy forms still decode.
  - **Files outside the Files block (new this round):**
    `src/transformers/adapters/gemini.signature.ts`,
    `src/transformers/adapters/gemini.signature.test.ts`,
    `src/transformers/adapters/gemini.stream.ts`,
    `tests/contracts/stream-reasoning-drop.test.ts`,
    `tests/integration/matrix-features.test.ts` (already-listed
    files gaining signature edits: `src/transformers/adapters/
    gemini.adapter.ts`, `src/transformers/adapters/
    gemini.adapter.test.ts`, `tests/integration/gemini-cli.test.ts`,
    `scripts/gates/record-antigravity-cli.sh`,
    `scripts/gates/record-antigravity-cli.test.ts`,
    `docs/research/2026-11-18-antigravity-spike.md`,
    `docs/decisions.md`).
- **Files outside the Files block:**
  - `src/transformers/adapters/gemini.adapter.ts` — the
    `thinkingBudget` decode fix itself.
  - `src/transformers/adapters/gemini.adapter.test.ts` — decode tests
    for `-1`, `0`, `-1` with `thinkingLevel`, `-5` note; plus the
    `canonicalRequestSchema` import used to assert the decoded request
    stays schema-valid.
  - `tests/integration/gemini-cli.test.ts` — end-to-end
    `streamGenerateContent` test proving `-1`/`0` return 200 with the
    upstream body asserted.
  - `docs/recipes/antigravity-cli.md` — the new recipe page.
  - `README.md` — recipes index line for the new page (headline
    unchanged).
  - `scripts/gates/record-antigravity-cli.sh` — the new gate script.
  - `scripts/gates/record-antigravity-cli.test.ts` — its offline
    regression test.
  - `docs/roadmap.md` — the adoption line the owner instruction asked
    for.
  - `docs/decisions.md` — this entry.
- No fixture, snapshot, timeout or retry changes; no test asserts the
  old 400, so none had to be removed.
- **Live pass (round 4, 2026-11-18):** `origin/main` merged into the
  branch first (the only conflict was this file — both sides had
  appended entries; resolved keeping both in full, the Task 12
  follow-up entry then this one). The conductor's Gemini-3
  end-to-end re-run then got past turn 1 — the finding-3 signature
  fix worked: agy parsed the stream, ran its tool and sent turn 2 —
  and Google answered `400 Requests ending with a model turn are not
  supported` for the request babelgate forwarded. Captured agy
  1.5.11 turn-2 `contents` (against a local stub; values omitted):
  1. `{role: "user", parts: [{text}]}`
  2. `{role: "model", parts: [{functionCall: {id, name, args},
     thoughtSignature}]}`
  3. `{role: "model", parts: [{functionResponse: {id, name,
     response: {output}}}]}` — role "model", not "user".

  The function-calling docs show tool results under "user"
  (https://ai.google.dev/gemini-api/docs/function-calling), but this
  shipping client (agy, Go genai-based) sends them under "model" and
  Google's API accepts it. In `toCanonicalRequest`
  (`src/transformers/adapters/gemini.adapter.ts`) the `"model"`
  branch filtered functionResponse parts out and skipped them, so
  the tool result was lost and an empty assistant message ended the
  forwarded request. **Fix (decode only, keyed by part type, not by
  client or provider):** functionResponse parts decode to tool
  messages (`toCanonicalToolMessages`) regardless of the content's
  role — a model turn of only responses emits no assistant message,
  a mixed turn emits the assistant message then the tool messages;
  "user"-role behaviour unchanged. `canonical.*` untouched.
  - **Tests:** `functionResponse in a model-role content becomes a
    tool message`, `a model-role content of only functionResponse
    parts yields no assistant message`, `a model-role content with
    a functionCall and a functionResponse yields assistant then
    tool messages` (`src/transformers/adapters/
    gemini.adapter.test.ts`), and `model-role functionResponse
    reaches Gemini, OpenAI and Ollama upstreams as a tool result`
    (`tests/integration/gemini-cli.test.ts`) — the captured turn-2
    shape with a `toGeminiSignature` signature; it asserts the
    Gemini upstream `contents` ends on a user-role functionResponse
    with the restored upstream signature, and the OpenAI and Ollama
    upstream `messages` end on the tool result.
  - **Files outside the Files block:** none new — every file this
    round touched is already listed in this entry
    (`src/transformers/adapters/gemini.adapter.ts`,
    `src/transformers/adapters/gemini.adapter.test.ts`,
    `tests/integration/gemini-cli.test.ts`,
    `docs/research/2026-11-18-antigravity-spike.md`,
    `docs/decisions.md`).

## v1.5 fixture update — claude-code recording gains `ListAgents` `cursor` (2026-11-18)

- **Owner-approved fixture change (the "task says so" exception to the
  fixture stop rule), scoped to exactly one file.** Claude Code 2.1.327
  (the fixture was recorded with 2.1.322) adds a `cursor` property to
  the built-in `ListAgents` tool's `input_schema.properties`, alongside
  the existing `channel` and `q`. The owner approved updating
  `tests/fixtures/recordings/claude-code-thinking.jsonl` for this and
  nothing else, and will set `ALLOW_FIXTURE_CHANGE` for the PR; CI
  showing "FIXTURE GUARD FAILED … all other checks passed" and nothing
  else red is the expected state.
- **What changed.** In every request line of
  `tests/fixtures/recordings/claude-code-thinking.jsonl` whose
  `bodyShape.tools[]` contains `ListAgents` (7 lines), `properties`
  gains `"cursor":{"description":"<string:96>","type":"string","maxLength":"<number>"}`
  after `q` — the same shape as its siblings and the same order as the
  fresh 2.1.327 recording in `tmp/cc/new.jsonl`. No other line or key
  was touched; the fixture was not replaced by the fresh recording
  because that recording takes a shorter path and would drop the
  `thinking`/`signature` blocks and other keys the fixture exists to
  pin.
- **`git diff` verification** (each of the 7 changed lines differs only
  by the single inserted `cursor` fragment; verified by parsing every
  diff line and confirming `added.replace(cursor_fragment, "") == removed`
  and valid JSON):
  `tests/fixtures/recordings/claude-code-thinking.jsonl | 14 +++++++-------
  1 file changed, 7 insertions(+), 7 deletions(-)`
- **shape-diff verification.**
  `./node_modules/.bin/ts-node scripts/gates/shape-diff.ts tmp/cc/new.jsonl
  tests/fixtures/recordings/claude-code-thinking.jsonl` reports
  `removed request key: body messages[].content[].input.description`
  and `SHAPE DIFF: 0 added, 1 removed` — 0 added keys (the removed key
  is expected: the fresh recording takes a shorter path).
- **No test changes needed.** Nothing under `tests/` reads
  `tests/fixtures/recordings/`; the recording is only consumed by the
  live `scripts/gates/client-replay.sh` + `shape-diff.ts` gate (a
  conductor-run step), so no test pins the fixture's exact bytes or
  tool-property list.
- **Files changed:** `tests/fixtures/recordings/claude-code-thinking.jsonl`,
  `docs/decisions.md`. No files outside the Files block.

## v1.5 live fix — Anthropic target gets a 512-token chat budget (2026-11-18)

- **Evidence (live.yml `workflow_dispatch` on main, after the Task 12
  patch):** run 44352450611 failed `tests/live/chat.live.test.ts` ›
  `live target: 'anthropic'` › `'ollama' → 'anthropic' chat round trip`
  with `expected '' to be truthy` — empty assistant text
  (`chat.live.test.ts:65`); run 44374644907 failed the same class for
  `'openai' → 'anthropic'` while the ollama case passed. Different
  source each time, same target, same symptom: intermittent. Both runs
  pass `max_tokens: 16` to the Anthropic target for non-anthropic
  sources (`chatCall` in `tests/live/live.helpers.ts`: only the
  Anthropic *source* defaults to 512; `chat.live.test.ts` raised the
  budget only for the ollama and gemini targets).
  `tests/live/live.helpers.ts` documents that claude-haiku can spend a
  16-token budget on reasoning before it emits a text block — the same
  mechanism as the gemini target's Gate 3 flake, on a path the earlier
  fix did not cover.
- **Fix:** `tests/live/chat.live.test.ts` gives `target === 'anthropic'`
  the same `tokenBudget(source, 512)` the gemini target already gets —
  in the source's own dialect — so
  `expect(ASSISTANT_TEXT[source](res.body)).toBeTruthy()` stays
  unchanged and still means "a text block came back". No assertion,
  timeout or retry was touched; raising the request's token budget is
  the only change. The live suite runs against real upstreams only
  (`npm test` is msw-mocked), so the confirming live run is the
  conductor's.
- **Same failure mode in `tests/live/errors.live.test.ts`** (the
  `stream:true → 200 stream` case): its own comment describes the
  identical mechanism ("the default 16-token budget is spent on
  reasoning, so the stream ends at MAX_TOKENS with no text") but
  carved out only `target === 'gemini'`. A gemini-source →
  anthropic-target stream can end at MAX_TOKENS and fail
  `finishReason === 'STOP'` (and an ollama-source stream can emit only
  its `done` line, failing `lines.length > 1`), so the anthropic
  target now gets the same `tokenBudget(source, 512)` there too.
- **Checked and left unchanged:**
  `tests/live/stream.live.test.ts` — its TARGETS filter (lines 26–28)
  runs only the ollama and openrouter targets, so the anthropic target
  never reaches it; `tests/live/observe.live.test.ts` — its
  Anthropic-directed bodies already send `max_tokens: 512` and its
  remaining case is a gemini target at 128;
  `tests/live/codex.live.test.ts` — its Codex-shaped bodies carry no
  token cap at all (no 16-token pattern).
- **Second cause (fix round, conductor local reproduction):** with the
  512-token budget in place the `gemini → anthropic` chat case still
  reported empty assistant text intermittently (2 of 6, then 1 of 10
  requests) against the real Anthropic target `claude-haiku-5-5`. The
  response was valid — `finishReason: "STOP"` — but the body was
  `parts: [{"text":"","thought":true,"thoughtSignature":"<sig>"},
  {"text":"Okay."}]`. Since v1.5 reasoning-out (Task 4) babelgate
  sends reasoning as a `thought: true` part BEFORE the text part for
  Gemini-format clients, which the Gemini API documents
  (https://ai.google.dev/gemini-api/docs/thinking).
  `ASSISTANT_TEXT.gemini` in `tests/live/live.helpers.ts` read only
  `candidates[0].content.parts[0].text`, so it saw the empty thought
  part and `expect(...).toBeTruthy()` failed. It now joins the `text`
  of the parts that are not `thought: true` (empty string when none,
  so a thought-only reply still fails the assertion). Re-grepping
  `tests/live/` confirms this was the only `parts[0]` read: every
  other `parts` use (`tests/live/stream.live.test.ts`, the gemini
  request bodies in `tests/live/observe.live.test.ts` and
  `tests/live/live.helpers.ts`) iterates the whole array. No
  assertion, timeout or retry was touched.
- **File outside the original Files block:**
  `tests/live/live.helpers.ts` — the `ASSISTANT_TEXT.gemini`
  extractor fix above. The earlier bullet's "no helper change was
  needed" held for `tokenBudget`; this second cause is in the
  extractor, not the budget.

## v1.5 Task 15 — inspector shows media and the shim preset (spec §3.2.2, §3.3)

- **Files outside the Files block** (the Files block covers only
  `ui/src/screens/Inspector.tsx`, `ui/src/screens/inspector-display.ts`,
  `ui/src/screens/Inspector.test.tsx`; each extra file is needed because
  the interface — "the pass-through marker shows the preset name" —
  requires the preset to reach the request row, and the row is built
  from the trace, not from config):
  - `src/observe/trace.ts`: `RequestTrace.preset?: string` — the field
    that carries the preset from the relay to the row; set only on
    pass-through rows, like `passthrough` itself (v1.4 §3.4).
  - `src/services/passthrough-trace.ts`: `markPassthrough(entry)`
    records `entry.preset` on the trace — the only place a pass-through
    trace is marked, so the preset can never appear on a translated
    request.
  - `src/observe/sinks/usage-store.ts`: migration v3
    (`ALTER TABLE requests ADD COLUMN preset TEXT`) and one more insert
    column — same pattern as v1.4 Task 12's `passthrough` column
    (migration v2).
  - `src/observe/sinks/usage-queries.ts`: `RequestRow.preset` plus the
    two row mappings (`toRequestRow` reads `raw.preset`, `traceToRow`
    reads `trace.preset`), so the field reaches `/ui/api/requests` and
    `/ui/api/live` with no route change.
  - `src/observe/sinks/usage-store.test.ts`: the two
    `schema_version` assertions move 2 → 3 (the assertion stays exactly
    as strong — "migrates to the latest schema"), and the v1-migration
    test gains the preset round trip (`new-row` keeps it, `old-row`
    gets NULL → `preset` absent). No assertion weakened or removed.
  - `ui/src/api.ts`: UI-side `RequestRow.preset?: string`, matching the
    server row.
- **Started from `tmp/task15-partial.patch`** (a prior session killed
  before it committed). Verified every hunk; three fixes on top:
  TypeScript could not narrow `o[o.type]` in `mediaOf` (hoisted to a
  `part` const — the applied code had not been typechecked);
  `document ()` could render when a carrier has neither url nor data
  (e.g. an `input_file` with only `file_id`) — now a bare `document`
  label, matching `image`'s fallback; and an Anthropic
  `source.type: "text"` document's `data` is plain text, not base64 —
  its size is now the byte length, not the base64 estimate.
- **Media masking is display-layer only** (`inspector-display.ts`
  `mediaOf`): media bytes stay in the body ring where the privacy
  rule already allows them (`privacy-canary.test.ts` pins that) and
  never reach the `requests` row — the label shows type, host and
  KB size only. Detection is structural so one label covers every
  stage and every wire carrier: canonical `image`/`document` parts,
  Anthropic `source` blocks, chat `image_url`/`file` parts, Responses
  `input_image`/`input_file`, Gemini `inlineData`/`fileData`, and
  Ollama `images[]` strings — the same shapes the adapters' decode
  paths document.
- **Gap notes needed no code:** `patchGaps`/`passthrough-trace` record
  `tool_choice_dropped`, `cache_control_dropped`,
  `count_tokens_estimated`, `usage_estimated` and `url_image_inlined`
  with stage `"encode"`, which survives `markPassthrough`'s decode-note
  sweep; the inspector's existing Notes block lists them. The
  `"gap notes listed"` test pins that end to end.
- **Ambiguity resolved:** the interface says the marker "shows the
  preset name" but pass-through can also run without a preset
  (`passthrough: true` opt-in) — the badge then stays the v1.4
  `pass-through` marker, and the preset renders only when present
  (`pass-through · <preset>`).
## v1.5 Task 16 — docs and positioning (roadmap revision §2.1, spec §2.1)

- **Files outside the Files block** (the Files block covers
  `docs/recipes/native-endpoints.md`, `docs/launch/v1.5-correct.md`,
  `README.md`, `docs/recipes/claude-code.md`,
  `docs/recipes/openai-sdk.md`, `docs/architecture.md`,
  `docs/decisions.md`):
  - `docs/comparison.md` — owner-requested "babelgate vs the
    alternatives" page (`docs/conductor/notes/v1.5/task16.md`, added
    scope, intentional not drift): the launch FAQ answered before it is
    asked, structured per the owner decision (short answer in the
    positioning order → dated feature matrix leading with the
    differentiators → honest "where the others are better" → when to
    pick which → method + per-✗/◐ sources). OmniRoute and Kong were
    left out of the matrix — the owner allowed them only if every cell
    could be sourced, and they could not be.
  - `examples/native-endpoints.yaml` — Step 1's rule ("every config
    snippet is copied from a file under `examples/` that
    `src/config/examples.test.ts` loads and validates (add the new
    examples there)") requires the recipe's yaml to live there; the
    test loads and validates it (`api_key_env: ZAI_API_KEY` is spelled
    out redundantly with the preset so the file names every env var it
    needs — the test's `envFor` only sets vars literally present).
  - `docs/roadmap.md` — the owner's 2026-11-18 Task 13 decision (npm
    publish and GitHub releases stay manual; no npm provenance, no
    CI-attached SBOM) made the roadmap's "provenance-signed npm
    releases" proof point and the v1.5 "npm provenance" clause false;
    both clauses now describe what is on main (cosign-signed GHCR
    image, maintainer-attached CycloneDX SBOM, npm published by hand
    without provenance, few runtime dependencies).
- **Comparison-page rules applied:** every `✗`/`◐` competitor cell
  cites a primary URL in the Sources section (LiteLLM's supported-
  endpoints list and pass-through page, Bifrost's integrations list,
  CCR's README, OpenRouter's API overview/reasoning/prompt-caching/
  Anthropic-messages docs, Cloudflare's Claude Code and providers
  docs); cells the primary docs could not prove say "not documented" or
  "not verified" instead of `✗`; every babelgate `✓` names the file or
  test that backs it; no competitor incident, acquisition or
  issue-number is mentioned.
- **Ambiguities resolved:**
  - "Provider `preset`" vs the CLI's `--preset` collide in name — both
    docs now call out the difference explicitly rather than picking new
    names (the config key is the spec's §3.3 vocabulary).
  - The owner decision says cells needing the generated matrix "link
    `docs/compatibility.md`" — the comparison page's babelgate column
    links it and the Method section explains it is generated by
    `npm run matrix`, not hand-maintained.
  - README "How is this different?" is a 4-row mini table merging
    LiteLLM/Bifrost/CCR and OpenRouter/Cloudflare into two columns —
    the full per-tool precision stays on the comparison page it links.
- **Stale facts corrected while editing, not new claims:** README Known
  limitations' "reasoning mapped only for Responses clients" bullet was
  rewritten for v1.5 (all five formats carry reasoning; origin-bound;
  `reasoning: false` restores v1.4) and a media-refusal bullet added;
  `docs/recipes/claude-code.md`'s "Thinking is dropped" note became
  "Thinking is carried" plus the `bg1.` envelope caveat and
  `reasoning: false`; the Docker section now mentions provenance,
  cosign and the SBOM; the Gemini CLI line carries the frozen note per
  spec §3.7.

## v1.5 Task 17 — live-suite cases; `--expect-preset`; gates A, B, C · OWNER REVIEW

- **Files outside the Files block:**
  - `scripts/gates/observe-check.test.ts` — the flag's pure-logic
    cases live beside the existing `--expect-*` cases (the repo's
    test-first rule: the new flag's tests ship in the same change).
- **`scripts/gates/observe-check.ts` gained `--expect-preset <name>`** —
  gate B's flag. The `requests` row's `preset` column (v1.5 spec §3.3,
  Task 15; `/ui/api/requests` already exposes it) must equal the name
  on every row since start — same every-row semantics as
  `--expect-passthrough`: a row with no preset, or a different one, is
  a routing bug, not an observation to tolerate. Three new cases in
  `observe-check.test.ts`.
- **`tests/live/reasoning.live.test.ts`** (spec §4 live): the two
  signed-signature paths plus the always-on shim case (the file needs
  one test that runs with no keys; the shim case needs only local
  Ollama — it lives here because the Files block names no third live
  file). `claude code shape on gemini, three-turn reasoning loop`
  (GEMINI_API_KEY): the Task 1 recording's Claude Code shape — system
  block array, tools, `metadata.user_id`, `thinking: {type:"enabled",
  budget_tokens: 1024}` — with `tool_choice:{type:"any"}` so every
  turn ends in a functionCall part, which Gemini 3 signs even when no
  thought text comes back (E15: the recorded replies carried
  `thoughtSignature` on functionCall parts and no `thought:true`
  part), guaranteeing an envelope each turn. Each turn echoes the
  assistant content — the `bg1.` signature on the thinking block
  included — plus a `tool_result`, the way Claude Code resends them.
  `gemini sdk shape on claude with thinking` (ANTHROPIC_API_KEY): the
  recording's `generationConfig.thinkingConfig {thinkingBudget,
  includeThoughts}` plus a `functionCallingConfig ANY` first turn —
  Claude's adaptive thinking is only guaranteed at a tool loop's
  start (PR #108 gate B) — then a `functionResponse` turn under AUTO.
  Turn 1 asserts a `thought` part whose `thoughtSignature` base64-
  decodes to a `{v:1}` envelope; turn 2 asserts the loop survives
  passback (200 + Gemini shape + non-empty parts — whether the second
  reply thinks again is the model's call). Wire fields per
  https://platform.claude.com/docs/en/build-with-claude/extended-thinking
  (`thinking`, `tool_result`) and
  https://ai.google.dev/gemini-api/docs/thought-signatures
  (`thinkingConfig`, `thoughtSignature`, `functionResponse`,
  `functionCallingConfig`).
  `ollama-anthropic preset pass-through with tools` (always on): an
  inline YAML (`preset: ollama-anthropic`, `base_url` overridden to
  the suite's OLLAMA_API_BASE_URL, throwaway `usage_db`, `*` route to
  LIVE_OLLAMA_SHIM_MODEL) and a `tool_choice:any` request tagged
  `x-babelgate-client: live-shim`; asserts 200 + Anthropic shape +
  the `x-babelgate-provider/model` headers, then the newest
  `/ui/api/requests` row carries `passthrough` and
  `preset:"ollama-anthropic"` — the same columns gate B's
  `--expect-passthrough --expect-preset` read.
- **`tests/live/media.live.test.ts`** (spec §4 live): `url image and
  pdf per capable provider` iterates `liveTargets()` minus
  `openrouter` (its media capability is the model owner's choice, not
  a declared provider feature) filtered on `MEDIA_SUPPORT` — URL
  image + document support — sending Anthropic `source.type:"url"`
  image and document blocks one request each. An always-on refusal
  case (Anthropic document → Ollama target → 400 naming documents in
  the source dialect, no upstream contact) keeps the file non-empty
  with no keys. Media URLs default to httpbin's PNG (the gate probes'
  URL) and the W3C dummy PDF; LIVE_MEDIA_IMAGE_URL /
  LIVE_MEDIA_PDF_URL override.
- **`tests/live/live.helpers.ts`** gained `LIVE_OLLAMA_SHIM_MODEL`
  (default the suite's Ollama model — the shim case needs a
  tool-capable one), `LIVE_MEDIA_IMAGE_URL`, `LIVE_MEDIA_PDF_URL` and
  `waitForClientRow(client)`, which polls `/ui/api/requests?client=`
  (the endpoint observe-check reads) until a row lands — the usage
  store binds lazily on the first /ui/api hit, so callers hit it once
  before the request under test.
- **`examples/claude-code-gemini-thinking.yaml`** (gate A): provider
  `type: gemini`, `GEMINI_API_KEY`, `claude-*` → `gemini-3.8-flash`
  (thinking-capable and in the bundled price table, which is what
  `--expect-cost` asserts). **`examples/claude-code-ollama-
  anthropic.yaml`** (gate B): `preset: ollama-anthropic` (implied
  `passthrough`), `claude-*` → `qwen3-coder:30b` (a tool-capable
  local model; the comment says to pick what is pulled). Both load
  under `src/config/examples.test.ts`.
- **Recording/network steps: run by the conductor/owner.** The live
  suite needs real keys and a reachable Ollama; the sandbox has
  neither. Verified offline instead: `observe-check.test.ts` (21
  cases) green; both new live files collect under
  `vitest.live.config.ts`; the always-on refusal case and the shim
  pass-through case run green against a local stub Ollama
  (`/api/tags` + an Anthropic-shaped `/v1/messages` reply; the stub
  also covered `x-babelgate-client` row lookup, `passthrough` and
  `preset` on the stored row). `npm run test:live` and the three
  gates below are the owner's, per the plan.
- **Gates (owner; recorded here with client versions, models,
  duration, cost):**
  - **A:** `OBSERVE_CHECK="--expect-cost --expect-no-note
    reasoning_dropped" scripts/gates/claude-code-edit.sh config
    examples/claude-code-gemini-thinking.yaml` → GATE PASS + OBSERVE
    PASS expected.
  - **B:** `OBSERVE_CHECK="--expect-passthrough --expect-preset
    ollama-anthropic" scripts/gates/claude-code-edit.sh config
    examples/claude-code-ollama-anthropic.yaml` on a tool-capable
    local model → GATE PASS + OBSERVE PASS expected.
  - **C:** latest scheduled `client-replay` run green on the current
    Claude Code and Codex; `npm run matrix -- --check` passes on main.
  - **Results (2026-11-19/20):**
    - Live suite (`npm run test:live`, owner, on PR #147 after fix
      round 2): 7/7 live files pass.
    - **A: PASS** — GATE PASS + OBSERVE PASS, 28 s, 8 requests,
      `examples/claude-code-gemini-thinking.yaml`
      (`gemini/gemini-3.8-flash`). Cost: not recorded.
    - **B: PASS** — GATE PASS + OBSERVE PASS (7 rows, all marked
      pass-through · `ollama-anthropic`), 17 s, 7 requests, Claude
      Code 2.1.322, Docker Ollama via its Anthropic endpoint, model
      `kimi-k2.7-code:cloud` (an Ollama cloud model served through
      the local server; the gate config was the example with that
      route). Cost: not recorded (Ollama account usage). Not a local
      model: the owner's laptop has no GPU, and on CPU `qwen3:8b` /
      `qwen3:4b` runs (40–65 min) failed the edit task (prose
      answers, no Edit call) while Claude Code abandoned queued
      requests. Those abandoned requests exposed a trace bug: a
      pass-through attempt aborted by the client before the upstream
      answered records no hop, so its row is not marked pass-through
      (follow-up branch `v1.5/passthrough-abort-trace`; failed
      upstream hops were fixed in PR #150).
    - **C: PASS** — `live.yml` run 44744362690 on main `8c02ed8`
      (after PRs #147, #150, #151, #149): `live` and `client-replay`
      green; Claude Code 2.1.329 gate PASS / recorded PASS / shape
      diff 0 added (17 removed, informational); Codex CLI 0.171.0
      gate PASS / recorded PASS / shape diff 0 added, 0 removed.
      `npm run matrix -- --check` on `8c02ed8`: docs/compatibility.md
      is up to date. The earlier dispatch 44743951806 (main
      `d65a6dc`, before #149/#151) failed on the 2.1.328
      `findings[].severity` key and an empty Codex recording, which
      those two PRs addressed.
- **Fix round 1 (PR #147) — required fixes from the owner's live
  run:**
  - **Files outside the Files block:**
    - `src/services/media-fetch.ts` — product bug from Task 6: URL
      media downloads by host name always failed ("request failed",
      surfacing live as a 400 for `www.w3.org`). `fetchHop`'s
      pinned `lookup` answered `(address, family)` unconditionally,
      but Node ≥ 20 defaults `net.autoSelectFamily` to true, so
      http/https call `lookup` with `{all:true}` and expect
      `cb(null, [{address, family}])`
      (https://nodejs.org/api/net.html#socketconnectoptions-connectlistener,
      https://nodejs.org/api/dns.html#dnslookuphostname-options-callback);
      the single-address shape throws ERR_INVALID_IP_ADDRESS. The
      callback now honours `options.all`; the checked address is
      still the only one connected to (no second DNS lookup) and
      caps, timeouts and the private-range guard are unchanged.
    - `src/services/media-fetch.test.ts` — two no-network
      regression cases on a real loopback `node:http` server (msw
      `passthrough` keeps the request's own connect options,
      `lookup` included): a host-name URL and a host-name redirect
      hop. Both failed "request failed" before the fix and pass
      after.
  - **`tests/live/reasoning.live.test.ts`** ("gemini sdk shape on
    claude with thinking"): `thinkingBudget` 1024 → 8192 and
    `maxOutputTokens` 2048 → 16384. 1024 decodes to effort
    `minimal` (`effortForBudget`,
    `src/transformers/reasoning-effort.ts:47` — minimal = 1024,
    low = 2048), and the default live model `claude-haiku-5-5` uses
    adaptive thinking, for which the encoder omits `thinking` on
    `minimal` + records `reasoning_effort_lowered` — the
    owner-reviewed v1.5 Task 3/4 behaviour above (≈ l.4343). The
    upstream body had no `thinking`/`output_config`, so the reply
    had no thought part: the test's budget was wrong, not the
    product. `functionCallingConfig` ANY stays on turn 1 — forced
    tool use works with adaptive thinking on Haiku 5.5 per
    https://platform.claude.com/docs/en/build-with-claude/thinking
    ("Response prefill and forced tool use"; the same page says
    Opus 5.5, Sonnet 5.5, Fable 5.2/5.1 and Mythos 5.2/5.1 reject
    it with a 400, noted in the test for `LIVE_ANTHROPIC_MODEL`
    overrides). The opposite direction ("claude code shape on
    gemini", `budget_tokens: 1024` → `minimal`) stays unchanged:
    the Gemini encoder does not drop `minimal` — `gemini-3.8-flash`
    has no `minimal` level, so it clamps up to the floor `low`
    (`reasoning_effort_clamped`) and thinking stays on.
- **Fix round 2 (PR #147) — required fixes from the owner's live
  rerun on 81791f2 plus the owner's direct API checks:**
  - **Files outside the Files block:**
    - `src/transformers/adapters/openai.adapter.ts` — product bug
      from Task 6: a canonical document with no `name` encoded to a
      Chat Completions `file` part with `file_data` and no
      `filename`, which the live OpenAI media case 400'd
      (`Missing required parameter:
      'messages[0].content[1].file.file_id'`). The owner's direct
      check on gpt-4o-mini: the same PDF as `file_data` with no
      `filename` → that 400; with `"filename":"dummy.pdf"` → 200.
      https://platform.openai.com/docs/guides/pdf-files pairs
      `filename` with `file_data`, so a filename is now always
      sent: the document's own name, else one derived from its
      MIME type (application/pdf → `document.pdf`, text/plain →
      `document.txt`, other → `document`) by the new exported
      `documentFilename` helper.
    - `src/transformers/adapters/responses.items.ts` — the same
      optional-filename shape on `input_file` with `file_data`; a
      separate local `inputFilename` helper applies the same rule
      there (adapters stay independent). `file_url` is unchanged —
      the name-less remote case keeps sending no `filename`.
    - `src/transformers/adapters/openai.adapter.test.ts` and
      `src/transformers/adapters/responses.adapter.test.ts` — the
      regression cases; no existing expected value changed.
  - **`tests/live/reasoning.live.test.ts`** ("gemini sdk shape on
    claude with thinking") + **`tests/live/live.helpers.ts`**
    (new `LIVE_ANTHROPIC_THINKING_MODEL`, default
    `claude-haiku-4-5`): the case still failed at budget 8192 on
    `claude-haiku-5-5` — `no thought part in the reply`. The
    product is fine (adaptive `thinking` + `output_config.effort`
    are sent and a thinking block maps to a `thought` part); the
    test was non-deterministic because adaptive models decide for
    themselves whether to think — the owner's direct check on
    claude-haiku-5-5 returned `["tool_use"]` only at effort medium
    AND high, with tool_choice any AND auto. Owner decision:
    "Haiku 4.5, manual thinking". claude-haiku-4-5 is not in
    `ADAPTIVE_MODELS`, so babelgate encodes legacy
    `thinking:{type:"enabled", budget_tokens}` — manual thinking
    always returns a signed thinking block; the owner's check on
    it (`budget_tokens:8192`, `tool_choice:auto`,
    `max_tokens:16384`) got `["thinking","tool_use"]`. Because
    forced tool use is invalid with manual extended thinking
    (https://platform.claude.com/docs/en/build-with-claude/thinking,
    "Thinking with tool use"), turn 1's functionCallingConfig is
    now AUTO like turn 2 — the assertions are unchanged (thought
    part, `{v:1}` envelope, functionCall on turn 1).
- **Owner fix (`conductor: fix`) —
  `examples/claude-code-ollama-anthropic.yaml`:** removed the
  `context_window: 32768` line rather than keep it with a corrected
  comment — under `passthrough: true` the Anthropic body relays to
  /v1/messages unchanged and that format has no num_ctx field, so
  the setting was dead config here (`context_window` only reaches
  `options.num_ctx` on the canonical → native /api/chat path via
  `attempt-targets.ts` → `ollama.adapter.ts`), and a kept-but-inert
  line would still read as if it did something. The comment now
  says why pass-through cannot set it and tells users to start
  Ollama with a larger window — `OLLAMA_CONTEXT_LENGTH=32768
  ollama serve` for a native install or `docker run -e
  OLLAMA_CONTEXT_LENGTH=32768 ollama/ollama` under Docker
  (https://docs.ollama.com/faq).

## v1.5 follow-up: pass-through error traces (branch v1.5/passthrough-error-trace)

- **Cause:** Gate B (v1.5 Task 17, PR #147) — Claude Code through the
  `ollama-anthropic` preset in pass-through — hit upstream timeouts,
  and `observe-check.ts --expect-passthrough` reported "a row is not
  marked pass-through": `markPassthrough` ran only on the success
  paths (`finishPassthroughUnary`, `finishPassthroughTrace`). When the
  attempt loop threw, the catch in `src/services/chat.service.ts` /
  `src/services/chat-stream.service.ts` finished the trace with
  `errorTraceFields` alone, so a failed or timed-out shim request
  showed in `/ui/api/requests` and the inspector as a translated
  request — no `passthrough`, no `preset`, a stale `canonical` body
  stage.
- **Rule:** the last attempted hop decides. The attempt loop's `hops`
  record carries the provider name of every hop that reached an
  upstream; the new `markFailedPassthroughHop` (in
  `src/services/passthrough-trace.ts`, calling the now-exported
  `markPassthrough` — the same marking the success path applies)
  looks up the last hop's entry and marks the trace only when
  `isPassthrough(source, entry)` holds. A fallback that died on a
  canonical entry keeps its translated row; no recorded hop means
  nothing reached an upstream. Aborted requests keep today's single
  `status: "aborted"` trace — marked when the last hop was
  pass-through.
- **Files changed:**
  - `src/services/passthrough-trace.ts` — `markPassthrough` exported;
    `markFailedPassthroughHop(source, hops, registry)` added.
  - `src/services/chat.service.ts` — the attempt-loop catch marks the
    failed trace before `finishTrace` (unary).
  - `src/services/chat-stream.service.ts` — the same in the streaming
    catch.
  - `tests/integration/observe.test.ts` — three tests (failed unary
    hop marked with preset, failed stream marked, failed canonical
    fallback unmarked); the test yaml gained a `shimpreset` provider
    (`preset: ollama-anthropic`, mock `base_url`) and a `preset-*`
    route.
  - `docs/decisions.md` — this entry.
- **Responses path checked:** there is no `responses*.service.ts` —
  the v1.4 responses pass-through runs through the same two services
  (`isPassthrough` covers `type: responses` entries unconditionally),
  so both dialects share the fix. `passthroughCountTokens` emits no
  request trace and canonical-stream (the /ui playground) has no
  source dialect, so no other catch path needed the change.

## v1.5 follow-up: Codex 0.170 recorder

- **Why:** live run 44549011473 (client-replay dispatch, 2026-11-19)
  failed the codex record step with "no requests recorded":
  record-shapes printed `listening on :37305` and `codex exec`
  finished the edit task with a real model reply, so model traffic
  reached a working upstream without ever connecting to the
  recorder's IPv4 socket.
- **Cause:** `localhost` was the only name-resolved hop in the
  topology. The scratch config.toml pointed `base_url` at
  `http://localhost:<port>/v1` while record-shapes binds
  `127.0.0.1` only — every other listener the job exposes to Codex
  (babelgate's `app.listen(port)` → `::`) is dual-stack, which is why
  the edit-task gate still passed in the same job. The run is
  consistent with `localhost` resolving to `::1` on that runner
  image (nsswitch/myhostname ordering varies across ubuntu-latest
  image releases); the exact destination socket cannot be
  reconstructed because the artifact keeps only the last 20 lines of
  codex's log. Either way the recorder's capture contract depended on
  a resolver answer it does not control. Not a Codex-0.170 wire
  change: run 44352450611 the day before recorded codex-cli 0.170.0
  fine, and the probes below show its request path is identical to
  0.169.0's.
- **Probe evidence** (scratch HOME/CODEX_HOME, the exact config.toml
  the script writes, `OPENROUTER_API_KEY=dummy`): `codex exec`
  0.169.0 and 0.170.0 both send ordinary `POST /v1/responses` —
  top-level keys `model, stream, input, tools, tool_choice,
  parallel_tool_calls, reasoning, store, include, prompt_cache_key,
  client_metadata` — with no `Upgrade` header and zero WebSocket
  attempts across dozens of requests; `localhost`, `127.0.0.1` and
  `[::1]` each reach the matching listener. `codex doctor` on 0.170.0
  reports `provider: rec`, `wire_api: responses`,
  `websockets: false`, CODEX_HOME honoured; `exec --help` and
  `config.schema.json` show no new provider keys. With the pin below,
  `record-codex.sh` + a local SSE stub records 0.170.0 (and 0.169.0)
  again end-to-end.
- **Fix:** `scripts/gates/record-codex.sh` writes
  `base_url = "http://127.0.0.1:<port>/v1"` — the literal address the
  recorder binds, so resolver behaviour cannot reroute the hop.
  `scripts/gates/record-shapes.ts` additionally logs `upgrade`
  attempts and `clientError`s to its log (sockets still destroyed,
  nothing proxied) so a future transport change surfaces instead of
  producing an empty JSONL — the Files-block change is the
  recorder-side surfacing of the "moved to another transport" case
  this follow-up was told to check for, not a new accepted transport.
- **`CODEX_VERSION` stays 0.169.0.** The pin states the committed
  recording's provenance (`tests/fixtures/codex/recording.jsonl` is a
  0.169.0 artifact and was not refreshed — that refresh is the
  owner's fixture decision). 0.170.0 is verified recordable; moving
  the pin belongs to the recording refresh, not this fix.
- **Upstream references:** Codex 0.170.0 release notes
  (<https://github.com/openai/codex/releases/tag/rust-v0.170.0> —
  "Oversized WebSocket requests now fall back to HTTP without
  unnecessary retries", WebRTC realtime work) and the reworked
  outbound-route layer at tag `rust-v0.170.0`
  (`codex-rs/http-client/src/outbound_proxy.rs`, which resolves
  system/env proxy routes before connecting; see also
  openai/codex#56919, a loopback custom-provider routing regression
  in this version range).

## v1.5 fixture update — claude-code recording gains `ReportFindings` `findings[].severity` (2.1.328) (2026-11-19)

- **Owner-approved fixture change (the "task says so" exception to the
  fixture stop rule), scoped to exactly one file.** Claude Code 2.1.328
  adds a `severity` property to the built-in `ReportFindings` tool's
  `input_schema.properties.findings.items.properties`, between the
  existing `category` and `verdict`. The weekly replay (Live run
  44549011473, artifact `client-replay-44549011473`) shape-diffed
  2.1.328 against the fixture: `added request key: body
  tools[].input_schema.properties.findings.items.properties.severity`
  plus `.description`, `.enum` and `.type` (4 added, 17 removed; the
  removed keys are informational and stay). The owner approved the
  update in the v1.5 Task 17 escalation on PR #147 ("follow your
  recos") — exactly as PR #142 did for 2.1.327, and nothing else — and
  will set `ALLOW_FIXTURE_CHANGE` for the PR; CI showing "FIXTURE
  GUARD FAILED … all other checks passed" and nothing else red is the
  expected state.
- **What changed.** In every request line of
  `tests/fixtures/recordings/claude-code-thinking.jsonl` whose
  `bodyShape.tools[]` contains `ReportFindings` (7 lines: 4–10),
  `properties` gains
  `"severity":{"description":"<string:166>","type":"string","enum":["<string:9>","<string:12>","<string:3>"]}`
  after `category` and before `verdict` — the same shape and position
  as the fresh 2.1.328 recording in `tmp/replay-328/claude.jsonl`. No
  other line or key was touched; the fixture was not replaced by the
  fresh recording because that recording takes a shorter path and
  would drop the `thinking`/`signature` blocks and other keys the
  fixture exists to pin.
- **`git diff` verification** (each of the 7 changed lines differs only
  by the single inserted `severity` fragment; verified by comparing
  every line to its original and confirming
  `added.replace(severity_fragment, "") == removed` and valid JSON):
  `tests/fixtures/recordings/claude-code-thinking.jsonl | 14 +++++++-------
  1 file changed, 7 insertions(+), 7 deletions(-)`
- **shape-diff verification.**
  `./node_modules/.bin/ts-node scripts/gates/shape-diff.ts
  tmp/replay-328/claude.jsonl
  tests/fixtures/recordings/claude-code-thinking.jsonl` reports only
  removed keys (the fresh recording takes a shorter path) and
  `SHAPE DIFF: 0 added, 17 removed` — 0 added keys.
- **No test changes needed.** Nothing under `tests/` reads
  `tests/fixtures/recordings/`; the recording is only consumed by the
  live `scripts/gates/client-replay.sh` + `shape-diff.ts` gate (a
  conductor-run step), so no test pins the fixture's exact bytes or
  tool-property list.
- **Files changed:** `tests/fixtures/recordings/claude-code-thinking.jsonl`,
  `docs/decisions.md`. No files outside the Files block.
## v1.5 follow-up: pass-through abort traces (branch v1.5/passthrough-abort-trace)

- **Cause:** Gate B (v1.5 Task 17) — Claude Code through the
  `ollama-anthropic` preset in pass-through against a slow Ollama —
  abandons requests that wait too long, and `observe-check.ts
  --expect-passthrough` reported "a row is not marked pass-through"
  again. In `src/services/attempt-targets.ts` the catch rethrows on
  `ctx.signal?.aborted` BEFORE recording a hop, so when the client
  disconnects while a pass-through attempt still waits on the
  upstream's response headers the hops array stays empty and
  `markFailedPassthroughHop` (#150) returns early: its "an empty
  record means nothing reached an upstream" is false here — the
  request DID reach the upstream. The aborted trace was recorded as a
  translated request (no `passthrough`, no `preset`, a stale
  `canonical` body stage).
- **Rule:** the route record decides when it has a hop; when it is
  empty AND the client aborted mid-attempt, the attempt ctx's
  `inFlight` entry (set by `attemptTargets` before every `attempt()`
  call) decides instead — `markPassthrough` applies when
  `isPassthrough(source, entry)` holds on it. The services pass
  `inFlight` only when the abort signal actually fired, so a
  pre-upstream failure on a pass-through entry keeps the old verdict
  (nothing reached it). No hop is added for the aborted attempt:
  route record, `x-babelgate-attempts`, fallback behaviour and the
  routing summary counts are unchanged, and no provider-specific
  branch exists — `isPassthrough` is the generic check. Aborts during
  a canonical attempt or before any attempt started stay unmarked.
- **Files changed:**
  - `src/services/attempt-targets.ts` — new exported `AttemptCtx`
    interface (the previously inline ctx type) gains `inFlight?:
    ProviderEntry`, set at the top of each loop iteration.
  - `src/services/passthrough-trace.ts` — `markFailedPassthroughHop`
    gains an optional `abortedInFlight` entry, consulted only when
    the hop record is empty.
  - `src/services/chat.service.ts` — the attempt ctx is held in a
    typed variable; the catch passes `inFlight` when the client
    signal aborted (unary).
  - `src/services/chat-stream.service.ts` — the same (streaming).
  - `tests/integration/observe.test.ts` — three tests (aborted
    pass-through stream marked, aborted unary marked, aborted
    canonical attempt unmarked); the test yaml's `shimpreset` gained
    `timeout_ms: 1000` — the unary `postJson` is not tied to the
    client signal, so the hung upstream ends on the entry's own
    timeout after the client went away (the same no-hop path).
  - `src/services/attempt-targets.test.ts` — unit case: a client
    abort mid-attempt leaves `ctx.inFlight` naming the entry and the
    hop record empty.
  - `docs/decisions.md` — this entry.

## v1.5 Task 18 — CHANGELOG, roadmap, model report, 1.5.0 (2026-11-20) · OWNER GATE

- **Bundled prices refreshed** (`src/cost/prices.json`, committed
  separately as `chore: refresh bundled prices`): LiteLLM
  `model_prices_and_context_window.json` at commit
  `9a1e3bde9453f9b1316790fc51e6c098d9447d7b` (3 430 chat models,
  bundled 2026-11-16, v1.4 Task 15) → `dccecb97aed70c35be758e69fdebbbfdf9fb6e4d`
  (4 258 chat models, BerriAI/litellm `main` HEAD on 2026-11-20).
  Diff: 830 models added, 2 removed (both
  `bedrock/us-gov-{east,west}-1/claude-sonnet-4-5-20250929-v1:0`),
  19 price rows changed among the 3 428 models present in both. As in
  v1.4, the fetch needed `NODE_USE_ENV_PROXY=1` — the script's plain
  `fetch` does not read proxy env vars in this sandbox; the script
  itself is unchanged.
- **Version `1.5.0`** set via `npm version 1.5.0 --no-git-tag-version`:
  `package.json` and the two root `"version"` entries of
  `package-lock.json` only; nothing else in the lockfile moved
  (verified with `git diff`).
- **CHANGELOG `## [1.5.0] - 2026-11-20`** with the plan's sections —
  a "Correct everywhere" summary paragraph, then Added (reasoning for
  every client format incl. the shared `bg1.` envelope in Anthropic
  `signature` / Gemini `thoughtSignature`; `reasoning: false`; media —
  URL images, documents, tool-result images — behind the fetch guard;
  Anthropic/Chat pass-through; presets + gaps; embeddings; generated
  compatibility matrix; weekly client replay; signed releases),
  Changed (the plan's bolded line: reasoning requests from Claude
  Code, Chat, Gemini and Ollama clients now reach the provider —
  `reasoning: false` keeps 1.4 behaviour), Known limitations (spec
  §2.2: OpenAI-format embeddings inbound only, no pass-through for
  Gemini/Ollama sources, no PDF text extraction; envelope signatures;
  tool-result images refused on Chat/Ollama targets; stateless
  Responses carried over from 1.4; reasoning never crosses
  providers). Compare links: `[Unreleased]` → `v1.5.0...HEAD`,
  `[1.5.0]` → `v1.4.0...v1.5.0`. One correction made while drafting:
  returned Chat `reasoning_content` / Ollama `thinking` is dropped on
  decode for **every** target (conductor's call (b) — no origin), not
  only for signature-requiring ones as spec §3.1's older wording
  suggests; the entry says what the code does
  (`openai.adapter.ts:326`).
- **Roadmap** per the plan: status "v1.5 released — …" and
  "Next: v1.6 ("One command, free to start")"; "Last revised
  2026-11-16" unchanged (that is the revision spec's date, not the
  release date).
- **Model report measured** (`docs/conductor/model-report-v1.5.md`)
  from `usage-report.sh --version v1.5` (2026-11-20): $43.265 across
  17 sessions / 17 tasks ($26.215 Opus), median $1.829/task vs the
  ≈ $10 baseline (≈ 82% below, ≥ 40% target met); first-turn context
  median 26.5k (≤ 30k target met, was 48.9k). Caveats recorded in the
  file: tasks 6, 10, 16 have no attributed session (run under another
  project slug or unlogged); 16 sessions are `unattributed`
  ($17.049); task 17 is the outlier at $13.410.
- **Files outside the Files block:** none — all seven modified files
  (`CHANGELOG.md`, `package.json`, `package-lock.json`,
  `docs/roadmap.md`, `src/cost/prices.json`,
  `docs/conductor/model-report-v1.5.md`, `docs/decisions.md`) are
  named in the task's Files block.
- **Owner steps after merge** (in the PR body, not done here): tag
  `v1.5.0`, `npm publish`, the GHCR image via the tag, gate D —
  `npm audit signatures`, `cosign verify`, SBOM attached (the Task 13
  supply-chain patch is already applied, PR #139). Gates A–C passed
  per Task 17 (PR #153).
- **Gate D results (2026-11-20, run by the owner after the Task 18 merge):**
  - Tag `v1.5.0` on `241ffd8` (merge of PR #154); `release.yml` built,
    pushed and signed `ghcr.io/dorrabbkhan/babelgate:1.5.0`
    (digest `sha256:ba42b706f43b611a71267a7deaeca5dc626d1dc8b8cf6237a89110a35f4ee447`).
  - **`cosign verify`: PASS** against the `release.yml@refs/tags/v*`
    identity and the GitHub Actions OIDC issuer (claims validated,
    transparency-log entry verified offline, certificate chain verified).
  - **`npm audit signatures`: PASS** on a clean install of
    `babelgate@1.5.0`: 99 packages with verified registry signatures,
    22 with verified attestations. `npx -y babelgate@1.5.0 --help`
    starts. npm published by hand, so no provenance bundle for
    `babelgate` itself (owner decision 2026-11-18, see Task 13).
  - **SBOM:** `babelgate-1.5.0.cdx.json` generated with `npm sbom
    --sbom-format cyclonedx --omit dev`; 106 runtime dependencies
    (`npm ls --omit=dev --all --parseable`).
  - **Known after release:** `npm audit --omit=dev` on the published
    lockfile reports 5 advisories (1 critical `proxy-addr` 1.1.0–2.0.7,
    3 high `body-parser` 2.0.0–2.3.0, `path-to-regexp` 8.0.0–8.3.0,
    `zod` <4.6.6, 1 moderate `qs` 6.7.0–6.16.0). All have a fix
    through `npm audit fix` (lockfile bump); to be handled in a
    follow-up patch, not part of 1.5.0.

## v1.6 Task 1 — shape-diff ignores JSON Schema subtrees (spec §3.1, D7) · OWNER REVIEW

- **D7 rule.** `scripts/gates/shape-diff.ts` exports
  `SCHEMA_SUBTREES: readonly string[]`; `walkBody` still records the
  subtree root key itself (e.g. `body tools[].input_schema`) but does
  not descend below it, so schema *contents* are no longer shape.
  Every other rule is unchanged: tool `name`/`type` enums, input item
  types, SSE event types, new top-level keys and new keys inside a
  known block still exit 1, and removals stay informational (exit 0)
  — including a removed schema root, which is reported as its root
  key.
- **Subtree list** (per the plan's Interfaces block):
  `tools[].input_schema` (Anthropic), `tools[].function.parameters`
  (Chat), `tools[].parameters` (Responses),
  `tools[].functionDeclarations[].parameters` (Gemini),
  `output_config.format.schema`, `response_format.json_schema.schema`,
  `text.format.schema` (structured outputs), and Gemini
  `generationConfig.responseSchema` /
  `generationConfig.responseJsonSchema`.
- **Matching.** A body path matches a subtree when it equals the
  pattern or ends with it preceded only by `name[]` array segments —
  the plan's "any `[]` nesting prefix" — so a namespaced tool's schema
  (`tools[].tools[].input_schema`) is covered while a schema-looking
  path under a non-array key is not.
- **Why (PRs #142, #149).** Claude Code 2.1.327 added `cursor` to the
  built-in `ListAgents` tool's `input_schema.properties` and 2.1.328
  added `severity` to `ReportFindings`'s
  `input_schema.properties.findings.items.properties`; each addition
  failed the weekly replay and cost an owner-approved fixture PR
  (issue #148, spec E7). The fixtures keep the full schemas — they are
  evidence of what the client sent; D7 only changes what the diff
  compares.
- **Seeded repro files** (new, under `scripts/gates/fixtures/`, not
  `tests/fixtures/` — the fixture guard does not cover them and
  `vitest.config.ts` already excludes the directory):
  `scripts/gates/fixtures/shape-diff/pr142-{old,new}.jsonl` and
  `pr149-{old,new}.jsonl` hold one minimal shape line each
  reproducing the two diffs (verified: `cursor` under
  `tools[].input_schema.properties`, `severity` under
  `tools[].input_schema.properties.findings.items.properties`; each
  reported 4 added request keys before the change, 0 after).
- **Files changed:** `scripts/gates/shape-diff.ts`,
  `scripts/gates/shape-diff.test.ts`, `docs/decisions.md`; new
  `scripts/gates/fixtures/shape-diff/*.jsonl`. No files outside the
  Files block.

## v1.6 Task 2 — Codex pin to 0.171.0; recipe re-verified (spec §3.1, E8, E10) · D6

- **Pin.** `CODEX_VERSION` default is **0.171.0** in
  `scripts/gates/record-codex.sh` (and `scripts/gates/codex-edit.sh`,
  see below). 0.171.0 is the current `@openai/codex` release
  (npm `dist-tags.latest`, published 2026-11-20T00:51:29Z;
  `docs/research/2026-11-20-market-check.md` agrees —
  `rust-v0.171.0`).
- **Evidence (2026-11-20).** Live `client-replay` run 44744362690 on
  main `8c02ed8` already exercised codex-cli 0.171.0 (`@latest` via
  `CODEX_BIN`): gate PASS, recorded PASS, shape diff 0 added /
  0 removed against `tests/fixtures/codex/recording.jsonl` (spec E7).
  The source citation in `record-codex.sh`'s `--catalog` comment was
  re-verified at tag `rust-v0.171.0`: `model_catalog_json` is
  `codex-rs/config/src/config_toml.rs:422` and `ModelInfo` stays in
  `codex-rs/protocol/src/openai_models.rs`. The recipe re-verification
  and a fresh `record-codex.sh` run + `shape-diff.ts` on this branch
  are the conductor's network steps (plan steps 1–2); a shape
  addition is the only thing that changes the fixture (D6).
- **Files outside the Files block:**
  - `scripts/gates/codex-edit.sh` — carries the same `CODEX_VERSION`
    default and the same "recordings and spec E12–E19 are for
    codex-cli <v>" provenance comment; the task's step 2 recipe
    verification runs this script, so a stale 0.169.0 default would
    verify the recipe on the old release (or GATE WARN on every run
    with a newer codex). The pin is one logical value in both gate
    scripts, so both move together.
- **Files changed:** `scripts/gates/record-codex.sh`,
  `scripts/gates/codex-edit.sh`, `docs/recipes/codex.md`,
  `docs/decisions.md`. `tests/fixtures/codex/recording.jsonl`
  unchanged (fresh-recording diff pending the conductor's run; a D6
  replacement goes in a follow-up commit if the diff reports an
  addition). Issue closes (#148, #99) are plan step 4, after merge
  and a green scheduled replay.

## v1.6 Task 3 — `between_tools` thinking mapped (spec §3.6, E9, conductor's call b) · D6

- **Doc evidence.**
  https://platform.claude.com/docs/en/build-with-claude/thinking-troubleshooting:
  "Only Claude Sonnet 5.5 accepts `\"between_tools\"`, and it takes
  that value in place of `\"disabled\"`" — accepted "at effort
  `high` or below"; `xhigh`/`max` and a differing per-message
  effort 400.
  https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-sonnet-5-5:
  "To run Claude Sonnet 5.5 without up-front thinking, send
  `thinking: {\"type\": \"between_tools\"}`. It's the lowest
  thinking setting on this model" — the model may still write
  thinking blocks between tool calls. The SDK's
  `ThinkingConfigBetweenTools` is `{type}` only: no budget or
  other field the mapping could drop.
- **Mapping.** `thinking.type: "between_tools"` decodes to
  `config.reasoning` with the request's `output_config.effort`
  when it names a canonical ladder level (`"max"` lowers to
  `xhigh` with `reasoning_effort_lowered`, as for `adaptive`), else
  `"high"`, and always records
  `{stage:"decode", adapter:"anthropic", code:"thinking_mode_mapped", path:"thinking.type"}`
  (new note code). The shared `output_config.effort` decode moved
  into `wireEffort()`, used by both `adaptive` and `between_tools`.
  Encoding is unchanged: canonical effort encodes per target model
  as before — an Anthropic target gets `adaptive` + `output_config.effort`,
  never `between_tools` (conductor's call b); same-format
  `passthrough` keeps the client's bytes.
  Owner decision 2026-11-21: no-effort default is `high` (Anthropic's
  documented default), replacing the plan's `low`.
- **Files outside the Files block:**
  - `tests/integration/claude-code.test.ts` — the named test
    `"anthropic pass-through keeps between_tools bytes"` can only
    live in the pass-through suite: pass-through is a service-layer
    relay (`passthrough: true` provider), unreachable from the
    adapter unit test.
- **Files changed:** `src/transformers/adapters/anthropic.adapter.ts`,
  `src/transformers/adapters/anthropic.adapter.test.ts`,
  `tests/integration/claude-code.test.ts`, `docs/decisions.md`. No
  test pinned `between_tools` → `thinking_dropped`, so D6's
  replacement clause did not fire.

## v1.6 Task 4 — SEA build, UI from assets, process harness (spec §3.2, E1–E3)

- **Node 24 tooling finding.** Node 24.x (verified on v24.22.0 and
  https://nodejs.org/docs/latest-v24.x/api/single-executable-applications.html)
  has **no built-in SEA builder** — there is no `node --build-sea`;
  `node --help` shows only `--experimental-sea-config`, and the v24
  docs' documented pipeline is still that flag plus the **postject**
  injector. `postject` is therefore a dev dependency
  (`^1.0.0-alpha.6`, the version the docs prescribe; programmatic
  `inject()`, invoked rather than its CLI).
- **Node 24 pin.** `scripts/build-binary.ts` fails unless both the
  running Node and `--node` are 24.x — SEA assets and `node:sqlite`
  are more mature there than on 22 (spec §3.2), and the blob must be
  generated by the same version it is injected into. CI gains a
  Node 24 leg in Task 5; `engines` stays `>=22.13` for `npx`.
- **Dev deps (owner-pre-approved for Task 4).** `esbuild` (`^0.28.2`
  — already the version vite pulled in, now declared) bundles
  `dist/cli.js` to `dist-bin/babelgate.cjs` (platform node, format
  cjs, target node24, no externals beyond node:* builtins);
  `postject` injects. No runtime dependencies added.
- **SEA flags** (committed `sea-config.json`; build-binary merges in
  the resolved `main`/`output` and the generated `ui/…` asset map):
  `disableExperimentalSEAWarning: true` (that warning is noise in a
  shipped binary), `useSnapshot: false` (the main script would run
  at blob-generation time — wrong for a config-driven server),
  `useCodeCache: true` (same-platform builds only — CI builds each
  target on its native runner), `execArgvExtension: "env"` (the
  docs default; NODE_OPTIONS still reaches the binary).
- **Warnings.** The `node:sqlite` ExperimentalWarning is suppressed
  only by the existing `installSqliteWarningFilter` — code, matching
  that warning's name and message, nothing else (spec §3.4); no
  `--no-warnings` anywhere. The SEA-experimental notice is the one
  config flag above.
- **darwin injection order** per the docs: `codesign
  --remove-signature` → postject with `--macho-segment-name NODE_SEA`
  → ad-hoc `codesign --sign -` (D2, no Apple identity). Windows
  gets `babelgate.exe`; signing there is out of scope (D2).
- **`--version` exists now** (`src/cli.ts`): prints
  `babelgate <package.json version>`. package.json is read with
  `require("../package.json")` — tsc leaves it a file read
  (dist/cli.js → repo/package root), esbuild inlines it for the
  bundle, so the binary reports its version with no file beside it.
- **Process harness** (conductor's call a): `tests/process/` spawns
  the gateway as a real process — `$BABELGATE_BIN` when set, else
  `node dist/cli.js` — against a mock upstream on 127.0.0.1:0 that
  replays recorded bodies; every provider type in the generated
  babelgate.yaml points at it and the request's `provider/model`
  picks the dialect. HOME is always a path with a space (Review
  Focus 5). It binds only IPv4 loopback and uses no external
  network; it runs only under `npm run test:process`.
- **Files outside the Files block:**
  - `src/app.ts` — the production wiring the Interfaces block names
    ("passes it when `isSea()`"): the `/ui` mount hands `uiStatic`
    the SEA asset source.
  - `src/cli.ts` — the `--version` flag the named test exercises did
    not exist; no product behaviour changes otherwise.
  - `vitest.config.ts` — excludes `tests/process/**` and
    `dist-bin/**` so `npm test` / `check.sh` never spawn processes
    or scan build output (the conductor note's "only
    `npm run test:process` runs it" is otherwise violated: the
    default include would pick the suite up).
  - `package-lock.json` — the package.json change's lockfile half;
    both were owner-reserved for this task.
  - `tests/process/replays/openai/{text,tool_call}.json` — recorded
    non-streaming Chat Completions bodies verbatim from
    `tests/fixtures/openai.json`; the streams corpus has no
    non-streaming twin for these cases, and Global Constraints make
    new files under `tests/process/replays/` additions, not fixture
    changes.
- **Files changed:** created `scripts/build-binary.ts`,
  `sea-config.json`, `src/utils/sea.ts`, `src/utils/sea.test.ts`,
  `tests/process/{harness,mock-upstream,binary.process.test}.ts`,
  `tests/process/gateways/babelgate.ts`,
  `tests/process/replays/openai/{text,tool_call}.json`,
  `vitest.process.config.ts`; modified `src/ui-api/static.ts`,
  `src/ui-api/static.test.ts`, `src/utils/logger.ts`,
  `package.json`, `package-lock.json`, `.gitignore`,
  `vitest.config.ts`, `src/app.ts`, `src/cli.ts`,
  `docs/architecture.md`, `docs/decisions.md`.

## v1.6 Task 5 — binaries in CI (spec §3.2, D2) · OWNER GATE

- **CI gains a Node 24 leg** — `check` becomes
  `matrix: node-version: [22, 24]` so the runtime the binary ships on
  is tested on every PR (spec §3.2); `docker build .` and the fixture
  guard run on both legs.
- **Release matrix, native runners only** (spec §3.2, no
  cross-injection): `{linux-x64: ubuntu-latest, linux-arm64:
  ubuntu-24.04-arm, darwin-arm64: macos-latest, darwin-x64:
  macos-15-intel, win-x64: windows-latest}`, each `npm ci` → `npm run build:binary` →
  `BABELGATE_BIN=dist-bin/babelgate[.exe] npm run test:process` →
  archive `babelgate-<v>-<target>.tar.gz` (`Compress-Archive` zip on
  Windows; `<v>` is the tag minus the leading `v`) →
  `upload-artifact`. Matrix fail-fast plus `release-files`
  `needs: binaries` means a failing target fails the release: no
  partial publish. win-x64's suite has never run; spec §3.2 makes its
  failure an escalation, not a silent drop.
- **Join job `release-files`** downloads every archive, then:
  `npm sbom --sbom-format cyclonedx --omit dev` →
  `babelgate-<v>.cdx.json`, `ts-node scripts/packaging/checksums.ts
  release` → `SHA256SUMS`, `cosign sign-blob --yes --bundle
  <f>.sigstore.json <f>` for every archive and `SHA256SUMS`, and
  uploads one `release-files` artifact.
- **Interface deviation 1 — bundle files, not `.sig` + `.pem`.**
  `sigstore/cosign-installer@756fe2d2… # v4.1.3` (the pin the docker
  job already uses) installs cosign **v3.1.4**, whose `sign-blob`
  dropped `--output-signature`/`--output-certificate`; its only
  verification-material output is `--bundle`. One
  `<file>.sigstore.json` carries signature + certificate + Rekor
  proof, and `cosign verify-blob --bundle` (documented in
  SECURITY.md) verifies it. Pinning cosign v2 to keep two files was
  rejected: installing an older major to preserve a filename layout
  buys nothing.
- **Interface deviation 2 — `release-files` artifact, owner
  attaches.** The interface's "attaches all to the GitHub release"
  collides with the standing owner decision (v1.5 Task 13):
  releases are created by hand, `gh release create`/`upload` never
  run in CI. So the join job stages everything into one workflow
  artifact; the owner attaches `release/*` to the hand-created
  release — the same mechanism the v1.5 SBOM already uses. The
  `cdx.json` is now generated inside the job (CI-verified `npm
  ci` tree) rather than on the maintainer's machine; spec §3.2's
  "listed in the CycloneDX SBOM" is read as *attached alongside*,
  since `npm sbom` describes npm packages and cannot list binary
  files.
- **Interface deviation 3 — `darwin-x64` on `macos-15-intel`, not
  `macos-13`.** The plan's Task 5 interface literally names
  `darwin-x64: macos-13`, but GitHub retired the `macos-13` runner
  image on 2025-12-04
  (https://github.blog/changelog/2025-09-19-github-actions-macos-13-runner-image-is-closing-down/),
  so a `macos-13` leg would never start and every release tag
  would fail. `macos-15-intel` is the Intel replacement the notice
  names; GitHub supports it until about August 2027.
- **Files outside the Files block:** `scripts/build-binary.ts` —
  the owner-approved fix carried from Task 4
  (docs/conductor/notes/v1.6/task5.md): `npm` resolves to `npm.cmd`
  on the win-x64 runner and Node ≥ 18.20.2 refuses to spawn
  `.cmd`/`.bat` without a shell (CVE-2024-27980). `runNpm` prefers
  `process.execPath <npm_execpath>` — the `npm-cli.js` npm itself
  exports — so no shell runs even on Windows; the plain-`npm`
  fallback adds `shell: true` on win32 only, with fixed arguments.
- **`scripts/packaging/checksums.ts`** is a real module (exported
  `sha256sums(dir)`/`writeSha256sums(dir)` behind a
  `require.main === module` guard) so the tests exercise the same
  code the join job runs; output verified against
  `sha256sum --check`.
- **Files changed:** created
  `docs/conductor/patches/v1.6-task5-binaries.patch` (real
  `git diff`; `git apply --check` passes on origin/main and the
  patched files parse as YAML), `scripts/packaging/checksums.ts`,
  `scripts/packaging/checksums.test.ts`; modified `SECURITY.md`,
  `docs/decisions.md`, `scripts/build-binary.ts`. `.github/` stays
  untouched (workflow files are only ever changed by the owner
  applying a patch).

## v1.6 Task 5 follow-up — process harness on Windows; release matrix fail-fast off · OWNER REVIEW

Follow-up to the Task 5 entry above (PR #163, merged). Not a plan task:
the owner's dry run of the release matrix (run 44898806859 on a scratch
branch) passed linux-x64, linux-arm64, darwin-arm64 and darwin-x64 9/9,
but win-x64 (Node 24) failed 2/9 on the first run and 1/9 after the
owner added `USERPROFILE` next to `HOME` in the harness. Two causes:

- **Cause 1 — `os.homedir()` reads `USERPROFILE` on Windows, not
  `HOME`.** The suite only set `HOME`, so the binary under test wrote
  its data under the runner's real profile instead of the test workDir.
  `USERPROFILE` is now set to the same value wherever the suite sets
  `HOME` for a gateway: the shared spawn env in
  `tests/process/gateways/babelgate.ts` and the inline spawn in the
  "binary writes nothing to cwd" test in
  `tests/process/binary.process.test.ts`.
- **Cause 2 — Windows `SIGTERM` is a hard kill; the shutdown flush
  never runs.** `stop()` in `tests/process/gateways/babelgate.ts` sends
  `child.kill("SIGTERM")`, which on Windows terminates the process
  unconditionally, so the SIGTERM shutdown flush in `src/index.ts`
  (which calls `resetUsageStore()` → `flush()`) never executes. The
  usage store also flushes on a 250 ms timer (`FLUSH_MS` in
  `src/observe/sinks/usage-store.ts`), but the test stopped the gateway
  right after the 200 response, before the timer fired — the queued row
  was lost (`expected 0 to be greater than 0`). Fix in the test only:
  after the 200 response and before `s.gw.stop()`, the "usage row
  written under HOME/.babelgate" test now polls `COUNT(*) FROM
  requests` with a fresh read-only `DatabaseSync` per attempt, every
  100 ms up to 5 s, catching errors while the file or table does not
  exist yet, and fails with a clear message if no row appears. Every
  existing assertion is unchanged — the `existsSync` check and the
  `n > 0` check after `stop()` still run.

- **Release matrix `fail-fast: false`.** The regenerated
  `docs/conductor/patches/v1.6-task5-binaries.patch` adds
  `fail-fast: false` as the first key under the `binaries` job's
  `strategy:` so one failing platform no longer cancels the other legs —
  a release run shows every leg's result. `release-files` still
  `needs: binaries`, so a failing leg still blocks the publish. The
  patch was regenerated mechanically (scratch copies in the gitignored
  `tmp/` + `git diff`), not hand-edited; `git apply --check` passes
  against `main` and both patched workflows parse as YAML with
  `fail-fast` under `binaries`.
- **Windows proof:** this session runs Linux only and cannot execute
  workflows or a Windows runner — the proof is the owner's re-run of
  the release-matrix dry run on this branch.
- **Known consequence (accepted, not fixed here):** on Windows a hard
  kill of the process (e.g. `child.kill`, Task Manager) can lose up to
  250 ms of queued usage rows, because the shutdown flush never runs;
  Ctrl+C (SIGINT) still flushes via the normal shutdown path. No
  product code changed.
- **Files changed (all outside any plan Files block, named in full):**
  `tests/process/gateways/babelgate.ts`,
  `tests/process/binary.process.test.ts`,
  `docs/conductor/patches/v1.6-task5-binaries.patch`,
  `docs/decisions.md`. `.github/workflows/*` stay untouched — the
  owner applies the patch.

## v1.6 Task 6 — installers, Homebrew formula, winget manifests (spec §3.2, D2–D4, Review Focus 4) · OWNER GATE

- **Signatures are Sigstore bundles.** Both installers verify with
  `cosign verify-blob --bundle <file>.sigstore.json
  --certificate-identity-regexp
  '^https://github\.com/dorrabbkhan/babelgate/\.github/workflows/release\.yml@refs/tags/v.*$'
  --certificate-oidc-issuer
  https://token.actions.githubusercontent.com` — the exact command
  SECURITY.md documents — for `SHA256SUMS` first and then the archive,
  when `cosign` is on PATH. A cosign failure aborts (no "unsigned is
  fine" fallback). With no cosign the install proceeds after the
  SHA-256 check and prints one line saying the signature was not
  checked and how to check it.
- **SHA-256 is checked against the archive's own SHA256SUMS line
  only.** SHA256SUMS lists every release file (all five archives plus
  the CycloneDX SBOM), so a whole-file `sha256sum --check` /
  `shasum -a 256 -c` would fail on the files that were not downloaded
  (`shasum` has no `--ignore-missing`). install.sh extracts the one
  line for `babelgate-<v>-<target>.tar.gz` with awk and compares
  hashes itself; install.ps1 matches the line with a regex and
  compares `Get-FileHash -Algorithm SHA256`. A missing line or a
  mismatch aborts.
- **Archive layout.** `babelgate-<v>-<target>.tar.gz` holds a single
  `babelgate` at the archive root; the win-x64 zip holds
  `babelgate.exe` — matching release.yml's `tar -czf … -C dist-bin
  babelgate` / `Compress-Archive`. `<v>` carries no leading `v` in
  file names; the release tag and URL directory do (`v<v>`).
- **Failure safety (Review Focus 4).** Everything downloads into a
  temp dir created inside the install dir
  (`mktemp -d "$dir/.babelgate-install.XXXXXX"` /
  `New-Item $Dir\.babelgate-install.<random>`), so the final `mv` /
  `Move-Item` is a same-filesystem rename; the temp dir is removed on
  any exit (`trap` on EXIT plus HUP/INT/TERM → exit in sh,
  `try/finally` in ps1). A mismatch leaves no partial or replaced
  file and an existing binary byte-identical — the tests assert the
  install dir's listing and the old binary's bytes.
- **Tests are hermetic.** install.test.ts binds `127.0.0.1` (IPv4
  explicitly), serves a fake tar.gz plus a SHA256SUMS computed in the
  test, and points the script at it via `BABELGATE_INSTALL_BASE_URL`.
  `PATH=/usr/bin:/bin` keeps cosign off PATH; one test prepends a
  stub `cosign` that exits non-zero to prove a verification failure
  aborts. `spawn` is async — a `spawnSync` would freeze the event
  loop while the script's curl waits on the in-process server.
- **shellcheck without `.skip`.** The shellcheck test probes
  `command -v shellcheck` at runtime: absent locally it prints a
  warning and returns; absent with `process.env.CI` set it fails
  (GitHub's ubuntu runners carry shellcheck). No `it.skipIf`/`.skip`.
- **install.ps1 is untested here** — no `pwsh` in the sandbox or CI.
  It mirrors install.sh (`Set-StrictMode`,
  `$ErrorActionPreference = 'Stop'`, `Invoke-WebRequest`,
  `Get-FileHash`, `Expand-Archive`, same temp-then-move rule, default
  dir `%LOCALAPPDATA%\babelgate\bin`); the tests assert the
  essentials of its text. The owner/Windows leg verifies it end to
  end.
- **render.ts → `dist-packaging/`** (gitignored; rendered output is
  never committed). It reads archive hashes from the given
  SHA256SUMS by exact archive name and exits non-zero naming the
  missing target. The formula carries the four tarball URLs + sha256
  (`on_macos`/`on_linux` × arm/intel) and `test do` asserts
  `babelgate --version` prints the package version. The winget
  manifests use schema 1.9.0, `InstallerType: zip` +
  `NestedInstallerType: portable` +
  `PortableCommandAlias: babelgate`, and the win-x64 zip's
  `InstallerSha256` in upper-case hex (winget convention). Output
  lands at `winget/manifests/d/dorrabbkhan/babelgate/<v>/`, the exact
  winget-pkgs fork layout. `winget validate` was not run (no winget
  in the sandbox); the test pins required fields and value shapes
  instead.
- **Latest-version lookup.** Without `--version`, install.sh resolves
  `releases/latest` through the GitHub API (overridable via
  `BABELGATE_INSTALL_API_URL`); all tests pass `--version`
  explicitly, so the path is exercised only manually.
- **Files outside the Files block:** `.gitignore` — added
  `/dist-packaging/` so `render.ts`'s default output directory can
  never be committed.
- **Files changed:** created `install/install.sh`,
  `install/install.ps1`, `install/test/install.test.ts`,
  `packaging/homebrew/babelgate.rb.tmpl`,
  `packaging/winget/dorrabbkhan.babelgate.installer.yaml.tmpl`,
  `packaging/winget/dorrabbkhan.babelgate.locale.en-US.yaml.tmpl`,
  `packaging/winget/dorrabbkhan.babelgate.version.yaml.tmpl`,
  `scripts/packaging/render.ts`, `scripts/packaging/render.test.ts`;
  modified `.gitignore`, `docs/decisions.md`.

## v1.6 Task 6 patch: install scripts are ASCII-only

- **Cause.** `install/install.ps1` carried em dashes (U+2014) in
  messages and comments and had no BOM. Windows PowerShell 5.1 reads
  a BOM-less script as the ANSI code page: each em dash becomes the
  bytes `â€”`, whose trailing `”` (U+201D) is a quote to PowerShell
  and ends the string early — the script failed to parse and never
  ran (found by the owner on a Windows VM, 2026-11-22).
  `install/install.sh` carried the same characters. Both scripts are
  now pure ASCII: `—` → `-`, `§` → `section`; every message's
  meaning and other words are unchanged.
- **Rule.** Any script a user pipes into a shell or runs on Windows
  PowerShell 5.1 stays ASCII — no smart quotes, dashes or `§` in
  messages or comments.
- **Guard.** `install/test/install.test.ts` reads each script as
  bytes and asserts no byte above 0x7F, listing the offending line
  numbers on failure (`install.ps1 is ASCII only`,
  `install.sh is ASCII only`).
- **Files changed:** modified `install/install.ps1`,
  `install/install.sh`, `install/test/install.test.ts`,
  `docs/decisions.md`.

## v1.6 Task 6 patch: winget schema headers

- **Finding.** On the owner's Windows 11 VM (winget 1.11.510,
  2026-11-22), `winget validate --manifest <rendered 1.6.0-rc.1
  folder>` printed "Manifest validation succeeded with warnings" and
  exited non-zero, one warning per file: `Manifest Warning: Schema
  header not found.` The same run verified the installer hash and the
  manifest fields, so only the header was missing.
- **Fix.** winget looks for a
  `# yaml-language-server: $schema=...` first line (wingetcreate
  writes it; microsoft/winget-pkgs manifests carry it). Added it as
  line 1 of `packaging/winget/dorrabbkhan.babelgate.installer.yaml.tmpl`
  (`winget-manifest.installer.1.9.0.schema.json`),
  `packaging/winget/dorrabbkhan.babelgate.locale.en-US.yaml.tmpl`
  (`winget-manifest.defaultLocale.1.9.0.schema.json`) and
  `packaging/winget/dorrabbkhan.babelgate.version.yaml.tmpl`
  (`winget-manifest.version.1.9.0.schema.json`).
- **Schema-URL source.** The URLs are the ones wingetcreate
  (https://github.com/microsoft/winget-create) writes and
  winget-pkgs manifests carry; they were named in the task
  instructions and were not re-fetched in the sandbox.
- **Files changed:** modified
  `packaging/winget/dorrabbkhan.babelgate.installer.yaml.tmpl`,
  `packaging/winget/dorrabbkhan.babelgate.locale.en-US.yaml.tmpl`,
  `packaging/winget/dorrabbkhan.babelgate.version.yaml.tmpl`,
  `scripts/packaging/render.test.ts`, `docs/decisions.md`.

## v1.6 Task 7 — preset tiers; free and cheap presets; `babelgate presets` (spec §3.3, E5)

- **`openrouter-free` base_url is `https://openrouter.ai/api`, not the
  plan parenthetical's `https://openrouter.ai/api/v1`.** babelgate
  appends `/v1/chat/completions` itself, so the plan's literal value
  would have produced `/api/v1/v1/chat/completions`. The corrected
  value is the one docs/recipes/openai-compatible-providers.md
  live-tests in the release gate and tests/live/live.helpers.ts:54
  documents ("NOT `.../api/v1`"); OpenRouter's quickstart gives the
  full endpoint `https://openrouter.ai/api/v1/chat/completions`.
- **`passthrough` is implied on `tier: "shim"` presets only** (spec
  §3.3; Global Constraints). `src/config/yaml-config.ts` now checks
  `preset.tier === "shim"`; the five v1.5 Anthropic presets carry
  `tier: "shim"` and behave exactly as before. Free/cheap presets
  ride the canonical path; a `preset:` on a `gemini` or non-shim
  `openai` entry still fills type/base_url/api_key_env/gaps.
- **`providerPresetSchema` (zod) guards the table** — `docs`,
  `verified` (YYYY-MM-DD) and `tier` are required; `PROVIDER_PRESETS`
  is parsed at module load so a preset without evidence fails at
  startup. `suggested`/`max_output_tokens` stay unset: Task 8 fills
  only models proven on the edit task.
- **Preset verifications, 2026-11-22** (each against the provider's
  own docs; base URLs follow babelgate's "drop the /v1" rule from
  docs/recipes/openai-compatible-providers.md):
  - `openrouter-free` (free): `POST
    https://openrouter.ai/api/v1/chat/completions`,
    `Authorization: Bearer $OPENROUTER_API_KEY` —
    https://openrouter.ai/docs/quickstart; free `:free` model
    variants with per-day limits —
    https://openrouter.ai/docs/faq. Sign-up:
    https://openrouter.ai/keys.
  - `gemini-free` (free): `x-goog-api-key: $GEMINI_API_KEY` at
    `https://generativelanguage.googleapis.com/v1beta/...` —
    https://ai.google.dev/gemini-api/docs/quickstart; Free usage
    tier — https://ai.google.dev/gemini-api/docs/rate-limits.
    Sign-up: https://aistudio.google.com/apikey.
  - `groq` (free): OpenAI SDK base_url
    `https://api.groq.com/openai/v1`, `GROQ_API_KEY` —
    https://console.groq.com/docs/openai; free tier —
    https://console.groq.com/docs/rate-limits. Sign-up:
    https://console.groq.com/keys.
  - `nvidia-nim` (free): `https://integrate.api.nvidia.com` +
    `POST /v1/chat/completions`, `Bearer $NVIDIA_API_KEY` —
    https://docs.api.nvidia.com/nim/reference/llm-apis; free
    prototyping tier (~40 RPM, no card) — build.nvidia.com FAQ.
    Sign-up: https://build.nvidia.com.
  - `cerebras` (free):
    `https://api.cerebras.ai/v1/chat/completions`,
    `CEREBRAS_API_KEY`, "Free accounts have lower per-minute
    limits" — https://inference-docs.cerebras.ai/quickstart.
    Sign-up: https://cloud.cerebras.ai.
  - `deepseek` (cheap): `base_url (OpenAI) =
    https://api.deepseek.com`, `DEEPSEEK_API_KEY` —
    https://api-docs.deepseek.com/quick_start/quick_start (the /v1
    path is the documented OpenAI-compat alias; pricing at
    /quick_start/pricing). Sign-up:
    https://platform.deepseek.com/api_keys.
- **Files outside the Files block:** `src/cli.ts` — the task's
  interface requires `babelgate presets` to print and exit 0; the
  only argv entry point is `parseCliArgs`/`main` there (positional
  `presets` parsed via `allowPositionals`, printed before config
  discovery so the command needs no babelgate.yaml).
- **Files changed:** created `src/cli-presets.ts`,
  `src/cli-presets.test.ts`, `src/config/provider-presets.test.ts`;
  modified `src/config/provider-presets.ts`,
  `src/config/gateway.schema.ts`, `src/config/yaml-config.ts`,
  `src/cli.ts`, `docs/decisions.md`.

## v1.6 Task 8 — first run: `--provider`, `--preset codex`, key guidance (spec §3.3, E5, E11)

- **`--provider` is an env-path flag** (conductor's call c): it sets
  `TARGET_API`, `<TYPE>_API_BASE_URL`, `TARGET_PRESET` and
  `TARGET_API_KEY_ENV` — the *name* of the variable the key is read
  from, so no secret is copied between variables. env-config reads
  `process.env[TARGET_API_KEY_ENV]`, falls back to the preset's
  `api_key_env`, then the `<TYPE>_API_KEY` default; the missing-key
  error names the effective variable. A preset with no `api_key_env`
  is keyless (like `ollama`). `TARGET_PRESET` must name a preset in
  `PRESET_NAMES` and lands on the provider entry as `preset` (the
  free-tier 429 hint in Task 9 and the UI label in Task 14 read it).
- **`--provider` is refused with a config file** (like `--target`)
  and also with `--target`/`--base-url`, which it already fills —
  the plan named only the config refusal; combining either would be
  contradictory input.
- **Missing-key line** (plan's literal string): `<provider>` is
  rendered as the preset name — `OPENROUTER_API_KEY is not set. Get a
  key at https://openrouter.ai/keys (free tier per openrouter-free
  docs on 2026-11-22).` The tier word comes from `preset.tier`
  (`free`/`cheap`/`shim`), so a cheap preset never claims a free
  tier; a preset without `signup_url` prints `See <docs>` instead.
  The check runs before listening whenever TARGET_PRESET resolves,
  covering hand-set env as well as `--provider`.
- **`--preset codex` writes `~/.babelgate/codex-model-catalog.json`
  only** (verified: the whole `find home -type f` output is that one
  file). The printed block is the recipe's config.toml with
  `base_url` on the actual port plus `model_catalog_json` (the recipe
  block lacks the key because it never generates a catalog). The
  catalog's `slug`/`display_name` are replaced by the effective model
  — `--model` > `suggested.codex` > `"babelgate"` — so Codex resolves
  the entry instead of its unknown-slug fallback (owner decision A,
  scripts/gates/codex-edit.sh).
- **`src/codex-model-catalog.json` is a copy of
  `examples/codex-model-catalog.json`.** The npm package ships only
  `dist/` and the SEA binary has no examples/, so the template is
  imported (esbuild inlines it); a parity test in `src/cli.test.ts`
  fails if the two drift.
- **EADDRINUSE prints the plan's one line and exits 1**; the port
  comes from the listen error's `port` property (which also covers a
  yaml-set port), with `PORT`/3000 as fallback.
- **`suggested`/`max_output_tokens` stay unset** in
  `src/config/provider-presets.ts`: plan Step 4 fills `suggested`
  only for models proven on the edit task by the conductor's live
  run, and provider output caps are model-dependent, not
  provider-wide (per the providers' docs: DeepSeek accepts up to
  384K, Groq/Cerebras list per-model caps), so no preset claims a cap
  without a proven model. The mechanism — `TARGET_MAX_OUTPUT_TOKENS`
  env and `CLAUDE_CODE_MAX_OUTPUT_TOKENS` in the claude-code export
  lines (E11) — is wired and tested with a synthetic value.
- **cli.ts split** (hard rule 7): it would have grown to ~530 lines;
  the §3.3 first-run helpers and startup print helpers moved to
  `src/cli-first-run.ts` (providerWanted, effectiveProviderPreset,
  missingKeyError, clientInstructions, endpointLines, usageLines,
  codexConfigToml, writeCodexCatalog). cli.ts stays at ~410 lines as
  the thin entry point.
- **Files outside the Files block:** `src/cli-first-run.ts` (the
  split above), `src/codex-model-catalog.json` (the embedded catalog
  template above), `src/config/provider-presets.test.ts` (tests for
  the `suggested` values recorded from the conductor's Step 4 live
  run (fix round 1); the Files block names
  `src/config/provider-presets.ts` but not its test file).
- **Files changed:** created `src/cli-first-run.ts`,
  `src/codex-model-catalog.json`; modified `src/cli.ts`,
  `src/cli.test.ts`, `src/config/env-config.ts`,
  `src/config/env-config.test.ts`, `src/config/provider-presets.ts`,
  `src/config/provider-presets.test.ts`, `docs/decisions.md`.
- **Step 4 live results (conductor, 2026-11-22):**

  | preset | client | model | result |
  |---|---|---|---|
  | gemini-free | claude-code | gemini-3.8-flash | PASS (23 s, 8 requests, all 200) |
  | gemini-free | codex | gemini-3.8-flash | PASS (22 s, 7 requests, all 200; catalog written under ~/.babelgate) |
  | openrouter-free | claude-code | poolside/laguna-s-2.1:free | FAIL: upstream 404 "no longer available on OpenRouter" |
  | openrouter-free | claude-code | qwen/qwen3-coder:free, openai/gpt-oss-120b:free, z-ai/glm-4.5-air:free, moonshotai/kimi-k2:free, deepseek/deepseek-chat-v3.1:free | FAIL: upstream 404 "This model is unavailable for free" |
  | groq, nvidia-nim, cerebras, deepseek | — | — | not run: no key available to the conductor |

  Driver: the edit task from scripts/gates/claude-code-edit.sh /
  codex-edit.sh with babelgate started as `--preset <client>
  --provider <preset> --model <m>` on this branch (clean env). No
  passing model → no suggestion (spec §3.3). `openrouter-free`: see
  round 2.
- **Step 4 live results, round 2 (conductor, 2026-11-23,
  owner-provided keys):**

  | preset | model | claude-code | codex |
  |---|---|---|---|
  | openrouter-free | nvidia/nemotron-3-ultra-550b-a55b:free | PASS (32 s) | PASS (22 s) |
  | openrouter-free | nvidia/nemotron-3.5-super-vl:free | PASS (22 s) | PASS (20 s) |
  | openrouter-free | dots-studio/dots-3-note-preview:free | PASS (18 s) | PASS (16 s) |
  | openrouter-free | recursive/flint-v1.0:free | PASS (20 s) | FAIL: 429 "free-models-per-day" (account daily cap) |
  | openrouter-free | google/gemma-4-31b-it:free, google/gemma-4-26b-a4b-it:free | FAIL: 429 "Provider returned error" | — |
  | nvidia-nim | nvidia/nemotron-3-ultra-550b-a55b | PASS (17 s) | PASS (18 s) |
  | nvidia-nim | moonshotai/kimi-k3.1-pro | FAIL: 21 of 22 attempts hit the 30 s upstream timeout | — |
  | cerebras | gpt-oss-120b, TARGET_MAX_OUTPUT_TOKENS=32768 | PASS (71 s, 3×429 retried) | PASS (59 s) |
  | cerebras | qwen-3.8-27b (cap 32768 and 16384) | FAIL: upstream 400 | — |
  | groq | openai/gpt-oss-120b, qwen/qwen3.8-27b | FAIL: 413 tokens-per-minute limit of the on_demand tier (one Claude Code request exceeds it) | — |
  | deepseek | deepseek-flash, deepseek-v4-pro | FAIL: 402 "Insufficient Balance" | — |

  Suggestion per preset = the passing model with the most OpenRouter
  traffic for openrouter-free (fewest provider 429s); the only
  passing model elsewhere. The nvidia-nim pass also confirms the key
  variable `NVIDIA_API_KEY`. OpenRouter's free cap without credits
  is 50 requests/day; one edit task used 5–9 requests.

  `src/config/provider-presets.ts` changes for round 2: `suggested`
  added to `openrouter-free`
  (nvidia/nemotron-3-ultra-550b-a55b:free for both client presets),
  `nvidia-nim` (nvidia/nemotron-3-ultra-550b-a55b) and `cerebras`
  (gpt-oss-120b); `max_output_tokens: 32768` added to `cerebras`
  only.

## v1.6 Task 8a — Chat encoder never sends an empty assistant message (spec §3.3; v1.4 spec §3.3)

- **The replayed shape that produced the empty message** (found via
  the decode→encode test built from Codex's turn-2 input): a Chat
  reply of `content: null` + `reasoning_content` + `tool_calls`
  decodes to canonical `[{reasoning},{text:""}]` + `toolCalls`; the
  Responses encode emits that as a `reasoning` (bg1) item, an
  **empty `output_text` message item** and a `function_call` item;
  the replayed input decodes back to two adjacent canonical
  assistant messages — `[{reasoning},{text:""}]` and `""` +
  `toolCalls`. For a non-`reasoning_passback` target (the
  `deepseek` preset sets no passback flag),
  `stripReasoningForTarget` removes the reasoning part and leaves
  `[{text:""}]`; the old encoder sent any parts array as
  `content: null` with no `tool_calls`/`reasoning_content` — the
  `{role:"assistant",content:null}` DeepSeek 400s on
  ("Invalid assistant message: content, tool_calls or
  reasoning_content must be set",
  https://api-docs.deepseek.com/api/create-chat-completion). Both
  candidate shapes in the plan converge here; the root cause is
  encode-side, so `responses.items.ts` is unchanged.
- **Two wire rules in `fromCanonicalRequest`** (holds for every
  Chat target, no provider branch): (1) an assistant message with
  no text, no tool calls and no surviving `reasoning_content` is
  not sent — a `field_dropped` note at `messages[<i>]` where `<i>`
  is the canonical index; (2) an encoded assistant tool-call
  message directly after another assistant message folds into it —
  the single `content` + `tool_calls` shape Chat defines (the plan
  names the text→calls pair; consecutive call messages — parallel
  calls from one decoded turn — concatenate onto it too, since a
  real turn boundary always has a user/tool message between).
  Merging after dropping keeps tool-call/tool-result pairing valid:
  a dropped message never had `tool_calls`, so no `tool` result is
  orphaned. "Same turn" is positional — canonical carries no turn
  marker, and adjacent assistants can only come from one turn's
  items or a replayed history.
- **Assistant `content` now keeps its text from parts arrays**:
  `assistantText` joins text parts with `"\n"` (the
  `toolResultText`/Ollama convention); before, any array encoded
  `content: null` and the text was silently lost — the "no text"
  rule could not have been evaluated without it. A no-text kept
  message preserves the old shape per input kind (`""` → `""`,
  array → `null`); DeepSeek's own tool-call replies use the same
  two shapes.
- **Files outside the Files block:**
  `tests/contracts/encoder-stability.test.ts` — the appended-turn
  property failed on the designed merge (a bare assistant
  tool-call turn after a bare assistant folds into it — not a new
  turn, same wire-rule class as the generator's existing bare
  `tool` exclusion for Anthropic's merge). The generator now
  prepends a `user` message to an appended assistant tool-call
  turn so the append models a real turn boundary; the assertion
  itself is unchanged (`toEqual(before)`), flagged not loosened
  per the v1.3 Task 4 precedent.
- Owner decision 2026-11-23: option 3 (keep the merge; the
  encoder-stability generator change is approved; the excluded case
  is pinned by an exact test) — the generator keeps prepending a
  user message to an appended assistant tool-call turn, and
  `it("appended assistant tool-call after an assistant folds into
  it on the chat wire")` pins that merge as a documented wire rule
  with fixed input and `toEqual` assertions.
- **Step 5 live run (conductor, 2026-11-23)** — driver: the Task 8
  edit-task driver, `--preset <client> --provider deepseek --model
  <m>`, on commit 0903d1e:

  | Client | Model | Runs | Result |
  |---|---|---|---|
  | codex | deepseek-flash | 3 | 3/3 PASS, 5 requests each, all 200, no upstream 400 |
  | codex | deepseek-v4-pro | 3 | 3/3 PASS, 5 requests each, all 200, no upstream 400 |
  | claude-code | deepseek-flash | 1 | PASS, 7 requests (2× 400 side requests, same count as Task 8 before this PR; the json_schema gap, Task 8b) |
  | claude-code | deepseek-v4-pro | 1 | PASS, 8 requests (2× 400 side requests, as above) |

  Both clients passed on `deepseek-flash`, the cheaper model, so
  `deepseek.suggested` is `{ "claude-code": "deepseek-flash",
  codex: "deepseek-flash" }`; `deepseek-v4-pro` passed too but is
  not suggested.
- **Files changed:** modified
  `src/transformers/adapters/openai.adapter.ts`,
  `src/transformers/adapters/openai.adapter.test.ts`,
  `tests/contracts/encoder-stability.test.ts`,
  `src/config/provider-presets.ts`,
  `src/config/provider-presets.test.ts`, `docs/decisions.md`.

## v1.6 Task 8b — `json_schema` gap for providers without schema output (v1.5 spec §3.3)

- **New gap `json_schema`** in the §3.3 vocabulary, declared on the
  `deepseek` preset. Wire-format evidence, verified 2026-11-23
  against https://api-docs.deepseek.com/guides/json_mode: DeepSeek's
  JSON Output documents only `response_format {type:"json_object"}`
  and requires the word "json" in the system or user prompt plus an
  example of the desired JSON format; `json_schema` answers 400
  "This response_format type is unavailable now" (observed live in
  the Task 8 conductor run, 2 side requests per Claude Code run).
  `deepseek-anthropic` is out of scope — its endpoint is the
  Anthropic shim, whose requests never carry Chat `response_format`.
- **The fix** (one fix per gap, in the openai adapter): a Chat
  request with `response_format.type === "json_schema"` is sent as
  `{type:"json_object"}`; a `response_format_downgraded` trace note
  at `response_format` keeps the downgrade visible, and one system
  message is appended to the end of `messages` —
  `Respond with JSON matching this schema: <schema JSON>`. The
  schema JSON is the "example of the desired JSON format" the guide
  asks for and the line supplies the required word. Appending (not
  merging into the client's system message) is the literal
  "appended" the plan names, leaves the client's bytes untouched,
  and is valid wherever Chat accepts a system role.
- **How gaps reach the canonical path.** The live failure was on
  `--provider deepseek` — a `tier:"cheap"` preset that never implies
  `passthrough`, so `patchGaps`/`applyGapFixes` (pass-through only)
  never ran. `AttemptContext` gains `gaps` (the same ambient
  mechanism that already carries `providerName`/`upstreamModel` to
  encoders without changing adapter signatures); the services set
  it from `entry.gaps`, and the Chat encoder downgrades inside its
  existing `response_format` block. `patchGaps` gained the same fix
  for an `openai` pass-through entry declaring the gap (a yaml
  `passthrough: true` opt-in), sharing `jsonSchemaSystemLine`. An
  entry without the gap is byte-identical on both paths.
- **Env path carried no gaps.** `--provider <preset>` recorded only
  `preset` on the entry; `loadConfig` now copies
  `PROVIDER_PRESETS[TARGET_PRESET].gaps` onto the entry, the same
  merge yaml-config does — without it the declared gap never reached
  either fix site on the path that produced the bug.
- **Files outside the Files block:**
  `src/observe/context.ts` — `AttemptContext.gaps` (the transport
  the plan's adapter-side fix needed; alternatives were a
  `ProviderAdapter` signature change, a canonical.types.ts interface
  change, which rule 4 reserves for named canonical work);
  `src/services/chat.service.ts` and
  `src/services/stream-attempt.ts` — set `gaps: entry.gaps` in the
  attempt scope they already open around encode;
  `src/config/env-config.ts` — copy preset gaps onto the env-only
  provider entry (above); `src/config/env-config.test.ts` — pins
  that merge.
- **Files changed:** modified `src/config/provider-presets.ts`,
  `src/config/provider-presets.test.ts`,
  `src/transformers/adapters/openai.adapter.ts`,
  `src/transformers/adapters/openai.adapter.test.ts`,
  `src/observe/context.ts`, `src/services/chat.service.ts`,
  `src/services/stream-attempt.ts`, `src/config/env-config.ts`,
  `src/config/env-config.test.ts`,
  `docs/recipes/native-endpoints.md`, `docs/decisions.md`.

## v1.6 Task 8c — failed requests reach the `/ui` inspector (spec §3.9; v1.3 §3.5/§3.11)

- **Why the row was missing** (the plan's first Interface asked for
  this): the request-list source. Reproduction showed the failed
  stream trace is emitted — the route log prints
  `status: "error"`, `httpStatus: 400`, and the body ring already
  holds `source`/`canonical`/`target` snapshots for it (verified in
  `src/ui-api/requests.test.ts`). But `usage-store.ts` batches
  inserts: `accept()` queues the row and `flush()` commits it after
  250 ms or 100 rows. `GET /ui/api/requests` and `/:id` read only
  committed SQLite rows, so a request that finished moments ago —
  in the Task 8 live run, the failed Codex request queried right
  after the earlier successful row had flushed — is invisible to
  the inspector it exists for. The trace-emission and body-attach
  paths needed no change.
- **The fix:** `src/ui-api/requests.ts` calls `store.flush()`
  before `listRequests` and `getRequest`. `flush()` is a no-op on
  an empty queue, commits only rows the periodic flush would write
  anyway (no change to what is logged or stored), and is
  synchronous — the reads see the just-finished row. The store's
  write-behind batching is unchanged.
- **Privacy rules preserved:** rows list failed requests with
  `status: "error"`, `httpStatus`, `errorType` and hop outcomes;
  body snapshots stay memory-only in the ring, and
  `INSPECTOR_BUFFER=0` still stores no bodies for failed requests
  (detail answers `bodies: null`, `reason: "not_retained"`). Tests:
  `"stream request with upstream 400 is listed with status error"`,
  `"failed request bodies are in the ring"`, `"non-stream upstream
  500 is listed"`, `"INSPECTOR_BUFFER=0 still stores no bodies for
  failed requests"` in `src/ui-api/requests.test.ts` — the tests
  read the endpoints immediately after the failed response, with
  no manual flush, mirroring a real inspector client.
- **Follow-up (not done, outside scope):** `GET /ui/api/usage` in
  `src/ui-api/usage.ts` reads committed rows the same way and has
  the same ≤250 ms staleness; Task 9+ metrics views may want the
  same flush-on-read if fresh numbers matter there.
- **Files changed:** modified `src/ui-api/requests.ts`,
  `src/ui-api/requests.test.ts`, `docs/decisions.md` — all inside
  the Files block.

## v1.6 Task 9 — passive circuit breaker (spec §3.5, conductor's call (d), Review Focus 1)

- **Where the state machine lives.** `src/routing/circuit-breaker.ts`
  exports `createBreakers(cfg, now?)`: `cfg` is a sparse provider-name →
  `BreakerConfig | false` record (absent = spec defaults 3 failures,
  30 s cool-down doubling to 5 min). An eligible failure at or past
  the threshold opens the circuit; a failure while open or on an
  expired open re-opens with the next doubled cool-down — the
  all-open plan keeps trying `targets[0]`, so a permanently down
  first target keeps re-arming to the cap rather than escaping the
  open state. One success resets streak and cool-down.
- **The Breakers instance rides `GatewayConfig.breakers`,** built in
  `loadConfig`/`loadYamlConfig`, not a module singleton: its lifetime
  is the config's (per process in production, per `resetConfig()` in
  tests — the fallback suite in `tests/integration/gateway.test.ts`
  reloads its YAML per `it`, so a breaker opened in one test cannot
  leak into the next). `CIRCUIT_BREAKER=off` leaves the field
  undefined — the whole feature off; `circuit_breaker: false` per
  provider disables just that one. Hand-built test configs omit the
  field and see no breaker.
- **`x-babelgate-attempts` counts attempts, not hops.** `Hop.outcome`
  gains `skipped_open`; a skipped hop is recorded in the route log
  (plan order, and on a terminal error the never-reached open targets
  still get their hop) but is not an attempt. `AttemptResult` gains
  `attempts`, and every `x-babelgate-attempts` site uses it.
- **The free-tier hint applies without breakers too** (a 429 on a
  `tier: "free"` preset gains
  `" (free tier: <preset>, limits per <docs>)"` on `err.message` and
  on the already-rendered `clientError` — the hint reaches the
  source's dialect either way).
- **Metrics and the routing API.** `babelgate_circuit_open{provider}`
  is a scrape-time `collect` gauge (point-in-time state, not a per-
  trace counter); `/ui/api/routing` gains `breakers: snapshot()`.
- **Files outside the Files block:**
  `src/services/chat.service.ts` — pass `config.breakers` into
  `attemptTargets` and read `result.attempts` for
  `x-babelgate-attempts`; `src/services/chat-stream.service.ts` —
  same, on both the pass-through and bridged stream paths;
  `src/services/canonical-stream.service.ts` — pass
  `config.breakers`; `src/services/embeddings.service.ts` — pass
  `config.breakers` and `result.attempts`;
  `src/services/passthrough.ts` — pass `config.breakers` and
  `result.attempts` (count_tokens relay and relayed replies);
  `src/services/passthrough-trace.ts` — `result.attempts`, and
  `markFailedPassthroughHop` looks at the last non-`skipped_open` hop
  so a never-called pass-through entry is not marked;
  `src/services/gap-fixes.test.ts` — the `AttemptResult` literal gains
  `attempts: 1` (the field is required);
  `src/config/yaml-config.test.ts` — `circuit_breaker` parsing,
  per-provider `false`/override and `CIRCUIT_BREAKER=off`;
  `src/config/env-config.test.ts` — `CIRCUIT_BREAKER` env behaviour.
- **Files changed:** created `src/routing/circuit-breaker.ts`,
  `src/routing/circuit-breaker.test.ts`; modified
  `src/services/attempt-targets.ts`,
  `src/services/attempt-targets.test.ts`,
  `src/routing/route-log.ts`, `src/config/gateway.schema.ts`,
  `src/config/yaml-config.ts`, `src/config/env-config.ts`,
  `src/observe/sinks/metrics.ts`, `src/ui-api/routing.ts`,
  `src/services/chat.service.ts`,
  `src/services/chat-stream.service.ts`,
  `src/services/canonical-stream.service.ts`,
  `src/services/embeddings.service.ts`,
  `src/services/passthrough.ts`,
  `src/services/passthrough-trace.ts`,
  `src/services/gap-fixes.test.ts`,
  `src/config/yaml-config.test.ts`,
  `src/config/env-config.test.ts`, `docs/decisions.md`.

## v1.6 Task 10 — opt-in exact-match response cache (spec §3.5, Review Focus 3)

- **The cache rides `GatewayConfig.cache`**, built in
  `loadConfig`/`loadYamlConfig` (`cache:` section, `CACHE=on` env —
  env wins over `cache.enabled`); absent field = no cache, off by
  default. `src/services/response-cache.ts` exports
  `createResponseCache(cfg, now?)` (LRU by `max_entries`, TTL by
  `ttl_ms`, `set()` deep-copies via `structuredClone`), `cacheKey`
  (sha256 of a stable JSON of provider+model+every canonical field
  except `stream` and client metadata), `probeCache`, the entry
  conversions `entryResponse`/`entryEvents`, and the never-cache
  rules `isCacheableResponse`/`isCacheableEvents`.
- **The key's `model` is the routed model** (`target.model`), never
  the client-asked name, and `stream` is out of the key — a unary
  win can serve a stream request (`{response}` replays as the event
  sequence that would have produced it) and vice versa
  (`{events}` folds back with `reassembleStream`). A hit is
  re-shaped by the asking source's adapter, so a reply cached by an
  OpenAI client replays in Ollama format.
- **Stored entries are pre-client-shaping**: the pristine decode
  (upstream model name, lowered custom calls, original tool
  arguments) or the pre-transform observed event sequence. A hit
  re-runs `raiseCustomCalls`/diagnostics/repair through the shared
  `encodeResponseForClient` (unary) or `streamEventTransforms`
  (stream), so each client gets exactly the shaping a live decode
  would have given it.
- **The probe filters pass-through targets** (`isPassthrough`) and
  skips `deferredValidation` requests and responses-lite bodies that
  fail `assertBridgeableBody` — a relay or owed-400 request never
  sees the store. Never stored: `config.temperature > 0` (unless
  `ignore_temperature`), errors/errored-or-truncated streams, and
  `finishReason: "length"` while tool calls were cut short.
- **Hit headers:** `x-babelgate-cache: hit`,
  `x-babelgate-attempts: 0` (no upstream call). The trace marks
  `cacheHit: true`; `priceTrace` short-circuits to `costUsd = 0`;
  usage-store migration `version: 4` adds `cache_hit INTEGER`
  (1 on hit rows, NULL elsewhere).
- **Replay failure falls back to the upstream path** only before
  any bytes/events reach the client (poisoned entry, throwing
  encode); a mid-replay throw propagates like a live stream's own
  error — there is no second stream after a partial one.
- **Ambiguity resolved:** `tool_choice` testing against Ollama can
  only use `"auto"` vs unset (Ollama 400s on other values) — the
  `requests differing only in tool_choice miss` test uses that pair.
- **Files outside the Files block:**
  `src/services/chat-cache.service.ts` — created: the hit path
  (`probeRequestCache`, `serveCacheHit`,
  `encodeResponseForClient`) split out of
  `src/services/chat.service.ts`, which the feature pushed past
  the ~400-line file rule;
  `src/observe/emit.ts` — `TraceFinish` carries `cacheHit`;
  `priceTrace` returns `costUsd = 0` on `trace.cacheHit === true`
  (the hit consumed no upstream tokens);
  `src/observe/sinks/usage-queries.ts` — `RequestRow.cacheHit` and
  the `cache_hit = 1`/`trace.cacheHit` row mapping (read side of
  the migration the task names);
  `src/services/stream-attempt.ts` — `streamEventTransforms`
  extracted from `observedDecoder` and `snapshotStreamResponse`
  extracted from `finishStreamTrace`, so a stream cache hit replays
  stored pre-transform events through the same chain and records
  the same ring snapshot + diagnostics;
  `src/observe/sinks/usage-store.test.ts` — the migration test's
  `MAX(version)` expectation becomes 4 (the task's required
  migration) and the pre-v4 row gains the `cache_hit` NULL check.
- **Files changed:** created `src/services/response-cache.ts`,
  `src/services/response-cache.test.ts`,
  `src/services/chat-cache.service.ts`; modified
  `src/services/chat.service.ts`,
  `src/services/chat-stream.service.ts`,
  `src/services/canonical-stream.service.ts`,
  `src/config/gateway.schema.ts`, `src/config/yaml-config.ts`,
  `src/config/env-config.ts`,
  `src/observe/sinks/usage-store.ts`,
  `src/observe/sinks/usage-store.test.ts`,
  `src/observe/trace.ts`, `src/observe/emit.ts`,
  `src/observe/sinks/usage-queries.ts`,
  `src/services/stream-attempt.ts`, `docs/decisions.md`.

## v1.6 Task 11 — recipes: Cursor, Continue, Aider, Open WebUI (spec §3.4)

- **Four new recipe pages** under `docs/recipes/`, all on the OpenAI
  client dialect (`http://localhost:3000/v1` — except Cursor, see the
  reachability note below): Cursor (Settings → Models → OpenAI API key
  + "Override OpenAI Base URL" at a public https URL), Continue
  (`~/.continue/config.yaml` `provider: openai` + `apiBase` +
  `capabilities: [tool_use]` for Agent mode), Aider
  (`OPENAI_API_BASE`/`OPENAI_API_KEY` env + `openai/<model>`), and
  Open WebUI in both connection modes — OpenAI (`/v1` URL +
  auto-discovery through the merged `GET /v1/models`) and Ollama
  (`GET /api/tags` + `POST /api/chat` only; pull/show/generate/version
  are not served, so the page says model management stays at the
  provider and OpenAI mode is the fallback when a verify step probes
  them). Each page carries the `babelgate --provider openrouter-free
  --preset openai-apps` first run, a "what works / what doesn't" list
  linking the `docs/compatibility.md` cells, and model-name guidance
  (env-only mode forwards the client's model unchanged; `MODEL_MAP`
  renames).
- **Cursor reachability (fix round 1, `docs/recipes/cursor.md`):**
  Cursor's docs state custom-key requests are "routed through Cursor's
  servers for final prompt building"
  (cursor.com/help/models-and-usage/api-keys), so `localhost` is not
  reachable from Cursor — the recipe's central instruction is now a
  public https URL to port 3000 (any tunnel or reverse proxy; `/v1`
  suffix kept), with `PROXY_API_KEY` set first and pasted into Cursor's
  OpenAI key field since the instance is internet-exposed.
- **Wire-format/doc evidence:** client config written against
  cursor.com/help/models-and-usage/api-keys,
  docs.continue.dev/customize/model-providers/top-level/openai +
  docs.continue.dev/reference,
  aider.chat/docs/llms/openai-compat.html +
  aider.chat/docs/config/options.html, and
  docs.openwebui.com/getting-started/quick-start/connect-a-provider
  (all accessed 2026-11-23; cited on the pages).
- **Hand verification is the conductor's Step 1** (one chat + one
  tool/edit action per client on a free preset): the sandbox has no
  clients or keys, so every page's "Verified" line states the docs it
  was written against and marks the run as pending — the version and
  date are filled in from the conductor's run, no claim made ahead of
  it.
- **`docs/recipes/claude-code.md`:** new "On a free preset
  (`--provider`)" section (suggested model proven on the edit-task
  gate; presets without one take `--model`), and the E11 note in the
  `max_output_tokens` section — Claude Code 2.1.329 (release notes
  2026-11-19) dropped its retry at a gateway `max_tokens` limit and
  asks for `CLAUDE_CODE_MAX_OUTPUT_TOKENS`; babelgate's clamp is
  independent and `--provider` prints the matching export line
  itself.
- **`docs/recipes/codex.md`:** new "First run on a free preset"
  section — `--preset codex --provider <preset>` prints
  `BABELGATE_KEY`, writes the catalog under `~/.babelgate` and emits
  the paste-ready `config.toml` block; missing key → named env var +
  sign-up URL, exit before listen.
- **`README.md` recipe index only:** the four recipes join the client
  list after the Gemini CLI line; no other README change (full
  restructure is Task 15).
- **Files changed:** created `docs/recipes/cursor.md`,
  `docs/recipes/continue.md`, `docs/recipes/aider.md`,
  `docs/recipes/open-webui.md`; modified `docs/recipes/claude-code.md`,
  `docs/recipes/codex.md`, `README.md`, `docs/decisions.md`.
- **Hand-check results (fix round 2; owner run 2026-11-23, docs only —
  same files as above):**
  `docs/recipes/aider.md` — aider 0.86.2 on `babelgate --provider
  cerebras --preset openai-apps`, `aider --model openai/gpt-oss-120b`:
  one chat (reply streamed) and one edit applied to the file and
  committed; aider reported its `whole` edit format, the model answered
  diff-style and aider applied it anyway. No tool call exercised — the
  page's tool claim is marked accordingly.
  `docs/recipes/continue.md` — Continue CLI `cn` 1.5.47
  (`@continuedev/cli`) on `--provider cerebras`, `gpt-oss-120b`: chat,
  a list-files tool call and a file edit all worked; `cn` prompts for
  an Anthropic key unless started with `cn --config
  ~/.continue/config.yaml` (documented; never enter a provider key
  there). The VS Code/JetBrains extension reads the same config file
  but was not run — only the CLI is verified.
  `docs/recipes/open-webui.md` — Open WebUI v0.13.4 on `--provider
  cerebras` (Ollama-mode tool check on `gemini-free`). OpenAI mode:
  chat works, `/v1/models` auto-discovery showed `gpt-oss-120b`, one
  tool call works with the model's Function Calling on **Native**
  (Default sends no `tools` field; the verify button doesn't test
  tools). Ollama mode: the verify button **fails** with "Network
  Problem" (it probes `GET /api/version`, not served); the saved
  connection still chats over `POST /api/chat` — the proxy streamed
  NDJSON, on-screen streaming not recorded. Ollama-mode tool calls not
  verified and failed in one observed case: a tool result without
  `tool_name` is rejected on a Gemini target with `400 Tool result ""
  has no matching assistant tool call`
  (`src/transformers/adapters/gemini.adapter.ts:968`;
  `src/transformers/adapters/ollama.adapter.ts:168` sets the id only
  when `tool_name` is non-empty); the same request with `tool_name`
  returned 200 — hand-built requests, so Open WebUI omitting
  `tool_name` is the likely cause, not confirmed. Prefix ID claim
  marked not verified. `docs/recipes/cursor.md` — owner tried Cursor's
  free plan (version not recorded) with a public tunnel and
  `PROXY_API_KEY` (babelgate answered 401 without the key, 200 with it
  locally), but Cursor refused the custom model ("model unavailable on
  free, switch to an included model") before sending anything — the
  page now states it is documented, not verified end to end; whether a
  paid plan lifts the refusal is unknown. `openrouter-free` hit its
  daily cap (`free-models-per-day`) during the check; all four pages
  carry a Gotchas line pointing at another preset (`cerebras` with
  `gpt-oss-120b`, `gemini-free` with `gemini-3.8-flash`).
- **Follow-ups for the owner (from the 2026-11-23 check):** (a) make
  `src/transformers/adapters/ollama.adapter.ts` pair an id-less tool
  result with the earliest unmatched call by position, with tests;
  (b) return a clear error for a non-JSON content type on `/api/chat`
  (today: `Cannot read properties of undefined (reading 'think')`);
  (c) recipes for Cline and Goose.

## v1.6 Task 12 — recipes + tested examples: LangChain, LlamaIndex, Vercel AI SDK, Ollama apps (spec §3.4)

- **Four recipe pages** under `docs/recipes/`: `langchain.md`
  (`ChatOpenAI` `configuration.baseURL`), `llamaindex.md`
  (`@llamaindex/openai`'s `OpenAI` `baseURL`), `vercel-ai-sdk.md`
  (`createOpenAI` `baseURL`, `openai.chat()` pinning Chat
  Completions) and `ollama-apps.md` (Ollama-only apps — any client of
  `POST /api/chat`, including the `ollama` JS library's
  `new Ollama({ host })` — on cloud models: the matrix's unique
  Ollama-client → non-Ollama-backend cell). Each page carries the
  `babelgate --provider openrouter-free` first run (the three SDK
  pages also `--preset openai-apps`), the compat-matrix "what works /
  what doesn't" links, and names the pinned package versions its
  example is checked against in CI.
- **Checked in CI, not by hand** (spec §3.4 splits SDK recipes — CI
  examples — from app recipes — hand checks):
  `examples/sdk/sdk.examples.test.ts` listens on `app.listen(0)` and
  drives each example's `run(baseUrl)` against it while msw serves
  the upstream (same pattern as the integration suite, real SDKs
  instead of supertest): LangChain OpenAI→Gemini, LlamaIndex
  OpenAI→Anthropic, Vercel AI SDK OpenAI→OpenAI with a two-turn
  `get_weather` tool call (recorded `tool_call` fixture, then a
  `role: "tool"` message asserted on the captured second upstream
  request), ollama-js Ollama→Gemini. Each example file under
  `examples/sdk/` exports `run(baseUrl): Promise<string>` and doubles
  as a `npx ts-node` script.
- **Wire-format/doc evidence** (Global Constraints): the recipes were
  written against
  docs.langchain.com/oss/javascript/integrations/chat/openai,
  developers.llamaindex.ai/typescript/framework/modules/models/llms/openai/,
  ai-sdk.dev/providers/ai-sdk-providers/openai +
  ai-sdk.dev/docs/reference/ai-sdk-core/generate-text, and
  github.com/ollama/ollama-js + docs.ollama.com/api (all accessed
  2026-11-23; cited on the pages). Installed packages
  (`@langchain/openai` 1.8.4, `@llamaindex/openai` 0.4.22 +
  `llamaindex` 0.12.1, `ai` 7.0.173 + `@ai-sdk/openai` 4.0.118,
  `ollama` 0.6.4) are all ≥ 7 days old per the dependency rule.
- **`package.json`/`package-lock.json` deviations from the allowed
  Task 12 list** (Global Constraints names `@langchain/openai`,
  `llamaindex`, `ai` + `@ai-sdk/openai`; `ollama` was already
  present):
  1. **`@llamaindex/openai` 0.4.22 added** — unavoidable: the
     `llamaindex` umbrella 0.12.1 ships no provider classes (its
     dependencies are only `@llamaindex/core`, `/env`,
     `/node-parser`, `/workflow`); the `OpenAI` LLM lives in the
     separate `@llamaindex/openai` package, so the recipe's install
     line is `npm i llamaindex @llamaindex/openai` and the page says
     why.
  2. **`openai` devDependency range `^7.30.1` → `^7.57.0`** —
     `@langchain/openai` 1.8.4 declares `openai: ^7.47.0` as a real
     (non-peer) dependency, so npm must place openai ≥ 7.47 at the
     root for dedupe regardless of the declared floor (main's lock
     pinned exactly 7.30.1). Bumping the range names the version npm
     resolves anyway and keeps one hoisted openai 7.x for the repo's
     type-only imports (`src/types/openai.types.ts`,
     `src/types/responses.types.ts`, `tests/contracts/stream-sdk.test.ts`)
     and the SDK's runtime copy; `@llamaindex/openai` still nests its
     own `openai@^5.12.0`, which no root range can dedupe.
- **`package-lock.json` generated to satisfy both npm 10 and npm 11**
  (CI runs `npm ci` on Node 22's npm 10 and Node 24's npm 11): the
  nested `openai@5` under `@llamaindex/openai` declares an optional
  peer `zod ^3.23.8`; npm 11 leaves it unmaterialized, npm 10
  requires a lock node for it and fails `npm ci` with
  `Missing: zod@3.25.76 from lock file` without one. The lock
  therefore carries `node_modules/@llamaindex/openai/node_modules/zod`
  (3.25.76, `peer` + `optional`) on top of npm 11's tree — verified
  with `npm ci --dry-run` on npm 10.9.11 and npm 11.19.1.
- **README recipe index only:** the four recipes join the client
  list; no other README change (full restructure is Task 15).
- **Files outside the Files block:** `package.json` and
  `package-lock.json` — Global Constraints permits
  package.json/package-lock.json changes in Task 12 "for the SDK
  examples only"; the two deviations inside them are itemised above.

## v1.6 Task 13 — scripted competitor check (spec §3.9, E12)

- **What shipped:** `scripts/research/competitor-check.sh` fetches, per
  `owner/repo` in `competitor-repos.txt`, `gh api repos/<repo>` (stars,
  last push, archived), `repos/<repo>/releases/latest` (404 → the repo
  has no GitHub release and the cell reads `—`; any other error aborts
  naming the repo) and
  `search/issues?q=repo:<repo> is:issue is:open created:>=<since>
  thinking OR tool OR stream OR reasoning` (`per_page=5`,
  `sort=created&order=desc` — `total_count` is the report's count, the
  first 5 titles render with `#number` links). The JSON lands in a temp
  dir and `scripts/research/competitor-check.ts` parses it into the
  dated Markdown table plus the stale-preset-docs section — the `.sh`
  is fetch-only, the `.ts` is parse-only, per the Interfaces line.
- **Repo list:** the 2026-11-20 market-check table (eleven rows,
  including `dorrabbkhan/babelgate` itself — it was a row in that
  check) plus the plan's additions `anthropics/claude-code`,
  `openai/codex`, `ollama/ollama`. Labels are one-word roles
  (self/gateway/router/switcher/client/provider) so the table reads
  like the earlier market docs.
- **Defaults and rendering:** `--since` defaults to 30 days ago (GNU
  `date -d` with a BSD `date -v-30d` fallback for macOS), `--out` to
  `docs/research/<today>-competitor-check.md`. Stars render `NN.Nk`
  above 10k like the 11-16/11-20 market docs; release cells are
  `<tag> (<date>)` or `—`; the archived flag renders `**archived**`.
  Issue titles are whitespace-collapsed and `[`/`]`-escaped so a
  recorded title can't become a Markdown link. "Stale" means
  `verified` more than 30 days before the report date — exactly 30 is
  not stale (pinned by `"stale preset docs listed"`).
- **Fixtures are recorded, not written:** the three fixture repos —
  `BerriAI/litellm`, `tensorzero/tensorzero` (archived),
  `musistudio/claude-code-router` — were captured with the same three
  `gh api` calls on 2026-11-23 into `scripts/research/fixtures/`, so
  the tests exercise the real response shapes offline.
- **Files outside the Files block:** `scripts/research/competitor-check.ts`
  (the `.ts` helper the Interfaces line requires — "pure parsing in a
  `.ts` helper so it is testable offline" — but the Files block lists
  only the `.sh`, the repo list and the test);
  `scripts/research/fixtures/repos.txt`;
  `scripts/research/fixtures/BerriAI_litellm.repo.json`;
  `scripts/research/fixtures/BerriAI_litellm.release.json`;
  `scripts/research/fixtures/BerriAI_litellm.issues.json`;
  `scripts/research/fixtures/tensorzero_tensorzero.repo.json`;
  `scripts/research/fixtures/tensorzero_tensorzero.release.json`;
  `scripts/research/fixtures/tensorzero_tensorzero.issues.json`;
  `scripts/research/fixtures/musistudio_claude-code-router.repo.json`;
  `scripts/research/fixtures/musistudio_claude-code-router.release.json`;
  `scripts/research/fixtures/musistudio_claude-code-router.issues.json`
  (Step 1 names `scripts/research/fixtures/` for the recorded `gh api`
  JSON but the Files block does not list it); and `docs/decisions.md`
  (this entry).

## v1.6 Task 13b — competitor conformance run (spec §3.10, D9)

- **What shipped:** a generalization of the §3.2 process harness — a
  `GatewayUnderTest` per gateway (babelgate, CCR 3.1.6, free-claude-code
  v6.15.0/e8806fb, installed pinned under gitignored `tmp/` by
  `scripts/research/conformance-run.sh`) — three replay-backed
  scenarios (`thinking-after-tool`, `streamed-tool-args`,
  `multi-turn-reasoning`), `conformance.process.test.ts` driven by
  `CONFORMANCE_GATEWAYS` (default `babelgate` only; no skipped tests),
  `scripts/research/conformance-live.sh` for live confirmation, and the
  draft report. Evidence is shape-only (`<string:N>`), never prompt or
  completion text.
- **Reasoning pass-rule citations (the request field that carries
  reasoning back, per upstream docs):** OpenRouter Chat `reasoning` /
  `reasoning_details` —
  https://openrouter.ai/docs/use-cases/reasoning-tokens; DeepSeek Chat
  `reasoning_content` — https://api-docs.deepseek.com/guides/reasoning_model;
  Gemini `thought` / `thoughtSignature` on a model part —
  https://ai.google.dev/gemini-api/docs/thinking. Anthropic client side:
  signed thinking blocks —
  https://platform.claude.com/docs/en/build-with-claude/extended-thinking.
  The same URLs sit in code comments in
  `tests/process/scenarios/client.ts`, the three scenario modules and
  `scripts/record-streams-cases.ts`.
- **CCR is launched as `next-ai-gateway.js` directly,** not `ccr
  serve`: the management layer spawns the gateway as a child whose
  core port it derives from `PORT`, which collides with the service
  port under test ports. The gateway runtime is the same pinned
  package code; static-key auth via env, JSON provider config via
  `GATEWAY_CONFIG_PATH`.
- **`tests/process/replays/openai/tool_call.sse`** holds the verbatim
  events of `tests/fixtures/streams/openai/tool_call.sse` (the OpenAI
  Go SDK streamaccumulator recording) re-framed with the blank-line
  event separator the SSE spec uses: the fixture lost its blank lines
  on extraction — it is the only non-blank-separated `.sse` in the
  corpus — and spec-compliant upstream readers (CCR, free-claude-code)
  parsed the whole file as one event and dropped every chunk.
  babelgate tolerated the single-newline framing. Event payloads are
  byte-identical; no fixture was edited.
- **Recorder (`npm run record:streams`) gained `RECORD_OUT_DIR`** plus
  four replay-only cases gated on it (`reasoning`,
  `reasoning_tool_call` via `OPENROUTER_API_KEY` →
  `https://openrouter.ai/api`, and `thinking`, `thinking_tool_call`
  via `includeThoughts`), so a default run cannot write new files into
  the oracle dir. Two pre-existing ts-node compile errors on main were
  fixed so the recorder can run at all: `providerSetups` returned a
  `Record<Provider,…>` without the `responses` key (now `Partial`), and
  `expectedEventsFromWire`'s switch did not cover `responses` (now a
  default throw).
- **Files outside the Files block:** `tests/process/harness.ts`
  (`GatewayUnderTest.start` gains a `models` map — competitor provider
  configs list model names and live mode needs real ones);
  `tests/process/binary.process.test.ts` (the one existing caller
  passes the same mock names); `tests/process/scenarios/types.ts` and
  `tests/process/scenarios/client.ts` (the scenario type plus the
  turn-runner/reasoning helpers the Files block's scenario modules
  need — the block names only the three scenario files);
  `scripts/record-streams.ts`, `scripts/record-streams-cases.ts`,
  `scripts/record-streams-reasoning-cases.ts` and
  `scripts/stream-fixture-events.ts` (the `RECORD_OUT_DIR` override +
  the reasoning cases split into their own module —
  record-streams-cases.ts was already over the ~400-line convention —
  + the two compile fixes above); and `docs/decisions.md` (this
  entry).

**Fix round — conductor-recorded replays committed (recorded
2026-11-23):**

- **Recorded models:** `deepseek/deepseek-r1-0528` via OpenRouter
  (`tests/process/replays/openai/reasoning.sse` + `.json`,
  `tests/process/replays/openai/reasoning_tool_call.sse` + `.json`),
  `gemini-3.5-flash` — wire `modelVersion` `gemini-3.6-flash`
  (`tests/process/replays/gemini/thinking.sse` + `.json`,
  `tests/process/replays/gemini/thinking_tool_call.sse` + `.json`),
  `gpt-4o-mini` (`tests/process/replays/openai/tool_call.sse`). All
  committed byte-for-byte from the conductor's recording.
- **`scripts/record-streams-reasoning-cases.ts`:** Gemini
  `thinkingConfig` is now `{ thinkingLevel: "high", includeThoughts:
  true }` — on `gemini-3.5-flash`, `thinkingBudget: 1024` returned 180
  thought tokens but 0 thought parts; `thinkingLevel: "high"` returns a
  streamed `thought: true` part
  (https://ai.google.dev/gemini-api/docs/thinking).
- **`scripts/record-streams-cases.ts`:** the OpenRouter default moved
  `deepseek/deepseek-r1` → `deepseek/deepseek-r1-0528` — the bare name
  is no longer in `/api/v1/models` (first recording run: HTTP 404).
- **`scripts/research/conformance-live.sh`:** same dead OpenRouter
  default fixed (`deepseek/deepseek-r1-0528`); the Gemini live default
  moved to `gemini-3.5-flash`, the model the replays were recorded on
  (`gemini-2.5-flash` answered "no longer available to new users" for
  the recording key). The shared recorder default
  `RECORD_GEMINI_MODEL`'s `gemini-2.5-flash` is unchanged — the oracle
  fixtures were recorded on it.
- **`tests/process/replays/openai/tool_call.sse` replaced:** the
  re-framed fixture copy became the fresh `gpt-4o-mini` recording (5
  non-empty argument deltas — `{"` `location` `":"` `Paris` `"}` —
  meeting the plan's ≥ 5); spec §3.10 asks for recorded bytes.
  `tests/process/scenarios/streamed-tool-args.ts` reads
  `{location: "Paris"}` from those bytes. Task 4's
  `tests/process/replays/openai/tool_call.json` (the binary suite's
  non-streaming wire body) is untouched — the name does not collide
  with the scenario's `.sse`.
- **`tests/process/gateways/babelgate.ts`** (outside the Files block):
  the mock `openai`/`ollama` entries set `reasoning_passback: true` —
  spec §3.3 makes Chat `reasoning_content` passback opt-in, and the
  scenarios assert the upstream request carries reasoning back. The
  mock route regex in `tests/process/conformance.process.test.ts`
  became `/[gG]enerateContent/` — `/generateContent/` never matched
  the streamed `:streamGenerateContent` path (every gemini scenario
  404'd).
- **Pass rules unchanged on the real bytes:** a Gemini forced tool
  call returns a `functionCall` part with `thoughtSignature` and no
  thought-summary part (three identical recordings), so the reasoning
  a client must carry back is that signature
  (https://ai.google.dev/gemini-api/docs/thought-signatures). The
  existing rules already accept it: babelgate transports it as a
  `bg1.` envelope on a trailing signed thinking block / a
  signature-only `reasoning` item with `encrypted_content`, and the
  gemini encoder re-emits it as the `functionCall` part's
  `thoughtSignature`. No adapter changes were needed.
- **Report:** `docs/research/2026-11-23-conformance-run.md`
  regenerated from a real `conformance-run.sh` run — babelgate 10/10
  pass; ccr 8 fail, free-claude-code 3 fail (all "mock-only,
  unconfirmed"), 4 not-supported; each failing cell's
  `conformance-live.sh` command is listed under "Live confirmation"
  (generated by `renderReport` in
  `tests/process/conformance.process.test.ts`, which also dropped the
  dead `verdict.pass ? "pending" : "pending"` ternary and the
  `CONFORMANCE_REPLAY=1` repro var nothing reads).

**Fix round 2 — fair-comparison reporting (D9):**

- **`babelgate-default` gateway** (`tests/process/gateways/babelgate.ts`,
  registered in `tests/process/conformance.process.test.ts`): same
  binary, unchanged default config — `reasoning_passback` unset —
  selected only via `CONFORMANCE_GATEWAYS` (default `test:process`
  still runs `babelgate` alone, 10/10, no skips). Its measured
  result: `differs` on the two `multi-turn-reasoning:*->openai`
  passback observations and `fail` on the two
  `thinking-after-tool:*->openai` carry-back cells — the documented
  tool-call rule applies to our own defaults too.
- **Every pass rule now names the doc that requires it**
  (`PassRule { check, doc?, note? }` in
  `tests/process/scenarios/types.ts`, populated by all three scenario
  modules; URLs live once in `DOC` in
  `tests/process/scenarios/client.ts`). A competitor verdict whose
  rule has no `doc` is recorded as `differs` (observation), never
  `fail` — `cellResult` in `conformance.process.test.ts`; babelgate's
  own assertions still fail the suite on any rule.
- **Undocumented checks reclassified from the docs:** reasoning
  passback on a plain multi-turn chat with no tool call is an
  observation — DeepSeek's guide excludes earlier `reasoning_content`
  from the next turn's context, OpenRouter frames preservation around
  tool calling, and Gemini documents `thoughtSignature` only on
  `functionCall` parts (URLs in the report's Rules section).
  free-claude-code `multi-turn-reasoning:responses->openai` moved
  fail → differs accordingly.
- **CCR documented settings:** v3.1.6 documents no reasoning or
  transformer option for `openai_chat_completions` /
  `gemini_generate_content` providers — checked the package
  `README.md` and the docs source `docs/src/content/docs/en/configuration/providers.md`
  at tag `v3.1.6` (published at https://ccrdesk.top/en/configuration/providers/).
  The report's Configuration section says so with the URL checked;
  the runtime's `openaiChatReasoningSplit` / `deepseekThinking` keys
  are undocumented at this tag, so none is set.
- **Report** (`docs/research/2026-11-24-conformance-run.md`,
  superseding the deleted 11-23 file): adds a Configuration section
  (every non-default setting per gateway with its doc — babelgate's
  `reasoning_passback: true`, free-claude-code's
  `reasoning_history_format: "reasoning_content"`, CCR's
  "none documented"), a Rules section (check + doc URL per
  scenario/upstream), one-line failing cells (gateway, scenario,
  exact missing-field path, rule URL), a `differs` Observed
  differences section, and a "Live confirmation" list limited to
  actual `fail` cells. Full shape dumps moved to the new sibling
  `docs/research/2026-11-24-conformance-run.shapes.md` — 5-column
  table separator fixed.
- **Scripts:** `scripts/research/conformance-run.sh` defaults to all
  four gateways; `scripts/research/conformance-live.sh` accepts
  `babelgate-default`.
- **Files outside the Files block (this round):**
  `tests/process/scenarios/types.ts`,
  `tests/process/scenarios/client.ts`,
  `tests/process/scenarios/thinking-after-tool.ts`,
  `tests/process/scenarios/streamed-tool-args.ts`,
  `tests/process/scenarios/multi-turn-reasoning.ts`,
  `tests/process/gateways/babelgate.ts`,
  `tests/process/conformance.process.test.ts`,
  `scripts/research/conformance-run.sh`,
  `scripts/research/conformance-live.sh`,
  `docs/research/2026-11-24-conformance-run.md`,
  `docs/research/2026-11-24-conformance-run.shapes.md`,
  `docs/research/2026-11-23-conformance-run.md` (removed — superseded
  by the 11-24 run), and `docs/decisions.md` (this entry).

**Fix round 3 — the four conformance-tooling defects the conductor's
live confirmation found (owner option A, `docs/conductor/notes/v1.6/task13b.md`):**

- **`scripts/research/conformance-spy.ts` (new)** — the spy is no
  longer a heredoc generated inside `scripts/research/conformance-live.sh`;
  it is a testable module (`createSpyServer`) launched by
  `node -r ts-node/register/transpile-only` with the same `SPY_*` env
  contract. Three defect fixes live here: (1) every
  `key=`/`api_key=`/`access_token=` query value is replaced by
  `<redacted>` in BOTH logged paths (`url`, `upstreamPath`) and the log
  is never written from the injected forwarding path — the conductor
  found a real Gemini key in the log when the gateway sends `?key=`
  (CCR's Gemini calls); (2) forwarding now prepends the target's base
  path (`https://openrouter.ai/api` + `/v1/chat/completions` →
  `/api/v1/chat/completions` — the generated spy dropped `/api` and
  every OpenAI-upstream live cell 404'd); (3) the spy buffers each
  upstream response and logs a shape-only summary
  `response: {hasReasoning}` per exchange — the verdict's client-side
  rule needs to know whether the upstream actually sent reasoning in
  that turn, and response text is never logged. `http` targets are
  supported too (offline test target).
- **`tests/process/scenarios/client.ts`** — `upstreamResponseHasReasoning`
  reads response bytes (SSE `data:` payloads or a non-streaming JSON
  body) per the dialect's wire rules: Chat `reasoning` /
  `reasoning_content` / `reasoning_details` on `delta` or `message`
  choices; Gemini `thought: true` parts or `thoughtSignature`. New
  `UpstreamExchange`/`upstreamRequestFrom` build the verdict's view of
  one upstream exchange — parsed request body plus whether its
  response carried reasoning, from the spy summary (live) or the
  served replay file (mock, via `responseFile`). `sendTurn` takes
  `UpstreamExchange[]`. `clientStreamHasReasoningBeforeText` now also
  counts `tool_use` (Anthropic) / `function_call` and
  `function_call_arguments.delta` (Responses) as payload the reasoning
  must precede — with one documented position: Gemini attaches
  `thoughtSignature` to the `functionCall` part itself
  (https://ai.google.dev/gemini-api/docs/thinking), so a
  signature-carrying thinking block immediately after the tool_use
  whose signature it carries satisfies the rule; an unsigned or
  non-adjacent block still fails.
- **`tests/process/scenarios/types.ts`** — `UpstreamRequest` gains
  `responseHadReasoning?: boolean` — the verdict's per-turn "did the
  upstream send reasoning" input; undefined (e.g. no route matched)
  means the turn's client-side check is n/a.
- **`tests/process/mock-upstream.ts`** — `MockRoute.reply` gains
  `missingBodyFile` (a replay not yet recorded answers a clear 502 —
  never a different replay standing in); `RecordedRequest` gains
  `responseFile` (the absolute path served — lets the verdict read
  the upstream response bytes) and `response` (the live spy's
  shape-only summary).
- **`tests/process/conformance.process.test.ts`** — `routesFor`
  splits Gemini's `:streamGenerateContent` (recorded SSE, still
  byte-for-byte) from `:generateContent` (the recorded
  `.nonstreaming.json` twin; missing → 502 "non-streaming replay not
  recorded: <path>" with the recording command). Chat stays one
  streaming route: the recorded upstream request bodies show every
  gateway sends `stream: true` to Chat (probed ccr, babelgate and
  free-claude-code mock runs — the same bodies the live spy records),
  so no Chat twin is needed; if the conductor's spy logs show a
  `"stream":false` caller the same `RECORD_TWINS_ONLY` top-up applies.
  The live re-slice now uses `upstreamRequestFrom` so the spy's
  `response.hasReasoning` reaches the verdict. A new offline
  regression test (`mock upstream gemini route split`) asserts
  `:streamGenerateContent` gets the committed `.sse` byte-for-byte
  and `:generateContent` never gets SSE.
- **`tests/process/scenarios/thinking-after-tool.ts` and
  `tests/process/scenarios/multi-turn-reasoning.ts`** — the
  client-side reasoning check now applies only when that turn's
  upstream response carried reasoning (`responseHadReasoning ===
  true`), per the owner-approved rule: a gateway can only be
  required to surface reasoning the upstream actually sent (Gemini
  does not return thought parts on every turn — the live run failed
  babelgate itself on this). With none, the turn's check is n/a. The
  rule text names the conditional and the tool-call-signature
  position; the doc citations are unchanged. On the committed
  replays the upstream does send reasoning, so babelgate is still
  required to emit the block — same strictness as before.
- **`scripts/record-streams.ts`** — new `RECORD_TWINS_ONLY=1` top-up
  mode. `RECORD_OVERWRITE`'s default skip guards a case whose wire
  file exists, so a missing `<case>.nonstreaming.json` could never be
  added later without re-recording (and rewriting) the committed
  `.sse`/`.json` — which the task forbids. Twins-only mode never calls
  the stream endpoint and never touches `<case>.<ext>`/`.json`; it
  writes only the missing twin (`RECORD_TWINS`/`RECORD_CASES` still
  filter). Recording command for the two Gemini twins (run by the
  conductor):
  `npm run record:streams RECORD_OUT_DIR=tests/process/replays RECORD_PROVIDERS=gemini RECORD_CASES=thinking,thinking_tool_call RECORD_TWINS_ONLY=1`
- **`tests/process/scenarios/client.test.ts` and
  `scripts/record-streams.test.ts` and
  `scripts/research/conformance-spy.test.ts` (new)** — the offline
  coverage each fix required: redaction + forwarded injected key +
  base-path + shape-only response summary against a 127.0.0.1
  target (fake key `AIzaFAKE123`, `SPYSECRET-REALKEY-…` never in the
  log); reasoning detection on the committed replays plus the new
  ordering cases; twins-only writes the missing twin only.
- **New mock findings:** the conditional client-side rule now fails
  `ccr / multi-turn-reasoning:{anthropic,responses}->openai` and
  `free-claude-code / thinking-after-tool:anthropic->openai` +
  `multi-turn-reasoning:anthropic->openai` — the recorded upstream
  did send reasoning and the client stream surfaced none (mock-only,
  unconfirmed — each cell's `conformance-live.sh` command is in the
  report's Live confirmation list). The four `ccr / *->gemini` cells
  failed `turn 1 status 502` until the conductor ran the recording
  command above — the twins are committed in this same round (below);
  live mode is unaffected (the spy forwards to the real provider).
- **The two non-streaming Gemini twins are committed** — recorded by
  the conductor on 2026-11-24 (`RECORD_TWINS_ONLY=1`,
  `gemini-3.5-flash`, wire `modelVersion` `gemini-3.6-flash`), copied
  in byte-for-byte (`cmp`-verified, no key material). With them the
  mock run resolves the four `ccr / *->gemini` 502s: three cells now
  pass and `multi-turn-reasoning:anthropic->gemini` fails a real
  doc-cited rule (upstream sent reasoning, client stream surfaced
  none) — matching the conductor's table.
- **Every replay `.json` file this PR adds, one full path per
  line:**
  `tests/process/replays/gemini/thinking.json`
  `tests/process/replays/gemini/thinking_tool_call.json`
  `tests/process/replays/gemini/thinking.nonstreaming.json`
  `tests/process/replays/gemini/thinking_tool_call.nonstreaming.json`
  `tests/process/replays/openai/reasoning.json`
  `tests/process/replays/openai/reasoning_tool_call.json`
- **Live-verdict fix (`scripts/research/conformance-verdict.ts`,
  new):** the first live confirmation printed `CONFIRMED FAILURE
  (live)` for two runs that were transport failures — a gateway 504
  on turn 2 (Gemini slow) and a vitest timeout. `conformance-live.sh`
  now captures the vitest output and defers the verdict to the new
  module: CONFIRMED only when every spy-log upstream exchange is 2xx,
  every client turn is 2xx (per the scenario's own verdict file —
  `CONFORMANCE_LIVE_VERDICT`, written by
  `conformance.process.test.ts` before its assert), and the recorded
  verdict is a `fail` under a rule that cites a provider doc. Every
  other outcome — a timeout, no upstream call, an upstream non-2xx, a
  test that died before the verdict, a client non-2xx, or a non-doc
  check — is `INCONCLUSIVE — <cause>`, never a failure.
  `conformance-verdict.test.ts` covers the recorded cases offline:
  gateway 504 on all-2xx upstream, vitest timeout, upstream 429, no
  upstream call, a crash before the verdict, a non-doc rule failure,
  and a clean doc-cited rule failure.
- **Report:** `docs/research/2026-11-24-conformance-run.md` carries
  the live results — five cells `fail (live-confirmed 2026-11-24)`
  (the two `thinking-after-tool:*->openai` cells on
  babelgate-default and ccr, plus `ccr /
  multi-turn-reasoning:responses->openai`), a live control note
  (babelgate opt-in passed both `thinking-after-tool:*->openai`
  cells; the `reasoning_content` 200 shows the field was accepted,
  not used), and the inconclusive cells with causes (ccr
  multi-turn-reasoning:anthropic->openai timed out; the Gemini cells
  hit 429/503/timeouts on three attempts; free-claude-code is "not
  confirmed" — a 503 on turn 1 with no upstream call in live mode,
  cause undiagnosed).
- **Files outside the Files block (this round), one full path per
  line:**
  `scripts/research/conformance-spy.ts`
  `scripts/research/conformance-spy.test.ts`
  `scripts/research/conformance-verdict.ts`
  `scripts/research/conformance-verdict.test.ts`
  `scripts/record-streams.ts`
  `scripts/record-streams.test.ts`
  `tests/process/mock-upstream.ts`
  `tests/process/scenarios/client.ts`
  `tests/process/scenarios/client.test.ts`
  `tests/process/scenarios/types.ts`
  `tests/process/scenarios/thinking-after-tool.ts`
  `tests/process/scenarios/multi-turn-reasoning.ts`
  `tests/process/conformance.process.test.ts`
  `scripts/research/conformance-live.sh`
  `docs/research/2026-11-24-conformance-run.md`
  `docs/research/2026-11-24-conformance-run.shapes.md`
  `docs/decisions.md` (this entry)

## v1.6 Task 13c — OpenRouter and DeepSeek presets pass reasoning back (v1.4 spec §3.3; v1.6 spec §3.3)

- **What shipped:** `ProviderPreset.reasoning_passback?: boolean` (type
  + `providerPresetSchema`), set `true` on `openrouter-free` and
  `deepseek` only. An entry's `reasoningPassback` is its own
  `reasoning_passback` when set, else the preset's, else unset (off) —
  in `yaml-config.ts` and on the env path (`--provider` /
  `TARGET_PRESET`, `env-config.ts`), which takes the preset's value the
  same way it takes `gaps`. An explicit `reasoning_passback: false`
  wins over the preset (owner decision 2026-11-24). Both presets are
  new in v1.6 and unreleased, so no released config changes behaviour;
  plain entries keep the flag off because other Chat servers may reject
  the field — a preset names one provider, so it can declare what that
  provider accepts.
- **Wire-format evidence (verified 2026-11-24):** OpenRouter documents
  `reasoning_content` as an alias of `message.reasoning` — "it
  functions identically to `reasoning`"
  (https://openrouter.ai/docs/use-cases/reasoning-tokens). DeepSeek's
  thinking-mode guide — now at
  https://api-docs.deepseek.com/guides/thinking_mode (the plan's
  `guides/reasoning_model` URL 404s; the guide moved) — says for
  requests carrying `tools` the `reasoning_content` of all previous
  turns "must be fully passed back" or the API returns a 400; without
  `tools` it is ignored. Each `reasoning_passback: true` carries its doc
  URL and date in a code comment, per the evidence rule.
- **Only the encoded field is `reasoning_content`** (unchanged encoder
  behaviour — no adapter, canonical or provider-pair change; the flag
  is preset data). `reasoning_details` passback — OpenRouter's
  encrypted and signed reasoning items for the Anthropic/Gemini models
  behind it — is out of scope and recorded here as a known limit.
- **Process coverage:** a `babelgate-preset` gateway
  (`CONFORMANCE_GATEWAYS`) runs `preset: openrouter-free` with only
  `base_url` pointed at the mock and no explicit `reasoning_passback`;
  it is held to the exact bar like `babelgate` (every broken rule
  fails, not only doc-cited ones). The default `npm run test:process`
  stays babelgate only. `conformance-live.sh` accepts
  `babelgate-preset` for the conductor's live step.
- **`src/cli-presets.ts` unchanged:** `babelgate presets` lists tier,
  key env, suggested models and docs date — there is no flag column for
  `reasoning_passback` to join.
- **Files outside the Files block:**
  `tests/process/conformance.process.test.ts` (the `babelgate-preset`
  gateway's registration — `GATEWAYS`, `GATEWAY_VERSIONS`,
  `GATEWAY_CONFIG_NOTES` — and the exact-bar `cellResult` clause; the
  task's process test names are generated by this file)
- **Step 5 live run (conductor, 2026-11-24)**, on commit 051df9a:

  | Check | Model | Result |
  |---|---|---|
  | `conformance-live.sh babelgate-preset thinking-after-tool:anthropic->openai` | deepseek/deepseek-r1-0528 (OpenRouter) | PASS (live); turn-2 assistant message keys `content, reasoning_content, role, tool_calls`; upstream 200, 200 |
  | `conformance-live.sh babelgate-preset thinking-after-tool:responses->openai` | deepseek/deepseek-r1-0528 (OpenRouter) | PASS (live); turn-2 assistant message keys `content, reasoning_content, role, tool_calls`; upstream 200, 200 |
  | `--preset claude-code --provider deepseek` edit task | deepseek-flash | PASS, 7 requests, all 200 |
  | `--preset codex --provider deepseek` edit task | deepseek-flash | PASS, 5 requests, all 200, catalog under `~/.babelgate` |

  OpenRouter `usage.prompt_tokens` for the same turn-2 request (non-streaming, `max_tokens: 16`),
  with no reasoning field / with `reasoning_content` / with `reasoning`:

  | Model | Upstream provider | none | `reasoning_content` | `reasoning` |
  |---|---|---|---|---|
  | deepseek/deepseek-r1-0528 | SiliconFlow | 135 | 135 | 135 |
  | deepseek/deepseek-v4.1-flash | Reka | 361 | 411 | 411 |
  | moonshotai/kimi-k3 | InferenceNet | 268 | 318 | 318 |
  | z-ai/glm-5.3 | Wafer / Makora / Makora | 192 | 241 | 241 |

  OpenRouter uses `reasoning_content` exactly like `reasoning` (same token count on three models).
  R1-0528 counts neither, so its chat template drops earlier-turn reasoning; the field name is not
  the cause. DeepSeek's own doc (https://api-docs.deepseek.com/guides/thinking_mode, read
  2026-11-24): with `tools`, `reasoning_content` "must be fully passed back … the API will return a
  400 error" otherwise; without `tools` it "will be ignored".

## v1.6 Task 13d — Conformance: live model keeps prior reasoning; Responses scenarios send real user items (v1.6 spec §3.10, D9)

- **Live model change (`scripts/research/conformance-live.sh`):** the
  OpenRouter default `deepseek/deepseek-r1-0528` →
  `deepseek/deepseek-v4.1-flash`. Evidence (same turn-2 body,
  non-streaming `max_tokens: 16`, `usage.prompt_tokens` no reasoning
  field / `reasoning_content` / `reasoning`, conductor's 13c live
  step): r1-0528 135/135/135 — its chat template drops earlier-turn
  reasoning, so a reasoning cell could pass live while the model
  never saw the sent-back reasoning; deepseek-v4.1-flash 361/411/411,
  kimi-k3 268/318/318, glm-5.3 192/241/241 — on those models the
  field is used. `CONFORMANCE_LIVE_MODEL_OPENAI` still overrides; the
  report names the model per run.
- **Scenario fix (pre-approved in the task; request inputs only, no
  assertion removed or weakened):** the Responses turns sent user
  text as bare strings inside `input`; the Responses API's array
  items are objects, so babelgate's decoder dropped each with a
  `field_dropped` note
  (`src/transformers/adapters/responses.items.ts`) and the upstream
  request had no user message from turn 2 on — visible in the
  2026-11-24 shapes appendix (the responses cells' `messages` lack
  the `content:<string:29>` user item their anthropic twins carry).
  Every Responses user turn now sends
  `{role: "user", content: "<text>"}` — the EasyInputMessage shape
  (`input[]` items may omit `type` when `role` is present,
  responses.items.ts; a real Codex client's wire shape). Turns, pass
  rules and replays are otherwise unchanged; the decoder behaviour
  stays as it is — the defect was the scenario's, not babelgate's.
- **`scripts/research/passback-tokens.ts` (new):** re-sends a turn-2
  spy-log body (the second recorded exchange — thinking-after-tool
  runs one upstream call per turn) to OpenRouter non-streaming with
  `max_tokens: 16` three times — no reasoning field /
  `reasoning_content` / `reasoning` — and prints one
  `variant=<v> status=<s> provider=<p> prompt_tokens=<n>` line each;
  bodies, completions and keys are never printed (the offline stub
  test asserts it). Key from `OPENROUTER_API_KEY`, base URL
  overridable via `PASSBACK_TARGET` (stub tests). Network script,
  not part of `npm test`.
- **Report docs:** `docs/research/2026-11-24-conformance-run.md` and
  `docs/research/2026-11-24-conformance-run.shapes.md` carry a Task
  13d amendment: the `*:responses->*` cells were collected under the
  input defect and the live cells under the r1-0528 blind spot; both
  are re-run by the conductor's Step 5 on the new model, and the
  docs record which cells changed (old and new model, date).
- **Step 5 results (conductor, 2026-11-24):** mock re-run — every
  cell's verdict unchanged from the 13b draft (request shapes only).
  Live re-run on `deepseek/deepseek-v4.1-flash` — changed cells:
  `ccr / multi-turn-reasoning:anthropic->openai` moved `fail
  (mock-only, unconfirmed)` → `fail (live-confirmed 2026-11-24)`;
  `ccr / streamed-tool-args:responses->openai` confirmed live;
  every `babelgate`/`babelgate-preset` (opt-in) OpenRouter cell
  passes live; `babelgate-default` and `ccr`
  `thinking-after-tool:{anthropic,responses}->openai` and `ccr
  multi-turn-reasoning:responses->openai` stay live-confirmed.
  Passback: `passback-tokens.ts` on the `babelgate-preset`
  `thinking-after-tool:anthropic->openai` spy log, two runs,
  provider Wafer — `prompt_tokens` none 349 / `reasoning_content`
  359 / `reasoning` 359. Not confirmable: every `*->gemini` cell
  (429/503, 504 at the gateway; retry after 20 minutes still 429)
  and every `free-claude-code` cell (HTTP 400 on turn 1, no
  upstream call; 503 in the 13b run) — those keep their mock
  values. Known tooling limits recorded in the report, not fixed
  here: the spy-log timing race (`conformance-spy.ts` writes on
  upstream `end`, `conformance.process.test.ts` re-reads on client
  completion — the ~line-363 comment "the spy writes before
  forwarding" does not match the code; observed once on
  `babelgate-preset multi-turn-reasoning:responses->openai`, two
  reruns passed, and every live-confirmed failure was re-checked
  against its spy log) and the verdict mislabel
  (`conformance-verdict.ts` prints `PASS (live)` for a verdict file
  whose result is `differs`).
- **Files outside the Files block:** none — every file named above
  is in the task's Files block.

## v1.6 Task 13e — judge.sh "tests beside each"; PATH guard for hook and scripts (conductor tooling)

- **`filesBlockPatterns` (`scripts/conductor/judge-checks.ts`):** when the
  task's `**Files:**` block contains the phrase "tests beside each"
  (case-insensitive), every listed `X.ts` also allows `X.test.ts` in the
  same directory — only the derived sibling tests are added, nothing
  else is widened. Fixes the false FLAG on `src/config/env-config.test.ts`
  by `judge.sh 183 v1.6 13c` (PR #183), reproduced as the seeded test
  `"tests beside each allows the sibling test file"`.
- **PATH guard (`scripts/conductor/app-env.sh`):** before `bin/` is
  prepended, each PATH entry that exists but can't be listed is dropped —
  `ls` fails with an error other than ENOENT ("No such file or
  directory"). That covers a stale mount's ENOTCONN (the reported
  `/tmp/.mount_t3_*` case, where `-e` alone can't tell "missing" from
  "can't stat") and an unreadable dir's EACCES; entries that don't exist
  are left alone because env's execvp skips ENOENT itself. `dirname` and
  the filtering `ls` run on a fixed `PATH=/usr/bin:/bin` so the guard
  works when the incoming PATH is already poisoned.
- **`scripts/conductor/session-env.sh`:** captures the session's PATH,
  runs its own commands on `/usr/bin:/bin`, and writes the filtered PATH
  `app-env.sh` produces (`bin/` first, unlistable entries gone) to
  `$CLAUDE_ENV_FILE` as `export PATH=<path>` escaped with `printf %q`, so
  the session's commands use the working PATH too.
- **`.claude/settings.json`:** the SessionStart hook command becomes
  `bash "$CLAUDE_PROJECT_DIR"/scripts/conductor/session-env.sh`, so the
  hook runs even when `/usr/bin/env` can't resolve `bash` through the
  poisoned PATH (the failure that left `CONDUCTOR_ACTOR` unset). No other
  settings change.
- **Files outside the Files block:** none — every file named above is in
  the task's Files block.
## v1.6 Task 13f — conformance tooling: spy-log race, `differs` verdict label, free-claude-code live output (spec §3.10, D9)

- **`scripts/research/conformance-spy.ts`:** counts in-flight
  exchanges (incremented when a request arrives, released after its
  log line lands — on every path: upstream end, upstream error,
  mid-body abort, forward error; a client that vanishes mid-upload
  releases its slot without a line). `GET /__inflight` answers
  `{"inflight": <n>}`.
- **`tests/process/conformance.process.test.ts`, live mode only:**
  `spyIdle` polls `/__inflight` every 50 ms up to 10 s before a turn
  re-reads the spy log — the old "the spy writes before forwarding"
  comment was wrong (the line lands on upstream `end`, which can lag
  the client stream). A drain timeout records the cell
  `inconclusive` and writes an `inconclusive` verdict — never a
  failure. `writeLiveVerdict` now also writes `not supported`
  verdicts for skipped pairs so a vitest pass on a skipped scenario
  cannot print `PASS (live)`. `liveModel` gives free-claude-code the
  `FCC_PROVIDER_ID/<model>` client ref (below). Mock mode unchanged.
- **`scripts/research/conformance-verdict.ts`:** the verdict file is
  read before the vitest exit code — `differs` → `DIFFERS (observed)
  — <reason>`, `not supported` → `NOT SUPPORTED`, `inconclusive` →
  INCONCLUSIVE with its recorded cause, `pass` or no file →
  `PASS (live)`. The CONFIRMED/INCONCLUSIVE rules for a non-zero
  exit are unchanged.
- **`tests/process/gateways/free-claude-code.ts`:** the 13d/13b
  no-upstream-call 400/503 root cause was the adapter's client model
  ref — FCC routes `provider/model` on the request's own model field
  and its provider catalog includes a built-in `deepseek`, so a bare
  `deepseek/deepseek-v4.1-flash` never reached the custom provider.
  `FCC_PROVIDER_ID` is exported; `fccModelRef` prefixes the client
  ref, `fccUpstreamModelId` strips it for `model_ids` (the upstream
  still sees the bare model id). Live mode only
  (`CONFORMANCE_LIVE_UPSTREAM` set): stdout/stderr tee to the spy
  log's path with `.jsonl` → `.gateway.log`
  (`tmp/conformance/live/<gateway>-<scenario>.gateway.log`),
  line-buffered through `redactGatewayOutput` — the spy's query-name
  and key-header redaction, never bodies.
- **Step 5 (live re-run on `deepseek/deepseek-v4.1-flash`):** run
  by the conductor on this branch 2026-11-24 — `babelgate-default`
  and `ccr` cells identical to the 13d table; free-claude-code
  reached the upstream after this PR's adapter fix (its earlier
  400/503 were our client model ref, not an FCC bug) and its five
  OpenRouter cells produced the live values now in the report.
  The FCC results are new versus the 13b draft and the 13d table
  and are subject to the owner's D9 decision before anything public
  is said about free-claude-code.
- **Files outside the Files block:** none — every file named above
  is in the task's Files block.

## v1.6 Task 13g — conformance: free-claude-code results repeated and diagnosed (spec §3.10, D9)

- **`docs/research/2026-11-24-conformance-run.md`:** the conductor's
  repeats on `deepseek/deepseek-v4.1-flash`, FCC pinned v6.15.0
  (e8806fb608ac) — `multi-turn-reasoning:anthropic->openai` stays
  `fail (live-confirmed)` 3 of 3: FCC does emit a `thinking` block
  for upstream `reasoning_content` without any setting
  (`output_enabled`, `core/reasoning.py:107-111`; chat transport at
  `providers/openai_chat/transport.py:318-328`), but signs it only
  from upstream-supplied signed/encrypted `reasoning_details` via
  `StructuredReasoningStream`, gated on the profile flag
  `structured_reasoning_details` (`transport.py:213-219`,
  `reasoning_details.py:252-263`, `stream_output.py:448-453`) — a
  flag no `FCC_CUSTOM_PROVIDERS` field can set
  (`providers/custom.py:159-167`, `profiles.py:131`,
  `config/custom_providers.py:33-47`), and DeepSeek sends no
  signature. `multi-turn-reasoning:responses->openai` stays
  `differs (observed)` 3 of 3: `reasoning_history_format:
  "reasoning_content"` is honoured (the echoed reasoning item does
  become `reasoning_content`,
  `core/openai_responses/chat_request.py:301-339,572-580`), but
  `prepare_history` runs at the profile's
  `HistoryScope.TOOL_CONTINUATION` (`profiles.py:132`,
  `behavior.py:68-69`), which keeps the field only inside the
  tool-call turn window (`core/history_replay.py:466-496,619-623`),
  and that scope is not configurable either. The three previously
  passing cells passed again (2 of 2 including the 13f run).
  **The cause for both cells is in free-claude-code itself** — the
  adapter config is unchanged, no offline test was added and no
  cell needs a rerun; whether the unsigned-thinking behaviour is a
  reportable upstream bug is the owner's decision under D9 and no
  issue was filed.
- **Files outside the Files block:** none — only the two
  Files-block files changed; `tests/process/gateways/free-claude-code.ts`
  stayed untouched because no adapter setting covers either cause.

## v1.6 Task 14 — UI: breaker state, cache hits, free-tier label (spec §3.3 cost honesty, §3.5)

- **The wire fields already existed; the work was rendering and one
  new field.** `/ui/api/routing` already emitted `breakers`
  (`config.breakers.snapshot()`, Task 9) and request rows already
  carried `cacheHit` (Task 10's `cache_hit` column → `traceToRow`);
  `ui/src/api.ts` only gained the typings. The one new wire field is
  `prices[].freeTier: {preset, docs, verified}`, emitted for a route
  whose provider's preset has `tier: "free"` — the label replaces the
  price and `lookupPrice` does not run for it (spec: "the label comes
  from the preset"; a free route's price cell reads `$0 (free tier,
  per <preset> docs on <verified>)` regardless of any bundled number).
- **The breaker column shows live state, not a guess:** a provider
  with no snapshot renders "—" (no traffic yet, or breakers off) —
  never a fabricated "closed". An open breaker renders
  `open · retry in <N>s|Nm` from `openUntil − now`, matching the §3.5
  cool-down semantics (expired opens already snapshot as closed
  server-side).
- **The cache-hit badge sits in the cost cell**, next to the $0 the
  hit prices at (§3.5 "usage rows mark cache hits with `$0`"), not in
  the routed column — a `cache hit` badge explains the zero; the
  `cache %` column stays prompt-cache-only (different feature).
- **"docs" is a link** to the preset's `docs` URL — "every claim
  links its evidence" — while the visible text stays the spec's exact
  label.
- **`Usage.tsx` needed no change**: no named test lands there and the
  response cache adds no usage aggregate (per-request `cacheHit` is a
  row field, not a `UsageGroup` column) — the Files block permits the
  file, it does not require touching it.
- **Files outside the Files block:** `ui/src/api.ts` — the typed
  fetchers: `RequestRow.cacheHit`, `RoutingInfo.breakers`,
  `prices[].freeTier` plus the `BreakerSnapshot`/`FreeTier` types the
  screens render; none of the three features typecheck without them.
  `src/services/response-cache.test.ts` — Task 10's
  `"stream hit replays events in order"` flaked in this PR's CI: the
  OpenAI stream encoder stamps `created` from `Date.now()` once per
  response (`openai.stream.ts`), so the two collects straddling a
  second boundary differed by that field alone; verified unrelated to
  this diff (3/3 local passes pre-fix) and frozen with a scoped
  `vi.spyOn(Date, "now")` inside the test — the `toEqual` assertion is
  unchanged. Unfixed semantics left for a later task: a cached unary
  hit keeps the stored `created` while a stream hit stamps a fresh
  one (canonical events carry no `created`; spec's "replayed in the
  client's format" arguably allows it — a wire-format call for the
  owner, not this task).

## v1.6 Task 15 — launch readiness (spec §3.8)

- **README restructured to the spec's order** — pitch → install per OS
  (brew, install.sh, install.ps1, npx, Docker) → free first run → proof
  → clients → everything else. The long reference (CLI flag table, env
  table, endpoint kinds, auth, errors, running-from-source, testing,
  live tests, project structure, Docker detail, stack) moved to
  `docs/reference.md`; the CLI table was updated for `--provider`,
  `--preset codex`, `babelgate presets` and `--version`, and the env
  table gained `TARGET_PRESET`, `TARGET_API_KEY_ENV`, `CACHE` and
  `CIRCUIT_BREAKER` — all four trace to `src/cli-first-run.ts` and
  `src/config/env-config.ts`.
- **D9 applied: no competitor claims went public.** Zero open issues
  exist (`gh issue list`, 2026-11-25) and no upstream issues have been
  filed, so README, listings and `docs/comparison.md` carry no
  conformance results and no reasoning-passback comparison. The
  findings sit in `docs/launch/v1.6-launch.md` under a marked
  "owner: competitor results, pending upstream issues" section as
  draft source material, summarising
  `docs/research/2026-11-24-conformance-run.md` verbatim (versions,
  dates, cell labels). `docs/comparison.md` changes are confined to
  babelgate's own column: circuit breaker and cache cells moved from
  "planned (v1.6)" to the shipped descriptions, the Install cell
  gained the binaries, and the sources list names the new files —
  every competitor cell is untouched.
- **Demo tapes updated for the binary + free first run, not
  re-recorded here.** `demo.tape` now runs `babelgate --preset
  claude-code --provider gemini-free`; `codex.tape` runs `babelgate
  --preset codex --provider gemini-free` and shows the printed
  config.toml block. Both wait on the output the binary actually prints
  (verified offline against a rebuilt `dist-bin/babelgate`: the
  `export` lines, `Paste into ~/.codex/config.toml:` and
  `--- end of config.toml block ---`). No provider key exists in this
  sandbox, so **the GIFs were not re-recorded** — recording is the
  conductor's step; `docs/assets/demo.gif` and
  `docs/assets/demo-codex.gif` (Files-block files) are deliberately
  unchanged, and the README alt text already describes the planned
  re-recording (Claude Code / Codex on the Gemini free tier).
- **Files outside the Files block:** `docs/reference.md` (new) — spec
  §3.8's "long reference moved under `docs/`" needs a destination file
  and the Files block names none. `scripts/demo/record-demo.sh` — the
  tape's runner: the tape now types `babelgate` on the `gemini-free`
  preset, so the script's contract changed from `OPENROUTER_API_KEY`
  to `GEMINI_API_KEY` and it must put the binary on PATH
  (`BABELGATE_BIN`, else a `npm run build:binary` product, symlinked
  into `/tmp/babelgate-bin`); without it the new tape cannot run.
  `scripts/demo/record-codex-demo.sh` — same reason, plus its
  `config.toml` now mirrors the printed block (`model =
  "gemini-3.8-flash"`, `model_catalog_json` under the real
  `~/.babelgate`). `docs/decisions.md` — this entry.
- **Resolved without asking:** `irm … | iex` chosen as the Windows
  install line (install.ps1's documented invocation form with its
  default `%LOCALAPPDATA%\babelgate\bin`); winget presented as
  "manifest prepared, pending submission" rather than an install
  command (D4 — submission is the owner's); no "under a minute" first-
  run claim (gate F is Task 17's); the "5+ good first issue candidates"
  in `docs/launch/repo-settings.md` are written as proposed issue
  texts with file links, because no open issues exist to label; the
  FUNDING patch adds `.github/FUNDING.yml` with `github:
  [dorrabbkhan]` only — enabling Sponsors stays the owner's act.
## v1.6 Task 16 — landing page (spec §3.8, D8, `docs/assets/landing-mockup-v2.html`)

- **The table's check rule:** a client×provider cell earns `✓` when the
  four core features (`plain`, `stream`, `tools`, `stream_tools`) all
  record `pass` or `note` in the matrix — the everyday-chat claim the
  page makes; structured output, reasoning and media stay one click
  away in `docs/compatibility.md`, which the page names in the table
  caption and links. Rows are client dialects from the matrix
  (`anthropic`→Claude Code, `responses`→Codex, `openai`→OpenAI-format
  apps, `gemini`→Gemini-format apps, `ollama`→Ollama apps); a source
  with no recorded cell gets no row, and a source unknown to the label
  map renders under its own id — "clients with matrix data only".
  Column headers are the provider dialect names (`OpenAI`, `Gemini`,
  `Ollama`, `Anthropic`, `Responses`), so OpenRouter/DeepSeek are not
  claimed as separately-tested targets — the caption says they ride the
  OpenAI column.
- **"Last checked" sources:** no committed file carries the latest
  replayed client versions, so `scripts/site/build-site.ts` reads the
  client-replay `summary.md` + a `run.json` (`{url, date}`) from
  `tmp/client-replay/` — the Pages workflow patch downloads the most
  recent green `live.yml` run's `client-replay-<id>` artifact into
  that path. Absent either (a plain checkout), the line degrades to
  "checked automatically on every change" plus the replay link parsed
  from the `docs/compatibility.md` header — nothing is ever typed by
  hand. Verified locally against the real run-45229829599 artifact:
  `Claude Code 2.1.330 · Codex 0.171.0 · 23 Nov 2026`.
- **Recipe-only clients** are discovered, not listed: any
  `docs/recipes/*.md` with a `# Recipe: <Name> on` title and a `>
  **Verified:**` header blockquote earns a "verified by hand on
  <version> · <date>" row linking the recipe (first `\d+.\d+` token =
  version, first `YYYY-MM-DD` = date). Today: Open WebUI v0.13.4,
  Continue 1.5.47, Aider 0.86.2. Cursor is omitted — its header says
  "Not verified end to end". A verified client already present as a
  matrix row is skipped.
- **Mockup deviations (content, not look):** spec §3.8's required
  content adds two blocks the mockup lacks — a numbered "free first
  run" strip under the install tabs and the `docs/assets/demo.gif`
  demo section (copied into `dist-site/` at build, no external
  request). The "Copied ✓" button label lost its `✓` so the only
  check marks in the file are the generated table cells (the named
  test pins this). `og:image`/`og:url` use the Pages URL named in the
  spec (`dorrabbkhan.github.io/babelgate`). `site/og.png` is a
  1200×630 Playwright screenshot of the built page.
- **Files outside the Files block:** `.gitignore` — added `/dist-site/`
  beside `/dist/`/`/dist-bin/`/`/dist-packaging/` so the local build
  output can't dirty the tree (the Pages job writes there too).
- **Cell-order detail:** check-pop delays compute to fixed 2.80–3.92 s
  values at build time; recipe rows carry no animation. An emptied
  `tests/matrix/.out/matrix.json` (`cells: {}`, e.g. after a partial
  `vitest` run wiped `.out/`) is treated as absent and the committed
  `docs/compatibility.md` drives the table — the Pages job always takes
  that path since it does not run the pair tests.

## v1.6 Task 17 — live cases; gates E and F (spec §4) · OWNER REVIEW

- **Forced-429 breaker case** (`tests/live/gateway.live.test.ts`): a
  local `node:http` stub on `127.0.0.1:0` answers 429 to every
  request — the rate limit is forced deterministically, never
  borrowed from a provider. `circuit_breaker: {failures: 1,
  cooldown_ms: 60000}` opens `limited` after its first eligible
  failure. The case asserts the exact state change:
  `/ui/api/routing` reports `limited` `open` with
  `consecutiveFailures: 1` and `ollama` `closed`, and the next
  request is served by the `ollama` fallback
  (`x-babelgate-provider: ollama`, `x-babelgate-attempts: 1` — the
  skipped_open hop is not an attempt) with no new stub hit. Verified
  end-to-end offline against a stub Ollama (`/api/tags` +
  `/api/chat`): PASS (317 ms).
- **Free/cheap preset cases**: derived from `PROVIDER_PRESETS` at
  load — `tier` free or cheap, `api_key_env` present, `suggested`
  non-empty (today: openrouter-free, gemini-free, nvidia-nim,
  cerebras, deepseek). Each preset's describe registers only when
  its key env var is set — the file's `if (process.env.X)` pattern,
  plus the `live suite: skipping …` log line; no skip APIs. The
  request uses the preset's own `suggested` model — never a
  hard-coded copy — in the client dialect that entry was proven for
  on the Task 8 edit task (`claude-code` → `/v1/messages`, `codex` →
  `/v1/responses` with `store: false`, `openai-apps` →
  `/v1/chat/completions`), routed through a yaml `preset:` provider
  entry so the preset fills type/base_url/api_key_env/gaps itself.
  `groq` gets no case — its candidates failed the Task 8 edit task,
  so it has no `suggested`. Assertions are the 200 status, the
  `x-babelgate-provider` name and the source-dialect shape only —
  no prompt or completion text is asserted or printed.
- **Live preset cases vs. spec §4 "on the edit task" (owner decision, 2026-12-02)**:
  The live suite sends each preset's `suggested` model one minimal
  request in each client dialect instead of running the edit task.
  Accepted by the owner: every `suggested` value was admitted only
  after the conductor proved it on the edit task live (v1.6 Task 8
  entry); the live cases catch the drift that matters between releases
  (a model renamed, retired or no longer answering through babelgate);
  gate F re-ran the full edit task on `openrouter-free` on Linux and
  Windows. Rule from here on: whenever a preset's `suggested` model
  changes, the edit task is re-proven live for it before merge.
- **`scripts/gates/first-run.sh <install-cmd> <preset> <client>`**
  (gate F): runs the install one-liner under a fresh `mktemp -d`
  HOME (with `$HOME/.local/bin` on PATH so install.sh's default
  target is found), derives the preset's key env var *name* from the
  installed product's own `babelgate presets` output (the value is
  never printed), starts `babelgate --preset <client> --provider
  <preset>` on a free port, then applies the printed client
  instructions as a stranger would: the `export ANTHROPIC_*` lines
  become the claude run's env, the printed config.toml block is
  written verbatim to `$HOME/.codex/config.toml` plus the
  `approval_policy`/`sandbox_mode` keys codex-edit.sh uses (the
  non-interactive equivalent of a user's approval; top-level keys,
  inserted before the first `[table]`). `setup_seconds` is measured
  on `process.hrtime.bigint()` (monotonic and system-wide —
  CLOCK_MONOTONIC on Linux, mach_absolute_time on macOS — so the
  separate `node -e` calls share an epoch; per-process
  `performance.now()` would read ~0 on every call, and `date +%s`
  is a wall clock that can jump) from the install's start to
  exports applied + `/health` green; the edit task itself is
  untimed. Every exit path
  prints exactly one `FIRST_RUN setup_seconds=<n> client=<client>
  preset=<preset> result=<PASS|FAIL>` line. `--docker` re-executes
  the script inside `docker run --rm node:24` with the repo mounted
  and the client CLI npm-installed first (untimed prep); every
  `*_API_KEY` and the proxy vars are forwarded by name. `--dry-run`
  / `FIRST_RUN_DRY_RUN=1` prints the plan offline. ShellCheck
  0.10.0 clean.
- **Reuse, not duplication**: the proven gate scripts
  (`claude-code-edit.sh`, `codex-edit.sh`) could not be invoked —
  each owns its own proxy lifecycle. What is reused is their
  fixture (`scripts/gates/fixtures/edit-task`), their client
  invocations and env vars verbatim (claude `-p` + `--allowedTools`,
  `codex exec --skip-git-repo-check` + scratch CODEX_HOME +
  `CODEX_TIMEOUT_S`), and their verdict (the fixture's own
  `npm test`).
- **Gate E evidence** (spec §4): offline half on this branch — all
  eight D7 tests in `scripts/gates/shape-diff.test.ts` pass: the
  seeded wire changes `"pr142 schema-only diff exits 0"`, `"pr149
  schema-only diff exits 0"` and `"schema root removed is reported,
  exit 0"` show schema contents are ignored, while `"new tool name
  still fails"`, `"new content block type still fails"`, `"new SSE
  event type still fails"`, `"new top-level key still fails"` and
  `"new key inside a known block still fails"` prove real wire
  changes still exit 1. Replay half: scheduled Live run
  45229829599 (2026-11-23, main bfb7f63, which contains D7
  c9c905b), job `client-replay` success: Claude Code 2.1.330 edit
  gate PASS, recorded run PASS, shape diff 0 added / 11 removed;
  Codex 0.171.0 edit gate PASS, recorded run PASS, shape diff 0
  added / 0 removed. npm latest on 2026-11-25 is Claude Code
  2.1.332 / Codex 0.172.0; the next Monday replay covered them:
  scheduled Live run 46486989201 (2026-11-30, main 172c6ea), job
  `client-replay` success: Claude Code 2.1.332 edit gate PASS,
  recorded run PASS, shape diff 0 added / 11 removed; Codex
  0.172.0 edit gate PASS, recorded run PASS, shape diff 0 added /
  4 removed. Both clients also passed gate F's edit task above
  on those newer releases.
- **Gate F results** (spec §4 — first run from scratch, install +
  client pointed at babelgate under a minute; `first-run.sh` is the
  driver on every leg):

  | machine | client | preset | install cmd | setup_seconds | result |
  |---|---|---|---|---|---|
  | Linux container (node:24) | claude-code | openrouter-free | `npm install -g ./babelgate-1.5.1.tgz` (npm pack of PR head 6907343; v1.6 binaries not yet published) | 4 | PASS |
  | Linux container (node:24) | codex | openrouter-free | `npm install -g ./babelgate-1.5.1.tgz` (npm pack of PR head 6907343; v1.6 binaries not yet published) | 5 | PASS |
  | macOS | claude-code | per available keys | per run | not run by hand (no Mac); covered by the release workflow's `npm run test:process` on darwin-arm64 (`macos-latest`) and darwin-x64 (`macos-15-intel`); owner accepted for v1.6, 2026-12-02 | not run by hand (no Mac); covered by the release workflow's `npm run test:process` on darwin-arm64 (`macos-latest`) and darwin-x64 (`macos-15-intel`); owner accepted for v1.6, 2026-12-02 |
  | macOS | codex | per available keys | per run | not run by hand (no Mac); covered by the release workflow's `npm run test:process` on darwin-arm64 (`macos-latest`) and darwin-x64 (`macos-15-intel`); owner accepted for v1.6, 2026-12-02 | not run by hand (no Mac); covered by the release workflow's `npm run test:process` on darwin-arm64 (`macos-latest`) and darwin-x64 (`macos-15-intel`); owner accepted for v1.6, 2026-12-02 |
  | Windows (VM, MSYS2 UCRT64) | claude-code | openrouter-free | `npm install -g ./babelgate-1.5.1.tgz` (npm pack of PR head d1566e2) | 22 | PASS (owner, 2026-12-02) |
  | Windows (VM, MSYS2 UCRT64) | codex | openrouter-free | `npm install -g ./babelgate-1.5.1.tgz` (npm pack of PR head d1566e2) | 24 | PASS (owner, 2026-12-02) |

  Windows history: on 2287ca8, claude-code passed (17 s) but codex failed (20 s) because the printed config.toml had an unescaped Windows path; fixed in d1566e2, and both legs re-run and passed on d1566e2 (the claude-code re-run is the first with a scratch USERPROFILE).

  macOS scope: `test:process` proves the shipped binary starts and serves the replayed provider traffic on each macOS runner; it does not run Claude Code or Codex through the edit task or time a first run. The owner accepted CI as the macOS evidence for v1.6 (2026-12-02).

  Linux leg run by the conductor on 2026-11-25 with
  `scripts/gates/first-run.sh --docker "npm install -g ./babelgate-1.5.1.tgz" openrouter-free <client>`;
  clients Claude Code 2.1.332 and Codex 0.172.0 (npm latest that
  day); whole container run incl. image start and client install:
  34 s (claude-code), 73 s (codex). The edit-task fixture fails
  unedited (`sum` returns a - b), so PASS means the client fixed
  it through babelgate. Gate F's release form (install.sh on the
  published v1.6.0 binary) is re-run at gate G.

  Windows: first-run.sh is bash; run it from Git Bash or WSL.

- **Fix round 3 (owner-approved, 2026-12-02):** `codexConfigToml`
  now prints every interpolated TOML basic-string value through
  `JSON.stringify`, so Windows catalog paths escape their backslashes
  instead of producing invalid TOML (`\U` is not a valid TOML escape);
  the regression test uses a Windows path with a space.
  `scripts/gates/first-run.sh` also exports `USERPROFILE` in Windows
  form when `cygpath` is present, because Node's `os.homedir()` reads
  `USERPROFILE` rather than `HOME` on Windows. `src/cli-first-run.ts`
  and `src/cli.test.ts` are files outside the Files block, approved by
  the owner on 2026-12-02 for this round.
- **Files outside the Files block:** `scripts/gates/first-run.test.ts`
  — offline coverage of `--dry-run` (both clients' plan output, the
  docker re-exec command, sentinel key value never echoed), argument
  validation and `bash -n`/shellcheck hygiene; a small vitest test
  beside the script like the other `scripts/gates/*.test.ts`.
- **Live/network steps** — the `first-run.sh` Linux container leg
  is done (see the Gate F table). `npm run test:live` was run by
  the owner on 2026-11-25 on PR head 2287ca8 with provider keys
  and a local Ollama (Docker, `qwen2.5:0.5b`): 8 files, 139/139
  passed, 0 skipped, including `breaker opens on a forced 429
  route` and both suggested-model cases for openrouter-free,
  gemini-free, nvidia-nim, cerebras and deepseek. (The
  conductor's session was not permitted to run it.) The owner leg
  on macOS is no longer required for v1.6 (owner decision,
  2026-12-02). The Devin sandbox had no
  Docker or client CLIs and no working network to providers;
  offline evidence above.

## v1.6 Task 18 — CHANGELOG, roadmap, 1.6.0 (2026-12-02) · OWNER GATE

- **Version `1.6.0`** set with `npm version 1.6.0 --no-git-tag-version`:
  `package.json` and the two root `"version"` entries of
  `package-lock.json` only; no dependency or lockfile package entry moved.
  The root `dependencies` object is byte-identical to v1.5.1's (11 direct
  runtime dependencies); clean `--omit=dev` installs of the v1.5.1 and
  1.6.0 package files both produced 107 installed production packages
  (`npm ls --omit=dev --all --parseable`, excluding the root line), so
  the runtime dependency count did not grow.
- **CHANGELOG `## [1.6.0] - 2026-12-02`** uses the plan's user-facing
  language: single-file binaries and verified installers, free/cheap
  presets and the one-command first run, the passive circuit breaker,
  the opt-in exact-match response cache, `between_tools`, recipes and
  launch material; changed proof/replay behaviour; the user-visible
  fixes from Tasks 8a/8b/8c, 13c and 17; and known limitations. The
  summary states that the direct runtime dependency count is unchanged
  at 11 (binary tooling and SDK examples are dev-only). Compare links:
  `[Unreleased]` → `v1.6.0...HEAD`, `[1.6.0]` → `v1.5.1...v1.6.0`.
- **Roadmap** per the task: status "v1.6 released — …" and next "the
  public launch and its 60-day signals; Phase 3 starts with v2.0";
  "Last revised 2026-11-20" unchanged (that is the revision spec's
  date, not the release date).
- **Files outside the Files block:** `docs/decisions.md` — this entry,
  required by the repository workflow. No product, test or workflow file
  outside the task's Files block changed.
- **Owner steps after merge** (plan Step 4, gate G; not done here): tag
  `v1.6.0`; let the release workflow build the five platform archives,
  `SHA256SUMS`, cosign bundles and SBOM; attach and verify them;
  verify `install.sh` and Homebrew fetch the published release; submit
  winget; publish npm and GHCR as in v1.5 gate D; enable Pages; post
  the launch.

- **Gate G results (2026-12-02, steps run by the owner after the Task 18
  merge; lines marked "conductor re-check" were repeated by the
  conductor from public data, the rest are the owner's terminal output
  as reported):**
  - Tag `v1.6.0` on `ddb602a` (merge of PR #199); the `Release`
    workflow run `46898485812` finished `success`.
  - **GHCR image** `ghcr.io/dorrabbkhan/babelgate:1.6.0`, digest
    `sha256:03eb3b86e7c9e0e76ae10a5455292ca9bf7babce46e38c399b1aa38417dedc28`.
    **`cosign verify`: PASS** against the `release.yml@refs/tags/v*`
    identity and the GitHub Actions OIDC issuer (claims validated,
    transparency-log entry verified offline, certificate chain
    verified).
  - **Release files, checksums (conductor re-check):** `sha256sum
    --check --ignore-missing SHA256SUMS` on the downloaded
    `release-files` artifact: OK for all five archives
    (`darwin-arm64`, `darwin-x64`, `linux-arm64`, `linux-x64`,
    `win-x64.zip`) and `babelgate-1.6.0.cdx.json`. The SBOM is the
    CI-generated one (the `release-files` job).
  - **GitHub release assets (owner, `gh release view`):** 13 files: the
    five archives (`darwin-arm64`, `darwin-x64`, `linux-arm64`,
    `linux-x64` as `.tar.gz`, `win-x64` as `.zip`), one
    `.sigstore.json` bundle for each archive and for `SHA256SUMS`,
    `SHA256SUMS`, and `babelgate-1.6.0.cdx.json`.
  - **`cosign verify-blob`: PASS (owner)** for all six signed files
    (the four `.tar.gz` archives, `babelgate-1.6.0-win-x64.zip` and
    `SHA256SUMS`), each against its `.sigstore.json` bundle with the
    `release.yml@refs/tags/v*` identity and the GitHub Actions OIDC
    issuer.
  - **npm** (conductor re-check): `babelgate@1.6.0` is on the registry,
    dist-tag `latest` = `1.6.0`, integrity
    `sha512-lZAOXTauK+NYgL0/UOwTYfumYjcKmmuIhUJsj4Kik3j+HYq0uij08OZWRPqhrjg78n0Kb+DLDh+WhCRXfKbv1A=`.
    **`npm audit signatures`: PASS (owner)** on a clean install of
    `babelgate@1.6.0` outside the repository (99 packages added, 100
    audited with `babelgate`): 99 packages with verified registry
    signatures, 22 with verified attestations, `found 0
    vulnerabilities`. `npx -y babelgate@1.6.0 --help` prints the usage
    text, including `--provider` and `babelgate presets`. Published by
    hand, so no provenance bundle for `babelgate` itself (as in v1.5,
    gate D). The install printed `npm warn deprecated
    prom-client@15.1.3: prom-client has been replaced by
    @prometheus-io/client`.
  - **`install.sh` on Linux x64 (owner):** `install.sh --version 1.6.0
    --dir <tmp>` installed a binary that prints `babelgate 1.6.0`.
    **Tampered download (Review Focus 4, conductor run against the real
    1.6.0 files):** one byte appended to the linux-x64 archive on a
    local mirror made `install.sh` print `SHA-256 mismatch for
    babelgate-1.6.0-linux-x64.tar.gz (expected 1e81a1a5…, got
    1c57833a…) - aborted, nothing installed`, exit 1, and the install
    dir stayed empty (the cosign-failure path was not exercised).
    **`install.ps1` on Windows (owner, `-Version 1.6.0 -Dir <tmp>`):**
    installed `babelgate.exe`, which prints `babelgate 1.6.0`;
    `babelgate presets` runs. cosign was not installed on that
    machine, so the installer printed its "signature not verified"
    note and checked the SHA-256 only (the cosign path on Windows was
    not exercised). In that PowerShell console the `—` in the
    `babelgate presets` lines prints as `Γ��` (UTF-8 shown in a legacy
    code page).
  - **Homebrew:** tap `dorrabbkhan/homebrew-babelgate`, commit
    `4442235` (formula 1.6.0, rendered by `scripts/packaging/render.ts`
    from the signed `SHA256SUMS`; conductor re-check: the four archive
    hashes in the formula equal the `SHA256SUMS` lines). In the
    `homebrew/brew` Docker image (Linux) the formula installed and its
    `test do` block ran (`babelgate --version`). `brew audit --strict`
    reported two style findings, a redundant `version` line and a
    `desc` of 97 characters (limit 80); fixed in tap commit `e088a99`
    (the audit was not re-run). macOS was not tested.
  - **winget:** `microsoft/winget-pkgs` PR #495165 (new package
    `dorrabbkhan.babelgate` 1.6.0), CLA agreed. The first validation
    failed at "Manifest Validation": `The filename must match the
    PackageIdentifier and ManifestType properties from the manifest.
    actual 'dorrabbkhan.babelgate.version.yaml', expected
    'dorrabbkhan.babelgate.yaml'`. `render.ts` and its template
    named the version manifest wrongly (task 6 never ran `winget
    validate`). The owner renamed the file on the PR branch, and the
    PR was open with labels `New-Package` and `Validation-Guide` at the
    last check.
    **`winget validate --manifest` on Windows: PASS
    (owner)** for the fixed three files (`dorrabbkhan.babelgate.yaml`,
    `.installer.yaml`, `.locale.en-US.yaml`, schema 1.9.0). `winget
    install --manifest` was not run. Not merged yet; the remaining
    pipeline checks have not been seen to pass.
  - **GitHub Pages:** enabled (source: GitHub Actions); the `pages`
    workflow run by `workflow_dispatch` on 2026-12-02 finished
    `success`. Site URL `https://dorrabbkhan.github.io/babelgate/`;
    page content not re-checked here.
  - **Launch post:** not posted at the time of this entry.
  - **Follow-ups found by the gate (not part of 1.6.0, no shipped
    file affected):** (1) `packaging/winget/dorrabbkhan.babelgate.version.yaml.tmpl`
    and `scripts/packaging/render.ts` must write
    `dorrabbkhan.babelgate.yaml` for the version manifest, with the
    test that asserts the name; (2) `packaging/homebrew/babelgate.rb.tmpl`
    must drop the `version` line and shorten `desc` to under 80
    characters; (3) check whether the winget manifest schema `1.9.0`
    in the templates is still accepted; (4) `prom-client` (a runtime
    dependency) is deprecated upstream in favour of
    `@prometheus-io/client`: decide whether to move, which would be a
    runtime-dependency change and so owner-reviewed; (5) `babelgate presets` prints `—` as `Γ��` in a Windows PowerShell console with a legacy code page: use ASCII in CLI output (plan Task 20).

## Owner decision 2026-12-02 — `prom-client` deprecation deferred to v2.0

- npm prints `prom-client@15.1.3: prom-client has been replaced by @prometheus-io/client` on every
  install of `babelgate@1.6.0` (gate G). `prom-client` is used only in `src/observe/sinks/metrics.ts`
  (the `/metrics` sink). `npm audit` reports 0 vulnerabilities; nothing is broken.
- **Owner decision (option A):** leave it in 1.6.x; migrate in v2.0. The migration is a runtime
  dependency swap, so it is owner-reviewed; the replacement's API and maintenance status have not been
  checked yet and are the first step of that task.

Files: docs/superpowers/plans/2026-11-20-babelgate-v1.6-plan.md, docs/decisions.md, docs/roadmap.md

## v1.6 Task 19 — packaging templates: winget version-manifest name, Homebrew style (spec §3.2, D3/D4) · OWNER REVIEW

- **winget version-manifest filename.** Gate G evidence (2026-12-02):
  `microsoft/winget-pkgs` manifest validation expects the version
  manifest of a multi-file manifest to be `<PackageIdentifier>.yaml`.
  `scripts/packaging/render.ts` now writes
  `dorrabbkhan.babelgate.yaml`; the installer and default-locale files
  keep `dorrabbkhan.babelgate.installer.yaml` and
  `dorrabbkhan.babelgate.locale.en-US.yaml`. The header comment and the
  output-layout comment name all three exact outputs. The template was
  renamed from
  `packaging/winget/dorrabbkhan.babelgate.version.yaml.tmpl` to
  `packaging/winget/dorrabbkhan.babelgate.yaml.tmpl` (the plan's rename
  option), so the template name mirrors the rendered file name.
  `WINGET_MANIFEST_VERSION` stays `1.9.0`; nothing in the render tests
  suggests a schema change.
- **Homebrew formula style.** `packaging/homebrew/babelgate.rb.tmpl`
  no longer emits the redundant `version` line: the archive URLs carry
  `{{VERSION}}`, so Homebrew scans the version from the URL. `desc` is
  exactly `Translate between LLM API formats; run Claude Code or Codex
  on any model` (72 characters, under Homebrew's 80-character limit).
  URLs and hashes are still rendered from the release `SHA256SUMS` and
  the existing URL/hash test is unchanged.
- **Tests.** Added `"version manifest is written as
  <PackageIdentifier>.yaml"`, `"no file named *.version.yaml is
  written"`, `"formula has no version line"` and `"formula desc is
  under 80 characters"`; the review fix added
  `"formula urls and hashes still match SHA256SUMS"`; updated the existing
  winget shape and schema header tests to read `dorrabbkhan.babelgate.yaml`. Before
  implementation the six affected assertions failed for the expected
  reasons (old output name, redundant version line, 97-character
  description); after implementation all 8 tests in
  `scripts/packaging/render.test.ts` pass.
- **Files outside the Files block:** none — every changed file is named
  in the task's Files block.
- **Recording/network step:** rendering from the real 1.6.0
  `SHA256SUMS` and diffing against the owner's fixed tap formula and
  `microsoft/winget-pkgs` PR #495165 (plan Step 5) is run by the
  conductor.

## v1.6 Task 20 — `babelgate presets` output is ASCII (Windows consoles) · OWNER REVIEW

- **ASCII separator.** `src/cli-presets.ts` now joins the preset summary
  and docs URL with ` - ` instead of ` — `; row order,
  `formatPresetList`'s signature and every other part of the output are
  unchanged. This answers the owner's gate-G evidence that the em dash
  printed as `Γ��` in a Windows PowerShell console using a legacy code
  page. A scan of `src/cli.ts`, `src/cli-presets.ts` and
  `src/cli-first-run.ts` still finds non-ASCII characters only in code
  comments, not in strings printed by the CLI.
- **Tests.** Added `"preset list rows contain only ASCII"` over the full
  `PROVIDER_PRESETS` list and `"preset list row format is name, summary,
  hyphen, docs URL, verified date"` with one exact row. Before the fix
  both failed on the em dash; after it all four tests in
  `src/cli-presets.test.ts` pass.
- **Quoted rows in docs.** The `(tier ` scan found no quoted
  `babelgate presets` rows in `README.md`, `docs/reference.md`,
  `docs/recipes/` or the other user docs, so no doc row needed an
  update. The remaining matches are the v1.6 plan/spec text, historical
  `docs/decisions.md` entries, source code and tests/scripts rather than
  documentation quoting the command's output.
- **Files outside the Files block:** none — every changed file is named
  in the task's Files block.

## v1.6 Task 21 — install.ps1 finds winget's cosign-windows-amd64 (spec §3.2) · OWNER REVIEW

- **Cosign lookup.** `install/install.ps1` now resolves the cosign
  executable once with `Get-Command cosign`, falling back to
  `Get-Command cosign-windows-amd64` when winget's `sigstore.cosign`
  install only puts `cosign-windows-amd64.exe` on PATH. Both
  `verify-blob` invocations run through the resolved command's
  `.Source` path rather than the bare `cosign` name. Verification
  failure messages, the missing-cosign note, the identity regexp,
  issuer and `install/install.sh` are unchanged.
- **Tests.** Added `"install.ps1 falls back to cosign-windows-amd64
  when cosign is not on PATH"` and `"install.ps1 runs verify-blob
  through the resolved cosign command"` as text assertions because no
  pwsh exists in CI or the sandbox. Before implementation they failed
  on the missing fallback lookup and bare `& cosign` invocations;
  after implementation all 11 tests in `install/test/install.test.ts`
  pass.
- **Missing-cosign hint.** The note line is exactly as before, with
  no string splitting: it prints the manual
  `cosign verify-blob --bundle ...` command in one plain string. The
  first revision split the word as `'verify-' + 'blob'` only to
  satisfy the plan's "exactly two lines contain verify-blob" wording.
  On 2026-12-07 the owner approved changing that test to count only
  invocation lines (lines starting with `& `), as above, and to keep
  a positive assertion that the note still shows the manual
  `cosign verify-blob --bundle ...` command. The plan's original
  wording is superseded by this entry; the plan file is unchanged.
- **Files outside the Files block:** none — every changed file is
  named in the task's Files block.
- **Windows verification:** plan Step 5 (fresh PowerShell with only
  winget's cosign install) is the owner's recording/network step and
  was not run here.
- **Windows verification (owner, 2026-12-07).** On Windows in an
  elevated PowerShell, the owner installed cosign 3.1.6 with
  `winget install sigstore.cosign` (winget package
  `Sigstore.Cosign`); the executable was
  `C:\Users\Dorrabb\AppData\Local\Microsoft\WinGet\Links\cosign-windows-amd64.exe`.
  A first run of `install.ps1` from the raw URL of branch
  `v1.6/task-21-install-ps1-winget-cosign` with
  `-Version 1.6.0 -Dir <tmp>` printed `Verified OK` twice,
  `signature verified by cosign (release.yml, keyless)`,
  `installed babelgate 1.6.0` and `babelgate 1.6.0`; because that
  window still had the earlier workaround's `cosign.exe` copy on
  `PATH`, it did not isolate the fix. In the isolating run the
  workaround folder was removed from `$env:Path`, `Get-Command cosign`
  found nothing, and `(Get-Command cosign-windows-amd64).Source`
  printed the winget path above. Then `install.ps1 -Version 1.6.0
  -Dir <tmp>\bin2` printed `Verified OK` twice,
  `signature verified by cosign (release.yml, keyless)`,
  `installed babelgate 1.6.0` and `babelgate 1.6.0`; the
  "cosign not found" note was not printed. The fallback to
  `cosign-windows-amd64` therefore verified the signatures on a real
  winget install. Not exercised: the cosign-failure path on Windows,
  and macOS/Linux (this change is `install.ps1` only).

## v1.6 gate G follow-up results (2026-12-03/04)

1. **Task 19 step 5 (conductor).** `scripts/packaging/render.ts --version 1.6.0` on the real 1.6.0 `SHA256SUMS`.
   `diff -u` of the rendered `Formula/babelgate.rb` against the owner's fixed tap formula, and `diff -ru` of the
   rendered winget manifests against the three files on `microsoft/winget-pkgs` PR #495165: both empty,
   byte-identical. The rendered `desc` is 72 characters; the formula has no `version` line.
2. **Schema 1.9.0 (Task 19 follow-up 3).** `winget validate --manifest` passed for the owner (gate G), and the
   pipeline checks "02. Manifest Validation", "05. Manifest Policy Validation" and "06. Catalog Content
   Verification" on PR #495165 passed, so the pipeline accepts manifest schema 1.9.0.
3. **winget PR #495165.** Checks 01 to 07 passed. "08. Installation Validation" failed on 2026-12-02 (1h 39m;
   its progress log ended `Status: Completed`, then `Error: Failed`). A winget-pkgs moderator (`stephengillie`,
   2026-12-02 20:29Z) wrote: "ERROR: Another scan already in progress, cannot start scan ... Defender race
   condition detected." The PR then carried the labels `Validation-Completed` and `New-Package` and waited for a
   moderator to approve (merge state `BLOCKED`). An earlier bot comment (17:09Z) said the bot was blocked from
   installing one of the installers and that the Installers Scan failed; check 07 shows success in the final
   check list. Not merged at the time of this entry; `winget install` of the published package has not been run.
4. **Defender scan (owner, Windows).** `babelgate-1.6.0-win-x64.zip` downloaded from the release: SHA-256
   `9BAB3F1564C73EC17818DB931540A176AB4DE5C0BBAF58CDE5F797F8F9395736` equals the manifest's `InstallerSha256`.
   Defender (service, antivirus and real-time protection enabled; signatures updated 2026-12-03 23:46) scanned the
   zip and the extracted `babelgate.exe` with `Start-MpScan -ScanType CustomScan`: `Get-MpThreatDetection` showed
   0 detections since the scan started. This is the owner's machine and signatures, not the validation machine's.
5. **`install.ps1` cosign path on Windows (owner).** `install.ps1 -Version 1.6.0 -Dir <tmp>` with cosign 3.1.6
   (winget package `Sigstore.Cosign`) on `PATH`: `Verified OK` twice (the `SHA256SUMS` bundle and the
   `babelgate-1.6.0-win-x64.zip` bundle), `signature verified by cosign (release.yml, keyless)`, `installed
   babelgate 1.6.0`, and the installed `babelgate.exe --version` printed `babelgate 1.6.0`. **Gap found:** winget
   installs cosign as `cosign-windows-amd64.exe` (link in `%LOCALAPPDATA%\Microsoft\WinGet\Links`, no `cosign`
   alias), so `Get-Command cosign` finds nothing and the installer skips verification with the "cosign not found"
   note. The owner copied the file to `cosign.exe` on `PATH` for this run. Fixed by plan Task 21 (merged).
6. **Homebrew on Linux (owner, `homebrew/brew` Docker image).** Tap commit `e088a99` (formula 1.6.0). The commands
   ran as one `&&` chain, so the `brew audit --strict --new` step exited 0 (its own output was not captured in the
   paste); `brew install` and `brew test` then passed (`babelgate 1.6.0`). macOS not tested. Homebrew added about
   1 GB of dependencies (`glibc`, `gcc`, `binutils`, `linux-headers@6.8` and others) for the 133 MB binary; the
   formula declares no `depends_on`, so Homebrew added them. Not investigated further.
7. **`brew trust`.** The first Docker run stopped with `Refusing to load formula dorrabbkhan/babelgate/babelgate
   from untrusted tap dorrabbkhan/babelgate. Run brew trust ...`. The run only continued after `brew trust
   dorrabbkhan/babelgate`. Not yet checked whether a plain `brew install dorrabbkhan/babelgate/babelgate` is
   refused on a current Homebrew outside that image; if it is, README and site install lines need a `brew trust`
   step (not planned until verified).
8. **Not done yet:** `babelgate presets` on a Windows console from a build of `main` (1.6.0 still prints the em
   dash); macOS Homebrew install; `winget install` of the published package; landing page content check; launch
   post.

Files: docs/decisions.md

## v1.6 launch prep: demo GIFs re-recorded, launch post filled (2026-12-07)

- **Demo GIFs re-recorded by the conductor** (left open by Task 15):
  `scripts/demo/record-demo.sh` and `scripts/demo/record-codex-demo.sh`
  on a binary built from `main` (97ed377), `--provider gemini-free`.
  Both runs ended with the edit-task fixture fixed (`a + b`) and
  `pass 1` / `fail 0` on screen. No key value appears; the frames show
  only the local proxy token `babelgate`. The Codex GIF shows the
  printed `model_catalog_json` path under the recording user's home.
- **`docs/launch/v1.6-launch.md`:** the "Proven, not promised" section
  is filled from the Task 17 and Task 18 entries only (edit-task proof
  per suggested model, gate F setup times, live suite 139/139, client
  replay 2026-11-30, tamper check). The HN title is shortened to 56
  characters (HN's limit is 80) with submit instructions. Repository
  paths in the post copy are now full GitHub URLs (bare URLs in the HN
  variant, which does not render Markdown). The internal competitor
  section is unchanged.

Files: docs/assets/demo.gif, docs/assets/demo-codex.gif, docs/launch/v1.6-launch.md, docs/decisions.md

## v1.6 Task 23 - CHANGELOG, roadmap, 1.6.1 (2026-12-07) · OWNER GATE

- **Version `1.6.1`** set with `npm version 1.6.1 --no-git-tag-version`:
  `package.json` and the two root `"version"` entries of
  `package-lock.json` only; no dependency or lockfile package entry moved.
  The direct runtime dependency count is unchanged at 11.
- **CHANGELOG `## [1.6.1] - 2026-12-07`** records the user-facing fixes
  from `v1.6.0..main` named by the task: ASCII `babelgate presets` rows
  for Windows consoles, the `install.ps1` fallback to winget's
  `cosign-windows-amd64.exe`, and the Homebrew/winget packaging template
  shapes accepted by the tap and `microsoft/winget-pkgs`. Compare links:
  `[Unreleased]` → `v1.6.1...HEAD`, `[1.6.1]` → `v1.6.0...v1.6.1`.
- **Roadmap** keeps "v1.6 released" and adds "(1.6.1 patch)" after it;
  nothing else in the roadmap changed.
- **Files outside the Files block:** none — every changed file is named
  in the task's Files block. This release chore changed no product code,
  test, script, workflow or template.
- **Owner steps after merge** (plan Step 4, gate G repeat at publish; not
  done here): tag `v1.6.1`; let the release workflow build and attach the
  binaries; verify `SHA256SUMS` and one `cosign verify-blob`; verify
  `install.sh --version 1.6.1` installs a binary printing `babelgate
  1.6.1`; on Windows, verify `install.ps1 -Version 1.6.1` and ASCII
  `babelgate presets` rows; render the tap formula with
  `scripts/packaging/render.ts --version 1.6.1` and push it to the tap;
  publish npm and GHCR as in v1.5 gate D; submit winget 1.6.1 as a
  new-version PR after `microsoft/winget-pkgs` PR #495165 merges. The
  conductor records those results in this file afterwards.

## v1.6 Task 23 — gate G repeat results for 1.6.1 (2026-12-11/14)

Lines marked "conductor re-check" were read by the conductor from public
data on 2026-12-14; the rest are the owner's terminal output as reported.

- **Release run `48773206064`** (tag `v1.6.1`): attempt 1 failed in
  `docker` ("Sign the pushed image") and `release-files` with `Post
  "https://rekor.sigstore.dev/api/v1/log/entries": giving up after 2
  attempt(s): status 500: {"code":500,"message":"unexpected result from
  transparency log"}` — a Sigstore Rekor outage, not a babelgate fault.
  `docker` passed on attempt 2; `release-files` failed again on attempts
  2 and 3 (one archive signed, the next got the same 500) and passed on a
  later re-run. **Conductor re-check:** attempt 6, `completed success`.
  Nothing was signed outside `release.yml`, and the tag was not moved.
- **GitHub release (conductor re-check):** `v1.6.1` is the latest
  release, published 2026-12-12T19:15:42Z, 13 assets.
- **npm (conductor re-check):** `babelgate@1.6.1`, dist-tag `latest`,
  integrity
  `sha512-L19NM+bDPIBXhU4qxl6C2jzFt4e8+yA5lhJ3fmM+2oqwBwf8yPM5mRoiTricDL1Y8V7i8Tyq5sjn6JS9DxDKXw==`.
- **Checksums, cosign, GHCR, `install.sh`, `npm audit signatures`
  (owner):** reported as passing ("all steps are ok"); the individual
  outputs were not pasted, so no figures are recorded here.
- **Windows (owner):** `install.ps1 -Version 1.6.1` installed a binary
  printing `babelgate 1.6.1`; `babelgate presets` printed every row with
  the ASCII ` - ` separator (Task 20 fix confirmed on a real console).
  `Get-Command babelgate` reports the binary's file version as
  `24.22.3.0` (Node's): the SEA binary keeps Node's Windows version
  resource. Follow-up, not planned yet.
- **Homebrew (owner, `homebrew/brew` Docker image):** tap commit
  `07d2f6b` ("babelgate 1.6.1", conductor re-check). Install and `brew
  test` printed `babelgate 1.6.1`; `brew audit --strict` exited 0 with no
  findings (after `brew trust`). Trust behaviour and the 12 undeclared
  Linux dependencies: see the next entry.
- **winget (owner):** the manifests rendered by `scripts/packaging/render.ts
  --version 1.6.1` from the release `SHA256SUMS` passed `winget validate
  --manifest`; `winget install --manifest` verified the installer hash,
  installed, and the `WinGet\Links\babelgate.exe` printed `babelgate
  1.6.1` with ASCII `presets` rows. Submitted as
  `microsoft/winget-pkgs` PR #506192 ("New package: dorrabbkhan.babelgate
  version 1.6.1", commit authored with the GitHub no-reply address);
  PR #495165 (1.6.0) closed as superseded, so the plan's "after #495165
  merges" order was not followed (owner, 2026-12-14). Not merged yet;
  waiting for a moderator.
- **Windows PowerShell and npm (owner):** with the default execution
  policy, npm's `babelgate.ps1` and `npm.ps1` shims are blocked
  ("running scripts is disabled on this system"); `npm.cmd` works. The
  README npm row now says so.

## Homebrew install line gains `brew trust` (2026-12-14)

- **Evidence (owner, `homebrew/brew` Docker image, formula 1.6.1):** a
  terminal run (`docker run -it`) asked once during `brew tap`, "Do you
  want to proceed with the trust change? [y/n]", then installed. A run
  without a terminal stopped with `Error: Refusing to load formula
  dorrabbkhan/babelgate/babelgate from untrusted tap
  dorrabbkhan/babelgate.` `brew trust dorrabbkhan/babelgate` ran without
  a prompt (`Trusted tap: dorrabbkhan/babelgate`).
- **Change:** the Homebrew install line in `README.md`, `site/index.html`
  (hero and macOS tab) and the launch post copy is now `brew trust
  dorrabbkhan/babelgate && brew install dorrabbkhan/babelgate/babelgate`,
  which works with and without a terminal. `site/style.css`: the hero
  typing animation runs to 80ch in 80 steps (was 44, the old line's
  length); on a 390 px viewport the box clips the line, as it already did
  for the Linux `curl` tab, and Copy copies the full command.
- **Open:** in the same image Homebrew added 12 dependencies the formula
  does not declare (`gcc` 463 MB, `binutils` 135 MB, `glibc` and
  others). Not yet checked on a regular Linux host or on macOS.

Files: README.md, site/index.html, site/style.css, docs/launch/v1.6-launch.md, docs/decisions.md

## v1.6 Task 24 — Codex 0.177 recorder terminal-stream fix (spec §3.1, §4 gate E) · OWNER REVIEW · D6 fixture pending

- **Diagnosis from primary sources — not a config-route or product wire change.**
  The scratch provider keys are still Codex's documented config shape at
  `rust-v0.177.4`: `base_url` (`codex-rs/model-provider-info/src/lib.rs:158`),
  `env_key` (`:177`), `wire_api` (`:203`) and `requires_openai_auth` (`:233`):
  https://github.com/openai/codex/blob/rust-v0.177.4/codex-rs/model-provider-info/src/lib.rs#L158-L233
  The conductor's Step 1 run A recorded 12 `POST /v1/responses` from codex-cli
  0.177.4 through `record-codex.sh` directly, so the scratch `config.toml` still
  routes Codex through the recorder. In run B the same requests reached
  babelgate through the recorder, but no JSONL line was written. No `src/`
  change was made.
- **Zero-line mechanism.** Codex does not use HTTP EOF as the Responses stream
  terminator. At `rust-v0.177.4`, `process_sse_with_treatment` says
  `let is_completed = matches!(event, ResponseEvent::Completed { .. });` and then
  `if is_completed { return; }`:
  https://github.com/openai/codex/blob/rust-v0.177.4/codex-rs/codex-api/src/sse/responses.rs#L697-L703
  Its regression test `emits_completed_without_stream_end` deliberately uses
  `stream::iter(vec![Ok(Bytes::from(sse1))]).chain(stream::pending())`:
  https://github.com/openai/codex/blob/rust-v0.177.4/codex-rs/codex-api/src/sse/responses.rs#L1062-L1071
  The committing change is explicit: "The issue is that SSE connections
  sometimes remain open after the completion event esp. for windows. We should
  emit the completion event and return immediately."
  (openai/codex commit `02f67ba`, PR #9170):
  https://github.com/openai/codex/commit/02f67bace8f7dc3e264b27b4c884b0c187cb166f
  This terminal-at-`response.completed` behaviour is not being claimed as a
  brand-new 0.177 feature: the same `if is_completed { return; }`
  (https://github.com/openai/codex/blob/rust-v0.171.0/codex-rs/codex-api/src/sse/responses.rs#L696-L702)
  and `emits_completed_without_stream_end` regression test already exist at
  `rust-v0.171.0`
  (https://github.com/openai/codex/blob/rust-v0.171.0/codex-rs/codex-api/src/sse/responses.rs#L1075-L1084).
  What matters is that it is Codex's documented in-source stream contract, so a
  recorder may not treat HTTP EOF as guaranteed after the terminal event.
  `record-shapes.ts` instead wrote an SSE line only when the *upstream* response
  emitted `end`/`close`. A local Node reproduction of the relay showed that when
  the downstream client closes first, neither `end` nor `close` is guaranteed to
  fire on the paused upstream response even after the upstream server finishes
  the body. The file therefore stayed empty even though every request proxied
  successfully. That is the recorder-transport bug exposed in the 0.177.4 relay
  run, not evidence that babelgate needs a product change.
- **What changed between the named Codex tags.** The tag diff does not remove or
  rename the scratch config keys or move HTTP Responses traffic off
  `POST /v1/responses`. It does add response-slimming defaults: PR #62863 says
  "Set `x-codex-exclude: tools` in the shared Responses API request headers"
  (https://github.com/openai/codex/pull/62863), PR #63219 says it adds
  "`usage.attribution` to the `x-codex-exclude` header"
  (https://github.com/openai/codex/pull/63219), and the 0.177.4 source defaults
  `x-codex-exclude-stream-fields` to
  `delta.sequence_number,reasoning.added.encrypted_content`
  (https://github.com/openai/codex/blob/rust-v0.177.4/codex-rs/core/src/client.rs#L3091-L3103).
  Those are request-shape additions the re-recorded fixture may show; they are
  not the zero-line mechanism and no patch was made around an unfound transport.
- **Fix and seeded test.** `scripts/gates/record-shapes.ts` now also flushes an
  SSE shape line when the downstream client closes (the existing `wrote` guard
  still makes upstream `end`/`close` and downstream close idempotent).
  `scripts/gates/record-codex.test.ts` reproduces the mechanism offline: a fake
  Codex reads the generated scratch config, posts through the recorder, drops
  the connection at `response.completed`, and the local upstream ends its HTTP
  body only afterwards. Before the fix it failed with `RECORD FAIL: no requests
  recorded`; after the fix it passes and asserts the recorded
  `response.completed` event.
- **Pin.** `CODEX_VERSION` moves to 0.177.4 in both gate scripts, and the Codex
  recipe's tested/recorded lines move with it (the same provenance pattern as
  Task 2). The `--catalog` source citation was re-checked at
  `rust-v0.177.4`: `model_catalog_json` is
  `codex-rs/config/src/config_toml.rs:423`.
- **Fixture status.** No file under `tests/fixtures/` is changed in this
  commit. Plan Step 4 (the real `record-codex.sh` re-recording and the
  `shape-diff.ts` output in the PR body) is the conductor's network step on
  this PR branch; the D6 replacement fixture is committed only after the owner
  approves the shape diff there, and any added keys or event types are a STOP.
  A preliminary offline diff of the conductor's Step 1 run-A direct recording
  (not the Step 4 through-babelgate recording) already reports three added
  tool names — `goals`, `list_agent_models` and `message_user` — against the
  old fixture, so the owner must judge those client-tool additions against the
  official Step 4 diff rather than this entry treating them as approved.
- **Files outside the Files block:** none — every changed file is named in the
  task's Files block, with `scripts/gates/record-codex.test.ts` created under
  its explicit "their tests beside them" permission.

Files: scripts/gates/record-codex.sh, scripts/gates/record-shapes.ts, scripts/gates/record-codex.test.ts, scripts/gates/codex-edit.sh, docs/recipes/codex.md, docs/decisions.md
