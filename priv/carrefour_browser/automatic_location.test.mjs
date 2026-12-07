import test, {before, after} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
process.env.PLAYWRIGHT_BROWSERS_PATH ||= '0';
const {chromium} = await import('playwright');
import {selectAutomaticLocation, distanceMeters, nearbyRadius} from './automatic_location.mjs';
let browser;
before(async () => { browser = await chromium.launch({headless: true, channel: 'chromium'}); });
after(async () => { await browser?.close(); });
const point = {latitude: -1.367, longitude: 36.936, accuracy: 100};
async function fixture(url, html, run, permissions = ['geolocation']) {
  const context = await browser.newContext({geolocation: point, permissions});
  const page = await context.newPage();
  try { await page.route('**/*', route => route.fulfill({contentType: 'text/html', body: html})); await page.goto(url); await run(page); }
  finally { await context.close(); }
}

test('location picker keeps GPS as a draft until explicit confirmation', async () => {
  const source = (await readFile(new URL('../../assets/js/location_picker.js', import.meta.url), 'utf8'))
    .replace('import L from "leaflet"', 'const L = {}');
  const html = `<div id="location"><form data-location-search><input data-location-query><button data-search-button>Search</button></form>
    <button data-use-location>Use my location</button><button data-use-map-centre>Map centre</button>
    <div data-search-results></div><p data-location-progress></p><p data-selected-address></p>
    <button data-confirm-location disabled>Use this location</button></div>`;
  await fixture('https://shop.test/', html, async page => {
    await page.evaluate(async source => {
      const {LocationPicker} = await import('data:text/javascript,' + encodeURIComponent(source));
      window.events = [];
      window.hook = {...LocationPicker, el: document.querySelector('#location'), handleEvent: () => {},
        pushEvent: (name, data, done) => {window.events.push({name, data}); done?.({accepted:false});}};
      window.hook.mounted();
    }, source);
    assert.deepEqual(await page.evaluate(() => window.events), []);
    await page.getByRole('button', {name: 'Use my location', exact:true}).click();
    await page.waitForFunction(() => window.hook.draft);
    assert.deepEqual(await page.evaluate(() => window.events), []);
    await page.getByRole('button', {name: 'Use this location', exact:true}).click();
    assert.deepEqual(await page.evaluate(() => window.events[0]), {
      name:'confirm-location', data:{coordinates:point, location_label:'Current location'}
    });
    assert.equal(await page.evaluate(() => localStorage.length), 0);
  });
});

const carrefourFixture=`
  <header><button onclick="document.querySelector('#address').hidden=false">Westlands<img src="Caret_Down_Arrow_for_address_location.svg"></button></header>
  <section id="address" hidden><input id="pac-input-add-address" class="pac-target-input"><div class="pac-item" onclick="window.wrongLocation=true">Far Road, Kenya</div><div class="pac-item" onclick="document.querySelector('#address').hidden=true;document.querySelector('#confirm').hidden=false;document.querySelector('#cookie').hidden=false">Nearby Road, Kenya</div></section>
  <div role="dialog" aria-label="Confirm delivery location" id="confirm" hidden><button onclick="document.querySelector('header button').firstChild.textContent='Nearby Road, Kenya';document.querySelector('#confirm').hidden=true">Yes, deliver to this location</button></div>
  <div id="cookie" hidden style="position:fixed;inset:0;z-index:9999;background:white"><button onclick="document.querySelector('#cookie').hidden=true">Accept All Cookies</button></div>
  <script>window.google={maps:{Geocoder:class {async geocode(request){const far=request.address?.includes('Far');return {results:[{formatted_address:'Nearby Road, Kenya',types:['route'],geometry:{location:{lat:()=>far?-1.2:-1.367,lng:()=>far?36.8:36.936}}}]}}}}};</script>`;

test('Carrefour resolves its own map address and confirms through the UI', () => fixture('https://www.carrefour.ke/', carrefourFixture, async page => {
    assert.equal((await selectAutomaticLocation(page, 'carrefour', point)).confirmation, 'geolocation');
    assert.equal(await page.locator('#pac-input-add-address').inputValue(), 'Nearby Road, Kenya');
    assert.equal(await page.evaluate(() => Boolean(window.wrongLocation)), false);
}));

