import {waitForQuickmartSearch} from './quickmart_storefront.mjs';
import {discoverPickup} from './pickup_location.mjs';
import {loadCarrefourImages} from './carrefour_images.mjs';
import {waitForNaivasSearch,selectNaivasPickupStore} from './naivas_storefront.mjs';
// One temporary guest session per shopper/store. State never leaves this process.
import readline from 'node:readline';
import {remoteCheckout} from './remote_checkout.mjs';
import {restrictNetwork} from './public_network.mjs';
import {fileURLToPath} from 'node:url';
import {realpathSync} from 'node:fs';
import {openBrowserSession} from './browser_handoff.mjs';
import {verifyCarrefourCart} from './carrefour_cart.mjs';
import {verifyStoreCart} from './store_carts.mjs';
import {fillCart} from './cart_flow.mjs';
import {cartFailure} from './cart_errors.mjs';
import {locationFailure,locationProgress} from './location_errors.mjs';
import {selectAutomaticLocation} from './automatic_location.mjs';
import {readLocation, confirmLocation, confirmationError} from './delivery_location.mjs';
process.env.PLAYWRIGHT_BROWSERS_PATH ||= '0';
delete process.env.OPENAI_API_KEY;
delete process.env.ANTHROPIC_API_KEY;
delete process.env.OPENROUTER_API_KEY;
export async function runSession({input,emit,onSetup,onError,headless=true}) {
const setup = await new Promise(resolve=>input.once('line',line=>resolve(JSON.parse(line))));
const roots={carrefour:'https://www.carrefour.ke/mafken/en',quickmart:'https://www.quickmart.co.ke/',naivas:'https://www.naivas.online/',foodplus:'https://foodplus.co.ke/'};
let browser,page,confirmed,initialIdentity,busy=false,resume,starting=true,cartPlan;
let engine,contextOptions;
const remote = remoteCheckout(()=>page);
let remoteBusy=false;
const browserContext = (store, point) => ({
  ...(point ? {geolocation:point} : {}),
  ...(setup.remote_checkout ? {serviceWorkers: 'block'} : {}),
  // Quickmart's CDN rejects Playwright's default HeadlessChrome user agent
  // before it can render the delivery-location controls. This is a standard
  // desktop context, not a bypass of a challenge or access control.
  ...(store==='quickmart' ? {
    userAgent:'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    locale:'en-KE',
    timezoneId:'Africa/Nairobi'
  } : {})
});
const disconnected=()=>{emit({type:'closed'});process.exit(0);};
async function showWindow() {
  if(!headless){await page.bringToFront();return;}
  const next=await openBrowserSession({browser,page,
    launch:()=>engine.launch({headless:false,...(['quickmart','foodplus'].includes(setup.store)?{channel:'chromium'}:{})}),
    contextOptions,origin:new URL(roots[setup.store]).origin,
    verify:async candidate=>{
      if(confirmed) {
        const current=await readLocation(candidate,setup.store);
        if(JSON.stringify(current)!==JSON.stringify(confirmed))throw Error('location_changed');
      }
      if(cartPlan) {
        if(setup.store==='carrefour')await verifyCarrefourCart(candidate,cartPlan.products,cents);
        else await verifyStoreCart({page:candidate,plan:cartPlan,cents});
      }
    }});
  const previous=browser;
  previous.off('disconnected',disconnected);
  browser=next.browser;page=next.page;headless=false;
  browser.on('disconnected',disconnected);
  await previous.close();
}
const cents = value => {
  const match=String(value).replaceAll(',','').match(/^(\d+)(?:\.(\d{1,2}))?$/);
  if(!match)throw Error('invalid_price');
  return BigInt(match[1])*100n+BigInt((match[2]||'').padEnd(2,'0'));
};
async function navigate(url) {
  const response=await page.goto(url,{waitUntil:'domcontentloaded',timeout:30000});
  if(!response?.ok())throw Object.assign(Error('store_unavailable'),{httpStatus:response?.status()});
}
async function emitConfirmation(location) {
  const pickup = await discoverPickup(page, setup.store, location).catch(() => null);
  await assertLocation();
  emit({type:'confirmed', location:{...location, ...(pickup ? {pickup} : {})}});
}
const identity = (ignoreDialog = false) => readLocation(page, setup.store, {ignoreDialog});
async function assertLocation() {
  if(!confirmed)throw Error('location_unconfirmed');
  for(let i=0;i<6;i++) {
    try {
      const current=await identity();
      if(JSON.stringify(current)===JSON.stringify(confirmed))return;
    } catch {}
    await page.waitForTimeout(250);
  }
  throw Error('location_changed');
}

async function locateAutomatically(reload=false) {
  emit({type:'setup',status:'opening',message:'Selecting and confirming the nearby store automatically…'});
  let failure;
  for(let attempt=0;attempt<2;attempt++) {
    try {
      if(attempt || reload) {
        emit({type:'setup',status:'opening',stage:'loading_store',message:locationProgress('loading_store')});
        try {await navigate(setup.store==='carrefour'?roots.carrefour+'/search?keyword=milk':setup.store==='quickmart'?roots.quickmart+'shops/products/1/keyword-milk':setup.store==='foodplus'?roots.foodplus+'catalogsearch/result/?q=milk':roots.naivas+'search?q=milk');}
        catch(error){error.locationStage='loading_store';throw error;}
      }
      const {confirmation,...identity}=await selectAutomaticLocation(page,setup.store,setup.coordinates,navigate,stage=>emit({type:'setup',status:'opening',stage,message:locationProgress(stage)}));
      confirmed=identity;
      await emitConfirmation({area:setup.area,...identity,confirmation});
      return;
    } catch(error) {
      failure=locationFailure(setup.store,error);
      if(onError)await onError(error);
      if(error.message==='address_details_required' || [401,403].includes(error.httpStatus))break;
    }
  }
  emit({type:'setup',status:'unavailable',...failure});
}

async function pause(message) {
  if(setup.coordinates && !setup.remote_checkout)throw Error('location_unconfirmed');
  if(!setup.remote_checkout)await showWindow();
  const continued=new Promise(resolve=>{resume=resolve;});
  emit({type:'cart',status:'awaiting_input',message,verified:false});
  await continued;
  await assertLocation();
}
input.on('line',async line=>{
  let message;
  try {message=JSON.parse(line);}catch{return;}
  if(message.action==='remote') {
    if(!setup.remote_checkout || starting || remoteBusy || (busy && !resume)) {
      emit({type:'remote_reply',id:message.id,error:'remote_unavailable'});return;
    }
    remoteBusy=true;
    try {emit({type:'remote_reply',id:message.id,frame:await remote(message.input)});}
    catch {emit({type:'remote_reply',id:message.id,error:'remote_unavailable'});}
    finally {remoteBusy=false;}
    return;
  }
  if(message.action==='close'){await browser?.close();process.exit(0);}
  if(message.action==='open') {
    if(starting || (busy && !resume)) {
      emit({type:'window',status:'failed',message:'Wait for the current store operation to finish, then open its window.'});return;
    }
    busy=true;
    emit({type:'window',status:'opening'});
    try {
      await showWindow();
      emit({type:'window',status:'opened'});
    } catch {
      emit({type:'window',status:'failed',message:'The store window could not restore and verify this session. The original basket is retained; try opening it again.'});
    } finally {busy=false;}
    return;
  }
  if(message.action==='locate' && starting)return; // Initial setup will publish its result.
  if(message.action==='resume' && resume){const next=resume;resume=null;next();return;}
  if(busy){emit({type:'reply',id:message.id,error:'session_busy'});return;}
  busy=true;
  try {
    if(message.action==='locate' && setup.coordinates && !confirmed) {
      await locateAutomatically(true);
    } else if(message.action==='confirm') {
      const selected=await confirmLocation(page,setup.store,setup.area,initialIdentity,navigate);
      const {confirmation,...identity}=selected;
      confirmed=identity;
      await emitConfirmation({area:setup.area,...confirmed,...(confirmation?{confirmation}: {})});
    } else if(message.action==='search') {
      // A moved/expired location never falls back to the default area.
      await assertLocation();
      const url=setup.store==='quickmart'
        ? 'https://www.quickmart.co.ke/shops/products/'+confirmed.branch_id+'/keyword-'+encodeURIComponent(message.query)
        : roots[setup.store]+(setup.store==='foodplus'?'catalogsearch/result/?q=':setup.store==='naivas'?'search?q=':'/search?keyword=')+encodeURIComponent(message.query);
      await navigate(url);
      await assertLocation();
      if(setup.store==='naivas')await waitForNaivasSearch(page);
      else if(setup.store==='quickmart')await waitForQuickmartSearch(page);
      else await page.locator(setup.store==='quickmart'
        ? '#products-listing .productInfoJs, #frmProductSearchPaging input[name="recordDisplayCount"][value="0"]'
        : setup.store==='naivas' ? 'div.border-naivas-bg a span.line-clamp-2, h2:has-text("0 Search Results Found")'
        : setup.store==='foodplus' ? '.products-grid li.product-item, .message.notice:has-text("Your search returned no results")'
        : 'div.group a[href*="/p/"] span.line-clamp-2, img[src*="no-result-found.svg"]').first().waitFor({state:'attached',timeout:15000});
      if(setup.store==='carrefour')await loadCarrefourImages(page);
      await assertLocation();
      emit({type:'reply',id:message.id,html:await page.content()});
    } else if(message.action==='cart') {
      if(setup.store==='foodplus')throw Error('checkout_unavailable');
      if(message.plan.store!==setup.store || !Array.isArray(message.plan.products) || !message.plan.products.length)throw Error('invalid_basket');
      const domain=new URL(roots[setup.store]).hostname;
      for (const p of message.plan.products) {
        const url=new URL(p.url);
        if(url.protocol!=='https:' || ![domain,domain.replace(/^www\./,'')].includes(url.hostname) || url.username || url.password || url.port || !/^\d+$/.test(p.id) || !Number.isInteger(p.packs) || p.packs<1 || p.packs>50)throw Error('invalid_basket');
        cents(p.expected_price);
      }
      await assertLocation();
      const checkedNavigate=async url=>{await navigate(url);await assertLocation();};
      emit({type:'cart',status:'preparing',message:setup.store==='naivas'&&!setup.coordinates?'Preparing your Naivas basket. Delivery to your supplied area must be checked in Naivas checkout.':'Preparing your basket at the selected delivery location.'});
      // Adapters must follow the current page after a paused browser handoff.
      const livePage=new Proxy({}, {get:(_,key)=>typeof page[key]==='function'?page[key].bind(page):page[key]});
      const result=await fillCart({page:livePage,plan:{...message.plan,delivery:confirmed},navigate:checkedNavigate,cents,pause,
        emit:event=>emit({type:'cart',...event})});
      await assertLocation();
      if(result.verified)cartPlan=message.plan;
      emit({type:'cart',...result});
    }
  } catch(error) {
    const kind=['location_changed','location_unconfirmed','session_busy','invalid_basket','price_changed','cart_mismatch'].includes(error.message)?error.message:'store_unavailable';
    if(message.action==='confirm')emit({type:'confirmation_failed',message:confirmationError(setup.store,error)});
    else if(message.action==='cart')emit({type:'cart',...cartFailure(error)});
    else emit({type:'reply',id:message.id,error:kind});
    if(message.action!=='confirm' && (kind==='location_changed'||kind==='location_unconfirmed')){confirmed=null;emit({type:'invalidated'});}
  } finally {busy=false;}
});
input.on('close',async()=>{await browser?.close();process.exit(0);});
try {
  if(!roots[setup.store] || typeof setup.area!=='string' || setup.area.length>200)throw Error('invalid_setup');
  const {firefox,chromium}=await import('playwright');
  engine=['quickmart','foodplus'].includes(setup.store)?chromium:firefox;
  browser=await engine.launch({headless,...(['quickmart','foodplus'].includes(setup.store)?{channel:'chromium'}:{})});
  browser.on('disconnected',disconnected);
  const point=setup.coordinates;
  if(point && (![point.latitude,point.longitude,point.accuracy].every(Number.isFinite)||Math.abs(point.latitude)>90||Math.abs(point.longitude)>180||point.accuracy<0))throw Error('invalid_setup');
  contextOptions=browserContext(setup.store,point);
  const context=await browser.newContext(contextOptions);
  if(setup.remote_checkout)await restrictNetwork(context);
  if(point)await context.grantPermissions(['geolocation'],{origin: new URL(roots[setup.store]).origin});
  page=await context.newPage();
  if(point)emit({type:'setup',status:'opening',stage:'loading_store',message:locationProgress('loading_store')});
  for(let attempt=0;attempt<2;attempt++) {
    try {await navigate(setup.store==='carrefour' ? roots.carrefour+'/search?keyword=milk' : setup.store==='quickmart' ? roots.quickmart+'shops/products/1/keyword-milk' : setup.store==='foodplus'?roots.foodplus+'catalogsearch/result/?q=milk':roots.naivas+'search?q=milk');break;}
    catch(error){if(attempt===1 || [401,403].includes(error.httpStatus)){error.locationStage='loading_store';throw error;}}
  }
  try { initialIdentity=await identity(true); } catch {}
  if(onSetup)await onSetup(page);
  if(setup.store==='naivas' && setup.preferred_branch) {
    try {
      emit({type:'setup',status:'opening',message:'Selecting your saved Naivas store and verifying it…'});
      await selectNaivasPickupStore(page,setup.preferred_branch);
      const {confirmation,...identity}=await confirmLocation(page,'naivas',setup.area,initialIdentity,navigate);
      if(identity.branch!==setup.preferred_branch)throw Error('location_not_saved');
      confirmed=identity;
      await emitConfirmation({area:setup.area,...identity,confirmation});
    } catch {
      if(!setup.remote_checkout)await showWindow();
      emit({type:'setup',status:'awaiting_input',message:'Your saved Naivas store could not be verified. Select or change the branch in the Naivas window, then confirm it here.'});
    }
  } else if(point) {
    await locateAutomatically();
  } else {
  if(!setup.remote_checkout)await showWindow();
  emit({type:'setup',status:'awaiting_input',message:setup.store==='naivas'?'Choose Pick at store in Naivas, select your branch and press Confirm. Then return to Shopping Agent and press Confirm Naivas store. You can also save a delivery address; branch selection is used for rider pickup.':'Select your delivery area in this store window. For Quickmart press Continue after choosing the address; the selected branch will open automatically when you confirm. Confirm here only when the store accepts delivery to your area.'});
  }
  starting=false;
} catch(error) {
  if(onError)await onError(error);
  if(setup.coordinates && page && browser?.isConnected()) {
    starting=false;
    emit({type:'setup',status:'unavailable',...locationFailure(setup.store,error)});
  } else {
    emit({type:'setup_error',message:error.name==='TimeoutError'?'The store took too long to load. Retry delivery setup.':'The store browser could not open. Check the installed browser runtime and connection, then retry.'});
    emit({type:'closed'});await browser?.close();process.exit(1);
  }
}

}
if (process.argv[1] && realpathSync(process.argv[1])===fileURLToPath(import.meta.url)) {
  await runSession({input:readline.createInterface({input:process.stdin}),
    emit:event=>process.stdout.write(JSON.stringify(event)+'\n'),headless:true});
}
