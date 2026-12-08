defmodule DealAgent.Supermarkets.PromotionTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest
  alias DealAgent.Supermarkets.Promotion

  test "only explicit, valid former prices higher than selling price establish an offer" do
    for html <- [
          "<del>KES 100</del>",
          "<del>KES&nbsp;100</del>",
          "<s>100</s>",
          "<span class='line-through'>KSh 100</span>",
          "<span class='products-price-old'>KES 100</span>",
          "<span data-price-type='oldPrice' data-price-amount='100'></span>"
        ] do
      assert Decimal.equal?(
               Promotion.from_card(Floki.parse_fragment!(html), Decimal.new(65)),
               100
             )
    end

    for html <- [
          "<span>Offer 100</span>",
          "<del>10% off</del>",
          "<del>KES ,</del>",
          "<del>KES 60</del>",
          "<del>KES 65</del>"
        ] do
      assert Promotion.from_card(Floki.parse_fragment!(html), Decimal.new(65)) == nil
    end
  end

  test "product results show savings and distinguish reference promotions" do
    product = %{price: Decimal.new(65), regular_price: Decimal.new(100)}
    html = render_component(&DealAgentWeb.ProductOffer.offer/1, product: product)
    assert html =~ "On offer"
    assert html =~ "Save KES 35"
    assert html =~ "35%"
    assert html =~ "<s>KES 100</s>"

    saved =
      render_component(&DealAgentWeb.ProductOffer.offer/1, product: product, reference: true)

    assert saved =~ "Previously on offer"
    assert saved =~ "confirm current promotion"

    assert render_component(&DealAgentWeb.ProductOffer.offer/1,
             product: %{price: Decimal.new(65), regular_price: nil}
           ) == ""
  end
end
