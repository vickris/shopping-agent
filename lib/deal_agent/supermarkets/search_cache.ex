defmodule DealAgent.Supermarkets.SearchCache do
  @moduledoc "Bounded, short-lived product snapshots, isolated by store and delivery session."
  use GenServer

  def start_link(_), do: GenServer.start_link(__MODULE__, %{}, name: __MODULE__)

  def get(key), do: call({:get, key})
  def put(key, products, ttl), do: call({:put, key, products, ttl})

  defp call(message) do
    if Process.whereis(__MODULE__) == nil do
      case Supervisor.start_child(DealAgent.Supervisor, {__MODULE__, []}) do
        {:ok, _} -> :ok
        {:error, {:already_started, _}} -> :ok
        {:error, :already_present} -> Supervisor.restart_child(DealAgent.Supervisor, __MODULE__)
      end
    end

    GenServer.call(__MODULE__, message)
  end

  @impl true
  def init(_), do: {:ok, %{}}

  @impl true
  def handle_call({:get, key}, _, entries) do
    case entries[key] do
      {products, expires, _} ->
        if expires > System.monotonic_time(:millisecond),
          do: {:reply, {:ok, products}, entries},
          else: {:reply, :miss, Map.delete(entries, key)}

      nil ->
        {:reply, :miss, entries}
    end
  end

  def handle_call({:put, key, products, ttl}, _, entries)
      when is_list(products) and products != [] and is_integer(ttl) and ttl > 0 do
    now = System.monotonic_time(:millisecond)
    entries = Map.filter(entries, fn {_, {_, expires, _}} -> expires > now end)
    entries = Map.put(entries, key, {products, now + ttl, now})
    limit = max(Application.get_env(:deal_agent, :search_cache_max_entries, 500), 1)

    entries =
      if map_size(entries) > limit do
        entries
        |> Enum.sort_by(fn {_, {_, _, inserted}} -> inserted end, :desc)
        |> Enum.take(limit)
        |> Map.new()
      else
        entries
      end

    {:reply, :ok, entries}
  end

  def handle_call({:put, _, _, _}, _, entries), do: {:reply, :ok, entries}
end
