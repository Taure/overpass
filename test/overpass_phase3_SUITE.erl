-module(overpass_phase3_SUITE).
-moduledoc """
Phase 3 acceptance tests against replay fixtures: a job's catalog_worker
ends up with a non-empty scene list from the STAC fixture, and a job's
processing_worker transitions through the full state machine and reaches
the `done` state.

Live API verification is intentionally NOT here — that runs against real
Copernicus credentials in Task #7's runbook and feeds captured responses
back into `priv/fixtures/`.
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
    replay_catalog_returns_scenes/1,
    replay_processing_reaches_done/1
]).

all() ->
    [
        replay_catalog_returns_scenes,
        replay_processing_reaches_done
    ].

init_per_suite(Config) ->
    application:set_env(overpass, replay_mode, true),
    application:set_env(overpass, openeo_poll_interval_ms, 50),
    application:set_env(overpass, openeo_max_polls, 50),
    {ok, _} = application:ensure_all_started(overpass),
    Config.

end_per_suite(_Config) ->
    application:stop(overpass),
    application:unset_env(overpass, replay_mode),
    application:unset_env(overpass, openeo_poll_interval_ms),
    application:unset_env(overpass, openeo_max_polls),
    ok.

end_per_testcase(_TC, _Config) ->
    [overpass:stop_job(JobId) || JobId <- overpass:list_jobs()],
    overpass_replay:reset(),
    ok.

replay_catalog_returns_scenes(_Config) ->
    Spec = #{
        aoi => #{bbox => [18.0, 64.0, 19.0, 65.0]},
        datetime => <<"2024-06-01T00:00:00Z/2024-09-01T00:00:00Z">>
    },
    {ok, JobId} = overpass:start_job(Spec),
    {ok, Scenes} = wait_for_scenes(JobId, 50),
    ?assert(length(Scenes) >= 1),
    [First | _] = Scenes,
    ?assert(is_map(First)),
    ?assert(maps:is_key(<<"id">>, First)),
    ?assert(maps:is_key(<<"properties">>, First)),
    ok.

replay_processing_reaches_done(_Config) ->
    Spec = #{
        aoi => #{bbox => [18.0, 64.0, 19.0, 65.0]},
        datetime => <<"2024-06-01T00:00:00Z/2024-09-01T00:00:00Z">>
    },
    {ok, JobId} = overpass:start_job(Spec),
    Graph = overpass_openeo:ndvi_diff_graph(
        [18.0, 64.0, 19.0, 65.0],
        {<<"2024-06-01">>, <<"2024-06-30">>},
        {<<"2024-07-01">>, <<"2024-07-31">>}
    ),
    ok = processing_worker:submit(JobId, Graph),
    {ok, done, _} = wait_for_state(JobId, done, 3_000),
    ok.

wait_for_scenes(_JobId, 0) ->
    {error, timeout};
wait_for_scenes(JobId, N) ->
    case catalog_worker:get_scenes(JobId) of
        {ok, Scenes} ->
            {ok, Scenes};
        _ ->
            timer:sleep(20),
            wait_for_scenes(JobId, N - 1)
    end.

wait_for_state(_JobId, Target, Timeout) when Timeout =< 0 ->
    ct:fail({state_timeout, Target});
wait_for_state(JobId, Target, Timeout) ->
    case processing_worker:status(JobId) of
        {ok, Target, _} = R ->
            R;
        {ok, _Other, _} ->
            timer:sleep(50),
            wait_for_state(JobId, Target, Timeout - 50);
        Err ->
            ct:fail({state_check_error, Err})
    end.
