defmodule DealAgent.Accounts do
  @moduledoc "Verified customer identities, bounded phone challenges and revocable sessions."
  import Ecto.Query
  alias DealAgent.Repo
  alias DealAgent.Accounts.{Customer, PhoneChallenge, OTP}
  def now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  def normalize_phone(value) when is_binary(value) do
    value = String.replace(value, ~r/[\s()-]/, "")

    value =
      if Regex.match?(~r/^0[17]\d{8}$/, value),
        do: "+254" <> String.slice(value, 1..-1//1),
        else: value

    if Regex.match?(~r/^\+[1-9]\d{7,14}$/, value),
      do: {:ok, value},
      else: {:error, :invalid_phone}
  end

  def normalize_phone(_), do: {:error, :invalid_phone}

  def request_code(phone, ip) do
    with {:ok, phone} <- normalize_phone(phone),
         provider when provider != "unavailable" <- OTP.provider(),
         {:ok, challenge} <- reserve_challenge(phone, to_string(ip), provider) do
      code =
        :crypto.strong_rand_bytes(4)
        |> :binary.decode_unsigned()
        |> rem(1_000_000)
        |> Integer.to_string()
        |> String.pad_leading(6, "0")

      challenge =
        if provider == "local",
          do:
            challenge
            |> Ecto.Changeset.change(code_hash: code_hash(challenge.id, code))
            |> Repo.update!(),
          else: challenge

      case OTP.start(provider, phone, code) do
        :ok ->
          {:ok, challenge.id}

        {:error, _} ->
          Repo.update!(Ecto.Changeset.change(challenge, consumed: true))
          {:error, :delivery_failed}
      end
    else
      "unavailable" -> {:error, :unavailable}
      error -> error
    end
  end

  defp reserve_challenge(phone, ip, provider) do
    Repo.transaction(fn ->
      hour = div(DateTime.to_unix(now()), 3600)

      for {subject, limit} <- [{"phone:" <> phone, 3}, {"ip:" <> ip, 15}] do
        key = :crypto.hash(:sha256, "#{hour}:#{subject}")

        result =
          Ecto.Adapters.SQL.query!(
            Repo,
            "INSERT INTO auth_rate_limits (key, hits, expires_at) VALUES ($1, 1, $2) ON CONFLICT (key) DO UPDATE SET hits = auth_rate_limits.hits + 1 WHERE auth_rate_limits.hits < $3 RETURNING hits",
            [key, DateTime.add(now(), 7200), limit],
            log: false
          )

        if result.num_rows == 0, do: Repo.rollback(:rate_limited)
      end

      Repo.insert!(%PhoneChallenge{
        phone: phone,
        provider: provider,
        expires_at: DateTime.add(now(), 300)
      })
    end)
  end

  def verify_code(id, code, link_customer \\ nil) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         true <- is_binary(code) and Regex.match?(~r/^\d{6}$/, code) do
      case Repo.transaction(fn ->
             c = Repo.one(from c in PhoneChallenge, where: c.id == ^uuid, lock: "FOR UPDATE")

             cond do
               is_nil(c) or c.consumed or c.attempts >= 5 or
                   DateTime.compare(c.expires_at, now()) != :gt ->
                 {:error, :invalid_code}

               true ->
                 c = Repo.update!(Ecto.Changeset.change(c, attempts: c.attempts + 1))

                 valid =
                   case c.provider do
                     "local" ->
                       Application.get_env(:deal_agent, :allow_local_otp, false) and
                         is_binary(c.code_hash) and
                         Plug.Crypto.secure_compare(c.code_hash, code_hash(c.id, code))

                     "twilio" ->
                       OTP.check(c.phone, code) == :ok

                     _ ->
                       false
                   end

                 if valid do
                   Repo.update!(Ecto.Changeset.change(c, consumed: true))
                   identity(:phone, c.phone, %{}, link_customer)
                 else
                   {:error, :invalid_code}
                 end
             end
           end) do
        {:ok, result} -> result
        {:error, reason} -> {:error, reason}
      end
    else
      _ -> {:error, :invalid_code}
    end
  end

  def google_identity(
        %{"sub" => sub, "email" => email, "email_verified" => true} = profile,
        link_customer
      )
      when is_binary(sub) and byte_size(sub) > 0 and is_binary(email) do
    # Email is display information, never an identity-linking key.
    identity(
      :google_sub,
      sub,
      %{email: email, name: String.slice(profile["name"] || "Customer", 0, 120)},
      link_customer
    )
  end

  def google_identity(_, _), do: {:error, :unverified_identity}

  defp identity(field, value, attrs, link_customer) do
    existing = Repo.get_by(Customer, [{field, value}])

    cond do
      link_customer && existing && existing.id != link_customer.id ->
        {:error, :identity_in_use}

      link_customer && Map.get(link_customer, field) not in [nil, value] ->
        {:error, :identity_in_use}

      existing ->
        {:ok, existing}

      true ->
        (link_customer || %Customer{})
        |> Ecto.Changeset.change(Map.put(attrs, field, value))
        |> Ecto.Changeset.unique_constraint(field)
        |> Repo.insert_or_update()
    end
  end

  def create_session(customer) do
    token = :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)

    Repo.insert_all("customer_sessions", [
      %{
        token_hash: hash(token),
        customer_id: Ecto.UUID.dump!(customer.id),
        expires_at: DateTime.add(now(), 30 * 86400)
      }
    ])

    token
  end

  def customer_for_session(token) when is_binary(token) and byte_size(token) == 43 do
    Repo.one(
      from c in Customer,
        join: s in "customer_sessions",
        on: s.customer_id == type(c.id, :binary_id),
        where: s.token_hash == ^hash(token) and s.expires_at > ^now(),
        select: c
    )
  end

  def customer_for_session(_), do: nil

  def delete_session(token) when is_binary(token),
    do: Repo.delete_all(from s in "customer_sessions", where: s.token_hash == ^hash(token))

  def delete_session(_), do: :ok
  def socket_id(token), do: "customer_sessions:" <> Base.url_encode64(hash(token), padding: false)
  defp hash(token), do: :crypto.hash(:sha256, token)

  defp code_hash(id, code),
    do:
      :crypto.mac(
        :hmac,
        :sha256,
        DealAgentWeb.Endpoint.config(:secret_key_base),
        id <> ":" <> code
      )
end
