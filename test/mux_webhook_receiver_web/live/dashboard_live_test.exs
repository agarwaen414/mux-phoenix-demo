defmodule MuxWebhookReceiverWeb.DashboardLiveTest do
  use MuxWebhookReceiverWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias MuxWebhookReceiver.Workers.ProcessWebhookEvent

  test "lists existing events and assets", %{conn: conn} do
    event = ingest!(event_payload("video.asset.ready", asset_data("asset_list", "ready")))
    :ok = perform_job(ProcessWebhookEvent, %{event_id: event.id})

    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#events", "video.asset.ready")
    assert has_element?(view, "#assets", "asset_list")
    assert has_element?(view, "#assets", "pb_asset_list")
  end

  test "links to the upload page and to each asset", %{conn: conn} do
    {:ok, _asset, :applied} =
      MuxWebhookReceiver.Videos.apply_asset_snapshot(asset_data("asset_link", "ready"), nil)

    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, ~s(a[href="/uploads/new"]))
    assert has_element?(view, ~s(a[href="/assets/asset_link"]))
  end

  test "updates in real time as events arrive and are processed", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    refute has_element?(view, "#assets", "asset_live")

    event = ingest!(event_payload("video.asset.ready", asset_data("asset_live", "ready")))
    assert render(view) =~ event.mux_event_id
    assert has_element?(view, "#events", "pending")

    :ok = perform_job(ProcessWebhookEvent, %{event_id: event.id})

    assert has_element?(view, "#assets", "asset_live")
    assert has_element?(view, "#events-#{event.id}", "processed")
  end
end
