defmodule DealAgent.Repo.Migrations.AuditDispatchOffers do
  use Ecto.Migration

  def change do
    alter table(:dispatch_offers) do
      add :created_at, :utc_datetime
      add :seen_at, :utc_datetime
      add :acknowledged_via, :string
      add :closed_at, :utc_datetime
      add :distance_km, :float
      add :pickup_name, :string
    end

    create index(:dispatch_offers, [:order_id, :expires_at])
  end
end
