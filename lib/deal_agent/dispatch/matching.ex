defmodule DealAgent.Dispatch.Matching do
  @moduledoc "Durable, sequential nearby-rider offers. All allocation operations share a database transaction lock."
  import Ecto.Query
  alias DealAgent.{Repo, Orders}
  alias DealAgent.Orders.{Order, Rider}
  alias DealAgent.Dispatch.{Branch, Offer}
  def now, do: DateTime.utc_now() |> DateTime.truncate(:second)
  def create_branch(attrs), do: %Branch{} |> Branch.changeset(attrs) |> Repo.insert()
  def branches(store), do: Repo.all(from b in Branch, where: b.store == ^store, order_by: b.name)

  def location(rider, attrs) do
    rider
    |> Ecto.Changeset.cast(attrs, [:latitude, :longitude])
    |> Ecto.Changeset.validate_required([:latitude, :longitude])
    |> Ecto.Changeset.validate_number(:latitude,
      greater_than_or_equal_to: -90,
      less_than_or_equal_to: 90
    )
    |> Ecto.Changeset.validate_number(:longitude,
      greater_than_or_equal_to: -180,
      less_than_or_equal_to: 180
    )
    |> Ecto.Changeset.put_change(:location_updated_at, now())
    |> Repo.update(log: false)
    |> DealAgent.Delivery.Tracking.broadcast_result()
  end

  def set_branch(order_id, branch_id) do
    locked(fn ->
      order = Orders.lock(order_id)
      branch = Repo.get(Branch, branch_id)

      unless order.status == "awaiting_rider" and branch && branch.store == order.store,
        do: Repo.rollback(:invalid_branch)

      Repo.update_all(from(o in Offer, where: o.order_id == ^order.id and o.status == "pending"),
        set: [status: "withdrawn", closed_at: now()]
      )

      Repo.update!(Ecto.Changeset.change(order, branch_id: branch.id))
    end)
  end

  def offer_next(order_id) do
    locked(fn ->
      expire()
      order = Orders.lock(order_id)
      unless order.status == "awaiting_rider", do: Repo.rollback(:invalid_status)

      existing =
        Repo.one(from o in Offer, where: o.order_id == ^order.id and o.status == "pending")

      existing || allocate(order)
    end)
  end

  defp allocate(order) do
    branch = order.branch_id && Repo.get(Branch, order.branch_id)
    unless branch, do: Repo.rollback(:branch_required)
    cutoff = DateTime.add(now(), -120)
    attempts = Repo.all(from o in Offer, where: o.order_id == ^order.id)
    attempted = Enum.map(attempts, & &1.rider_id)
    retry_cutoff = DateTime.add(now(), -120)

    excluded =
      attempts
      |> Enum.filter(fn offer ->
        offer.status in ["declined", "accepted", "pending"] or
          (offer.status == "expired" and DateTime.compare(offer.expires_at, retry_cutoff) == :gt)
      end)
      |> Enum.map(& &1.rider_id)

    reserved = Repo.all(from o in Offer, where: o.status == "pending", select: o.rider_id)

    busy =
      Repo.all(
        from o in Order,
          where: not is_nil(o.rider_id) and o.status not in ["cancelled", "delivered"],
          select: o.rider_id
      )

    candidates =
      Repo.all(
        from r in Rider,
          where:
            r.available and r.location_updated_at > ^cutoff and not is_nil(r.latitude) and
              not is_nil(r.longitude)
      )

    rider =
      candidates
      |> Enum.filter(&DealAgent.Dispatch.eligible_account?/1)
      |> Enum.reject(&(&1.id in (excluded ++ reserved ++ busy)))
      |> Enum.map(&{distance(branch.latitude, branch.longitude, &1.latitude, &1.longitude), &1})
      |> Enum.filter(fn {km, _} -> km <= 5 end)
      |> Enum.sort_by(fn {km, r} -> {if(r.id in attempted, do: 1, else: 0), km, r.id} end)
      |> List.first()

    case rider do
      nil ->
        nil

      {km, r} ->
        Repo.insert!(%Offer{
          order_id: order.id,
          rider_id: r.id,
          expires_at: DateTime.add(now(), 30),
          created_at: DateTime.utc_now(),
          distance_km: Float.round(km, 3),
          pickup_name: branch.name
        })
    end
  end

  def respond(offer_id, rider_id, action) when action in ["accept", "decline"] do
    result =
      locked(fn ->
        expire()
        offer = Repo.get(Offer, offer_id)

        unless offer && offer.rider_id == rider_id && offer.status == "pending",
          do: Repo.rollback(:offer_unavailable)

        order = Orders.lock(offer.order_id)
        unless order.status == "awaiting_rider", do: Repo.rollback(:offer_unavailable)

        if action == "accept" do
          case DealAgent.Dispatch.accept(order.id, rider_id) do
            {:ok, _} -> :ok
            {:error, reason} -> Repo.rollback(reason)
          end
        end

        Repo.update!(
          Ecto.Changeset.change(offer,
            status: if(action == "accept", do: "accepted", else: "declined"),
            closed_at: now()
          )
        )
      end)

    case result do
      {:ok, %{status: "declined"} = offer} ->
        offer_next(offer.order_id)
        result

      _ ->
        result
    end
  end

  def pickup(offer) do
    order = Repo.get!(Order, offer.order_id)
    branch = Repo.get!(Branch, order.branch_id)

    %{
      store: branch.store,
      name: branch.name,
      latitude: branch.latitude,
      longitude: branch.longitude
    }
  end

  def pending(rider_id),
    do:
      Repo.all(
        from o in Offer,
          where: o.rider_id == ^rider_id and o.status == "pending" and o.expires_at > ^now()
      )

  def readiness(rider) do
    cutoff = DateTime.add(now(), -120)
    waiting = Repo.all(from o in Order, where: o.status == "awaiting_rider", select: o.branch_id)
    branches = Repo.all(from b in Branch, where: b.id in ^Enum.reject(waiting, &is_nil/1))

    fresh =
      rider.location_updated_at && DateTime.compare(rider.location_updated_at, cutoff) == :gt

    distances =
      if fresh && is_number(rider.latitude) && is_number(rider.longitude),
        do:
          Enum.map(
            branches,
            &distance(&1.latitude, &1.longitude, rider.latitude, rider.longitude)
          ),
        else: []

    nearest = Enum.min(distances, fn -> nil end)

    busy =
      Repo.exists?(
        from o in Order,
          where: o.rider_id == ^rider.id and o.status not in ["delivered", "cancelled"]
      )

    reason =
      cond do
        busy -> "active_job"
        not rider.available -> "offline"
        not (fresh == true) -> "location_required"
        waiting == [] -> "no_waiting_orders"
        branches == [] -> "pickup_required"
        is_nil(nearest) -> "location_required"
        nearest > 5 -> "outside_radius"
        true -> "searching"
      end

    %{reason: reason, nearest_pickup_km: nearest && Float.round(nearest, 1)}
  end

  def tick do
    locked(fn -> expire() end)
    # Revisit orders that saved a confirmed store name before its coordinates
    # were available. Never infer their supermarket from a delivery address.
    Repo.all(
      from o in Order,
        where:
          o.status == "awaiting_rider" and is_nil(o.branch_id) and
            not is_nil(o.pickup_branch_name)
    )
    |> Enum.each(fn order ->
      case DealAgent.Dispatch.Catalogue.find(order.store, order.pickup_branch_name) do
        nil -> :ok
        branch -> set_branch(order.id, branch.id)
      end
    end)

    ids =
      Repo.all(
        from o in Order,
          where: o.status == "awaiting_rider" and not is_nil(o.branch_id),
          order_by: [asc: o.inserted_at, asc: o.id],
          select: o.id
      )

    Enum.each(ids, &offer_next/1)
    :ok
  end

  defp expire do
    waiting = from o in Order, where: o.status == "awaiting_rider", select: o.id

    Repo.update_all(
      from(o in Offer, where: o.status == "pending" and o.order_id not in subquery(waiting)),
      set: [status: "withdrawn", closed_at: now()]
    )

    Repo.update_all(from(o in Offer, where: o.status == "pending" and o.expires_at <= ^now()),
      set: [status: "expired", closed_at: now()]
    )
  end

  defp locked(fun) do
    Repo.transaction(fn ->
      Ecto.Adapters.SQL.query!(Repo, "SELECT pg_advisory_xact_lock(73419025)", [], log: false)
      fun.()
    end)
  end

  def distance(a, b, c, d) do
    rad = :math.pi() / 180

    h =
      :math.pow(:math.sin((c - a) * rad / 2), 2) +
        :math.cos(a * rad) * :math.cos(c * rad) * :math.pow(:math.sin((d - b) * rad / 2), 2)

    6371 * 2 * :math.asin(:math.sqrt(min(1.0, max(0.0, h))))
  end
end
