defmodule DealAgentWeb.RiderMobileSessionController do
  use DealAgentWeb, :controller

  def create(conn, %{"code" => code}) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    case DealAgent.Accounts.RiderMobile.exchange(code) do
      {:ok, session} -> json(conn, session)
      _ -> conn |> put_status(401) |> json(%{error: "invalid_or_expired_code"})
    end
  end

  def create(conn, _), do: conn |> put_status(422) |> json(%{error: "code_required"})
end
