defmodule DealAgent.Repo.Migrations.StoreCatalogueRegularPrices do
  use Ecto.Migration

  def change do
    alter table(:catalogue_offers) do
      add :regular_price, :decimal
    end
  end
end
