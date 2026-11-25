defmodule DealAgent.Repo.Migrations.CreateDispatchOffers do
  use Ecto.Migration

  def change do
    create table(:store_branches, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :store, :string, null: false
      add :name, :string, null: false
      add :latitude, :float, null: false
      add :longitude, :float, null: false
    end

    alter table(:riders) do
      add :latitude, :float
      add :longitude, :float
      add :location_updated_at, :utc_datetime
    end

    alter table(:delivery_orders) do
      add :branch_id, references(:store_branches, type: :uuid)
    end

    create table(:dispatch_offers, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :order_id, references(:delivery_orders, type: :uuid), null: false
      add :rider_id, references(:riders, type: :uuid), null: false
      add :status, :string, null: false, default: "pending"
      add :expires_at, :utc_datetime, null: false
    end

    create unique_index(:dispatch_offers, [:order_id],
             where: "status = 'pending'",
             name: :one_pending_order_offer
           )

    create unique_index(:dispatch_offers, [:rider_id],
             where: "status = 'pending'",
             name: :one_pending_rider_offer
           )

    create index(:dispatch_offers, [:expires_at])
  end
end
