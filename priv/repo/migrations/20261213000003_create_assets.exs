defmodule MuxWebhookReceiver.Repo.Migrations.CreateAssets do
  use Ecto.Migration

  def change do
    create table(:assets) do
      add :mux_asset_id, :string, null: false
      add :status, :string, null: false, default: "preparing"
      add :playback_id, :string
      add :playback_policy, :string
      add :upload_id, :string
      add :duration, :float
      add :aspect_ratio, :string
      add :error_message, :text
      # `occurred_at` of the most recent asset event applied to this row.
      # Older events arriving late are ignored, so state never moves backwards.
      add :last_event_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:assets, [:mux_asset_id])
    create index(:assets, [:upload_id])
    create index(:assets, [:updated_at])
  end
end
