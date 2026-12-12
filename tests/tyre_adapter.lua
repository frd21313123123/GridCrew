-- Wheel-level ownership and fit behaviour using the same API as the vehicle VM.
local T=require('vehicle/gridcrew/tyres')
local model=require('vehicle/gridcrew/thermal')
local function near(a,b,epsilon) assert(math.abs(a-b)<(epsilon or 1e-5),tostring(a)..' / '..tostring(b)) end
local nominal=30*6894.76+101325
local p,grip,pos,fills,travel
local function start(opts)
  opts=opts or {}
  p,grip,pos,fills,travel={},{},{},{},36
  local s={tires={},external=opts.external}
  v={data={nodes={},pressureGroups={}}}
  wheels={wheels={}}
  for i,name in ipairs({'FL','FR','RL','RR'}) do
    local id=({2,3,1,0})[i]
    local first=10*i
    local outside=i%2==1 and 1 or -1
    local wd={treadNodes={first+2,first+1,first+3},pressurePSI=30,node1=first+4,node2=first+5}
    local x=outside*.84+.25
    local function point(x,z) return {x=x,y=0,z=z or 0} end
    for j=1,3 do
      v.data.nodes[first+j]={frictionCoef=1.3,slidingFrictionCoef=.93}
      pos[first+j]=point(x+outside*(j-2)*.14)
    end
    pos[wd.node1],pos[wd.node2]=point(x+.10*outside,.01),point(x-.10*outside)
    if i==4 then wd.node1,wd.node2=wd.node2,wd.node1 end
    if opts.native and i==1 then wd.heatAffectsPressure=true;wd.enableThermalFriction=true end
    if opts.two then wd.treadNodes[1]=nil end
    local group=(opts.shared and i<=2) and 3 or id
    v.data.pressureGroups[name]=group
    p[group]=nominal
    wheels.wheels[id]={pressureGroup=name,radius=.32,angularVelocity=36/.32,downForce=3700,
      lastSideSlip=.3,lastSlip=.4,slipEnergy=1350,brakeCoreTemperature=125}
    s.tires[i]={id=id,wd=wd,compound='Medium'}
  end
  controller={getControllerSafe=function()return opts.ctrl and {setGroupState=function()end} end}
  extensions={getLoadedExtensionsNames=function()
    return opts.other and {'other_mod','LuuksTyreThermalsAndWear'} or {'gridcrewService','LuuksDraftingMod'}
  end}
  obj={
    getEnvTemperature=function() return 293.15 end,
    getEnvPressure=function()return 101325 end,
    getVelocity=function()return {length=function()return travel end} end,
    getGroupPressure=function(_,id)return p[id]end,
    setGroupPressure=function(_,id,next) p[id]=next;fills[id]=(fills[id] or 0)+1 end,
    getOriginalNodePositionRelative=function(_,id)return pos[id]end,
    getNodePositionRelative=function(_,id)return pos[id]end,
    setNodeFrictionSlidingCoefs=function(_,id,a,b)
      near(a/1.3,b/.93)
      grip[id]=a/1.3
    end}
  local msg={wear=true,racing=true,blankets=opts.blankets,trackHeat=12,fit=opts.fit}
  T.init(s,msg)
  T.configure(s,msg)
  s.wear,s.racing=true,true
  return s
end
local function tick(s,n)
  for _=1,n or 1 do T.update(s,.025) end
  local r={}
  T.describe(s,r)
  return r
end
local s=start({blankets=true})
local r=tick(s)
assert(r.canPressure and r.thermalMode=='active' and r.trackTemp==32)
for i,t in ipairs(s.tires) do
  for j=1,3 do assert(t.nodes[j][1].id==10*i+j) end
  near(t.signal.camber,-2.8624052)
  near(p[t.id],nominal*model.gasRatio(t.sim))
  assert(fills[t.id]==1 and grip[10*i+1])
