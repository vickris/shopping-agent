defmodule DealAgentWeb.BrowserCheckoutTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest

  for flag <- [:browser_checkout_enabled, :local_helper_enabled, :remote_checkout_enabled] do
    @flag flag
    test "legacy #{flag} configuration still uses rider ordering", %{conn: conn} do
      old = Application.get_env(:deal_agent, @flag)
      Application.put_env(:deal_agent, @flag, true)

      on_exit(fn ->
        if is_nil(old),
          do: Application.delete_env(:deal_agent, @flag),
          else: Application.put_env(:deal_agent, @flag, old)
      end)

      {:ok, view, _} = live(conn, "/")
      view |> form("#chat-form", chat: %{message: "2 litres of milk"}) |> render_submit()
      render_async(view, 2000)
      render_async(view, 2000)

      view
      |> element("[phx-click='select-product'][phx-value-product-id='milk-1']")
      |> render_click()

      view |> element("#carrefour-total button", "Place order") |> render_click()
      assert has_element?(view, "#order-review")
      refute has_element?(view, "#carrefour-browser-checkout")
      refute has_element?(view, "#carrefour-cart-status")
    end
  end
end
