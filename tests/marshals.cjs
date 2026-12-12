// Run offline with Playwright and the path to the game's AngularJS runtime.
// Deliberately put the app inside a clipped, transformed HUD rectangle.
const assert=require('node:assert/strict')
const fs=require('node:fs')
const {chromium}=require('playwright')
const folder='client/ui/modules/apps/GridCrew/'
const html=fs.readFileSync(folder+'app.html','utf8')
const angularJS=fs.readFileSync(process.argv[2],'utf8')
fs.mkdirSync('.lab',{recursive:true})
async function run(browser,width,height,card){
  const page=await browser.newPage({viewport:{width,height},reducedMotion:'reduce'})
  page.setDefaultTimeout(4500)
  const errors=[]
  page.on('pageerror',e=>errors.push(String(e)))
  page.on('console',m=>{if(m.type()==='error')errors.push(m.text().slice(0,200))})
  await page.route('**/*',r=>r.abort())
  await page.setContent('<!doctype html><meta charset="utf-8"><style>body{margin:0;background:#415361}main{transform:translate(15px,45px);overflow:hidden;width:'+card+'px;height:610px}</style><main><grid-crew></grid-crew></main>')
  await page.addScriptTag({content:angularJS})
  await page.evaluate(html=>{
    window.actions=[]
    window.bngApi={engineLua(){},serializeToLua(m){actions.push(m);return '{}'}}
    angular.module('beamng.apps',[]).run(['$templateCache',c=>c.put('/ui/modules/apps/GridCrew/app.html',html)])
  },html)
  await page.addScriptTag({path:folder+'app.js'})
  await page.evaluate(()=>{
    const root=angular.bootstrap(document,['beamng.apps']).get('$rootScope')
    const data={me:'a',level:'daytonaspeedway',track:'Daytona',model:'etkc',speed:76,online:true,mp:true,editor:{},stalls:[3],
      now:50,state:{admin:true,host:true,phase:'race',raceId:1,startAt:5,flag:'green',flagSeq:0,flagAt:5,
      logbook:{},control:{mode:'ready'},config:{series:'NASCAR',scSpeed:88,laps:10},
      drivers:[{id:'a',status:'active',lap:1,position:2,grid:2,team:3,name:'Пилот'}, {id:'b',status:'active',name:'Алексей',position:1,team:1}]}}
    window.render=(p={})=>{
      const a=data.state
      if(p.now!==undefined)data.now=p.now
      if(p.online!==undefined)data.online=p.online
      if(p.flag){a.flag=p.flag; a.flagSeq++;a.flagAt=data.now}
      Object.assign(a,p.a||{})
      Object.assign(a.drivers[0],p.me||{})
      root.$apply(()=>root.$broadcast('GridCrewView',angular.copy(data)))
    }
    window.render()
  })
  const cue=page.locator('.gc-race-signal')
  const hit=async name=>page.getByRole('button',{name,exact:true}).click()
  const send=p=>page.evaluate(p=>window.render(p),p)
  const last=()=>page.evaluate(()=>actions[actions.length-1])
  const position=async centered=>{
    const rect=await cue.boundingBox()
    assert.ok(rect && Math.abs(rect.x+rect.width/2-width/2)<1 && rect.x>=0 && rect.y>0,JSON.stringify(rect))
    if(centered)assert.ok(Math.abs(rect.y+rect.height/2-height/2)<1,JSON.stringify(rect))
    else assert.ok(rect.y+rect.height<height*.19,JSON.stringify(rect))
    assert.equal(await cue.evaluate(el=>getComputedStyle(el).pointerEvents),'none')
    const wide=await cue.evaluate(el=>el.scrollWidth>el.clientWidth+1)
    assert.equal(wide,false)
  }
  assert.equal(await cue.count(),0,'old green must not pulse on connection')
  await page.locator('header button').click()
  for (const [flag,label] of Object.entries({doubleYellow:'Двойной',red:'Красный',yellow:'Жёлтый',blue:'Синий',black:'Чёрный',white:'Белый',checkered:'Финиш',VSC:'Виртуальная',green:'Зелёный'})){
    await send({flag})
    await position(true)
    assert.ok((await cue.textContent()).includes(label))
    if(['doubleYellow','checkered','red'].includes(flag))await cue.screenshot({path:'.lab/gc070-'+width+'-'+flag+'.png'})
    await send({now:53})
    await send({now:50})
  }
  await send({now:61,flag:'SC',a:{control:{mode:'deploy',pits:'closed'}},me:{follow:{ahead:'b',i:2,gap:61,max:45}}})
  await position(true)
  await page.screenshot({path:'.lab/gc070-'+width+'-call.png'})
  await send({now:64})
  await position(false)
  await send({now:65,flag:'SC'})
  await position(true)
  await send({now:68,me:{ruling:{kind:'review',text:'Обгон под флагом · Алексей',at:68}}})
  await position(false)
  await page.screenshot({path:'.lab/gc070-'+width+'-compact.png'})
  await send({now:70,a:{restarting:true,control:{mode:'inLap',twoWide:true,pits:'open'}},me:{ruling:null,follow:{ahead:'b',row:2,lane:'outside'}}})
  await position(true)
  assert.ok((await cue.textContent()).includes('снаружи'))
  await hit('Внешний ряд')
  assert.deepEqual(await last(),{op:'choose',data:{lane:'outside'}})
  await send({now:72,flag:'green',a:{restarting:false,control:{mode:'ready'},logbook:[{id:7,target:'a',lap:2,at:68,text:'Пит-лейн · 99 / 88 км/ч'}]},me:{follow:null}})
  await send({now:76})
  assert.equal(await cue.count(),0)
  await page.locator('header button').click()
  await hit('Судья')
  await hit('Выпустить SC')
  assert.deepEqual(await last(),{op:'flag',data:{flag:'SC'}})
  await page.locator('.gc-case').first().click()
  await page.getByLabel('Вид решения').selectOption({label:'Stop & Go'})
  await page.getByLabel('Величина штрафа').fill('10')
  await page.locator('.gc-main').evaluate(e=>e.scrollTop=0)
  await page.locator('.gc-app').screenshot({path:'.lab/gc070-'+width+'-steward.png'})
  const overflow=await page.locator('.gc-main,.gc-shell,.gc-review,.gc-sc-card,.gc-case,.gc-pace').evaluateAll(nodes=>nodes.filter(n=>n.scrollWidth>n.clientWidth+1).map(n=>n.className))
  assert.deepEqual(overflow,[])
  const apply=page.getByRole('button',{name:'Применить решение'})
  await apply.focus()
  await page.keyboard.press('Enter')
  assert.deepEqual(await last(),{op:'penalty',data:{kind:'stopGo',seconds:10,target:'a',caseId:7}})
  await page.getByLabel('Вид решения').selectOption({label:'Дисквалификация'})
  assert.equal(await apply.isDisabled(),true)
  await send({now:79,flag:'SC',a:{control:{mode:'pace',formed:true}},me:{sanction:{kind:'stopGo',seconds:10,lines:2,crossings:0}}})
  await hit('Отозвать SC')
  assert.deepEqual(await last(),{op:'restart',data:{}})
  await send({online:false})
  assert.equal(await cue.count(),0)
  await send({online:true,now:80,flag:'green',a:{raceId:2,startAt:85},me:{sanction:null}})
  assert.equal(await page.locator('.gc-start-lights i').count(),5)
  await send({now:85,a:{rollingStart:true}})
  assert.match(await cue.textContent(),/Формировоч/)
  await send({now:88,a:{rollingStart:false}})
  assert.match(await cue.textContent(),/Зелёный/)
  await send({now:89,flag:'VSC',a:{config:{series:'F1',laps:4,deltaSpeed:120}},me:{delta:-.5}})
  await position(true)
  assert.match(await cue.textContent(),/Δ -0,5 с/)
  await send({now:90,flag:'green',a:{logbook:[{id:12,target:'a',other:'b',code:'contact',text:'Возможный контакт',lap:1,elapsed:12}]},me:{delta:null}})
  await page.locator('.gc-case').first().click()
  await page.getByLabel('Пилот для решения').selectOption({label:'Алексей'})
  await page.getByLabel('Вид решения').selectOption({label:'Закрыть без санкций'})
  await apply.click()
  assert.deepEqual(await last(),{op:'penalty',data:{kind:'dismiss',target:'b',caseId:12}})
  await send({now:91,a:{logbook:[]}})
  await page.getByLabel('Пилот для решения').selectOption({label:'Пилот'})
  await page.getByLabel('Причина решения').fill('Опасный выпуск')
  await hit('DT · 20 с')
  await apply.click()
  assert.deepEqual(await last(),{op:'penalty',data:{kind:'time',target:'a',seconds:20,reason:'Опасный выпуск'}})
  await send({now:94,flag:'yellow',a:{phase:'lobby',raisedInLobby:true}})
  await position(true)
  await page.evaluate(()=>angular.element(document.querySelector('.gc-app')).scope().$destroy())
  assert.equal(await page.locator('.gc-marshals').count(),0)
  assert.deepEqual(errors,[])
  console.log(width,height,'OK viewport, flags, compact state, fresh commands, two rows, keyboard, decisions, disconnect, teardown')
  await page.close()
}
;(async()=>{
  const browser=await chromium.launch({executablePath:process.env.GC_BROWSER||undefined,headless:true})
  try{for(const dims of [[1280,720,385],[390,844,335],[2560,1080,435]])await run(browser,...dims)}
  finally{await browser.close()}
})().catch(err=>{console.error(err);process.exitCode=1})
