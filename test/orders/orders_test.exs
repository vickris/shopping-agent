defmodule DealAgent.OrdersTest do
  use DealAgent.DataCase
  alias DealAgent.Orders

  defp place do
    Orders.place(
      %{
        store: "naivas",
        products: [%{name: "Milk", packs: 2, expected_price: "100"}],
        estimated_total: "200"
      },
      %{
        "request_key" => Ecto.UUID.generate(),
        "customer_name" => "Chris",
        "phone" => "0700000000",
        "address" => "Nairobi home"
      }
    )
  end

  test "durable orders begin awaiting a rider with payment undecided" do
    assert {:ok, order} = place()
    assert Orders.get(order.id).status == "awaiting_rider"
    assert order.payment_status == "arrangement_pending"
    assert {:error, :invalid_transition} = Orders.transition(order.id, "delivered")
    assert {:error, _} = Orders.transition(order.id, "assigned")
    assert {:ok, _} = Orders.transition(order.id, "assigned", %{"rider" => "Rider 1"})

    assert {:error, :invalid_transition} =
             Orders.transition(order.id, "assigned", %{"rider" => "Rider 2"})

    assert {:ok, _} = Orders.transition(order.id, "shopping")
    assert {:ok, _} = DealAgent.Fulfillment.update_item(order.id, nil, 0, "collect")
    assert {:error, _} = Orders.transition(order.id, "at_counter", %{"actual_total" => "-1"})
    assert {:ok, _} = Orders.transition(order.id, "at_counter", %{"actual_total" => "210"})
    assert {:error, :counter_approval_pending} = Orders.transition(order.id, "out_for_delivery")

    assert {:ok, _} =
             DealAgent.Fulfillment.approve_counter(
               order.id,
               to_string(Orders.get(order.id).actual_total)
             )

    assert {:ok, _} = Orders.transition(order.id, "out_for_delivery")
    assert {:ok, order} = Orders.transition(order.id, "delivered")
    assert order.payment_status == "arrangement_pending"
  end

  test "request key prevents duplicate orders" do
    {:ok, order} = place()

    assert {:ok, same} =
             Orders.place(%{store: order.store, products: order.items, estimated_total: "200"}, %{
               "request_key" => order.request_key,
               "customer_name" => order.customer_name,
               "phone" => order.phone,
               "address" => order.address
             })

    assert same.id == order.id
    assert length(Orders.list()) == 1
  end
end
