import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/deal_agent start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :deal_agent, DealAgentWeb.Endpoint, server: true
end

config :deal_agent,
       :openai_api_key,
       System.get_env("OPENAI_API_KEY")

# Swap geocoding/tile providers through configuration as usage grows.
config :deal_agent,
  geoapify_api_key: System.get_env("GEOAPIFY_API_KEY"),
  location_geocoder_url:
    System.get_env("LOCATION_GEOCODER_URL", "https://nominatim.openstreetmap.org/search"),
  location_geocoder_user_agent:
    System.get_env("LOCATION_GEOCODER_USER_AGENT", "DealAgent/1.0 (submitted location search)"),
  location_tile_url:
    System.get_env("LOCATION_TILE_URL", "https://tile.openstreetmap.org/{z}/{x}/{y}.png")

provider =
  case System.get_env("LLM_PROVIDER", "openai") do
    "openai" -> :openai
    "openrouter" -> :openrouter
    _ -> raise "LLM_PROVIDER must be openai or openrouter"
  end

config :deal_agent,
  llm_provider: provider,
  openrouter_api_key: System.get_env("OPENROUTER_API_KEY"),
  openrouter_model: System.get_env("OPENROUTER_MODEL", "openai/gpt-4.1-mini")

# Keep local desktop checkout as the default, but allow explicit extension testing.
config :deal_agent,
       :browser_checkout_enabled,
       System.get_env("BROWSER_CHECKOUT_ENABLED", "false") == "true"

config :deal_agent,
       :local_helper_enabled,
       System.get_env("LOCAL_HELPER_ENABLED", "false") == "true"

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :deal_agent, DealAgent.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  if byte_size(secret_key_base) < 64 do
    raise "SECRET_KEY_BASE must be at least 64 bytes. Generate one with: mix phx.gen.secret"
  end

  host = System.get_env("PHX_HOST") || System.get_env("RENDER_EXTERNAL_HOSTNAME") || "example.com"

  config :deal_agent,
    remote_checkout_enabled: System.get_env("REMOTE_CHECKOUT_ENABLED", "false") == "true",
    local_browser_enabled: System.get_env("LOCAL_BROWSER_ENABLED", "false") == "true",
    max_browser_sessions: String.to_integer(System.get_env("MAX_BROWSER_SESSIONS", "8"))

  port = String.to_integer(System.get_env("PORT") || "4000")

  config :deal_agent, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :deal_agent, DealAgentWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0},
      port: port
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :deal_agent, DealAgentWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :deal_agent, DealAgentWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Also, you may need to configure the Swoosh API client of your choice if you
  # are not using SMTP. Here is an example of the configuration:
  #
  #     config :deal_agent, DealAgent.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # For this example you need include a HTTP client required by Swoosh API client.
  # Swoosh supports Hackney and Finch out of the box:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Hackney
  #
  # See https://hexdocs.pm/swoosh/Swoosh.html#module-installation for details.
end
