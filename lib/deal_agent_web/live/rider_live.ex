defmodule DealAgentWeb.RiderLive do
  use DealAgentWeb, :live_view
  alias DealAgent.Dispatch
  import DealAgentWeb.FulfillmentUI

  def mount(%{} = params, session, socket) when not is_map_key(params, "token") do
    case DealAgent.Accounts.Roles.rider_for(socket.assigns.current_customer) do
      nil -> {:ok, redirect(socket, to: "/rider/register")}
      rider -> mount(%{"token" => rider.token}, session, socket)
    end
  end

  def mount(%{"token" => token}, _, socket) do
    case Dispatch.by_token(token) do
      nil ->
        {:ok, socket |> put_flash(:error, "Rider link is invalid.") |> redirect(to: "/")}

      rider ->
        current = socket.assigns[:current_customer]

        if rider.customer_id &&
             (is_nil(current) or
                (current.id != rider.customer_id and
                   not DealAgent.Accounts.Roles.has?(current, "admin"))) do
          {:ok, redirect(socket, to: "/sign-in?return_to=/rider/dashboard")}
        else
          socket =
            Phoenix.LiveView.attach_hook(socket, :rider_access, :handle_event, fn _, _, socket ->
              if Dispatch.by_token(token),
                do: {:cont, socket},
                else: {:halt, redirect(socket, to: "/rider/register")}
            end)

          if connected?(socket), do: Process.send_after(self(), :refresh, 5000)

          {:ok,
           socket
           |> assign(:rider, rider)
           |> assign(
             :location_form,
             to_form(%{"latitude" => rider.latitude, "longitude" => rider.longitude},
               as: :location
             )
           )
           |> load()}
        end
    end
  end

  defp load(socket) do
    rider = Dispatch.by_token(socket.assigns.rider.token)

    assign(socket,
      rider: rider,
      jobs: Dispatch.jobs(rider),
      offers: DealAgent.Dispatch.Matching.pending(rider.id)
    )
  end

  def handle_info(:refresh, socket) do
    Process.send_after(self(), :refresh, 5000)

    if Dispatch.by_token(socket.assigns.rider.token),
      do: {:noreply, load(socket)},
      else: {:noreply, redirect(socket, to: "/rider/register")}
  end

  def handle_event("rider-delivery-stop", _, socket) do
    DealAgent.Delivery.Tracking.sharing(socket.assigns.rider, false)
    {:noreply, load(socket)}
  end

  def handle_event("rider-delivery-location", attrs, socket) do
    with true <-
           Enum.any?(
             Dispatch.jobs(socket.assigns.rider),
             &(&1.rider_id == socket.assigns.rider.id and &1.status == "out_for_delivery")
           ),
         {:ok, %{accuracy: accuracy}} when accuracy <= 200 <-
           DealAgent.Delivery.Coordinates.normalize(attrs),
         {:ok, _} <- DealAgent.Delivery.Tracking.sharing(socket.assigns.rider, true),
         {:ok, _} <- DealAgent.Dispatch.Matching.location(socket.assigns.rider, attrs) do
      {:noreply, load(socket)}
    else
      _ ->
        {:noreply,
         put_flash(socket, :error, "Share a precise location while you have an active delivery.")}
    end
  end

  def handle_event("update-location", %{"location" => attrs}, socket) do
    case DealAgent.Dispatch.Matching.location(socket.assigns.rider, attrs) do
      {:ok, _} ->
        {:noreply,
         socket
         |> load()
         |> put_flash(:info, "Location updated. Go available to receive nearby shopping offers.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Enter valid latitude and longitude.")}
    end
  end

  def handle_event("offer-seen", %{"id" => id}, socket) do
    DealAgent.Dispatch.Audit.acknowledge(id, socket.assigns.rider.id, "web")
    {:noreply, socket}
  end

  def handle_event("offer", %{"offer_id" => id, "action" => action}, socket),
    do: result(DealAgent.Dispatch.Matching.respond(id, socket.assigns.rider.id, action), socket)

  def handle_event("availability", _, socket) do
    Dispatch.availability(socket.assigns.rider, not socket.assigns.rider.available)
    {:noreply, load(socket)}
  end

  def handle_event("accept", %{"id" => id}, socket),
    do: result(Dispatch.accept(id, socket.assigns.rider.id), socket)

  def handle_event("advance", %{"order_id" => id, "status" => status} = attrs, socket),
    do: result(Dispatch.advance(id, socket.assigns.rider.id, status, attrs), socket)

  def handle_event(
        "item",
        %{"order_id" => id, "index" => index, "action" => action} = attrs,
        socket
      ),
      do:
        result(
          DealAgent.Fulfillment.update_item(id, socket.assigns.rider.id, index, action, attrs),
          socket
        )

  defp result({:ok, _}, socket), do: {:noreply, load(socket)}

  defp result({:error, reason}, socket) do
    message =
      case reason do
        :items_incomplete ->
          "Before requesting the counter total, mark each item collected or get customer approval to remove it. At least one item must be collected."

        :approval_pending ->
          "Wait for the customer to approve the item change before marking it collected."

        :counter_approval_pending ->
          "Wait for the customer to approve the counter total before starting delivery."

        %Ecto.Changeset{} ->
          "Enter a valid counter total between KES 0 and KES 9,999,999,999.99."

        _ ->
          "Action could not be completed. Refresh the order and check its current status and your availability."
      end

    {:noreply, socket |> load() |> put_flash(:error, message)}
  end

  def render(assigns) do
    ~H"""
    <section class="service-page" aria-labelledby="rider-title">
      <div class="service-heading">
        <div>
          <p class="service-eyebrow">RIDER WORKSPACE</p>
          <h1 id="rider-title">{@rider.name}’s rider board</h1>
          <p>Manage your pickups, shopping lists, and deliveries.</p>
        </div>
        <button
          id="rider-availability"
          phx-click="availability"
          class="service-button service-primary"
        >
          {if @rider.available, do: "Go offline", else: "Go available"}
        </button>
      </div>
      <div class="service-workday">
        <span class="service-status">
          {if @rider.available, do: "Available for requests", else: "Offline"}
        </span><span>{Enum.count(@jobs, &(&1.rider_id == @rider.id and &1.status not in ["delivered", "cancelled"]))} active jobs</span><span>New offers within 5 km of pickup</span>
      </div>
      <section
        :for={offer <- @offers}
        id={"shopping-offer-#{offer.id}"}
        phx-mounted={JS.push("offer-seen", value: %{id: offer.id})}
        role="alert"
        aria-live="assertive"
        class="service-card service-offer service-card-pad"
      >
        <h2>New shopping offer</h2>
        <p>
          Pickup: {DealAgent.Dispatch.Matching.pickup(offer).store} · {DealAgent.Dispatch.Matching.pickup(
            offer
          ).name}
        </p>
        <p>
          New shopping request within 5 km. {max(
            0,
            DateTime.diff(offer.expires_at, DealAgent.Dispatch.Matching.now())
          )} seconds remaining to respond. Customer details appear after acceptance.
        </p>
        <button
          class="service-button"
          phx-click="offer"
          phx-value-offer_id={offer.id}
          phx-value-action="accept"
        >
          Accept shopping offer
        </button>
        <button
          class="service-button"
          phx-click="offer"
          phx-value-offer_id={offer.id}
          phx-value-action="decline"
        >
          Decline
        </button>
      </section>
      <details class="service-card service-card-pad rider-location-settings" id="rider-location">
        <summary>Dispatch location settings</summary>
        <h2 class="font-semibold">Your dispatch location</h2>
        <p>
          For local testing, enter a position near the pickup branch. This form does not track your phone automatically.
        </p>
        <p :if={@rider.location_updated_at}>
          Last update: {@rider.location_updated_at}. Positions older than two minutes are excluded from new offers; update again while testing.
        </p>
        <p :if={is_nil(@rider.location_updated_at)}>
          No location saved. You cannot receive nearby offers yet.
        </p>
        <.form
          for={@location_form}
          id="rider-location-form"
          phx-submit="update-location"
          class="space-y-3"
        >
          <.input
            field={@location_form[:latitude]}
            type="number"
            label="Latitude"
            min="-90"
            max="90"
            step="any"
            required
          />
          <.input
            field={@location_form[:longitude]}
            type="number"
            label="Longitude"
            min="-180"
            max="180"
            step="any"
            required
          />
          <.button>Update dispatch location</.button>
        </.form>
        <p>
          Matching uses a 5 km straight-line radius around the pickup branch. Being nearby does not guarantee an offer: the nearest eligible rider is offered first.
        </p>
      </details>
      <div :if={@jobs == []} class="service-empty">
        <.icon name="hero-shopping-bag" class="h-10 w-10" />
        <h2>No jobs available.</h2>
        <p>Go available near a pickup branch. New shopping requests will appear here.</p>
      </div>
      <article
        :for={order <- @jobs}
        id={"rider-order-#{order.id}"}
        class="service-card service-card-pad rider-job"
      >
        <div class="service-section-heading">
          <h2>{String.capitalize(order.store)} · Order {String.slice(order.id, 0, 8)}</h2>
          <.status_badge status={order.status} />
        </div>
        <.order_progress status={order.status} />
        <p>Groceries estimate: KES {order.estimated_total}</p>
        <button
          :if={order.status == "awaiting_rider"}
          phx-click="accept"
          phx-value-id={order.id}
          class="service-button service-primary"
        >
          Accept order
        </button>
        <div :if={order.rider_id == @rider.id} class="space-y-4">
          <p>{order.customer_name} · {order.phone}</p>
          <p>Deliver to: {order.address}</p>
          <p>{order.instructions}</p>
          <div id={"rider-basket-totals-#{order.id}"} class="service-callout" aria-live="polite">
            <p>
              Current basket subtotal: KES {DealAgentWeb.OrderLive.money(
                DealAgent.Fulfillment.subtotal(order.items)
              )}
            </p>
            <p>
              Collected subtotal: KES {DealAgentWeb.OrderLive.money(
                DealAgent.Fulfillment.collected_subtotal(order.items)
              )}
            </p>
            <p>Approved removals are excluded. Replacement prices apply after customer approval.</p>
          </div>
          <div :for={{item, index} <- Enum.with_index(order.items)} class="service-item-row">
            <p>
              {item["packs"]} × {item["name"]} · KES {item["expected_price"]} per pack · {item[
                "fulfillment"
              ] || "pending"}
            </p>
            <p>
              Line subtotal: KES {DealAgentWeb.OrderLive.money(
                DealAgent.Fulfillment.line_subtotal(item)
              )}
            </p>
            <div :if={order.status == "shopping"}>
              <button
                phx-click="item"
                phx-value-order_id={order.id}
                phx-value-index={index}
                phx-value-action="collect"
                disabled={not is_nil(item["proposal"]) or item["fulfillment"] == "omitted"}
                class="service-button"
              >
                Mark collected
              </button>
              <button
                phx-click="item"
                phx-value-order_id={order.id}
                phx-value-index={index}
                phx-value-action="unavailable"
                class="service-button"
              >
                Unavailable · ask to remove
              </button>
              <form phx-submit="item" class="my-3 space-y-2">
                <input type="hidden" name="order_id" value={order.id} /><input
                  type="hidden"
                  name="index"
                  value={index}
                /><input type="hidden" name="action" value="replace" />
                <label>
                  Replacement or updated item name<input
                    name="name"
                    required
                    maxlength="200"
                    class="service-input"
                  />
                </label>
                <label>
                  Proposed price per pack (KES)<input
                    name="price"
                    type="number"
                    min="0"
                    max="99999999.99"
                    step="0.01"
                    required
                    class="service-input"
                  />
                </label>
                <.button>Request customer approval</.button>
              </form>
              <p :if={item["proposal"]}>
                Awaiting customer decision. Do not collect a replacement before approval.
              </p>
            </div>
          </div>
          <button
            :if={order.status == "assigned"}
            phx-click="advance"
            phx-value-order_id={order.id}
            phx-value-status="shopping"
            class="service-button"
          >
            Start shopping
          </button>
          <form :if={order.status == "shopping"} phx-submit="advance" class="space-y-3">
            <input type="hidden" name="order_id" value={order.id} /><input
              type="hidden"
              name="status"
              value="at_counter"
            />
            <p :if={not DealAgent.Fulfillment.complete?(order.items)} role="status">
              Before going to the counter, mark every purchased item collected. Unavailable items need customer approval for removal. At least one item must be collected.
            </p>
            <label for={"counter-total-#{order.id}"}>
              Counter total (KES)
            </label>
            <input
              id={"counter-total-#{order.id}"}
              type="number"
              name="basket_total"
              value={DealAgentWeb.OrderLive.money(DealAgent.Fulfillment.subtotal(order.items))}
              readonly
              step="0.01"
              aria-describedby={"counter-total-help-#{order.id}"}
              class="block rounded border bg-gray-50 p-2"
            />
            <p id={"counter-total-help-#{order.id}"}>
              Filled automatically from your basket. Approved item changes update this amount.
            </p>
            <.button disabled={not DealAgent.Fulfillment.complete?(order.items)}>
              At counter · request payment arrangement
            </.button>
          </form>
          <div :if={order.status == "at_counter"}>
            <p>
              Payment arrangement needed. Contact operations before purchasing. Counter total: KES {order.actual_total}.
              Customer total approval: {if order.counter_approved,
                do: "Approved",
                else: "Awaiting customer"}.
            </p>
            <button
              phx-click="advance"
              phx-value-order_id={order.id}
              phx-value-status="out_for_delivery"
              data-confirm="Have the purchase and payment arrangement been confirmed with operations?"
              class="service-button"
            >
              Purchase confirmed · start delivery
            </button>
          </div>
          <div
            :if={order.status == "out_for_delivery"}
            id={"rider-delivery-tracking-#{order.id}"}
            phx-hook="RiderDeliveryTracking"
            phx-update="ignore"
            class="space-y-3"
          >
            <p>
              Share your location with our service so this customer can see delivery distance and an approximate arrival countdown. Keep this page open.
            </p>
            <button type="button" class="service-button service-primary">
              Share live delivery location
            </button>
            <p data-tracking-status role="status">Location sharing is off.</p>
          </div>
          <button
            :if={order.status == "out_for_delivery"}
            phx-click="advance"
            phx-value-order_id={order.id}
            phx-value-status="delivered"
            data-confirm="Has the customer received this order?"
            class="service-button"
          >
            Confirm delivered
          </button>
        </div>
      </article>
    </section>
    """
  end
end
