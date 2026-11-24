defmodule DealAgentWeb.CustomerSessionTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias DealAgent.Accounts

  defmodule GoogleStub do
    def exchange("good-code", _),
      do:
        {:ok,
         %{"sub" => "google-test", "email" => "person@example.test", "email_verified" => true}}

    def exchange(_, _), do: {:error, :denied}
  end

  test "phone sign-in renews the session, protects orders and signs out", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, "/account/orders")
    conn = get(conn, "/sign-in")
    assert html_response(conn, 200) =~ "Google sign-in is awaiting configuration"
    conn = conn |> recycle() |> post("/sign-in/phone", login: %{phone: "0712345678"})
    assert_receive {:email, email}
    [code] = Regex.run(~r/\d{6}/, email.text_body)
    conn = conn |> recycle() |> post("/sign-in/verify", login: %{code: code})
    assert redirected_to(conn) == "/account/orders"
    token = get_session(conn, :customer_token)
    assert Accounts.customer_for_session(token)
    {:ok, _view, html} = live(recycle(conn), "/account/orders")
    assert html =~ "+254712345678"
    conn = conn |> recycle() |> delete("/sign-out")
    assert redirected_to(conn) == "/"
    refute Accounts.customer_for_session(token)
  end

  test "callback rejects missing or mismatched state and accepts a valid code", %{conn: conn} do
    old = Application.get_env(:deal_agent, :google_auth_client)
    Application.put_env(:deal_agent, :google_auth_client, GoogleStub)

    on_exit(fn ->
      if old,
        do: Application.put_env(:deal_agent, :google_auth_client, old),
        else: Application.delete_env(:deal_agent, :google_auth_client)
    end)

    assert redirected_to(get(conn, "/auth/google/callback?code=good-code&state=unexpected")) ==
             "/sign-in"

    auth = %{
      state: "expected-state",
      verifier: "verifier",
      at: System.system_time(:second),
      link: nil
    }

    conn = init_test_session(conn, google_auth: auth)
    wrong = get(conn, "/auth/google/callback?code=good-code&state=wrong")
    refute get_session(wrong, :customer_token)
    conn = get(conn, "/auth/google/callback?code=good-code&state=expected-state")

    assert Accounts.customer_for_session(get_session(conn, :customer_token)).google_sub ==
             "google-test"

    refute get_session(conn, :google_auth)
  end

  test "return paths never redirect outside the app" do
    assert DealAgentWeb.CustomerAuth.safe_return("https://evil.test") == "/account/orders"
    assert DealAgentWeb.CustomerAuth.safe_return("//evil.test") == "/account/orders"
  end
end
