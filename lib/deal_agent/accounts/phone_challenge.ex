defmodule DealAgent.Accounts.PhoneChallenge do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "phone_challenges" do
    field :phone, :string
    field :code_hash, :binary
    field :provider, :string
    field :attempts, :integer, default: 0
    field :consumed, :boolean, default: false
    field :expires_at, :utc_datetime
  end
end
