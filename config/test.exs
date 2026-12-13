import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :mux_webhook_receiver, MuxWebhookReceiver.Repo,
  username: System.get_env("PGUSER", "postgres"),
  password: System.get_env("PGPASSWORD", "postgres"),
  hostname: System.get_env("PGHOST", "localhost"),
  database: "mux_webhook_receiver_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :mux_webhook_receiver, MuxWebhookReceiverWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "4h6EUVSFDRE/wL219EXMpWWxaj90B9IvYw+ni4fr+UPibgiG3MH5poRYaXdEiX0D",
  server: false

# Jobs are inserted but never run automatically; tests drive them explicitly
# with Oban.Testing.perform_job/3 or drain_jobs.
config :mux_webhook_receiver, Oban, testing: :manual

# Fixed, fake credentials so tests can produce valid signatures. HTTP calls
# made by Mux.HTTPClient are routed to a Req.Test stub instead of the network.
config :mux_webhook_receiver, :mux,
  token_id: "test_token_id",
  token_secret: "test_token_secret",
  webhook_secret: "test_webhook_secret",
  webhook_tolerance_seconds: 300,
  req_options: [plug: {Req.Test, MuxWebhookReceiver.Mux.HTTPClient}, retry: false]

# Everything else talks to the Mux API through a Mox mock.
config :mux_webhook_receiver, :mux_client, MuxWebhookReceiver.Mux.ClientMock

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
