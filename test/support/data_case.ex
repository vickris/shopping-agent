defmodule DealAgent.DataCase do
  @moduledoc """
  This module defines the setup for tests requiring
  access to the application's data layer.

  You may define functions here to be used as helpers in
  your tests.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use DealAgent.DataCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      alias DealAgent.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import DealAgent.DataCase
    end
  end

  setup tags do
    DealAgent.DataCase.setup_sandbox(tags)
    :ok
  end

  @doc """
  Sets up the sandbox based on the test tags.
  """
  def setup_sandbox(tags) do
    caller = self()
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(DealAgent.Repo, shared: not tags[:async])

    on_exit(fn ->
      # Catalogue SQL tasks deliberately outlive cancelled browser tasks. Let this
      # test's operations finish before rolling back its sandbox connection.
      await_catalogue_tasks(caller, System.monotonic_time(:millisecond) + 2000)
      Ecto.Adapters.SQL.Sandbox.stop_owner(pid)
    end)
  end

  defp await_catalogue_tasks(caller, deadline) do
    tasks =
      for supervisor <- [DealAgent.CatalogueTasks, DealAgent.CatalogueDatabase],
          Process.whereis(supervisor),
          task <- Task.Supervisor.children(supervisor),
          {:dictionary, dictionary} <- [Process.info(task, :dictionary)],
          caller in Keyword.get(dictionary, :"$callers", []),
          do: task

    if tasks != [] and System.monotonic_time(:millisecond) < deadline do
      Process.sleep(10)
      await_catalogue_tasks(caller, deadline)
    end
  end

  @doc """
  A helper that transforms changeset errors into a map of messages.

      assert {:error, changeset} = Accounts.create_user(%{password: "short"})
      assert "password is too short" in errors_on(changeset).password
      assert %{password: ["password is too short"]} = errors_on(changeset)

  """
  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
