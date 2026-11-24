defmodule DealAgentWeb.OperationsAuth do
  import Plug.Conn
  def init(opts), do: opts

  def call(conn, _) do
    user = System.get_env("OPERATIONS_USER")
    password = System.get_env("OPERATIONS_PASSWORD")

    if is_binary(user) and user != "" and is_binary(password) and byte_size(password) >= 12 do
      conn = Plug.BasicAuth.basic_auth(conn, username: user, password: password)
      if conn.halted, do: conn, else: put_session(conn, "operations_authorized", true)
    else
      conn |> send_resp(503, "Operations access is not configured.") |> halt()
    end
  end
end
