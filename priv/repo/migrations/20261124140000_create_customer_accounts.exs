defmodule DealAgent.Repo.Migrations.CreateCustomerAccounts do
  use Ecto.Migration

  def change do
    create table(:customers, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :phone, :string
      add :google_sub, :string
      add :email, :string
      add :name, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:customers, [:phone])
    create unique_index(:customers, [:google_sub])

    create table(:customer_sessions, primary_key: false) do
      add :token_hash, :binary, primary_key: true
      add :customer_id, references(:customers, type: :uuid, on_delete: :delete_all), null: false
      add :expires_at, :utc_datetime, null: false
    end

    create index(:customer_sessions, [:customer_id])

    create table(:phone_challenges, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :phone, :string, null: false
      add :code_hash, :binary
      add :provider, :string, null: false
      add :attempts, :integer, default: 0, null: false
      add :consumed, :boolean, default: false, null: false
      add :expires_at, :utc_datetime, null: false
    end

    create table(:auth_rate_limits, primary_key: false) do
      add :key, :binary, primary_key: true
      add :hits, :integer, null: false
      add :expires_at, :utc_datetime, null: false
    end
  end
end
