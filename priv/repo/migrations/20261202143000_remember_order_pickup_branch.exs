defmodule DealAgent.Repo.Migrations.RememberOrderPickupBranch do
  use Ecto.Migration

  def change do
    alter table(:delivery_orders) do
      add :pickup_branch_name, :string
    end
  end
end
