defmodule MuxWebhookReceiver.Webhooks.Event do
  @moduledoc """
  A webhook event exactly as delivered by Mux, plus its processing state.

  The full payload is kept as JSONB so events can be inspected or replayed
  later even for types this app doesn't handle yet.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @type t :: %__MODULE__{}

  @statuses [:pending, :processed, :skipped, :failed]

  schema "events" do
    field :mux_event_id, :string
    field :type, :string
    field :object_type, :string
    field :object_id, :string
    field :occurred_at, :utc_datetime_usec
    field :payload, :map
    field :status, Ecto.Enum, values: @statuses, default: :pending
    field :last_error, :string
    field :received_at, :utc_datetime_usec
    field :processed_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end

  @doc "Builds an event from a decoded Mux webhook payload."
  @spec ingest_changeset(map()) :: Ecto.Changeset.t()
  def ingest_changeset(payload) when is_map(payload) do
    object = if is_map(payload["object"]), do: payload["object"], else: %{}

    %__MODULE__{}
    |> cast(
      %{
        mux_event_id: payload["id"],
        type: payload["type"],
        object_type: object["type"],
        object_id: object["id"],
        occurred_at: payload["created_at"],
        payload: payload,
        received_at: DateTime.utc_now()
      },
      [
        :mux_event_id,
        :type,
        :object_type,
        :object_id,
        :occurred_at,
        :payload,
        :received_at
      ]
    )
    |> validate_required([:mux_event_id, :type, :payload, :received_at])
  end

  @doc "Records the outcome of processing."
  @spec status_changeset(t(), atom(), String.t() | nil) :: Ecto.Changeset.t()
  def status_changeset(event, status, error \\ nil) when status in @statuses do
    processed_at = if status in [:processed, :skipped], do: DateTime.utc_now()

    change(event, status: status, last_error: error, processed_at: processed_at)
  end
end
