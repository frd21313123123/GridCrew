-- Thermal and wear model for one slick. No game globals. SI units except
-- Celsius, degrees of camber and the dimensionless wear / grip coefficients.
-- Order is ALWAYS inside, centre, outside, on either side of the car.
local M = {}
local abs, exp, min, max, sqrt = math.abs, math.exp, math.min, math.max, math.sqrt
local function limit(x,lo,hi) return max(lo,min(hi,x)) end
local function square(x) return x*x end
local function valid(n) return type(n)=='number' and n>-math.huge and n<math.huge end
local function sample(x,other) return valid(x) and x or other end
local function ramp(x,lo,hi)
  local t=limit((x-lo)/(hi-lo),0,1)
  return t*t*(3-2*t)
end

-- GridCrew dry compounds. These are game calibration values, not manufacturer
-- data. 'life' is a reference distance on a clean track, not a retirement timer.
M.compounds = {
  Soft   = {lo=72, hi=92,  life=60000,  peak=1.045, heat=1.10, mass=.94, cold=.080, hot=.25},
  Medium = {lo=80, hi=102, life=90000,  peak=1,     heat=1,    mass=1,   cold=.095, hot=.23},
  Hard   = {lo=88, hi=112, life=130000, peak=.970,  heat=.93,  mass=1.08,cold=.112, hot=.21}
}
function M.band(temp,compound)
  local c=M.compounds[compound] or M.compounds.Medium
  if not valid(temp) then return 0 end
  if temp<c.lo-25 then return 1 end
  if temp<c.lo then return 2 end
  if temp<=c.hi then return 3 end
  return temp<c.hi+18 and 4 or 5
end

function M.new(compound,ambient,warm,width,radius)
  local c=M.compounds[compound] or M.compounds.Medium
  local air=limit(sample(ambient,20),-65,100)
  local cover=warm and max(air,70) or air
  local scale=limit(sample(width,.26)/.26*sample(radius,.33)/.33,.58,1.9)
  local s={spec=c,scale=scale,compound=M.compounds[compound] and compound or 'Medium',
    core=air+.87*(cover-air), gas=air+.68*(cover-air), ref=air, surface=cover,
    distance=0, flat=0, lockTime=0, locked=false, spinning=false, age=0,
    wear=0, grain=0, blister=0, peak=cover, grip=1, accel=0, transfer=0, power=0, zones={}}
  for i=1,3 do
    s.zones[i]={t=cover,wear=0,grain=0,blister=0,load=1/3,grip=1}
  end
  return s
end

-- A bounded estimate of the hot absolute pressure for a sealed tyre.
-- The engine still owns the change in volume caused by speed and deflection.
function M.gasRatio(s)
  return limit((s.gas+273.15)/(s.ref+273.15),.88,1.38)
end

local function performance(s,z,press)
  local c=s.spec
  -- The contact layer reacts quickly but a single hot corner should not
  -- create a fully warmed carcass. Excess surface heat matters immediately.
  local working=.72*z.t+.28*s.core
  local cold=ramp(c.lo-working,0,72)
  local hot=ramp(max(z.t-5,working)-c.hi,0,50)
  local gTemp=1-c.cold*cold-c.hot*hot
  local gWear=1-.12*z.wear^1.55-.24*ramp(z.wear,.71,1)
  local gRubber=1-.09*z.grain-.155*z.blister-.05*s.flat
  local gPressure=1-min(.092,(press<0 and .64 or .44)*square(press))
  z.grip=limit(c.peak*gTemp*gWear*gRubber*gPressure,.46,1.06)
end

