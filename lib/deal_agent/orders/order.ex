defmodule DealAgent.Orders.Order do
  use Ecto.Schema
  import Ecto.Changeset
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "delivery_orders" do
    field :delivery_latitude, :float
    field :delivery_longitude, :float
    field :branch_id, Ecto.UUID
    field :pickup_branch_name, :string
    field :customer_id, Ecto.UUID
    field :placed_items, {:array, :map}, default: []
    field :request_key, Ecto.UUID
    field :store, :string
    field :items, {:array, :map}
    field :estimated_total, :decimal
    field :actual_total, :decimal
    field :counter_approved, :boolean, default: false
    field :customer_name, :string
    field :phone, :string
    field :address, :string
    field :instructions, :string
    field :status, :string, default: "awaiting_rider"
    field :rider, :string
    field :rider_id, Ecto.UUID
    field :payment_status, :string, default: "arrangement_pending"
    timestamps(type: :utc_datetime)
  end

  def changeset(order, attrs) do
    order
    |> cast(attrs, [
      :request_key,
      :pickup_branch_name,
      :store,
      :items,
      :estimated_total,
      :customer_name,
      :phone,
      :address,
      :instructions
    ])
    |> validate_required([
      :request_key,
      :store,
      :items,
      :estimated_total,
      :customer_name,
      :phone,
      :address
    ])
    |> validate_inclusion(:store, ~w(carrefour quickmart naivas foodplus))
    |> validate_length(:pickup_branch_name, max: 200)
    |> validate_length(:items, min: 1, max: 100)
    |> validate_length(:customer_name, max: 120)
    |> validate_length(:phone, min: 7, max: 30)
    |> validate_length(:address, min: 5, max: 1000)
    |> validate_length(:instructions, max: 2000)
    |> validate_number(:estimated_total, greater_than_or_equal_to: 0)
    |> unique_constraint(:request_key)
  end
end
