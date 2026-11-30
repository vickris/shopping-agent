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
    <section class="mx-auto max-w-lg p-6 space-y-5">
      <h1 class="text-3xl font-bold">Become a rider</h1>
      <p>
        Use your existing phone or Google account. An administrator must approve your application before you receive shopping jobs.
      </p>
      <p>Application status: {@current_customer.rider_status}</p>
      <button
        :if={@current_customer.rider_status in ["not_applied", "rejected"]}
        phx-click="apply"
        class="rounded bg-blue-800 p-3 text-white"
      >
        Apply to become a rider
      </button>
      <p :if={@current_customer.rider_status == "pending"}>
        Your application is awaiting administrator approval. Refresh this page after approval.
      </p>
      <a :if={@current_customer.rider_status == "approved"} href="/rider/dashboard" class="underline">
        Open rider dashboard
      </a>
      <a href="/rider/mobile" class="underline">Connect the rider mobile app</a>
      <a href="/account/orders" class="underline">My orders</a>
    </section>
    """
  end
end
