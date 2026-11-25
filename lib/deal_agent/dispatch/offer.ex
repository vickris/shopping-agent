defmodule DealAgent.Dispatch.Offer do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "dispatch_offers" do
    field :order_id, Ecto.UUID
    field :rider_id, Ecto.UUID
    field :status, :string, default: "pending"
    field :expires_at, :utc_datetime
  end
end
