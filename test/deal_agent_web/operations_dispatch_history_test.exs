defmodule DealAgentWeb.OperationsDispatchHistoryTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest

  test "only administrators can view dispatch history and GPS exclusion reasons", %{conn: conn} do
    alias DealAgent.{Dispatch, Dispatch.Matching, Orders}
    {admin_conn, _} = log_in_customer(conn, %{roles: ["admin"]})
    {:ok, rider} = Dispatch.create_rider(%{"name" => "Test rider"})
    {:ok, rider} = Dispatch.availability(rider, true)
    {:ok, rider} = Matching.location(rider, %{"latitude" => -1.301, "longitude" => 36.8})

    {:ok, branch} =
      Matching.create_branch(%{
        "store" => "naivas",
        "name" => "Test branch",
        "latitude" => -1.3,
        "longitude" => 36.8
      })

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
          "address" => "Local test address",
          "branch_id" => branch.id
        }
      )

    {:ok, offer} = Matching.offer_next(order.id)
    {:ok, _} = Matching.respond(offer.id, rider.id, "decline")
    {:ok, _} = Matching.location(rider, %{"latitude" => 37.785834, "longitude" => -122.406417})
    {:ok, view, _} = live(admin_conn, "/operations")
    assert has_element?(view, "#dispatch-history-#{order.id}", "Test rider")
    assert has_element?(view, "#dispatch-history-#{order.id}", "declined")

    assert has_element?(
             view,
             "#dispatch-history-#{order.id}",
             "No client acknowledgement recorded"
           )

    assert has_element?(view, "#rider-readiness-#{rider.id}", "Outside radius")
    assert get(build_conn(), "/operations").status == 403
  end
end