end
-- Flex increases instantaneous pressure. Repeated samples, switching the model
-- off or restoring stock friction must not silently erase that compression.
local tyre=s.tires[1]
p[tyre.id]=p[tyre.id]*1.04
tick(s,1600)
near(p[tyre.id],nominal*1.04*model.gasRatio(tyre.sim),470)
assert(tyre.wear>0 and grip[11]~=grip[13])
local worn=tyre.wear
T.configure(s,{racing=true,wear=false})
s.wear=false
near(p[tyre.id],nominal*1.04)
for _,f in pairs(grip) do near(f,1) end
assert(tick(s,20).thermalMode=='off' and tyre.wear==worn)
T.configure(s,{racing=true,wear=true,blankets=true})
s.wear=true
tick(s,10)
local spare=s.tires[4]
local spareWear=spare.wear
local spareSerial=spare.installedAt
p[tyre.id]=nominal -- the independent chamber was refilled at the physical fit event
T.replace(s,tyre,'Soft',-10)
assert(tyre.wear==0 and tyre.sim.surface==70 and tyre.trim==-10 and tyre.fitted)
near(p[tyre.id],(nominal-10000)*model.gasRatio(tyre.sim))
assert(spare.wear==spareWear and spare.installedAt==spareSerial)
-- The game reset applies nominal pressures. Reapply the thermal factor once.
for id in pairs(p) do p[id]=nominal end
T.reset(s)
tick(s)
near(p[tyre.id],(nominal-10000)*model.gasRatio(tyre.sim))
assert(spare.wear>=spareWear and spare.installedAt==spareSerial)
local before=fills[tyre.id]
p[tyre.id]=135000
assert(not tick(s,25).canPressure and tyre.blocked)
T.restore(s)
assert(fills[tyre.id]==before and p[tyre.id]==135000)
-- Native inflation, shared chambers and active third parties keep ownership.
for _,opts in ipairs({{ctrl=true},{shared=true},{native=true},{other=true},{external={}}}) do
  opts.blankets=true
  s=start(opts)
  r=tick(s,80)
  assert(not r.canPressure)
  assert(not s.tires[1].allowFill and not fills[s.tires[1].group])
  if opts.shared then assert(not s.tires[2].allowFill and s.tires[4].canPressure) end
  if opts.native then assert(not T.snapshot(s,s.tires[1],false).gain and s.tires[3].canPressure) end
  if opts.other or opts.external then
    assert(not next(grip) and not next(fills))
    assert(r.thermalMode==(opts.external and 'node' or 'other'))
  end
end
s=start({two=true})
tick(s,20)
assert(grip[11] and grip[13] and not grip[12])
local t=s.tires[1]
local w=wheels.wheels[t.id]
w.angularVelocity,w.brakingTorque,w.lastSlip,w.slipEnergy=0,1200,36,90000
w.lastTreadContactNode=11
tick(s,60)
assert(t.sim.locked and t.sector==11 and t.sectorWear>.5 and grip[11]<grip[13])
w.isPunctured=true
p[t.id]=111000
local old=fills[t.id]
tick(s,200)
T.restore(s)
assert(fills[t.id]==old and p[t.id]==111000)
print('Wheel rows, native controllers, slow leaks, partial fits, reset, pressure and grip ownership OK')

-- Do not pop a tyre when its *display* rounds up or the incoming row is stale.
local function setWear(t,k,value)
  t.sim.zones[k].wear=value
end
local function expire(s,index,strip)
  local t=s.tires[index]
  setWear(t,strip,1-1e-10)
  tick(s)
  assert(t.burst and t.wear==1 and T.snapshot(s,t,true).burst)
  return t
