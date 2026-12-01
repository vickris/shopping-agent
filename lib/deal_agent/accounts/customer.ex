defmodule DealAgent.Accounts.Customer do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "customers" do
    field :saved_naivas_stores, {:array, :string}, default: []
    field :roles, {:array, :string}, default: ["customer"]
    field :rider_status, :string, default: "not_applied"
    field :phone, :string
    field :google_sub, :string
    field :email, :string
    field :name, :string
    timestamps(type: :utc_datetime)
  end
end
