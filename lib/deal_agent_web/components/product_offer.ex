defmodule DealAgentWeb.ProductOffer do
  use Phoenix.Component
  attr :product, :map, required: true
  attr :reference, :boolean, default: false

  def offer(assigns) do
    assigns =
      assign(assigns, :discount, DealAgent.Supermarkets.Promotion.discount(assigns.product))

    ~H"""
    <div :if={@discount} class="product-offer">
      <span class="product-offer-badge">
        {if @reference, do: "Previously on offer", else: "On offer"}
      </span>
      <p>Was <s>KES {Decimal.to_string(@discount.regular_price, :normal)}</s> per pack</p>
      <p class="product-offer-saving">
        Save KES {Decimal.to_string(@discount.saving, :normal)}<span :if={@discount.percent > 0}> ({@discount.percent}%)</span> per pack
      </p>
      <p :if={@reference} class="product-offer-reference">
        Reference offer · confirm current promotion with the store
      </p>
    </div>
    """
  end
end
