defmodule DealAgent.Accounts.StorePreferences do
  @moduledoc "Account-owned, bounded pickup-store preferences. No retailer sessions or cookies are persisted."
  import Ecto.Query
  alias DealAgent.{Repo, Accounts.Customer}

  def naivas(nil), do: []
  def naivas(user), do: Repo.get!(Customer, user.id).saved_naivas_stores

  def remember_naivas(nil, _), do: :ok

  def remember_naivas(user, branch) when is_binary(branch) do
    branch = String.trim(branch)

    if branch == "" or String.length(branch) > 200 do
      {:error, :invalid_store}
    else
      Repo.transaction(fn ->
        current = Repo.one!(from c in Customer, where: c.id == ^user.id, lock: "FOR UPDATE")

        stores =
          [branch | Enum.reject(current.saved_naivas_stores, &(&1 == branch))] |> Enum.take(5)

        current |> Ecto.Changeset.change(saved_naivas_stores: stores) |> Repo.update!()
      end)
    end
  end
end
