# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :deal_agent,
  ecto_repos: [DealAgent.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configures the endpoint
config :deal_agent, DealAgentWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: DealAgentWeb.ErrorHTML, json: DealAgentWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: DealAgent.PubSub,
  live_view: [signing_salt: "boGlSep6"]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :deal_agent, DealAgent.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.17.11",
  deal_agent: [
    args:
      ~w(js/app.js --bundle --target=es2017 --outdir=../priv/static/assets --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "3.4.3",
  deal_agent: [
    args: ~w(
      --config=tailwind.config.js
      --input=css/app.css
      --output=../priv/static/assets/app.css
    ),
    cd: Path.expand("../assets", __DIR__)
  ]

# Configures Elixir's Logger
config :beam_agent, :structured_logging, true

config :logger, :console,
  format: {DealAgent.Logging.JSONFormatter, :format},
  metadata: :all

config :logger, utc_log: true

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Never include precise browser locations in request or LiveView parameter logs.
config :phoenix, :filter_parameters, [
  "password",
  "token",
  "secret",
  "coordinates",
  "latitude",
  "longitude",
  "accuracy",
  "remote_input",
  "remote_frame",
  "order",
  "customer_name",
  "phone",
  "address",
  "instructions",
  "login",
  "code",
  "state",
  "customer_token",
  "draft",
  "verifier"
]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
