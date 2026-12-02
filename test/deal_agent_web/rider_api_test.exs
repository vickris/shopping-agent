defmodule DealAgentWeb.RiderAPITest do
  use DealAgentWeb.ConnCase

  test "rider sees why going online cannot yet produce a nearby offer", %{conn: conn} do
    {:ok, rider} = DealAgent.Dispatch.create_rider(%{"name" => "Status rider"})
    {:ok, rider} = DealAgent.Dispatch.availability(rider, true)
    auth = put_req_header(conn, "authorization", "Bearer " <> rider.token)

    assert json_response(get(auth, "/api/rider/me"), 200)["matching"]["reason"] ==
             "location_required"

    {:ok, rider} =
      DealAgent.Dispatch.Matching.location(rider, %{"latitude" => 37.3, "longitude" => -122.0})

    {:ok, branch} =
      DealAgent.Dispatch.Matching.create_branch(%{
        "store" => "carrefour",
        "name" => "Test pickup",
        "latitude" => -1.3,
        "longitude" => 36.8
      })

    {:ok, _} =
      DealAgent.Orders.place(
        %{
          store: "carrefour",
          products: [%{name: "Milk", packs: 1, expected_price: "100"}],
          estimated_total: "100"
        },
        %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Test",
          "phone" => "0700000000",
          "address" => "Test address",
          "branch_id" => branch.id
        }
      )

    assert %{reason: "outside_radius", nearest_pickup_km: km} =
             DealAgent.Dispatch.Matching.readiness(rider)

    assert km > 5
  end

  test "only the offered rider can acknowledge receipt and acknowledgement is idempotent", %{
    conn: conn
  } do
    alias DealAgent.{Dispatch, Dispatch.Matching, Orders, Repo}
    {:ok, rider} = Dispatch.create_rider(%{"name" => "Offered rider"})
    {:ok, rider} = Dispatch.availability(rider, true)
    {:ok, rider} = Matching.location(rider, %{"latitude" => -1.3, "longitude" => 36.8})
    {:ok, other} = Dispatch.create_rider(%{"name" => "Other rider"})

    {:ok, branch} =
      Matching.create_branch(%{
        "store" => "naivas",
        "name" => "Test branch",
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
          "address" => "Test address",
          "branch_id" => branch.id
        }
      )

    {:ok, offer} = Matching.offer_next(order.id)
    path = "/api/rider/offers/#{offer.id}/seen"
    assert post(conn, path, %{}).status == 401

    assert conn
           |> put_req_header("authorization", "Bearer " <> other.token)
           |> post(path, %{})
           |> Map.fetch!(:status) == 409

    owner = put_req_header(conn, "authorization", "Bearer " <> rider.token)
    assert post(owner, path, %{}).status == 200
    seen = Repo.get!(Dispatch.Offer, offer.id)
    assert seen.seen_at
    assert seen.acknowledged_via == "mobile"
    assert post(owner, path, %{}).status == 200
    assert Repo.get!(Dispatch.Offer, offer.id).seen_at == seen.seen_at
    assert post(owner, "/api/rider/offers/invalid/seen", %{}).status == 409
  end

  test "location endpoint authenticates the rider and validates coordinates", %{conn: conn} do
    assert post(conn, "/api/rider/location", %{latitude: -1.3, longitude: 36.8}).status == 401
    {:ok, rider} = DealAgent.Dispatch.create_rider(%{"name" => "Test"})
    conn = put_req_header(conn, "authorization", "Bearer " <> rider.token)
    assert post(conn, "/api/rider/location", %{latitude: -1.3, longitude: 36.8}).status == 200
    assert DealAgent.Dispatch.by_token(rider.token).latitude == -1.3

    assert post(
             recycle(conn) |> put_req_header("authorization", "Bearer " <> rider.token),
             "/api/rider/location",
             %{latitude: 200}
           ).status == 409
  end
end
