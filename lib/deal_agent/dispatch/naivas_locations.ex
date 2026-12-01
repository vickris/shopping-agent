defmodule DealAgent.Dispatch.NaivasLocations do
  @moduledoc "Sync physical pickup points from Naivas's official public store locator."
  alias DealAgent.Dispatch.Catalogue
  @home "https://corporate.naivas.info/"
  @endpoint "https://corporate.naivas.info/wp-admin/admin-ajax.php"

  def refresh do
    with {:ok, %{status: 200, body: html}} when is_binary(html) <- get(@home),
         [_, json] <- Regex.run(~r/var store_locator_ajax\s*=\s*(\{[^;]+\});/, html),
         {:ok, %{"nonce" => nonce}} <- Jason.decode(json),
         {:ok, %{status: 200, body: body}} <- post(nonce),
         {:ok, records} <- records(body) do
      results = Enum.map(records, fn point -> Catalogue.remember("naivas", point) end)

      {:ok,
       %{
         saved: Enum.count(results, &match?({:ok, _}, &1)),
         rejected: Enum.count(results, &match?({:error, _}, &1))
       }}
    else
      _ -> {:error, :naivas_locator_unavailable}
    end
  end

  def resolve(name) do
    case Catalogue.find("naivas", name) do
      nil ->
        # Failed/unmatched lookups are bounded too: do not hammer the retailer.
        :global.trans({__MODULE__, self()}, fn ->
          last = :persistent_term.get({__MODULE__, :last_refresh}, 0)
          now = System.system_time(:second)

          if now - last > 300 do
            :persistent_term.put({__MODULE__, :last_refresh}, now)
            refresh()
          end

          Catalogue.find("naivas", name)
        end)

      branch ->
        branch
    end
  end

  def records(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, json} -> records(json)
      _ -> {:error, :invalid_locator}
    end
  end

  def records(%{"success" => true, "data" => stores}) when is_list(stores) do
    points =
      Enum.flat_map(Enum.filter(stores, &is_map/1), fn store ->
        with name when is_binary(name) <- store["store_name"],
             id when is_binary(id) <- store["id"],
             {lat, ""} <- Float.parse(to_string(store["latitude"])),
             {lon, ""} <- Float.parse(to_string(store["longitude"])),
             true <-
               lat >= -90 and lat <= 90 and lon >= -180 and lon <= 180 and
                 not (lat == 0 and lon == 0) do
          # This expanded storefront name is verified by Naivas's Gateway branch page.
          aliases =
            if name == "Gateway",
              do: ["GATEWAY MALL SYOKIMAU NAIVAS", "Gateway Mall Syokimau"],
              else: []

          [
            %{
              "name" => name,
              "retailer_id" => "locator:" <> id,
              "latitude" => lat,
              "longitude" => lon,
              "source_url" => @home,
              "aliases" => aliases
            }
          ]
        else
          _ -> []
        end
      end)

    if points == [], do: {:error, :invalid_locator}, else: {:ok, points}
  end

  def records(_), do: {:error, :invalid_locator}

  defp options, do: Application.get_env(:deal_agent, :naivas_locator_req_options, [])

  defp get(url),
    do:
      Req.get(
        url,
        Keyword.merge(options(), receive_timeout: 10000, retry: false, redirect: false)
      )

  defp post(nonce),
    do:
      Req.post(
        @endpoint,
        Keyword.merge(options(),
          form: [action: "get_stores", nonce: nonce],
          receive_timeout: 10000,
          retry: false,
          redirect: false
        )
      )
end
