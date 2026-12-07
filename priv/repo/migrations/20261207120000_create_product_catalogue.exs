defmodule DealAgent.Repo.Migrations.CreateProductCatalogue do
  use Ecto.Migration

  def change do
    create table(:catalogue_products) do
      add :supermarket, :string, null: false
      add :external_id, :string, null: false
      add :name, :text, null: false
      add :brand, :string
      add :url, :text
      add :image_url, :text
      add :quantity, :decimal
      add :unit, :string
      add :search_text, :text, null: false
      add :checked_at, :utc_datetime_usec, null: false
    end

    create unique_index(:catalogue_products, [:supermarket, :external_id])

    execute "CREATE INDEX catalogue_products_search ON catalogue_products USING gin(to_tsvector('simple', search_text))",
            "DROP INDEX catalogue_products_search"

    create table(:catalogue_offers) do
      add :product_id, references(:catalogue_products, on_delete: :delete_all), null: false
      add :scope, :string, null: false
      add :price, :decimal, null: false
      add :in_stock, :boolean, null: false
      add :checked_at, :utc_datetime_usec, null: false
    end

    create unique_index(:catalogue_offers, [:product_id, :scope])
    create index(:catalogue_offers, [:scope, :checked_at])

    create table(:catalogue_searches) do
      add :supermarket, :string, null: false
      add :scope, :string, null: false
      add :query, :text, null: false
      add :product_ids, {:array, :bigint}, null: false
      add :checked_at, :utc_datetime_usec, null: false
    end

    create unique_index(:catalogue_searches, [:supermarket, :scope, :query])
  end
end
