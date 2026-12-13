defmodule MuxWebhookReceiverWeb.AssetLive do
  @moduledoc """
  Shows one asset and plays it with Mux Player once it is ready.

  The page subscribes to asset updates, so an asset that is still
  `preparing` switches to the player as soon as `video.asset.ready` is
  processed, without a reload.
  """

  use MuxWebhookReceiverWeb, :live_view

  alias MuxWebhookReceiver.Videos

  @impl true
  def mount(%{"id" => mux_asset_id}, _session, socket) do
    asset = Videos.get_asset_by_mux_id!(mux_asset_id)

    if connected?(socket), do: Videos.subscribe()

    {:ok, assign(socket, asset: asset, page_title: "Asset #{mux_asset_id}")}
  end

  @impl true
  def handle_info({:asset_saved, %{mux_asset_id: id} = asset}, socket)
      when id == socket.assigns.asset.mux_asset_id do
    {:noreply, assign(socket, :asset, asset)}
  end

  def handle_info({:asset_saved, _other_asset}, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.header>
        <span class="font-mono text-lg">{@asset.mux_asset_id}</span>
        <:subtitle>
          <.link navigate={~p"/"} class="hover:underline">&larr; Back to dashboard</.link>
        </:subtitle>
      </.header>

      <%= cond do %>
        <% playable?(@asset) -> %>
          <%!-- Mux Player is a web component that manages its own DOM; LiveView must not patch it. --%>
          <div id="player-container" phx-update="ignore" class="overflow-hidden rounded-xl bg-black">
            <mux-player
              id="mux-player"
              playback-id={@asset.playback_id}
              metadata-video-title={@asset.mux_asset_id}
              stream-type="on-demand"
              class="block aspect-video w-full"
            >
            </mux-player>
          </div>
        <% @asset.status == :errored -> %>
          <div id="asset-errored" class="rounded-xl bg-error/10 p-6 text-error">
            <p class="font-medium">Mux could not process this video.</p>
            <p :if={@asset.error_message} class="mt-1 text-sm">{@asset.error_message}</p>
          </div>
        <% @asset.status == :ready -> %>
          <div id="asset-unplayable" class="rounded-xl bg-base-200 p-6 text-sm">
            This asset is ready but has no public playback ID, so it can't be played here.
          </div>
        <% true -> %>
          <div
            id="asset-preparing"
            class="flex aspect-video w-full flex-col items-center justify-center gap-2 rounded-xl bg-base-200"
          >
            <.icon name="hero-arrow-path" class="size-8 animate-spin text-base-content/50" />
            <p class="font-medium">Mux is processing this video…</p>
            <p class="text-sm text-base-content/60">
              The player appears automatically when <code>video.asset.ready</code> arrives.
            </p>
          </div>
      <% end %>

      <dl class="grid grid-cols-1 gap-x-6 gap-y-3 text-sm sm:grid-cols-2">
        <.detail label="Status">{@asset.status}</.detail>
        <.detail label="Playback ID">{@asset.playback_id || "—"}</.detail>
        <.detail label="Upload ID">{@asset.upload_id || "—"}</.detail>
        <.detail label="Duration">{format_duration(@asset.duration)}</.detail>
        <.detail label="Aspect ratio">{@asset.aspect_ratio || "—"}</.detail>
        <.detail label="Last event">
          {if @asset.last_event_at,
            do: Calendar.strftime(@asset.last_event_at, "%Y-%m-%d %H:%M:%S UTC"),
            else: "—"}
        </.detail>
      </dl>
    </Layouts.app>
    """
  end

  attr :label, :string, required: true
  slot :inner_block, required: true

  defp detail(assigns) do
    ~H"""
    <div>
      <dt class="text-base-content/60">{@label}</dt>
      <dd class="font-mono">{render_slot(@inner_block)}</dd>
    </div>
    """
  end

  # Only public playback IDs can be played without a signed token.
  defp playable?(asset) do
    asset.status == :ready and is_binary(asset.playback_id) and
      asset.playback_policy == "public"
  end

  defp format_duration(nil), do: "—"
  defp format_duration(seconds), do: "#{Float.round(seconds * 1.0, 1)} s"
end
