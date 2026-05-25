-module(escalation_manager).
-moduledoc """
Human-in-the-loop boundary. When `overpass:start_job/1` spawns a gakudan
run, it hands the `gakudan_run_sup` pid to `monitor_job/2`; we
`erlang:monitor/2` it. Any `'DOWN'` for a monitored run is surfaced —
whether the run finished cleanly (`normal`) or its supervisor exceeded
restart intensity. Same mechanism either way.

`list_escalations/0` returns the log of escalations seen so far so the
demo (and future dashboard) can render them.
""".

-behaviour(gen_server).

-include_lib("kernel/include/logger.hrl").

-export([start_link/0, monitor_job/2, list_escalations/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-type job_id() :: pos_integer().
-type escalation() :: #{job_id := job_id(), reason := term(), at := integer()}.

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-spec monitor_job(job_id(), pid()) -> ok.
monitor_job(JobId, RunSupPid) ->
    gen_server:call(?MODULE, {monitor_job, JobId, RunSupPid}).

-spec list_escalations() -> [escalation()].
list_escalations() ->
    gen_server:call(?MODULE, list_escalations).

init([]) ->
    ?LOG_NOTICE(#{event => started, component => escalation_manager}),
    {ok, #{monitors => #{}, escalations => []}}.

handle_call({monitor_job, JobId, Pid}, _From, #{monitors := Monitors} = State) ->
    Ref = erlang:monitor(process, Pid),
    {reply, ok, State#{monitors := Monitors#{Ref => JobId}}};
handle_call(list_escalations, _From, #{escalations := Es} = State) ->
    {reply, lists:reverse(Es), State};
handle_call(_Req, _From, State) ->
    {reply, ok, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info({'DOWN', Ref, process, _Pid, Reason}, State) ->
    #{monitors := Monitors, escalations := Es} = State,
    case Monitors of
        #{Ref := JobId} ->
            ?LOG_NOTICE(#{
                job_id => JobId,
                event => run_terminated,
                reason => Reason
            }),
            Entry = #{
                job_id => JobId,
                reason => Reason,
                at => erlang:system_time(millisecond)
            },
            {noreply, State#{
                monitors := maps:remove(Ref, Monitors),
                escalations := [Entry | Es]
            }};
        _ ->
            {noreply, State}
    end;
handle_info(_Msg, State) ->
    {noreply, State}.

terminate(Reason, _State) ->
    ?LOG_NOTICE(#{event => terminating, component => escalation_manager, reason => Reason}),
    ok.
