defmodule Mix.Tasks.Branches.SyncQuickmart do
  use Mix.Task
  @shortdoc "Import published physical Quickmart coordinates for offline nearest-store lookup"
  def run(_) do
    Mix.Task.run("app.start")

    case DealAgent.Dispatch.QuickmartLocations.refresh() do
      {:ok, counts} ->
        Mix.shell().info(
          "Quickmart branches saved: #{counts.saved}; rejected: #{counts.rejected}"
        )

      {:error, reason} ->
        Mix.raise("Quickmart branch sync failed: #{reason}")
    end
  end
end
