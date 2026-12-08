defmodule DealAgent.Delivery.RememberedStores do
  @moduledoc "Browser-owned store preferences, never authenticated retailer sessions or delivery proof."
  alias DealAgent.Dispatch.Branch
  @stores ~w(carrefour quickmart naivas foodplus)

  def restore(saved) when is_map(saved) do
    for store <- @stores,
        raw = saved[store],
        is_map(raw),
        label = text(raw["label"]),
        not is_nil(label),
        into: %{} do
      branch = local_branch(store, raw["pickup_branch_id"])

      {store,
       %{
         id: nil,
         status: "remembered",
         area: label,
         label: label,
         source: :remembered_store,
         branch: (branch && branch.name) || text(raw["branch"]),
         branch_id: nil,
         pickup_branch_id: branch && branch.id,
         message:
           "Using your previous store selection. Prices are references; delivery and stock are unconfirmed."
       }}
    end
  end

  def restore(_), do: %{}

  def snapshot(profiles) do
    for {store, profile} <- profiles,
        store in @stores and profile.status in ["confirmed", "remembered"],
        label = text(Map.get(profile, :label) || Map.get(profile, :area)),
        not is_nil(label),
        into: %{} do
      {store,
       %{
         label: label,
         branch: text(Map.get(profile, :branch)),
         pickup_branch_id: Map.get(profile, :pickup_branch_id)
       }}
    end
  end

  defp text(value) when is_binary(value) do
    if String.length(String.trim(value)) in 1..200, do: String.trim(value)
  end

  defp text(_), do: nil

  defp local_branch(store, id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Branch{store: ^store} = branch <- DealAgent.Repo.get(Branch, uuid),
         do: branch,
         else: (_ -> nil)
  end
end
