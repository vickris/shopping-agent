defmodule DealAgent.DispatchTest do
  use DealAgent.DataCase
  alias DealAgent.{Orders, Dispatch}

  defp order do
    {:ok, o} =
      Orders.place(
        %{
          store: "naivas",
          products: [%{name: "Milk", packs: 1, expected_price: "100"}],
          estimated_total: "100"
        },
        %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Chris",
          "phone" => "0700000000",
          "address" => "Nairobi home"
        }
      )

    o
  end

  test "available rider accepts only one job, and another rider cannot steal it" do
    a = order()
    b = order()
    {:ok, r} = Dispatch.create_rider(%{"name" => "Rider one"})
    assert {:error, :rider_unavailable} = Dispatch.accept(a.id, r.id)
    {:ok, r} = Dispatch.availability(r, true)
    assert length(Dispatch.jobs(r)) == 2
    assert {:ok, accepted} = Dispatch.accept(a.id, r.id)
    assert accepted.rider_id == r.id
    assert {:error, :rider_unavailable} = Dispatch.accept(b.id, r.id)
    {:ok, other} = Dispatch.create_rider(%{"name" => "Rider two"})
    {:ok, other} = Dispatch.availability(other, true)
    assert {:error, :invalid_transition} = Dispatch.accept(a.id, other.id)
    assert {:error, :forbidden} = Dispatch.advance(a.id, other.id, "shopping", %{})
    assert {:ok, _} = Dispatch.advance(a.id, r.id, "shopping", %{})
  end

  test "releasing an assignment clears its rider and makes it claimable again" do
    a = order()
    {:ok, r} = Dispatch.create_rider(%{"name" => "Rider"})
    {:ok, r} = Dispatch.availability(r, true)
    {:ok, _} = Dispatch.accept(a.id, r.id)
    assert {:ok, released} = Orders.transition(a.id, "awaiting_rider")
    assert released.rider_id == nil
    assert {:ok, _} = Dispatch.accept(a.id, r.id)
  end
end
