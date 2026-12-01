import test from 'node:test';
import assert from 'node:assert/strict';
process.env.PLAYWRIGHT_BROWSERS_PATH ||= '0';
const {chromium,firefox} = await import('playwright');
const {readLocation, confirmLocation} = await import('./delivery_location.mjs');

async function withPage(run,engine=chromium) {
  const browser = await engine.launch({headless:true,...(engine===chromium?{channel:'chromium'}:{})});
  try { await run(await browser.newPage()); } finally { await browser.close(); }
}

test('Quickmart confirmation follows the selected branch from home', async () => withPage(async page => {
  await page.route('https://www.quickmart.co.ke/**', route => route.fulfill({contentType: 'text/html', body: route.request().url().endsWith('/7701')
    ? '<span class="js-location-address">Syokimau, Kenya</span><h6>Quickmart Diamond Biz</h6><a href="/shops/report-spam/73">Report</a>'
    : '<span class="js-location-address">Syokimau, Kenya</span><a class="navigation-link" href="/7701">Quickmart Diamond Biz</a>'}));
  await page.goto('https://www.quickmart.co.ke/home');
  const selected = await confirmLocation(page, 'quickmart', 'Syokimau', undefined, url => page.goto(url));
  assert.equal(selected.branch_id, '73');
  assert.equal(selected.label, 'Syokimau, Kenya');
  assert.equal(new URL(page.url()).pathname, '/7701');
}));

test('Naivas confirmation closes the remaining address drawer after a saved location', async () => withPage(async page => {
  await page.route('https://www.naivas.online/**', route => route.fulfill({contentType: 'text/html', body: `
    <span class="geoLocation" style="display:none">Nairobi, Kenya</span><span class="geoLocation">Syokimau, Kenya</span>
    <div id="address_drawer" role="dialog" aria-hidden="false"><button id="close-address-drawer" onclick="this.parentElement.setAttribute('aria-hidden','true');this.parentElement.removeAttribute('role')">Close</button></div>`}));
  await page.goto('https://www.naivas.online/search?term=milk');
  assert.deepEqual(await confirmLocation(page, 'naivas', 'Syokimau', {label: 'Nairobi, Kenya'}), {label: 'Syokimau, Kenya', confirmation: 'user_override'});
  assert.equal(await page.locator('#address_drawer').getAttribute('aria-hidden'), 'true');
}));

test('Naivas accepts the user override when its map keeps the default location', async () => withPage(async page => {
  await page.route('https://www.naivas.online/**', route => route.fulfill({contentType: 'text/html', body: '<span class="geoLocation">Nairobi, Kenya</span>'}));
  await page.goto('https://www.naivas.online/');
  assert.deepEqual(await confirmLocation(page, 'naivas', 'Syokimau', {label: 'Nairobi, Kenya'}), {label: 'Nairobi, Kenya', confirmation: 'user_override'});
  assert.deepEqual(await readLocation(page, 'naivas'), {label: 'Nairobi, Kenya'});
}));

test('Quickmart reports a missing branch instead of timing out silently', async () => withPage(async page => {
  await page.route('https://www.quickmart.co.ke/**', route => route.fulfill({contentType: 'text/html', body: '<span class="js-location-address">Syokimau, Kenya</span>'}));
  await page.goto('https://www.quickmart.co.ke/home');
  await assert.rejects(confirmLocation(page, 'quickmart', 'Syokimau'), /branch_not_open/);
  await assert.rejects(readLocation(page, 'quickmart'), /branch_not_open/);
}));

// The map exception is intentionally limited to Naivas.
test('Carrefour still rejects an unchanged default area', async () => withPage(async page => {
  await page.route('https://www.carrefour.ke/**', route => route.fulfill({contentType: 'text/html', body: '<header><button>Westlands<img src="Caret_Down_Arrow_for_address_location.svg"></button></header>'}));
  await page.goto('https://www.carrefour.ke/');
  await assert.rejects(confirmLocation(page, 'carrefour', 'Syokimau', {label: 'Westlands'}), /location_not_saved/);
}));

