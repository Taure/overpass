# Overpass

> An Erlang/OTP service that takes a natural-language earth-observation tasking
> request, runs it as a supervised pipeline against the free Copernicus APIs,
> and escalates results to a human.

**Name.** *Overpass* is the satellite-operations term for a pass of a satellite
over a ground point, and an ordinary English word. The `scheduler` literally
fires the next job cycle on the next overpass. (Aware of the name clash with
the OSM Overpass query language; in the EO context the meaning is unambiguous.)

**Why it exists.** Built as the demo for a talk whose thesis is: *agent
orchestration is a fault-tolerance problem, and BEAM solved fault-tolerance
decades ago, so the orchestration layer the Python ecosystem keeps reinventing
is mostly just a supervision tree.*

---

## Demo scenario

A user submits, in plain language:

> "Monitor clear-cut logging in this forest block in Västerbotten; alert me when
> new clear-cuts appear."

Overpass parses that into a typed tasking spec, finds Sentinel-2 scenes over the
area, filters them by cloud cover, runs an NDVI-difference change-detection job
via openEO, evaluates the result against thresholds, and then either notifies
the user, logs a quiet "no change", or flags the result for human review.

The system never *acts*. It recommends and escalates. That is deliberate:
anything touching space operations is decision-critical and stays
human-in-the-loop.

---

## Architecture

```
overpass_sup            top-level supervisor (one_for_one)
├── tasking_registry        gen_server      — holds active tasking specs
├── job_supervisor          simple_one_for_one — spawns one job subtree per job
│   └── overpass_job_sup    one per active job (rest_for_one)
│       ├── catalog_worker      gen_server  — queries Copernicus STAC
│       ├── triage_worker       gen_server  — filters scenes (cloud, coverage)
│       ├── processing_worker   gen_statem  — submits + polls openEO job
│       └── analysis_worker     gen_server  — evaluates result vs thresholds
├── escalation_manager      gen_server      — human-in-the-loop boundary
└── scheduler               gen_server      — fires the next cycle per job
```

### Load-bearing design decisions

These are intentional. Do not "simplify" them away.

- **`overpass_job_sup` uses `rest_for_one`.** The pipeline is ordered: triage
  depends on catalog, processing depends on triage, analysis depends on
  processing. If `catalog_worker` dies, restarting it alone leaves stale
  downstream state; restarting the whole subtree is wasteful. `rest_for_one`
  restarts the crashed worker *and everything after it*, which is exactly the
  dependency shape.

- **Top level and `job_supervisor` use `one_for_one` / `simple_one_for_one`.**
  Jobs are independent. One user's job crashing must never touch another's.

- **`processing_worker` is a `gen_statem`, not a `gen_server`.** An openEO job
  is genuinely stateful: `submitted → polling → done | error`. Retry/backoff
  lives in state transitions, not scattered `if`s.

- **The supervision tree IS the retry policy.** No hand-written backoff loops,
  no dead-letter queue. A transient openEO failure is a worker crash. The
  supervisor restarts it under a bounded restart intensity; exceeding it
  escalates *up* to `job_supervisor`, and that escalation is the signal that a
  human must look. See "Restart intensity" below for concrete values.

- **`escalation_manager` observes job-subtree terminations via `monitor/2`.**
  When `overpass:start_job/1` spawns a new `overpass_job_sup` under
  `job_supervisor`, it returns the child pid; `escalation_manager` calls
  `erlang:monitor(process, JobSupPid)` on that pid and stores
  `{Ref, JobId}` in its state. A `{'DOWN', Ref, process, _, Reason}` message is
  the canonical escalation signal — same mechanism whether the subtree died
  cleanly (`normal` / `shutdown`) or was terminated by `job_supervisor` because
  the inner `overpass_job_sup` exceeded its restart intensity (`shutdown` with
  a reason that carries the supervisor report). Supervisor escalation and human
  escalation become a single mechanism. This is the talk's punchline: the
  error-handling layer was not built, it was inherited from the runtime.

  *Not chosen:* SASL `logger` handlers (too coupled to OTP report shape),
  `gen_event` (extra moving part for no gain), polling
  `supervisor:which_children/1` (defeats the point).

