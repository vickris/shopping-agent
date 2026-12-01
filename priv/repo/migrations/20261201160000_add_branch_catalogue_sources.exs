defmodule DealAgent.Repo.Migrations.AddBranchCatalogueSources do
  use Ecto.Migration

  def change do
    alter table(:store_branches) do
      add :source_url, :string
      add :aliases, {:array, :string}, default: [], null: false
    end
  end
end