test('modern Naivas confirms only the saved address retained after navigation',async()=>withPage(async page=>{
  await page.route('https://www.naivas.online/**',route=>route.fulfill({contentType:'text/html',body:'<button data-slot="dropdown-menu-trigger"><span class="truncate">Gateway Mall, Syokimau</span></button>'}));
  await page.goto('https://www.naivas.online/');
  const result=await confirmLocation(page,'naivas','Naivas delivery address',undefined,url=>page.goto(url));
  assert.deepEqual(result,{label:'Gateway Mall, Syokimau',confirmation:'store_address'});
  assert.equal(new URL(page.url()).pathname,'/search');
  await page.setContent('<button data-slot="dropdown-menu-trigger"><span class="truncate">Gateway Mall, Syokimau</span></button><div role="dialog">Delivery Address <input required></div>');
  await assert.rejects(confirmLocation(page,'naivas','Naivas delivery address',undefined,url=>page.goto(url)),/location_dialog_open/);
  await page.setContent('<button data-slot="dropdown-menu-trigger"><span class="truncate">Changed address</span></button>');
  await assert.rejects(confirmLocation(page,'naivas','Naivas delivery address',undefined,url=>page.goto(url)),/location_not_saved/);
}));

test('Naivas pickup confirmation verifies the saved branch across search navigation',async()=>withPage(async page=>{
  const html=`<button id="location">GATEWAY MALL SYOKIMAU NAIVAS</button>
    <button onclick="document.querySelector('[role=dialog]').hidden=false">Pick at store</button>
    <div role="dialog" hidden><h2>Nearest Stores</h2>
      <button aria-pressed="true"><p>GATEWAY MALL SYOKIMAU NAIVAS</p>Open 08:00 AM - 09:00 PM</button>
      <button onclick="this.parentElement.hidden=true">Close</button></div>`;
  await page.route('https://www.naivas.online/**',route=>route.fulfill({contentType:'text/html',body:html}));
  await page.goto('https://www.naivas.online/');
  assert.deepEqual(await confirmLocation(page,'naivas','Naivas pickup store',undefined,url=>page.goto(url)),{
    label:'GATEWAY MALL SYOKIMAU NAIVAS',branch:'GATEWAY MALL SYOKIMAU NAIVAS',confirmation:'store_pickup'
  });
  await page.setContent(html.replaceAll('GATEWAY MALL SYOKIMAU NAIVAS','KATANI ROAD'));
  await assert.rejects(confirmLocation(page,'naivas','Naivas pickup store',undefined,url=>page.goto(url)),/location_not_saved/);
}));

// Naivas fetches the store list after opening the picker and hydrates its
// controls after navigation. A rendered button is not necessarily interactive.
for(const engine of [chromium,firefox])test(`Naivas waits for hydration and asynchronous pickup selection (${engine.name()})`,async()=>withPage(async page=>{
  const html=`<button id="location">GATEWAY MALL SYOKIMAU NAIVAS</button>
    <button id="pickup">Pick at store</button>
    <div role="dialog" hidden><h2>Nearest Stores</h2><div id="stores"></div>
      <button onclick="this.parentElement.hidden=true">Close</button></div>
    <script>
      setTimeout(()=>document.querySelector('#pickup').onclick=()=>{
        document.querySelector('[role=dialog]').hidden=false;
        setTimeout(()=>document.querySelector('#stores').innerHTML=
          '<button aria-pressed="true"><p>GATEWAY MALL SYOKIMAU NAIVAS</p>Open</button>',350);
      },350);
    </script>`;
  await page.route('https://www.naivas.online/**',route=>route.fulfill({contentType:'text/html',body:html}));
  await page.goto('https://www.naivas.online/');
  assert.deepEqual(await confirmLocation(page,'naivas','Naivas pickup store',undefined,url=>page.goto(url)),{
    label:'GATEWAY MALL SYOKIMAU NAIVAS',branch:'GATEWAY MALL SYOKIMAU NAIVAS',confirmation:'store_pickup'
  });
},engine));

