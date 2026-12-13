defmodule MuxWebhookReceiver.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      MuxWebhookReceiverWeb.Telemetry,
      MuxWebhookReceiver.Repo,
      {DNSCluster,
       query: Application.get_env(:mux_webhook_receiver, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: MuxWebhookReceiver.PubSub},
      {Oban, Application.fetch_env!(:mux_webhook_receiver, Oban)},
      MuxWebhookReceiverWeb.Endpoint
    ]

    opts = [strategy: :one_for_one, name: MuxWebhookReceiver.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @impl true
  def config_change(changed, _new, removed) do
    MuxWebhookReceiverWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
