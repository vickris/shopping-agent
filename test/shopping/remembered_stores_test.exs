defmodule DealAgent.Delivery.RememberedStoresTest do
  use DealAgent.DataCase, async: true
  alias DealAgent.Delivery.RememberedStores
  alias DealAgent.Dispatch.Branch

  test "restores only known stores and never trusts browser session or delivery claims" do
    profiles =
      RememberedStores.restore(%{
        "quickmart" => %{
          "label" => "Quickmart Syokimau",
          "id" => "old-session",
          "status" => "confirmed",
          "branch_id" => "retailer-id"
        },
        "unknown" => %{"label" => "Unknown store"},
        "naivas" => %{"label" => String.duplicate("x", 201)}
      })

    assert Map.keys(profiles) == ["quickmart"]
    assert profiles["quickmart"].status == "remembered"
    assert profiles["quickmart"].id == nil
    assert profiles["quickmart"].branch_id == nil
    assert profiles["quickmart"].pickup_branch_id == nil
    assert RememberedStores.restore("invalid") == %{}
  end

  test "pickup branches must exist locally and belong to the selected supermarket" do
    branch =
      Repo.insert!(%Branch{
        store: "quickmart",
        name: "Quickmart Syokimau",
        latitude: -1.36,
        longitude: 36.92
      })

    profiles =
      RememberedStores.restore(%{
        "quickmart" => %{"label" => "Selected store", "pickup_branch_id" => branch.id},
        "naivas" => %{"label" => "Another store", "pickup_branch_id" => branch.id}
      })

    assert profiles["quickmart"].pickup_branch_id == branch.id
    assert profiles["quickmart"].branch == branch.name
    assert profiles["naivas"].pickup_branch_id == nil
  end

  test "snapshots exclude ephemeral IDs and only retain store preferences" do
    snapshot =
      RememberedStores.snapshot(%{
        "carrefour" => %{
          status: "confirmed",
          id: "private-session",
          label: "Carrefour",
          area: "Area",
          branch: "Branch",
          pickup_branch_id: nil
        },
        "naivas" => %{status: "opening", label: nil}
      })

    assert snapshot == %{
             "carrefour" => %{label: "Carrefour", branch: "Branch", pickup_branch_id: nil}
           }
  end
end
