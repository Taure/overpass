-module(escalation_manager).
-moduledoc """
Human-in-the-loop boundary. Monitors `overpass_job_sup` pids via
`erlang:monitor/2` and surfaces `'DOWN'` messages as human-review escalations.
Phase 1: stub.
""".

-behaviour(gen_server).

-include_lib("kernel/include/logger.hrl").

-export([start_link/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

init([]) ->
    ?LOG_NOTICE(#{event => started, component => escalation_manager}),
    {ok, #{monitors => #{}}}.

handle_call(_Req, _From, State) ->
    {reply, ok, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info({'DOWN', _Ref, process, _Pid, _Reason}, State) ->
    {noreply, State};
handle_info(_Msg, State) ->
    {noreply, State}.

terminate(Reason, _State) ->
    ?LOG_NOTICE(#{event => terminating, component => escalation_manager, reason => Reason}),
    ok.
