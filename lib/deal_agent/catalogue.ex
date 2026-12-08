defmodule DealAgent.Catalogue do
  @moduledoc "Branch-independent product discoveries with daily stale-while-revalidate reference prices."
  import Ecto.Query
  require Logger
  alias DealAgent.Repo
  alias DealAgent.Catalogue.{Product, Offer, Search}
  alias DealAgent.Shopping.SearchResult

  def normalize(query),
    do: query |> String.trim() |> String.downcase() |> String.replace(~r/\s+/u, " ")

  # Catalogue discoveries are shared reference prices per supermarket, never
  # proof of inventory or delivery coverage at a particular branch.
  def scope(_opts), do: "catalogue"

  def search(item, adapter, opts \\ []) do
    if Keyword.get(opts, :catalogue_enabled, true) do
      case if(Keyword.get(opts, :force_refresh, false),
             do: :miss,
             else: lookup(item, adapter.name(), opts)
           ) do
        {:hit, result, false} ->
          {:ok, result}

        {:hit, result, true} ->
          if Keyword.get(opts, :refresh_stale, true) do
            refresh_in_background(item, adapter, opts)
            {:ok, %{result | metadata: Map.put(result.metadata, :catalogue_refreshing, true)}}
          else
            {:ok, result}
          end

        :miss ->
          key = {__MODULE__, adapter.name(), scope(opts), normalize(item.name)}

          :global.trans(
            {key, self()},
            fn ->
              case if(Keyword.get(opts, :force_refresh, false),
                     do: :miss,
                     else: lookup(item, adapter.name(), opts)
                   ) do
                {:hit, result, _} -> {:ok, result}
                _ -> load(item, adapter, opts)
              end
            end,
            [node()]
          )
      end
    else
      adapter.search(item, opts)
    end
  end

  def lookup(item, supermarket, opts \\ []) do
    case database(fn -> do_lookup(item, supermarket, opts) end) do
      {:error, :catalogue_unavailable} -> :miss
      result -> result
    end
  end

  defp do_lookup(item, supermarket, opts) do
    store = Atom.to_string(supermarket)
    scope = scope(opts)
    query = normalize(item.name)

    search =
      Repo.one(
        from s in Search,
          where: s.supermarket == ^store and s.scope == ^scope and s.query == ^query
      )

    base =
      from p in Product,
        join: o in Offer,
        on: o.product_id == p.id,
        where: p.supermarket == ^store and o.scope == ^scope,
        select: {p, o}

    base =
      case Keyword.get(opts, :max_age_seconds) do
        seconds when is_integer(seconds) ->
          cutoff = DateTime.add(DateTime.utc_now(), -seconds, :second)
          from [_, o] in base, where: o.checked_at >= ^cutoff

        _ ->
          base
      end

    # Include relevant discoveries made by other searches, even when this exact
    # query already has history. Otherwise the first response can be needlessly
    # smaller than a forced refresh despite the products already being local.
    matches =
      Repo.all(
        from [p, o] in base,
          where:
            fragment(
              "to_tsvector('simple', ?) @@ plainto_tsquery('simple', ?)",
              p.search_text,
              ^query
            ),
          order_by: [asc: o.price, asc: p.id],
          limit: 50
      )

    rows =
      if search do
        rows = Repo.all(from [p, _] in base, where: p.id in ^search.product_ids)
        by_id = Map.new(rows, fn {p, o} -> {p.id, {p, o}} end)

        remembered =
          Enum.flat_map(search.product_ids, fn id -> if by_id[id], do: [by_id[id]], else: [] end)

        Enum.uniq_by(remembered ++ matches, fn {p, _} -> p.id end)
      else
        matches
      end

    case rows do
      [] ->
        :miss

      _ ->
        checked = rows |> Enum.map(fn {_, o} -> o.checked_at end) |> Enum.min(DateTime)

        checked =
          if search && DateTime.compare(search.checked_at, checked) == :lt,
            do: search.checked_at,
            else: checked

        last_search_check = if search, do: search.checked_at, else: checked

        stale =
          DateTime.diff(DateTime.utc_now(), last_search_check, :second) >=
            Keyword.get(opts, :fresh_seconds, 86_400)

        products =
          Enum.map(rows, fn {p, o} ->
            %DealAgent.Shopping.Product{
              id: p.external_id,
              name: p.name,
              brand: p.brand,
              url: p.url,
              image_url: p.image_url,
              quantity: p.quantity,
              unit: unit(p.unit),
              price: o.price,
              regular_price: o.regular_price,
              in_stock: o.in_stock,
              currency: :KES,
              supermarket: supermarket,
              raw: %{source: :catalogue}
            }
          end)

        {:hit,
         %SearchResult{
           supermarket: supermarket,
           query: item.name,
           requested_item: item,
           products: products,
           metadata: %{
             catalogue_source: :saved,
             catalogue_checked_at: last_search_check,
             catalogue_oldest_observation_at: checked,
             catalogue_stale: stale,
             comparison_only: true,
             count: length(products)
           }
         }, stale}
    end
  rescue
    _ in [Postgrex.Error, DBConnection.ConnectionError] ->
      Logger.warning("Product catalogue lookup unavailable")
      :miss
  end

  def save(%SearchResult{products: []} = result, opts) do
    database(fn ->
      checked = Keyword.get(opts, :checked_at, DateTime.utc_now())
      store = Atom.to_string(result.supermarket)
      query = normalize(result.query)

      Repo.update_all(
        from(s in Search,
          where:
            s.supermarket == ^store and s.scope == "catalogue" and s.query == ^query and
              s.checked_at <= ^checked
        ),
        set: [checked_at: checked]
      )

      :ok
    end)
  end

  def save(%SearchResult{} = result, opts) do
    database(fn -> persist(result, opts) end)
  end

  defp persist(result, opts) do
    checked = Keyword.get(opts, :checked_at, DateTime.utc_now())
    store = Atom.to_string(result.supermarket)
    scope = scope(opts)
    products = Enum.uniq_by(result.products, & &1.id)

    Repo.transaction(fn ->
      rows =
        Enum.map(products, fn p ->
          %{
            supermarket: store,
            external_id: p.id,
            name: p.name,
            brand: p.brand,
            url: p.url,
            image_url: p.image_url,
            quantity: p.quantity,
            unit: if(p.unit, do: Atom.to_string(p.unit)),
            search_text: p.name <> " " <> (p.brand || ""),
            checked_at: checked
          }
        end)

      Repo.insert_all(Product, rows,
        conflict_target: [:supermarket, :external_id],
        on_conflict: newer_product()
      )

      external_ids = Enum.map(products, & &1.id)

      ids =
        Repo.all(
          from p in Product,
            where: p.supermarket == ^store and p.external_id in ^external_ids,
            select: {p.external_id, p.id}
        )
        |> Map.new()

      offers =
        for p <- products do
          %{
            product_id: ids[p.id],
            scope: scope,
            price: p.price,
            regular_price:
              DealAgent.Supermarkets.Promotion.regular(Map.get(p, :regular_price), p.price),
            in_stock: p.in_stock,
            checked_at: checked
          }
        end

      Repo.insert_all(Offer, offers,
        conflict_target: [:product_id, :scope],
        on_conflict: newer_offer()
      )

      searches = [
        %{
          supermarket: store,
          scope: scope,
          query: normalize(result.query),
          product_ids: Enum.map(products, &ids[&1.id]),
          checked_at: checked
        }
      ]

      Repo.insert_all(Search, searches,
        conflict_target: [:supermarket, :scope, :query],
        on_conflict: newer_search()
      )
    end)
  rescue
    _ in [Postgrex.Error, DBConnection.ConnectionError] ->
      Logger.warning("Product catalogue save unavailable")
      {:error, :catalogue_unavailable}
  end

  defp load(item, adapter, opts) do
    # A catalogue timestamp represents an actual store check, not a memory-cache hit.
    case adapter.search(item, Keyword.put(opts, :force_refresh, true)) do
      {:ok, result} ->
        checked = DateTime.utc_now()
        persisted = save(result, Keyword.put(opts, :checked_at, checked))

        fresh = %{
          result
          | metadata:
              Map.merge(result.metadata || %{}, %{
                catalogue_source: :live,
                catalogue_checked_at: checked,
                catalogue_stale: false
              })
        }

        # A smaller new result page must not hide previously learned products.
        # Mixed observations remain reference-only, never current branch proof.
        case persisted do
          status when status == :ok or elem(status, 0) == :ok ->
            case lookup(item, adapter.name(), opts) do
              {:hit, history, _} ->
                current_ids = MapSet.new(result.products, & &1.id)

                if Enum.any?(history.products, &(not MapSet.member?(current_ids, &1.id))),
                  do: {:ok, history},
                  else: {:ok, fresh}

              _ ->
                {:ok, fresh}
            end

          _ ->
            {:ok, %{fresh | metadata: Map.put(fresh.metadata, :catalogue_save_failed, true)}}
        end

      other ->
        other
    end
  end

  defp refresh_in_background(item, adapter, opts) do
    key = {__MODULE__, adapter.name(), scope(opts), normalize(item.name)}

    if Process.whereis(DealAgent.CatalogueTasks) == nil do
      Supervisor.start_child(
        DealAgent.Supervisor,
        {Task.Supervisor, name: DealAgent.CatalogueTasks, max_children: 16}
      )
    end

    started =
      Task.Supervisor.start_child(DealAgent.CatalogueTasks, fn ->
        response =
          :global.trans(
            {key, self()},
            fn ->
              case lookup(item, adapter.name(), opts) do
                {:hit, result, false} -> {:ok, result}
                _ -> load(item, adapter, opts)
              end
            end,
            [node()]
          )

        if callback = Keyword.get(opts, :on_refresh), do: callback.(response)
      end)

    case started do
      {:ok, _} ->
        :ok

      {:error, _} ->
        if callback = Keyword.get(opts, :on_refresh),
          do: callback.({:error, :catalogue_refresh_busy})
    end

    :ok
  end

  # Browser tasks are cancelled when a shopper changes scope or query. Keep
  # short SQL operations alive long enough to commit/rollback cleanly, without
  # keeping cancelled browser work alive. async_nolink preserves the caller chain.
  defp database(work) do
    if Process.whereis(DealAgent.CatalogueDatabase) == nil do
      Supervisor.start_child(
        DealAgent.Supervisor,
        Supervisor.child_spec(
          {Task.Supervisor, name: DealAgent.CatalogueDatabase, max_children: 128},
          id: DealAgent.CatalogueDatabase
        )
      )
    end

    task =
      Task.Supervisor.async_nolink(DealAgent.CatalogueDatabase, fn ->
        try do
          work.()
        rescue
          _ in DBConnection.OwnershipError -> {:error, :catalogue_unavailable}
        catch
          :exit, _ -> {:error, :catalogue_unavailable}
        end
      end)

    Task.await(task, :infinity)
  rescue
    _ in RuntimeError ->
      Logger.warning("Product catalogue database capacity unavailable")
      {:error, :catalogue_unavailable}
  catch
    :exit, _ ->
      Logger.warning("Product catalogue database task unavailable")
      {:error, :catalogue_unavailable}
  end

  defp unit(nil), do: nil
  defp unit("each"), do: :each
  defp unit("gram"), do: :gram
  defp unit("kilogram"), do: :kilogram
  defp unit("millilitre"), do: :millilitre
  defp unit("litre"), do: :litre

  defp newer_product do
    from p in Product,
      where: p.checked_at <= fragment("EXCLUDED.checked_at"),
      update: [
        set: [
          name: fragment("EXCLUDED.name"),
          brand: fragment("EXCLUDED.brand"),
          url: fragment("EXCLUDED.url"),
          image_url: fragment("EXCLUDED.image_url"),
          quantity: fragment("EXCLUDED.quantity"),
          unit: fragment("EXCLUDED.unit"),
          search_text: fragment("EXCLUDED.search_text"),
          checked_at: fragment("EXCLUDED.checked_at")
        ]
      ]
  end

  defp newer_offer do
    from o in Offer,
      where: o.checked_at <= fragment("EXCLUDED.checked_at"),
      update: [
        set: [
          price: fragment("EXCLUDED.price"),
          regular_price: fragment("EXCLUDED.regular_price"),
          in_stock: fragment("EXCLUDED.in_stock"),
          checked_at: fragment("EXCLUDED.checked_at")
        ]
      ]
  end

  defp newer_search do
    from s in Search,
      update: [
        set: [
          product_ids:
            fragment(
              "ARRAY(SELECT id FROM unnest(? || EXCLUDED.product_ids) WITH ORDINALITY AS u(id, n) GROUP BY id ORDER BY min(n))",
              s.product_ids
            ),
          checked_at: fragment("GREATEST(?, EXCLUDED.checked_at)", s.checked_at)
        ]
      ]
  end
end
