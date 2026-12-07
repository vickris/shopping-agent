defmodule DealAgent.Supermarkets.Naivas.PublicSession do
  @moduledoc "Reuses one isolated anonymous Naivas catalogue browser; never accepts customer state."
  use GenServer

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  def fetch(query) do
    if Process.whereis(__MODULE__) == nil do
      Supervisor.start_child(DealAgent.Supervisor, {__MODULE__, []})
    end

    GenServer.call(__MODULE__, {:fetch, query}, :infinity)
  end

  @impl true
  def init(_), do: {:ok, nil}

  @impl true
  def handle_call({:fetch, query}, {caller, _}, port) do
    if Process.alive?(caller) do
      case port || start_port() do
        port when is_port(port) ->
          monitor = Process.monitor(caller)
          Port.command(port, Jason.encode!(%{query: query}) <> "\n")
          {result, retained} = receive_result(port, monitor)
          Process.demonitor(monitor, [:flush])
          {:reply, result, retained, 300_000}

        _ ->
          {:reply, %{"error" => "browser_dependency_missing"}, nil}
      end
    else
      {:reply, %{"error" => "browser_search_failed"}, port, 300_000}
    end
  rescue
    ArgumentError ->
      close(port)
      {:reply, %{"error" => "browser_search_failed"}, nil}
  end

  # Calls are serialized by the existing per-store search queue. Receiving here
  # also handles cancelled callers immediately, so their browser work cannot
  # outlive the shopping page or block subsequent public searches.
  defp receive_result(port, monitor) do
    receive do
      {^port, {:data, {:eol, line}}} ->
        case Jason.decode(line) do
          {:ok, %{} = result} ->
            {result, port}

          _ ->
            close(port)
            {%{"error" => "browser_search_failed"}, nil}
        end

      {^port, {:exit_status, _}} ->
        {%{"error" => "browser_search_failed"}, nil}

      {:DOWN, ^monitor, :process, _, _} ->
        close(port)
        {%{"error" => "browser_search_failed"}, nil}
    after
      45_000 ->
        close(port)
        {%{"error" => "browser_timeout"}, nil}
    end
  end

  defp start_port do
    script =
      Application.get_env(
        :deal_agent,
        :naivas_public_session_script,
        Application.app_dir(:deal_agent, "priv/carrefour_browser/naivas_catalogue_session.mjs")
      )

    case System.find_executable("node") do
      nil ->
        nil

      node ->
        Port.open({:spawn_executable, String.to_charlist(node)}, [
          :binary,
          :exit_status,
          {:line, 4_194_304},
          {:args, [String.to_charlist(script)]},
          {:env,
           [
             {~c"OPENAI_API_KEY", false},
             {~c"ANTHROPIC_API_KEY", false},
             {~c"OPENROUTER_API_KEY", false},
             {~c"GEOAPIFY_API_KEY", false}
           ]}
        ])
    end
  end

  defp close(port), do: if(is_port(port) and Port.info(port), do: Port.close(port))
  @impl true
  def handle_info(:timeout, port) do
    close(port)
    {:noreply, nil}
  end

  def handle_info({port, {:exit_status, _}}, port), do: {:noreply, nil}
  def handle_info(_, port), do: {:noreply, port, 300_000}
  @impl true
  def terminate(_, port), do: close(port)
end
