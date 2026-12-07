import test from 'node:test';
import assert from 'node:assert/strict';
import {initialStoreURL} from './branch_routing.mjs';

test('nearby Quickmart candidates provide a starting branch, with a stale-candidate fallback', () => {
  const candidates = [{retailer_id:'73'}, {retailer_id:'74'}];
  assert.equal(initialStoreURL('quickmart', candidates), 'https://www.quickmart.co.ke/shops/products/73/keyword-milk');
  assert.equal(initialStoreURL('quickmart', candidates, false), initialStoreURL('quickmart', []));
  assert.equal(initialStoreURL('quickmart', [{retailer_id:'../unsafe'}]), initialStoreURL('quickmart', []));
  assert.equal(initialStoreURL('carrefour', candidates), 'https://www.carrefour.ke/mafken/en/search?keyword=milk');
});
