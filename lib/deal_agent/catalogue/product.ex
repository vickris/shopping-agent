defmodule DealAgent.Catalogue.Product do
  use Ecto.Schema

  schema "catalogue_products" do
    field :supermarket, :string
    field :external_id, :string
    field :name, :string
    field :brand, :string
    field :url, :string
    field :image_url, :string
    field :quantity, :decimal
    field :unit, :string
    field :search_text, :string
    field :checked_at, :utc_datetime_usec
  end
end
