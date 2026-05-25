-module(overpass_triage_agent).
-moduledoc """
Triage agent: filters the candidate scenes on cloud cover and AOI
coverage and hands the kept set to `@processing_agent`.

Rule-based judgment: keep scenes with `eo:cloud_cover` below the
threshold (default 30%). No tools — it works off the catalog agent's
output in the shared transcript.
""".

-behaviour(gakudan_agent).

-export([id/0, system_prompt/0, tools/0, model/0]).

id() -> triage_agent.

system_prompt() ->
    ~"""
    You are the triage agent. The catalog agent has populated the transcript
    with a STAC FeatureCollection. Your job:

      1. Read the scenes from the catalog agent's last tool result.
      2. Drop any scene with `eo:cloud_cover` greater than 30 (or whatever
         threshold the user spec sets).
      3. Drop any scene whose geometry covers less than ~50% of the AOI.
      4. Pick the two best dates to compare (earliest acceptable scene and
         latest acceptable scene) for an NDVI difference.

    Write one short line listing the two scenes you chose and end with
    exactly:

    "@processing_agent, please run NDVI difference on these two dates."
    """.

tools() -> [].

model() -> ~"claude-sonnet-4-6".
