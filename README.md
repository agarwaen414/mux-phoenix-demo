# Mux Webhook Receiver

A small Phoenix + LiveView app that receives [Mux Video](https://www.mux.com/) webhooks, verifies and stores them, processes them in the background, and shows events and assets on a live dashboard. You can also upload a video from the browser with Mux Direct Uploads and watch it with Mux Player once it's ready.

It is meant as a clear example of handling third-party webhooks correctly:

- **Authentic.** Every request's `Mux-Signature` HMAC is checked against the raw request body. Stale timestamps are rejected.
- **Idempotent.** Duplicate deliveries are detected by Mux event id and processed only once.
- **Fast.** The endpoint stores the event, enqueues an [Oban](https://hexdocs.pm/oban) job and returns `200`. Processing happens asynchronously, with retries.
- **Order-independent.** Assets end up in the right state even when events arrive out of order (e.g. `ready` before `created`).
- **Observable.** A LiveView dashboard lists recent events (with processing status and errors) and assets, and updates in real time over PubSub.
- **End to end.** `/uploads/new` sends a file from the browser straight to Mux, then follows the resulting asset through the webhook pipeline to `/assets/:id`, where Mux Player plays it as soon as it's ready.

Handled event types: `video.asset.created`, `video.asset.ready`, `video.asset.errored`, `video.upload.asset_created`. All other types are stored and marked `skipped`.

## Setup

Requirements: Elixir 1.20 / OTP 29, Node.js (for the browser packages; versions in `.tool-versions`) and PostgreSQL.

```sh
cp .env.example dev.env   # then fill in your Mux credentials
mix setup                 # deps, database, npm packages, assets
mix phx.server
```

Open <http://localhost:4000> for the dashboard.

### Environment variables

| Variable | Purpose |
| --- | --- |
| `MUX_TOKEN_ID`, `MUX_TOKEN_SECRET` | Mux API access token, used to create direct uploads. Needs **Mux Video Read + Write** only. Create it in the same Mux environment as your webhook. |
| `MUX_WEBHOOK_SECRET` | Signing secret of your webhook endpoint. **Required**: without it every webhook is rejected. |
| `MUX_WEBHOOK_TOLERANCE_SECONDS` | Optional. Max age of a signed timestamp, in seconds. Default `300`. |
| `PGUSER`, `PGPASSWORD`, `PGHOST` | Optional. Local Postgres connection (default `postgres`/`postgres`@`localhost`). |

In dev, the app loads `dev.env` itself with [Dotenvy](https://hexdocs.pm/dotenvy) (`config/runtime.exs`); real environment variables still take precedence. Restart the server after editing `dev.env`. In other environments only real environment variables are read. `dev.env` is git-ignored.

The file is deliberately **not** called `.env`. The Mux CLI automatically loads `.env` from the current directory, and the app's `MUX_TOKEN_ID`/`MUX_TOKEN_SECRET` would then override the CLI's own login. For the same reason, don't export these variables in your shell (including via editor features that inject `.env` into terminals).

## Receiving webhooks locally

Mux needs a public HTTPS URL. Expose your local server with [ngrok](https://ngrok.com/) (or any similar tunnel):

```sh
ngrok http 4000
```

ngrok prints a forwarding URL such as `https://abcd-1234.ngrok-free.app`.

### Configure the webhook in the Mux dashboard

1. In the Mux dashboard, go to **Settings → Webhooks**.
2. Pick the **environment** whose events you want (webhooks are per environment).
3. Click **Create new webhook** and set the URL to your tunnel URL plus `/webhooks/mux`, e.g. `https://abcd-1234.ngrok-free.app/webhooks/mux`.
4. Open the new webhook and copy its **signing secret**. Put that value in `MUX_WEBHOOK_SECRET`, then restart the server. Each webhook endpoint has its own secret.
5. Upload a video to that environment and watch events appear on <http://localhost:4000>.

### Alternative: the Mux CLI (no tunnel needed)

The [Mux CLI](https://www.mux.com/docs/integrations/mux-cli) can stream your environment's webhook events and forward them to the local server:

```sh
mux login   # use a token with System permission (see below)
mux webhooks listen --forward-to http://localhost:4000/webhooks/mux
```

- `webhooks listen` uses a System API route, so the token you log the CLI in with needs **System** access. The app's own token only needs Mux Video Read + Write, so use a separate token for the CLI rather than widening the app's.
- It prints its own signing secret, which **changes every time you start it**. Put it in `MUX_WEBHOOK_SECRET` in `dev.env` and restart `mix phx.server`.
- If the CLI says it is using `MUX_TOKEN_ID`/`MUX_TOKEN_SECRET` from environment variables, they are either exported in your shell or in a `.env` file in the current directory; `mux auth status` shows which credentials are active.
- `mux webhooks trigger video.asset.ready --forward-to http://localhost:4000/webhooks/mux` sends a synthetic event without uploading anything.

### Sending a signed test event by hand

```sh
body='{"type":"video.asset.ready","id":"evt-demo-1","created_at":"2026-01-01T00:00:00Z","object":{"type":"asset","id":"demo-asset"},"data":{"id":"demo-asset","status":"ready","playback_ids":[{"id":"demoPlayback","policy":"public"}]}}'
ts=$(date +%s)
sig=$(printf '%s.%s' "$ts" "$body" | openssl dgst -sha256 -hmac "$MUX_WEBHOOK_SECRET" -hex | awk '{print $NF}')

curl -i http://localhost:4000/webhooks/mux \
  -H 'content-type: application/json' \
  -H "mux-signature: t=$ts,v1=$sig" \
  --data-binary "$body"
```

Send it twice to see the duplicate handling (`{"status":"duplicate"}`).

## Development

```sh
mix test                     # ExUnit suite
mix coveralls                # tests with a coverage summary (mix coveralls.html → cover/excoveralls.html)
mix format --check-formatted
mix credo --strict
mix precommit                # all of the above plus compile --warnings-as-errors
```

CI (`.github/workflows/ci.yml`) runs compile with warnings as errors, the format check, Credo and the tests against Postgres. Tests run with [ExCoveralls](https://hexdocs.pm/excoveralls): the per-file summary is in the job log, the HTML report is uploaded as the `coverage-report` artifact, and the build fails if total coverage drops below `minimum_coverage` in `coveralls.json` (test support files are excluded). It then installs the npm packages and builds the JS/CSS bundles, so broken browser imports fail the build too.

The tests never touch the network. The Mux API client is behind a behaviour (`Mux.Client`). LiveView tests use a Mox mock of it, and the real `Mux.HTTPClient` is tested against a `Req.Test` stub that checks the exact request sent to Mux.

## How it fits together

```
POST /webhooks/mux
  │  Plug.Parsers + CacheRawBody   keep the raw body for HMAC verification
  │  VerifyMuxSignature            401 unless signature valid and timestamp fresh
  ▼
MuxWebhookController
  │  Webhooks.ingest_event/1       one transaction: INSERT event ON CONFLICT DO NOTHING
  │                                + insert Oban job (only if the event is new)
  ▼  200 {"status": "created" | "duplicate"}

Oban queue :webhooks
  ▼
Workers.ProcessWebhookEvent        retries with backoff; records last_error; :failed when exhausted
  │  Webhooks.Handler              dispatch by event type
  ▼
Videos.apply_asset_snapshot/2      newest-wins upsert under a row lock
Videos.link_upload/1               records upload_id
  │
  ▼  Phoenix.PubSub → DashboardLive (streams), UploadLive, AssetLive
```

Uploading and playback (`/uploads/new` → `/assets/:id`):

```
UploadLive  ── external upload preflight ──▶  Mux.Client.create_direct_upload/1
   │                                          POST /video/v1/uploads → {id, url}
   │  UpChunk (browser) ── chunked PUT ──▶  Mux storage (file never touches our server)
   │
   │  Mux ── video.upload.asset_created ──▶  webhook pipeline ──▶ PubSub {:asset_saved, asset}
   ▼
AssetLive   "processing…" until video.asset.ready, then <mux-player playback-id=…>
```

| Module | Role |
| --- | --- |
| `Mux.WebhookSignature` | Pure signature verification and signing. |
| `MuxWebhookReceiverWeb.Plugs.CacheRawBody` | `Plug.Parsers` body reader that keeps the raw bytes for webhook paths. |
| `MuxWebhookReceiverWeb.Plugs.VerifyMuxSignature` | Plug that authenticates the request. |
| `Webhooks` / `Webhooks.Event` | Event storage, idempotent ingestion, status tracking. |
| `Workers.ProcessWebhookEvent` | Oban worker. |
| `Webhooks.Handler` | Maps event types to domain updates. |
| `Videos` / `Videos.Asset` | Asset state built from events, with out-of-order handling. |
| `MuxWebhookReceiverWeb.DashboardLive` | Real-time dashboard. |
| `Mux.Client` / `Mux.HTTPClient` | Behaviour for the Mux API and its `Req` implementation. |
| `MuxWebhookReceiverWeb.UploadLive` | Direct upload page (LiveView external upload + UpChunk). |
| `MuxWebhookReceiverWeb.AssetLive` | Asset page with live status and Mux Player. |
| `assets/js/uploaders.js` | The `UpChunk` LiveView uploader. |

## Design decisions

### Signature verification

Mux signs each delivery with `Mux-Signature: t=<unix time>,v1=<hex HMAC-SHA256>`. The HMAC covers `"<t>.<raw body>"` and is keyed with the endpoint's signing secret ([docs](https://www.mux.com/docs/core/verify-webhook-signatures)).

- **Raw body.** The HMAC must be computed over the exact bytes received. Decoding and re-encoding JSON changes whitespace and key order. `Plug.Parsers` is configured with a custom `body_reader` that keeps a copy of the body, but only for `/webhooks/mux`, so other requests don't pay the memory cost. A test posts deliberately odd JSON formatting to prove this.
- **Constant-time comparison** (`Plug.Crypto.secure_compare/2`) prevents timing attacks.
- **Replay protection.** After the signature checks out, the signed timestamp must be within a tolerance of now (default 5 minutes, matching Mux's SDKs, configurable via `MUX_WEBHOOK_TOLERANCE_SECONDS`). The check applies in both directions. Because `t` is covered by the HMAC, an attacker can't refresh an old request's timestamp.
- **Fail closed.** A missing secret rejects everything (500, logged as a misconfiguration) rather than accepting unauthenticated input. Rejections return a generic message; the specific reason is only logged.
- Verification is a pure module with an injectable clock. That keeps it unit-testable and separate from the Plug plumbing.

### Idempotency

Mux delivers at least once, so duplicates are normal. The `events` table has a **unique index on `mux_event_id`**, and ingestion uses `INSERT … ON CONFLICT DO NOTHING`. A redelivery is detected atomically, even under concurrent deliveries, gets a `200` (so Mux stops retrying), and does not enqueue a second job.

The event insert and the Oban job insert happen in **the same database transaction**. Oban stores jobs in Postgres, so this is a true transactional outbox: no event is ever stored without a job, and no job exists for an event that was rolled back.

Processing is idempotent too. The worker skips events already `processed`/`skipped`. Asset updates are snapshot-based, so re-applying one is harmless.

### Asynchronous processing

Mux expects a quick 2xx (requests time out after a few seconds) and retries failures for up to 24 hours. The request path therefore only verifies, stores and enqueues. Processing runs in an Oban `webhooks` queue with up to 10 attempts and exponential backoff.

- Errors and exceptions are recorded on the event (`last_error`), and the event becomes `failed` when retries run out. Failures are visible on the dashboard, not only in logs.
- The full payload is stored as JSONB, so events can be inspected or replayed later, including types the app doesn't handle yet.
- A signed payload that can't even be stored (no `id`/`type`) gets a `400`, because retrying it would never succeed.

### Out-of-order events

Delivery order is not guaranteed, and retries make reordering likely. Instead of a state machine that assumes `created → ready`, the app uses the fact that every `video.asset.*` event's `data` is a **full snapshot of the asset**:

- Each asset row stores `last_event_at`, the Mux `created_at` of the newest event applied to it. An older event that arrives late is ignored as stale. For example, `ready` followed by a late `created` leaves the asset `ready`.
- On an exact timestamp tie, a terminal status (`ready`/`errored`) wins over `preparing`, so status never moves backwards.
- Fields missing from a snapshot (e.g. no `playback_ids`) keep their current value instead of being cleared.
- Whichever event arrives first creates the row. The decision then runs under `SELECT … FOR UPDATE`, so two events for the same asset processed concurrently can't interleave.
- `video.upload.asset_created` describes the *upload* (`data.id` is the upload id, `data.asset_id` the asset). It only records `upload_id` and takes no part in status ordering, so it can arrive before, between or after the asset events.

Tests cover every delivery order of `created`, `ready` and the upload event.

### Uploads and playback

- **Direct Uploads keep secrets and bytes off the browser path.** The server creates the upload with the API token and hands the browser only a one-time URL. The browser then sends the file straight to Mux, so large files never pass through (or tie up) the Phoenix server.
- **LiveView external uploads + UpChunk.** LiveView's `external:` upload option calls the presign function only when the user submits, and reports progress natively. [UpChunk](https://github.com/muxinc/upchunk) (Mux's uploader) sends the file in resumable chunks with retries, which is what Mux recommends for browser uploads.
- **Narrow CORS.** The upload's `cors_origin` is the app's own URL rather than `*`, so only this site's pages can use the upload URL.
- **No uploads table.** The upload page remembers its upload id and waits for `video.upload.asset_created` to arrive through the normal webhook pipeline, then navigates to the asset. There is no polling of the Mux API. If the webhook happens to arrive before the browser reports completion, the page checks the database once and goes straight to the asset. The trade-off: reloading the upload page mid-processing loses the "waiting" view, but the asset still appears on the dashboard.
- **Player.** `AssetLive` shows a processing state until `video.asset.ready` is applied, then renders `<mux-player>` with the public playback ID. The player sits in a `phx-update="ignore"` container so LiveView never patches the web component's DOM. Assets with only a signed playback ID aren't played (that would need signing keys and tokens).
- **Mux client boundary.** All Mux API calls go through the `Mux.Client` behaviour; the implementation is chosen by config. That keeps HTTP details in one module and lets tests swap in Mox. Creating an upload isn't idempotent, so the client doesn't retry it (Req only retries safe methods by default); a failure is shown to the user instead.
- **Note on Mux Player.** Mux's docs now describe Mux Player for Web as being in maintenance mode and recommend Video.js for new web players. This demo uses Mux Player as specified; swapping it is limited to `AssetLive`'s template and one import in `app.js`. Mux Player also makes the JS bundle fairly large (about 380 KB gzipped); loading it only on the asset page would be a reasonable next step.
