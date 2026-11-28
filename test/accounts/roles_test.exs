defmodule DealAgent.Accounts.RolesTest do
  use DealAgent.DataCase
  alias DealAgent.{Repo, Accounts.Customer, Accounts.Roles, Dispatch}

  test "new accounts are customers and only an existing admin can approve riders or grant admins" do
    customer = Repo.insert!(%Customer{phone: "+254700000001"})
    admin = Repo.insert!(%Customer{phone: "+254700000002", roles: ["customer", "admin"]})
    assert customer.roles == ["customer"]
    assert {:error, :forbidden} = Roles.manage(customer, customer.id, "grant_admin")
    assert {:error, :forbidden} = Roles.manage(customer, customer.id, "approve_rider")
    assert {:ok, pending} = Roles.apply_rider(customer)
    assert pending.rider_status == "pending"
    refute Roles.rider_for(pending)
    assert {:ok, approved} = Roles.manage(admin, customer.id, "approve_rider")
    assert "rider" in approved.roles
    rider = Roles.rider_for(approved)
    assert rider.customer_id == customer.id
    refute rider.available
    assert {:ok, _} = Dispatch.availability(rider, true)
    Repo.update!(Ecto.Changeset.change(approved, roles: ["customer"]))
    refute Dispatch.by_token(rider.token)
    assert {:error, :forbidden} = Dispatch.availability(rider, true)
    assert {:ok, elevated} = Roles.manage(admin, customer.id, "grant_admin")
    assert "admin" in elevated.roles
    # A stale struct must not retain privileges after removal in the database.
    Repo.update!(Ecto.Changeset.change(admin, roles: ["customer"]))
    assert {:error, :forbidden} = Roles.manage(admin, customer.id, "grant_admin")
  end
end