- **`escalation_manager` sits OUTSIDE the job subtree** (sibling of
  `job_supervisor`). It must survive any job crash; it is the thing that
  *reports* the crash.

### Restart intensity (demo-tuned)

Production OTP defaults are too patient for a live talk. Use:

- `overpass_job_sup` (the per-job pipeline): `{rest_for_one, 2, 10}` — two
  restarts in ten seconds before the whole subtree gives up and escalates.
- `job_supervisor` (the parent of all jobs): default `{one_for_one, 1, 5}` is
  fine; a job subtree exceeding its own intensity should look like a single
  termination event up here, not a cascade.
- `overpass_sup` (top level): keep defaults. Top level dying = the app dying;
  no point being aggressive.

Two induced failures inside 10s reliably trips the demo escalation within
seconds of the audience watching.

### How supervision events render for the demo

SASL crash reports are unreadable in a talk. Add a tiny custom `logger`
formatter (or, simpler, just `?LOG_NOTICE` calls in the obvious places) so the
terminal shows lines like:

```
[job:42] catalog_worker DOWN reason=econnrefused
[job:42] rest_for_one restarting: catalog → triage → processing → analysis
[job:42] catalog_worker DOWN reason=econnrefused
[job:42] restart intensity exceeded → escalation_manager flagged for human review
```

Where the lines come from:

- Each worker's `terminate/2` emits a `?LOG_NOTICE` with the job id and reason.
- `overpass_job_sup` logs on each `rest_for_one` restart cycle.
- `escalation_manager`'s `'DOWN'` handler logs the final escalation line.

The legibility of this output is the entire payoff. Spend time on it.

### Where the LLM is allowed

Exactly two places, both at the edges:

1. **Tasking parse** — natural language to typed tasking spec (front door).
2. **Result summarization** (optional) — turning a detection into human-readable
   text inside `escalation_manager`.

The pipeline core (`catalog`, `triage`, `processing`, `analysis`) is fully
deterministic. Do **not** add LLM calls inside workers.

### Deliberately NOT included

These would weaken the talk's thesis. Resist requests (including your own
later instincts) to add them:

- **No gakudan or other orchestration library.** The punchline is "this is
  just OTP." Importing an orchestration framework, even your own, undercuts it.
- **No persistence layer (no kura, no Postgres).** Jobs are in memory.
  Restarting BEAM loses state. That's fine for a demo; surfacing it would only
  invite a tangent.
- **No web UI / dashboard.** The terminal log is the show.
- **No multi-tenancy, auth, RBAC.** Demo-scoped.

---

## Build phases

Build and verify one phase at a time. Do not run ahead.

### Phase 1 — Skeleton

- `rebar3` application `overpass`.
- `overpass_sup` (`one_for_one`) with children: `tasking_registry` (gen_server),
  `job_supervisor` (`simple_one_for_one`, empty), `escalation_manager`
  (gen_server), `scheduler` (gen_server).
