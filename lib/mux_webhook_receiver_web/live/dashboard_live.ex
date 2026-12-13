defmodule MuxWebhookReceiverWeb.DashboardLive do
  @moduledoc """
  Live view of recently received webhook events and the assets they built.

  Both lists are LiveView streams: the server holds no copy of the rows, and
  PubSub messages insert or update single rows in place.
  """

  use MuxWebhookReceiverWeb, :live_view

  alias MuxWebhookReceiver.{Videos, Webhooks}

  @limit 50

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Webhooks.subscribe()
      Videos.subscribe()
    end

    {:ok,
     socket
     |> assign(:page_title, "Dashboard")
     |> stream(:events, Webhooks.list_recent_events(@limit), limit: @limit)
     |> stream(:assets, Videos.list_recent_assets(@limit), limit: @limit)}
  end

  @impl true
  def handle_info({:event_saved, event}, socket) do
    {:noreply, stream_insert(socket, :events, event, at: 0, limit: @limit)}
  end

  def handle_info({:asset_saved, asset}, socket) do
    {:noreply, stream_insert(socket, :assets, asset, at: 0, limit: @limit)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <section>
        <.header>
          Assets
          <:subtitle>Current state of each Mux asset, built from webhook events.</:subtitle>
          <:actions>
            <.button navigate={~p"/uploads/new"} variant="primary">
              <.icon name="hero-arrow-up-tray" class="size-4" /> Upload a video
            </.button>
          </:actions>
        </.header>

        <.table id="assets" rows={@streams.assets}>
          <:col :let={{_id, asset}} label="Asset ID">
            <.link
              navigate={~p"/assets/#{asset.mux_asset_id}"}
              class="font-mono text-xs text-primary hover:underline"
            >
              {asset.mux_asset_id}
            </.link>
          </:col>
          <:col :let={{_id, asset}} label="Status">
            <.status_badge status={asset.status} />
            <p :if={asset.error_message} class="mt-1 text-xs text-error">{asset.error_message}</p>
          </:col>
          <:col :let={{_id, asset}} label="Playback ID">
            <span class="font-mono text-xs">{asset.playback_id || "—"}</span>
          </:col>
          <:col :let={{_id, asset}} label="Upload ID">
            <span class="font-mono text-xs">{asset.upload_id || "—"}</span>
          </:col>
          <:col :let={{_id, asset}} label="Updated">
            <.timestamp at={asset.updated_at} />
          </:col>
        </.table>
      </section>

      <section>
        <.header>
          Recent webhook events
          <:subtitle>Newest first. Updates live as events arrive and are processed.</:subtitle>
        </.header>

        <.table id="events" rows={@streams.events}>
          <:col :let={{_id, event}} label="Received">
            <.timestamp at={event.received_at} />
          </:col>
          <:col :let={{_id, event}} label="Type">
            <span class="font-mono text-xs">{event.type}</span>
          </:col>
          <:col :let={{_id, event}} label="Object">
            <span class="font-mono text-xs">{event.object_id || "—"}</span>
          </:col>
          <:col :let={{_id, event}} label="Status">
            <.status_badge status={event.status} />
            <p :if={event.last_error} class="mt-1 max-w-xs truncate text-xs text-error">
              {event.last_error}
            </p>
          </:col>
          <:col :let={{_id, event}} label="Event ID">
            <span class="font-mono text-xs text-base-content/60">{event.mux_event_id}</span>
          </:col>
        </.table>
      </section>
    </Layouts.app>
    """
  end

  attr :status, :atom, required: true

  defp status_badge(assigns) do
    ~H"""
    <span class={[
      "inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium",
      badge_class(@status)
    ]}>
      {@status}
    </span>
    """
  end

  defp badge_class(status) when status in [:ready, :processed], do: "bg-success/15 text-success"
  defp badge_class(status) when status in [:errored, :failed], do: "bg-error/15 text-error"
  defp badge_class(:skipped), do: "bg-base-300 text-base-content/70"
  defp badge_class(_pending_or_preparing), do: "bg-warning/15 text-warning"

  attr :at, DateTime, required: true

  defp timestamp(assigns) do
    ~H"""
    <time datetime={DateTime.to_iso8601(@at)} class="whitespace-nowrap text-xs">
      {Calendar.strftime(@at, "%Y-%m-%d %H:%M:%S")} UTC
    </time>
    """
  end
end
