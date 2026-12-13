defmodule MuxWebhookReceiverWeb.Router do
  use MuxWebhookReceiverWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {MuxWebhookReceiverWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  # No session, CSRF or content negotiation: webhooks are authenticated by
  # their HMAC signature instead.
  pipeline :mux_webhook do
    plug MuxWebhookReceiverWeb.Plugs.VerifyMuxSignature
  end

  scope "/", MuxWebhookReceiverWeb do
    pipe_through :browser

    live "/", DashboardLive, :index
    live "/uploads/new", UploadLive, :new
    live "/assets/:id", AssetLive, :show
  end

  scope "/webhooks", MuxWebhookReceiverWeb do
    pipe_through :mux_webhook

    post "/mux", MuxWebhookController, :create
  end
end
