defmodule DealAgentWeb.RiderAPITest do
  use DealAgentWeb.ConnCase

  test "location endpoint authenticates the rider and validates coordinates", %{conn: conn} do
    assert post(conn, "/api/rider/location", %{latitude: -1.3, longitude: 36.8}).status == 401
    {:ok, rider} = DealAgent.Dispatch.create_rider(%{"name" => "Test"})
    conn = put_req_header(conn, "authorization", "Bearer " <> rider.token)
    assert post(conn, "/api/rider/location", %{latitude: -1.3, longitude: 36.8}).status == 200
    assert DealAgent.Dispatch.by_token(rider.token).latitude == -1.3

    assert post(
             recycle(conn) |> put_req_header("authorization", "Bearer " <> rider.token),
             "/api/rider/location",
             %{latitude: 200}
           ).status == 409
  end
end
