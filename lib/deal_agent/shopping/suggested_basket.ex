defmodule DealAgent.Shopping.SuggestedBasket do
  @moduledoc "Conservative, deterministic basket suggestions from returned catalogue products."
  alias DealAgent.Shopping.Selection

  def suggest(item, result) do
    terms = words(item.name)

    result.products
    |> Enum.filter(fn product ->
      name = words(product.name)

      terms != [] and Enum.all?(terms, &(&1 in name)) and known_size?(item, product) and
        Decimal.compare(product.price || Decimal.new(0), 0) == :gt and
        (is_nil(item.notes) or String.trim(item.notes) == "")
    end)
    |> Enum.flat_map(fn product ->
      case Selection.new(item, product) do
        {:ok, line} ->
          [
            Map.merge(line, %{
              search_query: result.query,
              comparison_only: Map.get(result.metadata || %{}, :comparison_only, false),
              delivery_session_id: Map.get(result.metadata || %{}, :delivery_session_id),
              suggested: true
            })
          ]

        _ ->
          []
      end
    end)
    |> Enum.sort(fn a, b ->
      case Decimal.compare(a.cost, b.cost) do
        :eq -> {a.packs, a.product.id} <= {b.packs, b.product.id}
        :lt -> true
        :gt -> false
      end
    end)
    |> List.first()
  end

  # Unknown sizes are safe only for a clearly disclosed one-pack assumption.
  defp known_size?(%{quantity_unspecified: true}, _), do: true
  defp known_size?(%{unit: :each}, %{unit: :each, quantity: %Decimal{}}), do: true
  defp known_size?(%{unit: :each, quantity: quantity}, _), do: Decimal.equal?(quantity, 1)
  defp known_size?(_, %{quantity: %Decimal{}, unit: unit}), do: not is_nil(unit)
  defp known_size?(_, _), do: false

  defp words(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}]+/u, " ")
    |> String.split()
    |> Enum.map(&String.replace(&1, ~r/s$/, ""))
  end
end
