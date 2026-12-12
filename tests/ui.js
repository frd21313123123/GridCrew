// Exercise the real Angular directive with isolated view models.
const assert=require("node:assert/strict")
let directive, request, count=0
global.angular={
  copy:x=>JSON.parse(JSON.stringify(x)),
  module:name=>({directive:(key,factory)=>{assert.equal(key,"gridCrew");directive=factory()}})
}
global.bngApi={
  serializeToLua:data=>{request=angular.copy(data);return "{}"},
  engineLua:s=>{assert(s.includes('extensions.gridcrew_main.ui('));count++}
}
require("../client/ui/modules/apps/GridCrew/app.js")
const listeners={}
const s={$on:(key,handler)=>listeners[key]=handler,$evalAsync:f=>f()}
directive.link(s)
assert.equal(request.op,'show')
const state={config:{series:'GT',refuel:true,fullRepair:false,fullTime:60},drivers:[{id:'p',team:3,name:'User',status:'active',lap:0}],
  flag:'green',phase:'practice',raceId:1}
function render(){
  listeners.GridCrewView({},angular.copy({me:'p',state,level:'test',model:'etkc',now:63,
    editor:{name:'Track',limit:60,width:14},cinema:true,mp:false,online:true,vehicle:{limiter:60,mounted:true,canFuel:true,canBody:true,body:0,canFullRepair:true,tires:[{compound:'Soft',fitted:true}]}}))
}
render()
assert.equal(s.user.team,3)
assert.equal(s.tab,'race')
assert.equal(s.v.limiter,60)
assert.equal(s.time(s.lapTime),'–','waiting at the pit must not show uptime as lap time')
state.drivers[0].lapStart=50
render()
assert.equal(s.lapTime,13)
state.redAt=60
render()
assert.equal(s.lapTime,10)
delete state.redAt
delete state.drivers[0].lapStart
state.phase='race'
state.startAt=67.2
render()
assert(s.prestart && s.lamps===1)
state.startAt=63.05
render()
assert(s.prestart && s.lamps===5)
state.startAt=62
render()
assert(!s.prestart && s.lamps===0)
state.rollingStart=true
render()
assert(s.formation && s.statusText==='Формировочный круг')
assert.equal(s.runningLap,state.drivers[0].lap)
state.rollingStart=false
render()
assert(!s.formation && s.statusText==='Гонка · Зелёный')
assert.equal(s.runningLap,state.drivers[0].lap+1)
state.phase='practice'
delete state.startAt
assert(s.v.tires[0].fitted)
state.drivers[0].pit={id:'preview',preview:true,start:60}
render()
assert(!s.live && !s.closed)
delete state.drivers[0].pit
listeners.GridCrewQuickSetup()
assert.equal(s.tab,'pit')
assert.equal(request.op,'tab')
assert.equal(s.order.fuel,10)
assert.equal(s.order.compound,'Soft')
s.order.fuel=8
listeners.GridCrewQuickSetup()
render()
assert.equal(s.order.fuel,8)
s.user.team=2
render()
assert.equal(s.user.team,2,'regular updates must not discard edits')
s.topUp=true
s.submitOrder()
assert.equal(request.data.fuel,-1)
assert.equal(request.data.wheelMask,15)
assert(!('wing' in request.data))
s.corners=[false,true,false,true]
s.submitOrder()
assert.equal(request.data.wheelMask,10)
s.corners.fill(false)
const invalidCount=count
s.submitOrder()
assert.equal(count,invalidCount)
s.corners.fill(true)
s.chooseRepair('body')
assert(!s.canOrder())
s.v.body=1
assert(s.canOrder())
s.chooseRepair('full')
const before=count
s.order.consent=true
s.submitOrder()
assert.equal(before,count,'Disabled full repair must stay disabled even after consent')
state.config.fullRepair=true
render()
s.chooseRepair('none')
s.chooseRepair('full')
s.submitOrder()
assert.equal(before,count)
s.order.consent=true
state.config.fullTime=90
render()
assert(!s.order.consent)
s.order.consent=true
s.submitOrder()
assert(request.data.consent && !s.order.consent)
state.drivers[0].pit={id:'R',start:60,finish:155,order:{repair:'full'},repairStart:61,repairEnd:151}
render()
assert(s.closed && s.work==='Полный ремонт')
state.drivers[0].pit={id:'Q',start:60,finish:80,tireStart:61,tireEnd:71,fuelStart:62,fuelEnd:67}
render()
assert(s.closed && s.work==='Смена шин + Заправка')
delete state.drivers[0].pit
render()
assert(!s.closed)
state.phase='finished'
Object.assign(state.drivers[0],{status:'finished',last:71.123})
render()
assert.equal(s.tab,'rank')
assert.equal(s.time(s.lapTime),'1:11.123')
state.drivers[0].status='active'
assert.equal(s.time(65.004),'1:05.004')
s.selectTab('track')
s.edit.kind='boxes'
s.ed('crewSpot')
assert.equal(request.data.kind,'boxes')
assert.equal(request.data.op,'crewSpot')
listeners.$destroy()
assert.equal(request.op,'hide')

