defmodule DealAgentWeb.SearchResponseTest do
  use ExUnit.Case, async: true
  alias DealAgentWeb.ShopperLive
  alias DealAgent.Shopping.{Item, SearchResult}

  defp socket do
    item = Item.new("milk")
    task = {:search_store, "quickmart", item.id, "new-session", make_ref()}
    result = %SearchResult{supermarket: :quickmart, query: "milk", products: [%{id: "fresh"}]}

    socket = %Phoenix.LiveView.Socket{
      assigns: %{
        __changed__: %{},
        stores: [%{id: "quickmart"}],
        shopping_list: %{items: [item]},
        delivery_sessions: %{"quickmart" => %{id: "new-session", status: "confirmed"}},
        search_requests: %{{"quickmart", item.id} => task},
        search_pending: MapSet.new([{"quickmart", item.id}]),
        search_notices: %{},
        quickmart_results: %{item.id => {:ok, result}}
      }
    }

    {socket, item, task, result}
  end

  test "late catalogue and previous-session results cannot replace the current search" do
    {socket, item, _, _} = socket()

    for session <- [nil, "old-session", "new-session"] do
      stale = {:search_store, "quickmart", item.id, session, make_ref()}

      assert {:noreply, ^socket} =
               ShopperLive.handle_async(stale, {:ok, {:ok, %{products: []}}}, socket)
    end
  end

  test "only the current request can publish fresh results" do
    {socket, item, task, previous} = socket()
    fresh = %{previous | products: [%{id: "new-price"}]}
    assert {:noreply, updated} = ShopperLive.handle_async(task, {:ok, {:ok, fresh}}, socket)
    assert updated.assigns.quickmart_results[item.id] == {:ok, fresh}
    refute MapSet.member?(updated.assigns.search_pending, {"quickmart", item.id})
  end

  test "failed or empty refresh keeps usable results with a visible notice" do
    {socket, item, task, previous} = socket()

    for response <- [{:error, :browser_timeout}, {:ok, %{previous | products: []}}] do
      assert {:noreply, updated} = ShopperLive.handle_async(task, {:ok, response}, socket)
      assert updated.assigns.quickmart_results[item.id] == {:ok, previous}
      assert updated.assigns.search_notices[{"quickmart", item.id}] =~ "Previous results"
      refute MapSet.member?(updated.assigns.search_pending, {"quickmart", item.id})
    end
  end
end
