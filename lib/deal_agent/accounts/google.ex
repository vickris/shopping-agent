defmodule DealAgent.Accounts.Google do
  @moduledoc "Google authorization-code flow using PKCE and server-to-server userinfo."
  def configured?,
    do:
      Enum.all?(~w(GOOGLE_CLIENT_ID GOOGLE_CLIENT_SECRET), &(System.get_env(&1) not in [nil, ""]))

  def callback_url, do: DealAgentWeb.Endpoint.url() <> "/auth/google/callback"

  def authorize_url(state, verifier) do
    "https://accounts.google.com/o/oauth2/v2/auth?" <>
      URI.encode_query(%{
        client_id: System.get_env("GOOGLE_CLIENT_ID"),
        redirect_uri: callback_url(),
        response_type: "code",
        scope: "openid email profile",
        state: state,
        code_challenge: Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false),
        code_challenge_method: "S256",
        prompt: "select_account"
      })
  end

  defp http, do: Req.new(Application.get_env(:deal_agent, :authentication_http_options, []))

  def exchange(code, verifier) do
    with true <- configured?(),
         {:ok, %{status: 200, body: %{"access_token" => access}}} <-
           Req.post(http(),
             url: "https://oauth2.googleapis.com/token",
             form: [
               code: code,
               client_id: System.get_env("GOOGLE_CLIENT_ID"),
               client_secret: System.get_env("GOOGLE_CLIENT_SECRET"),
               redirect_uri: callback_url(),
               grant_type: "authorization_code",
               code_verifier: verifier
             ],
             retry: false,
             redirect: false,
             receive_timeout: 10_000
           ),
         {:ok, %{status: 200, body: %{"sub" => _} = profile}} <-
           Req.get(http(),
             url: "https://openidconnect.googleapis.com/v1/userinfo",
             auth: {:bearer, access},
             retry: false,
             redirect: false,
             receive_timeout: 10_000
           ) do
      {:ok, profile}
    else
      _ -> {:error, :google_unavailable}
    end
  end
end
