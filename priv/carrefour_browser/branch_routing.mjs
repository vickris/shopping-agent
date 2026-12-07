// Candidates only choose a starting storefront. GPS/address confirmation still
// decides the serving branch; stale candidates fall back on the next attempt.
export function initialStoreURL(store, candidates = [], useCandidates = true) {
  if (store === 'quickmart') {
    const id = useCandidates && candidates.find(branch => /^\d+$/.test(String(branch.retailer_id || '')))?.retailer_id;
    return `https://www.quickmart.co.ke/shops/products/${id || '1'}/keyword-milk`;
  }
  return {
    carrefour: 'https://www.carrefour.ke/mafken/en/search?keyword=milk',
    naivas: 'https://www.naivas.online/search?q=milk',
    foodplus: 'https://foodplus.co.ke/catalogsearch/result/?q=milk'
  }[store];
}
