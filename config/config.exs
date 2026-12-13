# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :mux_webhook_receiver,
  ecto_repos: [MuxWebhookReceiver.Repo],
  generators: [timestamp_type: :utc_datetime]

# Background jobs. Webhook events are processed in their own queue so a burst
# of deliveries cannot starve other work (and vice versa).
config :mux_webhook_receiver, Oban,
  engine: Oban.Engines.Basic,
  repo: MuxWebhookReceiver.Repo,
  queues: [webhooks: 10],
  plugins: [{Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 7}]

# Mux integration. Secrets are read from the environment in runtime.exs;
# only non-secret defaults live here.
config :mux_webhook_receiver, :mux,
  # Max age (in seconds) of a webhook's signed timestamp before it is
  # rejected as a possible replay. Mux's SDKs default to 5 minutes.
  webhook_tolerance_seconds: 300

# Configure the endpoint
config :mux_webhook_receiver, MuxWebhookReceiverWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: MuxWebhookReceiverWeb.ErrorHTML, json: MuxWebhookReceiverWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: MuxWebhookReceiver.PubSub,
  live_view: [signing_salt: "EyoKHghe"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  mux_webhook_receiver: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  mux_webhook_receiver: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
