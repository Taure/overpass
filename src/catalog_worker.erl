-module(catalog_worker).
-moduledoc """
Queries Copernicus STAC for Sentinel-2 scenes intersecting the AOI.
Phase 2: stub. Real STAC integration lands in Phase 3.
""".

-behaviour(gen_server).

-include_lib("kernel/include/logger.hrl").

-export([start_link/1]).
-export([init/1, handle_call/3, handle_cast/2, terminate/2]).

start_link(JobId) ->
    gen_server:start_link(?MODULE, [JobId], []).

init([JobId]) ->
    ?LOG_NOTICE(#{job_id => JobId, event => started, component => catalog_worker}),
    {ok, #{job_id => JobId}}.

handle_call(_Req, _From, State) ->
    {reply, ok, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

terminate(Reason, #{job_id := JobId}) ->
    ?LOG_NOTICE(#{
        job_id => JobId,
        event => terminating,
        component => catalog_worker,
        reason => Reason
    }),
    ok.
