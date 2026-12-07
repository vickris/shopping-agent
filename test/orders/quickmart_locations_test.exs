defmodule DealAgent.QuickmartLocationsTest do
  use DealAgent.DataCase
  alias DealAgent.Dispatch.{QuickmartLocations, Catalogue, Matching}

  setup do
    Application.put_env(:deal_agent, :quickmart_locator_req_options, plug: {Req.Test, __MODULE__})
    on_exit(fn -> Application.delete_env(:deal_agent, :quickmart_locator_req_options) end)
    :ok
  end

  test "saves published Quickmart coordinates idempotently for offline nearest-store lookup" do
    html =
      ~s(<div class="store-child verified" data-lat="-1.36" data-lng="36.92"><span>Quickmart Syokimau</span></div><div class="store-child verified" data-lat="-1.3" data-lng="36.8"><span>Carrefour Other</span></div><div class="store-child verified" data-lat="" data-lng=""><span>Quickmart Invalid</span></div>)

    Req.Test.expect(__MODULE__, 3, fn conn -> Plug.Conn.send_resp(conn, 200, html) end)
    for _ <- 1..2, do: assert({:ok, %{saved: 1, rejected: 0}} = QuickmartLocations.refresh())
    assert [branch] = Matching.branches("quickmart")
    assert branch.latitude == -1.36
    assert branch.source_url == "https://shop.bidcoafrica.com/pages/store-locator"
    assert Catalogue.find("quickmart", "Syokimau").id == branch.id

    assert [%{id: id}] =
             DealAgent.Delivery.BranchRouting.shortlist("quickmart", %{
               latitude: -1.36,
               longitude: 36.92
             })

    assert id == branch.id

    assert {:ok, learned} =
             Catalogue.remember("quickmart", %{
               "name" => "Quickmart Syokimau",
               "retailer_id" => "73",
               "latitude" => -1.36,
               "longitude" => 36.92
             })

    assert learned.id == branch.id
    assert {:ok, %{saved: 1}} = QuickmartLocations.refresh()
    assert Catalogue.find("quickmart", "Syokimau").retailer_id == "73"
  end

  test "unavailable source leaves the catalogue unchanged" do
    Req.Test.expect(__MODULE__, fn conn -> Plug.Conn.send_resp(conn, 503, "Unavailable") end)
    assert {:error, :quickmart_locator_unavailable} = QuickmartLocations.refresh()
    assert Matching.branches("quickmart") == []
  end
end
