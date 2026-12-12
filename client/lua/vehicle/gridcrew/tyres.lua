-- BeamNG wheel adapter. Only loaded by gridcrewService on the owning vehicle.
-- Thermal calculations are independent of this VM and unit tested separately.
local model=require('vehicle/gridcrew/thermal')
local blowout=require('vehicle/gridcrew/blowout')
local M={compounds=model.compounds,canFit=blowout.canFit}
local abs,min,max,sqrt=math.abs,math.min,math.max,math.sqrt
local function number(n) return type(n)=='number' and n>-math.huge and n<math.huge end
local function clamp(n,a,b) return max(a,min(b,n)) end
local function round(n,scale)
  if number(n) then return math.floor(n*scale+.5)/scale end
end
local function environment(state)
  local k=obj.getEnvTemperature and obj:getEnvTemperature()
  local p=obj.getEnvPressure and obj:getEnvPressure()
  state.air=number(k) and clamp(k-273.15,-65,100) or 20
  state.atm=number(p) and clamp(p,25000,145000) or 101325
  state.track=clamp(state.air+(state.trackHeat or 8),-65,110)
end
local function failed(w) return not w or w.isBroken or w.isTireDeflated or w.isPunctured end
local function pressure(t)
  if not t.group or not obj.getGroupPressure then return end
  local p=obj:getGroupPressure(t.group)
  if number(p) and p>0 and p<4e6 then return p end
