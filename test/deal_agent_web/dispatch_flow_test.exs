defmodule DealAgentWeb.DispatchFlowTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias DealAgent.{Orders, Dispatch}

  test "rider claims order and customer tracking reflects delivery progress", %{conn: conn} do
    {:ok, order} =
      Orders.place(
        %{
          store: "naivas",
          products: [%{name: "Milk", packs: 1, expected_price: "100"}],
          estimated_total: "100"
        },
        %{
          "request_key" => Ecto.UUID.generate(),
          "customer_name" => "Chris",
          "phone" => "0700000000",
          "address" => "Nairobi home"
        }
      )

    {:ok, rider} = Dispatch.create_rider(%{"name" => "Alice"})
    {:ok, view, _} = live(conn, "/rider/#{rider.token}")
    refute render(view) =~ "Nairobi home"
    view |> element("#rider-availability") |> render_click()
    view |> element("button[phx-click='accept']") |> render_click()
    assert render(view) =~ "Nairobi home"
    view |> element("button[phx-value-status='shopping']") |> render_click()

    assert has_element?(view, "form[phx-submit='advance'] button[disabled]")
    assert render(view) =~ "mark every purchased item collected"

    assert render_submit(view, "advance", %{
             "order_id" => order.id,
             "status" => "at_counter",
             "actual_total" => "110"
           }) =~ "Before requesting the counter total"

    assert Orders.get(order.id).status == "shopping"

    view
    |> form("form[phx-submit='item']", name: "Alternative milk", price: "110")
    |> render_submit()

    token = Phoenix.Token.sign(DealAgentWeb.Endpoint, "customer-order", order.id)
    {:ok, customer, _} = live(conn, "/orders/#{token}")
    assert render(customer) =~ "Alternative milk"
    customer |> element("button[phx-value-decision='approve']") |> render_click()
    send(view.pid, :refresh)
    render(view)
    view |> element("button[phx-value-action='collect']") |> render_click()

    refute has_element?(view, "form[phx-submit='advance'] button[disabled]")

    assert has_element?(
             view,
             "#rider-basket-totals-#{order.id}",
             "Current basket subtotal: KES 110.00"
           )

    assert has_element?(
             view,
             "#rider-basket-totals-#{order.id}",
             "Collected subtotal: KES 110.00"
           )

    assert render_submit(view, "advance", %{
             "order_id" => order.id,
             "status" => "at_counter",
             "actual_total" => "-1"
           }) =~ "Enter a valid counter total"

    assert Orders.get(order.id).status == "shopping"
    assert has_element?(view, "input#counter-total-#{order.id}[readonly][value='110.00']")
    view |> form("form[phx-submit='advance']", %{}) |> render_submit()
    token = Phoenix.Token.sign(DealAgentWeb.Endpoint, "customer-order", order.id)
    {:ok, tracking, _} = live(conn, "/orders/#{token}")
    assert has_element?(tracking, "#order-status", "At counter")
    assert render(tracking) =~ "110"

    assert has_element?(
             tracking,
             "#current-basket-subtotal",
             "Current basket subtotal: KES 110.00"
           )

    assert view |> element("button[phx-value-status='out_for_delivery']") |> render_click() =~
             "Wait for the customer to approve the counter total"

    assert Orders.get(order.id).status == "at_counter"
    tracking |> element("button[phx-click='approve-counter']") |> render_click()
    view |> element("button[phx-value-status='out_for_delivery']") |> render_click()

    assert render_hook(tracking, "delivery-destination", %{
             "latitude" => -1.3,
             "longitude" => 36.8,
             "accuracy" => 10
           }) =~ "Delivery point confirmed"

    assert Orders.get(order.id).delivery_latitude == -1.3

    render_hook(view, "rider-delivery-location", %{
      "latitude" => -1.31,
      "longitude" => 36.8,
      "accuracy" => 10
    })

    send(tracking.pid, :refresh)
    assert render(tracking) =~ "Rider is approximately 1.1 km away"
    assert has_element?(tracking, "[phx-hook='DeliveryCountdown']")
    render_hook(view, "rider-delivery-stop", %{})
    send(tracking.pid, :refresh)
    assert render(tracking) =~ "Waiting for your rider to share a live delivery location"
    refute has_element?(tracking, "[phx-hook='DeliveryCountdown']")

    render_hook(view, "rider-delivery-location", %{
      "latitude" => -1.31,
      "longitude" => 36.8,
      "accuracy" => 10
    })

    rider = Dispatch.by_token(rider.token)

    DealAgent.Repo.update!(
      Ecto.Changeset.change(rider,
        location_updated_at: DateTime.add(DateTime.utc_now() |> DateTime.truncate(:second), -121)
      )
    )

    send(tracking.pid, :refresh)
    assert render(tracking) =~ "Live tracking is reconnecting"
    refute has_element?(tracking, "[phx-hook='DeliveryCountdown']")
    view |> element("button[phx-value-status='delivered']") |> render_click()
    send(tracking.pid, :refresh)
    assert render(tracking) =~ "Your delivery is complete"
    refute has_element?(tracking, "[phx-hook='DeliveryCountdown']")
    assert Orders.get(order.id).status == "delivered"
  end

  test "operations fails closed without credentials", %{conn: conn} do
    previous = System.get_env("OPERATIONS_PASSWORD")
    System.delete_env("OPERATIONS_PASSWORD")
    on_exit(fn -> if previous, do: System.put_env("OPERATIONS_PASSWORD", previous) end)
    assert get(conn, "/operations").status == 503
  end

  test "operations requires credentials and can register a rider", %{conn: conn} do
    old = Map.new(~w(OPERATIONS_USER OPERATIONS_PASSWORD), &{&1, System.get_env(&1)})
    System.put_env("OPERATIONS_USER", "dispatcher")
    System.put_env("OPERATIONS_PASSWORD", "test-only-password")

    on_exit(fn ->
      for {k, v} <- old, do: if(v, do: System.put_env(k, v), else: System.delete_env(k))
    end)

    assert get(conn, "/operations").status == 401

    conn =
      put_req_header(
        conn,
        "authorization",
        Plug.BasicAuth.encode_basic_auth("dispatcher", "test-only-password")
      )

    {:ok, view, _} = live(conn, "/operations")
    view |> form("#create-rider", rider: %{name: "Alice"}) |> render_submit()
    assert render(view) =~ "Private rider board"
    assert [%{name: "Alice"}] = Dispatch.riders()
  end
end
