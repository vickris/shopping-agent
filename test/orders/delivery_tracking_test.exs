defmodule DealAgent.DeliveryTrackingTest do
  use DealAgent.DataCase
  alias DealAgent.Delivery.Tracking
  alias DealAgent.Orders.Order
  alias DealAgent.Orders.Rider

  test "distance countdown is anchored to the rider fix and pauses when stale" do
    now = ~U[2026-12-01 10:00:00Z]
    order = %Order{status: "out_for_delivery", delivery_latitude: -1.3, delivery_longitude: 36.8}

    rider = %Rider{
      delivery_tracking_enabled: true,
      latitude: -1.31,
      longitude: 36.8,
      location_updated_at: now
    }

    assert Tracking.estimate(order, %{rider | delivery_tracking_enabled: false}, now).status ==
             :location_unavailable

    eta = Tracking.estimate(order, rider, now)
    assert eta.status == :ready
    assert eta.distance_km > 1 and eta.distance_km < 1.2
    later = Tracking.estimate(order, rider, DateTime.add(now, 30))
    assert later.arrival == eta.arrival
    assert later.remaining_seconds == eta.remaining_seconds - 30
    assert Tracking.estimate(order, rider, DateTime.add(now, 120)).status == :location_stale

    assert Tracking.estimate(order, %{rider | location_updated_at: DateTime.add(now, 1)}, now).status ==
             :location_stale

    moved =
      Tracking.estimate(
        order,
        %{rider | latitude: -1.305, location_updated_at: DateTime.add(now, 30)},
        DateTime.add(now, 30)
      )

    assert moved.distance_km < eta.distance_km
    assert moved.remaining_seconds < later.remaining_seconds
  end

  test "no invented ETA before departure, without destination/GPS, or after completion" do
    now = DateTime.utc_now()
    order = %Order{status: "shopping"}
    assert Tracking.estimate(order, nil, now).status == :not_departed
    order = %{order | status: "out_for_delivery"}
    assert Tracking.estimate(order, nil, now).status == :missing_destination
    order = %{order | delivery_latitude: -1.3, delivery_longitude: 36.8}
    assert Tracking.estimate(order, nil, now).status == :location_unavailable
    assert Tracking.estimate(%{order | status: "delivered"}, nil, now).status == :delivered
    assert Tracking.estimate(%{order | status: "cancelled"}, nil, now).status == :cancelled
  end
end
