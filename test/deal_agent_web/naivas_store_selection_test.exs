defmodule DealAgentWeb.NaivasStoreSelectionTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest

  test "explicit Naivas store setup survives a later browser location update", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    refute has_element?(view, "#naivas-store-setup")
    assert has_element?(view, "#store-settings-panel[hidden]")
    view |> element("#open-store-settings") |> render_click()
    refute has_element?(view, "#store-settings-panel[hidden]")
    assert has_element?(view, "#open-store-settings[aria-expanded='true']")
    view |> element("#naivas-delivery button[phx-click='naivas-store']") |> render_click()

    wait(fn ->
      has_element?(
        view,
        "#naivas-delivery button[phx-click='delivery-window'][phx-value-action='confirm']"
      )
    end)

    view
    |> element("#naivas-delivery button[phx-click='delivery-window'][phx-value-action='confirm']")
    |> render_click()

    wait(fn -> has_element?(view, "#naivas-delivery", "Location confirmed") end)

    assert has_element?(view, "#naivas-delivery", "Naivas pickup store confirmed")
    refute has_element?(view, "#store-settings-panel[hidden]")

    render_hook(view, "location-detected", %{
      "latitude" => -1.3,
      "longitude" => 36.8,
      "accuracy" => 50
    })

    assert has_element?(view, "#naivas-delivery", "Location confirmed")
    refute has_element?(view, "#store-settings-panel[hidden]")
    view |> element("#open-store-settings") |> render_click()
    refute has_element?(view, "#store-settings-panel[hidden]")
    view |> element("button[phx-click='close-store-settings']") |> render_click()
    assert has_element?(view, "#store-settings-panel[hidden]")
    assert has_element?(view, "#open-store-settings[aria-expanded='false']")
  end

  test "saved Naivas stores survive a new visit and are reverified before reuse", %{conn: conn} do
    {conn, user} = log_in_customer(conn)
    alias DealAgent.Accounts.StorePreferences
    assert {:ok, _} = StorePreferences.remember_naivas(user, "GATEWAY MALL SYOKIMAU NAIVAS")
    {:ok, view, _} = live(conn, "/")
    assert has_element?(view, "#saved-naivas-store option", "GATEWAY MALL SYOKIMAU NAIVAS")
    refute has_element?(view, "#naivas-delivery", "Location confirmed")

    assert render_submit(view, "saved-naivas-store", %{"branch" => "Someone else's saved branch"}) =~
             "Choose a Naivas store saved on your account"

    view
    |> form("form[phx-submit='saved-naivas-store']", branch: "GATEWAY MALL SYOKIMAU NAIVAS")
    |> render_submit()

    wait(fn -> has_element?(view, "#naivas-delivery", "Location confirmed") end)
    assert has_element?(view, "#naivas-delivery", "GATEWAY MALL SYOKIMAU NAIVAS")
    assert [branch] = DealAgent.Dispatch.Matching.branches("naivas")
    assert branch.name == "GATEWAY MALL SYOKIMAU NAIVAS"
    assert branch.latitude == -1.36
    assert branch.longitude == 36.92
    view |> form("#chat-form", chat: %{message: "1 litre of milk"}) |> render_submit()
    render_async(view, 2000)
    render_async(view, 2000)

    view
    |> element("[phx-click='select-product'][phx-value-product-id='naivas-milk']")
    |> render_click()

    view
    |> element("button[phx-click='review-order'][phx-value-store='naivas']")
    |> render_click()

    assert has_element?(view, "#automatic-pickup")
    refute has_element?(view, "select[name='order[branch_id]']")

    result =
      view
      |> form("#place-order-form",
        order: %{customer_name: "Chris", phone: "0700000000", address: "Test delivery address"}
      )
      |> render_submit()

    assert {:error, {:redirect, _}} = result
    assert [order] = DealAgent.Orders.list()
    assert order.branch_id == branch.id
    {:ok, fresh, _} = live(conn, "/")
    assert has_element?(fresh, "#saved-naivas-store option", "GATEWAY MALL SYOKIMAU NAIVAS")
    refute has_element?(fresh, "#naivas-delivery", "Location confirmed")
    {other_conn, other} = log_in_customer(build_conn())
    assert StorePreferences.naivas(other) == []
    {:ok, other_view, _} = live(other_conn, "/")
    refute has_element?(other_view, "#saved-naivas-store")
  end

  test "Naivas preference cache keeps five recent distinct stores", %{conn: conn} do
    {_, user} = log_in_customer(conn)
    alias DealAgent.Accounts.StorePreferences
    for n <- 1..6, do: StorePreferences.remember_naivas(user, "Branch #{n}")

    assert StorePreferences.naivas(user) == [
             "Branch 6",
             "Branch 5",
             "Branch 4",
             "Branch 3",
             "Branch 2"
           ]

    StorePreferences.remember_naivas(user, "Branch 3")

    assert StorePreferences.naivas(user) == [
             "Branch 3",
             "Branch 6",
             "Branch 5",
             "Branch 4",
             "Branch 2"
           ]
  end

  defp wait(fun, n \\ 100)
  defp wait(_, 0), do: flunk("Naivas setup did not finish")

  defp wait(fun, n) do
    unless fun.() do
      Process.sleep(20)
      wait(fun, n - 1)
    end
  end
end
