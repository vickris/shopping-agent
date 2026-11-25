defmodule DealAgentWeb.RiderAPIController do
  use DealAgentWeb, :controller
  alias DealAgent.{Dispatch, Dispatch.Matching}
  plug :authenticate

  defp authenticate(conn, _) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         %{} = rider <- Dispatch.by_token(token) do
      assign(conn, :rider, rider)
    else
      _ -> conn |> put_status(401) |> json(%{error: "unauthorized"}) |> halt()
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
