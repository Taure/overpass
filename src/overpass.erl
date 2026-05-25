-module(overpass).
-moduledoc """
Public API for the overpass earth-observation pipeline.

A job is one tasking spec running as a multi-agent collaboration on
[gakudan](https://github.com/Taure/gakudan). `start_job/1` mints a
`job_id`, starts a gakudan run with the four overpass agents, hands the
run-supervisor pid to `escalation_manager`, and sends the spec as the
initial user message. When the run completes (or its supervisor exits
unexpectedly) the escalation manager sees a `'DOWN'` and records it.
""".

-export([start_job/1, stop_job/1, list_jobs/0, lookup_job/1, await/2]).

-export_type([job_id/0, tasking_spec/0]).

-type job_id() :: pos_integer().
-type tasking_spec() :: map().

-define(DEFAULT_MAX_TURNS, 12).

-spec start_job(tasking_spec()) -> {ok, job_id()} | {error, term()}.
start_job(Spec) when is_map(Spec) ->
    {ok, JobId} = tasking_registry:register(Spec),
    case start_run(JobId, Spec) of
        {ok, RunSupPid, RunId} ->
            ok = tasking_registry:attach_run(JobId, RunSupPid, RunId),
            ok = escalation_manager:monitor_job(JobId, RunSupPid),
            ok = gakudan:send(RunId, spec_to_user_message(Spec)),
            {ok, JobId};
        {error, _} = Err ->
            tasking_registry:unregister(JobId),
            Err
    end.

-spec stop_job(job_id()) -> ok | {error, not_found}.
stop_job(JobId) ->
    case tasking_registry:lookup(JobId) of
        {ok, #{run_id := RunId}} ->
            _ = gakudan:stop(RunId),
            tasking_registry:unregister(JobId);
        _ ->
            {error, not_found}
    end.

-spec list_jobs() -> [job_id()].
list_jobs() ->
    tasking_registry:list().

-spec lookup_job(job_id()) -> {ok, map()} | error.
lookup_job(JobId) ->
    tasking_registry:lookup(JobId).

-spec await(job_id(), timeout()) -> {ok, [map()]} | {error, term()}.
await(JobId, Timeout) ->
    case tasking_registry:lookup(JobId) of
        {ok, #{run_id := RunId}} -> gakudan:await(RunId, Timeout);
        _ -> {error, not_found}
    end.

start_run(_JobId, Spec) ->
    LLM = llm_spec(),
    gakudan:start_run(#{
        agents => [
            overpass_catalog_agent,
            overpass_triage_agent,
            overpass_processing_agent,
            overpass_analysis_agent
        ],
        router =>
            {gakudan_router_handoff, #{start => catalog_agent}},
        llm => LLM,
        max_turns => maps:get(max_turns, Spec, ?DEFAULT_MAX_TURNS)
    }).

llm_spec() ->
    case overpass_config:replay_mode() of
        true ->
            {ok, ScriptPid} = overpass_replay:start_stub_script(),
            {gakudan_llm_stub, #{script_owner => ScriptPid}};
        false ->
            {gakudan_llm_anthropic, #{}}
    end.

spec_to_user_message(Spec) ->
    iolist_to_binary(json:encode(Spec)).
