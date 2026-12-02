defmodule Mix.Tasks.Branches.SyncCarrefour do
  use Mix.Task
  @shortdoc "Import Carrefour pickup points from Bidco's published locator"
  def run(_) do
    Mix.Task.run("app.start")

    case DealAgent.Dispatch.CarrefourLocations.refresh() do
      {:ok, counts} ->
        Mix.shell().info(
          "Carrefour branches saved: #{counts.saved}; rejected: #{counts.rejected}"
        )

      {:error, reason} ->
        Mix.raise("Carrefour sync failed: #{reason}")
    end
  end
end
