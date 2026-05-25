-module(overpass_SUITE).
-moduledoc """
End-to-end test that an overpass job runs as a four-agent gakudan
collaboration: catalog_agent → triage_agent → processing_agent →
analysis_agent. Uses the stub LLM backend so the test is offline and
deterministic; the agents call real tool callbacks which route through
`overpass_replay` for fixture-backed STAC + openEO responses.

Also covers `escalation_manager` seeing a `'DOWN'` on the gakudan run
sup when the run completes.
""".

-include_lib("common_test/include/ct.hrl").
-include_lib("stdlib/include/assert.hrl").

-export([
    all/0,
    init_per_suite/1,
    end_per_suite/1,
    end_per_testcase/2
]).

-export([
    job_runs_through_four_agents/1,
    completion_surfaces_as_escalation_event/1
]).

all() ->
    [
        job_runs_through_four_agents,
        completion_surfaces_as_escalation_event
    ].

init_per_suite(Config) ->
    application:set_env(overpass, replay_mode, true),
    {ok, _} = application:ensure_all_started(overpass),
    Config.

end_per_suite(_Config) ->
    application:stop(overpass),
    application:unset_env(overpass, replay_mode),
    ok.

end_per_testcase(_TC, _Config) ->
    [overpass:stop_job(JobId) || JobId <- overpass:list_jobs()],
    overpass_replay:reset(),
    ok.

job_runs_through_four_agents(_Config) ->
    Spec = #{
        aoi => #{bbox => [18.0, 64.0, 19.0, 65.0]},
        datetime => <<"2024-06-01T00:00:00Z/2024-09-01T00:00:00Z">>
    },
    {ok, JobId} = overpass:start_job(Spec),
    {ok, Entries} = overpass:await(JobId, 10_000),
    AgentRoles = [Role || #{role := {agent, _} = Role} <- Entries],
    Distinct = lists:usort([A || {agent, A} <- AgentRoles]),
    ?assertEqual(
        [analysis_agent, catalog_agent, processing_agent, triage_agent],
        Distinct
    ),
    LastAnalysis = last_text_from_agent(Entries, analysis_agent),
    ?assert(is_binary(LastAnalysis)),
    ?assertNotEqual(nomatch, binary:match(LastAnalysis, <<"VERDICT: change">>)),
    ok.

completion_surfaces_as_escalation_event(_Config) ->
    Spec = #{
        aoi => #{bbox => [18.0, 64.0, 19.0, 65.0]},
        datetime => <<"2024-06-01T00:00:00Z/2024-09-01T00:00:00Z">>
    },
    {ok, JobId} = overpass:start_job(Spec),
    {ok, #{run_sup := RunSupPid}} = tasking_registry:lookup(JobId),
    %% kill the gakudan run subtree mid-flight; escalation_manager's
    %% monitor should surface the unexpected termination as an escalation.
    exit(RunSupPid, kill),
    wait_until_escalated(JobId, 3_000),
    Escalations = escalation_manager:list_escalations(),
    ?assert(lists:any(fun(#{job_id := Id}) -> Id =:= JobId end, Escalations)),
    ok.

last_text_from_agent(Entries, AgentId) ->
    Texts =
        [
            C
         || #{role := {agent, A}, content := C} <- Entries,
            A =:= AgentId,
            is_binary(C)
        ],
    case Texts of
        [] -> undefined;
        _ -> lists:last(Texts)
    end.

wait_until_escalated(_JobId, TimeoutMs) when TimeoutMs =< 0 ->
    ct:fail(escalation_timeout);
wait_until_escalated(JobId, TimeoutMs) ->
    case
        lists:any(
            fun(#{job_id := Id}) -> Id =:= JobId end,
            escalation_manager:list_escalations()
        )
    of
        true ->
            ok;
        false ->
            timer:sleep(50),
            wait_until_escalated(JobId, TimeoutMs - 50)
    end.
