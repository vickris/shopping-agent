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
  end

  def set_branch(order_id, branch_id) do
    locked(fn ->
      order = Orders.lock(order_id)
      branch = Repo.get(Branch, branch_id)

      unless order.status == "awaiting_rider" and branch && branch.store == order.store,
        do: Repo.rollback(:invalid_branch)

      Repo.update_all(from(o in Offer, where: o.order_id == ^order.id and o.status == "pending"),
        set: [status: "withdrawn"]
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
    attempted = Repo.all(from o in Offer, where: o.order_id == ^order.id, select: o.rider_id)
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
      |> Enum.reject(&(&1.id in (attempted ++ reserved ++ busy)))
      |> Enum.map(&{distance(branch.latitude, branch.longitude, &1.latitude, &1.longitude), &1})
      |> Enum.filter(fn {km, _} -> km <= 5 end)
      |> Enum.sort_by(fn {km, r} -> {km, r.id} end)
      |> List.first()

    case rider do
      nil ->
        nil

      {_, r} ->
        Repo.insert!(%Offer{
          order_id: order.id,
          rider_id: r.id,
          expires_at: DateTime.add(now(), 30)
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
            status: if(action == "accept", do: "accepted", else: "declined")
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

  def tick do
    locked(fn -> expire() end)

    ids =
      Repo.all(
        from o in Order,
          where: o.status == "awaiting_rider" and not is_nil(o.branch_id),
          select: o.id
      )

    Enum.each(ids, &offer_next/1)
    :ok
  end

  defp expire do
    waiting = from o in Order, where: o.status == "awaiting_rider", select: o.id

    Repo.update_all(
      from(o in Offer, where: o.status == "pending" and o.order_id not in subquery(waiting)),
      set: [status: "withdrawn"]
    )

    Repo.update_all(from(o in Offer, where: o.status == "pending" and o.expires_at <= ^now()),
      set: [status: "expired"]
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
