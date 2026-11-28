defmodule Mix.Tasks.Accounts.GrantAdmin do
  use Mix.Task
  @shortdoc "Explicitly grant admin access to an existing verified account UUID"
  def run([id]) do
    Mix.Task.run("app.config")
    {:ok, _} = Application.ensure_all_started(:ecto_sql)
    {:ok, _} = Application.ensure_all_started(:postgrex)
    {:ok, _} = DealAgent.Repo.start_link()
    {:ok, id} = Ecto.UUID.cast(id)
    user = DealAgent.Repo.get!(DealAgent.Accounts.Customer, id)

    user
    |> Ecto.Changeset.change(roles: Enum.uniq(user.roles ++ ["admin"]))
    |> DealAgent.Repo.update!()

    Mix.shell().info("Admin role granted to the specified account. Sign in again.")
  end

  def run(_), do: Mix.raise("Usage: mix accounts.grant_admin ACCOUNT_UUID")
end
