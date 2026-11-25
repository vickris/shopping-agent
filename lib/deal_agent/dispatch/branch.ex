defmodule DealAgent.Dispatch.Branch do
  use Ecto.Schema
  import Ecto.Changeset
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "store_branches" do
    field :store, :string
    field :name, :string
    field :latitude, :float
    field :longitude, :float
  end

  def changeset(branch, attrs) do
    branch
    |> cast(attrs, [:store, :name, :latitude, :longitude])
    |> validate_required([:store, :name, :latitude, :longitude])
    |> validate_inclusion(:store, ~w(carrefour quickmart naivas foodplus))
    |> validate_length(:name, max: 150)
    |> validate_number(:latitude, greater_than_or_equal_to: -90, less_than_or_equal_to: 90)
    |> validate_number(:longitude, greater_than_or_equal_to: -180, less_than_or_equal_to: 180)
  end
end
