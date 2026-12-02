defmodule DealAgent.Dispatch.Offer do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "dispatch_offers" do
    field :order_id, Ecto.UUID
    field :rider_id, Ecto.UUID
    field :status, :string, default: "pending"
    field :expires_at, :utc_datetime
    field :created_at, :utc_datetime_usec
    field :seen_at, :utc_datetime
    field :acknowledged_via, :string
    field :closed_at, :utc_datetime
    field :distance_km, :float
    field :pickup_name, :string
  end
end
