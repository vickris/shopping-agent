defmodule DealAgent.Dispatch.Worker do
  use GenServer
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  def init(_), do: {:ok, nil, {:continue, :schedule}}

  def handle_continue(:schedule, state) do
    Process.send_after(self(), :tick, 5000)
    {:noreply, state}
  end

  def handle_info(:tick, state) do
    if Application.get_env(:deal_agent, :dispatch_worker_enabled, true),
      do: DealAgent.Dispatch.Matching.tick()

    Process.send_after(self(), :tick, 5000)
    {:noreply, state}
  end
end
