defmodule DealAgentWeb.CustomerOrdersLive do
  use DealAgentWeb, :live_view
  def mount(_, _, socket), do: {:ok, socket}

  def render(assigns) do
    ~H"""
    <section class="mx-auto max-w-3xl p-6 space-y-5">
      <h1 class="text-3xl font-bold">My orders</h1>
      <p>Signed in as {@current_customer.phone || @current_customer.email}.</p>
      <p>Your order history will appear here as you place orders.</p>
      <a href="/" class="underline">Compare groceries</a>
      <a :if={is_nil(@current_customer.phone)} href="/sign-in?link=1" class="underline">
        Add a verified phone
      </a>
      <a :if={is_nil(@current_customer.google_sub)} href="/auth/google?link=1" class="underline">
        Link Google to this account
      </a>
    </section>
    """
  end
end
