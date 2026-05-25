-module(job_supervisor).
-moduledoc """
simple_one_for_one supervisor that spawns one `overpass_job_sup` per active job.
""".

-behaviour(supervisor).

-include_lib("kernel/include/logger.hrl").

-export([start_link/0]).
-export([init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    ?LOG_NOTICE(#{event => started, component => job_supervisor}),
    SupFlags = #{strategy => simple_one_for_one, intensity => 1, period => 5},
    ChildSpec = #{
        id => overpass_job_sup,
        start => {overpass_job_sup, start_link, []},
        restart => temporary,
        shutdown => infinity,
        type => supervisor,
        modules => [overpass_job_sup]
    },
    {ok, {SupFlags, [ChildSpec]}}.
