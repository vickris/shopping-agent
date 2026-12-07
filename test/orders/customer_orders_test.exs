defmodule DealAgent.CustomerOrdersTest do
  use DealAgent.DataCase
  alias DealAgent.{Orders, Repo, Fulfillment, Dispatch}
  alias DealAgent.Accounts.Customer

  defp plan,
    do: %{
      store: "carrefour",
      products: [
        %{
          id: "milk-1",
          name: "Milk",
          query: "milk",
          packs: 2,
          expected_price: "100",
          url: "https://www.carrefour.ke/p/milk/p/milk-1"
        }
      ],
      selected_count: 1,
      skipped_count: 0,
      estimated_total: "200"
    }

  defp attrs,
    do: %{
      "request_key" => Ecto.UUID.generate(),
      "customer_name" => "Chris",
      "phone" => "0712345678",
      "address" => "Nairobi test address"
    }

  test "a confirmed delivery pin survives sign-in drafts and is saved from the server plan" do
    point = %{
      "latitude" => -1.36,
      "longitude" => 36.92,
      "accuracy" => 0,
      "label" => "Selected entrance"
    }

    selected = Map.put(plan(), :delivery_location, point)
    assert {:ok, restored} = selected |> Orders.save_draft() |> Orders.load_draft()
    assert restored.delivery_location == point

    assert {:ok, order} =
             Orders.place(
               restored,
               Map.merge(attrs(), %{"delivery_latitude" => 0, "delivery_longitude" => 0})
             )

    assert order.delivery_latitude == -1.36
    assert order.delivery_longitude == 36.92

    assert {:ok, unpinned} =
             Orders.place(
               plan(),
               Map.merge(attrs(), %{"delivery_latitude" => 1, "delivery_longitude" => 1})
             )

    assert unpinned.delivery_latitude == nil
  end

  test "ownership is server assigned and history is isolated" do
    a = Repo.insert!(%Customer{phone: "+254712345678"})
    b = Repo.insert!(%Customer{phone: "+254712345679"})
    fields = Map.put(attrs(), "customer_id", b.id)
    {:ok, order} = Orders.place_for(a, plan(), fields)
    assert order.customer_id == a.id
    assert [saved] = Orders.list_for_customer(a.id)
    assert saved.id == order.id
    assert Orders.list_for_customer(b.id) == []
    refute Orders.get_for_customer(b.id, order.id)
    refute Orders.get_for_customer(a.id, "invalid")
    assert {:error, _} = Orders.place_for(b, plan(), fields)
  end

  test "original basket survives substitutions" do
    a = Repo.insert!(%Customer{phone: "+254712345678"})
    {:ok, order} = Orders.place_for(a, plan(), attrs())
    {:ok, r} = Dispatch.create_rider(%{"name" => "Rider"})
    {:ok, r} = Dispatch.availability(r, true)
    {:ok, _} = Dispatch.accept(order.id, r.id)
    {:ok, _} = Dispatch.advance(order.id, r.id, "shopping", %{})

    {:ok, proposed} =
      Fulfillment.update_item(order.id, r.id, 0, "replace", %{
        "name" => "Alternative milk",
        "price" => "110"
      })

    {:ok, _} = Fulfillment.decide(order.id, 0, hd(proposed.items)["proposal"]["id"], "approve")
    saved = Orders.get_for_customer(a.id, order.id)
    assert hd(saved.placed_items)["name"] == "Milk"
    assert hd(saved.placed_items)["expected_price"] == "100"
    assert hd(saved.items)["name"] == "Alternative milk"
    assert Decimal.equal?(saved.estimated_total, 200)
  end

  test "signed drafts preserve selected products and expire" do
    token = Orders.save_draft(plan())
    assert {:ok, loaded} = Orders.load_draft(token)
    assert loaded == plan()
    assert {:error, :expired_draft} = Orders.load_draft(token <> "tampered")

    Repo.update_all(DealAgent.Orders.Draft,
      set: [expires_at: DateTime.add(DealAgent.Accounts.now(), -1)]
    )

    assert {:error, :expired_draft} = Orders.load_draft(token)
  end
end
