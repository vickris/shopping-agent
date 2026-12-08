defmodule DealAgentWeb.BasketComparison do
  use Phoenix.Component

  attr :baskets, :list, required: true
  attr :item_count, :integer, required: true
  attr :assumptions, :integer, required: true
  attr :hidden, :boolean, default: false

  def comparison(assigns) do
    ~H"""
    <section
      id="suggested-baskets"
      hidden={@hidden}
      class="basket-comparison"
      aria-labelledby="basket-comparison-heading"
    >
      <p class="eyebrow">YOUR LIST. ONE BASKET PER STORE.</p>
      <h2 id="basket-comparison-heading" tabindex="-1">Compare suggested baskets</h2>
      <button type="button" phx-click="review-all-baskets" class="basket-back-button">
        Compare all products side by side
      </button>
      <p class="basket-intro">
        We suggest the lowest-cost matching packs from the products found at each supermarket.
        Review the products and quantities before you order.
      </p>
      <p :if={@assumptions > 0} class="basket-assumptions">
        {@assumptions} item(s) have no quantity: we assume one pack each. Brands and pack sizes may differ between stores.
      </p>
      <div class="basket-comparison-list">
        <article
          :for={basket <- @baskets}
          id={"#{basket.id}-basket"}
          class={["basket-option", basket.lowest && "basket-option-lowest"]}
          aria-labelledby={"#{basket.id}-basket-heading"}
        >
          <div class="basket-option-heading">
            <img class="supermarket-logo" src={"/images/supermarkets/#{basket.id}.png"} alt="" />
            <h3 id={"#{basket.id}-basket-heading"}>{basket.label}</h3>
            <span :if={basket.lowest} class="basket-best">Lowest complete grocery estimate</span>
          </div>
          <div class="basket-option-body">
            <div>
              <p class="basket-price-label">
                {if basket.found == @item_count,
                  do: "Estimated groceries",
                  else: "Partial grocery estimate"}
              </p>
              <p :if={basket.found > 0} class="basket-estimate">
                KES {Decimal.to_string(Decimal.round(basket.cost, 2), :normal)}
              </p>
              <p :if={basket.found == 0} class="basket-no-estimate">
                {if basket.pending > 0, do: "Building your basket…", else: "No suggested basket yet"}
              </p>
              <p class="basket-coverage">{basket.found} of {@item_count} items matched</p>
              <p :if={basket.pending > 0} class="basket-pending" role="status">
                <span class="search-spinner" aria-hidden="true"></span>Checking {basket.pending} item(s)…
              </p>
              <p :if={basket.reference} class="basket-reference">
                Reference prices · final prices and stock may change
              </p>
              <p :if={basket.missing != []} class="basket-missing">
                Needs review: {Enum.map_join(basket.missing, ", ", & &1.name)}
              </p>
            </div>
            <dl class="basket-delivery">
              <div>
                <dt>Delivery fee</dt>
                <dd>Unconfirmed</dd>
              </div>
              <div>
                <dt>Delivery time</dt>
                <dd>Unconfirmed</dd>
              </div>
              <div>
                <dt>Total with delivery</dt>
                <dd>Awaiting delivery quote</dd>
              </div>
            </dl>
            <button
              id={"review-#{basket.id}-basket"}
              type="button"
              phx-click="review-basket"
              phx-value-store={basket.id}
              class="basket-review-button"
              aria-label={"Review #{basket.label} basket"}
            >
              Review basket
            </button>
          </div>
        </article>
      </div>
      <p class="basket-footnote">
        Brands and pack sizes may differ. Only complete baskets are compared for the lowest grocery estimate. Delivery fees are excluded. Your rider confirms availability, delivery and final prices.
      </p>
    </section>
    """
  end
end
