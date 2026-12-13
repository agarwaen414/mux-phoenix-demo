defmodule MuxWebhookReceiver.Webhooks.Handler do
  @moduledoc """
  Applies a stored webhook event to the rest of the system, by event type.

  Handlers must be idempotent: a job can be retried after partially
  succeeding, and Mux itself may send the same change in more than one event.
  """

  alias MuxWebhookReceiver.Videos
  alias MuxWebhookReceiver.Webhooks.Event

  @asset_events ~w(video.asset.created video.asset.ready video.asset.errored)

  @doc """
  Returns `{:ok, :processed}` when the event changed (or confirmed) local
  state, `{:ok, :skipped}` for event types we don't act on, or
  `{:error, reason}` to have the job retried.
  """
  @spec handle(Event.t()) :: {:ok, :processed | :skipped} | {:error, term()}
  def handle(%Event{type: type, payload: payload} = event) when type in @asset_events do
    with {:ok, _asset, _applied_or_stale} <-
           Videos.apply_asset_snapshot(payload["data"] || %{}, event.occurred_at) do
      {:ok, :processed}
    end
  end

  def handle(%Event{type: "video.upload.asset_created", payload: payload}) do
    with {:ok, _asset, _applied} <- Videos.link_upload(payload["data"] || %{}) do
      {:ok, :processed}
    end
  end

  def handle(%Event{}), do: {:ok, :skipped}
end
