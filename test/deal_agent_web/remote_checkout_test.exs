defmodule DealAgentWeb.RemoteCheckoutTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest

  defmodule OldPriceClient do
    def search(query) do
      {:ok, products} = DealAgent.Supermarkets.Naivas.MockClient.search(query)
      {:ok, Enum.map(products, &Map.update!(&1, :price, fn price -> Decimal.add(price, 1) end))}
    end
  end

  setup do
    keys = [
      :remote_checkout_enabled,
      :local_browser_enabled,
      :require_delivery_location,
      :browser_checkout_enabled,
      :local_helper_enabled,
      :naivas_search_options
    ]

    old = Map.new(keys, &{&1, Application.get_env(:deal_agent, &1)})
    Application.put_env(:deal_agent, :remote_checkout_enabled, true)
    Application.put_env(:deal_agent, :local_helper_enabled, true)
    Application.put_env(:deal_agent, :browser_checkout_enabled, true)
    Application.put_env(:deal_agent, :local_browser_enabled, false)
    Application.put_env(:deal_agent, :require_delivery_location, true)

    on_exit(fn ->
      for {key, value} <- old do
        if is_nil(value),
          do: Application.delete_env(:deal_agent, key),
          else: Application.put_env(:deal_agent, key, value)
      end
    end)

    :ok
  end

  test "Naivas address can be saved in app without geolocation or a separate browser window", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/")
    assert has_element?(view, "#naivas-address-setup button", "Set Naivas delivery address")
    view |> element("#naivas-address-setup button") |> render_click()
    wait_until(fn -> has_element?(view, "#private-checkout", "Naivas delivery address") end)
    refute has_element?(view, "#private-checkout", "Private Naivas checkout")
    view |> element("#private-checkout button[phx-value-action='confirm']") |> render_click()
    wait_until(fn -> has_element?(view, "#naivas-delivery", "Location confirmed") end)
    refute has_element?(view, "#private-checkout")
  end

  defp wait_until(check, attempts \\ 150)
  defp wait_until(_, 0), do: flunk("remote checkout did not reach expected state")

  defp wait_until(check, attempts) do
    unless check.() do
      Process.sleep(10)
      wait_until(check, attempts - 1)
    end
  end
end
