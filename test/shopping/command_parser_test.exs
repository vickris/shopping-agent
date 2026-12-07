defmodule DealAgent.Shopping.CommandParserTest do
  use ExUnit.Case, async: true
  alias DealAgent.Shopping.CommandParser

  test "repairs a cheapest-products request with counts, compact sizes and a location" do
    input =
      "Find me the cheapest 500ml milk, six eggs, 1 litre of cooking oil and 20 litres of drinking water around Syokimau."

    assert {:ok, intent} = CommandParser.parse_quantified_list(input)

    assert Enum.map(intent.items, &{&1.name, Decimal.to_string(&1.quantity), &1.unit}) == [
             {"milk", "500", :millilitre},
             {"eggs", "6", :each},
             {"cooking oil", "1", :litre},
             {"drinking water", "20", :litre}
           ]

    assert intent.raw_input == input

    for text <- [
          "compare prices",
          "remove milk",
          "find 2 litres of milk and bread",
          "2 litres",
          "2 litres of",
          "0ml milk"
        ] do
      assert {:error, _} = CommandParser.parse_quantified_list(text)
    end
  end

  test "preserves qualifiers and converts explicit quantity and unit" do
    assert {:ok, intent} = CommandParser.parse("Add two litres of Brookside whole milk")
    assert intent.item.name == "Brookside whole milk"
    assert intent.item.unit == :litre
    assert Decimal.equal?(intent.item.quantity, "2")
    assert {:ok, intent} = CommandParser.parse("0.5 kg of sugar")
    assert intent.item.unit == :kilogram
    assert Decimal.equal?(intent.item.quantity, "0.5")
  end

  test "does not guess ambiguous or multiple-item requests" do
    for input <- [
          "milk",
          "2 litres of milk and bread",
          "2 litres of milk, 1 loaf",
          "0 litres of milk",
          "2 litres",
          "compare",
          "remove 2 litres of milk"
        ] do
      assert {:error, _} = CommandParser.parse(input)
    end
  end
end
