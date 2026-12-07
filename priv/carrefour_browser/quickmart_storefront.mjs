// Quickmart initially renders a zero-count scaffold, then fills it via AJAX.
// Require a settled listing instead of treating that scaffold as an empty search.
export async function waitForQuickmartSearch(page, {timeout = 15000, emptySettleMs = 1200} = {}) {
  await page.waitForFunction(({emptySettleMs}) => {
    const listing = document.querySelector('#products-listing');
    if (!listing || document.readyState === 'loading' || (window.jQuery?.active || 0) > 0) {
      window.__dealQuickmartEmptySince = undefined;
      return false;
    }
    const cards = [...listing.querySelectorAll('.productInfoJs')];
    if (cards.length) return cards.every(card =>
      card.querySelector('a.products-title')?.textContent.trim() &&
      card.querySelector('.products-price-new')?.textContent.trim() &&
      card.querySelector('input[name="selprod_id"]')?.value);
    const count = document.querySelector('#frmProductSearchPaging input[name="recordDisplayCount"]');
    if (count?.value !== '0') return false;
    // The clock belongs to this document and is discarded on navigation.
    window.__dealQuickmartEmptySince ??= performance.now();
    return performance.now() - window.__dealQuickmartEmptySince >= emptySettleMs;
  }, {emptySettleMs}, {timeout});
}
