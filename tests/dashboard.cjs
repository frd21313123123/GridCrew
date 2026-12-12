// Run from the repository root with Node, Playwright and the path to the
// game's ui/lib/ext/angular/angular.js. Browser stays offline. Output in .lab.
const {chromium}=require('playwright')
const fs=require('node:fs'),assert=require('node:assert/strict')
const app='client/ui/modules/apps/GridCrew/'
const html=fs.readFileSync(app+'app.html','utf8')
const source=process.argv[2]
assert(source && fs.existsSync(source),'Provide the local path to angular.js')
const angularJS=fs.readFileSync(source,'utf8')
const testName=process.env.GC_UI_PREFIX||'gc-thermal'
// Always use the same four temperature ranges, including on a clean checkout.
const readings=[]
fs.mkdirSync('.lab',{recursive:true})
async function run(browser,width,card){
  const page=await browser.newPage({viewport:{width,height:855}})
  page.setDefaultTimeout(4500)
  const errors=[]
  page.on('pageerror',e=>errors.push(String(e)))
  page.on('console',m=>{if(m.type()==='error')errors.push(m.text().slice(0,200))})
  await page.route('**/*',r=>r.abort())
  await page.setContent('<!doctype html><meta charset="utf-8"><style>body{margin:0;background:#364758}main{width:'+card+'px;height:690px;margin:12px auto}</style><main><grid-crew></grid-crew></main>')
  await page.addScriptTag({content:angularJS})
  await page.evaluate(html=>{
    window.actions=[]
    window.bngApi={engineLua(){},serializeToLua(m){actions.push(m);return '{}'}}
    angular.module('beamng.apps',[]).run(['$templateCache',function(c){
      c.put('/ui/modules/apps/GridCrew/app.html',html)
    }])
  },html)
  await page.addScriptTag({path:app+'app.js'})
  await page.evaluate(rows=>{
    const injector=angular.bootstrap(document,['beamng.apps'])
    const s=injector.get('$rootScope')
    const data={me:'a',level:'smallgrid',model:'etkc',speed:0,version:'0.6.0',online:true,mp:true,editor:{},stalls:[3],
      state:{pid:0,phase:'practice',admin:true,flag:'green',raceId:1,endsAt:3600,config:{wear:true,fullRepair:true,fullTime:60,
      series:'NASCAR',refuel:true,trackHeat:12,wearRate:1,repairTime:12,blankets:false},drivers:[{id:'a',name:'Test',team:3,position:1,lap:0,status:'active',lapStart:0}]}}
    if(!rows.length) rows=Array.from({length:62},(_,ix)=>({t:ix,tires:[15,53,91,129].map((lo,i)=>({
      celsius:lo+ix*.1,surface:[lo+7,lo+2,lo+ix*.3],core:lo-5,air:lo-19,brake:325,bias:-1.6,
      load:4500,kPa:231,km:15,peak:132,zoneWear:[24,21,23],gain:.97,wear:.24,compound:'Medium'}))}))
    for(const row of rows){
      data.now=row.t; data.speed=Math.round((row.speed||0)*3.6)
      data.vehicle={air:row.atm||17,trackTemp:row.track||25,ready:true,tires:row.tires,thermalMode:'active',
        thermalWindows:{Soft:[72,92],Medium:[80,102],Hard:[88,112]},canPressure:true,fuel:8,capacity:50,canTires:true,
        canFuel:true,canFullRepair:true,canBody:true,compound:'Medium',wear:row.tires[0].wear}
      s.$apply(()=>s.$broadcast('GridCrewView',angular.copy(data)))
    }
  },readings)
  const snap=async label=>page.locator('.gc-app').screenshot({path:'.lab/'+testName+'-'+card+'-'+label+'.png'})
  const hit=async text=>page.getByRole('button',{name:text,exact:true}).click()
  await hit('Шины')
  await page.locator('.tyre-card').first().waitFor()
  assert.equal(await page.locator('.tyre-card').count(),4)
  assert.equal(await page.locator('.strip').count(),12)
  await snap('heat')
  await page.locator('.tyre-card').last().click()
  assert.match(await page.locator('.gc-detail').innerText(),/Задняя правая/)
  const check=async label=>{
    const overflow=await page.locator('.gc-main,.gc-shell,.gc-temp,.tyre-card,.heat-head,.heat-legend,.psi-step,.pit-heat,.mini button,nav').evaluateAll(nodes=>nodes.filter(n=>n.offsetWidth&&n.scrollWidth>n.clientWidth+1).map(n=>n.className+' '+n.scrollWidth+' / '+n.clientWidth))
    assert.deepEqual(overflow,[],label+' '+overflow.join(' | '))
  }
  await check('heat')
  await hit('3D')
  assert.equal(await page.evaluate(()=>actions.find(m=>m.op==='heatMap').data.on),true)
  await page.locator('.heat-head button').last().click()
  assert.match(await page.locator('.heat-head').innerText(),/psi/)
  assert.equal(await page.locator('.trace polyline').count(),2)
  await page.locator('header button').click()
  assert.equal(await page.locator('.mini button').count(),4)
  await check('compact')
  await snap('mini')
  await page.locator('.mini button').nth(1).click()
  assert.match(await page.locator('.gc-detail').innerText(),/Передняя правая/)
  await hit('Бокс')
  await hit('Настроить')
  await page.locator('.psi-step button').first().click()
  await page.locator('.psi-step button').last().click()
  await check('strategy')
  await snap('pit')
  await hit('Вызвать бригаду')
  const order=await page.evaluate(()=>actions.find(m=>m.op==='order'))
  assert.equal(order.data.trimFront,-5)
  assert.equal(order.data.trimRear,5)
  await page.locator('nav button').nth(2).focus()
  await page.keyboard.press('Enter')
  assert.equal(await page.locator('.strip').count(),12)
  await page.keyboard.press('Tab')
  await page.keyboard.press('Tab')
  assert(await page.evaluate(()=>getComputedStyle(document.activeElement).outlineStyle==='solid'))
  await hit('Судья')
  const wear=page.locator('input[ng-model="cfg.wear"]')
  const rate=page.locator('input[ng-model="cfg.wearRate"]')
  assert.equal(await rate.inputValue(),'1')
  await wear.uncheck()
  assert.equal(await rate.count(),0)
  await wear.check()
  await rate.fill('1.75')
  await page.locator('input[ng-model="cfg.trackHeat"]').fill('-3')
  await page.locator('input[ng-model="cfg.blankets"]').check()
  await check('rules')
  await hit('Сохранить регламент')
  const cfg=await page.evaluate(()=>actions.find(m=>m.op==='config').data)
  assert(cfg.blankets && cfg.wear && cfg.wearRate===1.75 && cfg.trackHeat===-3)
  assert.deepEqual(errors,[])
  console.log(width,card,'OK 12 zones, chart, unit, mini, pressure, order, keyboard, rule changes')
  await page.close()
}
;(async()=>{
  const browser=await chromium.launch({executablePath:process.env.GC_BROWSER||undefined,headless:true})
  try{for(const dims of [[1280,446],[390,370],[390,335]]) await run(browser,...dims)}
  finally{await browser.close()}
})().catch(err=>{console.error(err);process.exitCode=1})
