defmodule DealAgent.Repo.Migrations.CreateRiders do
  use Ecto.Migration

  def change do
    create table(:riders, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :name, :string, null: false
      add :token, :uuid, null: false
      add :available, :boolean, null: false, default: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:riders, [:token])

    alter table(:delivery_orders) do
      add :rider_id, references(:riders, type: :uuid)
    end
  end
end
