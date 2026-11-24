defmodule DealAgent.Accounts.OTP do
  @moduledoc "Twilio Verify integration with a development-only local delivery mode."
  def provider do
    cond do
      Application.get_env(:deal_agent, :otp_provider) == "local" and
          local_allowed?() ->
        "local"

      configured?() ->
        "twilio"

      local_allowed?() ->
        "local"

      true ->
        "unavailable"
    end
  end

  def local_allowed?,
    do:
      Application.get_env(
        :deal_agent,
        :allow_local_otp,
        Application.get_env(:deal_agent, :dev_routes, false)
      )

  def configured?,
    do:
      Enum.all?(
        ~w(TWILIO_ACCOUNT_SID TWILIO_AUTH_TOKEN TWILIO_VERIFY_SERVICE_SID),
        &(System.get_env(&1) not in [nil, ""])
      )

  def start("local", phone, code) do
    if local_allowed?() do
      import Swoosh.Email

      new()
      |> to({"Local SMS", phone <> "@sms.local"})
      |> from({"Shopping Agent", "otp@shopping-agent.local"})
      |> subject("Development SMS verification")
      |> text_body("Your development-only sign-in code is #{code}. It expires in five minutes.")
      |> DealAgent.Mailer.deliver()
      |> case do
        {:ok, _} -> :ok
        _ -> {:error, :delivery_failed}
      end
    else
      {:error, :unavailable}
    end
  end

  def start("twilio", phone, _),
    do: request("Verifications", [{"To", phone}, {"Channel", "sms"}], "pending")

  def start(_, _, _), do: {:error, :unavailable}

  def check(phone, code),
    do: request("VerificationCheck", [{"To", phone}, {"Code", code}], "approved")

  defp request(path, form, expected) do
    with true <- configured?(),
         {:ok, %{status: status, body: %{"status" => ^expected}}} when status in 200..299 <-
           Req.post(
             Req.new(Application.get_env(:deal_agent, :authentication_http_options, [])),
             url:
               "https://verify.twilio.com/v2/Services/#{System.get_env("TWILIO_VERIFY_SERVICE_SID")}/#{path}",
             auth:
               {:basic,
                "#{System.get_env("TWILIO_ACCOUNT_SID")}:#{System.get_env("TWILIO_AUTH_TOKEN")}"},
             form: form,
             retry: false,
             redirect: false,
             receive_timeout: 10_000
           ) do
      :ok
    else
      _ -> {:error, :verification_failed}
    end
  end
end
