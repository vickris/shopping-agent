defmodule DealAgent.Accounts.ProviderTest do
  use ExUnit.Case, async: false
  alias DealAgent.Accounts.{Google, OTP}

  setup do
    names =
      ~w(GOOGLE_CLIENT_ID GOOGLE_CLIENT_SECRET TWILIO_ACCOUNT_SID TWILIO_AUTH_TOKEN TWILIO_VERIFY_SERVICE_SID)

    previous = Map.new(names, &{&1, System.get_env(&1)})
    for name <- names, do: System.put_env(name, "test-only-credential")
    old = Application.get_env(:deal_agent, :authentication_http_options)
    Application.put_env(:deal_agent, :authentication_http_options, plug: {Req.Test, __MODULE__})

    on_exit(fn ->
      for {name, value} <- previous,
          do: if(value, do: System.put_env(name, value), else: System.delete_env(name))

      if old,
        do: Application.put_env(:deal_agent, :authentication_http_options, old),
        else: Application.delete_env(:deal_agent, :authentication_http_options)
    end)

    Req.Test.verify_on_exit!()
    :ok
  end

  test "Google exchanges the code with PKCE and obtains a verified profile through userinfo" do
    url = Google.authorize_url("browser-state", "private-verifier") |> URI.parse()
    query = URI.decode_query(url.query)
    assert query["state"] == "browser-state"
    assert query["code_challenge_method"] == "S256"
    refute Map.has_key?(query, "client_secret")

    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.host == "oauth2.googleapis.com"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      form = URI.decode_query(body)
      assert form["code_verifier"] == "private-verifier"
      assert form["grant_type"] == "authorization_code"
      Req.Test.json(conn, %{access_token: "test-access-token"})
    end)

    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.host == "openidconnect.googleapis.com"
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer test-access-token"]
      Req.Test.json(conn, %{sub: "google-sub", email: "test@example.test", email_verified: true})
    end)

    assert {:ok, %{"sub" => "google-sub"}} = Google.exchange("auth-code", "private-verifier")
  end

  test "Google token exchange failure cannot authenticate a customer" do
    Req.Test.expect(__MODULE__, fn conn -> Plug.Conn.send_resp(conn, 400, "denied") end)
    assert {:error, :google_unavailable} = Google.exchange("bad-code", "verifier")
  end

  test "Twilio sends a phone verification and accepts only approved checks" do
    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.path_info |> List.last() == "Verifications"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert URI.decode_query(body) == %{"To" => "+254700000001", "Channel" => "sms"}
      Req.Test.json(conn, %{status: "pending"})
    end)

    assert :ok = OTP.start("twilio", "+254700000001", nil)
    Req.Test.expect(__MODULE__, fn conn -> Req.Test.json(conn, %{status: "pending"}) end)
    assert {:error, :verification_failed} = OTP.check("+254700000001", "000000")
    Req.Test.expect(__MODULE__, fn conn -> Req.Test.json(conn, %{status: "approved"}) end)
    assert :ok = OTP.check("+254700000001", "123456")
  end
end
