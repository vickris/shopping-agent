defmodule DealAgent.Repo.Migrations.CreateRiderMobileSessions do
  use Ecto.Migration

  def change do
    create table(:rider_mobile_codes, primary_key: false) do
      add :code_hash, :binary, primary_key: true
      add :rider_id, references(:riders, type: :uuid, on_delete: :delete_all), null: false
      add :expires_at, :utc_datetime, null: false
    end

    create table(:rider_mobile_sessions, primary_key: false) do
      add :token_hash, :binary, primary_key: true
      add :rider_id, references(:riders, type: :uuid, on_delete: :delete_all), null: false
      add :expires_at, :utc_datetime, null: false
    end

    create index(:rider_mobile_codes, [:rider_id])
    create index(:rider_mobile_sessions, [:rider_id])
  end
end
