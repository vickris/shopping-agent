defmodule DealAgent.Repo.Migrations.ShareCatalogueReferences do
  use Ecto.Migration

  def up do
    execute """
    INSERT INTO catalogue_offers (product_id, scope, price, in_stock, checked_at)
    SELECT DISTINCT ON (product_id) product_id, 'catalogue', price, in_stock, checked_at
    FROM catalogue_offers ORDER BY product_id, checked_at DESC, id DESC
    ON CONFLICT (product_id, scope) DO UPDATE
    SET price = EXCLUDED.price, in_stock = EXCLUDED.in_stock, checked_at = EXCLUDED.checked_at
    WHERE catalogue_offers.checked_at < EXCLUDED.checked_at
    """

    execute """
    INSERT INTO catalogue_searches (supermarket, scope, query, product_ids, checked_at)
    SELECT supermarket, 'catalogue', query, array_agg(DISTINCT product_id), max(checked_at)
    FROM catalogue_searches CROSS JOIN LATERAL unnest(product_ids) AS p(product_id)
    GROUP BY supermarket, query
    ON CONFLICT (supermarket, scope, query) DO UPDATE
    SET product_ids = EXCLUDED.product_ids,
        checked_at = GREATEST(catalogue_searches.checked_at, EXCLUDED.checked_at)
    """

    execute "DELETE FROM catalogue_offers WHERE scope <> 'catalogue'"
    execute "DELETE FROM catalogue_searches WHERE scope <> 'catalogue'"
  end

  # Historical discoveries remain useful when rolling back application code.
  def down, do: :ok
end
