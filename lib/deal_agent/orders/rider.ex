defmodule DealAgent.Orders.Rider do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "riders" do
    field :name, :string
    field :token, Ecto.UUID, autogenerate: true
    field :available, :boolean, default: false
    timestamps(type: :utc_datetime)
  end
end
