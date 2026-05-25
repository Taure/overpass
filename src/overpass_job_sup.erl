-module(overpass_job_sup).
-moduledoc """
Per-job pipeline supervisor. `rest_for_one` because the pipeline is
ordered: triage depends on catalog, processing depends on triage,
analysis depends on processing. A crash in `catalog_worker` must restart
everything downstream; restarting just the crashed worker would leave
stale state in the workers that consumed its previous output.

Restart intensity is intentionally tight (`2 / 10s`) so the demo
escalation fires fast and visibly during the talk. Two crashes inside
ten seconds is normal recovery; a third trips this supervisor, the whole
subtree exits, and `escalation_manager` sees a `'DOWN'` for the job.
""".

-behaviour(supervisor).

-export([start_link/1]).
-export([init/1]).

start_link(JobId) ->
    supervisor:start_link(?MODULE, [JobId]).

init([JobId]) ->
    SupFlags = #{strategy => rest_for_one, intensity => 2, period => 10},
    Children = [
        child(catalog_worker, JobId),
        child(triage_worker, JobId),
        child(processing_worker, JobId),
        child(analysis_worker, JobId)
    ],
    {ok, {SupFlags, Children}}.

child(Mod, JobId) ->
    #{
        id => Mod,
        start => {Mod, start_link, [JobId]},
        type => worker
    }.
