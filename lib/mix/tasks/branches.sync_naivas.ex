defmodule Mix.Tasks.Branches.SyncNaivas do
  use Mix.Task
  @shortdoc "Import verified pickup coordinates from Naivas's official store locator"
  def run(_) do
    Mix.Task.run("app.start")

    case DealAgent.Dispatch.NaivasLocations.refresh() do
      {:ok, counts} ->
        Mix.shell().info("Naivas branches saved: #{counts.saved}; rejected: #{counts.rejected}")

      {:error, reason} ->
        Mix.raise("Naivas branch sync failed: #{reason}")
    end
  end
end
