defmodule DealAgent.NaivasLocationsTest do
  use DealAgent.DataCase
  alias DealAgent.Dispatch.{Catalogue, Matching, NaivasLocations}

  setup do
    Application.put_env(:deal_agent, :naivas_locator_req_options, plug: {Req.Test, __MODULE__})
    on_exit(fn -> Application.delete_env(:deal_agent, :naivas_locator_req_options) end)
    :ok
  end

  defp records do
    %{
      "success" => true,
      "data" => [
        %{
          "id" => "26",
          "store_name" => "Gateway",
          "latitude" => "-1.36366800",
          "longitude" => "36.91214300"
        },
        %{
          "id" => "35",
          "store_name" => "Aga Khan Walk",
          "latitude" => "-1.28693100",
          "longitude" => "36.82527900"
        }
      ]
    }
  end

  test "official locator sync saves coordinates and resolves confirmed storefront aliases" do
    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.host == "corporate.naivas.info"
      Plug.Conn.send_resp(conn, 200, ~s(var store_locator_ajax = {"nonce":"public-nonce"};))
    end)

    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == "/wp-admin/admin-ajax.php"
      Req.Test.json(conn, records())
    end)

    assert {:ok, %{saved: 2, rejected: 0}} = NaivasLocations.refresh()
    branch = NaivasLocations.resolve("GATEWAY MALL SYOKIMAU NAIVAS")
    assert branch.name == "Gateway"
    assert branch.latitude == -1.363668
    assert branch.longitude == 36.912143
    assert branch.source_url == "https://corporate.naivas.info/"
    assert branch.retailer_id == "locator:26"
    assert Catalogue.find("naivas", "Naivas Supermarket Aga Khan Walk")
    assert length(Matching.branches("naivas")) == 2
    refute Catalogue.find("naivas", "Gateway another town")
  end

  test "confirming an uncatalogued Naivas branch triggers the official import automatically" do
    key = {NaivasLocations, :last_refresh}
    previous = :persistent_term.get(key, :missing)
    :persistent_term.erase(key)

    on_exit(fn ->
      if previous == :missing,
        do: :persistent_term.erase(key),
        else: :persistent_term.put(key, previous)
    end)

    Req.Test.expect(__MODULE__, fn conn ->
      Plug.Conn.send_resp(conn, 200, ~s(var store_locator_ajax = {"nonce":"public-nonce"};))
    end)

    Req.Test.expect(__MODULE__, fn conn -> Req.Test.json(conn, records()) end)

    assert %{name: "Gateway", latitude: -1.363668} =
             NaivasLocations.resolve("GATEWAY MALL SYOKIMAU NAIVAS")

    assert length(Matching.branches("naivas")) == 2
  end

  test "aliases reuse an existing branch without changing operations curated coordinates" do
    {:ok, existing} =
      Matching.create_branch(%{
        "store" => "naivas",
        "name" => "GATEWAY MALL SYOKIMAU NAIVAS",
        "latitude" => -1.36,
        "longitude" => 36.91
      })

    {:ok, [gateway | _]} = NaivasLocations.records(records())
    assert {:ok, saved} = Catalogue.remember("naivas", gateway)
    assert saved.id == existing.id
    assert saved.latitude == existing.latitude
    assert Catalogue.find("naivas", "Gateway").id == existing.id
    assert length(Matching.branches("naivas")) == 1
  end

  test "unavailable locator and malformed records do not populate the catalogue" do
    Req.Test.expect(__MODULE__, fn conn -> Plug.Conn.send_resp(conn, 503, "Unavailable") end)
    assert {:error, :naivas_locator_unavailable} = NaivasLocations.refresh()

    assert {:error, :invalid_locator} =
             NaivasLocations.records(%{
               "success" => true,
               "data" => [
                 %{"id" => "26", "store_name" => "Gateway", "latitude" => "", "longitude" => "36"}
               ]
             })

    assert Matching.branches("naivas") == []
  end
end
