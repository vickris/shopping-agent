defmodule DealAgent.Delivery.BranchRoutingTest do
  use DealAgent.DataCase, async: false
  alias DealAgent.Delivery.{BranchRouting, Sessions}
  alias DealAgent.Dispatch.Branch

  defp branch(store, name, lat, lon, id) do
    Repo.insert!(
      Branch.changeset(%Branch{}, %{
        store: store,
        name: name,
        latitude: lat,
        longitude: lon,
        retailer_id: id
      })
    )
  end

  test "shortlists three nearby branches per supermarket without treating distance as coverage" do
    nearest = branch("quickmart", "Closest", -1.36, 36.92, "1")

    for {offset, id} <- [{0.01, "2"}, {0.02, "3"}, {0.03, "4"}],
        do: branch("quickmart", id, -1.36 + offset, 36.92, id)

    branch("quickmart", "Far away", -4.0, 39.6, "5")
    branch("naivas", "Other store", -1.36, 36.92, "1")
    candidates = BranchRouting.shortlist("quickmart", %{latitude: -1.36, longitude: 36.92})
    assert length(candidates) == 3
    assert hd(candidates).id == nearest.id
    assert hd(candidates).distance_km == 0

    assert BranchRouting.verify(candidates, %{"label" => "Closest"}) == %{
             "status" => "branch_unknown"
           }

    assert %{"status" => "matched", "catalogue_branch_id" => id} =
             BranchRouting.verify(candidates, %{"branch_id" => "1"})

    assert id == nearest.id
    assert BranchRouting.accept_branch(nearest, %{"branch_id" => "5"}) == nil
    assert BranchRouting.accept_branch(nearest, %{"branch_id" => "1"}) == nearest

    assert %{"status" => "outside_shortlist"} =
             BranchRouting.verify(candidates, %{"branch_id" => "5", "branch" => "Closest"})

    assert [] == BranchRouting.shortlist("foodplus", %{latitude: -1.36, longitude: 36.92})
  end

  test "retailer confirmation can select a less-near branch and keeps its identity for searches" do
    branch("quickmart", "Closest", -1.36, 36.92, "72")
    serving = branch("quickmart", "Nearby Quickmart", -1.37, 36.92, "73")

    assert {:ok, id} =
             Sessions.start(self(), "quickmart", "Near you", %{
               "latitude" => -1.36,
               "longitude" => 36.92
             })

    assert_receive {:delivery_event, ^id, %{"type" => "confirmed", "location" => location}}, 3000
    assert location["branch_id"] == "73"

    assert location["branch_verification"] == %{
             "status" => "matched",
             "catalogue_branch_id" => serving.id
           }

    assert {:ok, _} = Sessions.search(self(), id, "quickmart", "milk")
    assert :ok = Sessions.command(self(), id, "close")
  end

  test "physical locator IDs are not confused with online fulfillment IDs" do
    branch = branch("quickmart", "Quickmart Syokimau", -1.36, 36.92, "bidco:syokimau")
    candidates = BranchRouting.shortlist("quickmart", %{latitude: -1.36, longitude: 36.92})
    location = %{"branch_id" => "73", "branch" => "Syokimau"}

    assert %{"status" => "matched", "catalogue_branch_id" => id} =
             BranchRouting.verify(candidates, location)

    assert id == branch.id
    assert BranchRouting.accept_branch(branch, location) == branch
  end
end
