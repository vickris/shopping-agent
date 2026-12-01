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
      "observed_at" => DateTime.utc_now() |> DateTime.truncate(:second)
    }

    changeset = Branch.changeset(%Branch{}, attrs)

    if changeset.valid? and not (lat == 0 and lon == 0) do
      Repo.transaction(fn ->
        Ecto.Adapters.SQL.query!(Repo, "SELECT pg_advisory_xact_lock(73419026)", [], log: false)
        key = String.downcase(attrs["name"])

        existing =
          Repo.all(
            from b in Branch,
              where: b.store == ^store and fragment("lower(trim(?))", b.name) == ^key
          )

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

        # Preserve manually curated points; fresh retailer observations update learned ones.
        if branch.id && branch.coordinate_source != "supermarket" do
          branch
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
    key = name |> String.trim() |> String.downcase()

    case Repo.all(
           from b in Branch,
             where: b.store == ^store and fragment("lower(trim(?))", b.name) == ^key
         ) do
      [branch] -> branch
      _ -> nil
    end
  end

  def find(_, _), do: nil
end
