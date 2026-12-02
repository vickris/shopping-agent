defmodule DealAgentWeb.CustomerOrdersLive do
  use DealAgentWeb, :live_view
  alias DealAgent.Orders
  def mount(_, _, socket), do: {:ok, assign(socket, orders: [], page: 1)}

  def handle_params(params, _, socket) do
    page =
      case Integer.parse(params["page"] || "1") do
        {n, ""} when n > 0 and n <= 10000 -> n
        _ -> 1
      end

    {:noreply,
     assign(socket,
       page: page,
       orders: Orders.list_for_customer(socket.assigns.current_customer.id, page)
     )}
  end

  def render(assigns) do
    ~H"""
    <section class="mx-auto max-w-3xl p-6 space-y-5">
      <h1 class="text-3xl font-bold">My orders</h1>
      <p>Account ID: {@current_customer.id} · Roles: {Enum.join(@current_customer.roles, ", ")}</p>
      <a href="/rider/register" class="underline">Become a rider / application status</a>
      <a
        :if={DealAgent.Accounts.Roles.has?(@current_customer, "admin")}
        href="/admin/users"
        class="underline"
      >
        Manage users and riders
      </a>
      <p>Signed in as {@current_customer.phone || @current_customer.email}.</p>
      <div class="flex flex-wrap gap-4">
        <a href="/" class="underline">Compare groceries</a>
        <a :if={is_nil(@current_customer.phone)} href="/sign-in?link=1" class="underline">
          Add a verified phone
        </a>
        <a :if={is_nil(@current_customer.google_sub)} href="/auth/google?link=1" class="underline">
          Link Google to this account
        </a>
      </div>
      <p :if={@orders == []}>
        No orders on this page yet. Your orders and amounts will be saved here.
      </p>
      <article
        :for={order <- @orders}
        id={"history-order-#{order.id}"}
        class="rounded-xl border bg-white p-5 space-y-3"
      >
        <h2 class="text-xl font-semibold">
          {String.capitalize(order.store)} · Order {String.slice(order.id, 0, 8)}
        </h2>
        <p>
          {Calendar.strftime(order.inserted_at, "%d %b %Y, %H:%M UTC")} · {DealAgentWeb.OrderLive.status_label(
            order.status
          )}
        </p>
        <ul>
          <li :for={item <- order.placed_items}>{item["packs"]} × {item["name"]}</li>
        </ul>
        <p>Original grocery estimate: KES {DealAgentWeb.OrderLive.money(order.estimated_total)}</p>
        <p :if={order.actual_total}>
          Counter grocery total: KES {DealAgentWeb.OrderLive.money(order.actual_total)} · {if order.counter_approved,
            do: "approved",
            else: "awaiting approval"}
        </p>
        <p class="text-sm text-gray-600">Delivery fee and payment arrangement pending.</p>
        <a
          :if={order.status == "at_counter" and not order.counter_approved and order.actual_total}
          href={"/account/orders/#{order.id}#counter-approval"}
          class="inline-flex rounded bg-blue-800 px-4 py-2 font-semibold text-white"
        >
          Review and approve counter total
        </a>
        <a href={"/account/orders/#{order.id}/reorder"} class="underline font-semibold">
          Reorder original basket
        </a>
        <a href={"/account/orders/#{order.id}"} class="underline font-semibold">
          View items, amounts and progress
        </a>
      </article>
      <nav aria-label="Order history pages" class="flex gap-5">
        <.link :if={@page > 1} patch={"/account/orders?page=#{@page - 1}"} class="underline">
          Newer orders
        </.link>
        <.link
          :if={length(@orders) == 20}
          patch={"/account/orders?page=#{@page + 1}"}
          class="underline"
        >
          Older orders
        </.link>
      </nav>
    </section>
    """
  end
end
