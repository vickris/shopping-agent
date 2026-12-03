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
      {:ok, token} ->
        case Repo.get_by(Rider, token: token) do
          %Rider{customer_id: nil} = rider ->
            rider

          %Rider{customer_id: id} = rider ->
            user = Repo.get(DealAgent.Accounts.Customer, id)

            if DealAgent.Accounts.Roles.has?(user, "rider") and user.rider_status == "approved",
              do: rider

          _ ->
            nil
        end

      _ ->
        nil
    end
  end

  def eligible_account?(%Rider{customer_id: nil}), do: true

  def eligible_account?(%Rider{customer_id: id}) do
    user = Repo.get(DealAgent.Accounts.Customer, id)
    DealAgent.Accounts.Roles.has?(user, "rider") and user.rider_status == "approved"
  end

  def availability(rider, available) do
    if eligible_account?(rider),
      do: rider |> Ecto.Changeset.change(available: available) |> Repo.update(),
      else: {:error, :forbidden}
  end

  def jobs(rider) do
    Repo.all(
      from o in Order,
        where:
          o.rider_id == ^rider.id or
            (o.status == "awaiting_rider" and is_nil(o.branch_id) and ^rider.available),
        order_by: o.inserted_at,
        limit: 100
    )
  end

  def assigned_jobs(rider, history \\ false) do
    query =
      from o in Order, where: o.rider_id == ^rider.id, order_by: [desc: o.inserted_at], limit: 50

    query =
      if history,
        do: from(o in query, where: o.status in ["delivered", "cancelled"]),
        else: from(o in query, where: o.status not in ["delivered", "cancelled"])

    Repo.all(query)
  end

  def accept(id, rider_id) do
    Repo.transaction(fn ->
      Ecto.Adapters.SQL.query!(Repo, "SELECT pg_advisory_xact_lock(73419025)", [], log: false)
      order = Orders.lock(id)

      if order.branch_id do
        pending = DealAgent.Dispatch.Matching.pending(rider_id)
        unless Enum.any?(pending, &(&1.order_id == id)), do: Repo.rollback(:offer_required)
      end

      rider =
        with {:ok, uuid} <- Ecto.UUID.cast(rider_id),
             %Rider{} = rider <-
               Repo.one(from r in Rider, where: r.id == ^uuid, lock: "FOR UPDATE"),
             do: rider

      unless is_struct(rider, Rider), do: Repo.rollback(:rider_unavailable)

      if not eligible_account?(rider) or not rider.available or
           Repo.exists?(
             from o in Order,
               where: o.rider_id == ^rider.id and o.status not in ["delivered", "cancelled"]
           ),
         do: Repo.rollback(:rider_unavailable)

      Repo.update!(Ecto.Changeset.change(rider, delivery_tracking_enabled: false))

      case Orders.transition(id, "assigned", %{"rider" => rider.name}) do
        {:ok, order} ->
          Repo.update_all(
            from(o in DealAgent.Dispatch.Offer,
              where: o.order_id == ^id and o.status == "pending"
            ),
            set: [status: "accepted", closed_at: DealAgent.Dispatch.Matching.now()]
          )

          order |> Ecto.Changeset.change(rider_id: rider.id) |> Repo.update!()

        {:error, reason} ->
          Repo.rollback(reason)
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
