defmodule MuxWebhookReceiver.Videos do
  @moduledoc """
  Mux assets as seen through webhook events.

  ## Out-of-order events

  Mux does not guarantee delivery order, and retries make reordering likely
  (e.g. `video.asset.ready` can arrive before `video.asset.created`). Every
  `video.asset.*` event carries a full snapshot of the asset in `data`, so
  rather than modelling transitions we apply snapshots with a
  **newest-wins** rule:

    * each asset stores `last_event_at`, the Mux `created_at` of the newest
      event applied to it;
    * an event older than that is ignored as stale;
    * on an exact timestamp tie, a terminal status (`ready`/`errored`) wins
      over `preparing`, so status never moves backwards.

  The asset row is locked (`SELECT ... FOR UPDATE`) while deciding, so two
  events for the same asset processed concurrently cannot interleave.

  `video.upload.asset_created` describes the *upload*, not the asset, so it
  only records `upload_id` and never takes part in status ordering.
  """

  import Ecto.Query

  alias MuxWebhookReceiver.Repo
  alias MuxWebhookReceiver.Videos.Asset

  @topic "assets"

  @doc """
  Applies the asset snapshot from a `video.asset.*` event that occurred at
  `occurred_at`. Returns `{:ok, asset, :applied | :stale}`.
  """
  @spec apply_asset_snapshot(map(), DateTime.t() | nil) ::
          {:ok, Asset.t(), :applied | :stale} | {:error, term()}
  def apply_asset_snapshot(%{"id" => mux_asset_id} = data, occurred_at)
      when is_binary(mux_asset_id) do
    Repo.transaction(fn ->
      asset = lock_or_create!(mux_asset_id)

      if newer?(asset, occurred_at, data["status"]) do
        asset |> Asset.snapshot_changeset(data, occurred_at) |> update_or_rollback!()
      else
        {asset, :stale}
      end
    end)
    |> notify()
  end

  def apply_asset_snapshot(_data, _occurred_at), do: {:error, :missing_asset_id}

  @doc """
  Links an asset to the direct upload that created it (from the `data` of a
  `video.upload.asset_created` event, where `data.id` is the upload id).
  """
  @spec link_upload(map()) :: {:ok, Asset.t(), :applied} | {:error, term()}
  def link_upload(%{"id" => upload_id, "asset_id" => mux_asset_id})
      when is_binary(upload_id) and is_binary(mux_asset_id) do
    Repo.transaction(fn ->
      mux_asset_id
      |> lock_or_create!()
      |> Asset.upload_changeset(upload_id)
      |> update_or_rollback!()
    end)
    |> notify()
  end

  def link_upload(_data), do: {:error, :missing_upload_or_asset_id}

  @spec get_asset_by_mux_id(String.t()) :: Asset.t() | nil
  def get_asset_by_mux_id(mux_asset_id), do: Repo.get_by(Asset, mux_asset_id: mux_asset_id)

  @doc "Like `get_asset_by_mux_id/1`, but raises `Ecto.NoResultsError` (a 404) if missing."
  @spec get_asset_by_mux_id!(String.t()) :: Asset.t()
  def get_asset_by_mux_id!(mux_asset_id), do: Repo.get_by!(Asset, mux_asset_id: mux_asset_id)

  @doc "The asset created from a direct upload, once Mux has told us about it."
  @spec get_asset_by_upload_id(String.t()) :: Asset.t() | nil
  def get_asset_by_upload_id(upload_id), do: Repo.get_by(Asset, upload_id: upload_id)

  @doc "Most recently updated assets first."
  @spec list_recent_assets(pos_integer()) :: [Asset.t()]
  def list_recent_assets(limit \\ 50) do
    Asset
    |> order_by(desc: :updated_at, desc: :id)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Subscribes the caller to `{:asset_saved, asset}` messages."
  @spec subscribe() :: :ok | {:error, term()}
  def subscribe, do: Phoenix.PubSub.subscribe(MuxWebhookReceiver.PubSub, @topic)

  # Whichever event arrives first creates the row; later ones lock it.
  defp lock_or_create!(mux_asset_id) do
    Repo.insert!(%Asset{mux_asset_id: mux_asset_id},
      on_conflict: :nothing,
      conflict_target: :mux_asset_id
    )

    Asset
    |> where(mux_asset_id: ^mux_asset_id)
    |> lock("FOR UPDATE")
    |> Repo.one!()
  end

  defp update_or_rollback!(changeset) do
    case Repo.update(changeset) do
      {:ok, asset} -> {asset, :applied}
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp newer?(%Asset{last_event_at: nil}, _occurred_at, _status), do: true
  # Mux always sends created_at; if it is ever missing, only move forward.
  defp newer?(asset, nil, status), do: rank(status) >= rank(asset.status)

  defp newer?(asset, occurred_at, status) do
    case DateTime.compare(occurred_at, asset.last_event_at) do
      :gt -> true
      :eq -> rank(status) >= rank(asset.status)
      :lt -> false
    end
  end

  defp rank(status) when status in [:ready, :errored, "ready", "errored"], do: 1
  defp rank(_status), do: 0

  # Broadcast only after the transaction has committed.
  defp notify({:ok, {asset, outcome}}) do
    if outcome == :applied do
      Phoenix.PubSub.broadcast(MuxWebhookReceiver.PubSub, @topic, {:asset_saved, asset})
    end

    {:ok, asset, outcome}
  end

  defp notify({:error, reason}), do: {:error, reason}
end
