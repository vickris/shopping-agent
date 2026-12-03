defmodule DealAgentWeb.Router do
  use DealAgentWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug DealAgentWeb.CustomerAuth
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
    post "/api/rider/mobile/session", RiderMobileSessionController, :create
    post "/api/rider/account/code", RiderAccountController, :request_code
    post "/api/rider/account/verify", RiderAccountController, :verify
    get "/api/rider/account", RiderAccountController, :show
    post "/api/rider/account/application", RiderAccountController, :apply
    delete "/api/rider/account", RiderAccountController, :logout
    get "/api/rider/me", RiderAPIController, :me
    get "/api/rider/jobs", RiderAPIController, :jobs
    get "/api/rider/jobs/:id", RiderAPIController, :job
    post "/api/rider/jobs/:id/advance", RiderAPIController, :advance
    post "/api/rider/jobs/:id/items/:index", RiderAPIController, :item
    delete "/api/rider/mobile/session", RiderAPIController, :logout
    post "/api/rider/delivery-sharing", RiderAPIController, :sharing
    post "/api/rider/delivery-location", RiderAPIController, :delivery_location
    post "/api/rider/location", RiderAPIController, :location
    post "/api/rider/availability", RiderAPIController, :availability
    get "/api/rider/offers", RiderAPIController, :offers
    post "/api/rider/offers/:id/seen", RiderAPIController, :seen
    post "/api/rider/offers/:id", RiderAPIController, :reply
  end

  scope "/", DealAgentWeb do
    pipe_through :browser

    get "/sign-in", CustomerSessionController, :new
    post "/sign-in/phone", CustomerSessionController, :request_code
    post "/sign-in/verify", CustomerSessionController, :verify
    delete "/sign-out", CustomerSessionController, :delete
    get "/auth/google", CustomerSessionController, :google
    get "/auth/google/callback", CustomerSessionController, :callback

    live_session :customer, on_mount: [{DealAgentWeb.CustomerAuth, :default}] do
      live "/", ShopperLive
      live "/resume-order/:draft", ShopperLive
      live "/orders/:token", OrderLive
    end

    live_session :signed_in_customer, on_mount: [{DealAgentWeb.CustomerAuth, :require}] do
      live "/account/orders", CustomerOrdersLive
      live "/account/orders/:id", OrderLive
      live "/account/orders/:reorder_id/reorder", ShopperLive
    end

    live_session :rider_registration, on_mount: [{DealAgentWeb.CustomerAuth, :require}] do
      live "/rider/register", RiderRegistrationLive
      live "/rider/dashboard", RiderLive
      live "/rider/mobile", RiderMobileLive
    end

    live_session :admin_users, on_mount: [{DealAgentWeb.CustomerAuth, :admin}] do
      live "/admin/users", RolesLive
    end

    live_session :rider_links, on_mount: [{DealAgentWeb.CustomerAuth, :default}] do
      live "/rider/:token", RiderLive
    end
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
