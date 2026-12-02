defmodule DealAgent.Dispatch.Audit do
  @moduledoc "Offer lifecycle history. Client acknowledgement is distinct from sound delivery."
  import Ecto.Query
  alias DealAgent.{Repo, Dispatch.Offer, Orders.Rider, Dispatch.Matching}

  def acknowledge(id, rider_id, via) when via in ["mobile", "web"] do
    with {:ok, id} <- Ecto.UUID.cast(id) do
      owned = from o in Offer, where: o.id == ^id and o.rider_id == ^rider_id

      Repo.update_all(
        from(o in owned,
          where: o.status == "pending" and o.expires_at > ^Matching.now() and is_nil(o.seen_at)
        ),
        set: [seen_at: Matching.now(), acknowledged_via: via]
      )

      if Repo.exists?(from o in owned, where: not is_nil(o.seen_at)),
        do: {:ok, :acknowledged},
        else: {:error, :offer_unavailable}
    else
      _ -> {:error, :offer_unavailable}
    end
  end

  def history(order_ids) do
    ranked =
      from o in Offer,
        where: o.order_id in ^order_ids,
        windows: [
          per_order: [
            partition_by: o.order_id,
            order_by: [desc_nulls_last: o.created_at, desc: o.expires_at, desc: o.id]
          ]
        ],
        select: %{id: o.id, position: over(row_number(), :per_order)}

    ids = from r in subquery(ranked), where: r.position <= 20, select: r.id

    Repo.all(
      from o in Offer,
        join: r in Rider,
        on: r.id == o.rider_id,
        where: o.id in subquery(ids),
        order_by: [asc_nulls_first: o.created_at, asc: o.expires_at, asc: o.id],
        select: %{offer: o, rider_name: r.name}
    )
    |> Enum.group_by(& &1.offer.order_id)
    |> Map.new(fn {id, entries} ->
      annotated =
        entries
        |> Enum.with_index()
        |> Enum.map(fn {entry, index} ->
          next = Enum.at(entries, index + 1)

          Map.put(
            entry,
            :next_rider,
            if(
              entry.offer.status in ["expired", "declined", "withdrawn"] && entry.offer.created_at &&
                next && next.offer.created_at,
              do: next.rider_name
            )
          )
        end)

      {id, annotated}
    end)
  end

  def time(nil), do: "Not recorded"

  def time(date),
    do: Calendar.strftime(DateTime.add(date, 3 * 3600), "%d %b %Y %H:%M:%S") <> " EAT"

  def reason(%{reason: "outside_radius", nearest_pickup_km: km}),
    do: "Outside radius: nearest waiting pickup is #{km} km away (maximum 5 km)."

  def reason(%{reason: "location_required"}),
    do: "No fresh GPS location (must be updated within two minutes)."

  def reason(%{reason: "active_job"}), do: "Already has an active job."

  def reason(%{reason: "pickup_required"}),
    do: "Waiting orders have no confirmed pickup location."

  def reason(%{reason: "no_waiting_orders"}), do: "No orders awaiting a rider."
  def reason(%{reason: "offline"}), do: "Offline for new offers."

  def reason(_),
    do: "Within range; matching also checks pending offers, declines and retry cooldowns."
end
