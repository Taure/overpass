-module(overpass_replay).
-moduledoc """
Replay-mode shims for the Copernicus APIs. When `OVERPASS_REPLAY=1`,
the STAC and openEO modules dispatch here instead of making network
calls. Fixtures live under `priv/fixtures/default/` until real captures
land in `priv/fixtures/forest_vasterbotten/` (or wherever the demo AOI
points).

For openEO, statuses are produced by a small ETS-backed counter so a
single replay-mode job visibly cycles `queued → running → finished`
rather than jumping straight to done — that keeps the demo terminal
showing the gen_statem doing its work.
""".

-export([
    stac_search/1,
    openeo_create_job/1,
    openeo_start_job/1,
    openeo_job_status/1,
    reset/0
]).

-define(POLL_TABLE, overpass_replay_polls).

stac_search(_Query) ->
    case read_fixture("stac.json") of
        {ok, Body} ->
            try json:decode(Body) of
                #{<<"features">> := Features} when is_list(Features) ->
                    {ok, Features};
                Other ->
                    {error, {bad_stac_fixture, Other}}
            catch
                _:R -> {error, {stac_fixture_decode, R}}
            end;
        Err ->
            Err
    end.

openeo_create_job(_ProcessGraph) ->
    {ok, <<"REPLAY_JOB_001">>}.

openeo_start_job(_OpeneoJobId) ->
    ok.

openeo_job_status(OpeneoJobId) ->
    Tab = ensure_table(),
    N = ets:update_counter(Tab, OpeneoJobId, 1, {OpeneoJobId, 0}),
    case N of
        1 -> {ok, queued};
        2 -> {ok, running};
        _ -> {ok, finished}
    end.

-spec reset() -> ok.
reset() ->
    case ets:info(?POLL_TABLE) of
        undefined ->
            ok;
        _ ->
            ets:delete_all_objects(?POLL_TABLE),
            ok
    end.

ensure_table() ->
    case ets:info(?POLL_TABLE) of
        undefined ->
            ets:new(?POLL_TABLE, [public, named_table, set]);
        _ ->
            ?POLL_TABLE
    end.

read_fixture(Filename) ->
    Path = filename:join([code:priv_dir(overpass), "fixtures", "default", Filename]),
    case file:read_file(Path) of
        {ok, Body} -> {ok, Body};
        {error, Reason} -> {error, {fixture_missing, Path, Reason}}
    end.
