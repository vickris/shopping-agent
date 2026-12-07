import test from 'node:test';
import assert from 'node:assert/strict';
process.env.PLAYWRIGHT_BROWSERS_PATH ||= '0';
const {chromium} = await import('playwright');
import {waitForQuickmartSearch} from './quickmart_storefront.mjs';

test('waits through the initial zero-count scaffold and partially rendered cards', async () => {
  const browser = await chromium.launch({headless: true, channel: 'chromium'});
  try {
    const page = await browser.newPage();
    await page.setContent(`<div id="products-listing"></div><form id="frmProductSearchPaging"><input name="recordDisplayCount" value="0"></form><script>
      setTimeout(() => { document.querySelector('#products-listing').innerHTML = '<div class="productInfoJs"><a class="products-title">Milk</a><input name="selprod_id" value="802"></div>'; }, 100);
      setTimeout(() => { document.querySelector('.productInfoJs').insertAdjacentHTML('beforeend', '<span class="products-price-new">KES 65.00</span>'); }, 250);
    </script>`);
    await waitForQuickmartSearch(page);
    assert.equal(await page.locator('.products-price-new').innerText(), 'KES 65.00');
    await page.setContent('<div id="products-listing"></div><form id="frmProductSearchPaging"><input name="recordDisplayCount" value="0"></form>');
    await waitForQuickmartSearch(page, {emptySettleMs: 150});
    await page.setContent('<div id="products-listing"></div>');
    await assert.rejects(waitForQuickmartSearch(page, {timeout: 200}), /Timeout/);
  } finally { await browser.close(); }
});
