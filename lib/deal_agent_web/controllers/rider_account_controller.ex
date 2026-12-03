defmodule DealAgentWeb.RiderAccountController do
  use DealAgentWeb, :controller
  alias DealAgent.{Accounts, Accounts.Roles}

  plug :private_response
  plug :authenticate when action in [:show, :apply, :logout]

  defp private_response(conn, _), do: put_resp_header(conn, "cache-control", "no-store")

  defp authenticate(conn, _) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         %{} = customer <- Accounts.customer_for_session(token) do
      assign(conn, :customer, customer)
    else
      _ -> conn |> put_status(401) |> json(%{error: "unauthorized"}) |> halt()
    end
  end

  def request_code(conn, %{"phone" => phone}) when is_binary(phone) do
    ip = conn.remote_ip |> :inet.ntoa() |> to_string()

    case Accounts.request_code(phone, ip) do
      {:ok, challenge} -> json(conn, %{challenge: challenge})
      {:error, :rate_limited} -> conn |> put_status(429) |> json(%{error: "rate_limited"})
      {:error, :invalid_phone} -> conn |> put_status(422) |> json(%{error: "invalid_phone"})
      _ -> conn |> put_status(503) |> json(%{error: "sms_unavailable"})
    end
  end

  def request_code(conn, _), do: conn |> put_status(422) |> json(%{error: "invalid_phone"})

  def verify(conn, %{"challenge" => challenge, "code" => code})
      when is_binary(challenge) and is_binary(code) do
    case Accounts.verify_code(challenge, code) do
      {:ok, customer} ->
        json(conn, %{token: Accounts.create_session(customer), account: profile(customer)})

      _ ->
        conn |> put_status(401) |> json(%{error: "invalid_code"})
    end
  end

  def verify(conn, _), do: conn |> put_status(422) |> json(%{error: "invalid_code"})
  def show(conn, _), do: json(conn, %{account: profile(conn.assigns.customer)})

  def apply(conn, _) do
    case Roles.apply_rider(conn.assigns.customer) do
      {:ok, customer} -> json(conn, %{account: profile(customer)})
      _ -> conn |> put_status(409) |> json(%{error: "application_unavailable"})
    end
  end

  def logout(conn, _) do
    if rider = Roles.rider_for(conn.assigns.customer) do
      DealAgent.Dispatch.availability(rider, false)
      DealAgent.Delivery.Tracking.sharing(rider, false)
    end

    ["Bearer " <> token] = get_req_header(conn, "authorization")
    Accounts.delete_session(token)
    json(conn, %{ok: true})
  end

  defp profile(customer),
    do: %{
      name: customer.name,
      phone: customer.phone,
      rider_status: customer.rider_status
    }
end
