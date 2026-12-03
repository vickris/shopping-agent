defmodule DealAgentWeb.CustomerOrdersLive do
  use DealAgentWeb, :live_view
  alias DealAgent.Orders
  import DealAgentWeb.FulfillmentUI
  def mount(_, _, socket), do: {:ok, assign(socket, orders: [], page: 1, filter: "all")}

  def handle_params(params, _, socket) do
    page =
      case Integer.parse(params["page"] || "1") do
        {n, ""} when n > 0 and n <= 10000 -> n
        _ -> 1
      end

    filter =
      if params["status"] in ~w(active delivered cancelled), do: params["status"], else: "all"

    {:noreply,
     assign(socket,
       filter: filter,
       page: page,
       orders: Orders.list_for_customer(socket.assigns.current_customer.id, page, filter)
     )}
  end

  def render(assigns) do
    ~H"""
    <section class="service-page" aria-labelledby="orders-title">
      <div class="service-heading">
        <div>
          <p class="service-eyebrow">YOUR SHOPPING ACCOUNT</p>
          <h1 id="orders-title">My orders</h1>
          <p>Track your groceries, review changes, and shop your favourites again.</p>
        </div>
        <a href="/" class="service-button service-primary">
          Start a new basket <span aria-hidden="true">→</span>
        </a>
      </div>
      <div class="service-split">
        <div class="service-stack">
          <nav class="service-tabs" aria-label="Filter orders">
            <.link
              :for={
                {value, label} <- [
                  {"all", "All orders"},
                  {"active", "In progress"},
                  {"delivered", "Delivered"},
                  {"cancelled", "Cancelled"}
                ]
              }
              patch={"/account/orders?status=#{value}"}
              aria-current={if @filter == value, do: "page"}
            >
              {label}
            </.link>
          </nav>
          <div :if={@orders == []} class="service-empty">
            <.icon name="hero-shopping-bag" class="h-10 w-10" />
            <h2>
              {if @filter == "all", do: "Your orders belong here", else: "No orders in this view"}
            </h2>
            <p>Once you place an order, follow its progress and review your basket here.</p>
            <a href="/" class="service-button">Compare groceries</a>
          </div>
          <article
            :for={order <- @orders}
            id={"history-order-#{order.id}"}
            class="service-card order-history-card"
          >
            <div class="service-card-bar">
              <div>
                <span class="service-eyebrow">{String.upcase(order.store)}</span>
                <h2>Order {String.slice(order.id, 0, 8)}</h2>
              </div>
              <.status_badge status={order.status} />
            </div>
            <div class="order-history-body">
              <div>
                <p class="service-muted">
                  {Calendar.strftime(
                    DateTime.add(order.inserted_at, 3 * 3600),
                    "%d %b %Y · %H:%M EAT"
                  )}
                </p>
                <ul class="order-preview-items">
                  <li :for={item <- Enum.take(order.placed_items, 3)}>
                    {item["packs"]} × {item["name"]}
                  </li>
                </ul>
                <p :if={length(order.placed_items) > 3} class="service-muted">
                  + {length(order.placed_items) - 3} more items
                </p>
              </div>
              <div class="order-history-total">
                <span class="service-muted">Original grocery estimate</span><strong>KES {DealAgentWeb.OrderLive.money(order.estimated_total)}</strong>
                <p :if={order.actual_total}>
                  Counter grocery total: KES {DealAgentWeb.OrderLive.money(order.actual_total)} · {if order.counter_approved,
                    do: "approved",
                    else: "awaiting approval"}
                </p>
              </div>
            </div>
            <div class="service-card-footer">
              <p>Delivery fee and payment arrangement pending.</p>
              <div class="service-actions">
                <a
                  :if={
                    order.status == "at_counter" and not order.counter_approved and order.actual_total
                  }
                  href={"/account/orders/#{order.id}#counter-approval"}
                  class="service-button service-primary"
                >
                  Review and approve counter total
                </a>
                <a href={"/account/orders/#{order.id}"} class="service-button">
                  View items, amounts and progress
                </a>
                <a href={"/account/orders/#{order.id}/reorder"} class="service-text-link">
                  Reorder original basket <span aria-hidden="true">↗</span>
                </a>
              </div>
            </div>
          </article>
          <nav aria-label="Order history pages" class="service-actions">
            <.link
              :if={@page > 1}
              patch={"/account/orders?status=#{@filter}&page=#{@page - 1}"}
              class="service-button"
            >
              Newer orders
            </.link>
            <.link
              :if={length(@orders) == 20}
              patch={"/account/orders?status=#{@filter}&page=#{@page + 1}"}
              class="service-button"
            >
              Older orders
            </.link>
          </nav>
        </div>
        <aside class="service-stack" aria-label="Your account">
          <section class="service-card service-card-pad">
            <h2>Your account</h2>
            <p class="service-muted">Signed in as</p>
            <p class="service-account-name">
              {@current_customer.name || @current_customer.phone || @current_customer.email}
            </p>
            <p :if={@current_customer.name} class="service-muted">
              {@current_customer.phone || @current_customer.email}
            </p>
            <a :if={is_nil(@current_customer.phone)} href="/sign-in?link=1" class="service-text-link">
              Add a verified phone
            </a>
            <a
              :if={is_nil(@current_customer.google_sub)}
              href="/auth/google?link=1"
              class="service-text-link"
            >
              Link Google to this account
            </a>
          </section>
          <section class="service-card service-card-pad">
            <p class="service-eyebrow">DELIVER WITH US</p>
            <h2>Your rider workspace</h2>
            <p class="service-muted">
              Manage shopping requests and deliveries from your rider account.
            </p>
            <a href="/rider/register" class="service-text-link">
              Become a rider / application status →
            </a><a
              :if={DealAgent.Accounts.Roles.has?(@current_customer, "admin")}
              href="/admin/users"
              class="service-text-link"
            >Manage users and riders</a>
          </section>
        </aside>
      </div>
    </section>
    """
  end
end
