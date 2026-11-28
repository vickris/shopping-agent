defmodule DealAgentWeb.RolesLive do
  use DealAgentWeb, :live_view
  alias DealAgent.Accounts.Roles
  def mount(_, _, socket), do: {:ok, assign(socket, :users, Roles.users())}

  def handle_event("manage", %{"id" => id, "action" => action}, socket) do
    case Roles.manage(socket.assigns.current_customer, id, action) do
      {:ok, _} -> {:noreply, assign(socket, :users, Roles.users())}
      _ -> {:noreply, put_flash(socket, :error, "This permission change is not allowed.")}
    end
  end

  def render(assigns) do
    ~H"""
    <section class="mx-auto max-w-4xl p-6 space-y-5">
      <h1 class="text-3xl font-bold">Users and rider approvals</h1>
      <a href="/operations" class="underline">Delivery operations</a>
      <article :for={user <- @users} class="rounded border p-4 space-y-3">
        <p>
          {user.name || user.phone || user.email} · {Enum.join(user.roles, ", ")} · Rider: {user.rider_status}
        </p>
        <button
          :if={user.rider_status == "pending"}
          phx-click="manage"
          phx-value-id={user.id}
          phx-value-action="approve_rider"
        >
          Approve rider
        </button>
        <button
          :if={user.rider_status == "pending"}
          phx-click="manage"
          phx-value-id={user.id}
          phx-value-action="reject_rider"
        >
          Reject application
        </button>
        <button
          :if={not Roles.has?(user, "admin")}
          phx-click="manage"
          phx-value-id={user.id}
          phx-value-action="grant_admin"
          data-confirm="Grant this account admin access to users and delivery operations?"
        >
          Grant admin access
        </button>
      </article>
    </section>
    """
  end
end
