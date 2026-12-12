-- Pure model. Run identically under the vehicle's LuaJIT and BeamMP Lua 5.3.
local T=require('vehicle/gridcrew/thermal')
local S=require('service')
local function near(a,b,tol) assert(math.abs(a-b)<tol,tostring(a)..' / '..tostring(b)) end
local function run(s,seconds,patch,hz)
  local x={active=true,air=22,track=31,brake=110,load=3850,speed=40,rolling=40,slip=.38,power=1250}
  for k,v in pairs(patch or {}) do x[k]=v end
  for _=1,math.floor(seconds*(hz or 60)) do T.step(s,x,1/(hz or 60)) end
  return s
end
local function start(c,warm) return T.new(c or 'Medium',22,warm,.26,.33) end
local function bands(c)
  local spec=T.compounds[c]
  assert(T.band(nil,c)==0 and T.band(spec.lo-26,c)==1 and T.band(spec.lo-.01,c)==2)
  assert(T.band(spec.lo,c)==3 and T.band(spec.hi,c)==3 and T.band(spec.hi+1,c)==4)
  assert(T.band(spec.hi+18,c)==5)
end
for c in pairs(T.compounds) do
  bands(c)
  local s=start(c,true)
  assert(s.surface==70 and s.gas<s.core and s.core<s.surface and T.gasRatio(s)>1)
end
local static={speed=0,rolling=0,slip=0,power=0,brake=22,track=22}
local parked=run(start(),120,static)
near(parked.surface,22,1e-8)
assert(parked.wear==0 and parked.age==0)
local airborne=run(start(),60,{contact=false,load=7000,brake=22,rolling=120,slip=70,power=85000})
near(airborne.surface,22,1e-6)
assert(airborne.wear==0 and not airborne.spinning)
local brake=run(start(),90,{brake=570,speed=0,rolling=0,slip=0})
assert(brake.core>parked.core+3 and brake.gas>parked.gas+2 and brake.wear==0)
local straights={}
for _,c in ipairs({'Soft','Medium','Hard'}) do
  local s=start(c)
  local cold=run(s,1).grip
  run(s,99)
  near(s.zones[1].t,s.zones[3].t,.001)
  assert(s.surface>s.core and s.core>s.gas and s.gas>22 and s.grip>cold)
  assert(s.distance>3999 and T.gasRatio(s)>1.01)
  straights[c]=s
end
assert(straights.Soft.wear>straights.Medium.wear and straights.Medium.wear>straights.Hard.wear)
assert(straights.Soft.surface>straights.Medium.surface and straights.Medium.surface>straights.Hard.surface)
-- Daytona reference run: 12 °C ambient, no blankets, low sliding work.
-- The car should reach the Soft window while the set is still serviceable.
local oval=T.new('Soft',12,false,.265,.32)
local circle={air=12,track=20,load=4100,speed=49,rolling=49,camber=-1.7,slip=.1,power=0,brake=100,active=true}
for k=1,5 do
  for j=1,1632 do
    circle.pressureBias=(300*T.gasRatio(oval)-101)/241-1
    T.step(oval,circle,.05)
  end
  if k==1 then assert(oval.surface>45 and oval.surface<70) end
  if k==3 then assert(oval.surface>=oval.spec.lo and oval.wear<.32) end
end
assert(oval.surface<=oval.spec.hi and oval.wear<.5)
local gentle=run(start(),60,{wearRate=.5})
local sprint=run(start(),60,{wearRate=2})
near(gentle.wear*4,sprint.wear,.000001)
near(gentle.surface,sprint.surface,.000001)
near(gentle.gas,sprint.gas,.000001)
assert(sprint.grip<gentle.grip)
local outside=run(start(),12,{transfer=.75,side=-3.6,slip=4,load=6250,power=20600})
assert(outside.zones[3].t>outside.zones[1].t+9 and outside.zones[3].wear>outside.zones[1].wear)
local inside=run(start(),12,{camber=-3,load=5000,power=5000,slip=2})
assert(inside.zones[1].t>inside.zones[3].t+2)
local over=run(start(),25,{pressureBias=.29})
local under=run(start(),25,{pressureBias=-.26})
assert(over.zones[2].t>over.zones[1].t and under.zones[2].wear<under.zones[1].wear)
local scrub=run(start(),7,{speed=0,rolling=34,slip=31,power=60000})
assert(scrub.spinning and scrub.flat==0 and scrub.grain>0 and scrub.wear>0 and scrub.surface>60)
local lock=run(start(),1.1,{speed=32,rolling=0,braking=true,slip=32,power=84500})
assert(lock.locked and lock.flat>.25 and lock.wear>0 and lock.surface>22)
local drift=run(start(),1.1,{speed=32,rolling=0,braking=true,slip=32,side=31.98,power=84500})
assert(not drift.locked and drift.flat==0)
local hot=run(start(),110,{load=5100,slip=6,power=27000,brake=350})
assert(hot.surface>127 and hot.core>100 and hot.blister>0 and hot.grip<.9)
local surface,wear,core,blister=hot.surface,hot.wear,hot.core,hot.blister
run(hot,20,static)
assert(hot.surface<surface-10 and math.abs(hot.core-core)<surface-hot.surface)
assert(hot.wear==wear and hot.blister==blister)
local off=run(start(),90,{active=false,slip=5,power=11000})
assert(off.wear==0 and off.blister==0 and off.flat==0 and off.surface>22)
local normal=run(start(),90,{},60)
for _,fps in ipairs({10,18,30,120,165}) do
  local s=run(start(),90,{},fps)
  near(s.surface,normal.surface,.04)
  near(s.wear,normal.wear,.00002)
  near(s.grip,normal.grip,.0002)
end
local extremes=run(start(),30,{air=0/0,track=0/0,speed=math.huge,side=0/0,
  rolling=400,slip=90,power=1e14,brake=1e14,transfer=1e14,camber=1e14,load=1e12})
assert(extremes.surface<=224 and extremes.grip>=.46 and extremes.wear<=1)
assert(S.defaults('F1').blankets and not S.defaults('GT').blankets and not S.defaults('NASCAR').blankets)
local cfg=S.config(S.defaults('GT'),{trackHeat=72,blankets=true})
assert(cfg.trackHeat==40 and cfg.blankets)
assert(cfg.wearRate==1 and S.config(cfg,{wearRate=-10}).wearRate==.25)
assert(S.config(cfg,{wearRate=80}).wearRate==4 and S.config(cfg,{wearRate=1.44}).wearRate==1.5)
assert(S.config(cfg,{wearRate=0/0}).wearRate==1)
assert(S.config(cfg,{trackHeat=-50}).trackHeat==-15)
local o=assert(S.order(cfg,{tires=true,trimFront=-10,trimRear=15,wheelMask=5}))
assert(o.trimFront==-10 and o.trimRear==15 and o.wheelMask==5)
for _,bad in ipairs({-21,21,.5,'10',true,{},0/0,math.huge}) do
  assert(not S.order(cfg,{tires=true,trimFront=bad}))
end
assert(not S.order(S.config(cfg,{wear=false}),{tires=true,trimRear=15}).trimRear)
print('Thermal balance, pressure, compounds, slip, 10–165 Hz and order validation OK')