test('Carrefour falls back from an unmatched premise to a nearby street',()=>fixture('https://www.carrefour.ke/',carrefourFixture,async page=>{
  await page.evaluate(()=>{
    const Original=google.maps.Geocoder;
    google.maps.Geocoder=class extends Original {async geocode(request){
      const response=await super.geocode(request);
      if(request.location)return {results:[{...response.results[0],formatted_address:'Unmatched Premise',types:['premise']},response.results[0]]};
      if(document.querySelector('input').value==='Unmatched Premise')response.results[0].geometry.location={lat:()=>-1.2,lng:()=>36.8};
      return response;
    }};
  });
  assert.equal((await selectAutomaticLocation(page,'carrefour',point)).confirmation,'geolocation');
  assert.equal(await page.locator('input').inputValue(),'Nearby Road, Kenya');
}));

test('Carrefour supports a plus-code address when no street result is available',()=>fixture('https://www.carrefour.ke/',carrefourFixture,async page=>{
  await page.evaluate(()=>{
    const Original=google.maps.Geocoder;
    google.maps.Geocoder=class extends Original {async geocode(request){const response=await super.geocode(request);if(request.location){response.results[0].formatted_address='6WPH+FP Syokimau, Kenya';response.results[0].types=['plus_code'];}return response;}};
  });
  assert.equal((await selectAutomaticLocation(page,'carrefour',point)).confirmation,'geolocation');
  assert.equal(await page.locator('input').inputValue(),'6WPH+FP Syokimau, Kenya');
}));

test('Carrefour dismisses a cookie banner that appears during address lookup',()=>fixture('https://www.carrefour.ke/',carrefourFixture,async page=>{
  await page.evaluate(()=>{
    const Original=google.maps.Geocoder;
    google.maps.Geocoder=class extends Original {async geocode(request){if(request.location)document.querySelector('#cookie').hidden=false;return super.geocode(request);}};
  });
  assert.equal((await selectAutomaticLocation(page,'carrefour',point)).confirmation,'geolocation');
}));

test('Carrefour rechecks suggestions replaced while their addresses are being verified',()=>fixture('https://www.carrefour.ke/',carrefourFixture,async page=>{
  await page.evaluate(()=>{
    document.querySelectorAll('.pac-item')[1].textContent='Old Nearby Road, Kenya';
    const Original=google.maps.Geocoder;
    google.maps.Geocoder=class extends Original {async geocode(request){
      if(request.address?.startsWith('Old Nearby'))document.querySelectorAll('.pac-item')[1].textContent='Nearby Road, Kenya';
      return super.geocode(request);
    }};
  });
  assert.equal((await selectAutomaticLocation(page,'carrefour',point)).confirmation,'geolocation');
}));

test('Quickmart uses native GPS and the resolver-selected branch', () => fixture('https://www.quickmart.co.ke/home', `
  <span class="js-location-address">Enter your delivery address</span>
  <button onclick="navigator.geolocation.getCurrentPosition(p=>{document.querySelector('.js-location-address').textContent='Nearby location';document.querySelector('#nearest').hidden=false;})">Use My Current Location</button>
  <div id="nearest" hidden>Closest branch <button onclick="document.querySelector('#nearest').hidden=true;document.querySelector('#branch').hidden=false">Continue</button></div>
  <div id="branch" hidden><a class="navigation-link" href="/7701">Nearby Quickmart</a></div>`, async page => {
    const location = await selectAutomaticLocation(page, 'quickmart', point, async url => {
      assert.equal(new URL(url).pathname, '/7701');
      await page.setContent('<span class="js-location-address">Nearby location</span><h6>Nearby Quickmart</h6><a href="/shops/report-spam/73">Report</a>');
    });
    assert.equal(location.branch_id, '73');
    assert.equal(location.confirmation, 'geolocation');
}));

function naivasFixture(save=true) {
  return `
  <span class="geoLocation">Nairobi, Kenya</span>
  <button data-drawer-show="address_drawer" onclick="document.querySelector('#address_drawer').hidden=false;document.querySelector('#address_drawer').setAttribute('role','dialog')">Change</button>
  <div id="address_drawer" hidden>
    <button id="close-address-drawer" onclick="document.querySelector('#address_drawer').hidden=true;document.querySelector('#address_drawer').removeAttribute('role')">Close menu</button>
    <button onclick="document.querySelector('#form').hidden=false;document.querySelector('#address_drawer').setAttribute('role','dialog')">Add New Address</button>
    <div id="form" hidden><input id="address-input_map_drawer" class="pac-target-input">
    <div class="pac-item" onclick="window.selected=true">Nearby Road, Kenya</div>
    <button onclick="if(window.selected && ${save}){localStorage.setItem('address','Nearby Road, Kenya');document.querySelector('.geoLocation').textContent='Nearby Road, Kenya';}document.querySelector('#address_drawer').hidden=true;document.querySelector('#address_drawer').removeAttribute('role')">Save Address</button></div>
  </div>
  <script>
    window.Livewire={find:()=>({get:key=>window.selected?(key==='latitude'?-1.367:36.936):null})};window.Alpine={};
    document.querySelector('.geoLocation').textContent=localStorage.getItem('address')||'Nairobi, Kenya';
    window.google={maps:{Geocoder:class {async geocode(request){const far=request.address==='Nairobi, Kenya';return {results:[{formatted_address:'Nearby Road, Kenya',types:['route'],geometry:{location:{lat:()=>far?-1.28:-1.367,lng:()=>far?36.8:36.936}}}]}}}}};
  </script>`;
}

