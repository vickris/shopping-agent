defmodule DealAgent.MatchingTest do
  use DealAgent.DataCase
  alias DealAgent.{Dispatch, Orders, Dispatch.Matching, Repo}

  defp rider(name, lat) do
    {:ok, r} = Dispatch.create_rider(%{"name" => name})
    {:ok, r} = Dispatch.availability(r, true)
    {:ok, r} = Matching.location(r, %{"latitude" => lat, "longitude" => 36.8})
    r
  end

  test "offers nearest fresh available rider, expires, then assigns the next rider exclusively" do
    {:ok, b} =
      Matching.create_branch(%{
        "store" => "carrefour",
        "name" => "Test branch",
        "latitude" => -1.3,
        "longitude" => 36.8
      })

    nearest = rider("Nearest", -1.301)
    next = rider("Next", -1.31)
    _far = rider("Far", 0.0)
    stale = rider("Stale", -1.30001)

    Repo.update!(
      Ecto.Changeset.change(stale, location_updated_at: DateTime.add(Matching.now(), -300))
    )

    {:ok, o} =
      Orders.place(
        %{
          store: "carrefour",
          products: [%{name: "Milk", packs: 1, expected_price: "100"}],
          estimated_total: "100"
        },
        %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Test",
          "phone" => "0700000000",
          "address" => "Local test address"
        }
      )

    assert {:error, :branch_required} = Matching.offer_next(o.id)
    assert {:ok, _} = Matching.set_branch(o.id, b.id)
    assert {:ok, offer} = Matching.offer_next(o.id)
    assert offer.rider_id == nearest.id
    assert {:ok, same} = Matching.offer_next(o.id)
    assert same.id == offer.id
    assert {:error, :offer_required} = Dispatch.accept(o.id, next.id)
    Repo.update!(Ecto.Changeset.change(offer, expires_at: DateTime.add(Matching.now(), -1)))
    assert {:ok, second} = Matching.offer_next(o.id)
    assert second.rider_id == next.id
    assert {:error, :offer_unavailable} = Matching.respond(offer.id, nearest.id, "accept")
    assert {:error, :offer_unavailable} = Matching.respond(second.id, nearest.id, "accept")
    assert {:ok, _} = Matching.respond(second.id, next.id, "accept")
    assert Orders.get(o.id).rider_id == next.id
    assert Matching.pending(next.id) == []
    assert {:error, :offer_unavailable} = Matching.respond(second.id, next.id, "accept")
  end

  test "a missed offer can be retried after cooldown, but explicit declines stay excluded" do
    {:ok, branch} =
      Matching.create_branch(%{
        "store" => "carrefour",
        "name" => "Retry branch",
        "latitude" => -1.3,
        "longitude" => 36.8
      })

    near = rider("Returning rider", -1.301)

    {:ok, order} =
      Orders.place(
        %{
          store: "carrefour",
          products: [%{name: "Milk", packs: 1, expected_price: "100"}],
          estimated_total: "100"
        },
        %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Test",
          "phone" => "0700000000",
          "address" => "Local test address",
          "branch_id" => branch.id
        }
      )

    {:ok, offer} = Matching.offer_next(order.id)
    Repo.update!(Ecto.Changeset.change(offer, expires_at: DateTime.add(Matching.now(), -1)))
    assert {:ok, nil} = Matching.offer_next(order.id)

    Repo.update!(
      Ecto.Changeset.change(offer,
        status: "expired",
        expires_at: DateTime.add(Matching.now(), -121)
      )
    )

    {:ok, retry} = Matching.offer_next(order.id)
    assert retry.rider_id == near.id
    refute retry.id == offer.id
    assert {:ok, _} = Matching.respond(retry.id, near.id, "decline")
    assert {:ok, nil} = Matching.offer_next(order.id)
  end

  test "untried riders receive waiting orders before retries and offline orders remain queued" do
    {:ok, branch} =
      Matching.create_branch(%{
        "store" => "carrefour",
        "name" => "Waiting branch",
        "latitude" => -1.3,
        "longitude" => 36.8
      })

    {:ok, order} =
      Orders.place(
        %{
          store: "carrefour",
          products: [%{name: "Milk", packs: 1, expected_price: "100"}],
          estimated_total: "100"
        },
        %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Test",
          "phone" => "0700000000",
          "address" => "Local test address",
          "branch_id" => branch.id
        }
      )

    Repo.update!(Ecto.Changeset.change(order, inserted_at: DateTime.add(Matching.now(), -300)))
    assert :ok = Matching.tick()
    near = rider("Near", -1.301)
    {:ok, first} = Matching.offer_next(order.id)

    Repo.update!(
      Ecto.Changeset.change(first,
        status: "expired",
        expires_at: DateTime.add(Matching.now(), -121)
      )
    )

    farther = rider("Farther untried", -1.31)
    {:ok, next} = Matching.offer_next(order.id)
    assert next.rider_id == farther.id
    refute next.rider_id == near.id
    assert Orders.get(order.id).status == "awaiting_rider"
  end

  test "a queued order gets its pickup automatically when branch coordinates are learned later" do
    near = rider("Waiting rider", -1.301)

    {:ok, order} =
      Orders.place(
        %{
          store: "carrefour",
          pickup_branch_name: "Test newly selected branch",
          products: [%{name: "Milk", packs: 1, expected_price: "100"}],
          estimated_total: "100"
        },
        %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Test",
          "phone" => "0700000000",
          "address" => "Local test address"
        }
      )

    assert :ok = Matching.tick()
    assert Matching.pending(near.id) == []

    {:ok, branch} =
      DealAgent.Dispatch.Catalogue.remember("carrefour", %{
        "name" => "Test newly selected branch",
        "latitude" => -1.3,
        "longitude" => 36.8
      })

    assert :ok = Matching.tick()
    assert Orders.get(order.id).branch_id == branch.id
    assert [offer] = Matching.pending(near.id)
    assert offer.order_id == order.id
    assert {:ok, _} = Orders.transition(order.id, "cancelled")
    assert :ok = Matching.tick()
    assert Matching.pending(near.id) == []
  end

  test "coordinate validation rejects invalid positions" do
    r = rider("Rider", -1.3)
    assert {:error, _} = Matching.location(r, %{"latitude" => 1000})
    assert Matching.distance(-1.3, 36.8, -1.3, 36.8) == 0.0
  end
end
