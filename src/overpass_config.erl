-module(overpass_config).
-moduledoc """
Config readers. Credentials come from OS env vars first (so the talk demo
can be a plain `rebar3 shell` after `export COPERNICUS_CLIENT_ID=...`),
falling back to the `overpass` application env so tests can inject values
without touching the environment.

`replay_mode/0` reads `OVERPASS_REPLAY`. Replay mode is stage insurance:
when the venue wifi dies, `overpass_replay` serves real captured responses
from `priv/fixtures/` instead of hitting the network. The parsing and
decision code paths are unchanged.
""".

-export([
    copernicus_client_id/0,
    copernicus_client_secret/0,
    anthropic_api_key/0,
    replay_mode/0,
    copernicus_identity_url/0,
    copernicus_stac_url/0,
    copernicus_openeo_url/0,
    openeo_poll_interval_ms/0,
    openeo_max_polls/0
]).

-spec copernicus_client_id() -> binary() | undefined.
copernicus_client_id() ->
    get_env_or_app("COPERNICUS_CLIENT_ID", copernicus_client_id).

-spec copernicus_client_secret() -> binary() | undefined.
copernicus_client_secret() ->
    get_env_or_app("COPERNICUS_CLIENT_SECRET", copernicus_client_secret).

-spec anthropic_api_key() -> binary() | undefined.
anthropic_api_key() ->
    get_env_or_app("ANTHROPIC_API_KEY", anthropic_api_key).

-spec replay_mode() -> boolean().
replay_mode() ->
    case os:getenv("OVERPASS_REPLAY") of
        "1" ->
            true;
        "true" ->
            true;
        _ ->
            case application:get_env(overpass, replay_mode, false) of
                true -> true;
                _ -> false
            end
    end.

-spec copernicus_identity_url() -> binary().
copernicus_identity_url() ->
    app_env_or(
        copernicus_identity_url,
        <<"https://identity.dataspace.copernicus.eu/auth/realms/CDSE/protocol/openid-connect/token">>
    ).

-spec copernicus_stac_url() -> binary().
copernicus_stac_url() ->
    app_env_or(
        copernicus_stac_url,
        <<"https://catalogue.dataspace.copernicus.eu/stac/search">>
    ).

-spec copernicus_openeo_url() -> binary().
copernicus_openeo_url() ->
    app_env_or(
        copernicus_openeo_url,
        <<"https://openeo.dataspace.copernicus.eu/openeo/1.2">>
    ).

-spec openeo_poll_interval_ms() -> pos_integer().
openeo_poll_interval_ms() ->
    application:get_env(overpass, openeo_poll_interval_ms, 5_000).

-spec openeo_max_polls() -> pos_integer().
openeo_max_polls() ->
    application:get_env(overpass, openeo_max_polls, 240).

get_env_or_app(EnvName, AppKey) ->
    case os:getenv(EnvName) of
        false -> app_env_or(AppKey, undefined);
        "" -> app_env_or(AppKey, undefined);
        Value -> list_to_binary(Value)
    end.

app_env_or(Key, Default) ->
    case application:get_env(overpass, Key) of
        {ok, V} when is_binary(V) -> V;
        {ok, V} when is_list(V) -> list_to_binary(V);
        _ -> Default
    end.
