-module(overpass_stac_tool).
-moduledoc """
gakudan tool: queries Copernicus STAC for Sentinel-2 L2A scenes in an
AOI within a time window. Routes through `overpass_replay` when replay
mode is on.
""".

-behaviour(gakudan_tool).

-export([spec/0, run/1]).

spec() ->
    #{
        name => ~"stac_search",
        description =>
            ~"Search the Copernicus STAC catalog for Sentinel-2 L2A scenes intersecting an AOI within a time window. Returns a FeatureCollection.",
        input_schema => #{
            type => ~"object",
            properties => #{
                bbox => #{
                    type => ~"array",
                    items => #{type => ~"number"},
                    minItems => 4,
                    maxItems => 4,
                    description =>
                        ~"Bounding box as [west, south, east, north] in WGS84 decimal degrees."
                },
                datetime => #{
                    type => ~"string",
                    description =>
                        ~"ISO8601 time range, e.g. \"2024-06-01T00:00:00Z/2024-09-01T00:00:00Z\"."
                },
                limit => #{type => ~"integer", default => 20}
            },
            required => [~"bbox", ~"datetime"]
        }
    }.

run(#{~"bbox" := Bbox, ~"datetime" := Datetime} = Input) ->
    Query = #{
        aoi => #{bbox => Bbox},
        datetime => Datetime,
        limit => maps:get(~"limit", Input, 20),
        collection => <<"SENTINEL-2">>
    },
    case overpass_stac:search(Query) of
        {ok, Features} ->
            {ok,
                iolist_to_binary(
                    json:encode(#{
                        <<"type">> => <<"FeatureCollection">>,
                        <<"count">> => length(Features),
                        <<"features">> => Features
                    })
                )};
        {error, Reason} ->
            {error, format_error(Reason)}
    end;
run(_) ->
    {error, invalid_input}.

format_error(R) when is_atom(R) -> atom_to_binary(R);
format_error(R) -> iolist_to_binary(io_lib:format("~p", [R])).
