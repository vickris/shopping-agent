defmodule DealAgent.Catalogue.Offer do
  use Ecto.Schema

  schema "catalogue_offers" do
    field :product_id, :integer
    field :scope, :string
    field :price, :decimal
    field :regular_price, :decimal
    field :in_stock, :boolean
    field :checked_at, :utc_datetime_usec
  end
end
