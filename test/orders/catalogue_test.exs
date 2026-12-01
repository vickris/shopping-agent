defmodule DealAgent.CatalogueTest do
  use DealAgent.DataCase
  alias DealAgent.{Dispatch.Catalogue, Dispatch.Matching, Dispatch, Orders}

  defp point(overrides \\ %{}),
    do:
      Map.merge(
        %{
          "name" => "Gateway Mall",
          "retailer_id" => "73",
          "latitude" => -1.36,
          "longitude" => 36.92
        },
        overrides
      )

  test "confirmed branches are shared, deduplicated and refreshed without crossing supermarkets" do
    assert {:ok, first} = Catalogue.remember("naivas", point())

    assert {:ok, same} =
             Catalogue.remember(
               "naivas",
               point(%{"name" => " GATEWAY MALL ", "latitude" => -1.361})
             )

    assert same.id == first.id
    assert same.latitude == -1.361
    assert same.coordinate_source == "supermarket"
    assert same.observed_at
    assert length(Matching.branches("naivas")) == 1

    assert {:ok, renamed} =
             Catalogue.remember("naivas", point(%{"name" => "Gateway Mall Naivas"}))

    assert renamed.id == first.id
    assert {:ok, other} = Catalogue.remember("quickmart", point())
    refute other.id == first.id
    assert Catalogue.find("quickmart", "gateway mall").id == other.id
  end

  test "missing and invalid branch coordinates never create catalogue records" do
    assert {:error, _} = Catalogue.remember("naivas", %{"name" => "Gateway"})
    assert {:error, _} = Catalogue.remember("naivas", point(%{"latitude" => 100}))
    assert {:error, _} = Catalogue.remember("naivas", point(%{"latitude" => 0, "longitude" => 0}))
    assert Matching.branches("naivas") == []
  end

  test "an order uses the confirmed supermarket branch and matches a rider going online later" do
    {:ok, branch} = Catalogue.remember("naivas", point())

    plan = %{
      store: "naivas",
      pickup_branch_id: branch.id,
      products: [%{name: "Milk", packs: 1, expected_price: "100"}],
      estimated_total: "100",
      selected_count: 1,
      skipped_count: 0
    }

    {:ok, restored} = plan |> Orders.save_draft() |> Orders.load_draft()
    assert restored.pickup_branch_id == branch.id

    {:ok, order} =
      Orders.place(restored, %{
        "request_key" => Ecto.UUID.generate(),
        "customer_name" => "Chris",
        "phone" => "0700000000",
        "address" => "Test address",
        "branch_id" => Ecto.UUID.generate()
      })

    assert order.branch_id == branch.id
    assert :ok = Matching.tick()
    {:ok, rider} = Dispatch.create_rider(%{"name" => "Nearby rider"})
    {:ok, rider} = Matching.location(rider, %{"latitude" => -1.361, "longitude" => 36.92})
    {:ok, rider} = Dispatch.availability(rider, true)
    assert :ok = Matching.tick()
    assert [offer] = Matching.pending(rider.id)
    assert offer.order_id == order.id
  end
end
