defmodule DealAgent.Repo.Migrations.AddCounterApproval do
  use Ecto.Migration

  def change do
    alter table(:delivery_orders) do
      add :counter_approved, :boolean, null: false, default: false
    end
  end
end
