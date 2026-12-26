const {chromium}=require(process.env.PLAYWRIGHT_MODULE || 'playwright');
const assert=require('node:assert/strict');
const rpcUrl='http://127.0.0.1:8766';
async function rpc(method, params=[]){const r=await fetch(rpcUrl,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({jsonrpc:'2.0',id:1,method,params})}).then(r=>r.json());if(r.error)throw Error(r.error.message);return r.result;}
(async()=>{
const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH,args:['--no-sandbox']});
try{
const page=await browser.newPage({viewport:{width:1440,height:1060}}), errors=[];
page.on('pageerror',e=>errors.push(String(e)));
await page.exposeFunction('anvilRPC', (method,params)=>rpc(method==='eth_requestAccounts'?'eth_accounts':method,params));
await page.addInitScript(()=>{window.ethereum={request:({method,params=[]})=>window.anvilRPC(method,params),on(){}};});
const appOrigin=new URL(rpcUrl);appOrigin.port='8765';
const external=[];
await page.route('**/*', route=>{
 if(new URL(route.request().url()).origin===appOrigin.origin)return route.continue();
 external.push(route.request().url());return route.abort();
});
await page.goto('http://127.0.0.1:8765/app/');
const has=async(sel,str)=>page.waitForFunction(([a,b])=>document.querySelector(a).textContent.includes(b),[sel,str],{timeout:10000});
await page.locator('#judgeRun').click();await has('#judgeSceneTitle','Public bids can be sniped');
await has('#judgeSceneTitle','Seal the bid');
assert.match(await page.locator('#judgeEvidence').innerText(),/0\.01 tBNB.*0x[a-f0-9]{64}/);
await has('#judgeEvidence','3 lots @ 0.002 tBNB');
await has('#judgeEvidence','0.004 tBNB refund');
await page.waitForFunction(()=>document.querySelector('#judgePause').disabled);
await page.locator('#judgeRun').click();await page.locator('#judgePause').click();
await page.locator('#judgeNext').click();await has('#judgeSceneTitle','Seal the bid');
await page.locator('#judgeBack').click();await has('#judgeSceneTitle','Public bids can be sniped');
assert.equal(await page.locator('#judgeSteps [aria-current=step]').count(),1);
await has('#phaseTitle','Commit your sealed bid');
await page.locator('#primary').click();await has('#status','Commit sealed');
assert.match(await page.locator('#mempool').innerText(),/0x[a-f0-9]{64}/);
assert.doesNotMatch(await page.locator('#mempool').innerText(),/0\.003/);
await page.locator('#privateView').click();await has('#mempool','0.003 tBNB');
await page.locator('#secondary').click();await page.locator('#primary').click();await page.locator('#primary').click();
await has('#ledger','0.002 tBNB');await has('#ledger','0.004 tBNB');
await page.locator('#graduate').click();await has('#ledger','Mock hook complete');
await page.locator('#primary').click();await has('#ledgerNote','Claim complete');
await page.setViewportSize({width:360,height:780});
assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth),360);
await page.locator('#proofs details').first().locator('summary').click();
assert.equal(await page.locator('#proofs details[open]').count(),1);
await page.setViewportSize({width:1440,height:1060});
await page.locator('#liveTab').click();assert.match(process.env.GATE || '', /^0x[a-fA-F0-9]{40}$/);await page.locator('#gateAddress').fill(process.env.GATE);
await page.locator('#connect').click();await has('#status','Connected.');
await page.locator('#recipient').fill('0x0000000000000000000000000000000000000500');
await page.locator('#primary').click();await has('#status','Transaction confirmed');
assert.match(await page.locator('#tx').getAttribute('href'),/testnet.bscscan.com\/tx\/0x[a-f0-9]{64}$/);
await rpc('evm_increaseTime',[1300]);await rpc('evm_mine');
await page.locator('#refresh').click();await has('#phaseTitle','Reveal your bid');
await page.locator('#primary').click();await has('#status','Transaction confirmed');
await rpc('evm_increaseTime',[1300]);await rpc('evm_mine');
await page.locator('#refresh').click();await has('#phaseTitle','Settle at one clearing price');
await page.locator('#primary').click();await has('#phaseTitle','Claim tokens and refund');await has('#ledger','0.007 tBNB');
await page.locator('#graduate').click();await has('#ledger','Quote released');
await page.locator('#primary').click();await has('#ledgerNote','Claim complete');
assert.deepEqual(errors,[]);assert.deepEqual(external,[]);console.log('Chromium judge autoplay/manual navigation, preview, 360px layout and chain-97 Anvil wallet flow: passed');
}finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
