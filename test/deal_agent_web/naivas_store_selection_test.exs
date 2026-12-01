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

  defp wait(fun, n \\ 100)
  defp wait(_, 0), do: flunk("Naivas setup did not finish")

  defp wait(fun, n) do
    unless fun.() do
      Process.sleep(20)
      wait(fun, n - 1)
    end
  end
end
