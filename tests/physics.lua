-- Simulate both Lua VMs and the actual queued messages. The tank update and
-- freeze flag deliberately lag their setters, matching vehicle/main.lua.
local S = require('service')
local GE = require('ge/extensions/gridcrew/physics')
local V = require('vehicle/extensions/gridcrewService')
local compile = loadstring or load
function serialize(x)
  if type(x) == 'table' then
    local fields = {}
    for k, v in pairs(x) do fields[#fields+1] = '[' .. serialize(k) .. ']=' .. serialize(v) end
    return '{' .. table.concat(fields, ',') .. '}'
  end
  if type(x) == 'string' then return string.format('%q', x) end
  return tostring(x)
end
local function vec(x,y,z)
  local v = {x=x, y=y or 0, z=z or 0}
  function v:distance(q) return math.sqrt((self.x-q.x)^2 + (self.y-q.y)^2 + (self.z-q.z)^2) end
  function v:length() return self:distance({x=0,y=0,z=0}) end
  return v
end
local function near(a,b) assert(math.abs(a-b)<0.00001, tostring(a)..' ~= '..tostring(b)) end
local function tank(name, cap, amount)
  return {name=name, type='fuelTank', capacity=cap, remainingVolume=amount,
    setRemainingVolume=function(self,n) assert(n>=0 and n<=self.capacity+0.001) self.next=n end}
end
local fuel = {a=tank('a',20,10), b=tank('b',40,20), nitro={type='n2oTank'}}
energyStorage = {getStorages=function() return fuel end}
local currentPos = vec(10,20,30)
local speed, resets, lock, restored = 0, 0, false, 0
electrics = {values={freezeState=false}}
controller = {setFreeze=function(on) lock = on==1 end}
local grip, pressure, broken = {}, {}, {}
local lengths = {0.98,0.97,0.98,0.92,0.99,0.93,0.94,0.91,0.96}
local positions = {[1]=vec(0), [2]=vec(1), [3]=vec(-1)}
v = {data={wheels={}, nodes={}, beams={}, pressureGroups={},refNodes={[0]={ref=1}}}}
for i,part in ipairs({'etkc_fender_R_sport','test_suspension','test_spoiler','test_door','test_fender',
    'test_bumper','test_tailgate','test_doorglass','etkc_body'}) do
  v.data.beams[i] = {cid=i,partOrigin=part,id1=1,id2=i==7 and 3 or 2,beamPrecompression=i==5 and 0.99 or 1}
end
broken[4] = true
wheels = {wheels={}}
for i,name in ipairs({'RR','FR','FL','RL'}) do
  local id=i-1
  positions[i+10]=vec(name:sub(2)=='L' and 1 or -1,name:sub(1,1)=='F' and -1 or 1)
  v.data.nodes[i+20]={frictionCoef=1.2,slidingFrictionCoef=1.1}
  v.data.beams[i+20]={cid=i+20,beamType=1,beamSpring=400,beamDamp=20}
  v.data.wheels[id]={treadNodes={i+20},node1=i+10,pressurePSI=30,treadBeams={i+20}}
  v.data.pressureGroups[name]=id
  wheels.wheels[id]={name=name,pressureGroup=name,angularVelocity=0,radius=0.32,downForceRaw=1000}
end
local function execute(source)
  local fn,err=compile(source)
  assert(fn,err)
  fn()
end
obj = {
  getId=function() return 7 end,
  getPosition=function() return currentPos end,
  getVelocity=function() return vec(speed) end,
  getOriginalNodePositionRelative=function(_,id) return assert(positions[id]) end,
  getNodePositionRelative=function(_,id) return id==2 and vec(lengths[1]) or positions[id] end,
  inSameNodeCluster=function(_,id,ref) assert(ref==1);return id~=3 end,
  beamIsBroken=function(_,id) return broken[id] end,
  getBeamRefLength=function(_,id) return id==6 and .93 or 1 end,
  getBeamRestLength=function(_,id) return assert(lengths[id]) end,
  -- Like the ETK wing panel after a mild impact, the rest length changed
  -- but BeamNG's optional deformation tracker is silent.
  getBeamDeformation=function() return 0 end,
  setBeamLength=function(_,id,n) assert(math.abs(lengths[id]-n)<=0.00101) lengths[id]=n end,
  setGroupPressure=function(_,id,n) pressure[id]=n end,
  setBeamSpringDamp=function(_,id,k,d) assert(k==400 and d==20) restored=restored+1 end,
  setNodeFrictionSlidingCoefs=function(_,id,a,b) grip[id]=a near(b,a*1.1/1.2) end,
  queueGameEngineLua=function(_,s) execute(s) end
}
function quatFromDir(dir,up)
  assert(dir==3 and up==9)
  return {x=0,y=0,z=0,w=1}
end
local car = {
  getID=obj.getId, getPosition=obj.getPosition, getVelocity=obj.getVelocity,
  getDirectionVector=function() return -3 end,
  getDirectionVectorUp=function() return 9 end,
  queueLuaCommand=function(_,s) execute(s) end,
  resetBrokenFlexMesh=function() end,
  setPosRot=function(_,x,y,z,rx,ry,rz,rw)
    near(currentPos:distance(vec(x,y,z)),0)
    assert(rw==1)
    resets=resets+1
    V.onReset()
    fuel.a.remainingVolume,fuel.b.remainingVolume=20,40
    lock=false
    for _,wheel in pairs(wheels.wheels) do wheel.isTireDeflated=false wheel.isBroken=false end
    for id in pairs(broken) do broken[id]=false end
    for id in pairs(lengths) do lengths[id]=obj:getBeamRefLength(id) end
    grip={}
  end
}
function getObjectByID(id) assert(id==7) return car end
extensions = {gridcrewService=V,gridcrew_main={receiveVehicle=GE.receiveVehicle}}
local config = S.config(S.defaults('GT'),{tireTime=8,fullRepair=true,fullTime=10,repairTime=3})
local driver,now,serial=nil,0,0
local function tick()
  now=now+0.05
  GE.update(car,driver,now,config,driver and driver.limit)
  electrics.values.freezeState=lock
  V.updateGFX(0.05)
  for _,t in pairs(fuel) do
    if t.next then t.remainingVolume,t.next=t.next,nil end
  end
end
local function untilTime(t) while now<t do tick() end end
local function advance(seconds) untilTime(now+seconds) end
local function status() return GE.status(7) end
local function plan(request)
  serial=serial+1
  local order=assert(S.order(config,request))
  driver.pit=S.plan(config,order,now,'car-7-'..serial)
  return driver.pit
end
local function finish(pit,ok)
  untilTime(pit.finish)
  local r=status().report
  assert(r and r.pitId==pit.id and r.ok==ok,serialize(status()))
  assert(not lock)
  driver.pit=nil
  advance(0.3)
end

tick()
assert(status().ready and status().canBody and status().canTires and status().canFuel)
assert(status().fuel==30 and status().capacity==60 and status().body==1 and status().wingDamaged)
assert(status().bodyBroken==2 and status().dented==1 and status().bodyPoint[1]==-1)
driver={id='7',status='active'}
local pit=plan({fuel=9})
pit.preview=true
advance(2)
assert(not lock and status().fuel==30)
pit=plan({fuel=9})
advance(1.8)
assert(status().held and status().fuel==30)
advance(1.5)
assert(status().fuel>30 and status().fuel<39)
finish(pit,true)
near(fuel.a.remainingVolume,13)
near(fuel.b.remainingVolume,26)
assert(resets==0)
advance(5)
assert(status().report.pitId==pit.id)

-- A rolling leak is restorable. The first GT change is the right front.
wheels.wheels[1].isPunctured=true
pit=plan({tires=true,compound='Soft'})
untilTime(pit.wheels[1].finish+0.3)
assert(status().tires[2].compound=='Soft' and status().tires[1].compound=='Medium')
assert(restored==1 and not wheels.wheels[1].isPunctured)
finish(pit,true)
for i=0,3 do
  near(pressure[i],30*6894.76+101325)
  -- Cold Soft tyres do not start at peak grip. Verify the multiplier
  -- that was actually applied to the JBeam and published to the driver.
  assert(math.abs(grip[i+21]-1.2*status().tires[1].gain)<.002)
  assert(grip[i+21]<1.2 and grip[i+21]>.97)
end
wheels.wheels[2].angularVelocity=90
wheels.wheels[2].lastSlip=8
advance(10)
wheels.wheels[2].angularVelocity,wheels.wheels[2].lastSlip=0,0
advance(1)
local wear=status().wear
assert(wear>0 and status().tires[1].wear==wear and status().tires[2].wear==0)
config.wear=false
advance(0.6)
near(grip[23],1.2)
config.wear=true
advance(0.6)
assert(math.abs(grip[23]-1.2*status().tires[1].gain)<.002)

-- Straightening leaves preloaded, structural and broken members alone.
pit=plan({repair='body',wing=true})
untilTime(pit.repairStart+1.6)
assert(lengths[1]>.98 and lengths[1]<1)
finish(pit,true)
near(lengths[1],1)
assert(lengths[3]==0.98 and status().body==0 and status().report.message:find('панелей'))
assert(lengths[2]==0.97 and lengths[4]==0.92 and lengths[5]==0.99 and resets==0)
assert(lengths[6]==.93 and lengths[7]==.94 and lengths[8]==.91 and lengths[9]==.96)
-- A stale order for an already straight panel and a no-op setter must
-- never silently earn a successful repair or fall back to a full reset.
finish(plan({repair='body'}),false)
lengths[1]=.98
local setter=obj.setBeamLength
obj.setBeamLength=function() end
finish(plan({repair='body'}),false)
assert(status().body==1 and status().report.message:find('не помогла') and resets==0)
obj.setBeamLength=setter
-- A valid booking whose authorization is lost before the reset is blocked.
pit=plan({repair='full',consent=true})
pit.order.consent=nil
finish(pit,false)
assert(lengths[1]==.98 and resets==0 and not lock)
local tankName=fuel.b.name
fuel.b.name=fuel.a.name
advance(.7)
assert(not status().canFullRepair)
fuel.b.name=tankName
broken[3]=true
assert(not S.order(config,{wing=true}))
wheels.wheels[0].isTireDeflated=true
finish(plan({tires=true,compound='Hard'}),false)
assert(resets==0 and status().damagedTires==1 and status().wingBroken)

-- A full repair does not refill the tanks or wipe virtual tire state.
wheels.wheels[2].angularVelocity=100
wheels.wheels[2].lastSlip=60
advance(100)
wheels.wheels[2].angularVelocity=0
wheels.wheels[2].lastSlip=0
advance(1)
wear=status().wear
assert(wear>.21 and wear<.9)
pit=plan({repair='full',consent=true})
untilTime(pit.repairEnd-0.1)
assert(resets==0)
finish(pit,true)
assert(resets==1 and status().damagedTires==0)
assert(status().body==0 and status().report.message:find('Полный ремонт'))
near(fuel.a.remainingVolume,13)
near(fuel.b.remainingVolume,26)
near(status().fuel,39)
near(status().wear,wear)
-- The collapsed tyre did not change during the previous, unsuccessful
-- four-corner order. A bare full repair must preserve each corner.
assert(status().compound=='Разные' and status().tires[1].compound=='Hard' and grip[23]<1.2)
finish(plan({tires=true,compound='Medium',wheelMask=10}),true)
advance(.6)
near(status().tires[1].wear,wear)
for i,t in ipairs(status().tires) do
  if i%2==0 then assert(t.compound=='Medium' and t.wear==0)
  else assert(t.compound~='Medium') end
end

-- Leak, cancellation, movement, and controller ownership.
fuel.a.currentLeakRate=1
finish(plan({fuel=1}),false)
fuel.a.currentLeakRate=0
pit=plan({fuel=-1,space=21})
advance(4)
driver.pit=nil
advance(0.6)
local partial=status().fuel
assert(not lock and partial>39 and partial<60)
advance(2)
near(status().fuel,partial)
pit=plan({repair='full',consent=true})
advance(1)
currentPos=vec(11,20,30)
finish(pit,false)
assert(resets==1)
pit=plan({fuel=-1,space=21})
finish(pit,true)
near(status().fuel,60)
lock=true
advance(0.5)
pit=plan({fuel=2})
untilTime(pit.finish+0.2)
assert(lock)
lock=false
driver.pit=nil
advance(0.5)
pit=plan({repair='full',consent=true})
advance(0.25)
assert(lock)
V.onReset()
advance(0.4)
assert(not lock and not status().report.ok)
driver.pit=nil
advance(0.5)
pit=plan({fuel=1})
advance(0.2)
assert(lock)
V.updateGFX(2.1)
assert(not lock)
GE.clear()
assert(not status().ready)
GE.receiveVehicle(7,1,{ready=true})
assert(not status().ready)

-- The lane cap does not add accelerator input. It applies mild service
-- braking on a descent and releases only our own override on exit or loss.
driver.pit=nil
driver.limit=60
controller.mainController={isArcadeSwitched=false}
input={throttle=1,brake=0}
speed=19
advance(.2)
local e=electrics.values
assert(status().limiter==60 and e.throttleOverride==0 and e.brakeOverride>.1)
input.brake=.95
tick()
assert(e.brakeOverride==nil and e.throttleOverride==0)
input.throttle=0
tick()
assert(e.throttleOverride==nil and e.brakeOverride==nil)
input.throttle,input.brake=1,0
speed=10
advance(.7)
assert(e.throttleOverride==nil and e.brakeOverride==nil)
speed=60/3.6
tick()
assert(e.throttleOverride==0 and not e.brakeOverride)
-- Respect a newer override set by another controller.
e.throttleOverride=.37
driver.limit=nil
tick()
assert(e.throttleOverride==.37 and not status().limiter)
e.throttleOverride=nil
controller.mainController.isArcadeSwitched=true
input.throttle,input.brake=0,1
driver.limit=35
advance(.2)
assert(e.brakeOverride==0 and e.throttleOverride>0)
V.updateGFX(2.2)
assert(e.brakeOverride==nil and e.throttleOverride==nil)
controller.mainController.isArcadeSwitched=false
driver.limit=nil
speed=0
GE.clear()
-- Drive one actual thermal model all the way to failure through the queued
-- GE/vehicle bridge. The site's FL wheel has engine ID 2, not ID 0 or 1.
do
  local nominal=30*6894.76+101325
  local springs,sounds,messages,tracker={},{},{},{}
  local origSpring=obj.setBeamSpringDamp
  for i=0,3 do pressure[i]=nominal end
  beamstate={lowpressure=false,deflateTire=function() error('structural damage on wear') end}
  damageTracker={setDamage=function(group,key,value)
    assert(group=='wheels')
    tracker[key]=value
  end}
  guihooks={messageForSeatedPlayers=function(note) messages[#messages+1]=note.context.wheelName end}
  obj.getGroupPressure=function(_,id) return pressure[id] end
  obj.playSFXOnceCT=function(_,event,id,volume)
    assert(event=='event:>Vehicle>Failures>tire_burst' and volume>0 and volume<=1)
    sounds[#sounds+1]=id
  end
  obj.setBeamSpringDamp=function(_,id,k,d) springs[id]={k,d} end
  config.wearRate=4
  lengths[1]=.981
  advance(.7)
  local function wearOut(index,id)
    local w=wheels.wheels[id]
    local first=#sounds
    w.lastSlip,w.slipEnergy,w.angularVelocity,w.downForceRaw=75,165000,290,6200
    local before=status().tires[index].wear
    for _=1,1700 do
      tick()
      if status().tires[index].burst then break end
      before=status().tires[index].wear
      assert(before<1 and #sounds==first)
    end
    w.lastSlip,w.slipEnergy,w.angularVelocity,w.downForceRaw=0,0,0,1000
    local r=status().tires[index]
    assert(before>.9 and before<1 and r.burst and r.damaged and r.wear==1 and r.kPa==0)
    assert(math.max(r.zoneWear[1],r.zoneWear[2],r.zoneWear[3])==100)
    assert(beamstate.lowpressure and w.isTireDeflated and tracker['tire'..w.name])
    assert(springs[21+id][1]<100 and grip[21+id]<.45 and pressure[id]==101325)
    assert(#sounds==first+1 and sounds[#sounds]==id+11 and #messages==#sounds and messages[#sounds]==w.name)
  end
  wearOut(1,2)
  advance(1)
  assert(#sounds==1 and status().damagedTires==1 and status().burstMask==1 and status().canTires)
  for _,id in ipairs({0,1,3}) do
    assert(not wheels.wheels[id].isTireDeflated and not springs[id+21] and pressure[id]>290000)
  end
  -- Booking a stop or cancelling before the nut is tightened cannot repair it.
  pit=plan({tires=true,compound='Soft',wheelMask=1})
  untilTime(pit.wheels[1].fitAt-.35)
  assert(status().held and status().burstMask==1)
  driver.pit=nil
  advance(.8)
  assert(not lock and status().burstMask==1 and #sounds==1 and pressure[2]==101325)
  -- A different corner must stay flat after the selected one is fitted.
  wearOut(4,0)
  assert(status().burstMask==9)
  local oldRR=status().tires[4].serial
  local noReset=resets
  finish(plan({tires=true,compound='Soft',wheelMask=1,trimFront=-10}),true)
  local r=status()
  assert(r.burstMask==8 and r.canTires and r.damagedTires==1 and r.work==nil)
  assert(r.tires[1].compound=='Soft' and r.tires[1].wear==0 and not r.tires[1].damaged)
  assert(r.tires[1].kPa>185 and r.tires[1].trim==-10 and not tracker.tireFL)
  assert(springs[23][1]==400 and springs[23][2]==20 and grip[23]>.9)
  assert(beamstate.lowpressure and r.tires[4].burst and r.tires[4].serial==oldRR and pressure[0]==101325)
  assert(resets==noReset and lengths[1]==.981 and status().fuel==60 and not lock)
  -- A fresh set can fail again on the same wheel. A reset without ordering
  -- fresh rubber re-applies both flats silently, including in full repair.
  wearOut(1,2)
  assert(#sounds==3 and status().burstMask==9)
  finish(plan({repair='full',consent=true}),true)
  assert(resets==noReset+1 and status().burstMask==9 and #sounds==3 and not lock)
  assert(pressure[0]==101325 and pressure[2]==101325)
  finish(plan({tires=true,compound='Hard',wheelMask=9}),true)
  assert(not status().burstMask and status().damagedTires==0 and status().wear==0)
  assert(not beamstate.lowpressure and not tracker.tireFL and not tracker.tireRR and #sounds==3)
  -- Hitting a kerb after a wear failure can cause real damage as well.
  wearOut(2,1)
  V.onTireDeflated(1)
  advance(.35)
  assert(not status().canTires)
  finish(plan({tires=true,compound='Soft',wheelMask=2}),false)
  assert(pressure[1]==101325 and status().tires[2].burst)
  finish(plan({repair='full',consent=true,tires=true,compound='Soft',wheelMask=2}),true)
  assert(not status().burstMask and status().canTires and #sounds==4)
  GE.clear()
  config.wearRate=1
  obj.getGroupPressure,obj.playSFXOnceCT,obj.setBeamSpringDamp=nil,nil,origSpring
  beamstate,damageTracker,guihooks=nil,nil,nil
  print('Blowout at full wear, ownership, abort, refit, simultaneous flats, real damage and reset OK')
end

-- Optional wear controller. Four wheel IDs are deliberately in a different
-- order to the pit menu. Only the two right tyres should be replaced.
local changed,damage,heat={},{},{}
for id,w in pairs(wheels.wheels) do
  w.wheelCollision,w.treadNodes={},v.data.wheels[id].treadNodes
  damage[id]={[21+id]=37+id}
  heat[id]={treadSurfaceTemperature=92+id}
end
local external={
  getWheelDamage=function(id) return damage[id] end,
  setWheelDamage=function(id,value) damage[id]=value end,
  getWheelThermals=function(id) return heat[id] end,
  setWheelThermals=function(id,value) heat[id]=value end,
  replaceTire=function(id)
    changed[#changed+1]=id
    damage[id],heat[id]={},{treadSurfaceTemperature=24}
  end}
controller.getController=function(name) assert(name=='wheeldamage'); return external end
local prior=car.setPosRot
car.setPosRot=function(...)
  prior(...)
  for i=0,3 do
    heat[i].treadSurfaceTemperature=20 -- the external controller mutates its table in place
    damage[i]={}
  end
end
grip={}
advance(.6)
assert(status().externalTires and status().tires[1].celsius==94)
near(status().tires[3].wear,.40)
finish(plan({tires=true,compound='Soft',wheelMask=10}),true)
assert(#changed==2 and changed[1]==1 and changed[2]==0)
assert(status().tires[2].wear==0 and status().tires[4].wear==0)
assert(status().tires[1].celsius==94 and status().tires[2].celsius==24)
assert(status().tires[3].wear==.40 and not next(grip))
local heatSetter=external.setWheelThermals
external.setWheelThermals=nil
advance(.65)
assert(not status().canFullRepair)
external.setWheelThermals=heatSetter
finish(plan({repair='full',consent=true}),true)
advance(.65)
assert(status().tires[3].wear==.40 and status().tires[1].celsius==94 and not next(grip))
assert(#changed==2 and not lock)
GE.clear()
driver.fit={'','Soft','','Soft'}
advance(.8)
assert(status().tires[2].fitted and #changed==2 and status().externalTires)
external.replaceTire=function() error('mock custom tire') end
finish(plan({tires=true,wheelMask=1}),false)
assert(not lock and status().tires[1].wear>.35 and not status().tires[1].fitted)
GE.clear()
controller.getController=nil
driver.fit=nil
car.setPosRot=prior
-- A custom storage throwing mid-stop must not leave the driver's brake locked.
driver.pit=nil
fuel.a.remainingVolume=10
fuel.a.setRemainingVolume=function() error('mock custom tank') end
tick()
pit=plan({fuel=5})
advance(1)
assert(lock)
advance(2)
assert(not lock and not status().ready and not status().report.ok and status().report.pitId==pit.id)
GE.clear()
