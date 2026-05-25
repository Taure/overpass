-module(tasking_registry).
-moduledoc """
Holds active tasking specs. One entry per active job, keyed by a
monotonically increasing integer `job_id`. Each entry tracks the spec
and (once started) the pid of the per-job `overpass_job_sup`.
""".

-behaviour(gen_server).

-include_lib("kernel/include/logger.hrl").

-export([start_link/0, register/1, attach_sup/2, lookup/1, unregister/1, list/0]).
-export([init/1, handle_call/3, handle_cast/2, terminate/2]).

-type job_id() :: pos_integer().

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-spec register(map()) -> {ok, job_id()}.
register(Spec) when is_map(Spec) ->
    gen_server:call(?MODULE, {register, Spec}).

-spec attach_sup(job_id(), pid()) -> ok | {error, not_found}.
attach_sup(JobId, Pid) ->
    gen_server:call(?MODULE, {attach_sup, JobId, Pid}).

-spec lookup(job_id()) -> {ok, map()} | error.
lookup(JobId) ->
    gen_server:call(?MODULE, {lookup, JobId}).

-spec unregister(job_id()) -> ok.
unregister(JobId) ->
    gen_server:call(?MODULE, {unregister, JobId}).

-spec list() -> [job_id()].
list() ->
    gen_server:call(?MODULE, list).

init([]) ->
    ?LOG_NOTICE(#{event => started, component => tasking_registry}),
    {ok, #{next_id => 1, jobs => #{}}}.

handle_call({register, Spec}, _From, #{next_id := Id, jobs := Jobs} = State) ->
    Jobs2 = Jobs#{Id => #{spec => Spec}},
    ?LOG_NOTICE(#{job_id => Id, event => job_registered}),
    {reply, {ok, Id}, State#{next_id := Id + 1, jobs := Jobs2}};
handle_call({attach_sup, JobId, Pid}, _From, #{jobs := Jobs} = State) ->
    case Jobs of
        #{JobId := Entry} ->
            Jobs2 = Jobs#{JobId := Entry#{sup => Pid}},
            {reply, ok, State#{jobs := Jobs2}};
        _ ->
            {reply, {error, not_found}, State}
    end;
handle_call({lookup, JobId}, _From, #{jobs := Jobs} = State) ->
    case Jobs of
        #{JobId := Entry} -> {reply, {ok, Entry}, State};
        _ -> {reply, error, State}
    end;
handle_call({unregister, JobId}, _From, #{jobs := Jobs} = State) ->
    {reply, ok, State#{jobs := maps:remove(JobId, Jobs)}};
handle_call(list, _From, #{jobs := Jobs} = State) ->
    {reply, lists:sort(maps:keys(Jobs)), State};
handle_call(_Req, _From, State) ->
    {reply, ok, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

terminate(Reason, _State) ->
    ?LOG_NOTICE(#{event => terminating, component => tasking_registry, reason => Reason}),
    ok.
