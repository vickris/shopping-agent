defmodule DealAgent.Delivery.Geocoder do
  @moduledoc "Provider-aware place search and autocomplete with pacing and bounded caching."
  use GenServer
  alias DealAgent.Delivery.Coordinates

  def start_link(_), do: GenServer.start_link(__MODULE__, %{}, name: __MODULE__)

  def autocomplete_enabled?, do: is_binary(api_key()) and String.trim(api_key()) != ""
  defp api_key, do: Application.get_env(:deal_agent, :geoapify_api_key)

  def search(query) do
    if autocomplete_enabled?() do
      case lookup(query, :geoapify) do
        {:ok, _} = result -> result
        _ -> lookup(query, :submitted)
      end
    else
      lookup(query, :submitted)
    end
  end

  def suggest(query) do
    if autocomplete_enabled?(), do: lookup(query, :geoapify), else: {:error, :not_configured}
  end

  defp lookup(query, provider) when is_binary(query) do
    query = String.trim(query)

    if String.length(query) in 3..200 do
      ensure_started()
      GenServer.call(__MODULE__, {:search, query, provider}, 15_000)
    else
      {:error, :invalid_query}
    end
  catch
    :exit, _ -> {:error, :search_unavailable}
  end

  defp lookup(_, _), do: {:error, :invalid_query}

  defp ensure_started do
    if Process.whereis(__MODULE__) == nil do
      Supervisor.start_child(DealAgent.Supervisor, {__MODULE__, []})
    end
  end

  @impl true
  def init(_),
    do:
      {:ok,
       %{
         cache: %{},
         next_request: System.monotonic_time(:millisecond),
         pending: :queue.new(),
         timer: nil
       }}

  @impl true
  def handle_call({:search, query, provider}, from, state) do
    key = {provider, String.downcase(query)}
    now = System.monotonic_time(:millisecond)

    case state.cache[key] do
      {result, expires} when expires > now ->
        {:reply, {:ok, result}, state}

      _ ->
        if :queue.len(state.pending) >= 8 do
          {:reply, {:error, :busy}, state}
        else
          state = %{state | pending: :queue.in({from, query, key}, state.pending)}
          {:noreply, schedule(state)}
        end
    end
  end

  @impl true
  def handle_info(:search_next, state) do
    state = %{state | timer: nil}

    case :queue.out(state.pending) do
      {:empty, _} ->
        {:noreply, state}

      {{:value, {{caller, _} = from, query, key}}, rest} ->
        state = %{state | pending: rest}

        if Process.alive?(caller) do
          now = System.monotonic_time(:millisecond)

          {reply, cache} =
            case state.cache[key] do
              {result, expires} when expires > now ->
                {{:ok, result}, state.cache}

              _ ->
                result = fetch(query, elem(key, 0))

                cache =
                  case result do
                    {:ok, places} ->
                      ttl = if places == [], do: 300_000, else: 86_400_000

                      state.cache
                      |> Map.filter(fn {_, {_, expires}} -> expires > now end)
                      |> Map.put(key, {places, now + ttl})
                      |> trim_cache()

                    _ ->
                      state.cache
                  end

                {result, cache}
            end

          GenServer.reply(from, reply)
          # Pacing applies across all users, including unsuccessful requests.
          {:noreply,
           schedule(%{
             state
             | cache: cache,
               next_request: System.monotonic_time(:millisecond) + 1100
           })}
        else
          {:noreply, schedule(state)}
        end
    end
  end

  defp schedule(%{timer: nil} = state) do
    if :queue.is_empty(state.pending),
      do: state,
      else: %{
        state
        | timer:
            Process.send_after(
              self(),
              :search_next,
              max(0, state.next_request - System.monotonic_time(:millisecond))
            )
      }
  end

  defp schedule(state), do: state

  defp trim_cache(cache) when map_size(cache) <= 100, do: cache

  defp trim_cache(cache),
    do:
      cache
      |> Enum.sort_by(fn {_, {_, expires}} -> expires end, :desc)
      |> Enum.take(100)
      |> Map.new()

  defp fetch(query, :submitted) do
    options = [
      url:
        Application.get_env(
          :deal_agent,
          :location_geocoder_url,
          "https://nominatim.openstreetmap.org/search"
        ),
      params: [q: query, format: "jsonv2", countrycodes: "ke", limit: 5],
      headers: [
        {"user-agent",
         Application.get_env(
           :deal_agent,
           :location_geocoder_user_agent,
           "DealAgent/1.0 (submitted location search)"
         )}
      ],
      receive_timeout: 4000,
      connect_options: [timeout: 2000],
      retry: false
    ]

    case Req.get(
           Keyword.merge(
             options,
             Application.get_env(:deal_agent, :location_geocoder_request_options, [])
           )
         ) do
      {:ok, %{status: 200, body: rows}} when is_list(rows) ->
        {:ok, Enum.flat_map(Enum.take(rows, 5), &place/1)}

      _ ->
        {:error, :search_unavailable}
    end
  rescue
    _ -> {:error, :search_unavailable}
  end

  defp fetch(query, :geoapify) do
    options = [
      url: "https://api.geoapify.com/v1/geocode/autocomplete",
      params: [text: query, apiKey: api_key(), format: "json", filter: "countrycode:ke", limit: 5],
      receive_timeout: 4000,
      connect_options: [timeout: 2000],
      retry: false
    ]

    case Req.get(
           Keyword.merge(
             options,
             Application.get_env(:deal_agent, :location_geocoder_request_options, [])
           )
         ) do
      {:ok, %{status: 200, body: %{"results" => rows}}} when is_list(rows) ->
        {:ok,
         rows
         |> Enum.take(5)
         |> Enum.flat_map(fn row ->
           place(%{"display_name" => row["formatted"], "lat" => row["lat"], "lon" => row["lon"]})
         end)}

      _ ->
        {:error, :search_unavailable}
    end
  rescue
    _ -> {:error, :search_unavailable}
  end

  defp place(%{"display_name" => label, "lat" => lat, "lon" => lon}) when is_binary(label) do
    with true <- String.trim(label) != "",
         {:ok, latitude} <- number(lat),
         {:ok, longitude} <- number(lon),
         {:ok, _} <- Coordinates.normalize(%{"latitude" => latitude, "longitude" => longitude}) do
      [
        %{
          label: String.slice(String.trim(label), 0, 200),
          latitude: latitude,
          longitude: longitude
        }
      ]
    else
      _ -> []
    end
  end

  defp place(_), do: []
  defp number(value) when is_number(value), do: {:ok, value}

  defp number(value) when is_binary(value) do
    case Float.parse(value) do
      {number, ""} -> {:ok, number}
      _ -> {:error, :invalid_number}
    end
  end

  defp number(_), do: {:error, :invalid_number}
end
