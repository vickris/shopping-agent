defmodule DealAgentWeb.RiderNearbyOfferTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias DealAgent.{Dispatch, Dispatch.Matching, Orders}

  test "rider enters position, goes available and sees a nearby shopping offer", %{conn: conn} do
    {:ok, branch} =
      Matching.create_branch(%{
        "store" => "carrefour",
        "name" => "Synthetic test branch",
        "latitude" => -1.3,
        "longitude" => 36.8
      })

    {:ok, rider} = Dispatch.create_rider(%{"name" => "Test rider"})
    {:ok, far} = Dispatch.create_rider(%{"name" => "Outside radius"})
    {:ok, far} = Dispatch.availability(far, true)
    {:ok, far} = Matching.location(far, %{"latitude" => -1.36, "longitude" => 36.8})
    {:ok, view, _} = live(conn, "/rider/#{rider.token}")
    assert has_element?(view, "#rider-location", "No location saved")

    view
    |> form("#rider-location-form", location: %{latitude: "-1.301", longitude: "36.8"})
    |> render_submit()

    view |> element("#rider-availability") |> render_click()

    {:ok, order} =
      Orders.place(
        %{
          store: "carrefour",
          products: [%{name: "Milk", packs: 1, expected_price: "100"}],
          estimated_total: "100"
        },
        %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Test",
          "phone" => "0700000000",
          "address" => "Local test address",
          "branch_id" => branch.id
        }
      )

    assert :ok = Matching.tick()
    assert [offer] = Matching.pending(rider.id)
    assert Matching.pending(far.id) == []
    send(view.pid, :refresh)
    assert has_element?(view, "#shopping-offer-#{offer.id}", "New shopping request within 5 km")
    refute render(view) =~ "Local test address"

    view
    |> element("button[phx-value-action='accept'][phx-value-offer_id='#{offer.id}']")
    |> render_click()

    assert Orders.get(order.id).rider_id == rider.id
    assert render(view) =~ "Local test address"
  end
end
