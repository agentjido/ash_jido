defmodule AshJidoConsumer.Repo.Migrations.AddCounters do
  use Ecto.Migration

  def change do
    create table(:counters, primary_key: false) do
      add(:id, :text, primary_key: true)
      add(:count, :bigint, null: false)
      add(:state, :text, null: false)
      add(:lock_version, :bigint, null: false)
    end
  end
end
