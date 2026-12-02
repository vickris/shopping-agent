defmodule DealAgent.CarrefourLocationsTest do
  use DealAgent.DataCase
  alias DealAgent.Dispatch.{CarrefourLocations, Catalogue, Matching}

  @html ~s(<div class="store-child verified" data-lat="-1.302137" data-lng="36.825623"><span>Carrefour Mega Stores</span></div><div class="store-child verified" data-lat="-1.3" data-lng="36.8"><span>Quickmart Test</span></div><div class="store-child verified" data-lat="" data-lng=""><span>Carrefour Missing</span></div>)

  setup do
    Application.put_env(:deal_agent, :carrefour_locator_req_options, plug: {Req.Test, __MODULE__})
    on_exit(fn -> Application.delete_env(:deal_agent, :carrefour_locator_req_options) end)
    :ok
  end

  test "sync saves only explicitly published Carrefour pickup points with source provenance" do
    Req.Test.expect(__MODULE__, 2, fn conn ->
      assert conn.host == "shop.bidcoafrica.com"
      Plug.Conn.send_resp(conn, 200, @html)
    end)

    assert {:ok, %{saved: 1, rejected: 0}} = CarrefourLocations.refresh()
    assert {:ok, %{saved: 1, rejected: 0}} = CarrefourLocations.refresh()
    assert [branch] = Matching.branches("carrefour")
    assert branch.latitude == -1.302137
    assert branch.longitude == 36.825623
    assert branch.source_url == "https://shop.bidcoafrica.com/pages/store-locator"
    assert Catalogue.find("carrefour", "Mega Stores").id == branch.id
    refute Catalogue.find("carrefour", "Customer delivery address")
  end

  test "unavailable source does not create pickup points" do
    Req.Test.expect(__MODULE__, fn conn -> Plug.Conn.send_resp(conn, 503, "Unavailable") end)
    assert {:error, :carrefour_locator_unavailable} = CarrefourLocations.refresh()
    assert Matching.branches("carrefour") == []
  end
end
