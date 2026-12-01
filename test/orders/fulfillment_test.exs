defmodule DealAgent.FulfillmentTest do
  use DealAgent.DataCase
  alias DealAgent.{Orders, Dispatch, Fulfillment}

  setup do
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
          "customer_name" => "Chris",
          "phone" => "0700000000",
          "address" => "Nairobi home"
        }
      )

    {:ok, rider} = Dispatch.create_rider(%{"name" => "Alice"})
    {:ok, rider} = Dispatch.availability(rider, true)
    {:ok, _} = Dispatch.accept(order.id, rider.id)
    {:ok, order} = Dispatch.advance(order.id, rider.id, "shopping", %{})
    %{order: order, rider: rider}
  end

  test "replacement needs customer approval, and pending lines block the counter", %{
    order: o,
    rider: r
  } do
    assert {:error, :invalid_transition} = Orders.cancel_customer(o.id)
    assert {:error, :not_found} = Dispatch.advance("invalid", r.id, "shopping", %{})

    assert {:error, :items_incomplete} =
             Dispatch.advance(o.id, r.id, "at_counter", %{"actual_total" => "300"})

    assert {:error, :forbidden} =
             Fulfillment.update_item(o.id, Ecto.UUID.generate(), 0, "collect")

    assert {:error, _} =
             Fulfillment.update_item(o.id, r.id, 0, "replace", %{
               "name" => "Other milk",
               "price" => "NaN"
             })

    assert {:ok, proposed} =
             Fulfillment.update_item(o.id, r.id, 0, "replace", %{
               "name" => "Other milk",
               "price" => "110"
             })

    proposal = hd(proposed.items)["proposal"]["id"]
    assert {:error, :approval_pending} = Fulfillment.update_item(o.id, r.id, 0, "collect")
    assert {:error, :stale_proposal} = Fulfillment.decide(o.id, 0, "old-proposal", "approve")
    assert {:ok, approved} = Fulfillment.decide(o.id, 0, proposal, "approve")
    assert hd(approved.items)["name"] == "Other milk"
    assert Decimal.equal?(Fulfillment.subtotal(proposed.items), "260")
    assert Decimal.equal?(Fulfillment.subtotal(approved.items), "280")
    assert Decimal.equal?(Fulfillment.collected_subtotal(approved.items), "0")
    assert {:ok, _} = Fulfillment.update_item(o.id, r.id, 0, "collect")
    assert {:ok, proposed} = Fulfillment.update_item(o.id, r.id, 1, "unavailable")
    proposal = Enum.at(proposed.items, 1)["proposal"]["id"]
    assert {:ok, omitted} = Fulfillment.decide(o.id, 1, proposal, "approve")
    assert Decimal.equal?(Fulfillment.line_subtotal(Enum.at(omitted.items, 1)), "0")
    assert Decimal.equal?(Fulfillment.subtotal(omitted.items), "220")
    assert Decimal.equal?(Fulfillment.collected_subtotal(omitted.items), "220")
    assert {:ok, counter} = Dispatch.advance(o.id, r.id, "at_counter", %{})
    assert Decimal.equal?(counter.actual_total, "220")

    assert {:error, :counter_approval_pending} =
             Dispatch.advance(o.id, r.id, "out_for_delivery", %{})

    assert {:error, :stale_total} = Fulfillment.approve_counter(o.id, "200")
    assert {:ok, _} = Fulfillment.approve_counter(o.id, to_string(counter.actual_total))
    assert {:ok, _} = Dispatch.advance(o.id, r.id, "out_for_delivery", %{})
  end

  test "rejecting a removal keeps the original item and rejects stale decisions", %{
    order: o,
    rider: r
  } do
    {:ok, proposed} = Fulfillment.update_item(o.id, r.id, 1, "unavailable")
    proposal = Enum.at(proposed.items, 1)["proposal"]["id"]
    assert {:ok, rejected} = Fulfillment.decide(o.id, 1, proposal, "reject")
    assert Enum.at(rejected.items, 1)["name"] == "Bread"
    assert Enum.at(rejected.items, 1)["fulfillment"] == "pending"
    assert {:error, :stale_proposal} = Fulfillment.decide(o.id, 1, proposal, "approve")
  end
end
