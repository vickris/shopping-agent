defmodule DealAgent.Repo.Migrations.CacheNaivasStorePreferences do
  use Ecto.Migration

  def change do
    alter table(:customers) do
      add :saved_naivas_stores, {:array, :string}, default: [], null: false
    end
  end
end
