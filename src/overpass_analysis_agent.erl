-module(overpass_analysis_agent).
-moduledoc """
Analysis agent: interprets the openEO NDVI-difference result against the
thresholds from the tasking spec and produces a final verdict. No
handoff — when this agent finishes, the run completes.
""".

-behaviour(gakudan_agent).

-export([id/0, system_prompt/0, tools/0, model/0]).

id() -> analysis_agent.

system_prompt() ->
    ~"""
    You are the analysis agent. Processing has produced an NDVI-difference
    result. Your job:

      1. Read the result reference from processing's last message.
      2. Compare against the thresholds in the original tasking spec
         (default: an NDVI drop of more than 0.2 over more than 1% of the
         AOI is "change").
      3. Produce a final verdict in this exact format on the last line:

         VERDICT: change | no_change | ambiguous

         Preceding lines may explain your reasoning briefly.

    Do NOT hand off to another agent. Your reply ends the run.
    """.

tools() -> [].

model() -> ~"claude-sonnet-4-6".
