defmodule DealAgent.Delivery.Tracking do
  @moduledoc "Approximate delivery ETA from a confirmed destination and a fresh rider fix. No traffic or road-routing claims."
  import Ecto.Query
  alias DealAgent.{Repo, Orders, Orders.Rider, Delivery.Coordinates, Dispatch.Matching}

  def destination(id, attrs) do
    with {:ok, %{accuracy: accuracy} = point} when accuracy <= 200 <- Coordinates.normalize(attrs) do
      Repo.transaction(fn ->
        order = Orders.lock(id)
        if order.status in ["delivered", "cancelled"], do: Repo.rollback(:closed_order)

        order
        |> Ecto.Changeset.change(
          delivery_latitude: point.latitude,
          delivery_longitude: point.longitude
        )
        |> Repo.update!(log: false)
      end)
    else
      _ -> {:error, :invalid_destination}
    end
  end

  def sharing(rider, enabled) when is_boolean(enabled) do
    active =
      Repo.exists?(
        from o in Orders.Order, where: o.rider_id == ^rider.id and o.status == "out_for_delivery"
      )

    if not enabled or (active and DealAgent.Dispatch.eligible_account?(rider)),
      do: rider |> Ecto.Changeset.change(delivery_tracking_enabled: enabled) |> Repo.update(),
      else: {:error, :no_active_delivery}
  end

  def estimate(order) do
    rider = order.rider_id && Repo.get(Rider, order.rider_id)
    estimate(order, rider, DateTime.utc_now())
  end

  def estimate(%{status: "delivered"}, _, _), do: %{status: :delivered}
  def estimate(%{status: "cancelled"}, _, _), do: %{status: :cancelled}

  def estimate(%{status: status}, _, _) when status != "out_for_delivery",
    do: %{status: :not_departed}

  def estimate(%{delivery_latitude: nil}, _, _), do: %{status: :missing_destination}
  def estimate(%{delivery_longitude: nil}, _, _), do: %{status: :missing_destination}
  def estimate(_, nil, _), do: %{status: :location_unavailable}
  def estimate(_, %{delivery_tracking_enabled: false}, _), do: %{status: :location_unavailable}
  def estimate(_, %{latitude: nil}, _), do: %{status: :location_unavailable}
  def estimate(_, %{longitude: nil}, _), do: %{status: :location_unavailable}
  def estimate(_, %{location_updated_at: nil}, _), do: %{status: :location_unavailable}

  def estimate(order, rider, now) do
    age = DateTime.diff(now, rider.location_updated_at)

    if age < 0 or age >= 120 do
      %{status: :location_stale}
    else
      km =
        Matching.distance(
          rider.latitude,
          rider.longitude,
          order.delivery_latitude,
          order.delivery_longitude
        )

      # Conservative first-version model: approximate road detour and arrival buffer.
      seconds = ceil(km * 1.3 / 20 * 3600) + 120
      arrival = DateTime.add(rider.location_updated_at, seconds)

      %{
        status: :ready,
        distance_km: Float.round(km, 1),
        arrival: arrival,
        remaining_seconds: max(0, DateTime.diff(arrival, now)),
        updated_at: rider.location_updated_at,
        stale_at: DateTime.add(rider.location_updated_at, 120),
        now: now
      }
    end
  end
end