test('Naivas selects a nearby address, saves it and verifies persistence without an override',()=>fixture('https://www.naivas.online/',naivasFixture(),async page=>{
  const result=await selectAutomaticLocation(page,'naivas',point,async url=>{assert.equal(new URL(url).pathname,'/search');await page.reload();});
  assert.equal(result.label,'Nearby Road, Kenya');
  assert.equal(result.confirmation,'geolocation');
}));

test('Naivas ignores suggestions covered by a duplicate autocomplete overlay',()=>fixture('https://www.naivas.online/',naivasFixture(),async page=>{
  await page.evaluate(()=>{
    const item=document.querySelector('.pac-item');
    item.style.cssText='position:absolute;left:200px;top:200px;width:300px;height:40px;z-index:2;background:white';
    const covered=item.cloneNode(true);covered.style.zIndex='1';
    covered.setAttribute('onclick','window.wrongLocation=true');
    item.before(covered);
  });
  assert.equal((await selectAutomaticLocation(page,'naivas',point)).confirmation,'geolocation');
  assert.equal(await page.evaluate(()=>Boolean(window.wrongLocation)),false);
}));

test('Naivas waits for asynchronous map coordinates before saving',()=>fixture('https://www.naivas.online/',naivasFixture(),async page=>{
  await page.evaluate(()=>{
    document.querySelector('.pac-item').setAttribute('onclick','window.selected=true;setTimeout(()=>window.nativeReady=true,300)');
    window.Livewire.find=()=>({get:key=>window.nativeReady?(key==='latitude'?-1.367:36.936):null});
    const save=Array.from(document.querySelectorAll('button')).find(b=>b.textContent==='Save Address');
    save.setAttribute('onclick','if(!window.nativeReady)window.savedTooEarly=true;'+save.getAttribute('onclick'));
  });
  assert.equal((await selectAutomaticLocation(page,'naivas',point)).confirmation,'geolocation');
  assert.equal(await page.evaluate(()=>Boolean(window.savedTooEarly)),false);
}));

test('Naivas can report the abbreviated street of a geocoded premise',()=>fixture('https://www.naivas.online/',naivasFixture(),async page=>{
  await page.evaluate(()=>{
    const Original=google.maps.Geocoder;
    google.maps.Geocoder=class extends Original {async geocode(request){const result=await super.geocode(request);if(request.location)result.results[0].formatted_address='Health Centre, Nearby Road, Kenya';return result;}};
    const save=Array.from(document.querySelectorAll('button')).find(b=>b.textContent==='Save Address');
    save.setAttribute('onclick',save.getAttribute('onclick').replace("textContent='Nearby Road, Kenya'","textContent='Nearby Road'"));
  });
  assert.equal((await selectAutomaticLocation(page,'naivas',point)).label,'Nearby Road');
}));

test('Naivas accepts a short saved neighbourhood name after verifying map coordinates',()=>fixture('https://www.naivas.online/',naivasFixture(),async page=>{
  await page.evaluate(()=>{
    const Original=google.maps.Geocoder;
    google.maps.Geocoder=class extends Original {async geocode(request){const response=await super.geocode(request);if(request.location)response.results[0].formatted_address='Ruaka, Kenya';return response;}};
    const save=Array.from(document.querySelectorAll('button')).find(b=>b.textContent==='Save Address');
    save.setAttribute('onclick',save.getAttribute('onclick').replace("textContent='Nearby Road, Kenya'","textContent='Ruaka'"));
  });
  assert.equal((await selectAutomaticLocation(page,'naivas',point)).label,'Ruaka');
}));

