// Shared public catalogue only: never receives delivery pins, accounts or carts.
import readline from 'node:readline';
import {waitForNaivasSearch,naivasSearchURL} from './naivas_storefront.mjs';
process.env.PLAYWRIGHT_BROWSERS_PATH ||= '0';
const {firefox} = await import('playwright');
let browser, page;
const input = readline.createInterface({input:process.stdin});
input.on('close', () => {browser?.close().catch(()=>{});});
process.stdout.on('error', () => {browser?.close().finally(()=>process.exit(0));});
const emit = result => process.stdout.write(JSON.stringify(result)+'\n');
try {
  for await (const line of input) {
    try {
      const {query} = JSON.parse(line);
      if (typeof query !== 'string' || !query.trim() || query.length>500) throw Error('invalid_query');
      if (!browser) {
        browser = await firefox.launch({headless:true,timeout:10000});
        const context = await browser.newContext();
        // Images remain in the DOM for product IDs/URLs; downloading their
        // pixels, fonts and videos is unnecessary for catalogue extraction.
        await context.route('**/*', route => ['image','font','media'].includes(route.request().resourceType()) ? route.abort() : route.continue());
        page = await context.newPage();
      }
      const response = await page.goto(naivasSearchURL(query),{waitUntil:'domcontentloaded',timeout:25000});
      if (!response?.ok()) {emit({error:'browser_http_error',status:response?.status() || 0});continue;}
      await waitForNaivasSearch(page);
      emit({html:await page.content()});
    } catch (error) {
      emit({error:error.name==='TimeoutError'?'browser_timeout':error.message==='invalid_query'?'invalid_query':'browser_search_failed'});
      await browser?.close().catch(()=>{});browser=null;page=null;
    }
  }
} finally {await browser?.close().catch(()=>{});}
