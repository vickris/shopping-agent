defmodule DealAgent.Repo.Migrations.LearnPickupBranches do
  use Ecto.Migration

  def change do
    alter table(:store_branches) do
      add :retailer_id, :string
      add :coordinate_source, :string
      add :observed_at, :utc_datetime
    end

    create unique_index(:store_branches, [:store, :retailer_id])
  end
end
