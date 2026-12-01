export const naivasLocationSelector='button[data-slot="dropdown-menu-trigger"]:has(span.truncate)';
export const naivasSearchURL=query=>'https://www.naivas.online/search?q='+encodeURIComponent(query.trim());
export async function modernNaivas(page) {
  return await page.locator(naivasLocationSelector).count()>0 || await page.getByRole('button',{name:'Pick at store',exact:true}).count()>0;
}
export async function waitForNaivasSearch(page) {
  await page.waitForFunction(()=>{
    const main=document.querySelector('main');
    const text=main?.textContent || '';
    const count=text.match(/([\d,]+)\s+Result\(s\)/)?.[1];
    if(count==='0')return true;
    if(count && main.querySelector('div.group p.line-clamp-2'))return true;
    return Boolean(document.querySelector('div.border-naivas-bg a span.line-clamp-2')) || [...document.querySelectorAll('h2')].some(el=>/^\s*0 Search Results Found\s*$/.test(el.textContent));
  },null,{timeout:25000});
}
export async function readNaivasPickupStore(page) {
  const pickup=page.getByRole('button',{name:'Pick at store',exact:true}).filter({visible:true}).first();
  if(!await pickup.count()) {
    // The server renders the default delivery header before React restores
    // pickup mode. Do not commit to the address reader while that happens.
    const address=page.locator(naivasLocationSelector).filter({visible:true}).first();
    const label=await address.count()?(await address.innerText()).trim():'';
    if(label && !/^Nairobi,?\s*Kenya$|select.*address|your address/i.test(label))return null;
    try {await pickup.waitFor({state:'visible',timeout:15000});}
    catch(error) {if(error.name==='TimeoutError')return null;throw error;}
  }
  const dialog=page.getByRole('dialog').filter({hasText:'Nearest Stores'});
  // Navigation returns server-rendered controls before their click handlers
  // hydrate. Retry opening only when the preceding click had no effect.
  for(let attempt=0;attempt<3 && !await dialog.isVisible();attempt++) {
    await pickup.click();
    await dialog.waitFor({state:'visible',timeout:3000}).catch(()=>{});
  }
  await dialog.waitFor({state:'visible',timeout:10000});
  let name;
  try {
    const selected=dialog.locator('button[aria-pressed="true"]');
    // Stores arrive asynchronously after the picker opens. An immediate count
    // incorrectly treats a saved branch as an unconfirmed delivery address.
    await selected.waitFor({state:'visible',timeout:15000});
    // On reload Naivas initially selects its default branch, then restores the
    // saved branch. Re-read the selected name while waiting: capturing the
    // default once makes a successfully restored pickup look unconfirmed.
    try {
      await page.waitForFunction(()=>{
        const dialog=[...document.querySelectorAll('[role="dialog"]')].find(el=>el.textContent.includes('Nearest Stores'));
        const name=dialog?.querySelector('button[aria-pressed="true"] p')?.textContent.trim();
        return name && [...document.querySelectorAll('button')].some(el=>
          !dialog.contains(el) && el.getClientRects().length && el.textContent.trim()===name);
      },null,{timeout:10000});
      name=(await selected.locator('p').first().innerText()).trim();
    } catch(error) {
      if(error.name!=='TimeoutError')throw error;
      // A saved delivery address need not match a pickup branch.
      return null;
    }
  } finally {
    await dialog.getByRole('button',{name:'Close',exact:true}).click();
    await dialog.waitFor({state:'hidden',timeout:10000});
  }
  // The chooser preselects a default even before confirmation. Only the
  // storefront header proves that the shopper actually saved this branch.
  if(!name || /Nairobi,?\s*Kenya|select.*store/i.test(name))return null;
  try {await page.getByRole('button',{name,exact:true}).waitFor({state:'visible',timeout:5000});} catch {return null;}
  return {label:name,branch:name};
}
export async function readModernNaivasLocation(page) {
  const pickup=await readNaivasPickupStore(page);
  if(pickup)return pickup;
  const trigger=page.locator(naivasLocationSelector).filter({visible:true}).first();
  await trigger.waitFor({state:'visible',timeout:10000});
  await page.waitForFunction(selector=>[...document.querySelectorAll(selector)].some(el=>{
    const label=el.textContent.trim();return el.getClientRects().length && label && !/^Nairobi,?\s*Kenya$|select.*address|your address/i.test(label);
  }),naivasLocationSelector,{timeout:10000});
  return {label:(await trigger.innerText()).trim()};
}
export async function selectModernNaivasLocation(page,point,navigate,step) {
  step('opening_location');
  const selectAddress=page.getByRole('button',{name:'Select Address',exact:true});
  // Server-rendered controls can precede React hydration. Retry only opening
  // the menu, and only after verifying that the first click had no effect.
  for(let attempt=0;attempt<3 && !await selectAddress.isVisible();attempt++) {
    const trigger=page.locator(naivasLocationSelector).filter({visible:true}).first();
    if(await trigger.getAttribute('aria-expanded')!=='true')await trigger.click();
    await selectAddress.waitFor({state:'visible',timeout:5000}).catch(()=>{});
  }
  await selectAddress.click();
  const dialog=page.getByRole('dialog').filter({hasText:'Select your delivery address'});
  await dialog.waitFor({state:'visible',timeout:15000});
  step('loading_map');
  await dialog.getByRole('button',{name:'Locate Me',exact:true}).click();
  step('reverse_geocoding');
  await page.waitForFunction(()=>{
    const dialog=[...document.querySelectorAll('[role="dialog"]')].find(el=>el.textContent.includes('Select your delivery address'));
    const address=dialog && [...dialog.querySelectorAll('button')].find(el=>el.querySelector('div.truncate'));
    return address && address.textContent.trim() && !/your address\.*/i.test(address.textContent);
  },null,{timeout:25000});
  step('saving_location');
  await dialog.getByRole('button',{name:'Confirm Location',exact:true}).click();
  await dialog.waitFor({state:'hidden',timeout:25000});
  const details=page.getByRole('dialog').filter({hasText:'Delivery Address'});
  if(await details.isVisible())throw Error('address_details_required');
  step('verifying_location');
  const selected=await readModernNaivasLocation(page);
  step('retaining_location');
  await navigate(naivasSearchURL('milk'));
  const retained=await readModernNaivasLocation(page);
  if(retained.label!==selected.label)throw Error('location_not_saved');
  return {...retained,confirmation:'geolocation'};
}

