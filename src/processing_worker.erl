-module(processing_worker).
-moduledoc """
gen_statem driving the openEO submit-and-poll lifecycle:

    idle → submitted → running → done | error

- `idle` is the initial state; transitions to `submitted` when
  `submit/2` is called with a process graph.
- `submitted` creates the openEO job, transitions to `running`, and
  arms a state timeout for the first poll.
- `running` polls `overpass_openeo:job_status/1` on each state
  timeout. On `finished` → `done`; on `error` / `canceled` → `error`;
  anything else (`queued`, `running`) re-arms the poll.
- `done` and `error` are terminal; the worker keeps the result in
  data and stops normally on `done`, crashes on `error` (which feeds
  back into `rest_for_one` / escalation).
""".

-behaviour(gen_statem).

-include_lib("kernel/include/logger.hrl").

-export([start_link/1, submit/2, status/1]).
-export([callback_mode/0, init/1, terminate/3]).
-export([idle/3, submitted/3, running/3, done/3, error/3]).

start_link(JobId) ->
    gen_statem:start_link(?MODULE, [JobId], []).

-spec submit(pos_integer(), map()) -> ok | {error, term()}.
submit(JobId, ProcessGraph) ->
    case lookup_pid(JobId) of
        {ok, Pid} -> gen_statem:call(Pid, {submit, ProcessGraph});
        Err -> Err
    end.

-spec status(pos_integer()) -> {ok, atom(), map()} | {error, term()}.
status(JobId) ->
    case lookup_pid(JobId) of
        {ok, Pid} -> gen_statem:call(Pid, get_status);
        Err -> Err
    end.

callback_mode() ->
    state_functions.

init([JobId]) ->
    ?LOG_NOTICE(#{job_id => JobId, event => started, component => processing_worker}),
    {ok, idle, #{
        job_id => JobId,
        openeo_job => undefined,
        polls => 0,
        poll_interval_ms => overpass_config:openeo_poll_interval_ms(),
        max_polls => overpass_config:openeo_max_polls()
    }}.

idle({call, From}, {submit, ProcessGraph}, Data) ->
    {next_state, submitted, Data#{process_graph => ProcessGraph}, [
        {reply, From, ok},
        {next_event, internal, create}
    ]};
idle({call, From}, get_status, Data) ->
    {keep_state, Data, [{reply, From, {ok, idle, Data}}]};
idle(_Event, _Content, Data) ->
    {keep_state, Data}.

submitted(internal, create, #{job_id := JobId, process_graph := PG} = Data) ->
    case overpass_openeo:create_job(PG) of
        {ok, OpeneoJobId} ->
            ?LOG_NOTICE(#{
                job_id => JobId,
                event => openeo_job_created,
                openeo_job => OpeneoJobId
            }),
            case overpass_openeo:start_job(OpeneoJobId) of
                ok ->
                    ?LOG_NOTICE(#{
                        job_id => JobId,
                        event => openeo_job_started,
                        openeo_job => OpeneoJobId
                    }),
                    {next_state, running, Data#{openeo_job := OpeneoJobId}, [
                        {state_timeout, map_get(poll_interval_ms, Data), poll}
                    ]};
                {error, Reason} ->
                    crash(JobId, openeo_start_failed, Reason)
            end;
        {error, Reason} ->
            crash(JobId, openeo_create_failed, Reason)
    end;
submitted({call, From}, get_status, Data) ->
    {keep_state, Data, [{reply, From, {ok, submitted, Data}}]};
submitted(_E, _C, Data) ->
    {keep_state, Data}.

running(state_timeout, poll, #{polls := P, max_polls := Max} = Data) when P >= Max ->
    #{job_id := JobId} = Data,
    crash(JobId, openeo_poll_timeout, max_polls_exceeded);
running(
    state_timeout,
    poll,
    #{job_id := JobId, openeo_job := OpeneoJobId, polls := P} = Data
) ->
    case overpass_openeo:job_status(OpeneoJobId) of
        {ok, finished} ->
            ?LOG_NOTICE(#{
                job_id => JobId,
                event => openeo_job_finished,
                openeo_job => OpeneoJobId
            }),
            {next_state, done, Data#{polls := P + 1}};
        {ok, S} when S =:= error; S =:= canceled ->
            crash(JobId, openeo_job_failed, S);
        {ok, S} ->
            ?LOG_NOTICE(#{
                job_id => JobId,
                event => openeo_poll,
                openeo_job => OpeneoJobId,
                status => S,
                poll => P + 1
            }),
            {keep_state, Data#{polls := P + 1}, [
                {state_timeout, map_get(poll_interval_ms, Data), poll}
            ]};
        {error, Reason} ->
            ?LOG_WARNING(#{
                job_id => JobId,
                event => openeo_poll_error,
                reason => Reason
            }),
            {keep_state, Data#{polls := P + 1}, [
                {state_timeout, map_get(poll_interval_ms, Data), poll}
            ]}
    end;
running({call, From}, get_status, Data) ->
    {keep_state, Data, [{reply, From, {ok, running, Data}}]};
running(_E, _C, Data) ->
    {keep_state, Data}.

done({call, From}, get_status, Data) ->
    {keep_state, Data, [{reply, From, {ok, done, Data}}]};
done(_E, _C, Data) ->
    {keep_state, Data}.

error({call, From}, get_status, Data) ->
    {keep_state, Data, [{reply, From, {ok, error, Data}}]};
error(_E, _C, Data) ->
    {keep_state, Data}.

terminate(Reason, _State, #{job_id := JobId}) ->
    ?LOG_NOTICE(#{
        job_id => JobId,
        event => terminating,
        component => processing_worker,
        reason => Reason
    }),
    ok.

crash(JobId, Event, Reason) ->
    ?LOG_ERROR(#{job_id => JobId, event => Event, reason => Reason}),
    {stop, {Event, Reason}}.

lookup_pid(JobId) ->
    case tasking_registry:lookup(JobId) of
        {ok, #{sup := SupPid}} ->
            case
                [
                    P
                 || {processing_worker, P, _, _} <- supervisor:which_children(SupPid),
                    is_pid(P)
                ]
            of
                [Pid] -> {ok, Pid};
                _ -> {error, no_processing_worker}
            end;
        _ ->
            {error, not_found}
    end.
