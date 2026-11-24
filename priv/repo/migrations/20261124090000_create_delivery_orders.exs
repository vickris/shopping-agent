defmodule DealAgent.Repo.Migrations.CreateDeliveryOrders do
  use Ecto.Migration

  def change do
    create table(:delivery_orders, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :request_key, :uuid, null: false
      add :store, :string, null: false
      add :items, {:array, :map}, null: false
      add :estimated_total, :decimal, precision: 12, scale: 2, null: false
      add :actual_total, :decimal, precision: 12, scale: 2
      add :customer_name, :string, null: false
      add :phone, :string, null: false
      add :address, :text, null: false
      add :instructions, :text
      add :status, :string, null: false, default: "awaiting_rider"
      add :rider, :string
      add :payment_status, :string, null: false, default: "arrangement_pending"
      timestamps(type: :utc_datetime)
    end

    create unique_index(:delivery_orders, [:request_key])
    create index(:delivery_orders, [:status])
  end
end