end
local function rows(t)
  -- Find the actual lateral range, not x=0: many reference nodes are
  -- offset from the chassis centre. Do not rely on alternating node IDs.
  local sets={{},{},{}}
  local first,last=1e9,-1e9
  local entries={}
  for _,id in pairs(t.wd.treadNodes) do
    local n=v.data.nodes[id]
    if n then
      local x=0
      if t.wd.node2 then
        local pos=obj:getOriginalNodePositionRelative(id)
        if pos and number(pos.x) then x=pos.x*t.sign end
      end
      first,last=min(first,x),max(last,x)
      local base=number(n.frictionCoef) and n.frictionCoef or 1
      entries[#entries+1]={id=id,x=x,base=base,slide=number(n.slidingFrictionCoef) and n.slidingFrictionCoef or base}
    end
  end
  for _,entry in ipairs(entries) do
    local along=last-first>.04 and (entry.x-first)/(last-first) or .5
    local which=along<.33 and 1 or along>.67 and 3 or 2
    table.insert(sets[which],entry)
  end
  return sets
end

local function fresh(state,t,compound,trim,warm)
  local w=wheels.wheels[t.id] or {}
  t.compound=model.compounds[compound] and compound or 'Medium'
  t.sim=model.new(t.compound,state.air,warm and not state.external,
                  t.wd.tireWidth or w.tireWidth,w.radius or t.wd.radius)
  t.trim=clamp(number(trim) and trim or 0,-20,20)
  t.wear,t.celsius,t.brake,t.kPa=0,t.sim.surface,nil,nil
  t.sector,t.sectorWear,t.lastContact,t.blocked=nil,0,nil,nil
  t.installedAt=(t.installedAt or 0)+1
  t.nextPressure=0
end

local function otherThermals()
  if not extensions or not extensions.getLoadedExtensionsNames then return false end
  for _,name in ipairs(extensions.getLoadedExtensionsNames()) do
    if name:lower():find('luukstyrethermalsandwear',1,true) then return true end
  end
  return false
end

function M.init(state,msg)
  environment(state)
  state.overlay=otherThermals()
  local pressureController
  if controller and controller.getControllerSafe then
    local c=controller.getControllerSafe('tirePressureControl')
    pressureController=c and type(c.setGroupState)=='function'
  end
  local shared={}
  for i,t in ipairs(state.tires) do
    local wd,w=t.wd,wheels.wheels[t.id]
    t.sign=i%2==1 and 1 or -1
    t.group=v.data.pressureGroups and v.data.pressureGroups[w.pressureGroup] or w.pressureGroupId
    if t.group then shared[t.group]=(shared[t.group] or 0)+1 end
    t.cold=number(wd.pressurePSI) and wd.pressurePSI>0 and wd.pressurePSI*6894.76+101325 or nil
    t.measured=number(wd.specificHeatCapacityNode) and wd.specificHeatCapacityNode>0
      and number(wd.specificHeatCapacityCore) and wd.specificHeatCapacityCore>0
    t.nativeFriction=wd.enableThermalFriction==true or
      (number(wd.frictionCoefLow) and wd.frictionCoefLow~=1) or
      (number(wd.frictionCoefHigh) and wd.frictionCoefHigh~=1)
    t.nodes=rows(t)
    t.signal={}
    t.factor={}
    t.applied=1
    if wd.node2 then
      local a=obj:getOriginalNodePositionRelative(wd.node1)
      local b=obj:getOriginalNodePositionRelative(wd.node2)
      if a and b and abs(a.x-b.x)>.04 then t.outward=(a.x-b.x)*t.sign>0 and 1 or -1 end
    end
  end
  for _,t in ipairs(state.tires) do
    -- A pit fill is a physical write too. A shared chamber, active inflate
    -- controller or native thermal model must retain ownership even at a stop.
    t.allowFill=not state.external and not state.overlay and t.cold and t.group
      and shared[t.group]==1 and not pressureController and not t.wd.heatAffectsPressure
      and obj.setGroupPressure~=nil or false
    t.canPressure=t.allowFill and pressure(t)~=nil
    fresh(state,t,t.compound,0,msg.wear and msg.blankets and not msg.fit)
  end
end

-- Apply per-row grip to the JBeam's original coefficients. A two-row
-- pressureWheel receives its share of the centre strip on both rows.
local function friction(state,t,restore)
  if state.external or state.overlay or not obj.setNodeFrictionSlidingCoefs then return end
  local w=wheels.wheels[t.id]
  if failed(w) then
    t.factor={}
    return
  end
  local s=t.sim
  local middle=#t.nodes[2]>0
  for i=1,3 do
    if #t.nodes[i]>0 then
      local target=1
      if not restore then
        if t.nativeFriction then
          -- A JBeam with thermal friction already applies its own hot/cold curve.
          target=s.spec.peak*(1-.28*s.zones[i].wear^2)
        else
          target=s.zones[i].grip
          if not middle then
            local share=s.zones[2].load
            target=target*(1-share)+s.zones[2].grip*share
          end
        end
      end
      local old=t.factor[i] or 1
      if (restore and t.factor[i]) or abs(target-old)>=.001 or t.sectorDirty then
        for _,n in ipairs(t.nodes[i]) do
          local factor=target
          if not restore and n.id==t.sector then factor=factor*(1-.13*t.sectorWear) end
          obj:setNodeFrictionSlidingCoefs(n.id,n.base*factor,n.slide*factor)
        end
        if restore then t.factor[i]=nil else t.factor[i]=target end
      end
    end
  end
  t.sectorDirty=nil
end

-- Multiply the *current* absolute pressure by the change since our previous
-- application. Setting the same absolute target every frame would erase
-- changes due to tyre flex. Never fight a leak or a native pressure controller.
local function applyPressure(state,t,restore)
  if not t.canPressure or t.blocked then return end
  local w=wheels.wheels[t.id]
  if failed(w) then return end
  local p=pressure(t)
  if not p then return end
  local ideal=t.cold*t.applied
  if p<state.atm+15000 or p<ideal*.78 or p>ideal*1.25 then
    t.blocked=true
    return
  end
  local goal=restore and 1 or model.gasRatio(t.sim)*(1+t.trim*1000/t.cold)
  if (restore and t.applied~=1) or abs(goal-t.applied)>.0012 then
    local target=p*goal/t.applied
    if target>state.atm+12000 and target<t.cold*1.55 then
      obj:setGroupPressure(t.group,target)
      t.applied=goal
    end
  end
end

function M.restore(state,detach)
  if not state.air then return end
  for _,t in ipairs(state.tires) do
    friction(state,t,true)
    applyPressure(state,t,true)
    if detach and t.burst then blowout.remove(state,t) end
  end
end

function M.reset(state)
  -- A BeamNG reset replaced the node parameters and group pressures.
  -- Keep the actual tyre histories, including partial orders during a full repair.
  for _,t in ipairs(state.tires) do
    t.factor,t.applied,t.blocked,t.nextPressure={},1,nil,0
    t.sectorDirty=t.sector~=nil
    -- A full repair without a tyre order is not a free fresh set.
    if t.burst then
      t.burst=nil
      blowout.fail(state,t,true)
    end
  end
end

function M.configure(state,msg)
  if state.wear and not msg.wear then M.restore(state) end
  state.trackHeat=number(msg.trackHeat) and clamp(msg.trackHeat,-15,40) or 8
  state.wearRate=number(msg.wearRate) and clamp(msg.wearRate,.25,4) or 1
  state.blankets=msg.blankets==true
  for i,t in ipairs(state.tires) do
    -- Pausing wear or changing phase cannot inflate a failed tyre.
    if not t.burst then
      if state.racing and not msg.racing then
        fresh(state,t,t.compound,0,false)
      elseif not state.racing and msg.racing and state.racing~=nil and not t.fitted then
        fresh(state,t,t.compound,0,msg.wear and state.blankets)
      end
      if msg.fit and not t.fitted and model.compounds[msg.fit[i]] then
        fresh(state,t,msg.fit[i],0,false)
        t.fitted=true
      end
    end
  end
end

function M.replace(state,t,compound,trim)
  -- Only called at the physical fit event. Nothing changes on booking,
  -- preview, removal of an old wheel, or an abort before the fit.
  if not blowout.remove(state,t) then return false end
  local warm=state.wear and state.blankets and not state.overlay
  t.sectorDirty=t.sector~=nil
  fresh(state,t,compound,trim,warm)
  t.fitted,t.applied=true,1
  if state.wear and not state.external and not state.overlay then
    applyPressure(state,t,false)
  end
  return true
end

local function camber(t)
  if not t.outward or not obj.getNodePositionRelative then return 0 end
  local a=obj:getNodePositionRelative(t.wd.node1)
  local b=obj:getNodePositionRelative(t.wd.node2)
  if not a or not b then return 0 end
  local dx,dy,dz=a.x-b.x,a.y-b.y,a.z-b.z
  local len=sqrt(dx*dx+dy*dy+dz*dz)
  if len<.035 then return 0 end
  -- Outboard axle end higher than inboard = negative camber.
  return -math.asin(clamp(dz*t.outward/len,-1,1))*57.29578
end
local mate={2,1,4,3}

function M.update(state,dt)
  if #state.tires~=4 then return end
  environment(state)
  local speed=obj:getVelocity():length()
  local active=state.racing and state.wear and not state.external and not state.overlay
  for i,t in ipairs(state.tires) do
    local w=wheels.wheels[t.id]
    local x=t.signal
    local p=pressure(t)
    t.kPa=p and max(0,(p-state.atm)*.001) or nil
    if w and not w.isBroken then
      local peer=wheels.wheels[state.tires[mate[i]].id]
      local a=max(0,w.downForce or w.downForceRaw or 0)
      local b=peer and max(0,peer.downForce or peer.downForceRaw or 0) or a
      local contact=(w.downForceRaw or a)>0 and not t.burst and not failed(w)
      local side=w.lastSideSlip or 0
      x.air,x.track,x.speed=state.air,state.track,speed
      x.brake=w.brakeCoreTemperature or w.brakeSurfaceTemperature
      x.side,x.slip,x.power=side,w.lastSlip,w.slipEnergy
      x.load,x.contact=a,contact
      x.rolling=abs((w.angularVelocity or 0)*(w.radius or t.wd.radius or 0))
      x.camber=camber(t)
      x.transfer=(a-b)/max(1,a+b)
      x.active=active
      x.wearRate=state.wearRate
      x.braking=abs(w.brakingTorque or 0)>35 or
        (electrics and electrics.values and (electrics.values.brake or 0)>.12) or false
      x.pressureBias=0
      if p and t.cold and not t.blocked then
        local typical=t.cold*1.14-state.atm
        x.pressureBias=(p-state.atm)/max(50000,typical)-1
      end
      if t.measured and obj.getWheelAvgTemperature then
        local k=obj:getWheelAvgTemperature(w.wheelID or t.id)
        x.measured=number(k) and k-273.15 or nil
      end
      t.brake=w.brakeSurfaceTemperature or x.brake
      local s=t.sim
      model.step(s,x,dt)
      if not state.external then
        t.wear,t.celsius=s.wear,s.surface
      end
      if t.burst then
        blowout.update(state,t,p,dt)
      elseif active and s.wear>=1 and not failed(w) then
        -- Use the unsmoothed maximum of all three strips, never the rounded HUD.
        blowout.fail(state,t,false)
      elseif active and not failed(w) then
        if s.locked and w.lastTreadContactNode and (not t.sector or t.sector==w.lastTreadContactNode) then
          t.sector=w.lastTreadContactNode
          if s.flat-t.sectorWear>.01 then t.sectorWear=s.flat; t.sectorDirty=true end
        end
        friction(state,t,false)
        t.nextPressure=t.nextPressure-dt
        if t.nextPressure<=0 then
          applyPressure(state,t,false)
          t.nextPressure=.17
        end
      end
    end
  end
end

function M.describe(state,status)
  status.air=round(state.air,10)
  status.trackTemp=round(state.track,10)
  status.thermalMode=state.external and 'node' or state.overlay and 'other' or
    (not state.racing and 'standby') or (state.wear and 'active') or 'off'
  status.thermalWindows={}
  for name,spec in pairs(model.compounds) do status.thermalWindows[name]={spec.lo,spec.hi} end
  status.canPressure=status.thermalMode=='active' and #state.tires==4
  for _,t in ipairs(state.tires) do
    if not t.canPressure or t.blocked then status.canPressure=false end
  end
end

function M.snapshot(state,t,damage)
  local s=t.sim
  local active=state.wear and not state.external and not state.overlay
  local offset=state.external and number(t.celsius) and t.celsius-s.surface or 0
  local avg=round(s.surface+offset,10)
  local row={wear=t.wear,compound=t.compound,damaged=damage,fitted=t.fitted,celsius=avg,
    burst=t.burst and true or nil, sharedPressure=t.burst and not t.burst.vent or nil,
    surface={},zoneWear={},bands={},band=model.band(round(avg,1),t.compound),core=round(t.externalCore or s.core,10),
    air=round(t.externalGas or s.gas,10),brake=round(t.brake,1),kPa=round(t.kPa,10),
    gain=active and not damage and not t.nativeFriction and round(s.grip,1000) or nil,
    native=t.nativeFriction or nil, km=round(s.distance*.001,100),
    bias=round(t.signal.camber,10), load=round(t.signal.load,1),
    power=round(s.power/1000,10), peak=round(s.peak,1),
    override=t.blocked or nil, trim=t.trim, serial=t.installedAt,
    grain=round(s.grain,100),blister=round(s.blister,100),flat=round(s.flat,100),
    locked=s.locked or nil,spinning=s.spinning or nil}
  for i,z in ipairs(s.zones) do
    row.surface[i]=round(z.t+offset,10)
    -- Match the driver's whole-degree labels, including at a window edge.
    -- Grip itself is continuous and never uses rounded display temperatures.
    row.bands[i]=model.band(round(row.surface[i],1),t.compound)
    if active then row.zoneWear[i]=z.wear>=1 and 100 or min(99.9,round(z.wear*100,10)) end
  end
  return row
end

return M
