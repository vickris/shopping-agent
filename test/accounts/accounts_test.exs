defmodule DealAgent.AccountsTest do
  use DealAgent.DataCase, async: false
  import Swoosh.TestAssertions
  alias DealAgent.{Accounts, Repo}
  alias DealAgent.Accounts.PhoneChallenge

  defp challenge(phone \\ "0712345678") do
    {:ok, id} = Accounts.request_code(phone, "test-ip")
    assert_receive {:email, email}
    [code] = Regex.run(~r/\d{6}/, email.text_body)
    {id, code}
  end

  test "phone normalization, verification, code replay and session revocation" do
    assert {:ok, "+254712345678"} = Accounts.normalize_phone("0712 345 678")
    assert {:error, :invalid_phone} = Accounts.normalize_phone("nonsense")
    {id, code} = challenge()
    assert {:error, :invalid_code} = Accounts.verify_code(id, "111")
    assert {:ok, customer} = Accounts.verify_code(id, code)
    assert customer.phone == "+254712345678"
    assert {:error, :invalid_code} = Accounts.verify_code(id, code)
    token = Accounts.create_session(customer)
    assert Accounts.customer_for_session(token).id == customer.id
    Accounts.delete_session(token)
    refute Accounts.customer_for_session(token)
    refute Accounts.customer_for_session("garbage")
    assert_no_email_sent()
  end

  test "five wrong attempts consume the attempt budget" do
    {id, code} = challenge()
    wrong = if code == "000000", do: "999999", else: "000000"
    for _ <- 1..5, do: assert({:error, :invalid_code} = Accounts.verify_code(id, wrong))
    assert {:error, :invalid_code} = Accounts.verify_code(id, code)
    assert Repo.get!(PhoneChallenge, id).attempts == 5
  end

  test "expired codes and request flooding are rejected" do
    {id, code} = challenge()

    Repo.get!(PhoneChallenge, id)
    |> Ecto.Changeset.change(expires_at: DateTime.add(Accounts.now(), -1))
    |> Repo.update!()

    assert {:error, :invalid_code} = Accounts.verify_code(id, code)
    challenge()
    challenge()
    assert {:error, :rate_limited} = Accounts.request_code("0712345678", "different-ip")
  end

  test "Google uses verified subject, requires explicit linking and rejects identity takeover" do
    {id, code} = challenge()
    {:ok, phone_customer} = Accounts.verify_code(id, code)

    profile = %{
      "sub" => "google-one",
      "email" => "person@example.test",
      "email_verified" => true,
      "name" => "Person"
    }

    assert {:error, :unverified_identity} =
             Accounts.google_identity(%{profile | "email_verified" => false}, nil)

    assert {:ok, google_customer} = Accounts.google_identity(profile, nil)
    refute google_customer.id == phone_customer.id
    assert {:error, :identity_in_use} = Accounts.google_identity(profile, phone_customer)

    assert {:ok, linked} =
             Accounts.google_identity(%{profile | "sub" => "google-two"}, phone_customer)

    assert linked.id == phone_customer.id
    assert linked.phone == phone_customer.phone
  end
end
