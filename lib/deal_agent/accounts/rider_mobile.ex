defmodule DealAgent.Accounts.RiderMobile do
  @moduledoc "Single-use app login codes and revocable mobile credentials. Only hashes are persisted."
  import Ecto.Query
  alias DealAgent.{Repo, Dispatch, Accounts.Roles, Orders.Rider}

  def issue(user) do
    Repo.transaction(fn ->
      rider = Roles.rider_for(user)
      unless rider, do: Repo.rollback(:forbidden)
      # Serialize concurrent issuance and exchange for this rider.
      Repo.one!(from r in Rider, where: r.id == ^rider.id, lock: "FOR UPDATE")

      Repo.delete_all(
        from c in "rider_mobile_codes", where: c.rider_id == ^Ecto.UUID.dump!(rider.id)
      )

      code = random()

      Repo.insert_all("rider_mobile_codes", [
        %{
          code_hash: hash(code),
          rider_id: Ecto.UUID.dump!(rider.id),
          expires_at: DateTime.add(now(), 300)
        }
      ])

      code
    end)
  end

  def exchange(code) when is_binary(code) and byte_size(code) == 43 do
    Repo.transaction(fn ->
      row =
        Repo.one(
          from c in "rider_mobile_codes",
            where: c.code_hash == ^hash(code),
            select: %{rider_id: c.rider_id}
        )

      unless row, do: Repo.rollback(:invalid_code)

      rider =
        Repo.one!(
          from r in Rider, where: r.id == ^Ecto.UUID.load!(row.rider_id), lock: "FOR UPDATE"
        )

      {count, _} =
        Repo.delete_all(
          from c in "rider_mobile_codes",
            where: c.code_hash == ^hash(code) and c.expires_at > ^now()
        )

      unless count == 1 and Dispatch.eligible_account?(rider), do: Repo.rollback(:invalid_code)
      Repo.delete_all(from c in "rider_mobile_sessions", where: c.expires_at <= ^now())
      token = random()

      Repo.insert_all("rider_mobile_sessions", [
        %{
          token_hash: hash(token),
          rider_id: Ecto.UUID.dump!(rider.id),
          expires_at: DateTime.add(now(), 30 * 86400)
        }
      ])

      %{token: token, rider: %{id: rider.id, name: rider.name, available: rider.available}}
    end)
  end

  def exchange(_), do: {:error, :invalid_code}

  def authenticate(token) when is_binary(token) and byte_size(token) == 43 do
    rider =
      Repo.one(
        from r in Rider,
          join: s in "rider_mobile_sessions",
          on: s.rider_id == type(r.id, :binary_id),
          where: s.token_hash == ^hash(token) and s.expires_at > ^now(),
          select: r
      )

    if rider && Dispatch.eligible_account?(rider), do: rider
  end

  def authenticate(_), do: nil

  def revoke(token) when is_binary(token) do
    Repo.delete_all(from s in "rider_mobile_sessions", where: s.token_hash == ^hash(token))
    :ok
  end

  defp random, do: :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)
  defp hash(value), do: :crypto.hash(:sha256, value)
  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
