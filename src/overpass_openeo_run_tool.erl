-module(overpass_openeo_run_tool).
-moduledoc """
gakudan tool: submits an openEO NDVI-difference job for two date
windows over an AOI, polls until the job is `finished` or `error`, and
returns the openEO job id (so a downstream step can fetch results
later).

Routes through `overpass_replay` when replay mode is on, in which case
the polling cycle completes in milliseconds via the replay counter.
""".

-behaviour(gakudan_tool).

-include_lib("kernel/include/logger.hrl").

-export([spec/0, run/1]).

-define(POLL_INTERVAL_MS, 5_000).
-define(REPLAY_POLL_INTERVAL_MS, 50).
-define(MAX_POLLS, 240).

spec() ->
    #{
        name => ~"openeo_run",
        description =>
            ~"Submit and poll an openEO NDVI-difference batch job for two date windows over an AOI bbox. Blocks until the job reaches a terminal state. Returns the openEO job id.",
        input_schema => #{
            type => ~"object",
            properties => #{
                bbox => #{
                    type => ~"array",
                    items => #{type => ~"number"},
                    minItems => 4,
                    maxItems => 4
                },
                t1_start => #{type => ~"string"},
                t1_end => #{type => ~"string"},
                t2_start => #{type => ~"string"},
                t2_end => #{type => ~"string"}
            },
            required => [~"bbox", ~"t1_start", ~"t1_end", ~"t2_start", ~"t2_end"]
        }
    }.

run(
    #{
        ~"bbox" := Bbox,
        ~"t1_start" := T1S,
        ~"t1_end" := T1E,
        ~"t2_start" := T2S,
        ~"t2_end" := T2E
    } = _Input
) ->
    Graph = overpass_openeo:ndvi_diff_graph(Bbox, {T1S, T1E}, {T2S, T2E}),
    case overpass_openeo:create_job(Graph) of
        {ok, OpeneoJobId} ->
            case overpass_openeo:start_job(OpeneoJobId) of
                ok ->
                    poll_to_terminal(OpeneoJobId, 0);
                {error, Reason} ->
                    {error, format_error({start_failed, Reason})}
            end;
        {error, Reason} ->
            {error, format_error({create_failed, Reason})}
    end;
run(_) ->
    {error, invalid_input}.

poll_to_terminal(_OpeneoJobId, N) when N >= ?MAX_POLLS ->
    {error, ~"openeo_poll_timeout"};
poll_to_terminal(OpeneoJobId, N) ->
    case overpass_openeo:job_status(OpeneoJobId) of
        {ok, finished} ->
            {ok,
                iolist_to_binary(
                    json:encode(#{
                        <<"openeo_job_id">> => OpeneoJobId,
                        <<"status">> => <<"finished">>,
                        <<"polls">> => N + 1
                    })
                )};
        {ok, S} when S =:= error; S =:= canceled ->
            {error,
                iolist_to_binary([
                    <<"openeo_job_">>, atom_to_binary(S), <<": ">>, OpeneoJobId
                ])};
        {ok, S} ->
            timer:sleep(poll_interval()),
            ?LOG_NOTICE(#{
                event => openeo_poll,
                openeo_job => OpeneoJobId,
                status => S,
                poll => N + 1
            }),
            poll_to_terminal(OpeneoJobId, N + 1);
        {error, Reason} ->
            ?LOG_WARNING(#{
                event => openeo_poll_error,
                reason => Reason,
                openeo_job => OpeneoJobId
            }),
            timer:sleep(poll_interval()),
            poll_to_terminal(OpeneoJobId, N + 1)
    end.

poll_interval() ->
    case overpass_config:replay_mode() of
        true -> ?REPLAY_POLL_INTERVAL_MS;
        false -> ?POLL_INTERVAL_MS
    end.

format_error(R) when is_binary(R) -> R;
format_error(R) -> iolist_to_binary(io_lib:format("~p", [R])).
