defmodule DealAgent.Fulfillment do
  @moduledoc "Locked item updates, customer substitution decisions and counter-total approval."
  alias DealAgent.Repo

  def update_item(id, rider_id, index, action, attrs \\ %{}) do
    change(id, fn order ->
      unless order.rider_id == rider_id and order.status == "shopping",
        do: Repo.rollback(:forbidden)

      index = index!(index, order.items)
      item = Enum.at(order.items, index)

      updated =
        case action do
          "collect" ->
            if not is_nil(item["proposal"]) or item["fulfillment"] == "omitted",
              do: Repo.rollback(:approval_pending)

            Map.put(item, "fulfillment", "collected")

          "replace" ->
            name = String.trim(attrs["name"] || "")

            price =
              case Decimal.parse(attrs["price"] || "") do
                {value, ""} -> value
                _ -> Repo.rollback(:invalid_price)
              end

            if name == "" or String.length(name) > 200 or not is_integer(price.coef) or
                 Decimal.compare(price, 0) == :lt or Decimal.compare(price, "99999999.99") == :gt,
               do: Repo.rollback(:invalid_replacement)

            Map.merge(item, %{
              "fulfillment" => "approval_pending",
              "proposal" => %{
                "id" => Ecto.UUID.generate(),
                "kind" => "replace",
                "name" => name,
                "price" => Decimal.to_string(Decimal.round(price, 2), :normal)
              }
            })

          "unavailable" ->
            Map.merge(item, %{
              "fulfillment" => "approval_pending",
              "proposal" => %{"id" => Ecto.UUID.generate(), "kind" => "omit"}
            })

          _ ->
            Repo.rollback(:invalid_action)
        end

      %{items: List.replace_at(order.items, index, updated)}
    end)
  end

  def decide(id, index, proposal_id, decision) do
    change(id, fn order ->
      unless order.status == "shopping", do: Repo.rollback(:invalid_status)
      index = index!(index, order.items)
      item = Enum.at(order.items, index)
      proposal = item["proposal"]
      unless proposal && proposal["id"] == proposal_id, do: Repo.rollback(:stale_proposal)

      updated =
        case decision do
          "approve" ->
            if proposal["kind"] == "omit" do
              item |> Map.delete("proposal") |> Map.put("fulfillment", "omitted")
            else
              item
              |> Map.delete("proposal")
              |> Map.put("original_name", item["original_name"] || item["name"])
              |> Map.merge(%{
                "name" => proposal["name"],
                "expected_price" => proposal["price"],
                "fulfillment" => "pending"
              })
            end

          "reject" ->
            item |> Map.delete("proposal") |> Map.put("fulfillment", "pending")

          _ ->
            Repo.rollback(:invalid_decision)
        end

      %{items: List.replace_at(order.items, index, updated)}
    end)
  end

  def approve_counter(id, amount) do
    change(id, fn order ->
      approved_amount =
        case Decimal.parse(amount) do
          {%Decimal{coef: coef} = value, ""} when is_integer(coef) -> value
          _ -> Repo.rollback(:stale_total)
        end

      unless order.status == "at_counter" and Decimal.equal?(order.actual_total, approved_amount),
        do: Repo.rollback(:stale_total)

      %{counter_approved: true}
    end)
  end

  def line_subtotal(%{"fulfillment" => "omitted"}), do: Decimal.new("0.00")

  def line_subtotal(item),
    do: Decimal.mult(Decimal.new(item["expected_price"]), Decimal.new(item["packs"]))

  def subtotal(items),
    do: Enum.reduce(items, Decimal.new("0.00"), &Decimal.add(line_subtotal(&1), &2))

  def collected_subtotal(items),
    do: items |> Enum.filter(&(&1["fulfillment"] == "collected")) |> subtotal()

  def complete?(items),
    do:
      Enum.all?(items, &(&1["fulfillment"] in ["collected", "omitted"])) and
        Enum.any?(items, &(&1["fulfillment"] == "collected"))

  defp index!(index, items) do
    case Integer.parse(to_string(index)) do
      {n, ""} when n >= 0 and n < length(items) -> n
      _ -> Repo.rollback(:invalid_item)
    end
  end

  defp change(id, fun) do
    Repo.transaction(fn ->
      order = DealAgent.Orders.lock(id)
      order |> Ecto.Changeset.change(fun.(order)) |> Repo.update!()
    end)
  end
end
