-module(overpass_openeo).
-moduledoc """
openEO client against the Copernicus Data Space Ecosystem at
`https://openeo.dataspace.copernicus.eu/openeo/1.2`. Three operations
matter for the demo: `create_job/1` (submit a process graph),
`start_job/1` (begin processing a created job), and `job_status/1`
(poll the status). Bearer-auth via `overpass_copernicus_auth`.

`ndvi_diff_graph/3` builds a plausible NDVI-difference process graph
for an AOI bbox and two time windows. The graph shape will iterate
against real openEO validation; the API surface here is stable.
""".

-include_lib("kernel/include/logger.hrl").

-export([create_job/1, start_job/1, job_status/1, ndvi_diff_graph/3]).

-type process_graph() :: map().
-type openeo_job_id() :: binary().
-type status() ::
    created | queued | running | finished | error | canceled | unknown.

-define(HTTP_TIMEOUT_MS, 30_000).

-spec create_job(process_graph()) -> {ok, openeo_job_id()} | {error, term()}.
create_job(ProcessGraph) ->
    case overpass_config:replay_mode() of
        true -> overpass_replay:openeo_create_job(ProcessGraph);
        false -> do_create_job(ProcessGraph)
    end.

-spec start_job(openeo_job_id()) -> ok | {error, term()}.
start_job(JobId) ->
    case overpass_config:replay_mode() of
        true -> overpass_replay:openeo_start_job(JobId);
        false -> do_start_job(JobId)
    end.

-spec job_status(openeo_job_id()) -> {ok, status()} | {error, term()}.
job_status(JobId) ->
    case overpass_config:replay_mode() of
        true -> overpass_replay:openeo_job_status(JobId);
        false -> do_job_status(JobId)
    end.

-spec ndvi_diff_graph(
    [number()],
    {binary(), binary()},
    {binary(), binary()}
) -> process_graph().
ndvi_diff_graph([W, S, E, N], {T1Start, T1End}, {T2Start, T2End}) ->
    Extent = #{
        <<"west">> => W,
        <<"south">> => S,
        <<"east">> => E,
        <<"north">> => N
    },
    #{
        <<"process_graph">> => #{
            <<"load_t1">> => load(Extent, [T1Start, T1End]),
            <<"ndvi_t1">> => ndvi(<<"load_t1">>),
            <<"load_t2">> => load(Extent, [T2Start, T2End]),
            <<"ndvi_t2">> => ndvi(<<"load_t2">>),
            <<"diff">> => #{
                <<"process_id">> => <<"subtract">>,
                <<"arguments">> => #{
                    <<"x">> => #{<<"from_node">> => <<"ndvi_t2">>},
                    <<"y">> => #{<<"from_node">> => <<"ndvi_t1">>}
                }
            },
            <<"save">> => #{
                <<"process_id">> => <<"save_result">>,
                <<"arguments">> => #{
                    <<"data">> => #{<<"from_node">> => <<"diff">>},
                    <<"format">> => <<"GTiff">>
                },
                <<"result">> => true
            }
        }
    }.

load(Extent, TemporalExtent) ->
    #{
        <<"process_id">> => <<"load_collection">>,
        <<"arguments">> => #{
            <<"id">> => <<"SENTINEL2_L2A">>,
            <<"spatial_extent">> => Extent,
            <<"temporal_extent">> => TemporalExtent,
            <<"bands">> => [<<"B04">>, <<"B08">>]
        }
    }.

ndvi(FromNode) ->
    #{
        <<"process_id">> => <<"ndvi">>,
        <<"arguments">> => #{
            <<"data">> => #{<<"from_node">> => FromNode},
            <<"nir">> => <<"B08">>,
            <<"red">> => <<"B04">>
        }
    }.

do_create_job(ProcessGraph) ->
    with_token(fun(Token) ->
        Url = url("/jobs"),
        Body = iolist_to_binary(
            json:encode(#{
                <<"process">> => ProcessGraph,
                <<"title">> => <<"overpass NDVI diff">>
            })
        ),
        Req = {Url, bearer(Token), "application/json", Body},
        case httpc:request(post, Req, http_opts(), request_opts()) of
            {ok, {{_, 201, _}, Headers, _}} ->
                case openeo_job_id_from_headers(Headers) of
                    {ok, JobId} -> {ok, JobId};
                    error -> {error, missing_openeo_identifier}
                end;
            {ok, {{_, Status, _}, _, RespBody}} ->
                {error, {http_status, Status, RespBody}};
            {error, R} ->
                {error, {http_error, R}}
        end
    end).

do_start_job(JobId) ->
    with_token(fun(Token) ->
        Url = url("/jobs/" ++ binary_to_list(JobId) ++ "/results"),
        Req = {Url, bearer(Token), "application/json", <<>>},
        case httpc:request(post, Req, http_opts(), request_opts()) of
            {ok, {{_, S, _}, _, _}} when S =:= 200; S =:= 202; S =:= 204 -> ok;
            {ok, {{_, S, _}, _, B}} -> {error, {http_status, S, B}};
            {error, R} -> {error, {http_error, R}}
        end
    end).

do_job_status(JobId) ->
    with_token(fun(Token) ->
        Url = url("/jobs/" ++ binary_to_list(JobId)),
        Req = {Url, bearer(Token)},
        case httpc:request(get, Req, http_opts(), request_opts()) of
            {ok, {{_, 200, _}, _, Body}} ->
                parse_status(Body);
            {ok, {{_, S, _}, _, B}} ->
                {error, {http_status, S, B}};
            {error, R} ->
                {error, {http_error, R}}
        end
    end).

with_token(Fun) ->
    case overpass_copernicus_auth:get_token() of
        {ok, Token} -> Fun(Token);
        Err -> Err
    end.

bearer(Token) ->
    [{"authorization", "Bearer " ++ binary_to_list(Token)}].

url(Suffix) ->
    binary_to_list(overpass_config:copernicus_openeo_url()) ++ Suffix.

http_opts() ->
    [{timeout, ?HTTP_TIMEOUT_MS}, {connect_timeout, 5_000}].

request_opts() ->
    [{body_format, binary}].

openeo_job_id_from_headers(Headers) ->
    case lists:keyfind("openeo-identifier", 1, [{string:lowercase(K), V} || {K, V} <- Headers]) of
        {_, Id} -> {ok, list_to_binary(Id)};
        false -> error
    end.

parse_status(Body) ->
    try json:decode(Body) of
        #{<<"status">> := S} when is_binary(S) -> {ok, binary_to_atom(S)};
        Other -> {error, {bad_response, Other}}
    catch
        _:R -> {error, {decode, R}}
    end.
