defmodule DealAgentWeb.CustomerSessionController do
  use DealAgentWeb, :controller
  alias DealAgent.{Accounts, Accounts.Google}
  alias DealAgentWeb.CustomerAuth

  def new(conn, params) do
    return_to =
      CustomerAuth.safe_return(params["return_to"] || get_session(conn, :customer_return_to))

    link =
      not is_nil(conn.assigns.current_customer) and
        (params["link"] == "1" or
           get_session(conn, :phone_link_customer) == conn.assigns.current_customer.id)

    conn
    |> put_session(:customer_return_to, return_to)
    |> put_session(:phone_link_customer, if(link, do: conn.assigns.current_customer.id))
    |> render(:new,
      challenge: get_session(conn, :phone_challenge),
      google_available: Google.configured?(),
      local_otp: Accounts.OTP.provider() == "local",
      linking: link
    )
  end

  def request_code(conn, %{"login" => %{"phone" => phone}}) do
    ip = conn.remote_ip |> :inet.ntoa() |> to_string()

    case Accounts.request_code(phone, ip) do
      {:ok, challenge} ->
        conn
        |> put_session(:phone_challenge, challenge)
        |> put_flash(:info, "Your code is ready. Enter it below within five minutes.")
        |> redirect(to: "/sign-in")

      {:error, reason} ->
        message =
          case reason do
            :invalid_phone ->
              "Enter a valid phone number, for example 0712 345 678 or +254712345678."

            :rate_limited ->
              "Too many code requests. Please try again later."

            _ ->
              "SMS sign-in is currently unavailable. Please try again later or use Google."
          end

        conn |> put_flash(:error, message) |> redirect(to: "/sign-in")
    end
  end

  def verify(conn, %{"login" => %{"code" => code}}) do
    current = conn.assigns.current_customer
    linking = get_session(conn, :phone_link_customer)

    if linking && (is_nil(current) or current.id != linking) do
      conn
      |> delete_session(:phone_link_customer)
      |> put_flash(:error, "Please sign in again before linking a phone.")
      |> redirect(to: "/sign-in")
    else
      case Accounts.verify_code(
             get_session(conn, :phone_challenge),
             code,
             if(linking, do: current)
           ) do
        {:ok, customer} ->
          CustomerAuth.log_in(conn, customer, get_session(conn, :customer_return_to))

        _ ->
          conn
          |> put_flash(
            :error,
            "That code is invalid, expired, or the phone is already linked elsewhere. Try again or request another code."
          )
          |> redirect(to: "/sign-in")
      end
    end
  end

  def delete(conn, _), do: CustomerAuth.log_out(conn)

  def google(conn, params) do
    if Google.configured?() do
      state = random()
      verifier = random()

      link =
        if params["link"] == "1" and conn.assigns.current_customer,
          do: conn.assigns.current_customer.id

      auth = %{state: state, verifier: verifier, at: System.system_time(:second), link: link}

      conn
      |> put_session(:google_auth, auth)
      |> redirect(external: Google.authorize_url(state, verifier))
    else
      conn
      |> put_flash(:error, "Google sign-in needs to be configured by the application owner.")
      |> redirect(to: "/sign-in")
    end
  end

  def callback(conn, params) do
    auth = get_session(conn, :google_auth)
    conn = delete_session(conn, :google_auth)
    current = conn.assigns.current_customer

    with %{state: state, verifier: verifier, at: at, link: link} <- auth,
         true <-
           is_binary(params["state"]) and Plug.Crypto.secure_compare(state, params["state"]),
         true <- (System.system_time(:second) - at) in 0..600,
         true <- is_nil(link) or (not is_nil(current) and current.id == link),
         code when is_binary(code) and byte_size(code) > 0 <- params["code"],
         {:ok, profile} <- google_client().exchange(code, verifier),
         {:ok, customer} <- Accounts.google_identity(profile, if(link, do: current)) do
      CustomerAuth.log_in(conn, customer, get_session(conn, :customer_return_to))
    else
      _ ->
        conn
        |> put_flash(:error, "Google sign-in could not be completed. Please try again.")
        |> redirect(to: "/sign-in")
    end
  end

  defp google_client, do: Application.get_env(:deal_agent, :google_auth_client, Google)
  defp random, do: :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)
end
