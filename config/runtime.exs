import Config
import Dotenvy

# In dev, settings are read from a git-ignored `dev.env` file in the project
# root (copy .env.example), so secrets never have to be exported into your
# shell. The file is deliberately not named `.env`: the Mux CLI loads `.env`
# from the current directory, and its MUX_TOKEN_ID/MUX_TOKEN_SECRET would
# override the CLI's own login.
# Real environment variables are listed last, so they still take precedence.
# Other environments read only real environment variables.
env_files = if config_env() == :dev, do: [Path.expand("../dev.env", __DIR__)], else: []
source!(env_files ++ [System.get_env()])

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
#     PHX_SERVER=true bin/mux_webhook_receiver start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :mux_webhook_receiver, MuxWebhookReceiverWeb.Endpoint, server: true
end

config :mux_webhook_receiver, MuxWebhookReceiverWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4000"))]

# Mux credentials always come from the environment (see .env.example) and
# are never committed. The test environment uses fixed fakes from test.exs.
if config_env() != :test do
  config :mux_webhook_receiver, :mux,
    token_id: env!("MUX_TOKEN_ID", :string?, nil),
    token_secret: env!("MUX_TOKEN_SECRET", :string?, nil),
    webhook_secret: env!("MUX_WEBHOOK_SECRET", :string?, nil),
    webhook_tolerance_seconds: env!("MUX_WEBHOOK_TOLERANCE_SECONDS", :integer?, nil) || 300
end

if config_env() == :dev do
  config :mux_webhook_receiver, MuxWebhookReceiver.Repo,
    username: env!("PGUSER", :string?, nil) || "postgres",
    password: env!("PGPASSWORD", :string?, nil) || "postgres",
    hostname: env!("PGHOST", :string?, nil) || "localhost"

  # Reload browser tabs when matching files change.
  config :mux_webhook_receiver, MuxWebhookReceiverWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/mux_webhook_receiver_web/router\.ex$"E,
        ~r"lib/mux_webhook_receiver_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :mux_webhook_receiver, MuxWebhookReceiver.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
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

  host = System.get_env("PHX_HOST") || "example.com"

  config :mux_webhook_receiver, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :mux_webhook_receiver, MuxWebhookReceiverWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :mux_webhook_receiver, MuxWebhookReceiverWeb.Endpoint,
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
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :mux_webhook_receiver, MuxWebhookReceiverWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end