test('Naivas verifies a saved estate alias geographically without saving a second address',()=>fixture('https://www.naivas.online/',naivasFixture(),async page=>{
  await page.evaluate(()=>{
    const Original=google.maps.Geocoder;
    google.maps.Geocoder=class extends Original {async geocode(request){const response=await super.geocode(request);if(request.location)response.results[0].formatted_address='Destinations Kenya Safari, Pridelands, Kenya';return response;}};
    const save=Array.from(document.querySelectorAll('button')).find(b=>b.textContent==='Save Address');
    save.setAttribute('onclick',"window.saves=(window.saves||0)+1;"+save.getAttribute('onclick').replaceAll('Nearby Road, Kenya','Greatwall Gardens,'));
  });
  const result=await selectAutomaticLocation(page,'naivas',point,async()=>{
    assert.equal(await page.evaluate(()=>window.saves),1);
    await page.reload();
  });
  assert.equal(result.label,'Greatwall Gardens,');
  assert.equal(result.confirmation,'geolocation');
  assert.equal(await page.locator('#address_drawer').isVisible(),false);
}));

test('Naivas rejects a saved alias that resolves outside the selected area',()=>fixture('https://www.naivas.online/',naivasFixture(),async page=>{
  await page.evaluate(()=>{
    const Original=google.maps.Geocoder;
    google.maps.Geocoder=class extends Original {async geocode(request){const response=await super.geocode(request);if(request.address==='Distant Estate')response.results[0].geometry.location={lat:()=>-1.2,lng:()=>36.8};return response;}};
    const save=Array.from(document.querySelectorAll('button')).find(b=>b.textContent==='Save Address');
    save.setAttribute('onclick',save.getAttribute('onclick').replaceAll('Nearby Road, Kenya','Distant Estate'));
  });
  await assert.rejects(selectAutomaticLocation(page,'naivas',point),/location_not_saved/);
}));

test('Naivas never marks its unchanged default location as automatically confirmed',()=>fixture('https://www.naivas.online/',naivasFixture(false),async page=>{
  await assert.rejects(selectAutomaticLocation(page,'naivas',point),/location_not_saved/);
}));

test('location picker permission denial sends no pin and keeps GPS retry usable', async () => {
  const source = (await readFile(new URL('../../assets/js/location_picker.js', import.meta.url), 'utf8'))
    .replace('import L from "leaflet"', 'const L = {}');
  const html = `<div id="location"><form data-location-search><input data-location-query><button data-search-button>Search</button></form>
    <button data-use-location>Use my location</button><button data-use-map-centre>Map centre</button>
    <div data-search-results></div><p data-location-progress></p><p data-selected-address></p>
    <button data-confirm-location disabled>Use this location</button></div>`;
  await fixture('https://shop.test/', html, async page => {
    await page.evaluate(async source => {
      const {LocationPicker} = await import('data:text/javascript,' + encodeURIComponent(source));
      window.events = [];
      Object.defineProperty(navigator, 'geolocation', {value:{getCurrentPosition: (_ok, error) => error({code:1})}});
      window.hook = {...LocationPicker, el:document.querySelector('#location'), handleEvent:()=>{},
        pushEvent:(name, data)=>window.events.push({name, data})};
      window.hook.mounted();
    }, source);
    await page.getByRole('button', {name:'Use my location', exact:true}).click();
    assert.deepEqual(await page.evaluate(() => window.events), []);
    assert.equal(await page.getByRole('button', {name:'Use my location', exact:true}).isEnabled(), true);
    assert.equal(await page.getByRole('button', {name:'Use this location', exact:true}).isEnabled(), false);
    assert.match(await page.locator('[data-location-progress]').textContent(), /Location access was unavailable/);
  }, []);
});

test('location distance separates a nearby street from a remote namesake', () => {
  assert.equal(distanceMeters(point, point), 0);
  assert.ok(distanceMeters(point, {latitude: -1.368, longitude: 36.936}) < 2000);
  assert.ok(distanceMeters(point, {latitude: -1.2, longitude: 36.8}) > 2000);
});

test('coarse browser locations get a bounded nearby-address tolerance',()=>{
  assert.equal(nearbyRadius({...point,accuracy:100}),2000);
  assert.equal(nearbyRadius({...point,accuracy:1800}),3600);
  assert.equal(nearbyRadius({...point,accuracy:10000}),5000);
});

