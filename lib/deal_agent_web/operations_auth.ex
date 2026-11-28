defmodule DealAgentWeb.OperationsAuth do
  import Plug.Conn
  def init(opts), do: opts

  def call(conn, _) do
    user = System.get_env("OPERATIONS_USER")
    password = System.get_env("OPERATIONS_PASSWORD")

    if DealAgent.Accounts.Roles.fresh_admin?(conn.assigns[:current_customer]) do
      put_session(conn, "operations_authorized", true)
      |> put_session("operations_account_id", conn.assigns.current_customer.id)
    else
      if DealAgent.Accounts.Roles.admin_exists?() do
        conn |> send_resp(403, "Sign in with an administrator account.") |> halt()
      else
        if is_binary(user) and user != "" and is_binary(password) and byte_size(password) >= 12 do
          conn = Plug.BasicAuth.basic_auth(conn, username: user, password: password)
          if conn.halted, do: conn, else: put_session(conn, "operations_authorized", true)
        else
          conn |> send_resp(503, "Operations access is not configured.") |> halt()
        end
      end
    end
  end
end
