defmodule DealAgent.Orders do
  @moduledoc "Persistent single-supermarket orders. Payment arrangements remain pending."
  import Ecto.Query
  alias DealAgent.{Repo, Orders.Order}

  @transitions %{
    "awaiting_rider" => ["assigned", "cancelled"],
    "assigned" => ["shopping", "awaiting_rider", "cancelled"],
    "shopping" => ["at_counter", "cancelled"],
    "at_counter" => ["out_for_delivery", "cancelled"],
    "out_for_delivery" => ["delivered"]
  }
  def list, do: Repo.all(from o in Order, order_by: [desc: o.inserted_at], limit: 100)
  def get(id), do: Repo.get(Order, id)

  def place(plan, attrs) do
    attrs =
      Map.merge(attrs, %{
        "store" => plan.store,
        "items" => Enum.map(plan.products, &Map.new(&1, fn {k, v} -> {to_string(k), v} end)),
        "estimated_total" => plan.estimated_total
      })

    case Repo.insert(Order.changeset(%Order{}, attrs)) do
      {:ok, order} ->
        {:ok, order}

      {:error, changeset} ->
        if changeset.errors[:request_key] &&
             changeset.errors[:request_key] |> elem(1) |> Keyword.get(:constraint) == :unique do
          case Repo.get_by(Order, request_key: attrs["request_key"]) do
            nil -> {:error, changeset}
            order -> {:ok, order}
          end
        else
          {:error, changeset}
        end
    end
  end

  def cancel_customer(id) do
    Repo.transaction(fn ->
      order = lock(id)

      unless order.status in ["awaiting_rider", "assigned"],
        do: Repo.rollback(:invalid_transition)

      case transition(id, "cancelled") do
        {:ok, updated} -> updated
        {:error, error} -> Repo.rollback(error)
      end
    end)
  end

  @doc false
  def lock(id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Order{} = order <- Repo.one(from o in Order, where: o.id == ^uuid, lock: "FOR UPDATE") do
      order
    else
      _ -> Repo.rollback(:not_found)
    end
  end

  def transition(id, target, attrs \\ %{}) do
    Repo.transaction(fn ->
      order = lock(id)

      unless target in Map.get(@transitions, order.status, []),
        do: Repo.rollback(:invalid_transition)

      if target == "at_counter" and not DealAgent.Fulfillment.complete?(order.items),
        do: Repo.rollback(:items_incomplete)

      if target == "out_for_delivery" and not order.counter_approved,
        do: Repo.rollback(:counter_approval_pending)

      changes = %{status: target}

      changes =
        if target == "awaiting_rider",
          do: Map.merge(changes, %{rider: nil, rider_id: nil}),
          else: changes

      cs = Ecto.Changeset.change(order, changes)

      cs =
        if target == "assigned",
          do:
            cs
            |> Ecto.Changeset.cast(attrs, [:rider])
            |> Ecto.Changeset.validate_required([:rider])
            |> Ecto.Changeset.validate_length(:rider, max: 120),
          else: cs

      cs =
        if target == "at_counter",
          do:
            cs
            |> Ecto.Changeset.cast(attrs, [:actual_total])
            |> Ecto.Changeset.validate_required([:actual_total])
            |> Ecto.Changeset.validate_number(:actual_total,
              greater_than_or_equal_to: 0,
              less_than_or_equal_to: Decimal.new("9999999999.99")
            ),
          else: cs

      case Repo.update(cs) do
        {:ok, updated} -> updated
        {:error, error} -> Repo.rollback(error)
      end
    end)
  end
end
