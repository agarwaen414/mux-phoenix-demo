defmodule MuxWebhookReceiver.Workers.ProcessWebhookEventTest do
  use MuxWebhookReceiver.DataCase, async: true

  # Rejections and failures are logged by design; keep test output clean.
  @moduletag :capture_log

  alias MuxWebhookReceiver.{Videos, Webhooks}
  alias MuxWebhookReceiver.Workers.ProcessWebhookEvent

  defp run(event, opts \\ []), do: perform_job(ProcessWebhookEvent, %{event_id: event.id}, opts)

  test "processes an asset event: updates the asset and marks the event processed" do
    Videos.subscribe()
    Webhooks.subscribe()

    event =
      ingest!(
        event_payload("video.asset.ready", asset_data("asset_1", "ready", %{"duration" => 12.5}))
      )

    assert :ok = run(event)

    asset = Videos.get_asset_by_mux_id("asset_1")
    assert asset.status == :ready
    assert asset.playback_id == "pb_asset_1"
    assert asset.playback_policy == "public"
    assert asset.duration == 12.5

    event = Webhooks.get_event(event.id)
    assert event.status == :processed
    assert event.processed_at
    assert event.last_error == nil

    assert_received {:asset_saved, %{mux_asset_id: "asset_1"}}
    assert_received {:event_saved, %{id: id, status: :processed}} when id == event.id
  end

  test "records the error from video.asset.errored" do
    data =
      asset_data("asset_err", "errored", %{
        "playback_ids" => nil,
        "errors" => %{"type" => "invalid_input", "messages" => ["File is not a video."]}
      })

    event = ingest!(event_payload("video.asset.errored", data))
    assert :ok = run(event)

    asset = Videos.get_asset_by_mux_id("asset_err")
    assert asset.status == :errored
    assert asset.error_message == "invalid_input: File is not a video."
    assert asset.playback_id == nil
  end

  test "links the upload from video.upload.asset_created" do
    event =
      ingest!(event_payload("video.upload.asset_created", upload_data("upload_1", "asset_up")))

    assert :ok = run(event)

    assert %{upload_id: "upload_1", status: :preparing} = Videos.get_asset_by_mux_id("asset_up")
    assert Webhooks.get_event(event.id).status == :processed
  end

  test "event types we don't handle are marked skipped" do
    event = ingest!(event_payload("video.asset.track.ready", %{"id" => "track_1"}))

    assert :ok = run(event)
    assert %{status: :skipped, processed_at: %DateTime{}} = Webhooks.get_event(event.id)
  end

  test "an already-processed event is not processed again" do
    event = ingest!(event_payload("video.asset.ready", asset_data("asset_1", "ready")))
    assert :ok = run(event)
    first = Videos.get_asset_by_mux_id("asset_1")

    assert :ok = run(event)
    assert Videos.get_asset_by_mux_id("asset_1").updated_at == first.updated_at
  end

  test "failures return an error (so Oban retries) and are recorded on the event" do
    # An asset event whose data has no id cannot be applied.
    event = ingest!(event_payload("video.asset.ready", %{"status" => "ready"}))

    assert {:error, :missing_asset_id} = run(event, attempt: 1)

    assert %{status: :pending, last_error: ":missing_asset_id"} = Webhooks.get_event(event.id)
  end

  test "the event is marked failed once retries are exhausted" do
    event = ingest!(event_payload("video.asset.ready", %{"status" => "ready"}))

    assert {:error, _reason} = run(event, attempt: 10, max_attempts: 10)
    assert %{status: :failed} = Webhooks.get_event(event.id)
  end

  test "an invalid status from Mux is a recorded failure, not a crash" do
    event = ingest!(event_payload("video.asset.ready", asset_data("asset_x", "exploded")))

    assert {:error, %Ecto.Changeset{}} = run(event)
    assert Webhooks.get_event(event.id).last_error =~ "invalid data"
  end

  test "a job for an event that no longer exists is cancelled" do
    assert {:cancel, :event_not_found} = perform_job(ProcessWebhookEvent, %{event_id: -1})
  end

  test "jobs run on the webhooks queue with retries" do
    event = ingest!(event_payload("video.asset.ready", asset_data("asset_1", "ready")))

    assert_enqueued(
      worker: ProcessWebhookEvent,
      queue: :webhooks,
      args: %{event_id: event.id}
    )

    assert %{max_attempts: 10} = ProcessWebhookEvent.new(%{event_id: event.id}).changes
  end
end
