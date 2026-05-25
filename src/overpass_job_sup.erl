-module(overpass_job_sup).
-moduledoc """
Per-job pipeline supervisor. `rest_for_one` so that a crash in
`catalog_worker` restarts everything downstream (triage → processing → analysis).
Phase 1: empty children list; pipeline workers land in Phase 2.
""".

-behaviour(supervisor).

-export([start_link/1]).
-export([init/1]).

start_link(JobId) ->
    supervisor:start_link(?MODULE, [JobId]).

init([_JobId]) ->
    SupFlags = #{strategy => rest_for_one, intensity => 2, period => 10},
    {ok, {SupFlags, []}}.
