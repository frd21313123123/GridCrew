-- Wear failures are physical, but do not break a structural beam. Calling
-- beamstate.deflateTire here would advance the game's private broken-beam
-- counter. A pit crew could not then fit a second sound tyre on the same rim.
local M={}
local function wheel(t) return wheels.wheels[t.id] end
local function number(x) return type(x)=='number' and x>-math.huge and x<math.huge end

-- Keep the JBeam values needed at the fit event. Only soften the tyre carcass,
-- never hub, rim or suspension beams. Some custom wheels omit one or more sets.
local rates={treadBeams=.18,peripheryBeams=.18,sideBeams=.05,reinfBeams=.05}
local function soften(t,flat)
  if not obj.setBeamSpringDamp or not obj.beamIsBroken or not v.data.beams then return end
  for key,rate in pairs(rates) do
    for _,id in pairs(t.wd[key] or {}) do
      local b=v.data.beams[id]
      if b and obj:beamIsBroken(id) then
        flat.native=true
      elseif b and number(b.beamSpring) and number(b.beamDamp) and not flat.beams[id] then
        local k=number(b.springExpansion) and b.springExpansion or -1
        local c=number(b.dampExpansion) and b.dampExpansion or -1
        flat.beams[id]={b.beamSpring,b.beamDamp,k,c}
        obj:setBeamSpringDamp(id,b.beamSpring*rate,b.beamDamp*.45,k<0 and -1 or k*rate,c<0 and -1 or c*.45)
      end
    end
  end
end

local function grip(t,scale)
  if not obj.setNodeFrictionSlidingCoefs then return end
  for _,row in ipairs(t.nodes) do
    for _,n in ipairs(row) do
      obj:setNodeFrictionSlidingCoefs(n.id,n.base*scale,n.slide*scale)
    end
  end
  t.factor={}
end

local function damage(state,t,on)
  local w=wheel(t)
  w.isTireDeflated=on
  if w.name and damageTracker and damageTracker.setDamage then
    damageTracker.setDamage('wheels','tire'..w.name,on,false)
  end
  if not beamstate then return end
  if on then
    if not beamstate.lowpressure then
      beamstate.lowpressure,state.ownsLamp=true,true
    end
  elseif state.ownsLamp then
    for _,other in pairs(wheels.wheels) do
      if other.isTireDeflated or other.isPunctured then return end
    end
    beamstate.lowpressure,state.ownsLamp=false,nil
  end
end

function M.fail(state,t,silent)
  local w=wheel(t)
  if t.burst or not w or w.isBroken or w.isTireDeflated or w.isPunctured then return end
  local flat={beams={},vent=t.allowFill and not t.blocked or false}
  t.burst=flat
  state.publishIn=0
  local previous=t.kPa or 200
  soften(t,flat)
  -- Ambient *absolute* pressure is zero gauge pressure. Never drain a
  -- shared reservoir or write over a vehicle's inflation controller.
  if flat.vent and not flat.native then
    obj:setGroupPressure(t.group,state.atm)
    t.kPa=0
  end
  grip(t,.32)
  damage(state,t,true)
  if not silent then
    if obj.playSFXOnceCT and t.wd.node1 then
      -- A missing optional audio event must never cancel a physical failure.
      local size=number(w.tireVolume) and w.tireVolume or .05
      pcall(obj.playSFXOnceCT,obj,'event:>Vehicle>Failures>tire_burst',t.wd.node1,
        math.min(1,math.max(.32,previous/500)),1,math.min(5,size*5),0)
    end
    if guihooks and guihooks.messageForSeatedPlayers and w.name then
      pcall(guihooks.messageForSeatedPlayers,{txt='vehicle.beamstate.tireDeflated',context={wheelName=w.name}},5,
        'gridcrew.burst.'..w.name)
    end
  end
end

-- Keep an open casing at ambient pressure as its volume changes. A real tear
-- or impact transfers control back to the game, including at the next stop.
function M.update(state,t,pressure,dt)
  local flat=t.burst
  if not flat.vent or flat.native or not pressure then return end
  flat.next=(flat.next or 0)-dt
  if flat.next<=0 then
    if math.abs(pressure-state.atm)>1300 then
      obj:setGroupPressure(t.group,state.atm)
      t.kPa=0
    end
    flat.next=.1
  end
end

function M.canFit(t)
  local w,flat=wheel(t),t.burst
  if not w or w.isBroken then return false end
  if not flat then return not w.isTireDeflated end
  if flat.native or w.isPunctured then return false end
  for id in pairs(flat.beams) do
    if obj:beamIsBroken(id) then flat.native=true; return false end
  end
  return true
end

function M.remove(state,t)
  if not t.burst then return true end
  if not M.canFit(t) then return false end
  for id,b in pairs(t.burst.beams) do
    obj:setBeamSpringDamp(id,b[1],b[2],b[3],b[4])
  end
  grip(t,1)
  if t.burst.vent then obj:setGroupPressure(t.group,t.cold) end
  damage(state,t,false)
  t.burst,t.applied,t.kPa=nil,1,nil
  return true
end

return M
