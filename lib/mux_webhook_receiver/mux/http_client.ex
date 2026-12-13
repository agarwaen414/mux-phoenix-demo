defmodule MuxWebhookReceiver.Mux.HTTPClient do
  @moduledoc """
  `MuxWebhookReceiver.Mux.Client` implementation backed by the Mux REST API,
  using `Req`.

  Credentials come from `MUX_TOKEN_ID`/`MUX_TOKEN_SECRET` (see
  `config/runtime.exs`). The token needs Mux Video Read + Write.
  """

  @behaviour MuxWebhookReceiver.Mux.Client

  require Logger

  @base_url "https://api.mux.com"

  @impl true
  def create_direct_upload(opts) do
    cors_origin = Keyword.fetch!(opts, :cors_origin)

    body = %{
      cors_origin: cors_origin,
      new_asset_settings: %{
        playback_policies: ["public"],
        # The cheapest tier; plenty for a demo.
        video_quality: "basic"
      }
    }

    # Creating an upload is not idempotent, so Req's default retry policy
    # (which only retries safe methods like GET) is what we want here.
    with {:ok, req} <- new() do
      req
      |> Req.post(url: "/video/v1/uploads", json: body)
      |> handle_response()
    end
  end

  defp handle_response({:ok, %Req.Response{status: status, body: %{"data" => data}}})
       when status in 200..299 do
    {:ok, %{id: data["id"], url: data["url"], status: data["status"]}}
  end

  defp handle_response({:ok, %Req.Response{status: status, body: body}}) do
    Logger.warning("Mux API returned HTTP #{status}: #{inspect(body)}")
    {:error, {:http_error, status, body}}
  end

  defp handle_response({:error, exception}) do
    Logger.warning("Mux API request failed: #{Exception.message(exception)}")
    {:error, exception}
  end

  defp new do
    config = Application.get_env(:mux_webhook_receiver, :mux, [])

    case {config[:token_id], config[:token_secret]} do
      {id, secret} when id in [nil, ""] or secret in [nil, ""] ->
        {:error, :missing_credentials}

      {id, secret} ->
        req =
          Req.new(
            base_url: Keyword.get(config, :api_base_url, @base_url),
            auth: {:basic, "#{id}:#{secret}"}
          )
          # Lets tests route requests to a Req.Test stub (see config/test.exs).
          |> Req.merge(Keyword.get(config, :req_options, []))

        {:ok, req}
    end
  end
end
