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
        search_background: %{},
        quickmart_selections: %{},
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

  test "an early background refresh cannot be overwritten by the initial saved response" do
    {socket, item, task, previous} = socket()

    socket =
      Phoenix.Component.assign(socket, :search_background, %{})
      |> Phoenix.Component.assign(:quickmart_selections, %{})

    saved = %{previous | metadata: %{catalogue_source: :saved}}
    fresh = %{previous | products: [%{id: "newer"}], metadata: %{catalogue_source: :live}}

    assert {:noreply, buffered} =
             ShopperLive.handle_info({:catalogue_refresh, task, {:ok, fresh}}, socket)

    assert {:noreply, updated} = ShopperLive.handle_async(task, {:ok, {:ok, saved}}, buffered)
    assert updated.assigns.quickmart_results[item.id] == {:ok, fresh}
  end

  test "background price changes remove affected saved-price selections" do
    alias DealAgent.Shopping.{Product, Selection}
    {socket, item, task, result} = socket()

    product = %Product{
      id: "p",
      name: "Milk",
      price: Decimal.new(65),
      currency: :KES,
      quantity: nil,
      unit: nil,
      in_stock: true,
      supermarket: :quickmart
    }

    {:ok, selection} = Selection.new(item, product)
    saved = %{result | products: [product], metadata: %{catalogue_source: :saved}}

    socket =
      socket
      |> Phoenix.Component.assign(:quickmart_results, %{item.id => {:ok, saved}})
      |> Phoenix.Component.assign(:quickmart_selections, %{item.id => selection})

    fresh = %{
      saved
      | products: [%{product | price: Decimal.new(70)}],
        metadata: %{catalogue_source: :live}
    }

    assert {:noreply, updated} = ShopperLive.handle_async(task, {:ok, {:ok, fresh}}, socket)
    assert Selection.lines(updated.assigns.quickmart_selections[item.id]) == []
    assert updated.assigns.search_notices[{"quickmart", item.id}] =~ "changed price"
  end

  test "equivalent decimal sizes preserve selected pack counts after a catalogue refresh" do
    alias DealAgent.Shopping.{Product, Selection}
    {socket, item, task, result} = socket()

    product = %Product{
      id: "p",
      name: "Milk",
      price: Decimal.new(65),
      currency: :KES,
      quantity: Decimal.new("500.0"),
      unit: :millilitre,
      in_stock: true,
      supermarket: :quickmart
    }

    {:ok, selection} = Selection.new(item, product)
    saved = %{result | products: [product], metadata: %{catalogue_source: :saved}}

    socket =
      socket
      |> Phoenix.Component.assign(:quickmart_results, %{item.id => {:ok, saved}})
      |> Phoenix.Component.assign(:quickmart_selections, %{
        item.id => Selection.resize(selection, 3)
      })

    fresh = %{
      saved
      | products: [%{product | quantity: Decimal.new("500")}],
        metadata: %{catalogue_source: :live}
    }

    assert {:noreply, updated} = ShopperLive.handle_async(task, {:ok, {:ok, fresh}}, socket)
    assert updated.assigns.quickmart_selections[item.id].packs == 3
    assert Decimal.equal?(updated.assigns.quickmart_selections[item.id].cost, "195")
    refute updated.assigns.search_notices[{"quickmart", item.id}]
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
