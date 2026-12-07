defmodule DealAgent.Dispatch.QuickmartLocations do
  @moduledoc "Physical Quickmart points from Bidco's published stockist locator, with source retained."
  alias DealAgent.Dispatch.{Catalogue, CarrefourLocations}
  @source "https://shop.bidcoafrica.com/pages/store-locator"

  def refresh do
    options = Application.get_env(:deal_agent, :quickmart_locator_req_options, [])

    with {:ok, %{status: 200, body: html}} when is_binary(html) <-
           Req.get(@source, Keyword.merge(options, receive_timeout: 10000, retry: false)),
         {:ok, records} <- CarrefourLocations.records(html, "quickmart") do
      results = Enum.map(records, &Catalogue.remember("quickmart", &1))

      {:ok,
       %{
         saved: Enum.count(results, &match?({:ok, _}, &1)),
         rejected: Enum.count(results, &match?({:error, _}, &1))
       }}
    else
      _ -> {:error, :quickmart_locator_unavailable}
    end
  end
end
