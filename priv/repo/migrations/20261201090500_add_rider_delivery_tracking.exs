defmodule DealAgent.Repo.Migrations.AddRiderDeliveryTracking do
  use Ecto.Migration

  def change do
    alter table(:riders) do
      add :delivery_tracking_enabled, :boolean, default: false, null: false
    end
  end
end
