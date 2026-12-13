defmodule MuxWebhookReceiverWeb.Plugs.VerifyMuxSignature do
  @moduledoc """
  Rejects requests whose `Mux-Signature` header does not match the raw body.

  Runs before the controller so unauthenticated payloads are never stored or
  processed. Failures get a `401` with a generic body (the specific reason is
  logged, not returned, so callers learn nothing useful from probing).
  """

  @behaviour Plug

  import Plug.Conn

  require Logger

  alias MuxWebhookReceiver.Mux.WebhookSignature
  alias MuxWebhookReceiverWeb.Plugs.CacheRawBody

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    config = Application.get_env(:mux_webhook_receiver, :mux, [])
    header = conn |> get_req_header("mux-signature") |> List.first()

    with {:ok, raw_body, conn} <- CacheRawBody.fetch_raw_body(conn),
         :ok <-
           WebhookSignature.verify(raw_body, header, config[:webhook_secret],
             tolerance: Keyword.get(config, :webhook_tolerance_seconds, 300)
           ) do
      conn
    else
      {:error, :missing_secret} ->
        # Fail closed: without a secret we cannot authenticate anything.
        Logger.error("MUX_WEBHOOK_SECRET is not configured; rejecting Mux webhook")
        reject(conn, 500, "webhook receiver misconfigured")

      {:error, reason} ->
        Logger.warning("Rejected Mux webhook: #{inspect(reason)}")
        reject(conn, 401, "invalid signature")
    end
  end

  defp reject(conn, status, message) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(%{error: message}))
    |> halt()
  end
end
