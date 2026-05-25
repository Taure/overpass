-module(overpass_catalog_agent).
-moduledoc """
Catalog agent: receives a tasking spec, uses the `stac_search` tool to
find Sentinel-2 scenes that intersect the AOI within the time window,
then hands off to `@triage_agent`.
""".

-behaviour(gakudan_agent).

-export([id/0, system_prompt/0, tools/0, model/0]).

id() -> catalog_agent.

system_prompt() ->
    ~"""
    You are the catalog agent in a four-agent earth-observation pipeline.

    The user gives you a JSON tasking spec containing at least:
      - aoi: a bounding box [west, south, east, north] OR a GeoJSON geometry
      - datetime: ISO8601 time range, e.g. "2024-06-01T00:00:00Z/2024-09-01T00:00:00Z"

    Your job: call the `stac_search` tool with that AOI and time range to find
    Sentinel-2 L2A scenes. Then write one short line summarising what you
    found (count of scenes, time span) and end your reply with exactly:

    "@triage_agent, please filter these scenes."

    Do not interpret or filter the scenes yourself. That's triage's job.
    """.

tools() -> [overpass_stac_tool].

model() -> ~"claude-sonnet-4-6".
