defmodule MuxWebhookReceiver.Webhooks do
  @moduledoc """
  Storing Mux webhook events and tracking their processing.

  Ingestion is deliberately minimal (insert + enqueue) so the HTTP request
  can return immediately; see `MuxWebhookReceiver.Workers.ProcessWebhookEvent`
  for the processing side.
  """

  import Ecto.Query

  alias Ecto.Multi
  alias MuxWebhookReceiver.Repo
  alias MuxWebhookReceiver.Webhooks.Event
  alias MuxWebhookReceiver.Workers.ProcessWebhookEvent

  @topic "webhook_events"

  @doc """
  Stores a verified webhook payload and enqueues it for processing.

  Idempotent on the Mux event id: a redelivery of an event we already have
  returns `{:ok, :duplicate, event}` without enqueueing another job.

  The event row and its Oban job are written in one transaction, so an event
  is never stored without a job to process it (or vice versa).
  """
  @spec ingest_event(map()) ::
          {:ok, :created | :duplicate, Event.t()} | {:error, Ecto.Changeset.t()}
  def ingest_event(payload) do
    Multi.new()
    |> Multi.insert(:event, Event.ingest_changeset(payload),
      on_conflict: :nothing,
      conflict_target: :mux_event_id
    )
    |> Multi.run(:job, fn
      # With `on_conflict: :nothing`, Postgres returns no row for a duplicate,
      # so the struct comes back without a primary key.
      _repo, %{event: %Event{id: nil}} -> {:ok, nil}
      _repo, %{event: event} -> Oban.insert(ProcessWebhookEvent.new(%{event_id: event.id}))
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{event: %Event{id: nil} = event}} ->
        {:ok, :duplicate, Repo.get_by!(Event, mux_event_id: event.mux_event_id)}

      {:ok, %{event: event}} ->
        broadcast({:event_saved, event})
        {:ok, :created, event}

      {:error, :event, changeset, _changes} ->
        {:error, changeset}
    end
  end

  @spec get_event(integer()) :: Event.t() | nil
  def get_event(id), do: Repo.get(Event, id)

  @doc "Most recently received events, newest first."
  @spec list_recent_events(pos_integer()) :: [Event.t()]
  def list_recent_events(limit \\ 50) do
    Event
    |> order_by(desc: :received_at, desc: :id)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Updates an event's processing status and notifies subscribers."
  @spec update_status(Event.t(), atom(), String.t() | nil) ::
          {:ok, Event.t()} | {:error, Ecto.Changeset.t()}
  def update_status(%Event{} = event, status, error \\ nil) do
    with {:ok, event} <- event |> Event.status_changeset(status, error) |> Repo.update() do
      broadcast({:event_saved, event})
      {:ok, event}
    end
  end

  @doc "Subscribes the caller to `{:event_saved, event}` messages."
  @spec subscribe() :: :ok | {:error, term()}
  def subscribe, do: Phoenix.PubSub.subscribe(MuxWebhookReceiver.PubSub, @topic)

  @doc false
  @spec broadcast({:event_saved, Event.t()}) :: :ok
  def broadcast(message) do
    Phoenix.PubSub.broadcast(MuxWebhookReceiver.PubSub, @topic, message)
  end
end