-- Gas and carcass are slow reservoirs. The three tread strips exchange
-- heat with the road, air, each other and the carcass. All conducted heat
-- is evaluated against the same previous state to keep the shoulders symmetric.
local function integrate(s,dt,env,track,brake,airSpeed,rolling,load,slip,power,bias,press,lock,touch,active,wearRate)
  local c,scale=s.spec,s.scale
  local flow=sqrt(min(125,airSpeed)/38)
  local footprint=touch and limit(load/3800,0,2.4)^.48 or 0
  local body,gas=s.core,s.gas
  local z=s.zones
  local middle=z[2].t
  local inward,outward=z[1].t,z[3].t
  -- On ovals BeamNG can report essentially zero friction work for a whole
  -- straight. Even then the contact patch flexes every revolution. The
  -- effective hysteresis loss increases with belt speed and falls as the
  -- cold rubber warms. Bound it at speed to avoid runaway heating.
  local loss=(.012+.009*ramp(rolling,13,57))*(1+.24*(1-ramp(body,24,68))-.23*ramp(body,60,113))
  local flex=load*rolling*(loss+.005*max(0,-press))*c.heat
  local toBelt=flex*.5
  local scrub=power*(.41/(1+.012*slip))*c.heat
  local toGas=(body-gas)*11*scale
  local fromBrake=max(0,brake-body)*.92*scale
  local toAir=(body-env)*(5.2+3.1*flow)*scale
  local qBody=toBelt+fromBrake-toAir-toGas
  local qGas=toGas+(env-gas)*(1.4+flow*.7)*scale+max(0,brake-gas)*.21*scale
  local mid=limit(.335+.34*press,.20,.485)
  local edge=(1-mid)*.5
  z[1].load=edge*(1-bias)
  z[2].load=mid
  z[3].load=edge*(1+bias)
  local grip,avg,highest,grain,blister=0,0,0,0,0
  for i=1,3 do
    local part=z[i]
    local t,share=part.t,part.load
    local diffusion=(i==2 and (inward+outward-2*t) or (middle-t))*10*scale
    local conduct=(t-body)*23*scale
    local cool=(t-env)*(2.1+4.9*flow)*scale
    local road=(t-track)*(2.4+2.7*flow)*footprint*share*3*scale
    -- Very hot rubber sheds more energy to the environment.
    local flash=max(0,t-114)
    local rise=(scrub+flex-toBelt)*share+diffusion-conduct-cool-road-.26*flash*flash*scale
    qBody=qBody+conduct
    part.t=limit(t+dt*rise/(530*scale*c.mass),-70,224)
    if active and touch and (rolling>0 or slip>0) then
      local cold=ramp(c.lo-t,4,50)
      local hot=ramp(t-c.hi,0,57)
      local overload=limit((load/3750)^.44,.15,2.05)
      local shearing=ramp(slip,.6,6)*min(1.7,power/10500)
      local polish=ramp(t,c.lo-15,c.lo+6)*(1-hot)*min(1,rolling*.06)
      part.grain=limit(part.grain+dt*(.041*cold*shearing*share*3-.019*polish),0,1)
      -- Blistering requires heat in the belt as well as a hot contact patch.
      local soak=ramp(body,c.hi-20,c.hi+12)*ramp(t,c.hi+6,c.hi+42)
      part.blister=limit(part.blister+dt*.026*soak*min(1.5,footprint),0,1)
      local abrasion=(rolling+(1.1+1.6*ramp(slip,4,26))*slip+min(145,power/890))*overload
      local damage=1+.38*cold*shearing+1.55*hot+.58*part.grain+part.blister+.7*lock
      part.wear=min(1,part.wear+dt*wearRate*abrasion*(share*3)^1.08*damage/(c.life*sqrt(scale)))
    end
    performance(s,part,press)
    grip=grip+part.grip*share
    avg=avg+part.t/3
    highest=max(highest,part.wear)
    grain=max(grain,part.grain)
    blister=max(blister,part.blister)
  end
  s.core=limit(body+dt*qBody/(7600*scale),-70,205)
  s.gas=limit(gas+dt*qGas/(510*scale),-70,165)
  s.surface,s.peak,s.grip=avg,max(s.peak,avg),grip
  s.wear,s.grain,s.blister=highest,grain,blister
end

-- Advance from one BeamNG sample. A large render interval is integrated in
-- bounded substeps. No free heating in the air or abrasion while parked.
function M.step(s,x,dt)
  if not valid(dt) or dt<=0 then return end
  dt=min(dt,.5)
  local air=limit(sample(x.air,20),-65,100)
  local road=limit(sample(x.track,air),-65,110)
  local brake=limit(sample(x.brake,air),-65,1100)
  local travel=limit(abs(sample(x.speed,0)),0,170)
  local belt=limit(abs(sample(x.rolling,0)),0,185)
  local load=limit(sample(x.load,0),0,24000)
  local touch=load>45 and x.contact~=false
  if not touch then load=0 end
  -- lastSlip is already the magnitude. Adding |lastSideSlip| again would
  -- apply cornering heat twice. slipEnergy is sampled power (J/s).
  local slip=touch and limit(abs(sample(x.slip,0)),0,105) or 0
  local power=touch and limit(sample(x.power,load*slip*.83),0,min(175000,load*slip*2.35)) or 0
  local moving=touch and max(belt,travel,slip)>.28
  local speed=moving and belt or 0
  if not moving then slip,power=0,0 end
  local transfer=limit(sample(x.transfer,0),-1,1)
  local camber=limit(sample(x.camber,0),-9,9)
  local side=limit(abs(sample(x.side,0)),0,65)
  local press=limit(sample(x.pressureBias,0),-.65,.65)
  local lean=limit(.071*camber+transfer*(.30+.44*ramp(side,.05,3)),-.62,.62)
  local filtered=1-exp(-dt/.16)
  s.transfer=s.transfer+(lean-s.transfer)*filtered
  s.power=s.power+(power-s.power)*filtered
  -- Require longitudinal slip AND a nearly stationary belt. Drifting on
  -- rolling wheels, wheelspin, reverse and airborne braking are not lockups.
  local longitudinal=sqrt(max(0,slip*slip-side*side))
  local lock=touch and x.braking and travel>5 and belt<.13*travel and longitudinal>travel*.54
  s.lockTime=lock and s.lockTime+dt or 0
  s.locked=s.lockTime>=.08
  s.spinning=touch and belt>travel+3 and longitudinal>2.5
  if s.locked and x.active then
    s.flat=min(1,s.flat+dt*limit(power/85000,0,1.9)*.39)
  end
  if moving and x.active then
    s.distance=s.distance+dt*max(travel,speed*.3)
    s.age=s.age+dt
  end
  local n=math.ceil(dt/.035)
  local interval=dt/n
  local wearRate=limit(sample(x.wearRate,1),.25,4)
  for _=1,n do
    integrate(s,interval,air,road,brake,travel,speed,load,slip,power,s.transfer,press,
              s.locked and 1 or 0,touch,x.active,wearRate)
  end
  -- Some vehicles explicitly model thermal nodes. Use those observations
  -- as a weak correction only for an active sensor, never as a cold reset.
  if valid(x.measured) and x.measured>-65 and x.measured<240 then
    local correction=(x.measured-s.surface)*(1-exp(-dt/15))
    for _,zone in ipairs(s.zones) do zone.t=limit(zone.t+correction,-70,224) end
    s.surface=(s.zones[1].t+s.zones[2].t+s.zones[3].t)/3
  end
end
return M
