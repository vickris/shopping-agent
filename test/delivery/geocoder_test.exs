defmodule DealAgent.Delivery.GeocoderTest do
  use ExUnit.Case, async: false
  alias DealAgent.Delivery.Geocoder

  setup do
    old = Application.get_env(:deal_agent, :location_geocoder_request_options)

    :sys.replace_state(Geocoder, fn _ ->
      %{
        cache: %{},
        next_request: System.monotonic_time(:millisecond),
        pending: :queue.new(),
        timer: nil
      }
    end)

    on_exit(fn ->
      Application.put_env(:deal_agent, :location_geocoder_request_options, old || [])
    end)

    :ok
  end

  test "submitted searches identify the app, filter malformed points and reuse cached results" do
    parent = self()

    plug = fn conn ->
      conn = Plug.Conn.fetch_query_params(conn)
      assert conn.params["q"] == "Syokimau"
      assert conn.params["countrycodes"] == "ke"
      assert Plug.Conn.get_req_header(conn, "user-agent") |> hd() =~ "DealAgent"
      send(parent, :geocoder_requested)

      Req.Test.json(conn, [
        %{"display_name" => "Syokimau, Kenya", "lat" => "-1.36", "lon" => "36.92"},
        %{"display_name" => "Bad point", "lat" => "1000", "lon" => "36.92"},
        %{"display_name" => "", "lat" => "-1.36", "lon" => "36.92"}
      ])
    end

    Application.put_env(:deal_agent, :location_geocoder_request_options, plug: plug)

    assert {:ok, [%{label: "Syokimau, Kenya", latitude: -1.36, longitude: 36.92}]} =
             Geocoder.search("Syokimau")

    assert_receive :geocoder_requested
    assert {:ok, [_]} = Geocoder.search(" syokimau ")
    refute_receive :geocoder_requested
    assert {:error, :invalid_query} = Geocoder.search("ab")
    assert {:error, :invalid_query} = Geocoder.search(nil)
  end

  test "requests from different callers are paced across the whole application" do
    parent = self()

    Application.put_env(:deal_agent, :location_geocoder_request_options,
      plug: fn conn ->
        send(parent, {:requested_at, System.monotonic_time(:millisecond)})
        Req.Test.json(conn, [])
      end
    )

    tasks = for query <- ["Nairobi", "Syokimau"], do: Task.async(fn -> Geocoder.search(query) end)
    for task <- tasks, do: assert({:ok, []} = Task.await(task, 5000))
    assert_receive {:requested_at, first}
    assert_receive {:requested_at, second}
    assert second - first >= 1000
  end

  test "provider errors are recoverable and never become false location matches" do
    Application.put_env(:deal_agent, :location_geocoder_request_options,
      plug: fn conn -> Plug.Conn.send_resp(conn, 503, "unavailable") end
    )

    assert {:error, :search_unavailable} = Geocoder.search("Nairobi")
  end
end
