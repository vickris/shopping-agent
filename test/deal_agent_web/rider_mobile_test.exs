defmodule DealAgentWeb.RiderMobileTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import Ecto.Query
  alias DealAgent.{Repo, Accounts.RiderMobile, Dispatch, Dispatch.Matching, Orders}

  defp approved(conn) do
    {conn, user} =
      log_in_customer(conn, %{roles: ["customer", "rider"], rider_status: "approved"})

    rider = Repo.insert!(%DealAgent.Orders.Rider{name: user.name, customer_id: user.id})
    {conn, user, rider}
  end

  test "only approved riders can issue a single-use, expiring app sign-in code", %{conn: conn} do
    {guest, user} = log_in_customer(conn)
    assert {:error, :forbidden} = RiderMobile.issue(user)
    {:ok, view, _} = live(guest, "/rider/mobile")
    assert render_click(view, "create-code") =~ "approved rider application"
    {conn, user, _} = approved(build_conn())
    {:ok, view, _} = live(conn, "/rider/mobile")
    assert render_click(view, "create-code") =~ "mobile-sign-in-code"
    {:ok, old} = RiderMobile.issue(user)
    {:ok, code} = RiderMobile.issue(user)
    assert {:error, :invalid_code} = RiderMobile.exchange(old)

    Repo.update_all("rider_mobile_codes",
      set: [expires_at: DateTime.add(DateTime.utc_now() |> DateTime.truncate(:second), -1)]
    )

    assert {:error, :invalid_code} = RiderMobile.exchange(code)
  end

  test "mobile rider receives and accepts a nearby offer; logout revokes access", %{conn: conn} do
    {_, user, rider} = approved(conn)
    {:ok, code} = RiderMobile.issue(user)

    response =
      post(build_conn(), "/api/rider/mobile/session", %{code: code}) |> json_response(200)

    token = response["token"]
    assert is_binary(token)
    assert json_response(post(build_conn(), "/api/rider/mobile/session", %{code: code}), 401)
    auth = fn -> build_conn() |> put_req_header("authorization", "Bearer " <> token) end

    assert json_response(
             post(auth.(), "/api/rider/location", %{latitude: -1.301, longitude: 36.8}),
             200
           )

    assert json_response(post(auth.(), "/api/rider/availability", %{available: true}), 200)

    {:ok, branch} =
      Matching.create_branch(%{
        "store" => "naivas",
        "name" => "Synthetic mobile test branch",
        "latitude" => -1.3,
        "longitude" => 36.8
      })

    {:ok, order} =
      Orders.place(
        %{
          store: "naivas",
          products: [%{name: "Milk", packs: 1, expected_price: "100"}],
          estimated_total: "100"
        },
        %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Test",
          "phone" => "0700000000",
          "address" => "Private test address"
        }
      )

    {:ok, _} = Matching.set_branch(order.id, branch.id)
    assert {:ok, offer} = Matching.offer_next(order.id)
    assert offer.rider_id == rider.id
    offers = get(auth.(), "/api/rider/offers") |> json_response(200)

    assert [%{"id" => id, "pickup" => %{"name" => "Synthetic mobile test branch"}}] =
             offers["offers"]

    refute inspect(offers) =~ "Private test address"
    assert json_response(post(auth.(), "/api/rider/offers/#{id}", %{action: "accept"}), 200)

    assert [%{"id" => order_id, "status" => "assigned"}] =
             json_response(get(auth.(), "/api/rider/me"), 200)["jobs"]

    assert order_id == order.id
    assert json_response(delete(auth.(), "/api/rider/mobile/session"), 200)
    refute Dispatch.by_token(rider.token).available
    assert get(auth.(), "/api/rider/me").status == 401
  end

  test "mobile sessions expire and fresh rider approval is checked on every request", %{
    conn: conn
  } do
    {_, user, _} = approved(conn)
    {:ok, code} = RiderMobile.issue(user)
    {:ok, %{token: token}} = RiderMobile.exchange(code)
    assert RiderMobile.authenticate(token)

    Repo.update_all(from(c in DealAgent.Accounts.Customer, where: c.id == ^user.id),
      set: [rider_status: "rejected"]
    )

    refute RiderMobile.authenticate(token)

    Repo.update_all(from(c in DealAgent.Accounts.Customer, where: c.id == ^user.id),
      set: [rider_status: "approved"]
    )

    Repo.update_all("rider_mobile_sessions",
      set: [expires_at: DateTime.add(DateTime.utc_now() |> DateTime.truncate(:second), -1)]
    )

    refute RiderMobile.authenticate(token)
  end
end
