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

  test "delivery fixes are scoped to the active rider and reject stale or inaccurate GPS" do
    alias DealAgent.{Dispatch, Orders, Repo}
    {:ok, rider} = Dispatch.create_rider(%{"name" => "Delivery rider"})
    {:ok, other} = Dispatch.create_rider(%{"name" => "Other rider"})

    {:ok, order} =
      Orders.place(
        %{
          store: "naivas",
          products: [%{name: "Milk", packs: 1, expected_price: "100"}],
          estimated_total: "100"
        },
        %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Test",
          "phone" => "0700000000",
          "address" => "Test address"
        }
      )

    Repo.update!(Ecto.Changeset.change(order, status: "out_for_delivery", rider_id: rider.id))
    unshared_rider = rider
    {:ok, rider} = Tracking.sharing(rider, true)
    Phoenix.PubSub.subscribe(DealAgent.PubSub, "rider-location:#{rider.id}")

    fix = %{
      "order_id" => order.id,
      "latitude" => -1.31,
      "longitude" => 36.8,
      "accuracy" => 15,
      "timestamp" => System.system_time(:millisecond)
    }

    assert {:error, :no_active_delivery} = Tracking.delivery_location(other, fix)

    assert {:error, :invalid_fix} =
             Tracking.delivery_location(rider, Map.put(fix, "accuracy", 201))

    assert {:error, :invalid_fix} =
             Tracking.delivery_location(rider, Map.update!(fix, "timestamp", &(&1 - 120_000)))

    assert {:ok, updated} = Tracking.delivery_location(rider, fix)
    assert updated.latitude == -1.31
    assert_receive :rider_location_updated

    assert {:ok, unchanged} =
             Tracking.delivery_location(
               rider,
               Map.merge(fix, %{"timestamp" => fix["timestamp"] - 10000, "latitude" => -1.5})
             )

    assert unchanged.latitude == updated.latitude
    {:ok, rider} = Tracking.sharing(unshared_rider, false)
    refute Repo.get!(DealAgent.Orders.Rider, rider.id).delivery_tracking_enabled
    assert {:error, :no_active_delivery} = Tracking.delivery_location(rider, fix)
    Repo.update!(Ecto.Changeset.change(Orders.get(order.id), status: "delivered"))
    assert {:error, :no_active_delivery} = Tracking.delivery_location(rider, fix)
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
