defmodule DealAgent.Orders.Rider do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "riders" do
    field :latitude, :float
    field :longitude, :float
    field :location_updated_at, :utc_datetime
    field :customer_id, Ecto.UUID
    field :name, :string
    field :token, Ecto.UUID, autogenerate: true
    field :available, :boolean, default: false
    field :delivery_tracking_enabled, :boolean, default: false
    timestamps(type: :utc_datetime)
  end
end
