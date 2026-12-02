defmodule DealAgentWeb.CustomerHistoryTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias DealAgent.Orders

  defp plan,
    do: %{
      store: "carrefour",
      products: [
        %{
          id: "milk-1",
          name: "Milk",
          query: "milk",
          packs: 2,
          expected_price: "100",
          url: "https://www.carrefour.ke/milk/p/milk-1"
        }
      ],
      selected_count: 1,
      skipped_count: 0,
      estimated_total: "200"
    }

  defp attrs,
    do: %{
      "request_key" => Ecto.UUID.generate(),
      "customer_name" => "Customer",
      "phone" => "0712345678",
      "address" => "Local test address"
    }

  test "history and original amounts are visible only to the ordering customer", %{conn: conn} do
    {owner_conn, owner} = log_in_customer(conn)
    {other_conn, _} = log_in_customer(conn)
    {:ok, order} = Orders.place_for(owner, plan(), attrs())
    {:ok, _, html} = live(owner_conn, "/account/orders")
    assert html =~ "2 × Milk"
    assert html =~ "200.00"
    {:ok, details, _} = live(owner_conn, "/account/orders/#{order.id}")
    assert has_element?(details, "#original-order", "KES 200.00")
    assert render(details) =~ "Local test address"
    {:ok, _, other_html} = live(other_conn, "/account/orders")
    refute other_html =~ "2 × Milk"

    assert {:error, {:redirect, %{to: "/account/orders"}}} =
             live(other_conn, "/account/orders/#{order.id}")

    token = Phoenix.Token.sign(DealAgentWeb.Endpoint, "customer-order", order.id)
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, "/orders/#{token}")
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(other_conn, "/orders/#{token}")
  end

  test "pending counter approval is easy to find from the order summary", %{conn: conn} do
    {conn, owner} = log_in_customer(conn)
    {:ok, order} = Orders.place_for(owner, plan(), attrs())

    order
    |> Ecto.Changeset.change(status: "at_counter", actual_total: Decimal.new("200"))
    |> DealAgent.Repo.update!()

    {:ok, history, _} = live(conn, "/account/orders")

    assert has_element?(
             history,
             "#history-order-#{order.id} a[href='/account/orders/#{order.id}#counter-approval']",
             "Review and approve counter total"
           )

    {:ok, details, _} = live(conn, "/account/orders/#{order.id}")
    details |> element("#counter-approval", "Approve counter total of KES 200") |> render_click()
    assert Orders.get(order.id).counter_approved
    {:ok, updated, _} = live(conn, "/account/orders")
    refute has_element?(updated, "a[href='/account/orders/#{order.id}#counter-approval']")
    assert has_element?(updated, "#history-order-#{order.id}", "approved")
  end

  test "sign-in preserves the frozen guest basket and attaches the new order to the account", %{
    conn: conn
  } do
    token = Orders.save_draft(plan())
    {:ok, guest, _} = live(conn, "/resume-order/#{token}")
    refute has_element?(guest, "#place-order-form")
    assert has_element?(guest, "#order-review", "200")
    assert render_click(guest, "place-order", %{"order" => attrs()}) =~ "Sign in and review"
    assert Orders.list() == []
    {signed_conn, customer} = log_in_customer(conn)
    {:ok, signed, _} = live(signed_conn, "/resume-order/#{token}")

    result =
      signed
      |> form("#place-order-form",
        order: %{customer_name: "Customer", phone: "0712345678", address: "Local test address"}
      )
      |> render_submit()

    {:error, {:redirect, %{to: path}}} = result
    {:ok, details, _} = live(signed_conn, path)
    assert has_element?(details, "#original-order", "2 × Milk")
    assert [order] = Orders.list_for_customer(customer.id)
    assert Decimal.equal?(order.estimated_total, 200)
    # Returning to the same saved basket must not duplicate an already placed order.
    {:ok, resumed, _} = live(signed_conn, "/resume-order/#{token}")

    resumed
    |> form("#place-order-form",
      order: %{customer_name: "Customer", phone: "0712345678", address: "Local test address"}
    )
    |> render_submit()

    assert length(Orders.list_for_customer(customer.id)) == 1
  end

  test "an already-open order cannot be changed using a revoked session", %{conn: conn} do
    {conn, customer} = log_in_customer(conn)
    {:ok, order} = Orders.place_for(customer, plan(), attrs())
    {:ok, view, _} = live(conn, "/account/orders/#{order.id}")
    DealAgent.Accounts.delete_session(get_session(conn, :customer_token))
    assert {:error, {:redirect, %{to: "/sign-in"}}} = render_click(view, "cancel", %{})
    assert Orders.get(order.id).status == "awaiting_rider"
  end
end
