defmodule DealAgentWeb.AccountRolesTest do
  use DealAgentWeb.ConnCase, async: false
  import Phoenix.LiveViewTest

  test "customer cannot access admin tools, can apply and needs approval for rider dashboard", %{
    conn: conn
  } do
    {conn, customer} = log_in_customer(conn)
    assert {:error, {:redirect, %{to: "/account/orders"}}} = live(conn, "/admin/users")
    assert {:error, {:redirect, %{to: "/rider/register"}}} = live(conn, "/rider/dashboard")
    {:ok, view, _} = live(conn, "/rider/register")
    view |> element("button[phx-click='apply']") |> render_click()
    assert render(view) =~ "awaiting administrator approval"
    admin = DealAgent.Repo.insert!(%DealAgent.Accounts.Customer{roles: ["customer", "admin"]})
    {:ok, _} = DealAgent.Accounts.Roles.manage(admin, customer.id, "approve_rider")
    assert {:ok, _, _} = live(conn, "/rider/dashboard")
  end

  test "admin uses shared login for role management and operations", %{conn: conn} do
    {conn, _} = log_in_customer(conn, %{roles: ["customer", "admin"]})
    {:ok, _, html} = live(conn, "/admin/users")
    assert html =~ "Users and rider approvals"
    assert {:ok, _, _} = live(conn, "/operations")
  end
end
