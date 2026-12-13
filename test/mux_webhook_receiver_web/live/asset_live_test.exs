defmodule MuxWebhookReceiverWeb.AssetLiveTest do
  use MuxWebhookReceiverWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias MuxWebhookReceiver.Videos

  @t0 ~U[2026-12-13 12:00:00.000000Z]

  test "plays a ready asset with Mux Player", %{conn: conn} do
    {:ok, _asset, :applied} = Videos.apply_asset_snapshot(asset_data("a1", "ready"), @t0)

    {:ok, view, _html} = live(conn, ~p"/assets/a1")

    assert has_element?(view, ~s(mux-player[playback-id="pb_a1"]))
    # LiveView must leave the web component alone once it is mounted.
    assert has_element?(view, ~s(#player-container[phx-update="ignore"]))
  end

  test "shows processing, then switches to the player when the asset becomes ready",
       %{conn: conn} do
    {:ok, _asset, :applied} =
      Videos.apply_asset_snapshot(asset_data("a2", "preparing", %{"playback_ids" => nil}), @t0)

    {:ok, view, _html} = live(conn, ~p"/assets/a2")
    assert has_element?(view, "#asset-preparing")
    refute has_element?(view, "mux-player")

    {:ok, _asset, :applied} =
      Videos.apply_asset_snapshot(asset_data("a2", "ready"), DateTime.add(@t0, 10))

    assert has_element?(view, ~s(mux-player[playback-id="pb_a2"]))
    refute has_element?(view, "#asset-preparing")
  end

  test "ignores updates to other assets", %{conn: conn} do
    {:ok, _asset, :applied} =
      Videos.apply_asset_snapshot(asset_data("a3", "preparing", %{"playback_ids" => nil}), @t0)

    {:ok, view, _html} = live(conn, ~p"/assets/a3")
    {:ok, _asset, :applied} = Videos.apply_asset_snapshot(asset_data("other", "ready"), @t0)

    assert has_element?(view, "#asset-preparing")
  end

  test "shows Mux's error for an errored asset", %{conn: conn} do
    data =
      asset_data("a4", "errored", %{
        "playback_ids" => nil,
        "errors" => %{"type" => "invalid_input", "messages" => ["File is not a video."]}
      })

    {:ok, _asset, :applied} = Videos.apply_asset_snapshot(data, @t0)

    {:ok, view, _html} = live(conn, ~p"/assets/a4")
    assert has_element?(view, "#asset-errored", "File is not a video.")
  end

  test "does not try to play a signed playback ID", %{conn: conn} do
    data = asset_data("a5", "ready", %{"playback_ids" => [%{"id" => "pb", "policy" => "signed"}]})
    {:ok, _asset, :applied} = Videos.apply_asset_snapshot(data, @t0)

    {:ok, view, _html} = live(conn, ~p"/assets/a5")
    assert has_element?(view, "#asset-unplayable")
    refute has_element?(view, "mux-player")
  end

  test "unknown assets are a 404", %{conn: conn} do
    assert_raise Ecto.NoResultsError, fn -> live(conn, ~p"/assets/nope") end
  end
end
