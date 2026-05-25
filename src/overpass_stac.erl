-module(overpass_stac).
-moduledoc """
Copernicus STAC search client. The CDSE catalog endpoint is open — no
OAuth token required for browsing — so this module is a thin wrapper
over `httpc` and `json`.

Replay mode short-circuits to `overpass_replay:stac_search/1`, returning
captured responses from `priv/fixtures/`.

A `query()` is a map with at minimum an `aoi` and a `datetime`:

    #{aoi => #{bbox => [Lon0, Lat0, Lon1, Lat1]},
      datetime => <<"2024-06-01T00:00:00Z/2024-09-01T00:00:00Z">>,
      collection => <<"SENTINEL-2">>,
      limit => 20,
      filter => <<"eo:cloud_cover < 30">>}
""".

-include_lib("kernel/include/logger.hrl").

-export([search/1]).

-type query() :: map().
-type scene() :: map().

-spec search(query()) -> {ok, [scene()]} | {error, term()}.
search(Query) when is_map(Query) ->
    case overpass_config:replay_mode() of
        true -> overpass_replay:stac_search(Query);
        false -> do_search(Query)
    end.

do_search(Query) ->
    Url = binary_to_list(overpass_config:copernicus_stac_url()),
    Body = iolist_to_binary(json:encode(build_request(Query))),
    Request = {Url, [{"accept", "application/json"}], "application/json", Body},
    HttpOpts = [{timeout, 15_000}, {connect_timeout, 5_000}],
    case httpc:request(post, Request, HttpOpts, [{body_format, binary}]) of
        {ok, {{_, 200, _}, _Headers, RespBody}} ->
            parse_response(RespBody);
        {ok, {{_, Status, _}, _, RespBody}} ->
            {error, {http_status, Status, RespBody}};
        {error, Reason} ->
            {error, {http_error, Reason}}
    end.

build_request(Query) ->
    AOI = maps:get(aoi, Query, #{}),
    Base = #{
        <<"collections">> => [maps:get(collection, Query, <<"SENTINEL-2">>)],
        <<"datetime">> => maps:get(datetime, Query, <<"2024-01-01T00:00:00Z/..">>),
        <<"limit">> => maps:get(limit, Query, 20)
    },
    Base1 =
        case AOI of
            #{bbox := Bbox} -> Base#{<<"bbox">> => Bbox};
            #{intersects := Geom} -> Base#{<<"intersects">> => Geom};
            _ -> Base
        end,
    case maps:get(filter, Query, undefined) of
        undefined ->
            Base1;
        Filter ->
            Base1#{<<"filter">> => Filter, <<"filter-lang">> => <<"cql2-text">>}
    end.

parse_response(Body) ->
    try json:decode(Body) of
        #{<<"features">> := Features} when is_list(Features) ->
            {ok, Features};
        Other ->
            {error, {unexpected_response, Other}}
    catch
        _:Reason -> {error, {decode_failed, Reason}}
    end.
