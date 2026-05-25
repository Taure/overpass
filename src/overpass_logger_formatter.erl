-module(overpass_logger_formatter).
-moduledoc """
Minimal demo-grade formatter. Renders structured `?LOG_*` reports as a single
line of the form `LEVEL [job:N] event key1=v1 key2=v2`. Falls back to a plain
`[overpass]` prefix when no `job_id` is present.

The legibility of supervision events on stage is the entire payoff of the
talk; this formatter exists to keep those lines readable.
""".

-export([format/2]).

format(#{level := Level, msg := {report, Report}}, _Config) when is_map(Report) ->
    Prefix = prefix(Report),
    Body = body(Report),
    [level(Level), $\s, Prefix, $\s, Body, $\n];
format(#{level := Level, msg := {string, S}}, _Config) ->
    [level(Level), " [overpass] ", to_iolist(S), $\n];
format(#{level := Level, msg := {Fmt, Args}}, _Config) ->
    [level(Level), " [overpass] ", io_lib:format(Fmt, Args), $\n].

prefix(#{job_id := JobId}) ->
    [<<"[job:">>, format_value(JobId), $]];
prefix(_) ->
    <<"[overpass]">>.

body(Report) ->
    {Event, Rest} = pop_event(Report),
    case maps:to_list(Rest) of
        [] ->
            Event;
        Pairs ->
            [Event, $\s, lists:join($\s, [kv(K, V) || {K, V} <- Pairs])]
    end.

pop_event(#{event := E} = R) ->
    {atom_to_binary(E), maps:without([job_id, event], R)};
pop_event(R) ->
    {<<"event=?">>, maps:without([job_id], R)}.

kv(K, V) ->
    [atom_to_binary(K), $=, format_value(V)].

format_value(V) when is_atom(V) -> atom_to_binary(V);
format_value(V) when is_binary(V) -> V;
format_value(V) when is_integer(V) -> integer_to_binary(V);
format_value(V) -> io_lib:format("~p", [V]).

to_iolist(S) when is_binary(S) -> S;
to_iolist(S) -> S.

level(notice)  -> <<"NOTICE">>;
level(info)    -> <<"INFO  ">>;
level(warning) -> <<"WARN  ">>;
level(error)   -> <<"ERROR ">>;
level(debug)   -> <<"DEBUG ">>;
level(L)       -> string:uppercase(atom_to_binary(L)).
