-module(overpass_copernicus_auth).
-moduledoc """
Singleton gen_server caching the Copernicus Data Space Ecosystem OAuth2
access token. Uses the `client_credentials` grant against the CDSE
identity endpoint. Tokens are cached with their expiry and proactively
refreshed when within the skew window.

In replay mode, `get_token/0` returns a stub without making a network
call so the offline demo path stays HTTP-free.

Designed to be tolerant of missing credentials: the process starts and
emits a warning rather than crashing, so the rest of the supervision
tree comes up. `get_token/0` is the function that returns `{error,
no_credentials}` when keys are absent — letting the demo run in replay
mode without OAuth secrets.
""".

-behaviour(gen_server).

-include_lib("kernel/include/logger.hrl").

-export([start_link/0, get_token/0, invalidate/0]).
-export([init/1, handle_call/3, handle_cast/2, terminate/2]).

-define(REFRESH_SKEW_MS, 30_000).
-define(HTTP_TIMEOUT_MS, 10_000).

-type token() :: binary().

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-spec get_token() -> {ok, token()} | {error, term()}.
get_token() ->
    gen_server:call(?MODULE, get_token, ?HTTP_TIMEOUT_MS + 5_000).

-spec invalidate() -> ok.
invalidate() ->
    gen_server:call(?MODULE, invalidate).

init([]) ->
    ?LOG_NOTICE(#{event => started, component => overpass_copernicus_auth}),
    Replay = overpass_config:replay_mode(),
    case {Replay, overpass_config:copernicus_client_id()} of
        {true, _} ->
            ok;
        {false, undefined} ->
            ?LOG_WARNING(#{
                component => overpass_copernicus_auth,
                event => credentials_missing,
                hint => <<"set COPERNICUS_CLIENT_ID and COPERNICUS_CLIENT_SECRET">>
            });
        _ ->
            ok
    end,
    {ok, #{token => undefined, expires_at => 0, replay => Replay}}.

handle_call(get_token, _From, #{replay := true} = State) ->
    {reply, {ok, <<"REPLAY_TOKEN">>}, State};
handle_call(get_token, _From, State) ->
    Now = erlang:system_time(millisecond),
    case State of
        #{token := T, expires_at := Exp} when is_binary(T), Exp - Now > ?REFRESH_SKEW_MS ->
            {reply, {ok, T}, State};
        _ ->
            case fetch_token() of
                {ok, Token, ExpiresInMs} ->
                    NewState = State#{token := Token, expires_at := Now + ExpiresInMs},
                    {reply, {ok, Token}, NewState};
                {error, Reason} = Err ->
                    ?LOG_ERROR(#{
                        component => overpass_copernicus_auth,
                        event => token_fetch_failed,
                        reason => Reason
                    }),
                    {reply, Err, State}
            end
    end;
handle_call(invalidate, _From, State) ->
    {reply, ok, State#{token := undefined, expires_at := 0}};
handle_call(_Req, _From, State) ->
    {reply, ok, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

terminate(Reason, _State) ->
    ?LOG_NOTICE(#{
        event => terminating,
        component => overpass_copernicus_auth,
        reason => Reason
    }),
    ok.

fetch_token() ->
    case {overpass_config:copernicus_client_id(), overpass_config:copernicus_client_secret()} of
        {undefined, _} ->
            {error, no_credentials};
        {_, undefined} ->
            {error, no_credentials};
        {ClientId, ClientSecret} ->
            Url = binary_to_list(overpass_config:copernicus_identity_url()),
            Body = uri_string:compose_query([
                {"grant_type", "client_credentials"},
                {"client_id", binary_to_list(ClientId)},
                {"client_secret", binary_to_list(ClientSecret)}
            ]),
            Request = {Url, [], "application/x-www-form-urlencoded", Body},
            HttpOpts = [{timeout, ?HTTP_TIMEOUT_MS}, {connect_timeout, 5_000}],
            case httpc:request(post, Request, HttpOpts, [{body_format, binary}]) of
                {ok, {{_, 200, _}, _Headers, RespBody}} ->
                    decode_token(RespBody);
                {ok, {{_, Status, _}, _, RespBody}} ->
                    {error, {http_status, Status, RespBody}};
                {error, Reason} ->
                    {error, {http_error, Reason}}
            end
    end.

decode_token(Body) ->
    try json:decode(Body) of
        #{<<"access_token">> := Token, <<"expires_in">> := ExpiresInSec} when is_binary(Token) ->
            {ok, Token, ExpiresInSec * 1000};
        Other ->
            {error, {unexpected_token_response, Other}}
    catch
        _:Reason ->
            {error, {token_decode_failed, Reason}}
    end.
