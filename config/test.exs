import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :deal_agent, DealAgent.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "deal_agent_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :deal_agent, DealAgentWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "KcAXqxQR1uvUuVGGcj/9LEuaHIIzmXvTE2eAkIVDNrBXSnWwyO81mWL4ZmlfD/XB",
  server: false

# Drive the shopping agent with a deterministic, offline LLM client
config :deal_agent, :shopping_agent_llm, {TestLLM, []}
config :deal_agent, :quickmart_search_options, client: DealAgent.Supermarkets.Quickmart.MockClient
config :deal_agent, :carrefour_browser_fallback, false
config :deal_agent, :carrefour_search_options, client: DealAgent.Supermarkets.Carrefour.MockClient

# In test we don't send emails
config :deal_agent, DealAgent.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

config :deal_agent, :naivas_search_options, client: DealAgent.Supermarkets.Naivas.MockClient

config :deal_agent, :cart_runtime, DealAgent.Checkout.TestRuntime

# Legacy offline fixtures do not open delivery browsers.
config :deal_agent, :require_delivery_location, false
config :deal_agent, :delivery_runtime, DealAgent.Delivery.TestRuntime

config :deal_agent, :foodplus_search_options, client: DealAgent.Supermarkets.Foodplus.MockClient

# Local OTP messages use the development mailbox/test mail adapter, never SMS.
config :deal_agent, :allow_local_otp, true
config :deal_agent, :otp_provider, "local"

config :deal_agent, :dispatch_worker_enabled, false

# Store-locator HTTP is exercised with Req.Test in its own integration tests.
config :deal_agent, :carrefour_locator_enabled, false
