-module(processing_worker).
-moduledoc """
Submits an openEO job and polls until it completes. The state machine
`submitted → polling → done | error` makes retry/backoff a transition
property rather than scattered `if`s. Phase 2: stub `gen_statem` that
sits in the `idle` state; the real transitions land in Phase 3.
""".

-behaviour(gen_statem).

-include_lib("kernel/include/logger.hrl").

-export([start_link/1]).
-export([callback_mode/0, init/1, terminate/3]).
-export([idle/3]).

start_link(JobId) ->
    gen_statem:start_link(?MODULE, [JobId], []).

callback_mode() ->
    state_functions.

init([JobId]) ->
    ?LOG_NOTICE(#{job_id => JobId, event => started, component => processing_worker}),
    {ok, idle, #{job_id => JobId}}.

idle(_EventType, _EventContent, Data) ->
    {keep_state, Data}.

terminate(Reason, _State, #{job_id := JobId}) ->
    ?LOG_NOTICE(#{
        job_id => JobId,
        event => terminating,
        component => processing_worker,
        reason => Reason
    }),
    ok.
