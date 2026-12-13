defmodule MuxWebhookReceiverWeb.UploadLive do
  @moduledoc """
  Uploads a video straight from the browser to Mux.

  The flow uses LiveView's external uploads:

    1. When the user submits, LiveView calls `presign_upload/2`, which creates
       a Mux Direct Upload server-side (credentials never reach the browser)
       and returns its one-time URL.
    2. The `UpChunk` uploader in `assets/js/app.js` sends the file to that URL
       in resumable chunks, reporting progress back to this LiveView. The file
       never passes through our server.
    3. Mux creates an asset and sends `video.upload.asset_created`. When our
       webhook pipeline records it, this page receives `{:asset_saved, asset}`
       over PubSub and navigates to the asset page.
  """

  use MuxWebhookReceiverWeb, :live_view

  require Logger

  alias MuxWebhookReceiver.Mux.Client, as: MuxClient
  alias MuxWebhookReceiver.Videos

  # Mux accepts much larger files; this is a sane limit for a demo.
  @max_file_size 5 * 1024 * 1024 * 1024

  # If the browser hasn't reported any progress this long after the upload
  # URL was created, something is wrong client-side (e.g. the tab is running
  # JavaScript from before the uploader existed). Warn instead of waiting
  # silently. Overridable so tests don't have to wait.
  @stall_warning_ms Application.compile_env(
                      :mux_webhook_receiver,
                      [__MODULE__, :stall_warning_ms],
                      30_000
                    )

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Videos.subscribe()

    {:ok,
     socket
     |> assign(
       page_title: "Upload a video",
       upload_id: nil,
       phase: :idle,
       error: nil,
       stalled_refs: MapSet.new()
     )
     |> allow_upload(:video,
       accept: ~w(video/*),
       max_entries: 1,
       max_file_size: @max_file_size,
       external: &presign_upload/2
     )}
  end

  @impl true
  def handle_event("validate", _params, socket), do: {:noreply, assign(socket, error: nil)}

  def handle_event("cancel", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :video, ref)}
  end

  # LiveView only sends the submit event once the external upload has
  # finished, so at this point the file is with Mux.
  def handle_event("save", _params, socket) do
    case consume_uploaded_entries(socket, :video, fn %{upload_id: id}, _entry -> {:ok, id} end) do
      [upload_id] ->
        socket = assign(socket, upload_id: upload_id, phase: :processing)

        # The webhook may already have arrived while the upload was finishing.
        case Videos.get_asset_by_upload_id(upload_id) do
          nil -> {:noreply, socket}
          asset -> {:noreply, go_to_asset(socket, asset)}
        end

      [] ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:asset_saved, %{upload_id: id} = asset}, %{assigns: %{upload_id: id}} = socket)
      when is_binary(id) do
    {:noreply, go_to_asset(socket, asset)}
  end

  def handle_info({:asset_saved, _other_asset}, socket), do: {:noreply, socket}

  def handle_info({:check_upload_started, ref}, socket) do
    entry = Enum.find(socket.assigns.uploads.video.entries, &(&1.ref == ref))

    if entry && entry.progress == 0 do
      Logger.warning("No upload progress from the browser for entry #{ref}")
      {:noreply, update(socket, :stalled_refs, &MapSet.put(&1, ref))}
    else
      {:noreply, socket}
    end
  end

  defp go_to_asset(socket, asset) do
    push_navigate(socket, to: ~p"/assets/#{asset.mux_asset_id}")
  end

  defp presign_upload(entry, socket) do
    case MuxClient.create_direct_upload(cors_origin: MuxWebhookReceiverWeb.Endpoint.url()) do
      {:ok, upload} ->
        Process.send_after(self(), {:check_upload_started, entry.ref}, @stall_warning_ms)
        meta = %{uploader: "UpChunk", entrypoint: upload.url, upload_id: upload.id}
        {:ok, meta, assign(socket, phase: :uploading)}

      {:error, reason} ->
        Logger.error("Could not create Mux direct upload: #{inspect(reason)}")
        {:error, %{reason: "direct_upload_failed"}, assign(socket, error: error_message(reason))}
    end
  end

  defp error_message(:missing_credentials),
    do: "Mux API credentials are not configured (MUX_TOKEN_ID / MUX_TOKEN_SECRET)."

  defp error_message({:http_error, status, _body}) when status in [401, 403],
    do: "Mux rejected the API credentials. Check the token has Mux Video Read + Write."

  defp error_message(_reason), do: "Could not start the upload with Mux. Please try again."

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.header>
        Upload a video
        <:subtitle>
          The file goes directly from your browser to Mux. This page follows the
          resulting asset via webhooks.
        </:subtitle>
      </.header>

      <div :if={@error} id="upload-error" class="rounded-lg bg-error/10 p-4 text-sm text-error">
        {@error}
      </div>

      <form
        :if={@phase != :processing}
        id="upload-form"
        phx-change="validate"
        phx-submit="save"
        class="space-y-4"
      >
        <label
          for={@uploads.video.ref}
          phx-drop-target={@uploads.video.ref}
          class="flex cursor-pointer flex-col items-center gap-2 rounded-xl border-2 border-dashed border-base-300 p-10 text-center transition hover:border-primary"
        >
          <.icon name="hero-film" class="size-8 text-base-content/50" />
          <span class="font-medium">Choose a video or drag it here</span>
          <span class="text-xs text-base-content/60">Up to 5 GB</span>
          <.live_file_input upload={@uploads.video} class="sr-only" />
        </label>

        <p :for={err <- upload_errors(@uploads.video)} class="text-sm text-error">
          {upload_error_message(err)}
        </p>

        <div
          :for={entry <- @uploads.video.entries}
          id={"entry-#{entry.ref}"}
          class="space-y-2 rounded-lg border border-base-300 p-4"
        >
          <div class="flex items-center justify-between gap-4 text-sm">
            <span class="truncate font-medium">{entry.client_name}</span>
            <button
              type="button"
              phx-click="cancel"
              phx-value-ref={entry.ref}
              class="text-base-content/60 hover:text-error"
              aria-label="Cancel"
            >
              <.icon name="hero-x-mark" class="size-5" />
            </button>
          </div>
          <div class="flex items-center gap-3">
            <progress class="progress progress-primary w-full" value={entry.progress} max="100" />
            <span class="w-12 text-right text-sm tabular-nums">{entry.progress}%</span>
          </div>
          <p
            :if={entry.progress == 0 and MapSet.member?(@stalled_refs, entry.ref)}
            id={"upload-stalled-#{entry.ref}"}
            class="text-sm text-warning"
          >
            Mux is ready, but your browser hasn't started sending the file. Reload the page
            (the tab may be running outdated JavaScript) and try again, or check the
            browser console for errors.
          </p>
          <p :for={err <- upload_errors(@uploads.video, entry)} class="text-sm text-error">
            {upload_error_message(err)}
          </p>
        </div>

        <.button
          variant="primary"
          disabled={@uploads.video.entries == [] or @phase == :uploading}
          phx-disable-with="Uploading…"
        >
          Upload to Mux
        </.button>
      </form>

      <div
        :if={@phase == :processing}
        id="upload-processing"
        class="space-y-2 rounded-xl border border-base-300 p-6"
      >
        <p class="flex items-center gap-2 font-medium">
          <.icon name="hero-arrow-path" class="size-5 animate-spin" />
          Upload complete. Waiting for Mux…
        </p>
        <p class="text-sm text-base-content/70">
          You'll be taken to the asset as soon as the <code>video.upload.asset_created</code>
          webhook arrives. If nothing happens, check that webhooks are reaching this app
          (see the README).
        </p>
        <p class="font-mono text-xs text-base-content/60">Upload ID: {@upload_id}</p>
      </div>
    </Layouts.app>
    """
  end

  defp upload_error_message(:too_large), do: "That file is larger than 5 GB."
  defp upload_error_message(:not_accepted), do: "Please choose a video file."
  defp upload_error_message(:too_many_files), do: "Choose one video at a time."
  defp upload_error_message(:external_client_failure), do: "The upload to Mux failed."
  defp upload_error_message(_other), do: "The upload could not be started."
end
