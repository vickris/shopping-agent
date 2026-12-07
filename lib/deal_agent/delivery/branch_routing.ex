defmodule DealAgent.Delivery.BranchRouting do
  @moduledoc "Nearby branch candidates, never proof of supermarket delivery coverage."
  import Ecto.Query
  alias DealAgent.{Repo, Dispatch.Branch}
  alias DealAgent.Dispatch.Catalogue

  def shortlist(store, %{latitude: lat, longitude: lon}) do
    Repo.all(from b in Branch, where: b.store == ^store)
    |> Enum.reject(&(&1.latitude == 0 and &1.longitude == 0))
    |> Enum.map(fn branch ->
      %{
        id: branch.id,
        name: branch.name,
        retailer_id: branch.retailer_id,
        aliases: branch.aliases,
        distance_km: distance(lat, lon, branch.latitude, branch.longitude)
      }
    end)
    |> Enum.filter(&(&1.distance_km <= 50))
    |> Enum.sort_by(&{&1.distance_km, &1.id})
    |> Enum.take(3)
  end

  def shortlist(_, nil), do: []

  # Called only after the retailer has confirmed the pin. Do not match address
  # labels: those identify a delivery destination, not a fulfillment branch.
  def verify(candidates, location) do
    pickup = location["pickup"] || %{}
    retailer_id = pickup["retailer_id"] || location["branch_id"]
    name = pickup["name"] || location["branch"]

    by_id =
      if retailer_id,
        do: Enum.filter(candidates, &(&1.retailer_id == to_string(retailer_id))),
        else: []

    matches =
      if by_id != [],
        do: by_id,
        else:
          Enum.filter(candidates, fn branch ->
            (is_nil(retailer_id) or not online_id?(branch.retailer_id)) and
              name_matches?(branch, name)
          end)

    case matches do
      [branch] -> %{"status" => "matched", "catalogue_branch_id" => branch.id}
      _ -> %{"status" => if(name || retailer_id, do: "outside_shortlist", else: "branch_unknown")}
    end
  end

  def accept_branch(nil, _), do: nil

  def accept_branch(branch, location) do
    retailer_id = get_in(location, ["pickup", "retailer_id"]) || location["branch_id"]

    if retailer_id && online_id?(branch.retailer_id) &&
         to_string(retailer_id) != branch.retailer_id,
       do: nil,
       else: branch
  end

  defp online_id?(id), do: is_binary(id) and id != "" and not String.contains?(id, ":")

  defp name_matches?(branch, name) when is_binary(name) do
    key = Catalogue.normalize_name(name)

    key != "" and
      Enum.any?([branch.name | branch.aliases], &(Catalogue.normalize_name(&1) == key))
  end

  defp name_matches?(_, _), do: false

  defp distance(lat1, lon1, lat2, lon2) do
    radians = :math.pi() / 180

    a =
      :math.pow(:math.sin((lat2 - lat1) * radians / 2), 2) +
        :math.cos(lat1 * radians) * :math.cos(lat2 * radians) *
          :math.pow(:math.sin((lon2 - lon1) * radians / 2), 2)

    6371 * 2 * :math.asin(:math.sqrt(min(1.0, max(0.0, a))))
  end
end
