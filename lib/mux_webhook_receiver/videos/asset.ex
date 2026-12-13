defmodule MuxWebhookReceiver.Videos.Asset do
  @moduledoc """
  Local projection of a Mux asset, kept up to date from webhook events.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "assets" do
    field :mux_asset_id, :string
    field :status, Ecto.Enum, values: [:preparing, :ready, :errored], default: :preparing
    field :playback_id, :string
    field :playback_policy, :string
    field :upload_id, :string
    field :duration, :float
    field :aspect_ratio, :string
    field :error_message, :string
    field :last_event_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end

  @doc """
  Applies an asset snapshot (the `data` of a `video.asset.*` event).

  Fields missing from the snapshot keep their current values, so a sparse
  payload never erases information we already have.
  """
  @spec snapshot_changeset(t(), map(), DateTime.t() | nil) :: Ecto.Changeset.t()
  def snapshot_changeset(asset, data, occurred_at) do
    attrs =
      %{
        status: data["status"],
        duration: data["duration"],
        aspect_ratio: data["aspect_ratio"],
        upload_id: data["upload_id"],
        error_message: format_errors(data["errors"]),
        last_event_at: occurred_at || asset.last_event_at
      }
      |> Map.merge(playback_attrs(data["playback_ids"]))
      |> Map.reject(fn {_key, value} -> is_nil(value) end)

    asset
    |> cast(attrs, [
      :status,
      :duration,
      :aspect_ratio,
      :upload_id,
      :error_message,
      :last_event_at,
      :playback_id,
      :playback_policy
    ])
    |> validate_required([:mux_asset_id, :status])
  end

  @doc "Records which direct upload produced this asset."
  @spec upload_changeset(t(), String.t()) :: Ecto.Changeset.t()
  def upload_changeset(asset, upload_id) do
    asset
    |> cast(%{upload_id: upload_id}, [:upload_id])
    |> validate_required([:upload_id])
  end

  # Prefer a public playback ID: it is the one a player can use directly.
  defp playback_attrs([_ | _] = playback_ids) do
    playback = Enum.find(playback_ids, hd(playback_ids), &(&1["policy"] == "public"))
    %{playback_id: playback["id"], playback_policy: playback["policy"]}
  end

  defp playback_attrs(_), do: %{}

  defp format_errors(%{} = errors) do
    [errors["type"] | List.wrap(errors["messages"])]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(": ")
  end

  defp format_errors(_), do: nil
end
