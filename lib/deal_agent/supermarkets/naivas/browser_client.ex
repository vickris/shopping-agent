defmodule DealAgent.Supermarkets.Naivas.BrowserClient do
  @moduledoc "Scrapes Naivas Nairobi through the shared isolated headless browser runtime."
  def search(query, opts \\ []) do
    opts =
      if Keyword.has_key?(opts, :delivery_session) or Keyword.has_key?(opts, :runner),
        do: opts,
        else:
          Keyword.put(opts, :runner, fn _, [_, query, "naivas"], _ ->
            result = DealAgent.Supermarkets.Naivas.PublicSession.fetch(query)
            {Jason.encode!(result), if(Map.has_key?(result, "html"), do: 0, else: 1)}
          end)

    DealAgent.Supermarkets.BrowserClient.search(query, :naivas, opts)
  end
end
