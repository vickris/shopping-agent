defmodule DealAgentWeb.ReorderTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias DealAgent.Orders

  defp plan,
    do: %{
      store: "carrefour",
      products: [
        %{
          id: "milk-1",
          name: "Brookside Whole Milk 1L",
          query: "milk",
          packs: 2,
          expected_price: "100",
          url: "https://www.carrefour.ke/milk/p/milk-1"
        }
      ],
      selected_count: 1,
      skipped_count: 0,
      estimated_total: "200"
    }

  test "reorder fetches current Carrefour prices and preserves original order", %{conn: conn} do
    {conn, customer} = log_in_customer(conn)

    {:ok, original} =
      Orders.place_for(customer, plan(), %{
        "request_key" => Ecto.UUID.generate(),
        "customer_name" => "Customer",
        "phone" => "0712345678",
        "address" => "Local test address"
      })

    {:ok, view, _} = live(conn, "/account/orders/#{original.id}/reorder")
    render_async(view, 2000)
    assert has_element?(view, "#reorder-notice", "Previous grocery estimate: KES 200.00")
    assert has_element?(view, ".carrefour-product", "KES 189.00")
    refute has_element?(view, ".store-heading.store-naivas")
    refute has_element?(view, ".carrefour-selection")
    assert has_element?(view, "#carrefour-total button[disabled]")

    view
    |> element("[phx-click='select-product'][phx-value-product-id='milk-1']")
    |> render_click()

    assert has_element?(view, "#carrefour-total", "KES 378.00")
    view |> element("#carrefour-total button") |> render_click()
    assert has_element?(view, "#order-review", "378")
    assert Decimal.equal?(Orders.get(original.id).estimated_total, 200)
    assert length(Orders.list_for_customer(customer.id)) == 1

    result =
      view
      |> form("#place-order-form",
        order: %{customer_name: "Customer", phone: "0712345678", address: "Local test address"}
      )
      |> render_submit()

    assert {:error, {:redirect, _}} = result
    assert [_, _] = orders = Orders.list_for_customer(customer.id)
    fresh = Enum.find(orders, &(&1.id != original.id))
    assert Decimal.equal?(fresh.estimated_total, 378)
    assert hd(fresh.placed_items)["packs"] == 2
    assert hd(Orders.get(original.id).placed_items)["expected_price"] == "100"
  end

  test "reorder requires the owning customer", %{conn: conn} do
    {owner_conn, customer} = log_in_customer(conn)

    {:ok, original} =
      Orders.place_for(customer, plan(), %{
        "request_key" => Ecto.UUID.generate(),
        "customer_name" => "Customer",
        "phone" => "0712345678",
        "address" => "Local test address"
      })

    path = "/account/orders/#{original.id}/reorder"
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, path)
    {other_conn, _} = log_in_customer(conn)
    assert {:error, {:redirect, %{to: "/account/orders"}}} = live(other_conn, path)
    assert {:ok, _, _} = live(owner_conn, path)
  end

  test "manual entry keeps live product search usable when assistant credentials are missing", %{
    conn: conn
  } do
    old = Application.get_env(:deal_agent, :shopping_agent_llm)
    Application.put_env(:deal_agent, :shopping_agent_llm, {DealAgent.LLM.OpenAI, []})
    on_exit(fn -> Application.put_env(:deal_agent, :shopping_agent_llm, old) end)
    {:ok, view, _} = live(conn, "/")
    view |> form("#chat-form", chat: %{message: "milk"}) |> render_submit()
    render_async(view, 2000)
    assert has_element?(view, "#manual-item-form")

    view
    |> form("#manual-item-form",
      shopping_item: %{item_name: "milk", quantity: "1", unit: "litre"},
      store: "carrefour"
    )
    |> render_submit()

    render_async(view, 2000)
    assert has_element?(view, ".carrefour-product", "KES 189.00")
    refute has_element?(view, ".store-heading.store-naivas")
  end
end
