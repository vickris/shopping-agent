defmodule DealAgentWeb.RiderWorkspaceTest do
  use DealAgentWeb.ConnCase, async: false
  alias DealAgent.{Accounts, Dispatch, Fulfillment, Orders, Repo}

  defp auth(token), do: build_conn() |> put_req_header("authorization", "Bearer " <> token)

  defp order(rider) do
    {:ok, order} =
      Orders.place(
        %{
          store: "naivas",
          products: [
            %{name: "Milk", packs: 2, expected_price: "100"},
            %{name: "Bread", packs: 1, expected_price: "60"}
          ],
          estimated_total: "260"
        },
        %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Private customer",
          "phone" => "0700000000",
          "address" => "Private delivery address"
        }
      )

    {:ok, rider} = Dispatch.availability(rider, true)
    {:ok, order} = Dispatch.accept(order.id, rider.id)
    order
  end

  test "native phone sign-in, application status and approval stay behind authenticated APIs" do
    response =
      post(build_conn(), "/api/rider/account/code", %{phone: "0712345678"}) |> json_response(200)

    assert_receive {:email, email}
    [code] = Regex.run(~r/\d{6}/, email.text_body)
    payload = %{challenge: response["challenge"], code: code}
    signed_in = post(build_conn(), "/api/rider/account/verify", payload) |> json_response(200)
    token = signed_in["token"]
    assert signed_in["account"]["rider_status"] == "not_applied"
    assert post(build_conn(), "/api/rider/account/verify", payload).status == 401
    assert get(auth(token), "/api/rider/me").status == 401
    assert post(build_conn(), "/api/rider/account/application", %{}).status == 401

    assert json_response(
             post(auth(token), "/api/rider/account/application", %{
               roles: ["rider"],
               rider_status: "approved"
             }),
             200
           )["account"]["rider_status"] == "pending"

    user = Accounts.customer_for_session(token)
    admin = Repo.insert!(%Accounts.Customer{roles: ["customer", "admin"]})
    {:ok, _} = Accounts.Roles.manage(admin, user.id, "approve_rider")

    assert json_response(get(auth(token), "/api/rider/account"), 200)["account"]["rider_status"] ==
             "approved"

    assert json_response(get(auth(token), "/api/rider/me"), 200)["jobs"] == []
    assert delete(auth(token), "/api/rider/account").status == 200
    assert get(auth(token), "/api/rider/account").status == 401
    assert get(auth(token), "/api/rider/me").status == 401
  end

  test "native job workflow enforces ownership, item approval, counter approval and confirmation" do
    {:ok, rider} = Dispatch.create_rider(%{"name" => "Workspace rider"})
    {:ok, other} = Dispatch.create_rider(%{"name" => "Other rider"})
    order = order(rider)
    base = "/api/rider/jobs/#{order.id}"
    assert get(build_conn(), base).status == 401
    assert get(auth(other.token), base).status == 404
    assert json_response(get(auth(other.token), "/api/rider/me"), 200)["jobs"] == []
    assert post(auth(other.token), base <> "/advance", %{status: "shopping"}).status == 409
    job = json_response(get(auth(rider.token), base), 200)["job"]
    assert job["address"] == "Private delivery address"
    assert job["subtotal"] == "260.00"
    assert length(job["items"]) == 2
    assert post(auth(rider.token), base <> "/advance", %{status: "shopping"}).status == 200
    assert post(auth(rider.token), base <> "/advance", %{status: "at_counter"}).status == 409

    assert post(auth(rider.token), base <> "/items/0", %{
             action: "replace",
             name: "Milk",
             price: 110
           }).status == 422

    assert post(auth(rider.token), base <> "/items/-1", %{action: "collect"}).status == 409
    assert post(auth(other.token), base <> "/items/0", %{action: "collect"}).status == 409

    assert post(auth(rider.token), base <> "/items/0", %{
             action: "replace",
             name: "Alternative milk",
             price: "110"
           }).status == 200

    assert post(auth(rider.token), base <> "/items/0", %{action: "collect"}).status == 409
    proposal = hd(Orders.get(order.id).items)["proposal"]["id"]
    {:ok, _} = Fulfillment.decide(order.id, "0", proposal, "approve")
    assert post(auth(rider.token), base <> "/items/0", %{action: "collect"}).status == 200
    assert post(auth(rider.token), base <> "/items/1", %{action: "collect"}).status == 200

    assert post(auth(rider.token), base <> "/advance", %{status: "at_counter", actual_total: "1"}).status ==
             200

    assert Decimal.equal?(Orders.get(order.id).actual_total, 280)

    assert post(auth(rider.token), base <> "/advance", %{
             status: "out_for_delivery",
             confirmed: true
           }).status == 409

    {:ok, _} = Fulfillment.approve_counter(order.id, "280")

    assert post(auth(rider.token), base <> "/advance", %{status: "out_for_delivery"}).status ==
             422

    assert post(auth(rider.token), base <> "/advance", %{
             status: "out_for_delivery",
             confirmed: true
           }).status == 200

    assert post(auth(rider.token), base <> "/advance", %{status: "delivered", confirmed: true}).status ==
             200

    assert json_response(get(auth(rider.token), "/api/rider/me"), 200)["jobs"] == []

    assert [%{"id" => id}] =
             json_response(get(auth(rider.token), "/api/rider/jobs?scope=history"), 200)["jobs"]

    assert id == order.id

    assert json_response(get(auth(other.token), "/api/rider/jobs?scope=history"), 200)["jobs"] ==
             []

    assert post(auth(rider.token), "/api/rider/jobs/invalid/advance", %{status: "shopping"}).status ==
             409
  end

  test "revoked rider approval blocks an existing phone session from rider job data" do
    user =
      Repo.insert!(%Accounts.Customer{roles: ["customer", "rider"], rider_status: "approved"})

    rider = Repo.insert!(%DealAgent.Orders.Rider{name: "Approved", customer_id: user.id})
    token = Accounts.create_session(user)
    job = order(rider)
    assert get(auth(token), "/api/rider/jobs/#{job.id}").status == 200
    user |> Ecto.Changeset.change(rider_status: "rejected") |> Repo.update!()
    assert get(auth(token), "/api/rider/jobs/#{job.id}").status == 401
    assert get(auth(token), "/api/rider/jobs?scope=history").status == 401

    assert json_response(get(auth(token), "/api/rider/account"), 200)["account"]["rider_status"] ==
             "rejected"
  end
end
