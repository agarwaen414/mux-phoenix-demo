defmodule MuxWebhookReceiver.Repo.Migrations.CreateEvents do
  use Ecto.Migration

  def change do
    create table(:events) do
      add :mux_event_id, :string, null: false
      add :type, :string, null: false
      add :object_type, :string
      add :object_id, :string
      # When Mux says the event happened (payload `created_at`). Used to order
      # events for the same object, since delivery order is not guaranteed.
      add :occurred_at, :utc_datetime_usec
      add :payload, :map, null: false
      add :status, :string, null: false, default: "pending"
      add :last_error, :text
      add :received_at, :utc_datetime_usec, null: false
      add :processed_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    # Mux may deliver the same event more than once; this index is what makes
    # ingestion idempotent.
    create unique_index(:events, [:mux_event_id])
    create index(:events, [:received_at])
    create index(:events, [:object_id])
  end
end
