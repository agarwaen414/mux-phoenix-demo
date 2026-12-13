defmodule MuxWebhookReceiverWeb.UploadLiveTest do
  use MuxWebhookReceiverWeb.ConnCase, async: true

  import Mox
  import Phoenix.LiveViewTest

  alias MuxWebhookReceiver.Mux.ClientMock
  alias MuxWebhookReceiver.Videos

  @moduletag :capture_log

  setup :verify_on_exit!

  # PubSub is shared by all (async) tests, so every test uses its own upload
  # and asset ids; otherwise one test's webhook could steer another's page.
  setup do
    n = System.unique_integer([:positive])
    %{upload_id: "upload_#{n}", asset_id: "asset_#{n}"}
  end

  defp video_input(view) do
    file_input(view, "#upload-form", :video, [
      %{name: "clip.mp4", content: "not really a video", type: "video/mp4"}
    ])
  end

  defp expect_upload_created(upload_id) do
    expect(ClientMock, :create_direct_upload, fn opts ->
      # The browser origin is allowed to PUT to the returned URL.
      assert opts[:cors_origin] == MuxWebhookReceiverWeb.Endpoint.url()
      {:ok, %{id: upload_id, url: "https://storage.example/#{upload_id}", status: "waiting"}}
    end)
  end

  test "creates a direct upload server-side and hands the URL to the UpChunk uploader",
       %{conn: conn, upload_id: upload_id} do
    expect_upload_created(upload_id)
    {:ok, view, _html} = live(conn, ~p"/uploads/new")

    input = video_input(view)
    assert {:ok, %{entries: entries}} = preflight_upload(input)

    expected_url = "https://storage.example/#{upload_id}"
    assert [%{uploader: "UpChunk", entrypoint: ^expected_url}] = Map.values(entries)
  end

  test "after the upload, waits for the webhook and then opens the asset",
       %{conn: conn, upload_id: upload_id, asset_id: asset_id} do
    expect_upload_created(upload_id)
    {:ok, view, _html} = live(conn, ~p"/uploads/new")

    input = video_input(view)
    render_upload(input, "clip.mp4")
    render_submit(view, "save", %{})

    assert has_element?(view, "#upload-processing", upload_id)

    # Simulates our webhook pipeline processing video.upload.asset_created.
    {:ok, _asset, :applied} = Videos.link_upload(upload_data(upload_id, asset_id))

    assert_redirect(view, ~p"/assets/#{asset_id}")
  end

  test "ignores assets from other uploads", %{conn: conn, upload_id: upload_id} do
    expect_upload_created(upload_id)
    {:ok, view, _html} = live(conn, ~p"/uploads/new")

    render_upload(video_input(view), "clip.mp4")
    render_submit(view, "save", %{})

    {:ok, _asset, :applied} = Videos.link_upload(upload_data("other_#{upload_id}", "other"))

    assert has_element?(view, "#upload-processing")
  end

  test "goes straight to the asset if the webhook arrived before the upload finished",
       %{conn: conn, upload_id: upload_id, asset_id: asset_id} do
    expect_upload_created(upload_id)
    {:ok, view, _html} = live(conn, ~p"/uploads/new")

    render_upload(video_input(view), "clip.mp4")
    {:ok, _asset, :applied} = Videos.link_upload(upload_data(upload_id, asset_id))

    render_submit(view, "save", %{})
    assert_redirect(view, ~p"/assets/#{asset_id}")
  end

  test "warns if the browser never starts sending the file", %{conn: conn, upload_id: upload_id} do
    expect_upload_created(upload_id)
    {:ok, view, _html} = live(conn, ~p"/uploads/new")

    input = video_input(view)
    # Preflight succeeds, but the (simulated) browser reports no progress.
    render_upload(input, "clip.mp4", 0)
    [%{"ref" => ref}] = input.entries

    send(view.pid, {:check_upload_started, ref})
    assert has_element?(view, "#upload-stalled-#{ref}")
  end

  test "no warning once progress has been reported", %{conn: conn, upload_id: upload_id} do
    expect_upload_created(upload_id)
    {:ok, view, _html} = live(conn, ~p"/uploads/new")

    input = video_input(view)
    # The test file is tiny, so LiveView rounds to the nearest chunk.
    assert render_upload(input, "clip.mp4", 40) =~ ~r/>[1-9]\d*%</
    [%{"ref" => ref}] = input.entries

    send(view.pid, {:check_upload_started, ref})
    refute has_element?(view, "#upload-stalled-#{ref}")
  end

  test "shows a helpful error when Mux rejects the request", %{conn: conn} do
    expect(ClientMock, :create_direct_upload, fn _opts ->
      {:error, {:http_error, 401, %{"error" => %{"type" => "unauthorized"}}}}
    end)

    {:ok, view, _html} = live(conn, ~p"/uploads/new")

    assert {:error, _} = render_upload(video_input(view), "clip.mp4")
    assert has_element?(view, "#upload-error", "Mux Video Read + Write")
  end

  test "rejects non-video files without calling Mux", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/uploads/new")

    input =
      file_input(view, "#upload-form", :video, [
        %{name: "notes.txt", content: "hello", type: "text/plain"}
      ])

    assert {:error, [[_ref, :not_accepted]]} = render_upload(input, "notes.txt")
  end
end