test('Naivas React GPS pin opens required details without claiming confirmation',()=>fixture('https://www.naivas.online/',`
  <button data-slot="dropdown-menu-trigger" onclick="document.querySelector('#select').hidden=false"><span class="truncate">Nairobi, Kenya</span></button>
  <button id="select" hidden onclick="document.querySelector('#map').hidden=false">Select Address</button>
  <div role="dialog" id="map" hidden>Select your delivery address
    <button><div class="truncate" id="address">Your address...</div></button>
    <button onclick="navigator.geolocation.getCurrentPosition(p=>{window.usedPoint=[p.coords.latitude,p.coords.longitude];document.querySelector('#address').textContent='Gateway Mall';})">Locate Me</button>
    <button onclick="document.querySelector('#map').hidden=true;document.querySelector('#details').hidden=false">Confirm Location</button>
  </div>
  <div role="dialog" id="details" hidden>Delivery Address <input aria-label="Phone number"><button onclick="window.saved=true">Save changes</button></div>
`,async page=>{
  await assert.rejects(selectAutomaticLocation(page,'naivas',point),/address_details_required/);
  assert.deepEqual(await page.evaluate(()=>window.usedPoint),[point.latitude,point.longitude]);
  assert.equal(await page.evaluate(()=>Boolean(window.saved)),false);
}));

test('location autocomplete opens accessible suggestions and selects with the keyboard', async () => {
  const source = (await readFile(new URL('../../assets/js/location_picker.js', import.meta.url), 'utf8'))
    .replace('import L from "leaflet"', 'const L = {}');
  const html = `<div id="location" data-autocomplete="true"><form data-location-search>
    <input data-location-query role="combobox" aria-expanded="false" aria-controls="matches">
    <button data-search-button>Search</button></form><button data-use-location>GPS</button>
    <button data-use-map-centre>Map centre</button><div id="matches" data-search-results role="listbox" hidden></div>
    <p data-location-progress></p><p data-selected-address></p><button data-confirm-location disabled>Use this location</button></div>`;
  await fixture('https://shop.test/', html, async page => {
    await page.evaluate(async source => {
      const {LocationPicker} = await import('data:text/javascript,' + encodeURIComponent(source));
      const handlers = {};
      window.events = [];
      window.hook = {...LocationPicker, el:document.querySelector('#location'),
        handleEvent:(name, fn)=>handlers[name]=fn,
        pushEvent:(name, data)=>{
          window.events.push({name, data});
          if (name==='suggest-location') handlers['location-picker:suggestions']({request_id:data.request_id,
            places:[{label:'Syokimau, Kenya', latitude:-1.36, longitude:36.92}]});
        }};
      window.hook.mounted();
    }, source);
    const input = page.getByRole('combobox');
    await input.fill('Syokimau');
    await page.getByRole('option', {name:'Syokimau, Kenya'}).waitFor();
    assert.equal(await input.getAttribute('aria-expanded'), 'true');
    await input.press('ArrowDown');
    assert.equal(await input.getAttribute('aria-activedescendant'), 'location-option-0');
    await input.press('Enter');
    assert.equal(await page.locator('[data-selected-address]').innerText(), 'Syokimau, Kenya');
    assert.equal(await input.getAttribute('aria-expanded'), 'false');
    assert.equal(await page.getByRole('button',{name:'Use this location'}).isEnabled(), true);
    assert.deepEqual(await page.evaluate(()=>window.events.map(event=>event.name)), ['suggest-location']);
  });
});

test('remembered location survives a real page reload without another location choice', async () => {
  const source = (await readFile(new URL('../../assets/js/location_picker.js', import.meta.url), 'utf8'))
    .replace('import L from "leaflet"', 'const L = {}');
  const html = `<div id="location"><form data-location-search><input data-location-query><button data-search-button>Search</button></form>
    <button data-use-location>GPS</button><button data-use-map-centre>Map centre</button><div data-search-results hidden></div>
    <p data-location-progress></p><p data-selected-address></p><button data-confirm-location disabled>Use this location</button></div>`;
  await fixture('https://shop.test/', html, async page => {
    const mount = () => page.evaluate(async source => {
      const {LocationPicker} = await import('data:text/javascript,' + encodeURIComponent(source));
      window.events = [];
      window.hook = {...LocationPicker, el:document.querySelector('#location'), handleEvent:()=>{},
        pushEvent:(name, data, done)=>{
          window.events.push(name);
          done?.({accepted:true, changed:false, location:{coordinates:data.coordinates, label:data.location_label}});
        }};
      window.hook.mounted();
    }, source);
    await mount();
    await page.evaluate(() => window.hook.choose({latitude:-1.36, longitude:36.92, accuracy:0}, 'Saved entrance'));
    await page.getByRole('button',{name:'Use this location'}).click();
    await page.reload();
    await mount();
    assert.deepEqual(await page.evaluate(()=>window.events), ['restore-location']);
    assert.equal(await page.evaluate(()=>window.hook.confirmed.label), 'Saved entrance');
  });
});
