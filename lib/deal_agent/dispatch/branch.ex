defmodule DealAgent.Dispatch.Branch do
  use Ecto.Schema
  import Ecto.Changeset
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "store_branches" do
    field :store, :string
    field :name, :string
    field :latitude, :float
    field :longitude, :float
    field :retailer_id, :string
    field :coordinate_source, :string
    field :observed_at, :utc_datetime
    field :source_url, :string
    field :aliases, {:array, :string}, default: []
  end

  def changeset(branch, attrs) do
    branch
    |> cast(attrs, [
      :store,
      :name,
      :latitude,
      :longitude,
      :retailer_id,
      :coordinate_source,
      :observed_at,
      :source_url,
      :aliases
    ])
    |> validate_required([:store, :name, :latitude, :longitude])
    |> validate_inclusion(:store, ~w(carrefour quickmart naivas foodplus))
    |> validate_length(:name, min: 1, max: 150)
    |> validate_length(:retailer_id, max: 150)
    |> unique_constraint([:store, :retailer_id])
    |> validate_number(:latitude, greater_than_or_equal_to: -90, less_than_or_equal_to: 90)
    |> validate_number(:longitude, greater_than_or_equal_to: -180, less_than_or_equal_to: 180)
  end
end
