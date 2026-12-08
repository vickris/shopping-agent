defmodule DealAgentWeb.ShopperLiveTest do
  use DealAgentWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "saved catalogue offers render immediately and Search again retains history with current products",
       %{conn: conn} do
    product = %DealAgent.Shopping.Product{
      id: "saved-milk",
      name: "Previously found milk",
      price: Decimal.new(100),
      currency: :KES,
      quantity: Decimal.new(1),
      unit: :litre,
      supermarket: :carrefour,
      in_stock: true,
      url: "https://www.carrefour.ke/mafken/en/milk/p/saved-milk"
    }

    snapshot = %DealAgent.Shopping.SearchResult{
      supermarket: :carrefour,
      query: "milk",
      products: [product]
    }

    assert {:ok, _} = DealAgent.Catalogue.save(snapshot, [])
    {:ok, view, _} = live(conn, "/")
    view |> form("#chat-form", chat: %{message: "2 litres of milk"}) |> render_submit()
    render_async(view, 3000)
    render_async(view, 3000)
    assert has_element?(view, ".carrefour-product", "Previously found milk")
    assert has_element?(view, ".catalogue-age", "Saved catalogue")
    view |> element("[phx-click='retry-search'][phx-value-store='carrefour']") |> render_click()
    render_async(view, 3000)
    assert has_element?(view, ".carrefour-product", "Brookside Whole Milk 1L")
    assert has_element?(view, ".carrefour-product", "Previously found milk")
  end

  test "cheapest grocery request creates four search rows instead of an empty comparison", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/")

    view
    |> form("#chat-form",
      chat: %{
        message:
          "Find me the cheapest 500ml milk, six eggs, 1 litre of cooking oil and 20 litres of drinking water around Syokimau."
      }
    )
    |> render_submit()

    render_async(view, 3000)
    render_async(view, 3000)

    for name <- ["milk", "eggs", "cooking oil", "drinking water"] do
      assert has_element?(view, "#shopping-list .shopping-chip", name)
      assert has_element?(view, "#supermarket-results", "Store search: #{name}")
    end

    assert has_element?(view, "#supermarket-results", "Requested: 500 ml")
    assert has_element?(view, "#supermarket-results", "Requested: 6 each")
    assert has_element?(view, "#supermarket-results", "Requested: 20 L")
    refute has_element?(view, "#chat-messages", "Ready to compare supermarkets.")
    refute has_element?(view, "#shopping-list .shopping-chip", "Syokimau")
  end

  test "selects, resizes and removes products independently in one search row", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    view |> form("#chat-form", chat: %{message: "2 litres of milk"}) |> render_submit()
    render_async(view, 3000)
    render_async(view, 3000)

    for id <- ["milk-1", "milk-500", "milk-1"] do
      view |> element(".carrefour-product button[phx-value-product-id='#{id}']") |> render_click()
    end

    assert length(
             view
             |> element("#comparison")
             |> render()
             |> Floki.parse_fragment!()
             |> Floki.find(".carrefour-selection")
           ) == 2

    view
    |> element(".carrefour-selection[id$='-milk-500'] form")
    |> render_submit(%{"packs" => "3"})

    assert has_element?(view, "#carrefour-total", "KES 675.00")

    view
    |> element(".carrefour-selection button[phx-value-product-id='milk-1']")
    |> render_click()

    assert has_element?(view, "#carrefour-total", "KES 297.00")
    assert has_element?(view, ".carrefour-selection", "Brookside Whole Milk 500ml")
  end

  test "adds a chat message", %{conn: conn} do
    {:ok, view, _html} =
      live(conn, "/")

    view
    |> form("#chat-form",
      chat: %{
        message: "Hello shopper"
      }
    )
    |> render_submit()

    refute has_element?(view, "#shopping-item-form")

    assert has_element?(
             view,
             "#chat-messages",
             "Hello shopper"
           )
  end

  test "clear list command clears the shopping list", %{conn: conn} do
    {:ok, view, _html} =
      live(conn, "/")

    view |> form("#chat-form", chat: %{message: "1 litre of milk"}) |> render_submit()
    render_async(view, 3000)

    assert has_element?(
             view,
             "[id^='shopping-item-']",
             "milk"
           )

    view
    |> form("#chat-form",
      chat: %{message: "clear list"}
    )
    |> render_submit()

    refute has_element?(
             view,
             "[id^='shopping-item-']",
             "milk"
           )
  end

  test "adds an item through chat asynchronously", %{conn: conn} do
    {:ok, view, _html} =
      live(conn, "/")

    html =
      view
      |> form("#chat-form",
        chat: %{
          message: "Add two litres of milk"
        }
      )
      |> render_submit()

    assert html =~ "agent-thinking"

    render_async(view, 3000)

    assert has_element?(
             view,
             "[id^='shopping-item-']",
             "milk"
           )

    refute has_element?(
             view,
             "#agent-thinking"
           )
  end

  test "bare quantity request flows from chat to the Carrefour column", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view |> form("#chat-form", chat: %{message: "2 litres of milk"}) |> render_submit()
    render_async(view, 3000)
    render_async(view, 3000)

    assert has_element?(view, "#supermarket-results th", "Carrefour")
    assert has_element?(view, "#supermarket-results", "Requested: 2 L")
    assert has_element?(view, ".carrefour-product", "Brookside Whole Milk 1L")
    assert has_element?(view, ".carrefour-product", "KES 189.00")
    assert has_element?(view, ".carrefour-product", "500 ml")

    assert has_element?(
             view,
             ".carrefour-product img[alt='Brookside Whole Milk 1L'][loading='lazy']"
           )

    assert has_element?(view, ".carrefour-product .product-image-fallback", "No image")
    view |> element(".carrefour-product button[phx-value-product-id='milk-1']") |> render_click()

    assert has_element?(
             view,
             ".carrefour-selection img[src='https://images.example.com/milk-1.jpg']"
           )

    refute has_element?(view, ".carrefour-loading")
    refute has_element?(view, ".carrefour-error")
  end

  test "no returned products and failed searches have distinct states", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    add_item(view, "bread")
    render_async(view, 3000)
    assert has_element?(view, ".carrefour-empty", "No products returned")

    add_item(view, "unreadable")
    render_async(view, 3000)
    assert has_element?(view, ".carrefour-error", "did not return a readable search page")
    assert has_element?(view, ".carrefour-empty", "No products returned")
  end

  test "removing an item while search runs ignores its late result", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")
    add_item(view, "slow milk")
    assert has_element?(view, ".carrefour-loading")
    view |> element("[phx-click='remove-item']") |> render_click()
    render_async(view, 3000)
    refute has_element?(view, "#supermarket-results")
  end

  test "clear list removes the results and ignores unfinished searches", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")
    add_item(view, "slow milk")
    view |> form("#chat-form", chat: %{message: "clear list"}) |> render_submit()
    render_async(view, 3000)
    refute has_element?(view, "#supermarket-results")
  end

  test "a search can be retried", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")
    add_item(view, "milk")
    render_async(view, 3000)
    view |> element("[phx-click='retry-search'][phx-value-store='carrefour']") |> render_click()
    render_async(view, 3000)
    assert has_element?(view, ".carrefour-product", "KES 189.00")
  end

  test "selects, edits and clears multiple products with deterministic totals", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    add_item(view, "milk")
    render_async(view, 3000)
    assert has_element?(view, "#carrefour-total", "KES 378.00")

    view
    |> element("[phx-click='select-product'][phx-value-product-id='milk-500']")
    |> render_click()

    assert has_element?(view, ".carrefour-selection", "4 packs · Row cost: KES 396.00")
    assert has_element?(view, "[phx-value-product-id='milk-500'][aria-pressed='true']")
    assert has_element?(view, "#carrefour-total", "KES 396.00")
    refute has_element?(view, "#carrefour-total", "unselected item(s) will be skipped")

    view
    |> element("[phx-click='select-product'][phx-value-product-id='milk-1']")
    |> render_click()

    assert has_element?(view, ".carrefour-selection", "2 packs · Row cost: KES 378.00")
    view |> form(".carrefour-selection[id$='-milk-1'] form", %{packs: "3"}) |> render_submit()
    assert has_element?(view, "#carrefour-total", "KES 963.00")
    view |> form(".carrefour-selection[id$='-milk-1'] form", %{packs: "0"}) |> render_submit()
    assert has_element?(view, "#carrefour-total", "KES 963.00")

    view
    |> element("[phx-click='clear-selection'][phx-value-product-id='milk-1']")
    |> render_click()

    assert has_element?(view, "#carrefour-total", "KES 396.00")

    view
    |> element("[phx-click='clear-selection'][phx-value-product-id='milk-500']")
    |> render_click()

    refute has_element?(view, ".carrefour-selection")
    assert has_element?(view, "#carrefour-total", "unselected item(s) will be skipped")
  end

  test "refresh invalidates selected prices and forged product IDs are ignored", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    add_item(view, "milk")
    render_async(view, 3000)
    render_click(view, "select-product", %{"item-id" => "missing", "product-id" => "milk-1"})
    assert has_element?(view, ".carrefour-selection", "2 packs")
    view |> form(".carrefour-selection form", %{packs: "3"}) |> render_submit()

    view
    |> element("[phx-click='select-product'][phx-value-product-id='milk-1']")
    |> render_click()

    view |> element("[phx-click='retry-search'][phx-value-store='carrefour']") |> render_click()
    render_async(view, 3000)
    refute has_element?(view, ".carrefour-selection")
    assert has_element?(view, "#carrefour-total", "unselected item(s) will be skipped")
  end

  test "four stores search through chat and selections and refreshes remain independent", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/")
    view |> form("#chat-form", chat: %{message: "2 litres of milk"}) |> render_submit()
    render_async(view, 3000)
    render_async(view, 3000)
    assert has_element?(view, ".carrefour-product")
    assert has_element?(view, ".quickmart-product", "Quickmart Milk 500Ml")
    assert has_element?(view, ".naivas-product", "Naivas Milk 500Ml")
    assert has_element?(view, ".foodplus-product", "Foodplus Milk 500Ml")
    view |> element("[phx-click='select-product'][phx-value-product-id='701']") |> render_click()
    assert has_element?(view, ".foodplus-selection", "Selected for milk")
    assert has_element?(view, "#foodplus-total", "KES 280.00")
    assert has_element?(view, "#foodplus-total button[phx-click='review-order']:not([disabled])")
    view |> element("#foodplus-total button") |> render_click()
    assert has_element?(view, "#order-review", "Review your Foodplus order")
    view |> element("button[phx-click='close-order']") |> render_click()

    view |> form(".foodplus-selection form", %{packs: "5"}) |> render_submit()
    assert has_element?(view, "#foodplus-total", "KES 350.00")

    view
    |> element("[phx-click='select-product'][phx-value-product-id='naivas-milk']")
    |> render_click()

    assert has_element?(view, "#naivas-total", "KES 280.00")

    view
    |> element("[phx-click='select-product'][phx-value-product-id='milk-1']")
    |> render_click()

    view
    |> element("[phx-click='select-product'][phx-value-product-id='quick-milk']")
    |> render_click()

    assert has_element?(view, "#carrefour-total", "KES 378.00")
    assert has_element?(view, "#quickmart-total", "KES 260.00")
    view |> form(".quickmart-selection form", %{packs: "5"}) |> render_submit()
    assert has_element?(view, "#quickmart-total", "KES 325.00")
    assert has_element?(view, "#carrefour-total", "KES 378.00")
    view |> element("[phx-click='retry-search'][phx-value-store='quickmart']") |> render_click()
    render_async(view, 3000)
    refute has_element?(view, ".quickmart-selection")
    assert has_element?(view, ".carrefour-selection")
    assert has_element?(view, ".naivas-selection")
    assert has_element?(view, "#naivas-total", "KES 280.00")
    view |> form(".naivas-selection form", %{packs: "5"}) |> render_submit()
    assert has_element?(view, "#naivas-total", "KES 350.00")
    assert has_element?(view, "#carrefour-total", "KES 378.00")
    assert has_element?(view, "#quickmart-total", "unselected item(s) will be skipped")
    view |> element("[phx-click='remove-item']") |> render_click()
    refute has_element?(view, "#supermarket-results")
  end

  test "provider failures show actionable errors instead of asking users to rephrase", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/")

    socket = %Phoenix.LiveView.Socket{
      assigns: %{__changed__: %{}, messages: [], agent_status: :thinking}
    }

    {:noreply, result} =
      DealAgentWeb.ShopperLive.handle_async(
        {:interpret_message, "test"},
        {:ok, {:error, {:openai_request_failed, %Req.TransportError{reason: :closed}}}},
        socket
      )

    assert List.last(result.assigns.messages).content =~ "OpenAI connection failed (closed)"
    assert result.assigns.agent_status == :idle

    {:noreply, result} =
      DealAgentWeb.ShopperLive.handle_async(
        {:interpret_message, "test"},
        {:ok,
         {:error, {:openai_http_error, 429, %{"error" => %{"code" => "insufficient_quota"}}}}},
        socket
      )

    assert List.last(result.assigns.messages).content =~ "credits"
    refute has_element?(view, ".carrefour-product")
  end

  test "missing quantities are labelled and selected as an adjustable single pack", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    view |> form("#chat-form", chat: %{message: "add milk"}) |> render_submit()
    render_async(view, 3000)
    render_async(view, 3000)
    assert has_element?(view, "#supermarket-results", "Quantity unspecified")

    view
    |> element("[phx-click='select-product'][phx-value-product-id='milk-500']")
    |> render_click()

    assert has_element?(view, ".carrefour-selection", "1 packs · Row cost: KES 99.00")
    assert has_element?(view, ".carrefour-selection", "Quantity unspecified · starts at 1 pack")
    view |> form(".carrefour-selection[id$='-milk-500'] form", %{packs: "2"}) |> render_submit()
    assert has_element?(view, "#carrefour-total", "KES 198.00")
  end

  test "multi-item prose adds separate comparison rows in one interpretation", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")

    view
    |> form("#chat-form",
      chat: %{message: "I want 2 litres of milk, eggs, baking soda kiwi and mangoes"}
    )
    |> render_submit()

    render_async(view, 3000)
    render_async(view, 3000)

    assert length(
             view
             |> element("#supermarket-results tbody")
             |> render()
             |> Floki.parse_fragment!()
             |> Floki.find("tr")
           ) == 5

    assert has_element?(view, "#supermarket-results", "baking soda")
    assert has_element?(view, "#supermarket-results", "Requested: 2 L")
    assert has_element?(view, "#supermarket-results", "Quantity unspecified")
    assert has_element?(view, ".carrefour-product")
    assert has_element?(view, ".quickmart-product")
    assert has_element?(view, ".naivas-product")
    assert has_element?(view, "#chat-messages", "Added 5 items")
  end

  test "cell filters are independent and do not change selections or totals", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    add_item(view, "milk")
    render_async(view, 3000)

    view
    |> element("[phx-click='select-product'][phx-value-product-id='milk-1']")
    |> render_click()

    view
    |> form(".candidate-filter[phx-change='filter-products'][id^='carrefour-filter-']", %{
      query: "500ML"
    })
    |> render_change()

    assert has_element?(view, ".carrefour-product", "500ml")
    refute has_element?(view, ".carrefour-product", "Brookside Whole Milk 1L")
    assert has_element?(view, ".carrefour-selection", "Brookside Whole Milk 1L")
    assert has_element?(view, "#carrefour-total", "KES 378.00")
    assert has_element?(view, ".quickmart-product")
    view |> form("form[id^='carrefour-filter-']", %{query: "no match"}) |> render_change()
    assert has_element?(view, ".candidate-filter-empty", "No matching products")
    view |> form("form[id^='carrefour-filter-']", %{query: ""}) |> render_change()
    assert has_element?(view, ".carrefour-product", "Brookside Whole Milk 1L")
  end

  test "order review needs a selection and explicitly excludes missing rows", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    add_item(view, "milk")
    add_item(view, "bread")
    render_async(view, 3000)
    view |> element(".carrefour-selection [phx-click='clear-selection']") |> render_click()
    assert has_element?(view, "#carrefour-total button[disabled]")

    view
    |> element("[phx-click='select-product'][phx-value-product-id='milk-1']")
    |> render_click()

    view |> element("#carrefour-total button") |> render_click()
    assert has_element?(view, "#order-review", "1 unselected item(s) are excluded")
    assert has_element?(view, "#order-review", "378")
    refute has_element?(view, "#carrefour-cart-status")
  end

  test "Quickmart orders are reviewed without a supermarket cart or address prompt", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    add_item(view, "milk")
    render_async(view, 3000)

    view
    |> element("[phx-click='select-product'][phx-value-product-id='quick-milk']")
    |> render_click()

    view |> element("#quickmart-total button") |> render_click()
    assert has_element?(view, "#order-review", "Review your Quickmart order")
    assert has_element?(view, "button[phx-click='sign-in-to-order']")
    refute has_element?(view, "#quickmart-cart-status")
  end

  test "server access denials explain missing hits without claiming no delivery", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    add_item(view, "milk")
    render_async(view, 3000)

    for store <- ["quickmart", "foodplus"] do
      view |> form("form[id^='#{store}-filter-']", %{query: "access denied"}) |> render_submit()
      render_async(view, 3000)

      assert has_element?(
               view,
               ".#{store}-error",
               "refused access from the Shopping Agent server (HTTP 403)"
             )

      assert has_element?(view, ".#{store}-error", "does not indicate delivery coverage or stock")
      refute has_element?(view, ".#{store}-error", "Could not find a store that delivers")
    end
  end

  test "cell search replaces only that store's results and retains the requested quantity", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/")
    add_item(view, "milk")
    render_async(view, 3000)

    view
    |> element("[phx-click='select-product'][phx-value-product-id='milk-1']")
    |> render_click()

    view
    |> element("[phx-click='select-product'][phx-value-product-id='quick-milk']")
    |> render_click()

    view |> form("form[id^='carrefour-filter-']", %{query: "no match"}) |> render_change()
    assert has_element?(view, ".candidate-filter-empty")
    view |> form("form[id^='carrefour-filter-']", %{query: "slow milk"}) |> render_submit()
    assert has_element?(view, ".carrefour-loading")
    refute has_element?(view, ".carrefour-selection")
    assert has_element?(view, ".quickmart-selection")
    render_async(view, 3000)
    assert has_element?(view, ".carrefour-product", "Brookside Whole Milk 1L")
    refute has_element?(view, ".candidate-filter-empty")
    assert has_element?(view, "#supermarket-results", "Store search: slow milk")
    assert has_element?(view, "#supermarket-results", "Requested: 2 L")

    view
    |> element("[phx-click='select-product'][phx-value-product-id='milk-1']")
    |> render_click()

    assert has_element?(view, "#carrefour-total", "KES 378.00")
  end

  test "cell search works after empty or failed results and retry uses the new query", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/")
    add_item(view, "bread")
    render_async(view, 3000)
    assert has_element?(view, ".carrefour-empty")
    view |> form("form[id^='carrefour-filter-']", %{query: "unreadable"}) |> render_submit()
    render_async(view, 3000)
    assert has_element?(view, ".carrefour-error")
    view |> form("form[id^='carrefour-filter-']", %{query: "milk"}) |> render_submit()
    render_async(view, 3000)
    assert has_element?(view, ".carrefour-product")
    view |> element("[phx-click='retry-search'][phx-value-store='carrefour']") |> render_click()
    render_async(view, 3000)
    assert has_element?(view, ".carrefour-product")
    assert has_element?(view, "#supermarket-results", "bread")
    assert has_element?(view, ".quickmart-empty")
    view |> form("form[id^='carrefour-filter-']", %{query: "   "}) |> render_submit()
    assert has_element?(view, ".carrefour-product")
    assert render(view) =~ "Enter a supermarket search"
  end

  test "Quickmart, Naivas and Foodplus can each search a different query in place", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    add_item(view, "bread")
    render_async(view, 3000)

    for store <- ["quickmart", "naivas", "foodplus"] do
      view |> form("form[id^='#{store}-filter-']", %{query: "milk"}) |> render_submit()
      render_async(view, 3000)
      assert has_element?(view, ".#{store}-product", "Milk")
    end

    assert has_element?(view, ".carrefour-empty")
    refute has_element?(view, ".carrefour-product")
  end

  defp add_item(view, name) do
    render_submit(view, "add-item", %{
      "shopping_item" => %{"item_name" => name, "quantity" => "2", "unit" => "litre"}
    })
  end
end
