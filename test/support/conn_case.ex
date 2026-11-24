defmodule DealAgentWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use DealAgentWeb.ConnCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      # The default endpoint for testing
      @endpoint DealAgentWeb.Endpoint

      use DealAgentWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import DealAgentWeb.ConnCase
    end
  end

  def log_in_customer(conn, attrs \\ %{}) do
    customer =
      DealAgent.Repo.insert!(
        struct(
          DealAgent.Accounts.Customer,
          Map.merge(
            %{
              phone:
                "+2547" <>
                  String.pad_leading(
                    Integer.to_string(System.unique_integer([:positive])),
                    8,
                    "0"
                  ),
              name: "Test Customer"
            },
            attrs
          )
        )
      )

    token = DealAgent.Accounts.create_session(customer)

    {Plug.Test.init_test_session(conn,
       customer_token: token,
       live_socket_id: DealAgent.Accounts.socket_id(token)
     ), customer}
  end

  setup tags do
    DealAgent.DataCase.setup_sandbox(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end
end
