defmodule DealAgentWeb.OrderLive do
  use DealAgentWeb, :live_view
  alias DealAgent.Orders

  def mount(%{"token" => token}, _, socket) do
    with {:ok, id} <-
           Phoenix.Token.verify(DealAgentWeb.Endpoint, "customer-order", token,
             max_age: 60 * 60 * 24 * 30
           ),
         %{} = order <- Orders.get(id) do
      if connected?(socket), do: Process.send_after(self(), :refresh, 5000)
      {:ok, assign(socket, order: order)}
    else
      _ ->
        {:ok,
         socket |> put_flash(:error, "Order link is invalid or expired.") |> redirect(to: "/")}
    end
  end

  def handle_info(:refresh, socket) do
    Process.send_after(self(), :refresh, 5000)
    {:noreply, assign(socket, :order, Orders.get(socket.assigns.order.id))}
  end

  def render(assigns) do
    ~H"""
    <main class="mx-auto max-w-2xl p-6 space-y-5">
      <h1 class="text-3xl font-bold">Your order</h1>
      <p>Keep this private link to check your order. Anyone with the link can view it.</p>
      <p id="order-status" class="text-xl font-semibold">{status_label(@order.status)}</p>
      <p :if={@order.status == "awaiting_rider"}>
        Your order is in the dispatch queue. An available rider can accept it.
      </p>
      <p :if={@order.rider}>Rider: {@order.rider}</p>
      <p>Supermarket: {@order.store}</p>
      <ul>
        <li :for={item <- @order.items}>{item["packs"]} × {item["name"]}</li>
      </ul>
      <p>Estimated groceries: KES {@order.estimated_total}</p>
      <p :if={@order.actual_total}>Counter total: KES {@order.actual_total}</p>
      <p :if={@order.status == "at_counter"}>
        Your rider is at the counter. Please arrange payment with the delivery team.
      </p>
      <p>
        Payment arrangement and delivery fee are pending confirmation. This page does not collect payment.
      </p>
      <p>Delivery to: {@order.address}</p>
      <a href="/" class="underline">Compare another basket</a>
    </main>
    """
  end

  def status_label(status), do: status |> String.replace("_", " ") |> String.capitalize()
end
