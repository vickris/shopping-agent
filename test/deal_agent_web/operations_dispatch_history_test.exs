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
    refute has_element?(view, "#rider-assignment-modal")
    refute has_element?(view, "#dispatch-history-#{order.id}")
    view |> element("#ops-order-#{order.id} button", "See rider assignment") |> render_click()
    assert has_element?(view, "#rider-assignment-modal [role='dialog']")
    assert has_element?(view, "#rider-assignment-modal-title", String.slice(order.id, 0, 8))
    assert has_element?(view, "#dispatch-history-#{order.id}", "Test rider")
    assert has_element?(view, "#dispatch-history-#{order.id}", "declined")

    assert has_element?(
             view,
             "#dispatch-history-#{order.id}",
             "No client acknowledgement recorded"
           )

    assert has_element?(view, "#rider-readiness-#{rider.id}", "Outside radius")
    send(view.pid, :refresh)
    render(view)
    assert has_element?(view, "#rider-assignment-modal #dispatch-history-#{order.id}", "declined")
    render_click(view, "close-rider-assignment", %{})
    refute has_element?(view, "#rider-assignment-modal")
    assert has_element?(view, "#ops-order-#{order.id} button", "See rider assignment")
    assert get(build_conn(), "/operations").status == 403
  end
end