// Reapply a saved public branch name in a fresh temporary retailer session.
// A preference alone is never accepted as proof of the current store identity.
export async function selectNaivasPickupStore(page, branch) {
  if(typeof branch!=='string' || !branch.trim() || branch.length>200)throw Error('invalid_saved_store');
  const pickup=page.getByRole('button',{name:'Pick at store',exact:true}).filter({visible:true}).first();
  await pickup.waitFor({state:'visible',timeout:15000});
  const dialog=page.getByRole('dialog').filter({hasText:'Nearest Stores'});
  for(let attempt=0;attempt<3 && !await dialog.isVisible();attempt++) {
    await pickup.click();
    await dialog.waitFor({state:'visible',timeout:3000}).catch(()=>{});
  }
  await dialog.waitFor({state:'visible',timeout:10000});
  const search=dialog.getByRole('textbox',{name:'Search for an area, street or building',exact:true});
  if(await search.count())await search.fill(branch);
  const option=dialog.getByRole('button').filter({has:page.getByText(branch,{exact:true})});
  await option.waitFor({state:'visible',timeout:15000});
  await option.click();
  await dialog.getByRole('button',{name:'Confirm',exact:true}).click();
  await dialog.waitFor({state:'hidden',timeout:15000});
  await page.getByRole('button',{name:branch,exact:true}).waitFor({state:'visible',timeout:15000});
}
