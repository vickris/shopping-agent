defmodule DealAgent.Repo.Migrations.LinkCustomerOrders do
  use Ecto.Migration

  def change do
    alter table(:delivery_orders) do
      add :customer_id, references(:customers, type: :uuid)
      add :placed_items, {:array, :map}, null: false, default: []
    end

    create index(:delivery_orders, [:customer_id, :inserted_at])
    execute "UPDATE delivery_orders SET placed_items = items", "SELECT 1"

    create table(:order_drafts, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :plan, :map, null: false
      add :expires_at, :utc_datetime, null: false
    end
  end
end
