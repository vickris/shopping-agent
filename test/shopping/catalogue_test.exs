defmodule DealAgent.CatalogueTest do
  use DealAgent.DataCase, async: false
  alias DealAgent.Catalogue
  alias DealAgent.Shopping.{Item, Product, SearchResult}

  defmodule Adapter do
    def name, do: :carrefour

    def search(item, opts) do
      if recipient = opts[:recipient],
        do: send(recipient, {:store_search, self(), item.name, opts[:force_refresh]})

      if opts[:block],
        do:
          (receive do
             :release -> :ok
           after
             3000 -> :ok
           end)

      if opts[:error],
        do: {:error, opts[:error]},
        else: {:ok, %{opts[:result] | query: item.name}}
    end
  end

  defp result(price \\ "65") do
    %SearchResult{
      supermarket: :carrefour,
      query: "milk",
      products: [
        %Product{
          id: "milk-1",
          name: "Brookside Milk 500ml",
          brand: "Brookside",
          url: "https://www.carrefour.ke/mafken/en/milk/p/milk-1",
          image_url: "https://images.example.com/milk.jpg",
          price: Decimal.new(price),
          currency: :KES,
          quantity: Decimal.new(500),
          unit: :millilitre,
          in_stock: true,
          supermarket: :carrefour,
          raw: %{html: "not persisted"}
        }
      ],
      metadata: %{delivery_area: "private area not persisted"}
    }
  end

  test "successful discoveries survive memory-cache resets and preserve the new request's quantity" do
    item = Item.new("milk")
    assert {:ok, live} = Catalogue.search(item, Adapter, recipient: self(), result: result())
    assert_receive {:store_search, _, "milk", true}
    assert live.metadata.catalogue_source == :live
    :sys.replace_state(DealAgent.Supermarkets.SearchCache, fn _ -> %{} end)
    next = Item.new("  MILK  ", quantity: 2, unit: :litre)
    assert {:ok, saved} = Catalogue.search(next, Adapter, recipient: self(), result: result("99"))
    refute_receive {:store_search, _, _, _}
    assert saved.metadata.catalogue_source == :saved
    assert saved.requested_item == next
    assert Decimal.equal?(hd(saved.products).price, "65")
    assert Repo.aggregate(Catalogue.Product, :count) == 1
    assert Repo.aggregate(Catalogue.Offer, :count) == 1
    assert Repo.aggregate(Catalogue.Search, :count) == 1
  end

  test "full-text lookup reuses learned products for a related query without mixing stores" do
    assert {:ok, _} = Catalogue.save(result(), [])
    assert {:hit, saved, false} = Catalogue.lookup(Item.new("Brookside milk"), :carrefour)
    assert [%{id: "milk-1", unit: :millilitre}] = saved.products
    assert :miss = Catalogue.lookup(Item.new("milk"), :quickmart)
    assert :miss = Catalogue.lookup(Item.new("water"), :carrefour)
  end

  test "public, branch-specific and unknown delivery scopes stay separate without storing location data" do
    assert {:ok, _} = Catalogue.save(result(), [])
    a = [delivery_session: {self(), "session-a"}, catalogue_branch: "id:73"]
    b = [delivery_session: {self(), "session-b"}, catalogue_branch: "id:74"]
    assert {:ok, _} = Catalogue.save(result("80"), a)
    assert {:ok, _} = Catalogue.save(result("90"), b)
    assert {:hit, saved, false} = Catalogue.lookup(Item.new("milk"), :carrefour, a)
    assert Decimal.equal?(hd(saved.products).price, "80")

    assert {:hit, same_branch, false} =
             Catalogue.lookup(
               Item.new("milk"),
               :carrefour,
               Keyword.put(a, :delivery_session, {self(), "new-session"})
             )

    assert Decimal.equal?(hd(same_branch.products).price, "80")
    assert {:hit, other_branch, false} = Catalogue.lookup(Item.new("milk"), :carrefour, b)
    assert Decimal.equal?(hd(other_branch.products).price, "90")

    assert :miss =
             Catalogue.lookup(Item.new("milk"), :carrefour, delivery_session: {self(), "unknown"})

    assert Catalogue.scope(delivery_session: {self(), "a"}) !=
             Catalogue.scope(delivery_session: {self(), "b"})

    refute inspect(Repo.all(Catalogue.Product)) =~ "not persisted"
    refute inspect(Repo.all(Catalogue.Offer)) =~ "session-a"
  end

  test "stale hits return immediately while a background refresh updates the database and callback" do
    checked = DateTime.add(DateTime.utc_now(), -600, :second)
    assert {:ok, _} = Catalogue.save(result(), checked_at: checked)
    parent = self()

    opts = [
      recipient: self(),
      result: result("75"),
      block: true,
      on_refresh: fn reply -> send(parent, {:refreshed, reply}) end
    ]

    assert {:ok, saved} = Catalogue.search(Item.new("milk"), Adapter, opts)
    assert saved.metadata.catalogue_stale
    assert Decimal.equal?(hd(saved.products).price, "65")
    assert_receive {:store_search, worker, "milk", true}, 2000
    send(worker, :release)
    assert_receive {:refreshed, {:ok, fresh}}, 2000
    assert Decimal.equal?(hd(fresh.products).price, "75")
    assert {:hit, persisted, false} = Catalogue.lookup(Item.new("milk"), :carrefour)
    assert Decimal.equal?(hd(persisted.products).price, "75")
  end

  test "force refresh bypasses saved offers, and older writes cannot overwrite newer prices" do
    now = DateTime.utc_now()
    assert {:ok, _} = Catalogue.save(result("90"), checked_at: now)
    assert {:ok, _} = Catalogue.save(result("10"), checked_at: DateTime.add(now, -3600, :second))
    assert {:hit, saved, false} = Catalogue.lookup(Item.new("milk"), :carrefour)
    assert Decimal.equal?(hd(saved.products).price, "90")

    assert {:ok, fresh} =
             Catalogue.search(Item.new("milk"), Adapter,
               force_refresh: true,
               result: result("95"),
               recipient: self()
             )

    assert_receive {:store_search, _, _, true}
    assert Decimal.equal?(hd(fresh.products).price, "95")
  end

  test "cancelling a search does not interrupt its catalogue transaction" do
    parent = self()
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:deal_agent, :repo, :query],
        fn _, _, metadata, _ ->
          if String.contains?(metadata.query, "INSERT INTO \"catalogue_products\"") do
            send(parent, {:catalogue_database_worker, self()})

            receive do
              :continue -> :ok
            after
              3000 -> :ok
            end
          end
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)
    caller = spawn(fn -> Catalogue.save(result(), []) end)
    assert_receive {:catalogue_database_worker, worker}, 3000
    monitor = Process.monitor(worker)
    Process.exit(caller, :kill)
    send(worker, :continue)
    assert_receive {:DOWN, ^monitor, :process, ^worker, _}, 3000
    assert Repo.aggregate(Catalogue.Product, :count) == 1
    assert Repo.aggregate(Catalogue.Offer, :count) == 1
    assert Repo.aggregate(Catalogue.Search, :count) == 1
  end

  test "empty and failed checks do not erase successful discoveries; very old offers require a live check" do
    assert {:ok, _} = Catalogue.save(result(), [])

    assert {:ok, _} =
             Catalogue.search(Item.new("milk"), Adapter,
               force_refresh: true,
               result: %{result() | products: []}
             )

    assert {:error, :browser_timeout} =
             Catalogue.search(Item.new("milk"), Adapter,
               force_refresh: true,
               error: :browser_timeout
             )

    assert {:hit, _, false} = Catalogue.lookup(Item.new("milk"), :carrefour)

    Repo.update_all(Catalogue.Offer,
      set: [checked_at: DateTime.add(DateTime.utc_now(), -8 * 86400, :second)]
    )

    assert :miss = Catalogue.lookup(Item.new("milk"), :carrefour)
    assert Repo.aggregate(Catalogue.Product, :count) == 1
  end
end
