defmodule DealAgent.Shopping.SuggestedBasketTest do
  use ExUnit.Case, async: true
  alias DealAgent.Shopping.{Item, SuggestedBasket}

  defp product(id, name, price, quantity, unit, extra \\ %{}) do
    Map.merge(
      %{
        id: id,
        name: name,
        price: Decimal.new(price),
        quantity: quantity && Decimal.new(quantity),
        unit: unit,
        in_stock: true,
        currency: :KES
      },
      extra
    )
  end

  defp result(products),
    do: %{query: "milk", products: products, metadata: %{comparison_only: true}}

  test "minimizes the whole requested amount, not the price on one pack" do
    item = Item.new("milk", quantity: 2, unit: :litre)
    a = product("small", "Milk 500ml", "99", "500", :millilitre)
    b = product("large", "Milk 1L", "189", "1", :litre)
    choice = SuggestedBasket.suggest(item, result([a, b]))
    assert choice.product.id == "large"
    assert choice.packs == 2
    assert Decimal.equal?(choice.cost, 378)
    assert choice.comparison_only
  end

  test "leaves unknown measured sizes, unavailable products and unrelated hits unresolved" do
    item = Item.new("whole milk", quantity: 2, unit: :litre)

    products = [
      product("unknown", "Whole Milk", "10", nil, nil),
      product("wrong", "Milk Chocolate", "5", "100", :gram),
      product("other", "Skimmed Milk", "10", "1", :litre),
      product("out", "Whole Milk", "10", "1", :litre, %{in_stock: false}),
      product("free", "Whole Milk", "0", "1", :litre)
    ]

    assert SuggestedBasket.suggest(item, result(products)) == nil
  end

  test "one-pack assumptions are explicit and counted packs cover requested eggs" do
    eggs = product("eggs", "Eggs 15 Pieces", "329", "15", :each)
    assert %{packs: 1} = SuggestedBasket.suggest(Item.new("eggs"), result([eggs]))
    assert %{packs: 1} = SuggestedBasket.suggest(Item.new("eggs", quantity: 6), result([eggs]))
    assert %{packs: 2} = SuggestedBasket.suggest(Item.new("eggs", quantity: 20), result([eggs]))
  end

  test "does not silently ignore additional preferences" do
    assert SuggestedBasket.suggest(
             Item.new("milk", notes: "lactose-free only"),
             result([product("milk", "Milk", "100", "1", :litre)])
           ) == nil
  end
end
