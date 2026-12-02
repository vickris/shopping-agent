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
      do:
        rider
        |> Ecto.Changeset.change()
        |> Ecto.Changeset.force_change(:delivery_tracking_enabled, enabled)
        |> Repo.update()
        |> broadcast_result(),
      else: {:error, :no_active_delivery}
  end

  def broadcast_result({:ok, rider} = result) do
    Phoenix.PubSub.broadcast(
      DealAgent.PubSub,
      "rider-location:#{rider.id}",
      :rider_location_updated
    )

    result
  end

  def broadcast_result(result), do: result

  def delivery_location(rider, %{"order_id" => id, "timestamp" => stamp} = attrs)
      when is_number(stamp) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    with {:ok, id} <- Ecto.UUID.cast(id),
         {:ok, %{accuracy: accuracy} = point} when accuracy <= 200 <-
           Coordinates.normalize(attrs),
         {:ok, recorded} <- DateTime.from_unix(round(stamp), :millisecond),
         age when age >= -30 and age <= 90 <- DateTime.diff(now, recorded) do
      recorded =
        if DateTime.compare(recorded, now) == :gt,
          do: now,
          else: DateTime.truncate(recorded, :second)

      Repo.transaction(fn ->
        order = Orders.lock(id)
        current = Repo.one!(from r in Rider, where: r.id == ^rider.id, lock: "FOR UPDATE")

        unless order && order.rider_id == current.id && order.status == "out_for_delivery" &&
                 current.delivery_tracking_enabled &&
                 DealAgent.Dispatch.eligible_account?(current),
               do: Repo.rollback(:no_active_delivery)

        if current.location_updated_at &&
             DateTime.compare(recorded, current.location_updated_at) == :lt do
          current
        else
          current
          |> Ecto.Changeset.change(
            latitude: point.latitude,
            longitude: point.longitude,
            location_updated_at: recorded
          )
          |> Repo.update!(log: false)
        end
      end)
      |> broadcast_result()
    else
      _ -> {:error, :invalid_fix}
    end
  end

  def delivery_location(_, _), do: {:error, :invalid_fix}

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
