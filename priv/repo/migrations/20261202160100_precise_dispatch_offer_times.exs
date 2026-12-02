defmodule DealAgent.Repo.Migrations.PreciseDispatchOfferTimes do
  use Ecto.Migration

  def change do
    alter table(:dispatch_offers) do
      modify :created_at, :utc_datetime_usec, from: :utc_datetime
    end
  end
end
