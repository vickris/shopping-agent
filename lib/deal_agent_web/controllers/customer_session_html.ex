defmodule DealAgentWeb.CustomerSessionHTML do
  use DealAgentWeb, :html

  def new(assigns) do
    ~H"""
    <section class="mx-auto max-w-lg space-y-6 rounded-xl border bg-white p-6 my-8">
      <h1 class="text-3xl font-bold">
        {if @linking, do: "Add a verified phone", else: "Sign in to Shopping Agent"}
      </h1>
      <p>
        Keep your orders, amounts and delivery updates together. Sign in using a phone code or Google.
      </p>
      <.form for={%{}} as={:login} action="/sign-in/phone" id="phone-sign-in" class="space-y-3">
        <label for="login-phone">Phone number</label>
        <input
          id="login-phone"
          name="login[phone]"
          type="tel"
          autocomplete="tel"
          placeholder="0712 345 678"
          required
          maxlength="30"
          class="block w-full rounded border"
        />
        <.button>Send sign-in code</.button>
      </.form>
      <.form
        :if={@challenge}
        for={%{}}
        as={:login}
        action="/sign-in/verify"
        id="verify-phone"
        class="space-y-3"
      >
        <label for="login-code">Six-digit code</label>
        <input
          id="login-code"
          name="login[code]"
          inputmode="numeric"
          autocomplete="one-time-code"
          pattern="[0-9]{6}"
          maxlength="6"
          required
          class="block w-full rounded border"
        />
        <.button>Verify and sign in</.button>
      </.form>
      <a
        :if={@google_available}
        href="/auth/google"
        class="block rounded border p-3 text-center font-semibold"
      >
        Continue with Google
      </a>
      <p :if={not @google_available} class="text-sm text-gray-600">
        Google sign-in is awaiting configuration.
      </p>
      <p :if={@local_otp} class="rounded bg-amber-50 p-3 text-sm">
        Local development: no SMS is sent. Read your code in the <a
          href="/dev/mailbox"
          target="_blank"
          class="underline"
        >development SMS inbox</a>.
      </p>
      <a href="/" class="underline">Continue comparing products</a>
    </section>
    """
  end
end
