defmodule DealAgent.Shopping.CommandParser do
  @moduledoc "Conservative quantity parsing for unavailable or misclassified model requests."
  alias DealAgent.Shopping.IntentConverter

  @numbers %{
    "one" => "1",
    "two" => "2",
    "three" => "3",
    "four" => "4",
    "five" => "5",
    "six" => "6",
    "seven" => "7",
    "eight" => "8",
    "nine" => "9",
    "ten" => "10"
  }
  @units %{
    "l" => "litre",
    "litre" => "litre",
    "litres" => "litre",
    "liter" => "litre",
    "liters" => "litre",
    "ml" => "millilitre",
    "millilitre" => "millilitre",
    "millilitres" => "millilitre",
    "g" => "gram",
    "gram" => "gram",
    "grams" => "gram",
    "kg" => "kilogram",
    "kilogram" => "kilogram",
    "kilograms" => "kilogram",
    "each" => "each"
  }

  # Repair only fully quantified lists; leave ambiguous prose to the model.
  def parse_quantified_list(input) do
    parts =
      input
      |> String.trim()
      |> String.replace(
        ~r/^(?:find|get|buy|add|i\s+want|i\s+need)(?:\s+me)?(?:\s+the)?(?:\s+cheapest)?\s+/i,
        ""
      )
      |> String.replace(~r/\s+(?:around|near)\s+[\p{L}][\p{L}\s'-]*[.!]?$/u, "")
      |> String.trim_trailing(".")
      |> String.split(~r/\s*(?:,|;|\band\b)\s*/i, trim: true)

    if length(parts) in 1..30 do
      Enum.reduce_while(parts, {:ok, []}, fn part, {:ok, items} ->
        case quantified_item(part) do
          {:ok, item} -> {:cont, {:ok, [item | items]}}
          _ -> {:halt, {:error, :unsupported_command}}
        end
      end)
      |> case do
        {:ok, items} ->
          IntentConverter.convert(%{action: "add_items", items: Enum.reverse(items)}, input)

        error ->
          error
      end
    else
      {:error, :unsupported_command}
    end
  end

  defp quantified_item(part) do
    case Regex.run(
           ~r/^(\d+(?:\.\d+)?|one|two|three|four|five|six|seven|eight|nine|ten)(?:\s*(litres?|liters?|millilitres?|kilograms?|grams?|each|ml|kg|l|g)\b\s+(?:of\s+)?|\s+)(.+)$/i,
           part
         ) do
      [_, amount, unit, name] ->
        if String.trim(name) not in ["", "of"] and
             not Map.has_key?(@units, String.downcase(String.trim(name))) and
             not Regex.match?(
               ~r/\b(?:or|then|compare|from|at|carrefour|quickmart|naivas|foodplus|chandarana)\b/i,
               name
             ) do
          {:ok,
           %{
             name: String.trim(name),
             quantity: Map.get(@numbers, String.downcase(amount), amount),
             unit: Map.get(@units, String.downcase(unit), "each")
           }}
        else
          {:error, :unsupported_command}
        end

      _ ->
        {:error, :unsupported_command}
    end
  end

  def parse(input) do
    case Regex.run(
           ~r/^(?:add\s+)?(\d+(?:\.\d+)?|one|two|three|four|five|six|seven|eight|nine|ten)\s*(litres?|liters?|millilitres?|kilograms?|grams?|each|ml|kg|l|g)\s+(?:of\s+)?(.+)$/i,
           String.trim(input)
         ) do
      [_, amount, unit, name] ->
        if Regex.match?(
             ~r/[,;\n]|\b(?:and|or|then|compare|from|at|carrefour|quickmart|naivas|foodplus|chandarana)\b/i,
             name
           ) do
          {:error, :unsupported_command}
        else
          IntentConverter.convert(
            %{
              action: "add_item",
              name: String.trim(name),
              quantity: Map.get(@numbers, String.downcase(amount), amount),
              unit: @units[String.downcase(unit)]
            },
            input
          )
        end

      _ ->
        {:error, :unsupported_command}
    end
  end
end
