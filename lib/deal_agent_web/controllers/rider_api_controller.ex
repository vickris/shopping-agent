defmodule DealAgentWeb.RiderAPIController do
  use DealAgentWeb, :controller
  alias DealAgent.{Dispatch, Dispatch.Matching}
  plug :authenticate

  defp authenticate(conn, _) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         %{} = rider <-
           DealAgent.Accounts.RiderMobile.authenticate(token) || Dispatch.by_token(token) do
      conn |> put_resp_header("cache-control", "no-store") |> assign(:rider, rider)
    else
      _ -> conn |> put_status(401) |> json(%{error: "unauthorized"}) |> halt()
    end
  end

  def me(conn, _) do
    rider = conn.assigns.rider

    jobs =
      Dispatch.jobs(rider)
      |> Enum.filter(&(&1.rider_id == rider.id and &1.status not in ["delivered", "cancelled"]))

    json(conn, %{
      rider: %{
        id: rider.id,
        name: rider.name,
        available: rider.available,
        delivery_tracking_enabled: rider.delivery_tracking_enabled
      },
      matching: Matching.readiness(rider),
      jobs: Enum.map(jobs, &%{id: &1.id, store: &1.store, status: &1.status})
    })
  end

  def logout(conn, _) do
    ["Bearer " <> token] = get_req_header(conn, "authorization")
    Dispatch.availability(conn.assigns.rider, false)
    DealAgent.Delivery.Tracking.sharing(conn.assigns.rider, false)
    DealAgent.Accounts.RiderMobile.revoke(token)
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
  defp respond(conn, _), do: conn |> put_status(409) |> json(%{error: "action_unavailable"})
end
