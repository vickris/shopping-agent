defmodule DealAgentWeb.SuggestedBasketsTest do
  use DealAgentWeb.ConnCase, async: true
  import Phoenix.LiveViewTest

  defp milk_baskets(conn) do
    {:ok, view, _} = live(conn, "/")
    view |> form("#chat-form", chat: %{message: "2 litres of milk"}) |> render_submit()
    render_async(view, 3000)
    render_async(view, 3000)
    view
  end

  test "shows complete suggested costs before the shopper selects products", %{conn: conn} do
    view = milk_baskets(conn)
    refute has_element?(view, "#basket-product-review[hidden]")
    assert has_element?(view, "#suggested-baskets[hidden]")

    for store <- ~w(carrefour quickmart naivas foodplus) do
      assert has_element?(view, ".#{store}-selection")
      refute has_element?(view, "##{store}-total[hidden]")
    end

    assert has_element?(view, "#carrefour-basket .basket-estimate", "KES 378")
    assert has_element?(view, "#quickmart-basket .basket-estimate", "KES 260")

    assert has_element?(
             view,
             "#quickmart-basket .basket-best",
             "Lowest complete grocery estimate"
           )

    assert has_element?(view, "#carrefour-basket .basket-coverage", "1 of 1 items matched")
    assert has_element?(view, "#carrefour-basket", "Awaiting delivery quote")

    view |> element("#review-carrefour-basket") |> render_click()
    refute has_element?(view, "#basket-product-review[hidden]")
    assert has_element?(view, ".carrefour-selection", "Brookside Whole Milk 1L")
    assert has_element?(view, "#quickmart-total[hidden]")
    assert has_element?(view, "#carrefour-total", "KES 378")
    view |> element("#carrefour-total [phx-click='review-order']") |> render_click()
    assert has_element?(view, ".order-review-items", "Brookside Whole Milk 1L")
  end

  test "removing the suggestion stays removed when reopening the basket", %{conn: conn} do
    view = milk_baskets(conn)
    view |> element("#review-carrefour-basket") |> render_click()
    view |> element(".carrefour-selection [phx-click='clear-selection']") |> render_click()
    assert has_element?(view, "#carrefour-basket .basket-coverage", "0 of 1 items matched")
    view |> element("[phx-click='close-basket']") |> render_click()
    view |> element("#review-carrefour-basket") |> render_click()
    refute has_element?(view, ".carrefour-selection")
  end

  test "choosing an alternative replaces the suggestion before allowing additional selections", %{
    conn: conn
  } do
    view = milk_baskets(conn)
    view |> element("#review-carrefour-basket") |> render_click()

    view
    |> element(".carrefour-product button[phx-value-product-id='milk-500']")
    |> render_click()

    refute has_element?(view, ".carrefour-selection[id$='-milk-1']")
    assert has_element?(view, "#carrefour-total", "KES 396")
    view |> element(".carrefour-product button[phx-value-product-id='milk-1']") |> render_click()
    assert has_element?(view, ".carrefour-selection[id$='-milk-500']")
    assert has_element?(view, ".carrefour-selection[id$='-milk-1']")
  end

  test "missing products do not produce a complete cheapest basket", %{conn: conn} do
    view = milk_baskets(conn)
    view |> form("#chat-form", chat: %{message: "add bread"}) |> render_submit()
    render_async(view, 3000)
    render_async(view, 3000)
    assert has_element?(view, "#carrefour-basket .basket-coverage", "1 of 2 items matched")
    assert has_element?(view, "#carrefour-basket .basket-missing", "bread")
    assert has_element?(view, "#carrefour-basket", "Partial grocery estimate")
    refute has_element?(view, ".basket-best")
    assert has_element?(view, ".basket-assumptions", "one pack")
  end
end
