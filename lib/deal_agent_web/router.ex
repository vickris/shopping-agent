defmodule DealAgentWeb.Router do
  use DealAgentWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {DealAgentWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :operations do
    plug DealAgentWeb.OperationsAuth
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", DealAgentWeb do
    pipe_through :api
    get "/health", HealthController, :show
  end

  scope "/", DealAgentWeb do
    pipe_through :browser

    live "/", ShopperLive
    live "/orders/:token", OrderLive
    live "/rider/:token", RiderLive
  end

  scope "/operations", DealAgentWeb do
    pipe_through [:browser, :operations]
    live "/", OperationsLive
  end

  # Other scopes may use custom stacks.
  # scope "/api", DealAgentWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:deal_agent, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: DealAgentWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
