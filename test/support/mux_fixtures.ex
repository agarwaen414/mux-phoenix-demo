defmodule MuxWebhookReceiver.MuxFixtures do
  @moduledoc """
  Builders for Mux webhook payloads, shaped like the examples in
  https://www.mux.com/docs/core/listen-for-webhooks and the webhook spec.
  """

  alias MuxWebhookReceiver.Webhooks

  @doc "A full webhook envelope. `data` is the resource snapshot."
  def event_payload(type, data, opts \\ []) do
    object_type = if String.starts_with?(type, "video.upload."), do: "upload", else: "asset"

    %{
      "id" => Keyword.get_lazy(opts, :id, &Ecto.UUID.generate/0),
      "type" => type,
      "created_at" => opts |> Keyword.get(:created_at, ~U[2026-12-13 12:00:00.000Z]) |> iso8601(),
      "object" => %{"type" => object_type, "id" => data["id"]},
      "environment" => %{"name" => "Test", "id" => "j0863n"},
      "data" => data,
      "accessor_source" => nil,
      "accessor" => nil,
      "request_id" => nil
    }
  end

  @doc "The `data` of a `video.asset.*` event."
  def asset_data(asset_id, status, extra \\ %{}) do
    Map.merge(
      %{
        "id" => asset_id,
        "status" => status,
        "created_at" => "1702468800",
        "playback_ids" => [%{"id" => "pb_#{asset_id}", "policy" => "public"}],
        "max_resolution_tier" => "1080p",
        "encoding_tier" => "baseline",
        "master_access" => "none",
        "progress" => %{"state" => status}
      },
      extra
    )
  end

  @doc "The `data` of a `video.upload.asset_created` event (an Upload object)."
  def upload_data(upload_id, asset_id) do
    %{
      "id" => upload_id,
      "asset_id" => asset_id,
      "status" => "asset_created",
      "timeout" => 3600,
      "cors_origin" => "*"
    }
  end

  @doc "Ingests a payload as if it had arrived over HTTP."
  def ingest!(payload) do
    {:ok, _outcome, event} = Webhooks.ingest_event(payload)
    event
  end

  defp iso8601(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
  defp iso8601(string) when is_binary(string), do: string
end
