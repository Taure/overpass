-module(overpass).
-moduledoc """
Public API for the overpass earth-observation pipeline.

A job is the lifecycle of one tasking spec: it's registered in
`tasking_registry`, gets its own `overpass_job_sup` subtree under
`job_supervisor`, and is monitored by `escalation_manager` so that any
supervisor-level failure surfaces as a human-review escalation.
""".

-export([start_job/1, stop_job/1, list_jobs/0, lookup_job/1]).

-export_type([job_id/0, tasking_spec/0]).

-type job_id() :: pos_integer().
-type tasking_spec() :: map().

-spec start_job(tasking_spec()) -> {ok, job_id()}.
start_job(Spec) when is_map(Spec) ->
    {ok, JobId} = tasking_registry:register(Spec),
    {ok, JobSupPid} = supervisor:start_child(job_supervisor, [JobId]),
    ok = tasking_registry:attach_sup(JobId, JobSupPid),
    ok = escalation_manager:monitor_job(JobId, JobSupPid),
    {ok, JobId}.

-spec stop_job(job_id()) -> ok | {error, not_found}.
stop_job(JobId) ->
    case tasking_registry:lookup(JobId) of
        {ok, #{sup := SupPid}} ->
            _ = supervisor:terminate_child(job_supervisor, SupPid),
            tasking_registry:unregister(JobId);
        _ ->
            {error, not_found}
    end.

-spec list_jobs() -> [job_id()].
list_jobs() ->
    tasking_registry:list().

-spec lookup_job(job_id()) -> {ok, map()} | error.
lookup_job(JobId) ->
    tasking_registry:lookup(JobId).
