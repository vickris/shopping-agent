defmodule DealAgent.Orders.Draft do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "order_drafts" do
    field :plan, :map
    field :expires_at, :utc_datetime
  end
end
