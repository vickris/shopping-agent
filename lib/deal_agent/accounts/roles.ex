defmodule DealAgent.Accounts.Roles do
  @moduledoc "Server-owned permissions on the shared phone/Google account."
  import Ecto.Query
  alias DealAgent.{Repo, Accounts.Customer, Orders.Rider}
  def has?(%Customer{roles: roles}, role), do: role in roles
  def has?(_, _), do: false
  def fresh_admin?(%Customer{id: id}), do: has?(Repo.get(Customer, id), "admin")
  def fresh_admin?(_), do: false

  def admin_exists?,
    do: Repo.exists?(from c in Customer, where: fragment("'admin' = ANY(?)", c.roles))

  def users, do: Repo.all(from c in Customer, order_by: [desc: c.inserted_at], limit: 100)

  def apply_rider(customer) do
    Repo.transaction(fn ->
      user = Repo.one!(from c in Customer, where: c.id == ^customer.id, lock: "FOR UPDATE")
      if user.rider_status == "approved", do: Repo.rollback(:already_approved)
      Repo.update!(Ecto.Changeset.change(user, rider_status: "pending"))
    end)
  end

  def manage(actor, id, action) do
    Repo.transaction(fn ->
      # Serialize grants and approval so a caller's stale role is never trusted.
      Ecto.Adapters.SQL.query!(Repo, "SELECT pg_advisory_xact_lock(73419026)", [], log: false)
      unless fresh_admin?(actor), do: Repo.rollback(:forbidden)

      with {:ok, uuid} <- Ecto.UUID.cast(id),
           %Customer{} = user <-
             Repo.one(from c in Customer, where: c.id == ^uuid, lock: "FOR UPDATE") do
        case action do
          "grant_admin" ->
            Repo.update!(Ecto.Changeset.change(user, roles: Enum.uniq(user.roles ++ ["admin"])))

          "approve_rider" ->
            unless user.rider_status == "pending", do: Repo.rollback(:not_pending)

            unless Repo.get_by(Rider, customer_id: user.id),
              do:
                Repo.insert!(%Rider{
                  customer_id: user.id,
                  name: user.name || user.phone || user.email || "Rider"
                })

            Repo.update!(
              Ecto.Changeset.change(user,
                roles: Enum.uniq(user.roles ++ ["rider"]),
                rider_status: "approved"
              )
            )

          "reject_rider" ->
            unless user.rider_status == "pending", do: Repo.rollback(:not_pending)
            Repo.update!(Ecto.Changeset.change(user, rider_status: "rejected"))

          _ ->
            Repo.rollback(:invalid_action)
        end
      else
        _ -> Repo.rollback(:not_found)
      end
    end)
  end

  def rider_for(user) do
    current = Repo.get(Customer, user.id)

    if has?(current, "rider") and current.rider_status == "approved",
      do: Repo.get_by(Rider, customer_id: current.id)
  end
end
