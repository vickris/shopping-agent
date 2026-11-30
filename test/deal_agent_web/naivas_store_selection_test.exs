defmodule DealAgentWeb.NaivasStoreSelectionTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest

  test "explicit Naivas store setup survives a later browser location update", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    view |> element("button[phx-click='naivas-store']") |> render_click()
    wait(fn -> has_element?(view, "#naivas-store-setup button[phx-click='delivery-window']") end)
    view |> element("#naivas-store-setup button[phx-click='delivery-window']") |> render_click()
    wait(fn -> has_element?(view, "#naivas-store-setup", "Selected Naivas location") end)

    assert has_element?(view, "#naivas-delivery", "Naivas pickup store confirmed")

    render_hook(view, "location-detected", %{
      "latitude" => -1.3,
      "longitude" => 36.8,
      "accuracy" => 50
    })

    assert has_element?(view, "#naivas-store-setup", "Selected Naivas location")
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
