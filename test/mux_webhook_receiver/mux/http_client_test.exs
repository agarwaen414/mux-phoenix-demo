defmodule MuxWebhookReceiver.Mux.HTTPClientTest do
  # Exercises the real Req-based client against a Req.Test stub, so the exact
  # request we send to Mux (method, path, auth, body) is checked without
  # network access. See `req_options` in config/test.exs.
  use ExUnit.Case, async: true

  alias MuxWebhookReceiver.Mux.HTTPClient

  @moduletag :capture_log

  @upload_response %{
    "data" => %{
      "id" => "upload_123",
      "url" => "https://storage.googleapis.com/video-storage-us-east1-uploads/upload_123",
      "status" => "waiting",
      "timeout" => 3600,
      "cors_origin" => "http://localhost:4000",
      "new_asset_settings" => %{"playback_policies" => ["public"], "video_quality" => "basic"}
    }
  }

  describe "create_direct_upload/1" do
    test "POSTs to /video/v1/uploads with basic auth and returns the upload" do
      Req.Test.stub(HTTPClient, fn conn ->
        assert conn.method == "POST"
        assert conn.request_path == "/video/v1/uploads"

        assert ["Basic " <> encoded] = Plug.Conn.get_req_header(conn, "authorization")
        assert Base.decode64!(encoded) == "test_token_id:test_token_secret"

        {:ok, body, conn} = Plug.Conn.read_body(conn)

        assert Jason.decode!(body) == %{
                 "cors_origin" => "http://localhost:4000",
                 "new_asset_settings" => %{
                   "playback_policies" => ["public"],
                   "video_quality" => "basic"
                 }
               }

        conn |> Plug.Conn.put_status(201) |> Req.Test.json(@upload_response)
      end)

      assert {:ok, upload} = HTTPClient.create_direct_upload(cors_origin: "http://localhost:4000")

      assert upload == %{
               id: "upload_123",
               url: "https://storage.googleapis.com/video-storage-us-east1-uploads/upload_123",
               status: "waiting"
             }
    end

    test "returns the status and body on an API error" do
      error = %{"error" => %{"type" => "unauthorized", "messages" => ["Unauthorized"]}}

      Req.Test.stub(HTTPClient, fn conn ->
        conn |> Plug.Conn.put_status(401) |> Req.Test.json(error)
      end)

      assert {:error, {:http_error, 401, ^error}} =
               HTTPClient.create_direct_upload(cors_origin: "http://localhost:4000")
    end

    test "returns transport errors" do
      Req.Test.stub(HTTPClient, &Req.Test.transport_error(&1, :econnrefused))

      assert {:error, %Req.TransportError{reason: :econnrefused}} =
               HTTPClient.create_direct_upload(cors_origin: "http://localhost:4000")
    end
  end
end

defmodule MuxWebhookReceiver.Mux.HTTPClientCredentialsTest do
  # Changes global application config, so it cannot run concurrently.
  use ExUnit.Case, async: false

  alias MuxWebhookReceiver.Mux.HTTPClient

  test "fails fast without making a request when credentials are missing" do
    original = Application.fetch_env!(:mux_webhook_receiver, :mux)
    on_exit(fn -> Application.put_env(:mux_webhook_receiver, :mux, original) end)

    Application.put_env(:mux_webhook_receiver, :mux, Keyword.put(original, :token_secret, nil))

    assert {:error, :missing_credentials} =
             HTTPClient.create_direct_upload(cors_origin: "http://localhost:4000")
  end
end