- Each worker stubbed with minimal callbacks.
- Wire in `Taure/erlang-ci` from the start.
- Custom `logger` formatter or `?LOG_NOTICE` plumbing landed early (it's
  needed in every phase to read what's happening).
- **Done when:** compiles and starts cleanly via `rebar3 shell`.

### Phase 2 — Job subtree

- `overpass_job_sup` started per job under `job_supervisor`, using
  `{rest_for_one, 2, 10}`.
- Children stubbed: `catalog_worker`, `triage_worker`, `processing_worker`,
  `analysis_worker`.
- `overpass:start_job/1` registers the job in `tasking_registry`, hands the
  new `overpass_job_sup` pid to `escalation_manager`, which monitors it.
- **Done when:** starting two jobs creates two independent subtrees; killing a
  worker in one shows `rest_for_one` restarting from that point down, exceeding
  intensity shows the `'DOWN'` reaching `escalation_manager`, and the other
  job is untouched throughout.

### Phase 3 — Copernicus integration

- `catalog_worker` queries the Copernicus STAC API for Sentinel-2 scenes
  intersecting an AOI within a time window.
- `processing_worker` as a `gen_statem` (`submitted → polling → done | error`)
  submits an openEO NDVI-difference job and polls to completion.
- **Prerequisite:** a Copernicus Data Space Ecosystem account with an OAuth
  client. Read credentials from config/env, never hard-coded.
- **Replay mode (demo insurance, ship in this phase).** Add an
  `OVERPASS_REPLAY=1` environment switch. When set, `catalog_worker` and
  `processing_worker` read responses from `priv/fixtures/<aoi>/...` instead of
  hitting the network. Fixtures are *real captured responses* from a prior
  live run against the same AOI; the parsing/decision code paths are unchanged.
  This exists solely so the talk demo doesn't die if the venue wifi does. Do
  not use replay mode during development unless you need to.
- **Done when:** a real STAC query returns scenes and a real openEO job runs to
  completion against free public data, AND the same flow runs end-to-end with
  `OVERPASS_REPLAY=1` from cached fixtures.

### Phase 4 — Decision layer

- `triage_worker` filters candidate scenes on cloud cover and AOI coverage
  (rule-based, no LLM).
- `analysis_worker` evaluates the processed result against thresholds from the
  tasking spec → `change` / `no_change` / `ambiguous`.
- A front-door module calls the Anthropic API to turn natural language into a
  typed tasking spec. This is the only LLM call so far.
- **Done when:** a plain-language request runs end to end and produces a typed
  verdict, both live and in replay mode.

### Phase 5 — Escalation + the demo punchline

- `escalation_manager` routes verdicts: `change` → notify; `no_change` → log
  and schedule next cycle via `scheduler`; `ambiguous` or a `'DOWN'` from a
  job subtree → flag for human review (just a loud log line; this is a demo).
- A failure-injection hook: `overpass:inject_failure(JobId, catalog)` kills
  the named worker mid-run.
- The terminal demo script (`scripts/demo.sh` or just a runbook):
  1. Start two jobs against different AOIs.
  2. Trigger one openEO run that genuinely completes (real or replay).
  3. Inject a `catalog_worker` failure once: show `rest_for_one` rebuilding.
  4. Inject again within 10s: show intensity exceeded, `'DOWN'` reaching
     `escalation_manager`, escalation logged.
  5. The other job is visibly unaffected throughout.
- **Done when:** the induced-failure demo runs and reads clearly in the
  terminal.

---

## Demo scoping

- One job type only: forest clear-cut change detection.
- One data source only: Sentinel-2 via Copernicus.
- Real APIs end to end during development; **replay mode is for stage
  insurance only**, not a substitute for live testing.
- Skip: multi-tenancy polish, auth, web UI. A terminal log of the supervision
  tree reacting to an induced failure is more persuasive than a dashboard.

## Prerequisites

- Copernicus Data Space Ecosystem account + OAuth client (STAC + openEO APIs).
- Anthropic API key (tasking-parse LLM call).
- Latest stable Erlang/OTP + rebar3.
- `Taure/erlang-ci` wired in from Phase 1 (pinned to exact version, e.g.
  `@v2.1.1`).

---

## First message to start Phase 1

> Build an Erlang/OTP application called `overpass` using rebar3 under
> `~/ai/personal/overpass/`. Phase 1 only: app skeleton and top-level
> supervision tree. `overpass_sup` is a `one_for_one` supervisor with children
> `tasking_registry` (gen_server), `job_supervisor` (`simple_one_for_one`,
> empty for now), `escalation_manager` (gen_server), `scheduler` (gen_server).
> Stub each worker with minimal callbacks; each worker's `terminate/2` should
> emit a `?LOG_NOTICE` with the job id (if any) and reason. Wire in
> `Taure/erlang-ci`. Add a custom `logger` formatter or sensible default so
> the lines from PLAN.md ("Render" section) read cleanly. It should compile
> and start cleanly via `rebar3 shell`. Don't implement job logic or API calls
> yet, just the tree.

Then feed the later phases one at a time.
