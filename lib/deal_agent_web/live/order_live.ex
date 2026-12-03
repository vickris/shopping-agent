defmodule DealAgentWeb.OrderLive do
  use DealAgentWeb, :live_view
  alias DealAgent.Orders
  import DealAgentWeb.FulfillmentUI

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
    socket = assign(socket, :tracking_rider_id, nil) |> subscribe_tracking(order)
    {:ok, assign(socket, order: order, tracking: DealAgent.Delivery.Tracking.estimate(order))}
  end

  defp subscribe_tracking(socket, order) do
    previous = socket.assigns.tracking_rider_id
    target = if order.status in ["delivered", "cancelled"], do: nil, else: order.rider_id

    if connected?(socket) and previous != target do
      if previous, do: Phoenix.PubSub.unsubscribe(DealAgent.PubSub, "rider-location:#{previous}")

      if target,
        do: Phoenix.PubSub.subscribe(DealAgent.PubSub, "rider-location:#{target}")
    end

    assign(socket, :tracking_rider_id, target)
  end

  defp refresh_tracking(socket) do
    order = Orders.get(socket.assigns.order.id)

    socket
    |> subscribe_tracking(order)
    |> assign(order: order, tracking: DealAgent.Delivery.Tracking.estimate(order))
  end

  def handle_info(:refresh, socket) do
    Process.send_after(self(), :refresh, 5000)
    {:noreply, refresh_tracking(socket)}
  end

  def handle_info(:rider_location_updated, socket), do: {:noreply, refresh_tracking(socket)}

  def handle_event("delivery-destination", attrs, socket) do
    case DealAgent.Delivery.Tracking.destination(socket.assigns.order.id, attrs) do
      {:ok, order} ->
        {:noreply,
         socket
         |> assign(order: order, tracking: DealAgent.Delivery.Tracking.estimate(order))
         |> put_flash(
           :info,
           "Delivery point confirmed. Arrival estimates start when your rider leaves the store."
         )}

      _ ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Use a precise delivery location. Completed or cancelled orders cannot be changed."
         )}
    end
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

  defp result({:ok, order}, socket),
    do:
      {:noreply,
       assign(socket, order: order, tracking: DealAgent.Delivery.Tracking.estimate(order))}

  defp result(_, socket),
    do:
      {:noreply,
       socket
       |> assign(:order, Orders.get(socket.assigns.order.id))
       |> put_flash(:error, "The order has changed. Review its current status and try again.")}

  def render(assigns) do
    ~H"""
    <section class="service-page" aria-labelledby="order-title">
      <a :if={@order.customer_id} href="/account/orders" class="service-text-link">← My orders</a>
      <div class="service-heading">
        <div>
          <p class="service-eyebrow">{String.upcase(@order.store)} / ORDER DETAILS</p>
          <h1 id="order-title">Order {String.slice(@order.id, 0, 8)}</h1>
          <p>
            {Calendar.strftime(DateTime.add(@order.inserted_at, 3 * 3600), "%d %b %Y · %H:%M EAT")}
          </p>
        </div>
        <div id="order-status"><.status_badge status={@order.status} /></div>
      </div>
      <p :if={is_nil(@order.customer_id)} class="service-callout">
        Keep this private link to check your order. Anyone with the link can view it.
      </p>
      <.order_progress status={@order.status} />
      <div class="service-split">
        <div class="service-stack">
          <section id="delivery-tracking" class="service-card service-card-pad">
            <h2 class="service-section-title">Delivery arrival</h2>
            <p :if={@tracking.status == :not_departed}>
              Your rider has not started delivery yet. The arrival countdown starts after leaving the store.
            </p>
            <p :if={@tracking.status == :delivered}>Your delivery is complete.</p>
            <p :if={@tracking.status == :cancelled}>This order was cancelled.</p>
            <p :if={@tracking.status == :missing_destination}>
              Confirm your delivery point below to get an arrival estimate.
            </p>
            <p :if={@tracking.status == :location_unavailable}>
              Waiting for your rider to share a live delivery location.
            </p>
            <p :if={@tracking.status == :location_stale}>
              Live tracking is reconnecting. Waiting for the rider’s next location update.
            </p>
            <div :if={@tracking.status == :ready}>
              <p>Rider is approximately {@tracking.distance_km} km away (straight-line distance).</p>
              <p>
                Estimated arrival in
                <strong
                  id={"delivery-countdown-#{@order.id}"}
                  phx-hook="DeliveryCountdown"
                  data-arrival={DateTime.to_unix(@tracking.arrival, :millisecond)}
                  data-now={DateTime.to_unix(@tracking.now, :millisecond)}
                  data-stale={DateTime.to_unix(@tracking.stale_at, :millisecond)}
                >
                  {div(@tracking.remaining_seconds, 60)} minutes
                </strong>
              </p>
              <p>
                This is an approximate arrival time. It updates as your rider moves and does not include live traffic.
              </p>
              <p>
                Rider location last updated {Calendar.strftime(
                  DateTime.add(@tracking.updated_at, 3 * 3600),
                  "%H:%M:%S EAT"
                )}.
              </p>
            </div>
            <div
              :if={
                @order.status not in ["delivered", "cancelled"] and is_nil(@order.delivery_latitude)
              }
              id="delivery-destination"
              phx-hook="DeliveryDestination"
              phx-update="ignore"
            >
              <p>
                Only use your current location if you are at the delivery address. It is shared with our delivery service to estimate arrival.
              </p>
              <button type="button" data-destination-location class="service-button service-primary">
                I am at the delivery address · use my location
              </button>
              <p data-location-status role="status"></p>
            </div>
            <p :if={not is_nil(@order.delivery_latitude)}>
              Delivery point saved. Live arrival updates use your rider’s location; you do not need to keep sharing yours.
            </p>
            <details :if={
              not is_nil(@order.delivery_latitude) and @order.status not in ["delivered", "cancelled"]
            }>
              <summary>Change delivery point</summary>
              <div id="change-delivery-destination" phx-hook="DeliveryDestination" phx-update="ignore">
                <p>Only update this when you are at the new delivery address.</p>
                <button type="button" data-destination-location class="service-button">
                  Use my current location
                </button>
                <p data-location-status role="status"></p>
              </div>
            </details>
          </section>

          <section class="service-card service-card-pad">
            <div class="service-section-heading">
              <h2>Your basket</h2>
              <span class="service-muted">{length(@order.items)} items</span>
            </div>
            <p id="current-basket-subtotal" class="service-callout">
              Current basket subtotal: KES {money(DealAgent.Fulfillment.subtotal(@order.items))}
            </p>
            <div :for={{item, index} <- Enum.with_index(@order.items)} class="service-item-row">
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
                  class="service-button"
                >
                  Approve change
                </button>
                <button
                  phx-click="decide"
                  phx-value-index={index}
                  phx-value-proposal={item["proposal"]["id"]}
                  phx-value-decision="reject"
                  class="service-button"
                >
                  Reject change
                </button>
              </div>
            </div>
          </section>
          <details id="original-order" class="service-card service-card-pad">
            <summary>What you ordered · original basket</summary>
            <ul class="service-original-items">
              <li :for={item <- @order.placed_items}>
                {item["packs"]} × {item["name"]} — KES {item["expected_price"]} per pack · KES {line_total(
                  item
                )}
              </li>
            </ul>
            <p class="service-muted">
              Original grocery estimate: KES {money(@order.estimated_total)}
            </p>
          </details>
        </div>
        <aside class="service-stack" aria-label="Order summary">
          <section class="service-card service-card-pad">
            <h2>Order summary</h2>
            <dl class="service-summary">
              <div>
                <dt>Supermarket</dt>
                <dd>{String.capitalize(@order.store)}</dd>
              </div>
              <div>
                <dt>Estimated groceries</dt>
                <dd>KES {money(@order.estimated_total)}</dd>
              </div>
              <div :if={@order.actual_total}>
                <dt>Counter total</dt>
                <dd>KES {money(@order.actual_total)}</dd>
              </div>
            </dl>
            <p :if={@order.status == "at_counter"}>
              Your rider is at the counter. Please arrange payment with the delivery team.
            </p>
            <button
              :if={@order.status == "at_counter" and not @order.counter_approved}
              id="counter-approval"
              phx-click="approve-counter"
              phx-value-amount={to_string(@order.actual_total)}
              class="service-button service-primary"
            >
              Approve counter total of KES {@order.actual_total}
            </button>
            <p :if={@order.counter_approved} class="service-callout">
              Counter total approved. Payment arrangement remains separate.
            </p>
            <p class="service-muted">
              Payment arrangement and delivery fee are pending confirmation. This page does not collect payment.
            </p>
          </section>
          <section class="service-card service-card-pad">
            <h2>Delivery details</h2>
            <p class="service-eyebrow">DELIVER TO</p>
            <p>{@order.address}</p>
            <p :if={@order.instructions} class="service-muted">{@order.instructions}</p>
            <p :if={@order.rider}>Rider: {@order.rider}</p>
            <p :if={@order.status == "awaiting_rider" and @order.branch_id} class="service-callout">
              Searching for an available rider within 5 km of your supermarket. We keep checking as riders go online.
            </p>
            <p
              :if={@order.status == "awaiting_rider" and is_nil(@order.branch_id)}
              id="pickup-pending"
              class="service-callout"
            >
              Your order is saved. Rider search is waiting for the supermarket pickup location to be confirmed.
            </p>
          </section>
          <section class="service-card service-card-pad">
            <h2>Order actions</h2>
            <a
              :if={@order.customer_id}
              href={"/account/orders/#{@order.id}/reorder"}
              class="service-button"
            >
              Reorder original basket
            </a><a href="/" class="service-text-link">Compare another basket →</a><button
              :if={@order.status in ["awaiting_rider", "assigned"]}
              phx-click="cancel"
              data-confirm="Cancel this order?"
              class="service-button service-danger"
            >Cancel order</button>
          </section>
        </aside>
      </div>
    </section>
    """
  end

  def money(value), do: value |> Decimal.round(2) |> Decimal.to_string(:normal)

  def line_total(%{"expected_price" => price, "packs" => packs})
      when is_binary(price) and is_integer(packs),
      do: price |> Decimal.new() |> Decimal.mult(packs) |> money()

  def line_total(_), do: "pending"

  def status_label(status), do: status |> String.replace("_", " ") |> String.capitalize()
end
