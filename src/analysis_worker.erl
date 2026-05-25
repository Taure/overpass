-module(analysis_worker).
-moduledoc """
Evaluates the processed openEO result against thresholds from the
tasking spec, yielding `change`, `no_change`, or `ambiguous`. Phase 2: stub.
""".

-behaviour(gen_server).

-include_lib("kernel/include/logger.hrl").

-export([start_link/1]).
-export([init/1, handle_call/3, handle_cast/2, terminate/2]).

start_link(JobId) ->
    gen_server:start_link(?MODULE, [JobId], []).

init([JobId]) ->
    ?LOG_NOTICE(#{job_id => JobId, event => started, component => analysis_worker}),
    {ok, #{job_id => JobId}}.

handle_call(_Req, _From, State) ->
    {reply, ok, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

terminate(Reason, #{job_id := JobId}) ->
    ?LOG_NOTICE(#{
        job_id => JobId,
        event => terminating,
        component => analysis_worker,
        reason => Reason
    }),
    ok.
