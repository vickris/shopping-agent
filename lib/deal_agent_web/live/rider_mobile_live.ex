defmodule DealAgentWeb.RiderMobileLive do
  use DealAgentWeb, :live_view

  def mount(_, _, socket), do: {:ok, assign(socket, code: nil)}

  def handle_event("create-code", _, socket) do
    case DealAgent.Accounts.RiderMobile.issue(socket.assigns.current_customer) do
      {:ok, code} ->
        {:noreply, assign(socket, :code, code)}

      _ ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "You need an approved rider application before connecting the app."
         )}
    end
  end

  def render(assigns) do
    ~H"""
    <section class="mx-auto max-w-lg p-6 space-y-5">
      <h1 class="text-3xl font-bold">Connect your rider app</h1>
      <p>
        Sign in with Google or your phone, apply to become a rider, then wait for administrator approval.
      </p>
      <a href="/rider/register" class="underline">Rider application and approval status</a>
      <p>
        Once approved, create a sign-in code and paste it into the rider app. Each code works once and expires after five minutes. Keep it private.
      </p>
      <button phx-click="create-code" class="rounded bg-blue-800 p-3 text-white">
        Create app sign-in code
      </button>
      <div :if={@code} class="space-y-2">
        <label for="mobile-sign-in-code">App sign-in code</label>
        <input
          id="mobile-sign-in-code"
          type="text"
          value={@code}
          readonly
          autocomplete="off"
          spellcheck="false"
          class="w-full rounded border p-3"
        />
        <p>
          Creating another code replaces this one. The app keeps your sign-in securely on your phone.
        </p>
      </div>
    </section>
    """
  end
end
