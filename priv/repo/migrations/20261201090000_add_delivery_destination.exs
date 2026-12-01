defmodule DealAgent.Repo.Migrations.AddDeliveryDestination do
  use Ecto.Migration

  def change do
    alter table(:delivery_orders) do
      add :delivery_latitude, :float
      add :delivery_longitude, :float
    end
  end
end
