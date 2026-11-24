defmodule DealAgent.Dispatch do
  @moduledoc "Available riders receive open jobs on their private board; acceptance is atomic."
  import Ecto.Query
  alias DealAgent.{Repo, Orders}
  alias DealAgent.Orders.{Order, Rider}
  def riders, do: Repo.all(from r in Rider, order_by: r.name)

  def create_rider(attrs) do
    %Rider{}
    |> Ecto.Changeset.cast(attrs, [:name])
    |> Ecto.Changeset.validate_required([:name])
    |> Ecto.Changeset.validate_length(:name, max: 120)
    |> Repo.insert()
  end

  def by_token(token) do
    case Ecto.UUID.cast(token) do
      {:ok, token} -> Repo.get_by(Rider, token: token)
      _ -> nil
    end
  end

  def availability(rider, available),
    do: rider |> Ecto.Changeset.change(available: available) |> Repo.update()

  def jobs(rider) do
    Repo.all(
      from o in Order,
        where: o.rider_id == ^rider.id or (o.status == "awaiting_rider" and ^rider.available),
        order_by: o.inserted_at,
        limit: 100
    )
  end

  def accept(id, rider_id) do
    Repo.transaction(fn ->
      rider =
        with {:ok, uuid} <- Ecto.UUID.cast(rider_id),
             %Rider{} = rider <-
               Repo.one(from r in Rider, where: r.id == ^uuid, lock: "FOR UPDATE"),
             do: rider

      unless is_struct(rider, Rider), do: Repo.rollback(:rider_unavailable)

      if not rider.available or
           Repo.exists?(
             from o in Order,
               where: o.rider_id == ^rider.id and o.status not in ["delivered", "cancelled"]
           ),
         do: Repo.rollback(:rider_unavailable)

      case Orders.transition(id, "assigned", %{"rider" => rider.name}) do
        {:ok, order} -> order |> Ecto.Changeset.change(rider_id: rider.id) |> Repo.update!()
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  def advance(id, rider_id, target, attrs) do
    Repo.transaction(fn ->
      order = Orders.lock(id)

      unless order.rider_id == rider_id and
               target in ["shopping", "at_counter", "out_for_delivery", "delivered"],
             do: Repo.rollback(:forbidden)

      case Orders.transition(id, target, attrs) do
        {:ok, updated} -> updated
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end
end
