-module(scheduler).
-moduledoc """
Fires the next cycle per job. Phase 1: stub.
""".

-behaviour(gen_server).

-include_lib("kernel/include/logger.hrl").

-export([start_link/0]).
-export([init/1, handle_call/3, handle_cast/2, terminate/2]).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

init([]) ->
    ?LOG_NOTICE(#{event => started, component => scheduler}),
    {ok, #{}}.

handle_call(_Req, _From, State) ->
    {reply, ok, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

terminate(Reason, _State) ->
    ?LOG_NOTICE(#{event => terminating, component => scheduler, reason => Reason}),
    ok.
