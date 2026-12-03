defmodule DealAgentWeb.RiderAPIController do
  use DealAgentWeb, :controller
  alias DealAgent.{Dispatch, Dispatch.Matching}
  plug :authenticate

  defp authenticate(conn, _) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         %{} = rider <-
           DealAgent.Accounts.RiderMobile.authenticate(token) || Dispatch.by_token(token) ||
             account_rider(token) do
      conn |> put_resp_header("cache-control", "no-store") |> assign(:rider, rider)
    else
      _ -> conn |> put_status(401) |> json(%{error: "unauthorized"}) |> halt()
    end
  end

  def me(conn, _) do
    rider = conn.assigns.rider

    jobs = Dispatch.assigned_jobs(rider)

    json(conn, %{
      rider: %{
        id: rider.id,
        name: rider.name,
        available: rider.available,
        delivery_tracking_enabled: rider.delivery_tracking_enabled
      },
      matching: Matching.readiness(rider),
      jobs: Enum.map(jobs, &job_data/1)
    })
  end

  defp account_rider(token) do
    if customer = DealAgent.Accounts.customer_for_session(token),
      do: DealAgent.Accounts.Roles.rider_for(customer)
  end

  def jobs(conn, params) do
    jobs = Dispatch.assigned_jobs(conn.assigns.rider, params["scope"] == "history")
    json(conn, %{jobs: Enum.map(jobs, &job_data/1)})
  end

  def job(conn, %{"id" => id}) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %{} = order <-
           DealAgent.Repo.get_by(DealAgent.Orders.Order,
             id: uuid,
             rider_id: conn.assigns.rider.id
           ) do
      json(conn, %{job: job_data(order)})
    else
      _ -> conn |> put_status(404) |> json(%{error: "job_not_found"})
    end
  end

  def advance(conn, %{"id" => id, "status" => status} = attrs)
      when status in ["shopping", "at_counter", "out_for_delivery", "delivered"] do
    if status in ["out_for_delivery", "delivered"] and attrs["confirmed"] != true do
      conn |> put_status(422) |> json(%{error: "confirmation_required"})
    else
      respond(conn, Dispatch.advance(id, conn.assigns.rider.id, status, %{}))
    end
  end

  def advance(conn, _), do: conn |> put_status(422) |> json(%{error: "invalid_action"})

  def item(conn, %{"id" => id, "index" => index, "action" => action} = attrs)
      when action in ["collect", "unavailable", "replace"] do
    if action == "replace" and not (is_binary(attrs["name"]) and is_binary(attrs["price"])) do
      conn |> put_status(422) |> json(%{error: "invalid_replacement"})
    else
      respond(
        conn,
        DealAgent.Fulfillment.update_item(
          id,
          conn.assigns.rider.id,
          index,
          action,
          Map.take(attrs, ["name", "price"])
        )
      )
    end
  end

  def item(conn, _), do: conn |> put_status(422) |> json(%{error: "invalid_action"})

  defp job_data(order) do
    %{
      id: order.id,
      store: order.store,
      status: order.status,
      pickup_branch_name: order.pickup_branch_name,
      customer_name: order.customer_name,
      phone: order.phone,
      address: order.address,
      instructions: order.instructions,
      items:
        Enum.map(
          order.items,
          &Map.put(&1, "line_total", money(DealAgent.Fulfillment.line_subtotal(&1)))
        ),
      estimated_total: money(order.estimated_total),
      actual_total: if(order.actual_total, do: money(order.actual_total)),
      subtotal: money(DealAgent.Fulfillment.subtotal(order.items)),
      collected_subtotal: money(DealAgent.Fulfillment.collected_subtotal(order.items)),
      items_complete: DealAgent.Fulfillment.complete?(order.items),
      counter_approved: order.counter_approved,
      inserted_at: order.inserted_at
    }
  end

  defp money(value), do: value |> Decimal.round(2) |> Decimal.to_string(:normal)

  def logout(conn, _) do
    ["Bearer " <> token] = get_req_header(conn, "authorization")
    Dispatch.availability(conn.assigns.rider, false)
    DealAgent.Delivery.Tracking.sharing(conn.assigns.rider, false)
    DealAgent.Accounts.RiderMobile.revoke(token)
    DealAgent.Accounts.delete_session(token)
    json(conn, %{ok: true})
  end

  def sharing(conn, %{"enabled" => enabled}) when is_boolean(enabled),
    do: respond(conn, DealAgent.Delivery.Tracking.sharing(conn.assigns.rider, enabled))

  def sharing(conn, _), do: conn |> put_status(422) |> json(%{error: "invalid_sharing"})

  def delivery_location(conn, attrs) do
    case DealAgent.Delivery.Tracking.delivery_location(conn.assigns.rider, attrs) do
      {:ok, _} -> json(conn, %{ok: true})
      {:error, :invalid_fix} -> conn |> put_status(422) |> json(%{error: "invalid_fix"})
      _ -> conn |> put_status(409) |> json(%{error: "delivery_tracking_stopped"})
    end
  end

  def location(conn, attrs), do: respond(conn, Matching.location(conn.assigns.rider, attrs))

  def availability(conn, %{"available" => available}) when is_boolean(available),
    do: respond(conn, Dispatch.availability(conn.assigns.rider, available))

  def availability(conn, _), do: conn |> put_status(422) |> json(%{error: "invalid_availability"})

  def offers(conn, _),
    do:
      json(conn, %{
        offers:
          Enum.map(
            Matching.pending(conn.assigns.rider.id),
            &%{
              id: &1.id,
              order_id: &1.order_id,
              expires_at: &1.expires_at,
              pickup: Matching.pickup(&1)
            }
          )
      })

  def seen(conn, %{"id" => id}),
    do: respond(conn, DealAgent.Dispatch.Audit.acknowledge(id, conn.assigns.rider.id, "mobile"))

  def reply(conn, %{"id" => id, "action" => action}) when action in ["accept", "decline"] do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> respond(conn, Matching.respond(id, conn.assigns.rider.id, action))
      _ -> conn |> put_status(422) |> json(%{error: "invalid_offer"})
    end
  end

  def reply(conn, _), do: conn |> put_status(422) |> json(%{error: "invalid_offer"})
  defp respond(conn, {:ok, _}), do: json(conn, %{ok: true})

  defp respond(conn, {:error, reason}) when is_atom(reason),
    do: conn |> put_status(409) |> json(%{error: reason})

  defp respond(conn, _), do: conn |> put_status(409) |> json(%{error: "action_unavailable"})
end
