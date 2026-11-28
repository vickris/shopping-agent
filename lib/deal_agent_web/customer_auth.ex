defmodule DealAgentWeb.CustomerAuth do
  import Plug.Conn, except: [assign: 3]
  import Phoenix.Controller
  import Phoenix.Component, only: [assign: 3]
  alias DealAgent.Accounts
  def init(opts), do: opts

  def call(conn, _),
    do:
      Plug.Conn.assign(
        conn,
        :current_customer,
        Accounts.customer_for_session(get_session(conn, :customer_token))
      )

  def on_mount(:default, _params, session, socket) do
    token = session["customer_token"]
    customer = Accounts.customer_for_session(token)
    socket = assign(socket, :current_customer, customer)

    socket =
      if customer do
        Phoenix.LiveView.attach_hook(socket, :customer_session, :handle_event, fn _, _, socket ->
          case Accounts.customer_for_session(token) do
            nil -> {:halt, Phoenix.LiveView.redirect(socket, to: "/sign-in")}
            current -> {:cont, assign(socket, :current_customer, current)}
          end
        end)
      else
        socket
      end

    {:cont, socket}
  end

  def on_mount(:require, params, session, socket) do
    {:cont, socket} = on_mount(:default, params, session, socket)

    if socket.assigns.current_customer do
      {:cont, socket}
    else
      {:halt, Phoenix.LiveView.redirect(socket, to: "/sign-in")}
    end
  end

  def on_mount(:admin, params, session, socket) do
    case on_mount(:require, params, session, socket) do
      {:cont, socket} ->
        if DealAgent.Accounts.Roles.fresh_admin?(socket.assigns.current_customer) do
          socket =
            Phoenix.LiveView.attach_hook(socket, :admin_role, :handle_event, fn _, _, socket ->
              if DealAgent.Accounts.Roles.fresh_admin?(socket.assigns.current_customer),
                do: {:cont, socket},
                else: {:halt, Phoenix.LiveView.redirect(socket, to: "/account/orders")}
            end)

          {:cont, socket}
        else
          {:halt, Phoenix.LiveView.redirect(socket, to: "/account/orders")}
        end

      other ->
        other
    end
  end

  def log_in(conn, customer, return_to) do
    revoke(conn)
    token = Accounts.create_session(customer)

    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> put_session(:customer_token, token)
    |> put_session(:live_socket_id, Accounts.socket_id(token))
    |> redirect(to: safe_return(return_to))
  end

  def log_out(conn) do
    revoke(conn)
    conn |> configure_session(renew: true) |> clear_session() |> redirect(to: "/")
  end

  defp revoke(conn) do
    if token = get_session(conn, :customer_token) do
      Accounts.delete_session(token)
      DealAgentWeb.Endpoint.broadcast(Accounts.socket_id(token), "disconnect", %{})
    end
  end

  def safe_return(path) when is_binary(path) do
    if path == "/" or path == "/account/orders" or
         path in ["/rider/register", "/rider/dashboard", "/admin/users", "/operations"] or
         Regex.match?(~r|^/account/orders/[a-fA-F0-9-]{36}$|, path) or
         Regex.match?(~r{^/resume-order/[a-zA-Z0-9_.-]+$}, path),
       do: path,
       else: "/account/orders"
  end

  def safe_return(_), do: "/account/orders"
end
