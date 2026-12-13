# Mux Webhook Receiver

A small Phoenix + LiveView app that receives [Mux Video](https://www.mux.com/) webhooks, verifies and stores them, processes them in the background, and shows events and assets on a live dashboard.

It is meant as a clear example of handling third-party webhooks correctly:

- **Authentic.** Every request's `Mux-Signature` HMAC is checked against the raw request body. Stale timestamps are rejected.
- **Idempotent.** Duplicate deliveries are detected by Mux event id and processed only once.
- **Fast.** The endpoint stores the event, enqueues an [Oban](https://hexdocs.pm/oban) job and returns `200`. Processing happens asynchronously, with retries.
- **Order-independent.** Assets end up in the right state even when events arrive out of order (e.g. `ready` before `created`).
- **Observable.** A LiveView dashboard lists recent events (with processing status and errors) and assets, and updates in real time over PubSub.

Handled event types: `video.asset.created`, `video.asset.ready`, `video.asset.errored`, `video.upload.asset_created`. All other types are stored and marked `skipped`.

## Setup

Requirements: Elixir 1.20 / OTP 29 (see `.tool-versions`) and PostgreSQL.

```sh
cp .env.example .env          # then fill in your Mux credentials
set -a; source .env; set +a   # load them into your shell
mix setup                     # deps, database, assets
mix phx.server
```

Open <http://localhost:4000> for the dashboard.

### Environment variables

| Variable | Purpose |
| --- | --- |
| `MUX_TOKEN_ID`, `MUX_TOKEN_SECRET` | Mux API access token (used for direct uploads). |
| `MUX_WEBHOOK_SECRET` | Signing secret of your webhook endpoint. **Required**: without it every webhook is rejected. |
| `MUX_WEBHOOK_TOLERANCE_SECONDS` | Optional. Max age of a signed timestamp, in seconds. Default `300`. |
| `PGUSER`, `PGPASSWORD`, `PGHOST` | Optional. Local Postgres connection (default `postgres`/`postgres`@`localhost`). |

Secrets are only read from the environment (`config/runtime.exs`). `.env` is git-ignored.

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

Mux also documents a CLI-based alternative for local testing (`mux webhooks listen --forward-to …`); see [Listen for webhooks](https://www.mux.com/docs/core/listen-for-webhooks).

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
mix format --check-formatted
mix credo --strict
mix precommit                # all of the above plus compile --warnings-as-errors
```

CI (`.github/workflows/ci.yml`) runs compile with warnings as errors, the format check, Credo and the tests against Postgres.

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
  ▼  Phoenix.PubSub → DashboardLive (streams)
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
