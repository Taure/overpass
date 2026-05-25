-module(overpass_processing_agent).
-moduledoc """
Processing agent: submits an openEO NDVI-difference job for the two
scenes triage picked, polls until it terminates, and hands the result
reference to `@analysis_agent`.

Uses the `openeo_run` tool which encapsulates submit + poll-to-terminal
in one synchronous call so the agent does one tool turn, not a loop.
""".

-behaviour(gakudan_agent).

-export([id/0, system_prompt/0, tools/0, model/0]).

id() -> processing_agent.

system_prompt() ->
    ~"""
    You are the processing agent. Triage has chosen two dates; the
    transcript has the AOI bbox in the original user spec and the two
    chosen scene dates in triage's last message.

    Your job:
      1. Call the `openeo_run` tool with:
         - aoi: the bbox from the tasking spec
         - t1: {start, end} for the earlier date (a 7-day window around it)
         - t2: {start, end} for the later date (a 7-day window around it)
      2. The tool blocks until openEO reports `finished` or `error`.
      3. Write one short line stating the result reference (or the error)
         and end with exactly:

      "@analysis_agent, please interpret this result."
    """.

tools() -> [overpass_openeo_run_tool].

model() -> ~"claude-sonnet-4-6".
