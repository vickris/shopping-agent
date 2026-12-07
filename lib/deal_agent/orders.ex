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

  def list_for_customer(customer_id, page \\ 1, filter \\ "all") do
    query = from o in Order, where: o.customer_id == ^customer_id

    query =
      case filter do
        "active" -> from o in query, where: o.status not in ["delivered", "cancelled"]
        "delivered" -> from o in query, where: o.status == "delivered"
        "cancelled" -> from o in query, where: o.status == "cancelled"
        _ -> query
      end

    Repo.all(
      from o in query,
        order_by: [desc: o.inserted_at, desc: o.id],
        limit: 20,
        offset: ^((page - 1) * 20)
    )
  end

  def get_for_customer(customer_id, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.one(from o in Order, where: o.id == ^id and o.customer_id == ^customer_id)
      _ -> nil
    end
  end

  def save_draft(plan) do
    json_plan = plan |> Jason.encode!() |> Jason.decode!()

    draft =
      Repo.insert!(
        %DealAgent.Orders.Draft{
          plan: json_plan,
          expires_at: DateTime.add(DealAgent.Accounts.now(), 1800)
        },
        log: false
      )

    Phoenix.Token.sign(DealAgentWeb.Endpoint, "order-draft", draft.id)
  end

  def load_draft(token) do
    with {:ok, id} <-
           Phoenix.Token.verify(DealAgentWeb.Endpoint, "order-draft", token, max_age: 1800),
         %{} = draft <- Repo.get(DealAgent.Orders.Draft, id),
         true <- DateTime.compare(draft.expires_at, DealAgent.Accounts.now()) == :gt do
      p = draft.plan

      {:ok,
       %{
         store: p["store"],
         pickup_branch_id: p["pickup_branch_id"],
         pickup_branch_name: p["pickup_branch_name"],
         delivery_location: p["delivery_location"],
         products:
           Enum.map(p["products"], fn line ->
             Map.new(~w(id name url query packs expected_price)a, &{&1, line[to_string(&1)]})
           end),
         selected_count: p["selected_count"],
         skipped_count: p["skipped_count"],
         estimated_total: p["estimated_total"]
       }
       |> Map.reject(fn {key, value} ->
         key in [:pickup_branch_id, :pickup_branch_name, :delivery_location] and is_nil(value)
       end)}
    else
      _ -> {:error, :expired_draft}
    end
  end

  def place_for(%DealAgent.Accounts.Customer{} = customer, plan, attrs),
    do: insert_order(plan, attrs, customer.id)

  def place(plan, attrs), do: insert_order(plan, attrs, nil)

  defp insert_order(plan, attrs, customer_id) do
    attrs =
      if plan[:pickup_branch_id],
        do: Map.put(attrs, "branch_id", plan.pickup_branch_id),
        else: attrs

    attrs =
      Map.merge(attrs, %{
        "store" => plan.store,
        "pickup_branch_name" => plan[:pickup_branch_name],
        "items" => Enum.map(plan.products, &Map.new(&1, fn {k, v} -> {to_string(k), v} end)),
        "estimated_total" => plan.estimated_total
      })

    changeset =
      Order.changeset(%Order{customer_id: customer_id, placed_items: attrs["items"]}, attrs)
      |> put_delivery_location(plan[:delivery_location])

    changeset =
      case attrs["branch_id"] do
        value when value in [nil, ""] ->
          changeset

        id ->
          with {:ok, uuid} <- Ecto.UUID.cast(id),
               %{} = branch <- Repo.get_by(DealAgent.Dispatch.Branch, id: uuid, store: plan.store) do
            changeset
            |> Ecto.Changeset.put_change(:branch_id, branch.id)
            |> Ecto.Changeset.foreign_key_constraint(:branch_id)
          else
            _ ->
              Ecto.Changeset.add_error(
                changeset,
                :branch_id,
                "choose a branch for this supermarket"
              )
          end
      end

    case Repo.insert(changeset, log: false) do
      {:ok, order} ->
        {:ok, order}

      {:error, changeset} ->
        if changeset.errors[:request_key] &&
             changeset.errors[:request_key] |> elem(1) |> Keyword.get(:constraint) == :unique do
          case Repo.get_by(Order, request_key: attrs["request_key"]) do
            nil -> {:error, changeset}
            order when order.customer_id == customer_id -> {:ok, order}
            _ -> {:error, changeset}
          end
        else
          {:error, changeset}
        end
    end
  end

  defp put_delivery_location(changeset, nil), do: changeset

  defp put_delivery_location(changeset, point) do
    case DealAgent.Delivery.Coordinates.normalize(point) do
      {:ok, %{} = point} ->
        changeset
        |> Ecto.Changeset.put_change(:delivery_latitude, point.latitude)
        |> Ecto.Changeset.put_change(:delivery_longitude, point.longitude)

      _ ->
        Ecto.Changeset.add_error(changeset, :address, "choose a valid delivery location")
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

      attrs =
        if target == "at_counter",
          do:
            Map.put_new(
              attrs,
              "actual_total",
              Decimal.to_string(DealAgent.Fulfillment.subtotal(order.items), :normal)
            ),
          else: attrs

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
