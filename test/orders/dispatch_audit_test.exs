defmodule DealAgent.DispatchAuditTest do
  use DealAgent.DataCase
  alias DealAgent.{Dispatch, Dispatch.Matching, Dispatch.Audit, Orders, Repo}

  defp rider(name, latitude) do
    {:ok, r} = Dispatch.create_rider(%{"name" => name})
    {:ok, r} = Dispatch.availability(r, true)
    {:ok, r} = Matching.location(r, %{"latitude" => latitude, "longitude" => 36.8})
    r
  end

  defp order do
    {:ok, branch} =
      Matching.create_branch(%{
        "store" => "naivas",
        "name" => "Test pickup",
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
          "address" => "Local test address",
          "branch_id" => branch.id
        }
      )

    order
  end

  test "history distinguishes creation, receipt, decline, handoff and acceptance" do
    alice = rider("Alice", -1.301)
    bob = rider("Bob", -1.31)
    order = order()
    {:ok, first} = Matching.offer_next(order.id)
    assert first.created_at
    assert first.distance_km > 0
    assert first.pickup_name == "Test pickup"
    assert {:error, _} = Audit.acknowledge(first.id, bob.id, "mobile")
    assert {:ok, _} = Audit.acknowledge(first.id, alice.id, "mobile")
    seen = Repo.get!(Dispatch.Offer, first.id)
    assert seen.seen_at
    assert {:ok, _} = Audit.acknowledge(first.id, alice.id, "web")
    assert Repo.get!(Dispatch.Offer, first.id).acknowledged_via == "mobile"
    assert {:ok, _} = Matching.respond(first.id, alice.id, "decline")
    [second] = Matching.pending(bob.id)
    assert {:ok, _} = Matching.respond(second.id, bob.id, "accept")
    [first_entry, second_entry] = Audit.history([order.id])[order.id]
    assert first_entry.rider_name == "Alice"
    assert first_entry.offer.status == "declined"
    assert first_entry.offer.closed_at
    assert first_entry.next_rider == "Bob"
    assert second_entry.offer.status == "accepted"
    assert second_entry.offer.closed_at
    assert is_nil(second_entry.offer.seen_at)
  end

  test "expiry and withdrawal are recorded without fabricating client receipt" do
    r = rider("Rider", -1.301)
    order = order()
    {:ok, first} = Matching.offer_next(order.id)
    Repo.update!(Ecto.Changeset.change(first, expires_at: DateTime.add(Matching.now(), -1)))
    Matching.tick()
    expired = Repo.get!(Dispatch.Offer, first.id)
    assert expired.status == "expired"
    assert expired.closed_at
    refute expired.seen_at
    assert {:error, _} = Audit.acknowledge(first.id, r.id, "mobile")
    Repo.update!(Ecto.Changeset.change(expired, expires_at: DateTime.add(Matching.now(), -121)))
    {:ok, second} = Matching.offer_next(order.id)
    {:ok, _} = Orders.transition(order.id, "cancelled")
    Matching.tick()
    assert %{status: "withdrawn", closed_at: %DateTime{}} = Repo.get!(Dispatch.Offer, second.id)
  end

  test "history is bounded per order and preserves old timestamps as unknown" do
    r = rider("Rider", -1.301)
    order = order()

    for n <- 1..25 do
      Repo.insert!(%Dispatch.Offer{
        order_id: order.id,
        rider_id: r.id,
        status: "expired",
        expires_at: DateTime.add(Matching.now(), n)
      })
    end

    assert length(Audit.history([order.id])[order.id]) == 20
    assert Enum.all?(Audit.history([order.id])[order.id], &is_nil(&1.next_rider))
    assert Audit.time(nil) == "Not recorded"
    assert Audit.time(~U[2026-12-02 10:00:00Z]) == "02 Dec 2026 13:00:00 EAT"
  end
end
