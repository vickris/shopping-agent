defmodule DealAgent.Supermarkets.Promotion do
  @moduledoc "Explicit retailer former prices; price history alone never establishes a promotion."

  def from_card(card, current) do
    attributes = Floki.attribute(card, "[data-price-type='oldPrice']", "data-price-amount")

    labels =
      card
      |> Floki.find("del, s, .line-through, .products-price-old, .old-price .price")
      |> Enum.map(&(Floki.text([&1], sep: " ") |> String.trim()))

    Enum.find_value(attributes ++ labels, fn text ->
      text = String.replace(text, "\u00A0", " ")

      case Regex.run(~r/^(?:(?:KES|KShs?\.?)\s*)?([\d,]+(?:\.\d{1,2})?)$/i, text) do
        [_, value] ->
          case Decimal.parse(String.replace(value, ",", "")) do
            {former, ""} -> regular(former, current)
            _ -> nil
          end

        _ ->
          nil
      end
    end)
  end

  def regular(%Decimal{} = former, %Decimal{} = current) do
    if Decimal.compare(current, 0) == :gt and Decimal.compare(former, current) == :gt,
      do: former
  end

  def regular(_, _), do: nil

  def discount(product) do
    if former = regular(Map.get(product, :regular_price), product.price) do
      saving = Decimal.sub(former, product.price)

      %{
        regular_price: former,
        saving: saving,
        percent:
          saving
          |> Decimal.mult(100)
          |> Decimal.div(former)
          |> Decimal.round(0, :floor)
          |> Decimal.to_integer()
      }
    end
  end
end
