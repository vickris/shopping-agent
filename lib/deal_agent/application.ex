defmodule DealAgent.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children =
      [
        {DealAgent.Supermarkets.SearchCache, []},
        {DealAgent.Supermarkets.Naivas.PublicSession, []},
        {Task.Supervisor, name: DealAgent.CatalogueTasks, max_children: 16},
        Supervisor.child_spec(
          {Task.Supervisor, name: DealAgent.CatalogueDatabase, max_children: 128},
          id: DealAgent.CatalogueDatabase
        ),
        {DealAgent.Supermarkets.SearchQueue, :carrefour},
        {DealAgent.Supermarkets.SearchQueue, :quickmart},
        {DealAgent.Supermarkets.SearchQueue, :naivas},
        {DealAgent.Supermarkets.SearchQueue, :foodplus},
        {DealAgent.Checkout.CartJobs, []},
        {DealAgent.Delivery.Sessions, []},
        DealAgentWeb.Telemetry,
        DealAgent.Repo,
        DealAgent.Dispatch.Worker,
        {DNSCluster, query: Application.get_env(:deal_agent, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: DealAgent.PubSub},
        # Start the Finch HTTP client for sending emails
        {Finch, name: DealAgent.Finch},
        {DealAgent.Delivery.Geocoder, []},
        # Start a worker by calling: DealAgent.Worker.start_link(arg)
        # {DealAgent.Worker, arg},
        # Start to serve requests, typically the last entry
        DealAgentWeb.Endpoint
      ] ++ agent_trace_children()

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: DealAgent.Supervisor]
    Supervisor.start_link(children, opts)
  end

  defp agent_trace_children do
    if Application.get_env(:deal_agent, :agent_trace_database, false) do
      options =
        DealAgent.Repo.config()
        |> Keyword.take([:hostname, :port, :database, :username, :password, :ssl, :socket_options])
        |> Keyword.put(:name, DealAgent.AgentTracePostgres)

      [{Postgrex, options}]
    else
      []
    end
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    DealAgentWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
