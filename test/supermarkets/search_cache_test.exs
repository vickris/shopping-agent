defmodule DealAgent.Supermarkets.SearchCacheTest do
  use ExUnit.Case, async: false
  alias DealAgent.Supermarkets.{BrowserClient, SearchCache}

  @html "<div class='group'><a href='/mafken/en/milk/p/123'><span class='line-clamp-2'>Milk 500ml</span></a><div class='items-baseline'><span>KES</span><span>65.00</span></div><span class='line-clamp-1'>500ml</span><button aria-label='Add to cart'></button></div>"

  test "repeat and simultaneous queries share snapshots; Search again fetches fresh data" do
    {:ok, calls} = Agent.start_link(fn -> 0 end)

    runner = fn _, _, _ ->
      Agent.update(calls, &(&1 + 1))
      {Jason.encode!(%{html: @html}), 0}
    end

    query = "milk-#{System.unique_integer([:positive])}"
    opts = [comparison_only: true, cache_enabled: true, node_executable: "test", runner: runner]
    tasks = for _ <- 1..3, do: Task.async(fn -> BrowserClient.search(query, :carrefour, opts) end)
    for task <- tasks, do: assert({:ok, [_]} = Task.await(task))
    assert Agent.get(calls, & &1) == 1

    assert {:ok, [_]} =
             BrowserClient.search(query, :carrefour, Keyword.put(opts, :force_refresh, true))

    assert Agent.get(calls, & &1) == 2
  end

  test "store and private session scopes never share snapshots and TTL expires" do
    id = make_ref()
    public = {:quickmart, :catalogue, id}
    private = {:quickmart, {self(), "private-session"}, id}
    assert :ok = SearchCache.put(public, [:public], 1000)
    assert :miss = SearchCache.get(private)
    assert :miss = SearchCache.get({:naivas, :catalogue, id})
    assert :ok = SearchCache.put(private, [:private], 1)
    Process.sleep(5)
    assert :miss = SearchCache.get(private)
    assert {:ok, [:public]} = SearchCache.get(public)
    assert :ok = SearchCache.put(private, [], 1000)
    assert :miss = SearchCache.get(private)
  end

  test "cache capacity remains bounded when its configured limit changes" do
    previous = Application.get_env(:deal_agent, :search_cache_max_entries)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:deal_agent, :search_cache_max_entries, previous),
        else: Application.delete_env(:deal_agent, :search_cache_max_entries)
    end)

    Application.put_env(:deal_agent, :search_cache_max_entries, 2)

    entries =
      Enum.reduce(1..4, %{}, fn key, entries ->
        {:reply, :ok, entries} =
          SearchCache.handle_call({:put, key, [:product], 1000}, nil, entries)

        assert map_size(entries) <= 2
        entries
      end)

    Application.put_env(:deal_agent, :search_cache_max_entries, 1)

    assert {:reply, :ok, entries} =
             SearchCache.handle_call({:put, :new, [:product], 1000}, nil, entries)

    assert map_size(entries) == 1
  end

  test "failed and empty searches are not cached" do
    {:ok, calls} = Agent.start_link(fn -> 0 end)

    runner = fn _, _, _ ->
      Agent.update(calls, &(&1 + 1))
      {Jason.encode!(%{error: "browser_timeout"}), 1}
    end

    query = "empty-#{System.unique_integer([:positive])}"
    opts = [comparison_only: true, cache_enabled: true, node_executable: "test", runner: runner]

    for _ <- 1..2,
        do: assert({:error, :browser_timeout} = BrowserClient.search(query, :carrefour, opts))

    assert Agent.get(calls, & &1) == 2
  end
end
