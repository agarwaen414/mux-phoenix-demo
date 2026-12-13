defmodule MuxWebhookReceiverWeb.MuxWebhookControllerTest do
  # These tests go through the full endpoint, so the raw-body reader,
  # JSON parser and signature plug all run exactly as in production.
  use MuxWebhookReceiverWeb.ConnCase, async: true

  # Rejections and failures are logged by design; keep test output clean.
  @moduletag :capture_log

  alias MuxWebhookReceiver.Mux.WebhookSignature
  alias MuxWebhookReceiver.Repo
  alias MuxWebhookReceiver.Webhooks.Event
  alias MuxWebhookReceiver.Workers.ProcessWebhookEvent

  @secret "test_webhook_secret"

  defp post_webhook(conn, body, signature) do
    conn
    |> put_req_header("content-type", "application/json")
    |> then(fn conn ->
      if signature, do: put_req_header(conn, "mux-signature", signature), else: conn
    end)
    |> post(~p"/webhooks/mux", body)
  end

  defp signed(body, opts \\ []) do
    timestamp = Keyword.get(opts, :timestamp, System.os_time(:second))
    WebhookSignature.sign(body, Keyword.get(opts, :secret, @secret), timestamp)
  end

  defp ready_payload, do: event_payload("video.asset.ready", asset_data("asset_1", "ready"))

  test "valid signature: stores the event, enqueues processing, returns 200", %{conn: conn} do
    payload = ready_payload()
    body = Jason.encode!(payload)

    conn = post_webhook(conn, body, signed(body))

    assert json_response(conn, 200) == %{"status" => "created"}

    event = Repo.get_by!(Event, mux_event_id: payload["id"])
    assert event.type == "video.asset.ready"
    assert event.object_id == "asset_1"
    assert event.status == :pending
    assert event.payload == payload
    assert event.occurred_at == ~U[2026-12-13 12:00:00.000000Z]

    assert_enqueued(worker: ProcessWebhookEvent, args: %{event_id: event.id})
  end

  test "verifies against the raw bytes, not re-encoded JSON", %{conn: conn} do
    # Unusual whitespace and key order would not survive decode/encode.
    body =
      ~s({ "type":"video.asset.ready",  "id":"evt_raw",\n "data":{"id":"a","status":"ready"} })

    conn = post_webhook(conn, body, signed(body))

    assert json_response(conn, 200)
    assert Repo.get_by(Event, mux_event_id: "evt_raw")
  end

  test "invalid signature: 401 and nothing stored", %{conn: conn} do
    body = Jason.encode!(ready_payload())

    conn = post_webhook(conn, body, signed(body, secret: "not_the_secret"))

    assert json_response(conn, 401) == %{"error" => "invalid signature"}
    assert Repo.aggregate(Event, :count) == 0
    refute_enqueued(worker: ProcessWebhookEvent)
  end

  test "missing signature header: 401", %{conn: conn} do
    body = Jason.encode!(ready_payload())

    assert conn |> post_webhook(body, nil) |> json_response(401)
    assert Repo.aggregate(Event, :count) == 0
  end

  test "stale timestamp: 401 even though the signature itself is valid", %{conn: conn} do
    body = Jason.encode!(ready_payload())
    ten_minutes_ago = System.os_time(:second) - 600

    conn = post_webhook(conn, body, signed(body, timestamp: ten_minutes_ago))

    assert json_response(conn, 401)
    assert Repo.aggregate(Event, :count) == 0
  end

  test "duplicate delivery: 200 both times, stored and enqueued once", %{conn: conn} do
    body = Jason.encode!(ready_payload())

    assert conn |> post_webhook(body, signed(body)) |> json_response(200) == %{
             "status" => "created"
           }

    assert build_conn() |> post_webhook(body, signed(body)) |> json_response(200) == %{
             "status" => "duplicate"
           }

    assert Repo.aggregate(Event, :count) == 1
    assert [_one_job] = all_enqueued(worker: ProcessWebhookEvent)
  end

  test "signed payload without an event id or type: 400", %{conn: conn} do
    body = Jason.encode!(%{"data" => %{}})

    conn = post_webhook(conn, body, signed(body))

    assert json_response(conn, 400)
    assert Repo.aggregate(Event, :count) == 0
  end
end
