import test from 'node:test';
import assert from 'node:assert/strict';
import {pickupPoint, discoverPickup} from './pickup_location.mjs';
process.env.PLAYWRIGHT_BROWSERS_PATH ||= '0';
const {firefox}=await import('playwright');

test('pickup points require exact branch identity and physical coordinates',()=>{
  assert.equal(pickupPoint({name:'Another store',latitude:-1,longitude:36},'Gateway'),null);
  assert.equal(pickupPoint({name:'Gateway',latitude:null,longitude:36},'Gateway'),null);
  assert.equal(pickupPoint({name:'Gateway',latitude:0,longitude:0},'Gateway'),null);
  assert.equal(pickupPoint({name:'Gateway',latitude:100,longitude:36},'Gateway'),null);
  assert.deepEqual(pickupPoint({id:73,name:'Gateway',latitude:'-1.36',longitude:'36.92'},'Gateway'),{name:'Gateway',latitude:-1.36,longitude:36.92,retailer_id:'73'});
});

test('Naivas learns the selected inventory branch, never the customer address',async()=>{
 const browser=await firefox.launch({headless:true});
 try {
  const page=await browser.newPage();
  await page.route('https://www.naivas.online/**',route=>route.fulfill({body:'<p>Naivas</p>'}));
  await page.route('https://app.naivas.online/api/v1/customer/inventory-sources?**',route=>route.fulfill({contentType:'application/json',headers:{'Access-Control-Allow-Origin':'https://www.naivas.online','Access-Control-Allow-Credentials':'true','Access-Control-Allow-Headers':'*'},body:JSON.stringify({data:[{id:73,name:'Gateway',latitude:'-1.36',longitude:'36.92'},{id:74,name:'Other branch',latitude:0,longitude:35}]})}));
  await page.goto('https://www.naivas.online/');
  assert.deepEqual(await discoverPickup(page,'naivas',{branch:'Gateway',label:'Customer address'}),{name:'Gateway',latitude:-1.36,longitude:36.92,retailer_id:'73'});
  assert.equal(await discoverPickup(page,'naivas',{label:'Customer address',latitude:-1,longitude:36}),null);
  assert.equal(await discoverPickup(page,'naivas',{branch:'Missing branch'}),null);
 } finally {await browser.close();}
});
