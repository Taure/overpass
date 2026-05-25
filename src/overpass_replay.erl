-module(overpass_replay).
-moduledoc """
Replay-mode shims. When `OVERPASS_REPLAY=1`:

- The STAC + openEO HTTP modules dispatch here for canned responses
  out of `priv/fixtures/`.
- `start_stub_script/0` boots a `gakudan_llm_stub_script` server pre-
  loaded with a deterministic conversation that walks the four agents
  through one successful tasking run. The script keeps the talk demo
  HTTP-free and LLM-cost-free.
""".

-export([
    stac_search/1,
    openeo_create_job/1,
    openeo_start_job/1,
    openeo_job_status/1,
    reset/0,
    start_stub_script/0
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

-spec start_stub_script() -> {ok, pid()}.
start_stub_script() ->
    gakudan_llm_stub_script:start_link([
        %% catalog_agent turn: tool call + handoff text
        {tool_use, ~"stac_search", #{
            ~"bbox" => [18.0, 64.0, 19.0, 65.0],
            ~"datetime" => ~"2024-06-01T00:00:00Z/2024-09-01T00:00:00Z"
        }},
        {text,
            ~"Found 2 Sentinel-2 L2A scenes covering the AOI. @triage_agent, please filter these scenes."},
        %% triage_agent turn: text + handoff
        {text,
            ~"""
            Both scenes pass the cloud filter (5.2% and 12.7% < 30%) and cover the AOI.
            Selected dates: 2024-06-15 (t1) and 2024-07-22 (t2).
            @processing_agent, please run NDVI difference on these two dates.
            """},
        %% processing_agent turn: tool call + handoff
        {tool_use, ~"openeo_run", #{
            ~"bbox" => [18.0, 64.0, 19.0, 65.0],
            ~"t1_start" => ~"2024-06-12",
            ~"t1_end" => ~"2024-06-18",
            ~"t2_start" => ~"2024-07-19",
            ~"t2_end" => ~"2024-07-25"
        }},
        {text,
            ~"openEO job REPLAY_JOB_001 finished. @analysis_agent, please interpret this result."},
        %% analysis_agent turn: verdict, no handoff
        {text,
            ~"""
            NDVI dropped by approximately 0.42 over an estimated 4.3% of the AOI
            between 2024-06-15 and 2024-07-22. This is consistent with a clear-cut
            event well above the user's change threshold.

            VERDICT: change
            """}
    ]).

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
