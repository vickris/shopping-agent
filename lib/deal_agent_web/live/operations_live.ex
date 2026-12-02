defmodule DealAgentWeb.OperationsLive do
  use DealAgentWeb, :live_view
  alias DealAgent.{Orders, Dispatch}

  def mount(_, session, socket) do
    auth = Map.take(session, ["operations_account_id", "customer_token", "operations_authorized"])

    if authorized?(auth) do
      if connected?(socket), do: Process.send_after(self(), :refresh, 5000)

      socket =
        socket
        |> assign(:operations_auth, auth)
        |> assign(:assignment_order, nil)
        |> Phoenix.LiveView.attach_hook(:operations_role, :handle_event, fn _, _, socket ->
          if authorized?(socket.assigns.operations_auth),
            do: {:cont, socket},
            else: {:halt, redirect(socket, to: "/sign-in")}
        end)

      {:ok, load(socket)}
    else
      {:ok, redirect(socket, to: "/")}
    end
  end

  defp authorized?(%{"operations_authorized" => true} = session) do
    case session["operations_account_id"] do
      nil ->
        not DealAgent.Accounts.Roles.admin_exists?()

      id ->
        current = DealAgent.Accounts.customer_for_session(session["customer_token"])

        not is_nil(current) and current.id == id and
          DealAgent.Accounts.Roles.fresh_admin?(current)
    end
  end

  defp authorized?(_), do: false

  defp load(socket) do
    orders = Orders.list()
    riders = Dispatch.riders()

    assign(socket,
      orders: orders,
      assignment_order:
        socket.assigns.assignment_order &&
          Enum.find(orders, &(&1.id == socket.assigns.assignment_order.id)),
      riders: riders,
      offer_history: DealAgent.Dispatch.Audit.history(Enum.map(orders, & &1.id)),
      rider_readiness: Map.new(riders, &{&1.id, DealAgent.Dispatch.Matching.readiness(&1)}),
      branches:
        Enum.flat_map(
          ~w(carrefour quickmart naivas foodplus),
          &DealAgent.Dispatch.Matching.branches/1
        ),
      rider_form: to_form(%{}, as: :rider)
    )
  end

  def handle_info(:refresh, socket) do
    Process.send_after(self(), :refresh, 5000)

    if authorized?(socket.assigns.operations_auth),
      do: {:noreply, load(socket)},
      else: {:noreply, redirect(socket, to: "/sign-in")}
  end

  def handle_event("see-rider-assignment", %{"order_id" => id}, socket) do
    {:noreply,
     assign(socket, :assignment_order, Enum.find(socket.assigns.orders, &(&1.id == id)))}
  end

  def handle_event("close-rider-assignment", _, socket),
    do: {:noreply, assign(socket, :assignment_order, nil)}

  def handle_event("create-branch", attrs, socket),
    do: result(DealAgent.Dispatch.Matching.create_branch(attrs), socket)

  def handle_event("dispatch", %{"order_id" => id, "branch_id" => branch}, socket) do
    case DealAgent.Dispatch.Matching.set_branch(id, branch) do
      {:ok, _} -> result(DealAgent.Dispatch.Matching.offer_next(id), socket)
      error -> result(error, socket)
    end
  end

  def handle_event("create-rider", %{"rider" => attrs}, socket) do
    case Dispatch.create_rider(attrs) do
      {:ok, _} ->
        {:noreply, load(socket)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Enter a rider name of up to 120 characters.")}
    end
  end

  def handle_event("assign", %{"order_id" => id, "rider_id" => rider_id}, socket),
    do: result(Dispatch.accept(id, rider_id), socket)

  def handle_event("release", %{"id" => id}, socket),
    do: result(Orders.transition(id, "awaiting_rider"), socket)

  def handle_event("cancel", %{"id" => id}, socket),
    do: result(Orders.transition(id, "cancelled"), socket)

  defp result({:ok, _}, socket), do: {:noreply, load(socket)}

  defp result(_, socket),
    do:
      {:noreply,
       socket
       |> load()
       |> put_flash(
         :error,
         "This action is unavailable. Check the current order and rider status."
       )}

  def render(assigns) do
    ~H"""
    <main class="mx-auto max-w-5xl p-6 space-y-6">
      <h1 class="text-3xl font-bold">Delivery operations</h1>
      <p>
        Orders with a confirmed supermarket pickup location are offered to available riders within 5 km. Waiting orders are checked every five seconds, including when a rider goes online later.
      </p>
      <section id="branch-catalogue" class="rounded border p-4 space-y-2">
        <h2 class="text-xl font-semibold">Supermarket branch catalogue</h2>
        <p>Confirmed supermarket locations are saved automatically as customers select stores.</p>
        <p :if={@branches == []}>No branch coordinates saved yet.</p>
        <p :for={branch <- @branches}>
          {branch.store} · {branch.name} · {branch.latitude}, {branch.longitude} · {if branch.coordinate_source ==
                                                                                         "supermarket",
                                                                                       do:
                                                                                         "Published store location",
                                                                                       else:
                                                                                         "Configured by operations"}
        </p>
      </section>
      <form phx-submit="create-branch" class="rounded border p-4 space-y-3">
        <h2>Add pickup branch</h2>
        <select name="store">
          <option :for={store <- ~w(carrefour quickmart naivas foodplus)}>{store}</option>
        </select>
        <input name="name" placeholder="Branch name" required />
        <input
          name="latitude"
          type="number"
          step="any"
          min="-90"
          max="90"
          placeholder="Latitude"
          required
        />
        <input
          name="longitude"
          type="number"
          step="any"
          min="-180"
          max="180"
          placeholder="Longitude"
          required
        />
        <.button>Add branch</.button>
      </form>
      <section class="rounded border p-4 space-y-3">
        <h2 class="text-xl font-semibold">Your riders</h2>
        <.form for={@rider_form} id="create-rider" phx-submit="create-rider">
          <.input field={@rider_form[:name]} label="Rider name" required maxlength="120" />
          <.button>Add rider</.button>
        </.form>
        <p :for={rider <- @riders}>
          {rider.name} · {if rider.available, do: "Available", else: "Offline"} ·
          <a href={"/rider/#{rider.token}"} class="underline">Private rider board</a>
          <span class="block text-sm" id={"rider-readiness-#{rider.id}"}>
            {DealAgent.Dispatch.Audit.reason(@rider_readiness[rider.id])} Last GPS: {DealAgent.Dispatch.Audit.time(
              rider.location_updated_at
            )}
          </span>
        </p>
        <p>
          Share each private board link only with its rider. The link grants access to assigned customer details.
        </p>
      </section>
      <section
        :for={order <- @orders}
        id={"ops-order-#{order.id}"}
        class="rounded border p-4 space-y-3"
      >
        <form :if={order.status == "awaiting_rider"} phx-submit="dispatch">
          <input type="hidden" name="order_id" value={order.id} />
          <select name="branch_id" required aria-label="Pickup branch">
            <option value="">Choose pickup branch</option>
            <option
              :for={branch <- DealAgent.Dispatch.Matching.branches(order.store)}
              value={branch.id}
            >
              {branch.name}
            </option>
          </select>
          <.button>Find nearby rider</.button>
        </form>
        <p :if={order.status == "awaiting_rider" and is_nil(order.branch_id)} class="text-amber-800">
          Rider search is waiting for this order's supermarket pickup location.
        </p>
        <div class="flex flex-wrap items-center justify-between gap-3">
          <h2 class="font-semibold">
            {order.store} · {DealAgentWeb.OrderLive.status_label(order.status)}
          </h2>
          <button
            type="button"
            phx-click="see-rider-assignment"
            phx-value-order_id={order.id}
            aria-haspopup="dialog"
            aria-controls="rider-assignment-modal"
            class="rounded border px-3 py-2 text-sm"
          >
            See rider assignment
          </button>
        </div>
        <p>{order.customer_name} · {order.phone} · {order.address}</p>
        <p>{order.instructions}</p>
        <ul>
          <li :for={item <- order.items}>
            {item["packs"]} × {item["name"]} · {item["fulfillment"] || "pending"}
          </li>
        </ul>
        <p>Estimate: KES {order.estimated_total} · Counter: {order.actual_total || "pending"}</p>
        <p>Rider: {order.rider || "awaiting assignment"} · Payment arrangement pending</p>

        <p :if={order.status == "at_counter"}>
          Customer total approval: {if order.counter_approved, do: "Approved", else: "Pending"}
        </p>
        <form :if={order.status == "awaiting_rider"} phx-submit="assign">
          <input type="hidden" name="order_id" value={order.id} />
          <select name="rider_id" required aria-label="Assign rider">
            <option value="">Choose available rider</option>
            <option :for={r <- @riders} :if={r.available} value={r.id}>{r.name}</option>
          </select>
          <.button>Assign rider</.button>
        </form>
        <button
          :if={order.status == "assigned"}
          phx-click="release"
          phx-value-id={order.id}
          class="underline"
        >
          Return to dispatch queue
        </button>
        <button
          :if={order.status in ["awaiting_rider", "assigned", "shopping", "at_counter"]}
          phx-click="cancel"
          phx-value-id={order.id}
          data-confirm="Cancel this order?"
          class="underline"
        >
          Cancel order
        </button>
      </section>
      <.modal
        :if={@assignment_order}
        id="rider-assignment-modal"
        show
        on_cancel={JS.push("close-rider-assignment")}
      >
        <h2 id="rider-assignment-modal-title" class="text-xl font-semibold">
          Rider assignment · {@assignment_order.store} · Order {String.slice(
            @assignment_order.id,
            0,
            8
          )}
        </h2>
        <p id="rider-assignment-modal-description" class="mt-2 text-sm">
          Offer recipients, responses and handoffs for this order. Updates every five seconds.
        </p>
        <section id={"dispatch-history-#{@assignment_order.id}"} class="rounded border p-3 space-y-2">
          <h3 class="font-semibold">Dispatch history · latest 20 offers</h3>
          <p class="text-sm">
            Created means the server offered the job. A client acknowledgement means the rider app or board received it; it does not prove a sound played.
          </p>
          <p :if={Map.get(@offer_history, @assignment_order.id, []) == []}>
            No dispatch offers are recorded for this order. For waiting orders, check pickup location and rider eligibility above.
          </p>
          <ol class="space-y-3">
            <li
              :for={entry <- Map.get(@offer_history, @assignment_order.id, [])}
              id={"dispatch-offer-#{entry.offer.id}"}
            >
              <p><strong>{entry.rider_name}</strong> · {entry.offer.status}</p>
              <p>
                Offered: {DealAgent.Dispatch.Audit.time(entry.offer.created_at)} · Deadline: {DealAgent.Dispatch.Audit.time(
                  entry.offer.expires_at
                )}
              </p>
              <p :if={entry.offer.pickup_name}>
                Pickup: {entry.offer.pickup_name} · Distance at offer: {entry.offer.distance_km} km
              </p>
              <p :if={entry.offer.seen_at}>
                Acknowledged by {entry.offer.acknowledged_via}: {DealAgent.Dispatch.Audit.time(
                  entry.offer.seen_at
                )}
              </p>
              <p :if={!entry.offer.seen_at}>
                No client acknowledgement recorded (older apps do not send acknowledgements).
              </p>
              <p :if={entry.offer.status != "pending"}>
                Outcome: {entry.offer.status} · {DealAgent.Dispatch.Audit.time(entry.offer.closed_at)}
              </p>
              <p :if={entry.next_rider}>Next offer went to: {entry.next_rider}</p>
            </li>
          </ol>
        </section>
        <button
          type="button"
          phx-click={JS.exec("data-cancel", to: "#rider-assignment-modal")}
          class="mt-4 rounded border px-4 py-2"
        >
          Close
        </button>
      </.modal>
      <p :if={@orders == []}>No orders yet.</p>
    </main>
    """
  end
end
