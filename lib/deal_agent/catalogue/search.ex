defmodule DealAgent.Catalogue.Search do
  use Ecto.Schema

  schema "catalogue_searches" do
    field :supermarket, :string
    field :scope, :string
    field :query, :string
    field :product_ids, {:array, :integer}
    field :checked_at, :utc_datetime_usec
  end
end
