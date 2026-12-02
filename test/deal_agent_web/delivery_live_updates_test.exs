defmodule DealAgentWeb.DeliveryLiveUpdatesTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias DealAgent.{Dispatch, Delivery.Tracking, Orders, Repo}

  test "background rider fixes refresh customer arrival without a page reload", %{conn: conn} do
    {customer_conn, customer} = log_in_customer(conn)
    {:ok, rider} = Dispatch.create_rider(%{"name" => "Live delivery rider"})
    {:ok, other} = Dispatch.create_rider(%{"name" => "Another rider"})

    {:ok, order} =
      Orders.place_for(
        customer,
        %{
          store: "naivas",
          products: [%{name: "Milk", packs: 1, expected_price: "100"}],
          estimated_total: "100"
        },
        %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Test",
          "phone" => "0700000000",
          "address" => "Test delivery address"
        }
      )

    Repo.update!(
      Ecto.Changeset.change(order,
        status: "out_for_delivery",
        rider_id: rider.id,
        delivery_latitude: -1.3,
        delivery_longitude: 36.8
      )
    )

    Repo.update!(
      Ecto.Changeset.change(rider,
        delivery_tracking_enabled: true,
        latitude: -1.31,
        longitude: 36.8,
        location_updated_at: DateTime.add(DateTime.utc_now() |> DateTime.truncate(:second), -300)
      )
    )

    {:ok, view, _} = live(customer_conn, "/account/orders/#{order.id}")
    assert has_element?(view, "#delivery-tracking", "Live tracking is reconnecting")
    refute has_element?(view, "#delivery-destination")
    assert has_element?(view, "#delivery-tracking", "Delivery point saved")

    attrs = %{
      order_id: order.id,
      latitude: -1.305,
      longitude: 36.8,
      accuracy: 10,
      timestamp: System.system_time(:millisecond)
    }

    other_conn = build_conn() |> put_req_header("authorization", "Bearer " <> other.token)
    assert post(other_conn, "/api/rider/delivery-location", attrs).status == 409
    own = build_conn() |> put_req_header("authorization", "Bearer " <> rider.token)
    assert post(own, "/api/rider/delivery-location", attrs).status == 200
    # No manual refresh message: PubSub carries the change to the customer.
    assert has_element?(view, "#delivery-countdown-#{order.id}")
    assert has_element?(view, "#delivery-tracking", "Rider is approximately")
    assert {:ok, _} = Tracking.sharing(Repo.get!(DealAgent.Orders.Rider, rider.id), false)

    assert has_element?(
             view,
             "#delivery-tracking",
             "Waiting for your rider to share a live delivery location"
           )

    assert post(own, "/api/rider/delivery-location", attrs).status == 409
  end
end