end
for corner=1,4 do
  for strip=1,3 do
    s=start()
    local t=s.tires[corner]
    travel=0
    local wheel=wheels.wheels[t.id]
    wheel.angularVelocity,wheel.lastSlip,wheel.slipEnergy=0,0,0
    setWear(t,strip,.999999)
    tick(s,25)
    local telemetry=T.snapshot(s,t,false)
    assert(not t.burst and not wheel.isTireDeflated and p[t.id]>290000)
    assert(telemetry.wear<1 and telemetry.zoneWear[strip]==99.9)
    wheel.angularVelocity=120
    wheel.downForceRaw=0
    tick(s,10)
    assert(not t.burst,'an airborne tyre cannot cross the wear limit')
    wheel.downForceRaw=3700
    s.wear=false
    tick(s,10)
    assert(not t.burst and t.wear<1)
    s.wear=true
    expire(s,corner,strip)
    assert(wheel.isTireDeflated and p[t.id]==s.atm)
    for _,other in ipairs(s.tires) do
      if other~=t then assert(not other.burst and p[other.id]>290000) end
    end
    local count=fills[t.id]
    tick(s,50)
    assert(fills[t.id]==count,'a failed tyre was filled or burst again')
    p[t.id]=s.atm+4100
    tick(s,8)
    assert(p[t.id]==s.atm)
    T.configure(s,{racing=true,wear=false})
    s.wear=false
    tick(s,10)
    assert(wheel.isTireDeflated and p[t.id]==s.atm and t.wear==1)
    assert(T.replace(s,t,'Hard',0))
    assert(not wheel.isTireDeflated and not t.burst and t.wear==0 and t.compound=='Hard')
    near(p[t.id],nominal)
    near(grip[10*corner+1],1)
  end
end
-- Vehicle-managed and shared chambers never receive our pressure writes.
for _,opts in ipairs({{ctrl=true},{shared=true},{native=true}}) do
  s=start(opts)
  local t=expire(s,1,1)
  local g=t.group
  assert(not fills[g] and p[g]==nominal and T.snapshot(s,t,true).sharedPressure)
  near(grip[11],.32)
  assert(T.replace(s,t,'Soft',0))
  assert(not fills[g] and p[g]==nominal)
end
for _,opts in ipairs({{other=true},{external={}}}) do
  s=start(opts)
  setWear(s.tires[2],2,1)
  tick(s,40)
  assert(not s.tires[2].burst and not next(fills) and not next(grip))
end
-- Test a full reinitialisation and simultaneous failures with non-sequential IDs.
s=start()
local alarms={}
beamstate={lowpressure=true}
obj.playSFXOnceCT=function(_,_,node) alarms[#alarms+1]=node end
for i,t in ipairs(s.tires) do setWear(t,i%3+1,1-1e-9) end
tick(s)
assert(#alarms==4)
for i,t in ipairs(s.tires) do
  assert(alarms[i]==t.wd.node1 and wheels.wheels[t.id].isTireDeflated)
  wheels.wheels[t.id].isTireDeflated=false
  p[t.group]=nominal
end
T.reset(s)
tick(s,8)
assert(#alarms==4)
T.restore(s,true)
assert(beamstate.lowpressure,'cleared someone else’s warning lamp')
for i,t in ipairs(s.tires) do
  near(p[t.id],nominal)
  assert(not wheels.wheels[t.id].isTireDeflated)
end
beamstate=nil
-- A failure already handled by BeamNG is never mislabelled as wear.
s=start()
t=s.tires[4]
w=wheels.wheels[t.id]
w.isTireDeflated=true
setWear(t,2,1)
tick(s,5)
assert(not t.burst and not T.canFit(t) and not fills[t.group])
-- If the casing tears after the initial burst, no local fix can inflate it.
s=start()
t=s.tires[3]
t.wd.reinfBeams={21}
v.data.beams={[21]={beamSpring=400,beamDamp=25,springExpansion=35,dampExpansion=4}}
local broken=false
obj.beamIsBroken=function()return broken end
obj.setBeamSpringDamp=function(_,id,k,d,ke,de)
  assert(id==21 and k==20 and d<25 and ke<35 and de<4)
end
expire(s,3,2)
assert(T.canFit(t))
broken=true
assert(not T.canFit(t) and not T.replace(s,t,'Soft',0))
assert(t.burst and p[t.group]==s.atm and t.wear==1)
print('All 12 wear thresholds, simultaneous failures, lamp, physical damage and pressure isolation OK')
