defmodule MuxWebhookReceiver.VideosTest do
  use MuxWebhookReceiver.DataCase, async: true

  alias MuxWebhookReceiver.Videos
  alias MuxWebhookReceiver.Workers.ProcessWebhookEvent

  @t0 ~U[2026-12-13 12:00:00.000000Z]

  # Ingest and process each event in the given (delivery) order.
  defp deliver(payloads) do
    for payload <- payloads do
      event = ingest!(payload)
      :ok = perform_job(ProcessWebhookEvent, %{event_id: event.id})
    end

    :ok
  end

  defp at(seconds), do: DateTime.add(@t0, seconds)

  defp created(id, t),
    do: event_payload("video.asset.created", asset_data(id, "preparing"), created_at: at(t))

  defp ready(id, t),
    do: event_payload("video.asset.ready", asset_data(id, "ready"), created_at: at(t))

  defp errored(id, t),
    do: event_payload("video.asset.errored", asset_data(id, "errored"), created_at: at(t))

  defp uploaded(upload_id, asset_id, t),
    do:
      event_payload("video.upload.asset_created", upload_data(upload_id, asset_id),
        created_at: at(t)
      )

  describe "out-of-order delivery" do
    test "in order: created then ready ends ready" do
      deliver([created("a", 0), ready("a", 10)])
      assert %{status: :ready, last_event_at: last} = Videos.get_asset_by_mux_id("a")
      assert last == at(10)
    end

    test "ready arriving before created still ends ready" do
      deliver([ready("a", 10), created("a", 0)])

      asset = Videos.get_asset_by_mux_id("a")
      assert asset.status == :ready
      assert asset.playback_id == "pb_a"
      assert asset.last_event_at == at(10)
    end

    test "errored arriving before created still ends errored" do
      deliver([errored("a", 10), created("a", 0)])
      assert %{status: :errored} = Videos.get_asset_by_mux_id("a")
    end

    test "on a timestamp tie, a terminal status beats preparing" do
      deliver([ready("a", 0), created("a", 0)])
      assert %{status: :ready} = Videos.get_asset_by_mux_id("a")
    end

    test "the upload event can arrive first, last, or in between" do
      for {order, n} <- [
            {[:upload, :created, :ready], 1},
            {[:created, :ready, :upload], 2},
            {[:ready, :upload, :created], 3}
          ] do
        asset_id = "asset_#{n}"

        events = %{
          upload: uploaded("up_#{n}", asset_id, 1),
          created: created(asset_id, 0),
          ready: ready(asset_id, 10)
        }

        deliver(Enum.map(order, &events[&1]))

        assert %{status: :ready, upload_id: upload_id, playback_id: playback_id} =
                 Videos.get_asset_by_mux_id(asset_id),
               "order #{inspect(order)}"

        assert upload_id == "up_#{n}"
        assert playback_id == "pb_#{asset_id}"
      end
    end

    test "a stale snapshot without playback ids does not erase a known playback id" do
      deliver([ready("a", 10)])

      stale =
        event_payload(
          "video.asset.created",
          asset_data("a", "preparing", %{"playback_ids" => nil}),
          created_at: at(20)
        )

      deliver([stale])

      assert %{playback_id: "pb_a"} = Videos.get_asset_by_mux_id("a")
    end
  end

  test "apply_asset_snapshot/2 reports stale events" do
    assert {:ok, _asset, :applied} = Videos.apply_asset_snapshot(asset_data("a", "ready"), at(10))
    assert {:ok, asset, :stale} = Videos.apply_asset_snapshot(asset_data("a", "preparing"), at(0))
    assert asset.status == :ready
  end

  # Mux always sends `created_at`, but if an event ever lacks it there is no
  # timestamp to compare, so the event may only keep or advance the status.
  describe "events without a timestamp, for an asset that has one" do
    test "cannot move a ready asset back to preparing" do
      {:ok, _asset, :applied} = Videos.apply_asset_snapshot(asset_data("a", "ready"), at(10))

      assert {:ok, asset, :stale} =
               Videos.apply_asset_snapshot(asset_data("a", "preparing"), nil)

      assert asset.status == :ready
      assert asset.last_event_at == at(10)
    end

    test "can move a preparing asset forward, keeping the last known timestamp" do
      {:ok, _asset, :applied} =
        Videos.apply_asset_snapshot(asset_data("a", "preparing", %{"playback_ids" => nil}), at(0))

      assert {:ok, asset, :applied} = Videos.apply_asset_snapshot(asset_data("a", "ready"), nil)

      assert asset.status == :ready
      assert asset.playback_id == "pb_a"
      assert asset.last_event_at == at(0)
    end

    test "can replace a terminal status with another terminal status" do
      {:ok, _asset, :applied} = Videos.apply_asset_snapshot(asset_data("a", "ready"), at(10))

      assert {:ok, asset, :applied} = Videos.apply_asset_snapshot(asset_data("a", "errored"), nil)
      assert asset.status == :errored
    end

    test "through the webhook pipeline, a payload without created_at is handled the same way" do
      deliver([ready("a", 10)])

      stale = Map.delete(created("a", 0), "created_at")
      deliver([stale])

      assert %{status: :ready, last_event_at: last} = Videos.get_asset_by_mux_id("a")
      assert last == at(10)
    end
  end

  describe "link_upload/1 errors" do
    # PubSub is shared with concurrently running tests, so each test uses
    # unique ids and only asserts about broadcasts for its own asset.
    setup do
      n = System.unique_integer([:positive])
      Videos.subscribe()
      %{upload_id: "upload_err_#{n}", asset_id: "asset_err_#{n}"}
    end

    test "rejects data without an upload id or asset id", %{
      upload_id: upload_id,
      asset_id: asset_id
    } do
      for data <- [
            %{"id" => upload_id},
            %{"asset_id" => asset_id},
            %{"id" => upload_id, "asset_id" => nil},
            %{"id" => nil, "asset_id" => asset_id},
            %{"id" => 123, "asset_id" => asset_id},
            %{}
          ] do
        assert Videos.link_upload(data) == {:error, :missing_upload_or_asset_id},
               "expected #{inspect(data)} to be rejected"
      end

      assert Videos.get_asset_by_mux_id(asset_id) == nil
      refute_received {:asset_saved, %{mux_asset_id: ^asset_id}}
    end

    test "an empty upload id fails validation and rolls back the new asset row",
         %{asset_id: asset_id} do
      assert {:error, %Ecto.Changeset{} = changeset} =
               Videos.link_upload(upload_data("", asset_id))

      assert {"can't be blank", _} = changeset.errors[:upload_id]

      # lock_or_create!/1 inserted a placeholder row inside the transaction;
      # the rollback must remove it, and nothing is broadcast.
      assert Videos.get_asset_by_mux_id(asset_id) == nil
      refute_received {:asset_saved, %{mux_asset_id: ^asset_id}}
    end

    test "a failed link leaves an existing asset unchanged",
         %{upload_id: upload_id, asset_id: asset_id} do
      {:ok, asset, :applied} = Videos.link_upload(upload_data(upload_id, asset_id))
      assert_received {:asset_saved, %{mux_asset_id: ^asset_id}}

      assert {:error, %Ecto.Changeset{}} = Videos.link_upload(upload_data("", asset_id))

      assert Videos.get_asset_by_mux_id(asset_id) == asset
      refute_received {:asset_saved, %{mux_asset_id: ^asset_id}}
    end
  end
end
