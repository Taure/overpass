-module(catalog_worker).
-moduledoc """
Queries Copernicus STAC for Sentinel-2 scenes intersecting the AOI in
the tasking spec's time window. On init, kicks off the search
asynchronously via `self() ! search` so the supervisor isn't blocked by
HTTP latency. Results are kept in process state and exposed via
`get_scenes/1`.

A failure to fetch scenes stops the worker, which lets `rest_for_one` in
the job sup restart the pipeline (and, after three crashes inside ten
seconds, escalate via `escalation_manager`).
""".

-behaviour(gen_server).

-include_lib("kernel/include/logger.hrl").

-export([start_link/1, get_scenes/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-type job_id() :: pos_integer().

start_link(JobId) ->
    gen_server:start_link(?MODULE, [JobId], []).

-spec get_scenes(job_id()) -> {ok, [map()]} | {error, term()} | pending.
get_scenes(JobId) ->
    case lookup_pid(JobId) of
        {ok, Pid} -> gen_server:call(Pid, get_scenes);
        Error -> Error
    end.

init([JobId]) ->
    ?LOG_NOTICE(#{job_id => JobId, event => started, component => catalog_worker}),
    self() ! search,
    {ok, #{job_id => JobId, scenes => pending}}.

handle_call(get_scenes, _From, #{scenes := Scenes} = State) ->
    Reply =
        case Scenes of
            pending -> pending;
            {error, _} = E -> E;
            Found when is_list(Found) -> {ok, Found}
        end,
    {reply, Reply, State};
handle_call(_Req, _From, State) ->
    {reply, ok, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info(search, #{job_id := JobId} = State) ->
    case tasking_registry:lookup(JobId) of
        {ok, #{spec := Spec}} ->
            case overpass_stac:search(spec_to_query(Spec)) of
                {ok, Scenes} ->
                    ?LOG_NOTICE(#{
                        job_id => JobId,
                        event => scenes_found,
                        count => length(Scenes)
                    }),
                    {noreply, State#{scenes := Scenes}};
                {error, Reason} = Err ->
                    ?LOG_ERROR(#{
                        job_id => JobId,
                        event => stac_search_failed,
                        reason => Reason
                    }),
                    {stop, Err, State#{scenes := Err}}
            end;
        _ ->
            {stop, {no_tasking_spec, JobId}, State}
    end;
handle_info(_Msg, State) ->
    {noreply, State}.

terminate(Reason, #{job_id := JobId}) ->
    ?LOG_NOTICE(#{
        job_id => JobId,
        event => terminating,
        component => catalog_worker,
        reason => Reason
    }),
    ok.

spec_to_query(Spec) ->
    Q = #{
        aoi => maps:with([bbox, intersects], Spec),
        datetime => maps:get(datetime, Spec, <<"2024-01-01T00:00:00Z/..">>),
        collection => maps:get(collection, Spec, <<"SENTINEL-2">>),
        limit => maps:get(limit, Spec, 20)
    },
    case maps:get(filter, Spec, undefined) of
        undefined -> Q;
        Filter -> Q#{filter => Filter}
    end.

lookup_pid(JobId) ->
    case tasking_registry:lookup(JobId) of
        {ok, #{sup := SupPid}} ->
            case
                [
                    P
                 || {catalog_worker, P, _, _} <- supervisor:which_children(SupPid),
                    is_pid(P)
                ]
            of
                [Pid] -> {ok, Pid};
                _ -> {error, no_catalog_worker}
            end;
        _ ->
            {error, not_found}
    end.
