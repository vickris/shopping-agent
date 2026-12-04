defmodule DealAgent.Checkout.CartPlanTest do
  use ExUnit.Case, async: true
  alias DealAgent.Checkout.CartPlan
  alias DealAgent.Shopping.{Item, Product, Selection}

  defp selection(item) do
    product = %Product{
      id: "43374",
      name: "Milk 500ml",
      price: Decimal.new("62"),
      currency: :KES,
      quantity: Decimal.new(500),
      unit: :millilitre,
      supermarket: :carrefour,
      url: "https://www.carrefour.ke/mafken/en/milk/p/43374",
      in_stock: true
    }

    {:ok, selection} = Selection.new(item, product)
    selection
  end

  test "multiple products in one request contribute to totals and checkout" do
    item = Item.new("milk")
    first = selection(item)

    second = %{
      first
      | product: %{
          first.product
          | id: "other",
            url: "https://www.carrefour.ke/mafken/en/milk/p/other"
        }
    }

    choices = %{item.id => Selection.put_lines([first, Selection.resize(second, 3)])}

    assert {:ok, plan} = CartPlan.build([item], choices, :carrefour)
    assert length(plan.products) == 2
    assert plan.skipped_count == 0
    assert plan.estimated_total == "248"
    assert Selection.total([item], choices).unresolved == 0
  end

  test "aggregates repeat selections into one SKU and snapshots exact pack counts" do
    a = Item.new("milk", quantity: 1, unit: :litre)
    b = Item.new("milk", quantity: 500, unit: :millilitre)

    assert {:ok, plan} =
             CartPlan.build([a, b], %{a.id => selection(a), b.id => selection(b)}, :carrefour)

    assert [%{id: "43374", packs: 3, expected_price: "62"}] = plan.products
    assert plan.estimated_total == "186"
  end

  test "partial baskets include only selected rows and ignore stale selections" do
    milk = Item.new("milk", quantity: 1, unit: :litre)
    missing = Item.new("eggs")
    stale = Item.new("removed")

    assert {:ok, plan} =
             CartPlan.build(
               [milk, missing],
               %{milk.id => selection(milk), stale.id => selection(stale)},
               :carrefour
             )

    assert plan.selected_count == 1
    assert plan.skipped_count == 1
    assert plan.estimated_total == "124"
    assert [%{packs: 2}] = plan.products
  end

  test "retains the cell search query for cart retrieval" do
    item = Item.new("milk")
    selected = Map.put(selection(item), :search_query, "brookside whole milk")

    assert {:ok, %{products: [%{query: "brookside whole milk"}]}} =
             CartPlan.build([item], %{item.id => selected}, :carrefour)
  end

  test "accepts store-specific selections and rejects cross-store baskets" do
    item = Item.new("milk")

    for {store, url} <- [
          {:quickmart, "https://www.quickmart.co.ke/milk-66"},
          {:naivas, "https://www.naivas.online/milk"}
        ] do
      selected = selection(item)
      selected = %{selected | product: %{selected.product | supermarket: store, url: url}}

      assert {:ok, %{store: name, products: [%{query: "milk"}]}} =
               CartPlan.build([item], %{item.id => selected}, store)

      assert name == Atom.to_string(store)

      assert {:error, :invalid_selection} =
               CartPlan.build([item], %{item.id => selected}, :carrefour)
    end
  end

  test "blocks incomplete, unsupported and external product URLs" do
    item = Item.new("milk")
    assert {:error, :empty_basket} = CartPlan.build([], %{}, :carrefour)
    assert {:error, :empty_basket} = CartPlan.build([item], %{}, :carrefour)
    assert {:error, :unsupported_store} = CartPlan.build([item], %{}, :unknown)
    selected = selection(item)
    bad_price = %{selected | product: %{selected.product | price: nil}}

    assert {:error, :invalid_selection} =
             CartPlan.build([item], %{item.id => bad_price}, :carrefour)

    forged = %{selected | product: %{selected.product | url: "https://example.com/p/43374"}}
    assert {:error, :invalid_selection} = CartPlan.build([item], %{item.id => forged}, :carrefour)
  end
end
