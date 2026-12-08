defmodule DealAgentWeb.OrderFlowTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest

  test "customer reviews selected store and places an order without supermarket checkout", %{
    conn: conn
  } do
    {conn, _customer} = log_in_customer(conn)
    {:ok, view, _} = live(conn, "/")

    view
    |> form("#chat-form", chat: %{message: "1 litre of milk"})
    |> render_submit()

    render_async(view, 2000)
    render_async(view, 2000)

    view
    |> element("[phx-click='select-product'][phx-value-product-id='milk-1']")
    |> render_click()

    view
    |> element("button[phx-click='review-order'][phx-value-store='carrefour']")
    |> render_click()

    assert has_element?(view, "#order-review", "Review your Carrefour order")
    refute has_element?(view, "button[phx-click='shop-now']")

    result =
      view
      |> form("#place-order-form",
        order: %{customer_name: "Chris", phone: "0700000000", address: "Nairobi home"}
      )
      |> render_submit()

    {:error, {:redirect, %{to: path}}} = result
    {:ok, tracking, _} = live(conn, path)
    assert has_element?(tracking, "#order-status", "Awaiting rider")

    assert [%{store: "carrefour", payment_status: "arrangement_pending"}] =
             DealAgent.Orders.list()
  end

  test "tracking requires signed link", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, "/orders/invalid")
  end
end
