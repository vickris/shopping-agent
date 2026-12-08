defmodule DealAgent.ProductCatalogueTest do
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

  test "an exact query also includes matching products learned through other searches" do
    first = result()
    assert {:ok, _} = Catalogue.save(first, [])
    [milk] = first.products
    extra = %{milk | id: "milk-2", name: "Brookside Milk 1L", price: Decimal.new(120)}
    unrelated = %{milk | id: "bread", name: "Bread", brand: nil}
    assert {:ok, _} = Catalogue.save(%{first | query: "Brookside", products: [extra]}, [])
    assert {:ok, _} = Catalogue.save(%{first | query: "bread", products: [unrelated]}, [])
    assert {:hit, saved, false} = Catalogue.lookup(Item.new("milk"), :carrefour)
    assert Enum.map(saved.products, & &1.id) == ["milk-1", "milk-2"]
    assert {:ok, cached} = Catalogue.search(Item.new("milk"), Adapter, recipient: self())
    assert length(cached.products) == 2
    refute_receive {:store_search, _, _, _}
  end

  test "retailer former prices survive catalogue storage and clear when a refreshed offer ends" do
    initial = result()
    [product] = initial.products
    discounted = %{initial | products: [%{product | regular_price: Decimal.new(99)}]}
    assert {:ok, _} = Catalogue.save(discounted, [])
    assert {:hit, saved, false} = Catalogue.lookup(Item.new("milk"), :carrefour)
    assert Decimal.equal?(hd(saved.products).regular_price, 99)
    assert saved.metadata.comparison_only
    assert {:ok, _} = Catalogue.save(initial, [])
    assert {:hit, refreshed, false} = Catalogue.lookup(Item.new("milk"), :carrefour)
    assert hd(refreshed.products).regular_price == nil
  end

  test "discoveries are branch-independent reference prices across sessions and locations" do
    a = [delivery_session: {self(), "session-a"}, catalogue_branch: "id:73"]
    b = [delivery_session: {self(), "session-b"}, catalogue_branch: "id:74"]
    assert {:ok, _} = Catalogue.save(result("80"), a)
    assert {:hit, saved, false} = Catalogue.lookup(Item.new("milk"), :carrefour, b)
    assert Decimal.equal?(hd(saved.products).price, "80")
    assert saved.metadata.comparison_only
    assert {:ok, _} = Catalogue.save(result("90"), b)
    assert {:hit, public, false} = Catalogue.lookup(Item.new("milk"), :carrefour)
    assert Decimal.equal?(hd(public.products).price, "90")
    assert Catalogue.scope(a) == Catalogue.scope(b)
    assert Enum.map(Repo.all(Catalogue.Offer), & &1.scope) == ["catalogue"]
    refute inspect(Repo.all(Catalogue.Product)) =~ "not persisted"
    refute inspect(Repo.all(Catalogue.Offer)) =~ "session-a"
  end

  test "stale hits return immediately while a background refresh updates the database and callback" do
    checked = DateTime.add(DateTime.utc_now(), -86_500, :second)
    assert {:ok, _} = Catalogue.save(result(), checked_at: checked)
    parent = self()

    opts = [
      recipient: self(),
      result: result("75"),
      block: true,
      refresh_stale: true,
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

  test "empty and failed checks do not erase successful discoveries; old offers remain reusable" do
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

    Repo.update_all(Catalogue.Search,
      set: [checked_at: DateTime.add(DateTime.utc_now(), -8 * 86400, :second)]
    )

    assert {:hit, _, true} = Catalogue.lookup(Item.new("milk"), :carrefour)
    assert :miss = Catalogue.lookup(Item.new("milk"), :carrefour, max_age_seconds: 604_800)
    assert Repo.aggregate(Catalogue.Product, :count) == 1
  end

  test "all four supermarkets retain hits without checkout or location-specific keys" do
    for store <- [:carrefour, :quickmart, :naivas, :foodplus] do
      snapshot = %{
        result()
        | supermarket: store,
          products: Enum.map(result().products, &%{&1 | supermarket: store})
      }

      assert {:ok, _} = Catalogue.save(snapshot, delivery_session: {self(), "first-location"})

      assert {:hit, saved, false} =
               Catalogue.lookup(Item.new("milk"), store,
                 delivery_session: {self(), "other-location"}
               )

      assert saved.metadata.comparison_only
      assert length(saved.products) == 1
    end

    assert Repo.aggregate(Catalogue.Product, :count) == 4
    assert Repo.aggregate(Catalogue.Offer, :count) == 4
  end

  test "same-day repeat searches never call the supermarket, even after changing location" do
    checked = DateTime.add(DateTime.utc_now(), -3600, :second)

    assert {:ok, _} =
             Catalogue.save(result(),
               checked_at: checked,
               delivery_session: {self(), "old-location"}
             )

    assert {:ok, saved} =
             Catalogue.search(Item.new("milk"), Adapter,
               recipient: self(),
               result: result("99"),
               delivery_session: {self(), "new-location"}
             )

    assert saved.metadata.catalogue_source == :saved
    refute saved.metadata.catalogue_stale
    assert saved.metadata.comparison_only
    refute_receive {:store_search, _, _, _}
  end

  test "additional results extend query history without dropping original products" do
    assert {:ok, _} = Catalogue.save(result(), [])

    extra = %{
      result("75")
      | products:
          Enum.map(result("75").products, &%{&1 | id: "milk-2", name: "Another Milk 500ml"})
    }

    assert {:ok, _} = Catalogue.save(extra, [])
    assert {:hit, saved, false} = Catalogue.lookup(Item.new("milk"), :carrefour)
    assert Enum.map(saved.products, & &1.id) == ["milk-1", "milk-2"]
  end

  test "a new check retains older discoveries without causing another immediate refresh" do
    old = DateTime.add(DateTime.utc_now(), -90_000, :second)
    assert {:ok, _} = Catalogue.save(result(), checked_at: old)
    extra = %{result("75") | products: Enum.map(result("75").products, &%{&1 | id: "milk-2"})}
    assert {:ok, _} = Catalogue.save(extra, [])

    assert {:ok, saved} =
             Catalogue.search(Item.new("milk"), Adapter, recipient: self(), result: result("99"))

    assert length(saved.products) == 2
    refute saved.metadata.catalogue_stale
    refute_receive {:store_search, _, _, _}
  end

  test "an empty refresh preserves previous hits and records the check for the daily window" do
    assert {:ok, _} =
             Catalogue.save(result(),
               checked_at: DateTime.add(DateTime.utc_now(), -90_000, :second)
             )

    assert :ok = Catalogue.save(%{result() | products: []}, [])
    assert {:hit, saved, false} = Catalogue.lookup(Item.new("milk"), :carrefour)
    assert length(saved.products) == 1
  end

  test "migration makes existing session-only discoveries reusable without changing observed timestamps" do
    checked = DateTime.add(DateTime.utc_now(), -3600, :second)
    assert {:ok, _} = Catalogue.save(result(), checked_at: checked)
    Repo.update_all(Catalogue.Offer, set: [scope: "session:legacy"])
    Repo.update_all(Catalogue.Search, set: [scope: "session:legacy"])
    assert :miss = Catalogue.lookup(Item.new("milk"), :carrefour)

    Code.require_file(
      Path.expand(
        "../../priv/repo/migrations/20261207153000_share_catalogue_references.exs",
        __DIR__
      )
    )

    assert :ok =
             Ecto.Migrator.up(
               Repo,
               20_261_207_153_001,
               DealAgent.Repo.Migrations.ShareCatalogueReferences,
               log: false,
               migration_lock: false
             )

    assert {:hit, saved, false} = Catalogue.lookup(Item.new("milk"), :carrefour)
    assert saved.metadata.comparison_only
    assert DateTime.compare(saved.metadata.catalogue_checked_at, checked) == :eq
    assert Enum.map(Repo.all(Catalogue.Offer), & &1.scope) == ["catalogue"]
  end

  test "live refreshes keep old discoveries visible when the new page contains different products" do
    assert {:ok, _} = Catalogue.save(result(), [])
    extra = %{result("75") | products: Enum.map(result("75").products, &%{&1 | id: "milk-2"})}

    assert {:ok, refreshed} =
             Catalogue.search(Item.new("milk"), Adapter, force_refresh: true, result: extra)

    assert Enum.map(refreshed.products, & &1.id) == ["milk-1", "milk-2"]
    assert refreshed.metadata.comparison_only

    assert {:ok, after_empty} =
             Catalogue.search(Item.new("milk"), Adapter,
               force_refresh: true,
               result: %{result() | products: []}
             )

    assert length(after_empty.products) == 2
  end
end