const guest={$on:(key,handler)=>listeners[key]=handler,$evalAsync:f=>f()}
directive.link(guest)
state.phase='practice'
state.config.series='NASCAR'
state.pid=1
state.admin=false
const mpView={me:'p',state,mp:true,online:true,model:'cupgen7',queue:2,version:'0.6.0',ping:65,now:1,editor:{}}
mpView.stalls=[3,4,5]
listeners.GridCrewView({},angular.copy(Object.assign({},mpView,{me:'passenger'})))
assert.equal(guest.user.team,4)
assert.equal(guest.freeTeam,4)
assert.equal(guest.boxUsers[3],1)
guest.user.team=5
listeners.GridCrewView({},angular.copy(Object.assign({},mpView,{me:'passenger'})))
assert.equal(guest.user.team,5)
listeners.GridCrewView({},angular.copy(mpView))
assert.equal(guest.user.team,3)
assert.equal(guest.d.queue,2)
assert.equal(guest.a.admin,false)
listeners.GridCrewQuickSetup()
assert.equal(guest.tab,'race','the solo launcher must not change BeamMP strategy')
const beforeDemo=count
listeners.GridCrewQuickSetup({},{localPractice:true})
assert.equal(guest.tab,'pit')
assert.equal(guest.order.compound,'Soft')
assert.equal(guest.order.fuel,10)
assert.equal(count,beforeDemo+1)
assert.equal(request.op,'tab','a test start must never submit a pit request')
guest.order.fuel=7
listeners.GridCrewQuickSetup({},{localPractice:true})
assert.equal(guest.order.fuel,7)
guest.send('syncCars')
assert.equal(request.op,'syncCars')
guest.send('leave')
assert.equal(request.op,'leave')
listeners.$destroy()
assert.equal(request.op,'hide')
const driver={$on:(key,handler)=>listeners[key]=handler,$evalAsync:f=>f()}
directive.link(driver)
state.config.wear=true
const live=mpView.vehicle={thermalMode:'active',thermalWindows:{Medium:[80,102]},canPressure:true,
  tires:[0,1,2,3].map(i=>({compound:'Medium',serial:1,celsius:82,core:64,air:49,kPa:212,
    surface:[0,81,120],zoneWear:[1,2,3],wear:.03,load:3300}))}
function pulse(now) {
  mpView.now=now
  listeners.GridCrewView({},angular.copy(mpView))
}
pulse(0)
listeners.GridCrewQuickSetup({},{thermalTest:true,localPractice:true,repairTest:true})
assert.equal(driver.tab,'heat')
assert(driver.order.tires && !driver.order.fuel && driver.order.compound==='Soft')
assert.equal(request.op,'tab')
assert.equal(driver.heat.length,4)
for(const i of [0,1,2,3]){
  let t=driver.heat[i]
  assert.deepEqual(t.parts.map(z=>z.stage),i%2?[1,3,5]:[5,3,1])
  assert.equal(t.parts[i%2?0:2].degrees,'0°')
  assert.equal(t.header,'Перегрев')
}
assert.equal(driver.pressureText(0),'0,00')
assert.equal(driver.pressureText(212),'2,12')
assert.equal(driver.pressureText(null),'—')
driver.unitSwap()
assert.equal(driver.pressureText(212),'30,7')
driver.adj('front',-30)
driver.adj('rear',5)
for(let i=1;i<=150;i++)pulse(i/2)
assert.equal(driver.plot.age,60)
driver.corners=[true,false,false,false]
driver.submitOrder()
assert.equal(request.data.trimFront,-20)
assert(!('trimRear' in request.data))
driver.corners=[false,false,true,true]
driver.submitOrder()
assert.equal(request.data.trimRear,5)
assert(!('trimFront' in request.data))
live.tires[0].serial++
live.tires[0].surface=[undefined,79.8,102.2]
live.tires[0].core=165
live.tires[0].celsius=42
pulse(76)
assert.equal(driver.pick.parts[2].degrees,'—')
assert.deepEqual(driver.pick.parts.map(z=>z.stage),[3,3,0])
assert.equal(driver.plot,null,'new tyre must start with an empty trace')
driver.selectTyre(1)
assert.equal(driver.plot.age,60,'unselected tyre history was lost')
driver.selectTyre(0)
live.canPressure=false
pulse(77)
assert(driver.plot.core.split(' ').every(pair=>Number(pair.split(',')[1])>=2))
driver.submitOrder()
assert(!('trimRear' in request.data))
live.tires[0].damaged=true
pulse(78)
assert.equal(driver.pick.header,'Повреждение')
assert.equal(driver.wearPercent(.999999),99)
assert.equal(driver.wearPercent(1),100)
live.burstMask=9
Object.assign(live.tires[0],{burst:true,damaged:true,wear:1,kPa:0})
Object.assign(live.tires[3],{burst:true,damaged:true,wear:1,kPa:0})
pulse(78.1)
assert.equal(driver.pick.header,'Лопнула')
assert.equal(driver.pick.gas,'—')
assert.equal(driver.pick.wear,100)
assert.equal(driver.burstCorners(live.burstMask),'ПЛ · ЗП')
driver.closed=true
driver.burstOrder()
assert(!driver.closed && driver.tab==='pit')
assert.equal(request.op,'tab','a shortcut must not transmit an order')
assert.deepEqual(driver.corners,[true,false,false,true])
driver.submitOrder()
assert.equal(request.data.wheelMask,9)
Object.assign(live.tires[0],{burst:false,damaged:false,wear:0,serial:3,kPa:204})
live.burstMask=8
pulse(78.9)
assert.notEqual(driver.pick.header,'Лопнула')
assert.equal(driver.burstCorners(live.burstMask),'ЗП')
assert.equal(driver.pick.wear,0)
mpView.online=false
pulse(79)
assert(!driver.heat.length && !driver.pick && !driver.plot)
listeners.$destroy()
console.log('GridCrew UI lifecycle, strategy, status, editor and finish OK')
