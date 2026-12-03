defmodule DealAgentWeb.OrdersWorkspaceTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias DealAgent.{Orders, Repo}

  test "order history filters are scoped to the signed-in customer and keep detail links", %{
    conn: conn
  } do
    {conn, customer} = log_in_customer(conn)
    {_other_conn, other} = log_in_customer(build_conn())

    plan = %{
      store: "carrefour",
      products: [%{name: "Milk", packs: 2, expected_price: "100"}],
      estimated_total: "200"
    }

    create = fn user, status ->
      {:ok, order} =
        Orders.place_for(user, plan, %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Test",
          "phone" => "0700000000",
          "address" => "Test delivery address"
        })

      order |> Ecto.Changeset.change(status: status) |> Repo.update!()
    end

    active = create.(customer, "shopping")
    delivered = create.(customer, "delivered")
    cancelled = create.(customer, "cancelled")
    private = create.(other, "shopping")
    {:ok, view, _} = live(conn, "/account/orders")
    assert has_element?(view, "#history-order-#{active.id}")
    assert has_element?(view, "#history-order-#{delivered.id}")
    refute has_element?(view, "#history-order-#{private.id}")
    refute render(view) =~ "Account ID:"
    view |> element("a[href='/account/orders?status=active']") |> render_click()
    assert has_element?(view, "#history-order-#{active.id}")
    refute has_element?(view, "#history-order-#{delivered.id}")
    refute has_element?(view, "#history-order-#{cancelled.id}")
    view |> element("a[href='/account/orders?status=delivered']") |> render_click()

    assert has_element?(
             view,
             "#history-order-#{delivered.id} a[href='/account/orders/#{delivered.id}']"
           )

    refute has_element?(view, "#history-order-#{active.id}")
    {:ok, detail, _} = live(conn, "/account/orders/#{active.id}")

    assert has_element?(
             detail,
             "ol[aria-label='Order progress'] li[aria-current='step']",
             "Shopping"
           )

    assert has_element?(detail, "li[data-complete='true']", "Assigned")
    assert has_element?(detail, "#current-basket-subtotal", "200.00")
    assert has_element?(detail, "aside[aria-label='Order summary']")
  end
end
