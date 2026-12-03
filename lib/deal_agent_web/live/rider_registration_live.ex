defmodule DealAgentWeb.RiderRegistrationLive do
  use DealAgentWeb, :live_view
  def mount(_, _, socket), do: {:ok, socket}

  def handle_event("apply", _, socket) do
    case DealAgent.Accounts.Roles.apply_rider(socket.assigns.current_customer) do
      {:ok, user} -> {:noreply, assign(socket, :current_customer, user)}
      _ -> {:noreply, put_flash(socket, :error, "Application could not be submitted.")}
    end
  end

  def render(assigns) do
    ~H"""
    <section class="service-page service-onboarding">
      <h1 class="service-onboarding-title">Become a rider</h1>
      <p>
        Use your existing phone or Google account. An administrator must approve your application before you receive shopping jobs.
      </p>
      <p>Application status: {@current_customer.rider_status}</p>
      <button
        :if={@current_customer.rider_status in ["not_applied", "rejected"]}
        phx-click="apply"
        class="service-button service-primary"
      >
        Apply to become a rider
      </button>
      <p :if={@current_customer.rider_status == "pending"}>
        Your application is awaiting administrator approval. Refresh this page after approval.
      </p>
      <a
        :if={@current_customer.rider_status == "approved"}
        href="/rider/dashboard"
        class="service-text-link"
      >
        Open rider dashboard
      </a>
      <a href="/rider/mobile" class="service-text-link">Connect the rider mobile app</a>
      <a href="/account/orders" class="service-text-link">My orders</a>
    </section>
    """
  end
end
