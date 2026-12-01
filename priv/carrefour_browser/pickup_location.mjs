// Physical supermarket points only. Delivery-address coordinates must never
// become shared branch locations. No cookies or address records are returned.
export function pickupPoint(record, name) {
  if (!record || record.name?.trim().toLowerCase() !== name.trim().toLowerCase()) return null;
  const lat = record.latitude ?? record.geo?.latitude;
  const lon = record.longitude ?? record.geo?.longitude;
  if (![lat,lon].every(value => typeof value === 'number' || (typeof value === 'string' && value.trim() !== ''))) return null;
  const latitude = Number(lat), longitude = Number(lon);
  if (!Number.isFinite(latitude) || !Number.isFinite(longitude) || Math.abs(latitude) > 90 || Math.abs(longitude) > 180 || (latitude === 0 && longitude === 0)) return null;
  return {name: name.trim(), latitude, longitude, ...(record.id != null ? {retailer_id: String(record.id)} : {})};
}

export async function discoverPickup(page, store, identity) {
  // Naivas exposes its actual inventory branches separately from customer addresses.
  const name = identity.branch || (store === 'foodplus' ? identity.label : null);
  if (!name) return null;
  if (store === 'naivas') {
    try {
      const records = await page.evaluate(async () => {
        const url = new URL('https://app.naivas.online/api/v1/customer/inventory-sources');
        url.searchParams.set('fields[inventorysources]', 'id,name,latitude,longitude');
        const response = await fetch(url, {credentials: 'include', headers: {'Accept': 'application/json', 'X-Channel': 'web', 'X-Locale': 'en'}, signal: AbortSignal.timeout(10000)});
        if (!response.ok) return [];
        const body = await response.json();
        return Array.isArray(body.data) ? body.data.map(({id,name,latitude,longitude})=>({id,name,latitude,longitude})) : [];
      });
      const matches = records.filter(record => record.name?.trim().toLowerCase() === name.trim().toLowerCase());
      if (matches.length === 1) {
        const point = pickupPoint(matches[0], name);
        if (point) return point;
      }
    } catch {}
  }
  // Some storefronts publish the selected physical store as LocalBusiness JSON-LD.
  // Only an exact branch name and an explicit store type are accepted.
  const records = await page.locator('script[type="application/ld+json"]').evaluateAll(scripts => {
    const found = [];
    const visit = value => {
      if (Array.isArray(value)) return value.forEach(visit);
      if (!value || typeof value !== 'object') return;
      const types = [].concat(value['@type'] || []);
      if (types.some(type => ['GroceryStore','Store','Supermarket','LocalBusiness'].includes(type))) found.push({name:value.name,geo:value.geo});
      if (value['@graph']) visit(value['@graph']);
    };
    scripts.forEach(script => {try {visit(JSON.parse(script.textContent));} catch {}});
    return found;
  });
  const matches = records.map(record => pickupPoint(record, name)).filter(Boolean);
  return matches.length === 1 ? matches[0] : null;
}