for(const engine of [chromium,firefox])test(`Naivas waits for restored pickup state after search reload (${engine.name()})`,async()=>withPage(async page=>{
  const html=`<button id="location">Nairobi, Kenya</button>
    <button onclick="document.querySelector('[role=dialog]').hidden=false">Pick at store</button>
    <div role="dialog" hidden><h2>Nearest Stores</h2>
      <button aria-pressed="true"><p id="branch">SAFARI CENTER NAIVASHA</p>Open</button>
      <button onclick="this.parentElement.hidden=true">Close</button></div>
    <script>setTimeout(()=>{
      document.querySelector('#location').textContent='GATEWAY MALL SYOKIMAU NAIVAS';
      document.querySelector('#branch').textContent='GATEWAY MALL SYOKIMAU NAIVAS';
    },700);</script>`;
  await page.route('https://www.naivas.online/**',route=>route.fulfill({contentType:'text/html',body:html}));
  await page.goto('https://www.naivas.online/');
  await page.getByRole('button',{name:'GATEWAY MALL SYOKIMAU NAIVAS',exact:true}).waitFor();
  assert.deepEqual(await confirmLocation(page,'naivas','Naivas pickup store',undefined,url=>page.goto(url)),{
    label:'GATEWAY MALL SYOKIMAU NAIVAS',branch:'GATEWAY MALL SYOKIMAU NAIVAS',confirmation:'store_pickup'
  });
},engine));

for(const engine of [chromium,firefox])test(`Naivas waits for pickup controls restored after navigation (${engine.name()})`,async()=>withPage(async page=>{
  const html=`<button data-slot="dropdown-menu-trigger"><span class="truncate">Nairobi, Kenya</span></button>
    <div id="pickup"></div><div role="dialog" hidden><h2>Nearest Stores</h2>
      <button aria-pressed="true"><p>GATEWAY MALL SYOKIMAU NAIVAS</p>Open</button>
      <button onclick="this.parentElement.hidden=true">Close</button></div>
    <script>setTimeout(()=>{
      document.querySelector('[data-slot]').outerHTML='<button>GATEWAY MALL SYOKIMAU NAIVAS</button>';
      const button=document.createElement('button');button.textContent='Pick at store';
      button.onclick=()=>document.querySelector('[role=dialog]').hidden=false;
      document.querySelector('#pickup').append(button);
    },700);</script>`;
  await page.route('https://www.naivas.online/**',route=>route.fulfill({contentType:'text/html',body:html}));
  await page.goto('https://www.naivas.online/');
  assert.deepEqual(await confirmLocation(page,'naivas','Naivas pickup store',undefined,url=>page.goto(url)),{
    label:'GATEWAY MALL SYOKIMAU NAIVAS',branch:'GATEWAY MALL SYOKIMAU NAIVAS',confirmation:'store_pickup'
  });
},engine));

for(const engine of [chromium,firefox])test(`saved Naivas branch is selected and verified in a fresh session (${engine.name()})`,async()=>withPage(async page=>{
  const {selectNaivasPickupStore}=await import('./naivas_storefront.mjs');
  const html=`<button id="location">Nairobi, Kenya</button>
    <button onclick="document.querySelector('[role=dialog]').hidden=false">Pick at store</button>
    <div role="dialog" hidden><h2>Nearest Stores</h2>
      <button id="gateway" aria-pressed="false" onclick="this.setAttribute('aria-pressed','true')"><p>GATEWAY MALL SYOKIMAU NAIVAS</p>Open</button>
      <button onclick="localStorage.setItem('branch',document.querySelector('#gateway p').textContent);document.querySelector('#location').textContent=localStorage.branch;this.parentElement.hidden=true">Confirm</button>
      <button onclick="this.parentElement.hidden=true">Close</button></div>
    <script>if(localStorage.branch){document.querySelector('#location').textContent=localStorage.branch;document.querySelector('#gateway').setAttribute('aria-pressed','true')}</script>`;
  await page.route('https://www.naivas.online/**',route=>route.fulfill({contentType:'text/html',body:html}));
  await page.goto('https://www.naivas.online/');
  await selectNaivasPickupStore(page,'GATEWAY MALL SYOKIMAU NAIVAS');
  assert.deepEqual(await confirmLocation(page,'naivas','Naivas pickup store',undefined,url=>page.goto(url)),{
    label:'GATEWAY MALL SYOKIMAU NAIVAS',branch:'GATEWAY MALL SYOKIMAU NAIVAS',confirmation:'store_pickup'
  });
},engine));
