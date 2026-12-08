defmodule DealAgentWeb.ShopperLive do
  use DealAgentWeb, :live_view

  alias DealAgent.Checkout.{CartPlan, CartJobs}
  alias DealAgent.Delivery.Sessions, as: DeliverySessions
  alias DealAgent.Agents.ShoppingAgent
  alias DealAgent.Chat.Message
  alias DealAgent.Shopping.IntentHandler
  alias DealAgent.Shopping.Selection
  alias DealAgent.Shopping.SuggestedBasket
  alias DealAgent.Shopping.Item
  alias DealAgent.Shopping.ShoppingList
  alias DealAgent.Supermarkets.{Carrefour, Quickmart, Naivas, Foodplus}

  @stores [
    %{
      id: "carrefour",
      label: "Carrefour",
      adapter: Carrefour,
      results_key: :carrefour_results,
      selections_key: :carrefour_selections,
      options_key: :carrefour_search_options
    },
    %{
      id: "quickmart",
      label: "Quickmart",
      adapter: Quickmart,
      results_key: :quickmart_results,
      selections_key: :quickmart_selections,
      options_key: :quickmart_search_options
    },
    %{
      id: "naivas",
      label: "Naivas",
      adapter: Naivas,
      results_key: :naivas_results,
      selections_key: :naivas_selections,
      options_key: :naivas_search_options
    },
    %{
      id: "foodplus",
      label: "Foodplus",
      adapter: Foodplus,
      results_key: :foodplus_results,
      selections_key: :foodplus_selections,
      options_key: :foodplus_search_options
    }
  ]

  @impl true
  def mount(params, _session, socket) do
    DealAgent.Delivery.Coordinates.protect_logs()

    {:ok,
     socket
     |> assign(
       :local_browser_enabled,
       Application.get_env(:deal_agent, :local_browser_enabled, true)
     )
     |> assign(
       :remote_checkout_enabled,
       Application.get_env(:deal_agent, :remote_checkout_enabled, false)
     )
     |> assign(
       :browser_checkout_enabled,
       Application.get_env(:deal_agent, :browser_checkout_enabled, false) and
         not Application.get_env(:deal_agent, :remote_checkout_enabled, false)
     )
     |> assign(
       :local_helper_enabled,
       Application.get_env(:deal_agent, :local_helper_enabled, false) and
         not Application.get_env(:deal_agent, :remote_checkout_enabled, false)
     )
     |> assign(:store_settings_open, false)
     |> assign(
       :saved_naivas_stores,
       DealAgent.Accounts.StorePreferences.naivas(socket.assigns.current_customer)
     )
     |> assign(:naivas_address_choices, %{})
     |> assign(:pending_address_store, nil)
     |> assign(:remote_store, nil)
     |> assign(:shopping_list, ShoppingList.new())
     |> assign(:cart_jobs, %{})
     |> assign(:reorder_source, nil)
     |> assign(:order_plan, nil)
     |> assign(:order_request_key, Ecto.UUID.generate())
     |> assign(:order_form, to_form(%{}, as: :order))
     |> assign(:candidate_filters, %{})
     |> assign(:review_store, "all")
     |> assign(:basket_customizations, MapSet.new())
     |> assign(:store_queries, %{})
     |> assign(:search_requests, %{})
     |> assign(:search_pending, MapSet.new())
     |> assign(:search_notices, %{})
     |> assign(:search_background, %{})
     |> assign(:delivery_sessions, %{})
     |> assign(:location_message, nil)
     |> assign(:selected_location, nil)
     |> assign(:location_autocomplete, DealAgent.Delivery.Geocoder.autocomplete_enabled?())
     |> assign(
       :location_tile_url,
       Application.get_env(
         :deal_agent,
         :location_tile_url,
         "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
       )
     )
     |> assign(:units, Item.units())
     |> assign(:messages, [])
     |> assign(:manual_entry_enabled, false)
     |> assign(:agent_status, :idle)
     |> assign(:foodplus_selections, %{})
     |> assign(:foodplus_results, %{})
     |> assign(:naivas_selections, %{})
     |> assign(:naivas_results, %{})
     |> assign(:quickmart_selections, %{})
     |> assign(:quickmart_results, %{})
     |> assign(:stores, @stores)
     |> assign(:carrefour_selections, %{})
     |> assign(:carrefour_results, %{})
     |> assign_item_form()
     |> assign_chat_form()
     |> resume_draft(params)
     |> load_reorder(params)}
  end

  defp load_reorder(socket, %{"reorder_id" => id}) do
    customer = socket.assigns.current_customer
    order = customer && DealAgent.Orders.get_for_customer(customer.id, id)

    if order && order.placed_items != [] do
      store = Enum.find(@stores, &(&1.id == order.store))

      items =
        Enum.map(order.placed_items, fn line ->
          Item.new(line["query"] || line["name"], quantity: line["packs"], unit: :each)
        end)

      socket
      |> assign(
        stores: [store],
        shopping_list: %ShoppingList{items: items},
        reorder_source: order
      )
      |> search_all_items()
    else
      socket
      |> put_flash(:error, "That order cannot be reordered from this account.")
      |> redirect(to: "/account/orders")
    end
  end

  defp load_reorder(socket, _), do: socket

  defp draft_location(%{"label" => label} = point) do
    case DealAgent.Delivery.Coordinates.normalize(point) do
      {:ok, %{} = coordinates} -> %{coordinates: coordinates, label: label}
      _ -> nil
    end
  end

  defp draft_location(_), do: nil

  defp verified_shortlist_branch(store, location) do
    case get_in(location, ["branch_verification", "catalogue_branch_id"]) do
      nil ->
        retailer_id = get_in(location, ["pickup", "retailer_id"]) || location["branch_id"]

        if is_binary(retailer_id) or is_integer(retailer_id),
          do:
            DealAgent.Repo.get_by(DealAgent.Dispatch.Branch,
              retailer_id: to_string(retailer_id),
              store: store
            )

      id ->
        DealAgent.Repo.get_by(DealAgent.Dispatch.Branch, id: id, store: store)
    end
  end

  defp order_location(nil), do: nil

  defp order_location(%{coordinates: point, label: label}),
    do: %{
      "latitude" => point.latitude,
      "longitude" => point.longitude,
      "accuracy" => point.accuracy,
      "label" => label
    }

  defp order_defaults(socket, store) do
    source = socket.assigns.reorder_source
    customer = socket.assigns.current_customer

    %{
      "branch_id" => confirmed_pickup(socket, store),
      "customer_name" => (source && source.customer_name) || (customer && customer.name) || "",
      "phone" => (source && source.phone) || (customer && customer.phone) || "",
      "address" =>
        (socket.assigns.selected_location && socket.assigns.selected_location.label) ||
          (source && source.address) || "",
      "instructions" => (source && source.instructions) || ""
    }
  end

  defp confirmed_pickup_name(socket, store) do
    case socket.assigns.delivery_sessions[store] do
      %{status: status, branch: name, pickup_branch_id: id}
      when status in ["confirmed", "remembered"] and is_binary(name) and is_binary(id) ->
        name

      %{status: "confirmed", branch: name} when is_binary(name) ->
        name

      _ ->
        nil
    end
  end

  defp confirmed_pickup(socket, store) do
    case socket.assigns.delivery_sessions[store] do
      %{status: status, pickup_branch_id: id}
      when status in ["confirmed", "remembered"] and is_binary(id) ->
        id

      %{status: "confirmed", branch: name} ->
        branch = DealAgent.Dispatch.Catalogue.find(store, name)
        branch && branch.id

      _ ->
        nil
    end
  end

  defp draft_request_key(token) do
    {:ok, id} = Phoenix.Token.verify(DealAgentWeb.Endpoint, "order-draft", token, max_age: 1800)
    id
  end

  defp resume_draft(socket, %{"draft" => token}) do
    case DealAgent.Orders.load_draft(token) do
      {:ok, plan} ->
        assign(socket,
          order_plan: plan,
          selected_location: draft_location(plan[:delivery_location]),
          order_request_key: draft_request_key(token),
          order_form:
            to_form(
              %{
                "customer_name" =>
                  (socket.assigns.current_customer && socket.assigns.current_customer.name) || "",
                "phone" =>
                  (socket.assigns.current_customer && socket.assigns.current_customer.phone) || "",
                "address" => get_in(plan, [:delivery_location, "label"]) || ""
              },
              as: :order
            )
        )

      _ ->
        put_flash(socket, :error, "Your saved basket has expired. Please compare products again.")
    end
  end

  defp resume_draft(socket, _), do: socket

  def handle_event("open-store-settings", _, socket),
    do: {:noreply, assign(socket, :store_settings_open, true)}

  def handle_event("close-store-settings", _, socket),
    do: {:noreply, assign(socket, :store_settings_open, false)}

  # Old open tabs must enter the order review instead of starting supermarket checkout.
  def handle_event(event, params, socket) when event in ["shop-now"],
    do: handle_event("review-order", params, socket)

  def handle_event("review-basket", params, socket) do
    case store_for(params) do
      nil ->
        {:noreply, socket}

      store ->
        choices = basket_choices(socket.assigns, store)

        {:noreply,
         socket
         |> assign(store.selections_key, choices)
         |> assign(:review_store, store.id)}
    end
  end

  def handle_event("close-basket", _, socket),
    do: {:noreply, assign(socket, :review_store, nil)}

  def handle_event("review-all-baskets", _, socket),
    do: {:noreply, assign(socket, :review_store, "all")}

  def handle_event("review-order", params, socket) do
    with store when not is_nil(store) <- store_for(params),
         {:ok, plan} <-
           CartPlan.build(
             socket.assigns.shopping_list.items,
             socket.assigns[store.selections_key],
             String.to_existing_atom(store.id)
           ) do
      if plan.store == "carrefour" and DealAgent.Dispatch.Matching.branches("carrefour") == [],
        do: DealAgent.Dispatch.CarrefourLocations.ensure_catalogue()

      {:noreply,
       assign(socket,
         order_plan:
           plan
           |> Map.put(:pickup_branch_id, confirmed_pickup(socket, plan.store))
           |> Map.put(:pickup_branch_name, confirmed_pickup_name(socket, plan.store))
           |> Map.put(:delivery_location, order_location(socket.assigns.selected_location)),
         order_request_key: Ecto.UUID.generate(),
         order_form: to_form(order_defaults(socket, plan.store), as: :order)
       )}
    else
      _ ->
        {:noreply,
         put_flash(socket, :error, "Select at least one valid product in this supermarket first.")}
    end
  end

  def handle_event("close-order", _, socket), do: {:noreply, assign(socket, :order_plan, nil)}

  def handle_event("sign-in-to-order", _, socket) do
    if socket.assigns.order_plan do
      draft = DealAgent.Orders.save_draft(socket.assigns.order_plan)

      {:noreply,
       redirect(socket,
         to: "/sign-in?" <> URI.encode_query(%{return_to: "/resume-order/#{draft}"})
       )}
    else
      {:noreply, put_flash(socket, :error, "Review your basket first.")}
    end
  end

  def handle_event("place-order", %{"order" => attrs}, socket) do
    if socket.assigns.order_plan && socket.assigns.current_customer do
      attrs = Map.put(attrs, "request_key", socket.assigns.order_request_key)

      case DealAgent.Orders.place_for(
             socket.assigns.current_customer,
             socket.assigns.order_plan,
             attrs
           ) do
        {:ok, order} ->
          {:noreply, redirect(socket, to: "/account/orders/#{order.id}")}

        {:error, changeset} ->
          {:noreply,
           assign(socket, :order_form, to_form(%{changeset | action: :insert}, as: :order))}
      end
    else
      {:noreply,
       put_flash(socket, :error, "Sign in and review your basket before placing an order.")}
    end
  end

  def handle_event("search-location", %{"location_query" => query}, socket)
      when is_binary(query) do
    if String.length(String.trim(query)) in 3..200 do
      {:noreply,
       socket
       |> cancel_async(:location_search)
       |> start_async(:location_search, fn -> DealAgent.Delivery.Geocoder.search(query) end)}
    else
      {:noreply,
       push_event(socket, "location-picker:results", %{
         error: "Enter at least three characters to search for a place."
       })}
    end
  end

  def handle_event("suggest-location", %{"location_query" => query, "request_id" => id}, socket)
      when is_binary(query) and is_integer(id) do
    now = System.monotonic_time(:millisecond)
    previous = Map.get(socket.assigns, :last_location_suggestion, now - 400)

    if String.length(String.trim(query)) in 3..200 and now - previous >= 300 do
      {:noreply,
       socket
       |> assign(:last_location_suggestion, now)
       |> cancel_async(:location_suggestions)
       |> start_async(:location_suggestions, fn ->
         {id, DealAgent.Delivery.Geocoder.suggest(query)}
       end)}
    else
      {:noreply, push_event(socket, "location-picker:suggestions", %{request_id: id, places: []})}
    end
  end

  def handle_event("open-location-settings", _, socket) do
    {:noreply,
     push_event(socket, "location-picker:state", %{location: remembered_location(socket)})}
  end

  def handle_event("restore-location", params, socket) do
    if socket.assigns.selected_location do
      current = socket.assigns.selected_location

      same_pin =
        case DealAgent.Delivery.Coordinates.normalize(params["coordinates"]) do
          {:ok, %{} = point} ->
            point.latitude == current.coordinates.latitude and
              point.longitude == current.coordinates.longitude

          _ ->
            false
        end

      if same_pin and map_size(socket.assigns.delivery_sessions) == 0 do
        restore_browser_stores(Map.put(params, "location_label", current.label), socket)
      else
        {:reply, %{accepted: true, changed: false, location: remembered_location(socket)}, socket}
      end
    else
      restore_browser_stores(params, socket)
    end
  end

  def handle_event(
        "confirm-location",
        %{"coordinates" => point, "location_label" => label},
        socket
      ) do
    with {:ok, %{} = normalized} <- DealAgent.Delivery.Coordinates.normalize(point),
         true <- is_binary(label) and String.trim(label) != "" and String.length(label) <= 200,
         false <- Enum.any?(socket.assigns.cart_jobs, fn {_, job} -> job.status != "closed" end) do
      selected = %{coordinates: normalized, label: String.trim(label)}
      current = socket.assigns.selected_location

      if current && current.coordinates.latitude == normalized.latitude &&
           current.coordinates.longitude == normalized.longitude do
        {:reply, %{accepted: true, changed: false}, assign(socket, :selected_location, selected)}
      else
        {:noreply, updated} =
          handle_event("location-detected", Map.put(point, "source", "map_picker"), socket)

        {:reply, %{accepted: true, changed: true},
         updated |> assign(:selected_location, selected) |> assign(:order_plan, nil)}
      end
    else
      _ ->
        {:reply,
         %{
           accepted: false,
           message:
             "Choose a valid location and close active store carts before changing your location."
         }, socket}
    end
  end

  def handle_event("confirm-location", _, socket),
    do: {:reply, %{accepted: false, message: "Choose a location on the map first."}, socket}

  def handle_event("location-error", %{"reason" => reason}, socket) do
    message =
      case reason do
        "denied" ->
          "Location permission was denied. You can still compare general catalogue prices; delivery to your area is unconfirmed."

        "timeout" ->
          "Finding your location took too long. You can still compare catalogue prices while delivery is unconfirmed."

        "unsupported" ->
          "Location access needs HTTPS or localhost and a supported browser. General catalogue comparison is still available."

        _ ->
          "Your location is unavailable. You can still compare catalogue prices; delivery is unconfirmed."
      end

    {:noreply, assign(socket, :location_message, message)}
  end

  def handle_event("location-detected", point, socket) do
    if socket.assigns.selected_location && not match?(%{"source" => "map_picker"}, point) do
      {:noreply, socket}
    else
      with {:ok, %{} = _coordinates} <- DealAgent.Delivery.Coordinates.normalize(point),
           false <- Enum.any?(socket.assigns.cart_jobs, fn {_, job} -> job.status != "closed" end) do
        manual =
          if point["source"] == "map_picker",
            do: %{},
            else:
              Map.filter(socket.assigns.delivery_sessions, fn {_, p} ->
                Map.get(p, :source) == :manual_store
              end)

        auto_stores = Enum.reject(@stores, &Map.has_key?(manual, &1.id))

        for {key, profile} <- socket.assigns.delivery_sessions,
            not Map.has_key?(manual, key),
            do: DeliverySessions.command(self(), profile.id, "close")

        socket = Enum.reduce(auto_stores, socket, &invalidate_store(&2, &1))
        socket = assign(socket, :delivery_sessions, %{})

        profiles =
          Map.new(auto_stores, fn store ->
            profile =
              case DeliverySessions.start(self(), store.id, "Near you", point) do
                {:ok, id} ->
                  %{
                    id: id,
                    status: "opening",
                    area: "Near you",
                    label: nil,
                    source: :browser_location,
                    message: "Finding the store serving your selected location…"
                  }

                _ ->
                  nil
              end

            {store.id, profile}
          end)
          |> Map.reject(fn {_, value} -> is_nil(value) end)
          |> Map.merge(manual)

        {:noreply,
         socket
         |> assign(:delivery_sessions, profiles)
         |> assign(
           :location_message,
           if(map_size(profiles) == length(@stores),
             do: "Location selected. Finding nearby service areas for each supermarket…",
             else: "Some store browsers could not start. Refresh your location to retry."
           )
         )}
      else
        true ->
          {:noreply,
           assign(
             socket,
             :location_message,
             "Close your active cart windows before changing the shopping location."
           )}

        _ ->
          {:noreply,
           assign(
             socket,
             :location_message,
             "The browser returned an invalid location. Try again or enter an area below."
           )}
      end
    end
  end

  def handle_event(
        "shop-now",
        %{"store" => "carrefour"} = params,
        %{assigns: %{local_helper_enabled: true}} = socket
      ),
      do: export_browser_basket(params, socket)

  def handle_event(event, _params, %{assigns: %{local_browser_enabled: false}} = socket)
      when event == "setup-delivery" or
             (event == "shop-now" and not socket.assigns.remote_checkout_enabled and
                not socket.assigns.browser_checkout_enabled) do
    online_preview_unavailable(socket)
  end

  def handle_event(
        event,
        %{"action" => action},
        %{assigns: %{local_browser_enabled: false}} = socket
      )
      when action in ["open", "confirm", "resume"] and
             ((event == "delivery-window" and not socket.assigns.remote_checkout_enabled) or
                (event == "cart-window" and not socket.assigns.remote_checkout_enabled)) do
    online_preview_unavailable(socket)
  end

  def handle_event("setup-delivery", %{"store" => store_id, "area" => area} = params, socket) do
    with store when not is_nil(store) <- store_for(params),
         true <- is_binary(area) and String.trim(area) != "" and String.length(area) <= 200,
         false <- not is_nil(socket.assigns.delivery_sessions[store_id]),
         {:ok, id} <- DeliverySessions.start(self(), store_id, area) do
      socket = invalidate_store(socket, store)

      profile = %{
        id: id,
        status: "opening",
        area: String.trim(area),
        label: nil,
        message: "Opening the store’s delivery selector…"
      }

      {:noreply,
       assign(
         socket,
         :delivery_sessions,
         Map.put(socket.assigns.delivery_sessions, store_id, profile)
       )}
    else
      _ ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Close the existing store session, then enter a delivery area of 1–200 characters."
         )}
    end
  end

  def handle_event("saved-naivas-store", %{"branch" => branch}, socket) do
    if branch in DealAgent.Accounts.StorePreferences.naivas(socket.assigns.current_customer),
      do: open_naivas_store(socket, branch),
      else: {:noreply, put_flash(socket, :error, "Choose a Naivas store saved on your account.")}
  end

  def handle_event("naivas-store", _, socket), do: open_naivas_store(socket, nil)

  def handle_event("naivas-address", _, %{assigns: %{remote_checkout_enabled: true}} = socket) do
    case socket.assigns.delivery_sessions["naivas"] do
      %{id: id, status: status} when status != "opening" ->
        {:noreply, open_address_view(socket, "naivas", id)}

      %{status: "opening"} ->
        {:noreply, assign(socket, :pending_address_store, "naivas")}

      nil ->
        case DeliverySessions.start(self(), "naivas", "Naivas delivery address") do
          {:ok, id} ->
            profile = %{
              id: id,
              status: "opening",
              area: "Naivas delivery address",
              label: nil,
              message: "Opening your Naivas delivery address form…"
            }

            {:noreply,
             socket
             |> assign(
               :delivery_sessions,
               Map.put(socket.assigns.delivery_sessions, "naivas", profile)
             )
             |> assign(:pending_address_store, "naivas")}

          _ ->
            {:noreply,
             put_flash(socket, :error, "Naivas address setup is unavailable. Try again shortly.")}
        end
    end
  end

  def handle_event("naivas-address", _, socket),
    do: {:noreply, put_flash(socket, :error, "Naivas address setup is unavailable right now.")}

  def handle_event(
        "delivery-window",
        %{"store" => store_id, "action" => "open"},
        %{assigns: %{remote_checkout_enabled: true}} = socket
      ) do
    with %{id: id} <- socket.assigns.delivery_sessions[store_id],
         {:ok, _} <- DeliverySessions.remote(self(), id, %{"type" => "frame"}) do
      {:noreply, assign(socket, :remote_store, store_id)}
    else
      _ ->
        {:noreply,
         put_flash(socket, :error, "The store session is busy or unavailable. Try again shortly.")}
    end
  end

  def handle_event("delivery-window", %{"store" => store_id, "action" => action}, socket)
      when action in ["open", "close", "confirm", "locate"] do
    case socket.assigns.delivery_sessions[store_id] do
      %{id: id} ->
        case DeliverySessions.command(self(), id, action) do
          :ok when action in ["confirm", "locate"] ->
            profile = socket.assigns.delivery_sessions[store_id]

            updated = %{
              profile
              | status: if(action == "locate", do: "opening", else: "confirming"),
                message:
                  if(action == "locate",
                    do: "Selecting the nearby store automatically…",
                    else: "Checking the store’s saved delivery location…"
                  )
            }

            socket =
              assign(
                socket,
                :delivery_sessions,
                Map.put(socket.assigns.delivery_sessions, store_id, updated)
              )

            socket =
              if action == "locate" do
                store = store_for(%{"store" => store_id})

                socket
                |> assign(
                  store.results_key,
                  Map.new(socket.assigns.shopping_list.items, &{&1.id, :loading})
                )
                |> location_progress()
              else
                socket
              end

            {:noreply, socket}

          :ok ->
            {:noreply, socket}

          _ ->
            {:noreply, put_flash(socket, :error, "This store session is busy or closed.")}
        end

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("verify-store-location", %{"store" => store_id}, socket) do
    with store when not is_nil(store) <- store_for(%{"store" => store_id}),
         %{coordinates: point} <- socket.assigns.selected_location,
         false <- Enum.any?(socket.assigns.cart_jobs, fn {_, job} -> job.status != "closed" end),
         {:ok, id} <-
           DeliverySessions.start(self(), store_id, "Near you", %{
             "latitude" => point.latitude,
             "longitude" => point.longitude,
             "accuracy" => point.accuracy
           }) do
      profile = %{
        id: id,
        status: "opening",
        area: "Near you",
        label: nil,
        source: :browser_location,
        message: "Checking the store serving your selected pin…"
      }

      {:noreply,
       assign(
         socket,
         :delivery_sessions,
         Map.put(socket.assigns.delivery_sessions, store.id, profile)
       )}
    else
      _ ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "This store cannot be verified right now. Close active store sessions and try again."
         )}
    end
  end

  def handle_event("shop-now", %{"store" => "foodplus"}, socket) do
    {:noreply,
     put_flash(
       socket,
       :error,
       "Foodplus checkout is unavailable. Its website currently reports maintenance; you can still compare prices and select products."
     )}
  end

  def handle_event("shop-now", params, %{assigns: %{browser_checkout_enabled: true}} = socket),
    do: export_browser_basket(params, socket)

  def handle_event(
        "shop-now",
        %{"store" => "naivas"} = params,
        %{assigns: %{remote_checkout_enabled: true}} = socket
      ) do
    if get_in(socket.assigns.delivery_sessions, ["naivas", :status]) == "confirmed",
      do: prepare_server_cart(params, socket),
      else: handle_event("naivas-address", %{}, socket)
  end

  @impl true
  def handle_event("shop-now", params, socket), do: prepare_server_cart(params, socket)

  def handle_event("cart-window", %{"action" => action} = params, socket)
      when action in ["open", "close", "resume"] do
    store_id = Map.get(params, "store", "carrefour")

    case socket.assigns.cart_jobs[store_id] do
      %{id: id} when action == "open" and socket.assigns.remote_checkout_enabled ->
        case DeliverySessions.remote(self(), id, %{"type" => "frame"}) do
          {:ok, _frame} ->
            {:noreply, assign(socket, :remote_store, store_id)}

          _ ->
            {:noreply,
             put_flash(
               socket,
               :error,
               "Private checkout is unavailable. The store session may have expired."
             )}
        end

      %{id: id} ->
        socket = assign(socket, :remote_store, nil)

        case cart_command(socket, store_id, id, action) do
          :ok ->
            socket =
              if action == "resume",
                do:
                  assign(
                    socket,
                    :cart_jobs,
                    Map.update!(
                      socket.assigns.cart_jobs,
                      store_id,
                      &%{&1 | status: "preparing", message: "Continuing cart preparation."}
                    )
                  ),
                else: socket

            {:noreply, socket}

          _ ->
            {:noreply, put_flash(socket, :error, "This cart window is no longer available.")}
        end

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("remote-close", _, socket),
    do: {:noreply, socket |> assign(:remote_store, nil) |> assign(:pending_address_store, nil)}

  def handle_event("remote-control", %{"remote_input" => input}, socket) do
    store_id = socket.assigns.remote_store
    job = socket.assigns.cart_jobs[store_id]
    profile = socket.assigns.delivery_sessions[store_id]

    result =
      if socket.assigns.remote_checkout_enabled and profile &&
           (is_nil(job) or
              (job.id == profile.id and
                 job.status in ["ready", "needs_attention", "awaiting_input"])) do
        DeliverySessions.remote(self(), profile.id, input)
      else
        {:error, :remote_unavailable}
      end

    case result do
      {:ok, frame} ->
        {:reply, %{remote_frame: frame}, socket}

      _ ->
        {:reply,
         %{
           error:
             "Checkout could not refresh. Close the view and retry; do not repeat payment if already submitted."
         }, socket}
    end
  end

  @impl true
  def handle_event(
        "filter-products",
        %{"store" => store_id, "item_id" => item_id, "query" => query},
        socket
      ) do
    if store_for(%{"store" => store_id}) &&
         Enum.any?(socket.assigns.shopping_list.items, &(&1.id == item_id)) do
      {:noreply,
       assign(
         socket,
         :candidate_filters,
         Map.put(
           socket.assigns.candidate_filters,
           {store_id, item_id},
           String.slice(query, 0, 200)
         )
       )}
    else
      {:noreply, socket}
    end
  end

  def handle_event(
        "search-products",
        %{"store" => _store_id, "item_id" => item_id, "query" => query} = params,
        socket
      )
      when is_binary(query) do
    item = Enum.find(socket.assigns.shopping_list.items, &(&1.id == item_id))
    store = store_for(params)
    query = String.trim(query)

    cond do
      is_nil(item) or is_nil(store) ->
        {:noreply, socket}

      MapSet.member?(socket.assigns.search_pending, {store.id, item_id}) ->
        {:noreply, socket}

      query == "" or String.length(query) > 200 ->
        {:noreply, put_flash(socket, :error, "Enter a supermarket search of 1–200 characters.")}

      true ->
        {:noreply, search_store(socket, item, store, query, true)}
    end
  end

  @impl true
  def handle_event(
        "select-product",
        %{"item-id" => item_id, "product-id" => product_id} = params,
        socket
      ) do
    item = Enum.find(socket.assigns.shopping_list.items, &(&1.id == item_id))

    with store when not is_nil(store) <- store_for(params),
         %Item{} <- item,
         false <- MapSet.member?(socket.assigns.search_pending, {store.id, item_id}),
         {:ok, result} <- Map.get(socket.assigns[store.results_key], item_id),
         product when not is_nil(product) <- Enum.find(result.products, &(&1.id == product_id)),
         false <- Selection.selected?(socket.assigns[store.selections_key][item_id], product_id),
         {:ok, selection} <- Selection.new(item, product) do
      current = Selection.lines(socket.assigns[store.selections_key][item_id])

      current =
        if MapSet.member?(socket.assigns.basket_customizations, {store.id, item_id}),
          do: current,
          else: Enum.reject(current, &Map.get(&1, :suggested, false))

      {:noreply,
       assign(
         customize_basket(socket, store.id, item_id),
         store.selections_key,
         Map.put(
           socket.assigns[store.selections_key],
           item_id,
           Selection.put_lines(
             current ++
               [
                 selection
                 |> Map.put(:search_query, result.query)
                 |> Map.put(
                   :comparison_only,
                   Map.get(result.metadata || %{}, :comparison_only, false)
                 )
                 |> Map.put(
                   :delivery_session_id,
                   get_in(result.metadata || %{}, [:delivery_session_id])
                 )
               ]
           )
         )
       )}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("clear-selection", %{"id" => item_id} = params, socket) do
    case store_for(params) do
      nil ->
        {:noreply, socket}

      store ->
        {:noreply,
         assign(
           customize_basket(socket, store.id, item_id),
           store.selections_key,
           Map.update(socket.assigns[store.selections_key], item_id, nil, fn current ->
             current
             |> Selection.lines()
             |> Enum.reject(&(&1.product.id == params["product-id"]))
             |> Selection.put_lines()
           end)
         )}
    end
  end

  def handle_event("update-packs", %{"item_id" => item_id, "packs" => value} = params, socket) do
    with store when not is_nil(store) <- store_for(params),
         selection when not is_nil(selection) <- socket.assigns[store.selections_key][item_id],
         {packs, ""} when packs > 0 <- Integer.parse(value) do
      {:noreply,
       assign(
         customize_basket(socket, store.id, item_id),
         store.selections_key,
         Map.put(
           socket.assigns[store.selections_key],
           item_id,
           selection
           |> Selection.lines()
           |> Enum.map(fn line ->
             if is_nil(params["product_id"]) or line.product.id == params["product_id"],
               do: Selection.resize(line, packs),
               else: line
           end)
           |> Selection.put_lines()
         )
       )}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("retry-search", %{"id" => item_id} = params, socket) do
    item = Enum.find(socket.assigns.shopping_list.items, &(&1.id == item_id))
    store = store_for(params)

    if item && store && not MapSet.member?(socket.assigns.search_pending, {store.id, item_id}) do
      {:noreply, search_store(socket, item, store, nil, true)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("manual-add-item", %{"store" => id} = params, socket) do
    if Enum.any?(@stores, &(&1.id == id)) do
      case comparison_scope(socket, %{supermarkets: [id], action: :compare}) do
        {:ok, scoped, changed} ->
          {:noreply, updated} = handle_event("add-item", params, scoped)

          {:noreply,
           if(changed and socket.assigns.shopping_list.items != [],
             do: search_all_items(updated),
             else: updated
           )}

        _ ->
          {:noreply, put_flash(socket, :error, "Choose a supermarket and try again.")}
      end
    else
      {:noreply, put_flash(socket, :error, "Choose a supported supermarket.")}
    end
  end

  @impl true
  def handle_event(
        "add-item",
        %{
          "shopping_item" => %{
            "item_name" => name,
            "quantity" => quantity,
            "unit" => unit
          }
        },
        socket
      ) do
    with name when name != "" <- String.trim(name),
         {:ok, quantity} <- parse_quantity(quantity),
         {:ok, unit} <- parse_unit(unit) do
      item =
        Item.new(name,
          quantity: quantity,
          unit: unit
        )

      shopping_list =
        ShoppingList.add_item(
          socket.assigns.shopping_list,
          item
        )

      {:noreply,
       socket
       |> assign(:shopping_list, shopping_list)
       |> assign_item_form(%{
         "item_name" => "",
         "quantity" => "1",
         "unit" => "each"
       })
       |> search_item(item)}
    else
      _ ->
        {:noreply, put_flash(socket, :error, "Invalid shopping item")}
    end
  end

  @impl true
  def handle_event(
        "update-item-name",
        %{"new_name" => new_name},
        socket
      ) do
    {:noreply, assign(socket, :item_name, new_name)}
  end

  @impl true
  def handle_event(
        "remove-item",
        %{"id" => item_id},
        socket
      ) do
    shopping_list =
      ShoppingList.remove_item(
        socket.assigns.shopping_list,
        item_id
      )

    {:noreply,
     socket
     |> assign(:shopping_list, shopping_list)
     |> prune_search_results()}
  end

  @impl true
  def handle_event(
        "send-message",
        %{"chat" => %{"message" => content}},
        socket
      ) do
    content = String.trim(content)

    cond do
      content == "" ->
        {:noreply, socket}

      command = chat_command(content) ->
        {:noreply, run_chat_command(socket, content, command)}

      socket.assigns.agent_status == :thinking ->
        {:noreply, socket}

      true ->
        user_message =
          Message.new(:user, content)

        messages =
          socket.assigns.messages ++
            [user_message]

        socket =
          socket
          |> assign(
            :messages,
            messages
          )
          |> assign(:agent_status, :thinking)
          |> assign_chat_form()

        {:noreply,
         start_async(
           socket,
           {:interpret_message, user_message.id},
           fn ->
             ShoppingAgent.interpret(content)
           end
         )}
    end
  end

  @impl true
  def handle_async(
        {:interpret_message, _message_id},
        {:ok, {:ok, intent}},
        socket
      ) do
    {:noreply, apply_shopping_intent(socket, intent)}
  end

  def handle_async(:location_suggestions, {:ok, {id, result}}, socket) do
    reply =
      case result do
        {:ok, places} ->
          %{request_id: id, places: places}

        _ ->
          %{request_id: id, error: "Suggestions are unavailable. Try Search or choose a map pin."}
      end

    {:noreply, push_event(socket, "location-picker:suggestions", reply)}
  end

  def handle_async(:location_suggestions, _, socket), do: {:noreply, socket}

  def handle_async(:location_search, {:ok, {:ok, places}}, socket),
    do: {:noreply, push_event(socket, "location-picker:results", %{places: places})}

  def handle_async(:location_search, _, socket),
    do:
      {:noreply,
       push_event(socket, "location-picker:results", %{
         error:
           "Place search is busy or unavailable. Try again, use your current location, or choose a map pin."
       })}

  def handle_async({:search_store, store_id, item_id, session_id, _} = task, outcome, socket) do
    context_valid =
      is_nil(session_id) or
        (get_in(socket.assigns.delivery_sessions, [store_id, :id]) == session_id and
           get_in(socket.assigns.delivery_sessions, [store_id, :status]) == "confirmed")

    if socket.assigns.search_requests[{store_id, item_id}] == task and context_valid do
      result =
        case outcome do
          {:ok, result} -> result
          {:exit, _} -> {:error, :search_failed}
        end

      socket = put_search_result(socket, store_id, item_id, result)

      {background, remaining} =
        Map.pop(Map.get(socket.assigns, :search_background, %{}), {store_id, item_id})

      socket = assign(socket, :search_background, remaining)

      case background do
        {^task, response} -> handle_async(task, {:ok, response}, socket)
        _ -> {:noreply, socket}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_async(
        {:interpret_message, _message_id},
        {:ok, {:error, reason}},
        socket
      ) do
    {:noreply,
     socket
     |> append_assistant_message(agent_error_message(reason))
     |> assign(:manual_entry_enabled, true)
     |> assign(:agent_status, :idle)}
  end

  def handle_async(
        {:interpret_message, _message_id},
        {:exit, reason},
        socket
      ) do
    require Logger

    Logger.error("Shopping agent async task failed: #{inspect(reason)}")

    {:noreply,
     socket
     |> append_assistant_message("Something went wrong while processing your request.")
     |> assign(:agent_status, :idle)}
  end

  defp online_preview_unavailable(socket) do
    {:noreply,
     put_flash(
       socket,
       :error,
       "This online preview supports comparison and selection. Store-window setup and checkout are not enabled yet."
     )}
  end

  defp store_for(params),
    do: Enum.find(@stores, &(&1.id == Map.get(params, "store", "carrefour")))

  defp agent_error_message(:unsupported_supermarkets),
    do:
      "I can compare #{DealAgent.Supermarkets.Registry.labels()}. Please choose from these supermarkets."

  defp agent_error_message(:active_cart_scope),
    do: "Close the active cart for a supermarket before removing it from your comparison."

  defp agent_error_message(:missing_openai_api_key) do
    "The shopper assistant is not configured yet. Please set OPENAI_API_KEY and restart the server."
  end

  defp agent_error_message(:missing_openrouter_api_key),
    do: "Set OPENROUTER_API_KEY and restart the server to use OpenRouter."

  defp agent_error_message({:openrouter_request_failed, %Req.TransportError{}}),
    do: "The OpenRouter connection failed. Please try again."

  defp agent_error_message({:openrouter_http_error, status, _body}) do
    cond do
      status == 402 ->
        "OpenRouter credits or the key's spending limit have been exhausted. Check OpenRouter billing and key limits."

      status in [401, 403] ->
        "OpenRouter rejected the API key or access permissions. Check OPENROUTER_API_KEY."

      status == 429 ->
        "OpenRouter is rate limiting requests. Please try again shortly."

      status == 404 ->
        "OpenRouter found no eligible model endpoint. Check OPENROUTER_MODEL, tool support, and your OpenRouter provider/privacy routing settings."

      status >= 500 ->
        "OpenRouter is temporarily unavailable. Please try again later."

      true ->
        "OpenRouter rejected the request (HTTP #{status}). Check OPENROUTER_MODEL and its tool-calling support."
    end
  end

  defp agent_error_message({:openai_request_failed, %Req.TransportError{reason: reason}}) do
    "The OpenAI connection failed (#{reason}). Your request has not been added. Please try again or use the Add form above."
  end

  defp agent_error_message({:openai_http_error, status, body}) do
    code = if is_map(body), do: get_in(body, ["error", "code"]), else: nil

    cond do
      status in [401, 403] ->
        "OpenAI rejected the API credentials (HTTP #{status}). Check the server's API key and project permissions."

      status == 429 and
          code in [
            "insufficient_quota",
            "credit_balance_exhausted",
            "organization_usage_limit_exceeded"
          ] ->
        "OpenAI API credits or the account usage limit have been exhausted. Check API billing and limits."

      status == 429 ->
        "OpenAI is rate limiting requests. Please try again shortly."

      status == 404 or code == "model_not_found" ->
        "The configured OpenAI model is unavailable to this API project. Check the model configuration."

      status >= 500 ->
        "OpenAI is temporarily unavailable (HTTP #{status}). Please try again later."

      true ->
        "OpenAI rejected the interpretation request (HTTP #{status}). Check the server's OpenAI request configuration."
    end
  end

  defp agent_error_message(:unexpected_openai_response),
    do: "OpenAI returned an unexpected response. Please try again or use the Add form above."

  defp agent_error_message(_reason) do
    "I couldn't understand that shopping request. Please try rephrasing it."
  end

  defp append_assistant_message(socket, content) do
    assistant_message =
      Message.new(:assistant, content)

    messages =
      socket.assigns.messages ++
        [assistant_message]

    assign(socket, :messages, messages)
  end

  defp apply_shopping_intent(socket, intent) do
    case comparison_scope(socket, intent) do
      {:ok, socket, changed} ->
        do_apply_shopping_intent(socket, intent, changed)

      {:error, reason} ->
        socket
        |> append_assistant_message(agent_error_message(reason))
        |> assign(:agent_status, :idle)
    end
  end

  defp comparison_scope(socket, %{supermarkets: ids, action: action})
       when is_list(ids) and action in [:add_item, :add_items, :compare] do
    excluded = Enum.reject(socket.assigns.stores, &(&1.id in ids))

    if Enum.any?(excluded, fn store ->
         job = socket.assigns.cart_jobs[store.id]
         job && job.status != "closed"
       end) do
      {:error, :active_cart_scope}
    else
      stores = Enum.map(ids, fn id -> Enum.find(@stores, &(&1.id == id)) end)
      changed = Enum.map(socket.assigns.stores, & &1.id) != ids
      socket = Enum.reduce(excluded, socket, &invalidate_store(&2, &1))
      {:ok, socket |> assign(:stores, stores) |> location_progress(), changed}
    end
  end

  defp comparison_scope(socket, _), do: {:ok, socket, false}

  defp do_apply_shopping_intent(socket, intent, scope_changed) do
    case IntentHandler.handle(
           intent,
           socket.assigns.shopping_list
         ) do
      {:ok, shopping_list, reply} ->
        socket =
          socket
          |> assign(:shopping_list, shopping_list)
          |> append_assistant_message(
            if intent.action in [:add_item, :add_items] and is_list(intent.supermarkets),
              do:
                reply <>
                  " Comparing " <> Enum.map_join(socket.assigns.stores, ", ", & &1.label) <> ".",
              else: reply
          )
          |> assign(:agent_status, :idle)
          |> prune_search_results()

        if scope_changed and intent.action in [:add_item, :add_items] do
          search_all_items(socket)
        else
          case intent.action do
            :add_item -> search_item(socket, intent.item)
            :add_items -> Enum.reduce(intent.items, socket, &search_item(&2, &1))
            _ -> socket
          end
        end

      {:compare, shopping_list, reply} ->
        socket
        |> assign(:shopping_list, shopping_list)
        |> append_assistant_message(reply)
        |> assign(:agent_status, :idle)
        |> search_all_items()

      {:error, shopping_list, reply} ->
        socket
        |> assign(:shopping_list, shopping_list)
        |> append_assistant_message(reply)
        |> assign(:agent_status, :idle)
    end
  end

  def handle_info(
        {:catalogue_refresh, {:search_store, store, item, _, _} = task, response},
        socket
      ) do
    key = {store, item}

    if socket.assigns.search_requests[key] == task and
         MapSet.member?(socket.assigns.search_pending, key) do
      {:noreply,
       assign(
         socket,
         :search_background,
         Map.put(socket.assigns.search_background, key, {task, response})
       )}
    else
      handle_async(task, {:ok, response}, socket)
    end
  end

  def handle_info({:show_delivery_address, store_id, id}, socket) do
    case socket.assigns.delivery_sessions[store_id] do
      %{id: ^id} -> {:noreply, open_address_view(socket, store_id, id)}
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:delivery_event, id, event}, socket) do
    case Enum.find(socket.assigns.delivery_sessions, fn {_, profile} -> profile.id == id end) do
      {store_id, profile} ->
        store = store_for(%{"store" => store_id})

        socket =
          if socket.assigns.pending_address_store == store_id and
               event["type"] in ["setup", "confirmed"] and event["status"] != "opening" and
               not (event["type"] == "confirmed" and store_id == "naivas" and
                      get_in(event, ["location", "confirmation"]) == "store_pickup") do
            send(self(), {:show_delivery_address, store_id, id})
            assign(socket, :pending_address_store, nil)
          else
            socket
          end

        case event do
          %{"type" => "window", "status" => status} ->
            jobs =
              case socket.assigns.cart_jobs[store_id] do
                %{id: ^id} = job ->
                  Map.put(
                    socket.assigns.cart_jobs,
                    store_id,
                    Map.put(job, :window_status, status)
                  )

                _ ->
                  socket.assigns.cart_jobs
              end

            socket = assign(socket, :cart_jobs, jobs)
            socket = if status == "opened", do: clear_flash(socket, :error), else: socket

            {:noreply,
             if(status == "failed",
               do: put_flash(socket, :error, event["message"]),
               else: socket
             )}

          %{"type" => "confirmed", "location" => location} ->
            if profile.status == "confirmed" and profile.label == location["label"] and
                 Map.get(profile, :branch_id) == location["branch_id"] and
                 Map.get(profile, :branch) == location["branch"] and
                 Map.get(profile, :confirmation) == location["confirmation"] do
              {:noreply, socket}
            else
              choices =
                if store_id == "naivas" and location["confirmation"] == "store_address",
                  do: socket.assigns.naivas_selections,
                  else: %{}

              socket = invalidate_store(socket, store)

              socket =
                if store_id == "naivas",
                  do: assign(socket, :naivas_address_choices, choices),
                  else: socket

              socket =
                if store_id == "naivas" and
                     location["confirmation"] in ["store_address", "store_pickup"] and
                     is_nil(socket.assigns.cart_jobs[store_id]),
                   do: assign(socket, :remote_store, nil),
                   else: socket

              pickup_message =
                if location["confirmation"] == "store_pickup",
                  do:
                    "Naivas pickup store confirmed. Your rider collects from this branch; supermarket delivery coverage is not implied."

              updated =
                %{
                  profile
                  | status: "confirmed",
                    label: location["label"],
                    message:
                      pickup_message ||
                        if(location["confirmation"] == "user_override",
                          do:
                            "Using your supplied area. Naivas has not verified delivery there; check the address and availability at checkout.",
                          else:
                            if(location["confirmation"] == "geolocation",
                              do:
                                "Using the store service area selected for your location. Final delivery availability is checked at checkout.",
                              else:
                                if(location["confirmation"] == "store_address",
                                  do:
                                    "Naivas saved your delivery address. You can select items and prepare your cart.",
                                  else:
                                    "Using the delivery location you confirmed in the store window."
                                )
                            )
                        )
                }
                |> Map.put(:confirmation, location["confirmation"])
                |> Map.put(:branch_id, location["branch_id"])
                |> Map.put(:branch, location["branch"])

              pickup_branch =
                case DealAgent.Dispatch.Catalogue.remember(store_id, location["pickup"]) do
                  {:ok, branch} ->
                    branch

                  _ ->
                    case verified_shortlist_branch(store_id, location) do
                      %{} = branch ->
                        branch

                      nil ->
                        case store_id do
                          "naivas" ->
                            if is_binary(location["branch"]),
                              do: DealAgent.Dispatch.NaivasLocations.resolve(location["branch"])

                          "carrefour" ->
                            DealAgent.Dispatch.CarrefourLocations.resolve(location["branch"])

                          _ ->
                            DealAgent.Dispatch.Catalogue.find(store_id, location["branch"])
                        end
                    end
                end

              pickup_branch =
                DealAgent.Delivery.BranchRouting.accept_branch(pickup_branch, location)

              updated = Map.put(updated, :pickup_branch_id, pickup_branch && pickup_branch.id)

              socket =
                assign(
                  clear_flash(socket, :error),
                  :delivery_sessions,
                  Map.put(socket.assigns.delivery_sessions, store_id, updated)
                )

              socket =
                if store_id == "naivas" and location["confirmation"] == "store_pickup" do
                  DealAgent.Accounts.StorePreferences.remember_naivas(
                    socket.assigns.current_customer,
                    location["branch"] || location["label"]
                  )

                  assign(
                    socket,
                    :saved_naivas_stores,
                    DealAgent.Accounts.StorePreferences.naivas(socket.assigns.current_customer)
                  )
                else
                  socket
                end

              socket =
                if store_id == "naivas" and location["confirmation"] == "store_pickup",
                  do: assign(socket, :pending_address_store, nil),
                  else: socket

              socket = location_progress(socket)

              socket =
                push_event(socket, "location-picker:stores", %{
                  location: remembered_location(socket)
                })

              {:noreply,
               Enum.reduce(
                 socket.assigns.shopping_list.items,
                 socket,
                 &search_store(&2, &1, store)
               )}
            end

          %{"type" => type} when type in ["closed", "invalidated"] ->
            socket = invalidate_store(socket, store)

            socket =
              if socket.assigns.pending_address_store == store_id,
                do: assign(socket, :pending_address_store, nil),
                else: socket

            profiles =
              if type == "closed",
                do: Map.delete(socket.assigns.delivery_sessions, store_id),
                else:
                  Map.put(socket.assigns.delivery_sessions, store_id, %{
                    profile
                    | status: "awaiting_input",
                      message:
                        "Delivery location changed. Check the store window and confirm again."
                  })

            socket =
              if type == "closed" and socket.assigns.remote_store == store_id,
                do: assign(socket, :remote_store, nil),
                else: socket

            {:noreply,
             socket
             |> assign(:delivery_sessions, profiles)
             |> search_store_items(store)
             |> location_progress()}

          %{"type" => "setup", "status" => "unavailable", "message" => message} = event ->
            socket = invalidate_store(socket, store)

            updated =
              %{profile | status: "unavailable", message: message}
              |> Map.put(:location_error, event["error"])

            {:noreply,
             socket
             |> assign(
               :delivery_sessions,
               Map.put(socket.assigns.delivery_sessions, store_id, updated)
             )
             |> search_store_items(store)
             |> location_progress()}

          %{"type" => "setup_error", "message" => message} ->
            {:noreply, put_flash(socket, :error, message)}

          %{"type" => "confirmation_failed", "message" => message} ->
            updated = %{profile | status: "awaiting_input", message: message}

            {:noreply,
             socket
             |> assign(
               :delivery_sessions,
               Map.put(socket.assigns.delivery_sessions, store_id, updated)
             )
             |> put_flash(:error, message)}

          %{"type" => "setup", "status" => "opening", "message" => message} ->
            updated = %{profile | status: "opening", message: message}

            {:noreply,
             assign(
               socket,
               :delivery_sessions,
               Map.put(socket.assigns.delivery_sessions, store_id, updated)
             )}

          %{"message" => message} ->
            updated = %{profile | status: "awaiting_input", message: message}

            {:noreply,
             assign(
               socket,
               :delivery_sessions,
               Map.put(socket.assigns.delivery_sessions, store_id, updated)
             )
             |> location_progress()}

          _ ->
            {:noreply, socket}
        end

      nil ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:cart_event, id, event}, socket) do
    case Enum.find(socket.assigns.cart_jobs, fn {_, job} -> job.id == id end) do
      {store_id, job} ->
        status = event["status"]

        if status in ["ready", "needs_attention"] and event["verified"] != true do
          handle_info(
            {:cart_event, id,
             %{"status" => "failed", "message" => "The cart could not be verified."}},
            socket
          )
        else
          socket =
            if socket.assigns.remote_store == store_id and
                 status not in ["ready", "needs_attention", "awaiting_input"],
               do: assign(socket, :remote_store, nil),
               else: socket

          updated = %{job | status: status, message: event["message"]}

          socket =
            assign(socket, :cart_jobs, Map.put(socket.assigns.cart_jobs, store_id, updated))

          socket =
            if status in ["ready", "needs_attention", "awaiting_input", "failed"],
              do:
                push_event(socket, "cart-notification", %{
                  type: if(status in ["ready", "needs_attention"], do: "success", else: "error"),
                  message: event["message"]
                }),
              else: socket

          {:noreply, socket}
        end

      _ ->
        {:noreply, socket}
    end
  end

  defp open_naivas_store(socket, preferred_branch) do
    if socket.assigns.local_browser_enabled or socket.assigns.remote_checkout_enabled do
      store = store_for(%{"store" => "naivas"})
      profile = socket.assigns.delivery_sessions["naivas"]
      if profile, do: DeliverySessions.command(self(), profile.id, "close")

      socket =
        socket
        |> invalidate_store(store)
        |> assign(:delivery_sessions, Map.delete(socket.assigns.delivery_sessions, "naivas"))

      case DeliverySessions.start(self(), "naivas", "Naivas pickup store", nil, preferred_branch) do
        {:ok, id} ->
          profile = %{
            id: id,
            status: "opening",
            area: "Naivas pickup store",
            label: nil,
            source: :manual_store,
            message:
              "Choose Pick at store, select a branch and confirm it on Naivas, then confirm here."
          }

          {:noreply,
           socket
           |> assign(
             :delivery_sessions,
             Map.put(socket.assigns.delivery_sessions, "naivas", profile)
           )
           |> assign(
             :pending_address_store,
             if(socket.assigns.remote_checkout_enabled, do: "naivas")
           )}

        _ ->
          {:noreply,
           put_flash(
             socket,
             :error,
             "Naivas store setup could not start. Close its existing window and try again."
           )}
      end
    else
      {:noreply,
       put_flash(
         socket,
         :error,
         "Naivas store selection needs the local store window or embedded store view enabled."
       )}
    end
  end

  defp store_readiness(profiles, message) do
    cond do
      Enum.any?(profiles, fn {_, profile} -> profile.status == "remembered" end) ->
        "remembered"

      Enum.any?(profiles, fn {_, profile} -> profile.status == "confirmed" end) ->
        "ready"

      Enum.any?(profiles, fn {_, profile} -> profile.status in ["opening", "confirming"] end) ->
        "locating"

      not is_nil(message) ->
        "catalogue"

      true ->
        "choose_location"
    end
  end

  defp location_progress(socket) do
    profiles =
      socket.assigns.delivery_sessions
      |> Map.take(Enum.map(socket.assigns.stores, & &1.id))
      |> Map.values()

    if Enum.any?(profiles, &(Map.get(&1, :source) == :browser_location)) do
      message =
        cond do
          Enum.any?(profiles, &(&1.status in ["opening", "confirming"])) ->
            "Finding nearby service areas for each supermarket…"

          length(profiles) == length(socket.assigns.stores) and
              Enum.all?(profiles, &(&1.status == "confirmed")) ->
            "Nearby stores are ready. Select your products, then Place order."

          true ->
            "Some stores could not confirm delivery near you. You can still compare their general catalogue prices; check delivery and final prices on the store website."
        end

      assign(socket, :location_message, message)
    else
      socket
    end
  end

  defp cart_error_message(:session_busy),
    do:
      "Wait for this store’s searches to finish, or close its existing cart before preparing another."

  defp cart_error_message(:location_unconfirmed),
    do:
      "This store has not resolved your location yet. Retry automatic location setup and search again."

  defp cart_error_message(:incomplete_basket),
    do: "Select a product for every Carrefour row before shopping."

  defp cart_error_message(:empty_basket),
    do: "Select at least one Carrefour product before shopping."

  defp cart_error_message(:invalid_selection),
    do: "A selected Carrefour product is invalid or unavailable. Search again and reselect it."

  defp cart_error_message(:pack_limit),
    do: "Cart preparation supports up to 50 packs per product."

  defp cart_error_message(:cart_already_open), do: "A Carrefour cart window is already open."

  defp cart_error_message(:cart_capacity),
    do: "All cart browsers are busy. Close an existing cart window and try again."

  defp cart_error_message(_),
    do:
      "The Carrefour cart browser could not start. Check that Node and Playwright Firefox are installed."

  defp restore_browser_stores(
         %{"coordinates" => point, "location_label" => label} = params,
         socket
       ) do
    stores = DealAgent.Delivery.RememberedStores.restore(params["stores"])

    with true <- map_size(stores) > 0,
         {:ok, %{} = coordinates} <- DealAgent.Delivery.Coordinates.normalize(point),
         true <- is_binary(label) and String.length(String.trim(label)) in 1..200 do
      socket =
        socket
        |> assign(:selected_location, %{coordinates: coordinates, label: String.trim(label)})
        |> assign(:delivery_sessions, stores)
        |> assign(
          :location_message,
          "Using your remembered stores. Delivery and stock remain unconfirmed."
        )

      {:reply, %{accepted: true, changed: false, location: remembered_location(socket)}, socket}
    else
      _ ->
        {:reply, reply, updated} = handle_event("confirm-location", params, socket)
        {:reply, Map.put(reply, :location, remembered_location(updated)), updated}
    end
  end

  defp restore_browser_stores(params, socket),
    do: handle_event("confirm-location", params, socket)

  defp remembered_location(socket) do
    if socket.assigns.selected_location do
      Map.put(
        socket.assigns.selected_location,
        :stores,
        DealAgent.Delivery.RememberedStores.snapshot(socket.assigns.delivery_sessions)
      )
    end
  end

  defp filtered_products(products, query) do
    terms = query |> String.downcase() |> String.split()

    Enum.filter(products, fn product ->
      name = String.downcase(product.name)
      Enum.all?(terms, &String.contains?(name, &1))
    end)
  end

  defp customize_basket(socket, store_id, item_id) do
    assign(
      socket,
      :basket_customizations,
      MapSet.put(socket.assigns.basket_customizations, {store_id, item_id})
    )
  end

  defp basket_choices(assigns, store) do
    Map.new(assigns.shopping_list.items, fn item ->
      current = assigns[store.selections_key][item.id]

      choice =
        cond do
          MapSet.member?(assigns.basket_customizations, {store.id, item.id}) ->
            current

          current != nil ->
            current

          true ->
            case assigns[store.results_key][item.id] do
              {:ok, result} -> SuggestedBasket.suggest(item, result)
              _ -> nil
            end
        end

      {item.id, choice}
    end)
  end

  defp suggested_baskets(assigns) do
    baskets =
      Enum.map(assigns.stores, fn store ->
        choices = basket_choices(assigns, store)
        total = Selection.total(assigns.shopping_list.items, choices)

        pending =
          Enum.count(
            assigns.shopping_list.items,
            &MapSet.member?(assigns.search_pending, {store.id, &1.id})
          )

        Map.merge(store, %{
          cost: total.cost,
          found: length(assigns.shopping_list.items) - total.unresolved,
          missing:
            Enum.filter(assigns.shopping_list.items, &(Selection.lines(choices[&1.id]) == [])),
          pending: pending,
          complete: total.unresolved == 0 and pending == 0,
          reference:
            Enum.any?(assigns.shopping_list.items, fn item ->
              case assigns[store.results_key][item.id] do
                {:ok, result} ->
                  Map.get(result.metadata || %{}, :comparison_only, false) or
                    Map.get(result.metadata || %{}, :catalogue_source) == :saved

                _ ->
                  false
              end
            end)
        })
      end)

    complete = Enum.filter(baskets, & &1.complete)

    cheapest =
      case complete do
        [_, _ | _] -> Enum.min_by(complete, & &1.cost, Decimal).cost
        _ -> nil
      end

    Enum.map(
      baskets,
      &Map.put(&1, :lowest, &1.complete and cheapest != nil and Decimal.equal?(&1.cost, cheapest))
    )
  end

  defp request_amount(%{quantity_unspecified: true}),
    do: "Quantity unspecified · 1 pack on selection"

  defp request_amount(item),
    do: Decimal.to_string(item.quantity, :normal) <> format_unit(item.unit)

  defp search_item(socket, item) do
    Enum.reduce(socket.assigns.stores, socket, &search_store(&2, item, &1))
  end

  defp search_store(socket, item, store, query \\ nil, force_refresh \\ false) do
    if Enum.any?(socket.assigns.stores, &(&1.id == store.id)),
      do: do_search_store(socket, item, store, query, force_refresh),
      else: socket
  end

  defp do_search_store(socket, item, store, query, force_refresh) do
    query = query || Map.get(socket.assigns.store_queries, {store.id, item.id}, item.name)
    search_item = %{item | name: query}

    options =
      Application.get_env(:deal_agent, store.options_key, [])
      |> Keyword.put(:force_refresh, force_refresh)

    profile = socket.assigns.delivery_sessions[store.id]
    owner = self()

    socket =
      socket
      |> assign(:store_queries, Map.put(socket.assigns.store_queries, {store.id, item.id}, query))
      |> assign(
        :candidate_filters,
        Map.delete(socket.assigns.candidate_filters, {store.id, item.id})
      )
      |> assign(store.selections_key, Map.delete(socket.assigns[store.selections_key], item.id))

    confirmed = not is_nil(profile) and profile.status == "confirmed"

    comparison_only =
      not confirmed and Application.get_env(:deal_agent, :require_delivery_location, true)

    catalogue_options = Keyword.put(options, :comparison_only, true)

    options =
      cond do
        confirmed ->
          options
          |> Keyword.put(:client, Module.concat(store.adapter, BrowserClient))
          |> Keyword.put(:delivery_session, {self(), profile.id})
          |> Keyword.put(:catalogue_branch, catalogue_branch(profile))

        comparison_only ->
          Keyword.put(options, :comparison_only, true)

        true ->
          options
      end

    socket = cancel_store_search(socket, store.id, item.id)
    key = {store.id, item.id}
    task = {:search_store, store.id, item.id, if(confirmed, do: profile.id), make_ref()}
    previous = socket.assigns[store.results_key][item.id]

    keep_previous =
      case previous do
        {:ok, result} ->
          result.query == query and result.products != [] and
            Map.get(result.metadata || %{}, :delivery_session_id) == if(confirmed, do: profile.id)

        _ ->
          false
      end

    socket
    |> assign(:search_requests, Map.put(socket.assigns.search_requests, key, task))
    |> assign(:search_pending, MapSet.put(socket.assigns.search_pending, key))
    |> assign(:search_notices, Map.delete(socket.assigns.search_notices, key))
    |> assign(
      store.results_key,
      Map.put(
        socket.assigns[store.results_key],
        item.id,
        if(keep_previous, do: previous, else: :loading)
      )
    )
    |> start_async(task, fn ->
      response =
        DealAgent.Catalogue.search(
          search_item,
          store.adapter,
          options_with_refresh(options, task, item, profile, confirmed, comparison_only, owner)
        )

      {response, comparison_only} =
        case response do
          {:error, reason} when confirmed and reason != :session_busy ->
            {DealAgent.Catalogue.search(
               search_item,
               store.adapter,
               options_with_refresh(catalogue_options, task, item, profile, false, true, owner)
             ), true}

          _ ->
            {response, comparison_only}
        end

      decorate_search_result(response, item, profile, confirmed, comparison_only)
    end)
  end

  defp catalogue_branch(profile) do
    cond do
      branch = Map.get(profile, :branch_id) -> "id:" <> to_string(branch)
      branch = Map.get(profile, :branch) -> "name:" <> branch
      true -> nil
    end
  end

  defp options_with_refresh(options, task, item, profile, confirmed, comparison_only, owner) do
    Keyword.put(options, :on_refresh, fn response ->
      send(
        owner,
        {:catalogue_refresh, task,
         decorate_search_result(response, item, profile, confirmed, comparison_only)}
      )
    end)
  end

  defp decorate_search_result(response, item, profile, confirmed, comparison_only) do
    case response do
      {:ok, result} ->
        comparison_only =
          comparison_only or Map.get(result.metadata || %{}, :comparison_only, false)

        metadata =
          if confirmed and not comparison_only do
            Map.merge(result.metadata || %{}, %{
              delivery_session_id: profile.id,
              delivery_area: profile.area,
              delivery_label: profile.label,
              branch_id: Map.get(profile, :branch_id),
              branch: Map.get(profile, :branch),
              delivery_confirmation:
                if(Map.get(profile, :confirmation) == "user_override",
                  do: :user_override,
                  else: :user_confirmed
                )
            })
          else
            Map.merge(result.metadata || %{}, %{
              comparison_only: comparison_only,
              delivery_confirmation: :unverified
            })
          end

        {:ok, %{result | requested_item: item, metadata: metadata}}

      other ->
        other
    end
  end

  defp cancel_store_search(socket, store_id, item_id) do
    key = {store_id, item_id}

    socket =
      case socket.assigns.search_requests[key] do
        nil -> socket
        task -> cancel_async(socket, task)
      end

    socket
    |> assign(:search_requests, Map.delete(socket.assigns.search_requests, key))
    |> assign(:search_pending, MapSet.delete(socket.assigns.search_pending, key))
    |> assign(:search_notices, Map.delete(socket.assigns.search_notices, key))
    |> assign(:search_background, Map.delete(socket.assigns.search_background, key))
  end

  defp search_store_items(socket, store) do
    Enum.reduce(socket.assigns.shopping_list.items, socket, &search_store(&2, &1, store))
  end

  defp invalidate_store(socket, store) do
    socket =
      Enum.reduce(socket.assigns.shopping_list.items, socket, fn item, acc ->
        cancel_store_search(acc, store.id, item.id)
      end)

    socket =
      if store.id == "naivas", do: assign(socket, :naivas_address_choices, %{}), else: socket

    socket |> assign(store.results_key, %{}) |> assign(store.selections_key, %{})
  end

  defp prepare_server_cart(%{"store" => store_id} = params, socket) do
    case store_for(params) do
      nil ->
        {:noreply, put_flash(socket, :error, "Unknown supermarket.")}

      store ->
        current = socket.assigns.cart_jobs[store_id]

        if current && current.status != "closed" do
          {:noreply,
           put_flash(
             socket,
             :error,
             "Close the existing #{store.label} cart window before preparing another basket."
           )}
        else
          with {:ok, plan} <-
                 CartPlan.build(
                   socket.assigns.shopping_list.items,
                   socket.assigns[store.selections_key],
                   store.adapter.name()
                 ),
               {:ok, id} <- start_cart(socket, store, plan) do
            job = %{
              id: id,
              status: "preparing",
              message:
                "Preparing #{store.label} for #{plan.selected_count} selected item(s); skipping #{plan.skipped_count} unselected item(s)…",
              estimated_total: plan.estimated_total
            }

            {:noreply,
             assign(socket, :cart_jobs, Map.put(socket.assigns.cart_jobs, store_id, job))}
          else
            {:error, reason} ->
              {:noreply,
               put_flash(
                 socket,
                 :error,
                 String.replace(cart_error_message(reason), "Carrefour", store.label)
               )}
          end
        end
    end
  end

  defp open_address_view(socket, store_id, id) do
    case DeliverySessions.remote(self(), id, %{"type" => "frame"}) do
      {:ok, _} ->
        assign(socket, :remote_store, store_id)

      _ ->
        put_flash(
          socket,
          :error,
          "The store is still loading or busy. Try address setup again shortly."
        )
    end
  end

  defp export_browser_basket(params, socket) do
    with store when not is_nil(store) <- store_for(params),
         {:ok, plan} <-
           CartPlan.build(
             socket.assigns.shopping_list.items,
             socket.assigns[store.selections_key],
             store.adapter.name()
           ) do
      comparison_only =
        Enum.any?(
          Enum.flat_map(Map.values(socket.assigns[store.selections_key]), &Selection.lines/1),
          &Map.get(&1, :comparison_only, false)
        )

      profile =
        if comparison_only,
          do: %{label: "General catalogue — confirm delivery and prices in the store"},
          else: socket.assigns.delivery_sessions[store.id] || %{}

      delivery = %{
        label: Map.get(profile, :label) || Map.get(profile, :area),
        branch_id: Map.get(profile, :branch_id)
      }

      plan =
        Map.merge(plan, %{
          version: 3,
          request_id: Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false),
          created_at: System.system_time(:second),
          delivery: delivery
        })

      {:noreply, push_event(socket, "browser-basket", %{plan: plan})}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, cart_error_message(reason))}
      _ -> {:noreply, put_flash(socket, :error, "Choose a supported supermarket first.")}
    end
  end

  defp start_cart(socket, store, plan) do
    case socket.assigns.delivery_sessions[store.id] do
      %{id: id, status: "confirmed"} ->
        selected =
          for item <- socket.assigns.shopping_list.items,
              selection = socket.assigns[store.selections_key][item.id],
              line <- Selection.lines(selection),
              do: line

        if Enum.all?(selected, &(Map.get(&1, :delivery_session_id) == id)) do
          case DeliverySessions.cart(
                 self(),
                 id,
                 store.id,
                 Map.put(plan, :delivery_session_id, id)
               ) do
            :ok -> {:ok, id}
            error -> error
          end
        else
          {:error, :location_unconfirmed}
        end

      _ ->
        if Application.get_env(:deal_agent, :require_delivery_location, true),
          do: {:error, :location_unconfirmed},
          else: CartJobs.start(self(), plan)
    end
  end

  defp cart_command(socket, store_id, id, action) do
    if get_in(socket.assigns.delivery_sessions, [store_id, :id]) == id,
      do: DeliverySessions.command(self(), id, action),
      else: CartJobs.command(self(), id, action)
  end

  defp search_all_items(socket) do
    Enum.reduce(socket.assigns.shopping_list.items, socket, fn item, acc ->
      search_item(acc, item)
    end)
  end

  defp put_search_result(socket, store_id, item_id, result) do
    store = store_for(%{"store" => store_id})

    if store && Enum.any?(socket.assigns.stores, &(&1.id == store_id)) &&
         Enum.any?(socket.assigns.shopping_list.items, &(&1.id == item_id)) do
      key = {store_id, item_id}
      previous = socket.assigns[store.results_key][item_id]

      keep_previous =
        match?({:ok, %{products: [_ | _]}}, previous) and
          (match?({:error, _}, result) or match?({:ok, %{products: []}}, result))

      previous =
        case previous do
          {:ok, snapshot} when keep_previous ->
            if Map.get(snapshot.metadata || %{}, :catalogue_source) == :saved,
              do:
                {:ok,
                 %{
                   snapshot
                   | metadata: Map.put(snapshot.metadata, :catalogue_refresh_failed, true)
                 }},
              else: previous

          _ ->
            previous
        end

      socket =
        socket
        |> assign(:search_pending, MapSet.delete(socket.assigns.search_pending, key))
        |> assign(
          :search_notices,
          if(keep_previous,
            do:
              Map.put(
                socket.assigns.search_notices,
                key,
                "Refresh did not return usable results. Previous results are shown; verify prices and availability or search again."
              ),
            else: Map.delete(socket.assigns.search_notices, key)
          )
        )

      socket =
        if keep_previous,
          do: socket,
          else: reconcile_catalogue_choices(socket, store, item_id, previous, result)

      socket
      |> assign(
        store.results_key,
        Map.put(
          socket.assigns[store.results_key],
          item_id,
          if(keep_previous, do: previous, else: result)
        )
      )
      |> restore_address_choice(store_id, item_id, result)
      |> refresh_review_suggestions(store)
    else
      socket
    end
  end

  defp refresh_review_suggestions(socket, store) do
    if Map.has_key?(socket.assigns, :basket_customizations),
      do: assign(socket, store.selections_key, basket_choices(socket.assigns, store)),
      else: socket
  end

  defp reconcile_catalogue_choices(socket, store, item_id, {:ok, previous}, {:ok, result}) do
    if Map.get(previous.metadata || %{}, :catalogue_source) == :saved do
      current = Selection.lines(socket.assigns[store.selections_key][item_id])
      item = Enum.find(socket.assigns.shopping_list.items, &(&1.id == item_id))

      retained =
        Enum.flat_map(current, fn old ->
          with product when not is_nil(product) <-
                 Enum.find(result.products, &(&1.id == old.product.id)),
               true <- Decimal.equal?(product.price, old.product.price),
               true <-
                 catalogue_same_size?(product, old.product),
               {:ok, line} <- Selection.new(item, product) do
            [
              line
              |> Selection.resize(old.packs)
              |> Map.merge(Map.take(old, [:search_query, :comparison_only, :delivery_session_id]))
            ]
          else
            _ -> []
          end
        end)

      socket =
        assign(
          socket,
          store.selections_key,
          Map.put(socket.assigns[store.selections_key], item_id, Selection.put_lines(retained))
        )

      if length(retained) != length(current),
        do:
          assign(
            socket,
            :search_notices,
            Map.put(
              socket.assigns.search_notices,
              {store.id, item_id},
              "Some selected products changed price, pack size or availability. Review and select them again."
            )
          ),
        else: socket
    else
      socket
    end
  end

  defp reconcile_catalogue_choices(socket, _, _, _, _), do: socket

  defp catalogue_same_size?(a, b) do
    a.unit == b.unit and
      case {a.quantity, b.quantity} do
        {%Decimal{} = left, %Decimal{} = right} -> Decimal.equal?(left, right)
        {nil, nil} -> true
        _ -> false
      end
  end

  defp catalogue_checked_at(time),
    do: time |> DateTime.add(3 * 3600, :second) |> Calendar.strftime("%d %b %Y, %H:%M EAT")

  defp restore_address_choice(socket, "naivas", item_id, result) do
    {previous, remaining} = Map.pop(socket.assigns.naivas_address_choices, item_id)
    socket = assign(socket, :naivas_address_choices, remaining)

    if previous do
      with {:ok, result} <- result,
           metadata = result.metadata || %{},
           false <- Map.get(metadata, :comparison_only, false),
           true <- is_nil(previous[:search_query]) or result.query == previous.search_query,
           session_id when not is_nil(session_id) <- metadata[:delivery_session_id],
           true <- session_id == get_in(socket.assigns.delivery_sessions, ["naivas", :id]),
           item when not is_nil(item) <-
             Enum.find(socket.assigns.shopping_list.items, &(&1.id == item_id)),
           {:ok, lines} <-
             refresh_address_lines(Selection.lines(previous), item, result, session_id) do
        selection = Selection.put_lines(lines)

        assign(
          socket,
          :naivas_selections,
          Map.put(socket.assigns.naivas_selections, item_id, selection)
        )
      else
        _ ->
          put_flash(
            socket,
            :info,
            "Naivas refreshed prices and availability for your address. Review and select any changed or unavailable items again."
          )
      end
    else
      socket
    end
  end

  defp restore_address_choice(socket, _, _, _), do: socket

  defp refresh_address_lines(lines, item, result, session_id) do
    Enum.reduce_while(lines, {:ok, []}, fn previous, {:ok, refreshed} ->
      with product when not is_nil(product) <-
             Enum.find(result.products, &(&1.id == previous.product.id)),
           true <- Decimal.equal?(product.price, previous.product.price),
           {:ok, selection} <- Selection.new(item, product) do
        line =
          selection
          |> Selection.resize(previous.packs)
          |> Map.merge(%{
            search_query: result.query,
            comparison_only: false,
            delivery_session_id: session_id
          })

        {:cont, {:ok, refreshed ++ [line]}}
      else
        _ -> {:halt, {:error, :selection_changed}}
      end
    end)
  end

  defp prune_search_results(socket) do
    item_ids = Enum.map(socket.assigns.shopping_list.items, & &1.id)

    socket =
      socket
      |> assign(
        :basket_customizations,
        MapSet.filter(
          socket.assigns.basket_customizations,
          fn {_, id} -> id in item_ids end
        )
      )
      |> assign(:review_store, if(item_ids == [], do: "all", else: socket.assigns.review_store))

    socket =
      assign(
        socket,
        :candidate_filters,
        Map.filter(socket.assigns.candidate_filters, fn {{_, id}, _} -> id in item_ids end)
      )

    socket =
      assign(
        socket,
        :store_queries,
        Map.filter(socket.assigns.store_queries, fn {{_, id}, _} -> id in item_ids end)
      )

    Enum.reduce(@stores, socket, fn store, acc ->
      removed_ids = Map.keys(acc.assigns[store.results_key]) -- item_ids

      acc =
        Enum.reduce(removed_ids, acc, fn id, current ->
          cancel_store_search(current, store.id, id)
        end)

      acc
      |> assign(store.results_key, Map.take(acc.assigns[store.results_key], item_ids))
      |> assign(store.selections_key, Map.take(acc.assigns[store.selections_key], item_ids))
    end)
  end

  attr :id, :string, required: true
  attr :product, :any, required: true

  defp product_thumbnail(assigns) do
    url = assigns.product.image_url

    image_url =
      case is_binary(url) && URI.parse(url) do
        %URI{scheme: scheme, host: host} when scheme in ["https", "http"] and is_binary(host) ->
          url

        _ ->
          nil
      end

    assigns = assign(assigns, :image_url, image_url)

    ~H"""
    <div id={@id} class="product-thumbnail" phx-hook="ProductImage">
      <span class="product-image-fallback" role="img" aria-label="Product image unavailable">
        <.icon name="hero-shopping-bag" class="h-6 w-6" />
        <span>No image</span>
      </span>
      <img
        :if={@image_url}
        src={@image_url}
        alt={@product.name}
        loading="lazy"
        decoding="async"
        referrerpolicy="no-referrer"
      />
    </div>
    """
  end

  defp search_error_message({:location_setup_failed, _message}, _),
    do: "The store location check failed. Delivery to your area is unconfirmed."

  defp search_error_message(reason, _) when reason in [:location_unconfirmed, :location_changed],
    do:
      "Waiting for this store’s automatic location setup. Allow browser location access or retry in location settings."

  defp search_error_message(:session_busy, _),
    do: "This store window is busy with another search or cart. Try again after it finishes."

  defp search_error_message({:quickmart_http_error, 429}, store),
    do: "#{store.label} is receiving too many requests. Please try again later."

  defp search_error_message(reason, store),
    do: String.replace(search_error_message(reason), "Carrefour", store.label)

  defp store_search_url(%{id: "foodplus"}, query), do: Foodplus.Client.search_url(query)

  defp store_search_url(%{id: "naivas"}, query), do: Naivas.Client.search_url(query)
  defp store_search_url(%{id: "quickmart"}, query), do: Quickmart.Client.search_url(query)
  defp store_search_url(_, query), do: Carrefour.Client.search_url(query)

  defp search_error_message({:browser_http_error, status}) when status in [401, 403],
    do:
      "Carrefour refused access from the Shopping Agent server (HTTP #{status}). This does not indicate delivery coverage or stock. Open the store search below to view products in your browser."

  defp search_error_message(:unexpected_search_response),
    do: "Carrefour did not return a readable search page. Please try again later."

  defp search_error_message({:carrefour_http_error, 429}),
    do: "Carrefour is receiving too many requests. Please try again later."

  defp search_error_message(reason)
       when reason in [:browser_dependency_missing, :browser_not_installed],
       do:
         "Automatic Carrefour search needs its browser runtime installed. You can view products on Carrefour below."

  defp search_error_message(:browser_http2_error),
    do:
      "Carrefour could not load because its connection failed. Please try again later or view the store below."

  defp search_error_message(:browser_busy),
    do: "Another Carrefour search is running. Please search again in a moment."

  defp search_error_message(:browser_timeout),
    do:
      "Carrefour took too long to return products. Please try again or open its search page below."

  defp search_error_message(_reason),
    do: "We couldn't search Carrefour right now. Please try again later."

  defp format_product_size(%{quantity: nil}), do: "Pack size unknown"
  defp format_product_size(%{unit: nil}), do: "Pack size unknown"

  defp format_product_size(product) do
    Decimal.to_string(product.quantity, :normal) <> format_unit(product.unit)
  end

  defp selectable?(item, product), do: match?({:ok, _}, Selection.new(item, product))

  defp format_price(price), do: "KES " <> Decimal.to_string(Decimal.round(price, 2), :normal)

  defp parse_quantity(value) do
    case Decimal.parse(value) do
      {quantity, ""} ->
        if Decimal.compare(quantity, 0) == :gt do
          {:ok, quantity}
        else
          {:error, :invalid_quantity}
        end

      _ ->
        {:error, :invalid_quantity}
    end
  end

  defp parse_unit(unit) do
    case unit do
      "each" -> {:ok, :each}
      "gram" -> {:ok, :gram}
      "kilogram" -> {:ok, :kilogram}
      "millilitre" -> {:ok, :millilitre}
      "litre" -> {:ok, :litre}
      _ -> {:error, :invalid_unit}
    end
  end

  defp format_unit(:each), do: " each"
  defp format_unit(:gram), do: " g"
  defp format_unit(:kilogram), do: " kg"
  defp format_unit(:millilitre), do: " ml"
  defp format_unit(:litre), do: " L"

  defp assign_item_form(socket, params \\ nil) do
    params =
      params ||
        %{
          "item_name" => "",
          "quantity" => "1",
          "unit" => "each"
        }

    assign(
      socket,
      :item_form,
      to_form(params, as: :shopping_item)
    )
  end

  defp assign_chat_form(socket, params \\ %{"message" => ""}) do
    assign(
      socket,
      :chat_form,
      to_form(params, as: :chat)
    )
  end

  # Commands handled locally, without a round-trip through the agent/LLM.
  defp chat_command(content) do
    case String.downcase(content) do
      "clear list" -> :clear_list
      _ -> nil
    end
  end

  defp run_chat_command(socket, content, :clear_list) do
    user_message = Message.new(:user, content)

    socket
    |> assign(:messages, socket.assigns.messages ++ [user_message])
    |> assign(:shopping_list, ShoppingList.new())
    |> prune_search_results()
    |> assign(:foodplus_selections, %{})
    |> assign(:foodplus_results, %{})
    |> assign(:naivas_selections, %{})
    |> assign(:naivas_results, %{})
    |> assign(:quickmart_selections, %{})
    |> assign(:quickmart_results, %{})
    |> assign(:carrefour_selections, %{})
    |> assign(:carrefour_results, %{})
    |> append_assistant_message("Your shopping list has been cleared.")
    |> assign(:agent_status, :idle)
    |> assign_chat_form()
  end
end
