-module(overpass_sup).
-moduledoc false.

-behaviour(supervisor).

-export([start_link/0]).
-export([init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    SupFlags = #{strategy => one_for_one, intensity => 5, period => 60},
    Children = [
        #{
            id => tasking_registry,
            start => {tasking_registry, start_link, []},
            type => worker
        },
        #{
            id => overpass_copernicus_auth,
            start => {overpass_copernicus_auth, start_link, []},
            type => worker
        },
        #{
            id => job_supervisor,
            start => {job_supervisor, start_link, []},
            type => supervisor
        },
        #{
            id => escalation_manager,
            start => {escalation_manager, start_link, []},
            type => worker
        },
        #{
            id => scheduler,
            start => {scheduler, start_link, []},
            type => worker
        }
    ],
    {ok, {SupFlags, Children}}.
