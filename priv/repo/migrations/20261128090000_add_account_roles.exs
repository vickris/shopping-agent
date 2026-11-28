defmodule DealAgent.Repo.Migrations.AddAccountRoles do
  use Ecto.Migration

  def change do
    alter table(:customers) do
      add :roles, {:array, :string}, null: false, default: ["customer"]
      add :rider_status, :string, null: false, default: "not_applied"
    end

    alter table(:riders) do
      add :customer_id, references(:customers, type: :uuid)
    end

    create unique_index(:riders, [:customer_id])
  end
end
