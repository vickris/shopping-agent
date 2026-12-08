defmodule DealAgentWeb.LocationPickerTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest

  test "the picker mounts without automatically requesting device location", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    assert has_element?(view, "#location-picker[phx-hook=LocationPicker]")
    assert has_element?(view, "[data-location-query][type=search]")
    assert has_element?(view, "[data-confirm-location][disabled]")
    refute has_element?(view, "[data-auto-location]")
  end

  test "a confirmed pin drives store setup and is carried through to order review", %{conn: conn} do
    {conn, _} = log_in_customer(conn)
    {:ok, view, _} = live(conn, "/")

    render_hook(view, "confirm-location", %{
      coordinates: %{latitude: -1.36, longitude: 36.92, accuracy: 0},
      location_label: "Syokimau test entrance"
    })

    assert has_element?(view, "#selected-delivery-location", "Syokimau test entrance")
    render_hook(view, "location-detected", %{latitude: -1.28, longitude: 36.81, accuracy: 5})
    assert has_element?(view, "#selected-delivery-location", "Syokimau test entrance")
    view |> form("#chat-form", chat: %{message: "1 litre of milk"}) |> render_submit()
    render_async(view, 3000)
    render_async(view, 3000)
    # Previously discovered candidates remain usable as reference prices at this pin.
    for _ <- 1..10 do
      unless has_element?(
               view,
               ".carrefour-product:first-child button[phx-click='select-product']"
             ),
             do: Process.sleep(20)
    end

    view
    |> element(".carrefour-product:first-child button[phx-click='select-product']")
    |> render_click()

    view
    |> element("button[phx-click='review-order'][phx-value-store='carrefour']")
    |> render_click()

    assert has_element?(view, "#order-selected-location", "Syokimau test entrance")

    assert has_element?(
             view,
             "#place-order-form textarea[name='order[address]']",
             "Syokimau test entrance"
           )
  end

  test "invalid pin input cannot replace the selected location", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")

    render_hook(view, "confirm-location", %{
      coordinates: %{latitude: 1000, longitude: 36.92},
      location_label: "Invalid"
    })

    refute has_element?(view, "#selected-delivery-location")
  end

  test "remembered stores restore without opening retailer browsers and stay unverified", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/")

    render_hook(view, "restore-location", %{
      coordinates: %{latitude: -1.36, longitude: 36.92, accuracy: 0},
      location_label: "Saved home",
      stores:
        Map.new(
          ~w(carrefour quickmart naivas foodplus),
          &{&1, %{label: "Saved #{&1} store", id: "untrusted-session", status: "confirmed"}}
        )
    })

    assert has_element?(view, "#store-readiness[data-state=remembered]")

    for store <- ~w(carrefour quickmart naivas foodplus) do
      assert has_element?(view, "##{store}-delivery", "Saved #{store} store")
      assert has_element?(view, "##{store}-delivery", "Remembered store · delivery unconfirmed")
    end

    sessions = :sys.get_state(DealAgent.Delivery.Sessions)
    refute Enum.any?(sessions, fn {_, session} -> session.owner == view.pid end)
    view |> element("#open-store-settings") |> render_click()
    view |> element("#quickmart-delivery [phx-click='verify-store-location']") |> render_click()

    assert Enum.any?(:sys.get_state(DealAgent.Delivery.Sessions), fn {_, session} ->
             session.owner == view.pid and session.store == "quickmart"
           end)
  end

  test "restoring a saved pin initializes stores and never replaces a newer selection", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/")

    saved = %{
      coordinates: %{latitude: -1.36, longitude: 36.92, accuracy: 0},
      location_label: "Saved Syokimau entrance"
    }

    render_hook(view, "restore-location", saved)
    assert has_element?(view, "#selected-delivery-location", "Saved Syokimau entrance")

    sessions =
      :sys.get_state(DealAgent.Delivery.Sessions)
      |> Map.filter(fn {_, session} -> session.owner == view.pid end)

    render_hook(view, "restore-location", saved)

    current =
      :sys.get_state(DealAgent.Delivery.Sessions)
      |> Map.filter(fn {_, session} -> session.owner == view.pid end)

    assert Map.keys(current) == Map.keys(sessions)

    render_hook(view, "restore-location", %{
      coordinates: %{latitude: -1.28, longitude: 36.81},
      location_label: "Stale cached pin"
    })

    assert has_element?(view, "#selected-delivery-location", "Saved Syokimau entrance")
    refute has_element?(view, "#selected-delivery-location", "Stale cached pin")
  end

  test "a pin restored by the server can still recover matching browser store choices" do
    point = %{latitude: -1.36, longitude: 36.92, accuracy: 0}

    socket = %Phoenix.LiveView.Socket{
      assigns: %{
        __changed__: %{},
        selected_location: %{coordinates: point, label: "Server-selected home"},
        delivery_sessions: %{}
      }
    }

    params = %{
      "coordinates" => Map.new(point, fn {key, value} -> {Atom.to_string(key), value} end),
      "location_label" => "Cached home",
      "stores" => %{"carrefour" => %{"label" => "Saved Carrefour"}}
    }

    assert {:reply, %{accepted: true}, restored} =
             DealAgentWeb.ShopperLive.handle_event("restore-location", params, socket)

    assert restored.assigns.delivery_sessions["carrefour"].status == "remembered"
    assert restored.assigns.selected_location.label == "Server-selected home"
    different = put_in(params, ["coordinates", "latitude"], -1.28)

    assert {:reply, _, unchanged} =
             DealAgentWeb.ShopperLive.handle_event("restore-location", different, socket)

    assert unchanged.assigns.delivery_sessions == %{}
    assert unchanged.assigns.selected_location == socket.assigns.selected_location
  end
end
