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

  test "coordinate validation rejects invalid positions" do
    r = rider("Rider", -1.3)
    assert {:error, _} = Matching.location(r, %{"latitude" => 1000})
    assert Matching.distance(-1.3, 36.8, -1.3, 36.8) == 0.0
  end
end
