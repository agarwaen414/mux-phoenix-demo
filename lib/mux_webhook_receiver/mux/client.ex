defmodule MuxWebhookReceiver.Mux.Client do
  @moduledoc """
  The subset of the Mux API this app uses.

  Callers go through this module, which delegates to the configured
  implementation:

      config :mux_webhook_receiver, :mux_client, MuxWebhookReceiver.Mux.HTTPClient

  Tests swap in a Mox mock (`MuxWebhookReceiver.Mux.ClientMock`) so nothing
  above this boundary needs network access or real credentials.
  """

  @typedoc "A Mux Direct Upload: `url` is where the browser sends the file."
  @type direct_upload :: %{id: String.t(), url: String.t(), status: String.t()}

  @doc """
  Creates a Direct Upload (`POST /video/v1/uploads`).

  Options:

    * `:cors_origin` (required) - the browser origin allowed to upload to
      the returned URL.
  """
  @callback create_direct_upload(opts :: keyword()) :: {:ok, direct_upload()} | {:error, term()}

  @spec create_direct_upload(keyword()) :: {:ok, direct_upload()} | {:error, term()}
  def create_direct_upload(opts), do: impl().create_direct_upload(opts)

  defp impl do
    Application.get_env(:mux_webhook_receiver, :mux_client, MuxWebhookReceiver.Mux.HTTPClient)
  end
end
