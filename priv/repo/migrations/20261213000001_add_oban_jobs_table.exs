defmodule MuxWebhookReceiver.Repo.Migrations.AddObanJobsTable do
  use Ecto.Migration

  # Pin the version so future Oban upgrades are explicit, separate migrations.
  def up, do: Oban.Migration.up(version: 14)

  def down, do: Oban.Migration.down(version: 1)
end
