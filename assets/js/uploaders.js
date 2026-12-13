// LiveView external uploaders, keyed by the `uploader` name the server
// returns from its presign function (see MuxWebhookReceiverWeb.UploadLive).
import * as UpChunk from "@mux/upchunk"

const Uploaders = {}

// Uploads a file to a Mux Direct Upload URL in resumable chunks.
// Based on the UpChunk example in the LiveView external uploads guide.
Uploaders.UpChunk = function (entries, onViewError) {
  entries.forEach(entry => {
    const {file, meta: {entrypoint}} = entry
    const upload = UpChunk.createUpload({endpoint: entrypoint, file})

    // Pause if the LiveView crashes or disconnects; abort if the user cancels.
    onViewError(() => upload.pause())
    entry.onCancel(() => upload.abort())

    upload.on("error", e => entry.error(e.detail.message))
    // Report 100% only on "success", once Mux has accepted the last chunk.
    upload.on("progress", e => {
      if (e.detail < 100) { entry.progress(e.detail) }
    })
    upload.on("success", () => entry.progress(100))
  })
}

export default Uploaders
