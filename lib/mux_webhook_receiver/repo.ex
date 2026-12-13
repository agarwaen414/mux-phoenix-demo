defmodule MuxWebhookReceiver.Repo do
  use Ecto.Repo,
    otp_app: :mux_webhook_receiver,
    adapter: Ecto.Adapters.Postgres
end
