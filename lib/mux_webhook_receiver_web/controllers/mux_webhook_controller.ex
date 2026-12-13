defmodule MuxWebhookReceiverWeb.MuxWebhookController do
  @moduledoc """
  Receives Mux webhooks. By the time a request gets here its signature has
  been verified by `MuxWebhookReceiverWeb.Plugs.VerifyMuxSignature`.

  The controller only persists the event and enqueues a job, then responds.
  Mux times out after a few seconds and retries non-2xx responses, so all real
  work happens asynchronously in `MuxWebhookReceiver.Workers.ProcessWebhookEvent`.
  """

  use MuxWebhookReceiverWeb, :controller

  require Logger

  alias MuxWebhookReceiver.Webhooks

  def create(conn, params) do
    case Webhooks.ingest_event(params) do
      {:ok, outcome, event} ->
        Logger.info("Mux webhook #{event.mux_event_id} (#{event.type}): #{outcome}")
        json(conn, %{status: outcome})

      {:error, %Ecto.Changeset{} = changeset} ->
        # Signed by Mux but not a shape we understand; retrying won't help.
        Logger.warning("Unprocessable Mux webhook: #{inspect(changeset.errors)}")

        conn
        |> put_status(:bad_request)
        |> json(%{error: "invalid event payload"})
    end
  end
end
