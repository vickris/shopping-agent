defmodule DealAgent.Dispatch.Catalogue do
  @moduledoc "Shared pickup branches learned from confirmed supermarket sessions."
  import Ecto.Query
  alias DealAgent.{Repo, Dispatch.Branch}

  # Only call with a confirmed browser worker result, never customer form coordinates.
  def remember(store, %{"name" => name, "latitude" => lat, "longitude" => lon} = pickup)
      when is_binary(name) and is_number(lat) and is_number(lon) do
    attrs = %{
      "store" => store,
      "name" => String.trim(name),
      "latitude" => lat,
      "longitude" => lon,
      "retailer_id" => pickup["retailer_id"],
      "coordinate_source" => "supermarket",
      "source_url" => pickup["source_url"],
      "aliases" => pickup["aliases"] || [],
      "observed_at" => DateTime.utc_now() |> DateTime.truncate(:second)
    }

    changeset = Branch.changeset(%Branch{}, attrs)

    if changeset.valid? and not (lat == 0 and lon == 0) do
      Repo.transaction(fn ->
        Ecto.Adapters.SQL.query!(Repo, "SELECT pg_advisory_xact_lock(73419026)", [], log: false)
        names = Enum.map([attrs["name"] | attrs["aliases"]], &normalize_name/1)

        existing =
          Repo.all(from b in Branch, where: b.store == ^store)
          |> Enum.filter(fn b ->
            Enum.any?([b.name | b.aliases], &(normalize_name(&1) in names))
          end)

        by_id =
          if attrs["retailer_id"],
            do: Repo.get_by(Branch, store: store, retailer_id: attrs["retailer_id"])

        existing = if by_id, do: [by_id], else: existing

        branch =
          case existing do
            [branch] -> branch
            [] -> %Branch{}
            _ -> Repo.rollback(:ambiguous_branch)
          end

        attrs =
          attrs
          |> Map.put(
            "aliases",
            Enum.uniq(
              branch.aliases ++ attrs["aliases"] ++ if(branch.id, do: [branch.name], else: [])
            )
          )
          |> Map.put("source_url", attrs["source_url"] || branch.source_url)

        # Public locator IDs are not online inventory IDs. Refresh coordinates
        # without discarding an online ID already learned from a confirmed store.
        attrs =
          if branch.retailer_id && attrs["retailer_id"] &&
               not String.contains?(branch.retailer_id, ":") &&
               String.contains?(attrs["retailer_id"], ":"),
             do: Map.put(attrs, "retailer_id", branch.retailer_id),
             else: attrs

        # Preserve manually curated points; fresh retailer observations update learned ones.
        if branch.id && branch.coordinate_source != "supermarket" do
          branch
          |> Ecto.Changeset.change(
            aliases: Enum.uniq(branch.aliases ++ attrs["aliases"] ++ [attrs["name"]])
          )
          |> Repo.update!()
        else
          case branch |> Branch.changeset(attrs) |> Repo.insert_or_update() do
            {:ok, saved} -> saved
            {:error, _} -> Repo.rollback(:invalid_pickup)
          end
        end
      end)
    else
      {:error, :invalid_pickup}
    end
  end

  def remember(_, _), do: {:error, :pickup_coordinates_missing}

  def find(store, name) when is_binary(name) do
    key = normalize_name(name)

    case Repo.all(from b in Branch, where: b.store == ^store)
         |> Enum.filter(fn b -> Enum.any?([b.name | b.aliases], &(normalize_name(&1) == key)) end) do
      [branch] -> branch
      _ -> nil
    end
  end

  def find(_, _), do: nil

  def normalize_name(name) do
    name
    |> String.downcase()
    |> String.replace(~r/\b(?:naivas|carrefour|quickmart|foodplus|supermarket)\b/u, " ")
    |> String.replace(~r/[^\p{L}\p{N}]+/u, " ")
    |> String.trim()
  end
end
