defmodule DealAgentWeb.OrderLive do
  use DealAgentWeb, :live_view
  alias DealAgent.Orders

  def mount(%{"id" => id}, _, socket) do
    case Orders.get_for_customer(socket.assigns.current_customer.id, id) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, "Order not found in your account.")
         |> redirect(to: "/account/orders")}

      order ->
        mount_order(socket, order)
    end
  end

  def mount(%{"token" => token}, _, socket) do
    with {:ok, id} <-
           Phoenix.Token.verify(DealAgentWeb.Endpoint, "customer-order", token,
             max_age: 60 * 60 * 24 * 30
           ),
         %{} = order <- Orders.get(id) do
      cond do
        is_nil(order.customer_id) ->
          mount_order(socket, order)

        socket.assigns.current_customer && socket.assigns.current_customer.id == order.customer_id ->
          {:ok, redirect(socket, to: "/account/orders/#{order.id}")}

        true ->
          {:ok,
           socket
           |> put_flash(:error, "Sign in to the account that placed this order.")
           |> redirect(to: "/sign-in")}
      end
    else
      _ ->
        {:ok,
         socket |> put_flash(:error, "Order link is invalid or expired.") |> redirect(to: "/")}
    end
  end

  defp mount_order(socket, order) do
    if connected?(socket), do: Process.send_after(self(), :refresh, 5000)
    {:ok, assign(socket, order: order)}
  end

  def handle_info(:refresh, socket) do
    Process.send_after(self(), :refresh, 5000)
    {:noreply, assign(socket, :order, Orders.get(socket.assigns.order.id))}
  end

  def handle_event(
        "decide",
        %{"index" => index, "proposal" => proposal, "decision" => decision},
        socket
      ),
      do:
        result(
          DealAgent.Fulfillment.decide(socket.assigns.order.id, index, proposal, decision),
          socket
        )

  def handle_event("approve-counter", %{"amount" => amount}, socket),
    do: result(DealAgent.Fulfillment.approve_counter(socket.assigns.order.id, amount), socket)

  def handle_event("cancel", _, socket),
    do: result(Orders.cancel_customer(socket.assigns.order.id), socket)

  defp result({:ok, order}, socket), do: {:noreply, assign(socket, :order, order)}

  defp result(_, socket),
    do:
      {:noreply,
       socket
       |> assign(:order, Orders.get(socket.assigns.order.id))
       |> put_flash(:error, "The order has changed. Review its current status and try again.")}

  def render(assigns) do
    ~H"""
    <main class="mx-auto max-w-2xl p-6 space-y-5">
      <h1 class="text-3xl font-bold">Order {String.slice(@order.id, 0, 8)}</h1>
      <p :if={is_nil(@order.customer_id)}>
        Keep this private link to check your order. Anyone with the link can view it.
      </p>
      <p :if={@order.customer_id}>
        Your order is saved in your account.
        <a href="/account/orders" class="underline">View all orders</a>
      </p>
      <section id="original-order" class="rounded-xl border bg-white p-4 space-y-3">
        <h2 class="text-xl font-semibold">What you ordered</h2>
        <p>{Calendar.strftime(@order.inserted_at, "%d %b %Y, %H:%M UTC")}</p>
        <ul>
          <li :for={item <- @order.placed_items}>
            {item["packs"]} × {item["name"]} — KES {item["expected_price"]} per pack · KES {line_total(
              item
            )}
          </li>
        </ul>
        <p>Original grocery estimate: KES {money(@order.estimated_total)}</p>
      </section>
      <h2 class="text-xl font-semibold">Shopping and delivery progress</h2>
      <p id="order-status" class="text-xl font-semibold">{status_label(@order.status)}</p>
      <p :if={@order.status == "awaiting_rider"}>
        Your order is in the dispatch queue. An available rider can accept it.
      </p>
      <p :if={@order.rider}>Rider: {@order.rider}</p>
      <p>Supermarket: {@order.store}</p>
      <p id="current-basket-subtotal">
        Current basket subtotal: KES {money(DealAgent.Fulfillment.subtotal(@order.items))}
      </p>
      <div :for={{item, index} <- Enum.with_index(@order.items)} class="rounded border p-3 space-y-2">
        <p>{item["packs"]} × {item["name"]} · {item["fulfillment"] || "pending"}</p>
        <p>Line subtotal: KES {money(DealAgent.Fulfillment.line_subtotal(item))}</p>
        <div :if={item["proposal"]}>
          <p :if={item["proposal"]["kind"] == "omit"}>
            This item is unavailable. Remove it from your order?
          </p>
          <p :if={item["proposal"]["kind"] == "replace"}>
            Proposed item: {item["proposal"]["name"]}, {item["packs"]} pack(s) at KES {item[
              "proposal"
            ]["price"]} each.
          </p>
          <button
            phx-click="decide"
            phx-value-index={index}
            phx-value-proposal={item["proposal"]["id"]}
            phx-value-decision="approve"
            class="underline"
          >
            Approve change
          </button>
          <button
            phx-click="decide"
            phx-value-index={index}
            phx-value-proposal={item["proposal"]["id"]}
            phx-value-decision="reject"
            class="underline"
          >
            Reject change
          </button>
        </div>
      </div>
      <p>Estimated groceries: KES {money(@order.estimated_total)}</p>
      <p :if={@order.actual_total}>Counter total: KES {@order.actual_total}</p>
      <p :if={@order.status == "at_counter"}>
        Your rider is at the counter. Please arrange payment with the delivery team.
      </p>
      <p>
        Payment arrangement and delivery fee are pending confirmation. This page does not collect payment.
      </p>
      <button
        :if={@order.status == "at_counter" and not @order.counter_approved}
        phx-click="approve-counter"
        phx-value-amount={to_string(@order.actual_total)}
        class="underline"
      >
        Approve counter total of KES {@order.actual_total}
      </button>
      <p :if={@order.counter_approved}>
        Counter total approved. Payment arrangement remains separate.
      </p>
      <button
        :if={@order.status in ["awaiting_rider", "assigned"]}
        phx-click="cancel"
        data-confirm="Cancel this order?"
        class="underline"
      >
        Cancel order
      </button>
      <p>Delivery to: {@order.address}</p>
      <a :if={@order.customer_id} href={"/account/orders/#{@order.id}/reorder"} class="underline">
        Reorder original basket
      </a>
      <a href="/" class="underline">Compare another basket</a>
    </main>
    """
  end

  def money(value), do: value |> Decimal.round(2) |> Decimal.to_string(:normal)

  def line_total(%{"expected_price" => price, "packs" => packs})
      when is_binary(price) and is_integer(packs),
      do: price |> Decimal.new() |> Decimal.mult(packs) |> money()

  def line_total(_), do: "pending"

  def status_label(status), do: status |> String.replace("_", " ") |> String.capitalize()
end
