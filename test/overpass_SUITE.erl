-module(overpass_SUITE).
-moduledoc """
Phase 2 acceptance tests: starting two jobs creates two independent
subtrees; crashing a worker shows `rest_for_one` restarting downstream;
exceeding restart intensity surfaces a `'DOWN'` at `escalation_manager`.
""".

-include_lib("common_test/include/ct.hrl").
-include_lib("stdlib/include/assert.hrl").

-export([
    all/0,
    init_per_suite/1,
    end_per_suite/1,
    init_per_testcase/2,
    end_per_testcase/2
]).

-export([
    two_jobs_are_independent/1,
    rest_for_one_restarts_downstream/1,
    intensity_exceeded_escalates/1
]).

-define(PIPELINE, [catalog_worker, triage_worker, processing_worker, analysis_worker]).

all() ->
    [
        two_jobs_are_independent,
        rest_for_one_restarts_downstream,
        intensity_exceeded_escalates
    ].

init_per_suite(Config) ->
    application:set_env(overpass, replay_mode, true),
    application:set_env(overpass, openeo_poll_interval_ms, 50),
    {ok, _} = application:ensure_all_started(overpass),
    Config.

end_per_suite(_Config) ->
    ok = application:stop(overpass),
    application:unset_env(overpass, replay_mode),
    application:unset_env(overpass, openeo_poll_interval_ms),
    ok.

init_per_testcase(_TC, Config) ->
    Config.

end_per_testcase(_TC, _Config) ->
    [overpass:stop_job(JobId) || JobId <- overpass:list_jobs()],
    ok.

two_jobs_are_independent(_Config) ->
    {ok, JobA} = overpass:start_job(#{aoi => <<"forest_a">>}),
    {ok, JobB} = overpass:start_job(#{aoi => <<"forest_b">>}),
    ?assertNotEqual(JobA, JobB),
    {ok, #{sup := SupA}} = tasking_registry:lookup(JobA),
    {ok, #{sup := SupB}} = tasking_registry:lookup(JobB),
    ?assertNotEqual(SupA, SupB),
    SupAMon = erlang:monitor(process, SupA),
    crash_until_sup_dies(SupA, catalog_worker, SupAMon),
    ?assert(is_process_alive(SupB)),
    [?assert(is_process_alive(worker_pid(SupB, W))) || W <- ?PIPELINE],
    ok.

rest_for_one_restarts_downstream(_Config) ->
    {ok, JobId} = overpass:start_job(#{aoi => <<"forest_c">>}),
    {ok, #{sup := SupPid}} = tasking_registry:lookup(JobId),
    Before = [{W, worker_pid(SupPid, W)} || W <- ?PIPELINE],
    OldCatalog = proplists:get_value(catalog_worker, Before),
    crash_and_wait_for_restart(SupPid, catalog_worker, OldCatalog),
    After = [{W, worker_pid(SupPid, W)} || W <- ?PIPELINE],
    [
        ?assertNotEqual(proplists:get_value(W, Before), proplists:get_value(W, After))
     || W <- ?PIPELINE
    ],
    ?assert(is_process_alive(SupPid)),
    ok.

intensity_exceeded_escalates(_Config) ->
    {ok, JobId} = overpass:start_job(#{aoi => <<"forest_d">>}),
    {ok, #{sup := SupPid}} = tasking_registry:lookup(JobId),
    SupMon = erlang:monitor(process, SupPid),
    crash_until_sup_dies(SupPid, catalog_worker, SupMon),
    wait_until_escalated(JobId, 2000),
    Escalations = escalation_manager:list_escalations(),
    ?assert(lists:any(fun(#{job_id := Id}) -> Id =:= JobId end, Escalations)),
    ok.

worker_pid(SupPid, ChildId) ->
    case
        [
            P
         || {Id, P, _, _} <- supervisor:which_children(SupPid),
            Id =:= ChildId,
            is_pid(P)
        ]
    of
        [Pid] -> Pid;
        _ -> undefined
    end.

crash_and_wait_for_restart(SupPid, ChildId, OldPid) ->
    Ref = erlang:monitor(process, OldPid),
    exit(OldPid, kill),
    receive
        {'DOWN', Ref, _, _, _} -> ok
    after 1000 -> ct:fail({worker_did_not_die, ChildId})
    end,
    wait_for_new_pid(SupPid, ChildId, OldPid, 100).

wait_for_new_pid(_SupPid, ChildId, _OldPid, 0) ->
    ct:fail({restart_timeout, ChildId});
wait_for_new_pid(SupPid, ChildId, OldPid, N) ->
    case worker_pid(SupPid, ChildId) of
        NewPid when is_pid(NewPid), NewPid =/= OldPid ->
            NewPid;
        _ ->
            timer:sleep(20),
            wait_for_new_pid(SupPid, ChildId, OldPid, N - 1)
    end.

crash_until_sup_dies(SupPid, ChildId, SupMon) ->
    crash_until_sup_dies(SupPid, ChildId, SupMon, 6).

crash_until_sup_dies(_SupPid, _ChildId, _SupMon, 0) ->
    ct:fail(sup_survived_too_many_crashes);
crash_until_sup_dies(SupPid, ChildId, SupMon, N) ->
    case worker_pid(SupPid, ChildId) of
        undefined ->
            receive
                {'DOWN', SupMon, process, SupPid, _} -> ok
            after 500 ->
                timer:sleep(20),
                crash_until_sup_dies(SupPid, ChildId, SupMon, N - 1)
            end;
        Pid ->
            Ref = erlang:monitor(process, Pid),
            exit(Pid, kill),
            receive
                {'DOWN', Ref, _, _, _} -> ok
            after 500 -> ok
            end,
            receive
                {'DOWN', SupMon, process, SupPid, _} -> ok
            after 100 ->
                crash_until_sup_dies(SupPid, ChildId, SupMon, N - 1)
            end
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
