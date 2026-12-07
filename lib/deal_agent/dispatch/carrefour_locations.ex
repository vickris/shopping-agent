defmodule DealAgent.Dispatch.CarrefourLocations do
  @moduledoc "Carrefour pickup points from Bidco's published stockist locator. Source is retained."
  alias DealAgent.Dispatch.Catalogue
  @source "https://shop.bidcoafrica.com/pages/store-locator"

  def refresh do
    opts = Application.get_env(:deal_agent, :carrefour_locator_req_options, [])

    with {:ok, %{status: 200, body: html}} when is_binary(html) <-
           Req.get(@source, Keyword.merge(opts, receive_timeout: 10000, retry: false)),
         {:ok, records} <- records(html) do
      results = Enum.map(records, &Catalogue.remember("carrefour", &1))

      {:ok,
       %{
         saved: Enum.count(results, &match?({:ok, _}, &1)),
         rejected: Enum.count(results, &match?({:error, _}, &1))
       }}
    else
      _ -> {:error, :carrefour_locator_unavailable}
    end
  end

  def ensure_catalogue do
    if Application.get_env(:deal_agent, :carrefour_locator_enabled, true), do: refresh_throttled()
  end

  defp refresh_throttled do
    :global.trans({__MODULE__, self()}, fn ->
      now = System.system_time(:second)
      last = :persistent_term.get({__MODULE__, :last_refresh}, 0)

      if now - last > 300 do
        :persistent_term.put({__MODULE__, :last_refresh}, now)
        refresh()
      end
    end)
  end

  def resolve(name) when is_binary(name) do
    case Catalogue.find("carrefour", name) do
      nil ->
        ensure_catalogue()
        Catalogue.find("carrefour", name)

      branch ->
        branch
    end
  end

  def resolve(_), do: nil

  def records(html, store \\ "carrefour") when store in ["carrefour", "quickmart"] do
    prefix = if store == "quickmart", do: "Quickmart ", else: "Carrefour "

    with {:ok, document} <- Floki.parse_document(html) do
      records =
        Floki.find(document, ".store-child.verified")
        |> Enum.flat_map(fn node ->
          name = node |> Floki.find("span") |> Floki.text() |> String.trim()

          with true <- String.starts_with?(name, prefix),
               [lat] <- Floki.attribute(node, "data-lat"),
               [lon] <- Floki.attribute(node, "data-lng"),
               {latitude, ""} <- Float.parse(lat),
               {longitude, ""} <- Float.parse(lon),
               true <-
                 latitude >= -90 and latitude <= 90 and longitude >= -180 and longitude <= 180 and
                   not (latitude == 0 and longitude == 0) do
            [
              %{
                "name" => name,
                "latitude" => latitude,
                "longitude" => longitude,
                "source_url" => @source,
                "retailer_id" => "bidco:" <> Catalogue.normalize_name(name)
              }
            ]
          else
            _ -> []
          end
        end)

      if records == [], do: {:error, :invalid_locator}, else: {:ok, records}
    else
      _ -> {:error, :invalid_locator}
    end
  end
end
