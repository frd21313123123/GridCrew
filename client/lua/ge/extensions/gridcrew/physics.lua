-- GELua bridge. Only the owner of the vehicle runs this code. Remote clients
-- render the crew from the same clock, without writing into remote physics.
local M = {}
local vehicles, generation = {}, 0

local function progress(now, first, last)
  if not first or not last or now < first then return 0 end
  if now >= last then return 1 end
  return (now - first) / (last - first)
end

-- The jack approaches before contact, rises on a smooth ramp and settles
-- before the operator pulls it clear. A Cup stop has two separate strokes.
local function stroke(pit,now,cfg)
  if not cfg.lift or not pit.tireStart or now<pit.tireStart or now>=pit.tireEnd then return 0,0 end
  local a,b=pit.tireStart,pit.tireEnd
  local side=0
  if pit.side then
    side=pit.side
  elseif cfg.series=='NASCAR' then
    local mid=(a+b)*.5
    local gap=pit.transfer or math.min(.78,(b-a)*.072)
    if now<mid then b=mid-gap; side=1 else a=mid+gap; side=-1 end
  end
  local duration=b-a
  local ramp=math.min(duration*.21,cfg.series=='F1' and .54 or .78)
  local lead=math.min(duration*.045,.14)
  local trail=math.min(duration*.095,.34)
  local x=math.max(0,math.min(1,(now-a-lead)/ramp,(b-trail-now)/ramp))
  return x*x*(3-2*x),side
end
local function service(pit, now, config)
  local order = pit.order or {}
  local lift,side=stroke(pit,now,config)
  local p = {
    id = tostring(pit.id), tires = order.tires == true, compound = order.compound,
    trimFront=order.trimFront or 0, trimRear=order.trimRear or 0,
    fuel = tonumber(order.fuel) or 0, repair = order.repair or 'none',
    allowFuel = config.refuel == true, allowReset = config.fullRepair == true and order.consent == true,
    lift=lift, liftSide=side,
    tireProgress = progress(now, pit.tireStart, pit.tireEnd),
    fuelProgress = progress(now, pit.fuelStart and pit.fuelStart + 0.8, pit.fuelEnd and pit.fuelEnd - 0.8),
    repairProgress = progress(now, pit.repairStart, pit.repairEnd),
    changed = {}, selected = {}
  }
  for _, wheel in ipairs(pit.wheels or {}) do
    p.selected[wheel.index]=true
    if wheel.finish and now >= (wheel.fitAt or wheel.finish) then p.changed[wheel.index] = true end
  end
  return p
end

local function send(car, data)
  car:queueLuaCommand("if not extensions.gridcrewService then extensions.load('gridcrewService') end " ..
    "if extensions.gridcrewService then extensions.gridcrewService.control(" .. serialize(data) .. ") end")
end

function M.update(car, driver, now, config, laneLimit)
  if not car or not now then return end
  config = config or {}
  local id = car:getID()
  local s = vehicles[id]
  if not s then
    generation = generation + 1
    s = {token = generation, status = {ready = false, warnings = {}}}
    vehicles[id] = s
  end
  local racing = driver ~= nil and (not driver.status or driver.status == 'active')
  local pit = racing and driver.pit or nil
  if pit and (pit.preview or not pit.start or not pit.finish or now < pit.start or now >= pit.finish) then pit = nil end
  local pitId = pit and tostring(pit.id)
  local wear = racing and config.wear == true
  local limit = racing and laneLimit or nil
  if s.pitId == pitId and s.wear == wear and s.racing == racing and s.limit == limit and s.last and
      s.blankets==config.blankets and s.trackHeat==config.trackHeat and s.wearRate==config.wearRate and
      now >= s.last and now < s.last + (pit and (config.lift and .025 or .075) or 0.5) then return end
  if pitId and s.pitId ~= pitId then s.status.report = nil end
  s.pitId, s.last, s.wear, s.racing, s.limit = pitId, now, wear, racing, limit
  s.pit = pit and service(pit, now, config)
  s.blankets,s.trackHeat,s.wearRate=config.blankets,config.trackHeat,config.wearRate
  send(car, {token = s.token, wear = wear, racing = racing, pitLimit = limit,
    blankets=s.blankets,trackHeat=s.trackHeat,wearRate=s.wearRate,fit = driver and driver.fit, pit = s.pit})
end

function M.receiveVehicle(id, token, status)
  local s = vehicles[id]
  if not s or s.token ~= token or type(status) ~= 'table' then return end
  local request = status.requestReset
  status.requestReset = nil
  s.status = status
  -- The vehicle VM first records all tank levels. Independently validate the
  -- current stop and order here so a delayed callback cannot reset a new car.
  local pit = s.pit
  if not request or not pit or request ~= pit.id or s.reset == request or
      pit.repair ~= 'full' or not pit.allowReset or pit.repairProgress < 1 or not status.held then return end
  local car = getObjectByID(id)
  if not car or car:getVelocity():length() > 0.75 then return end
  s.reset = request
  -- getRotation() can still describe the spawn orientation. Reconstruct the
  -- current chassis basis from the physical reference nodes. BeamNG vehicles
  -- are authored facing -Y. Keep the current box without a safe-spawn search.
  local pos = car:getPosition()
  local rot = quatFromDir(-car:getDirectionVector(), car:getDirectionVectorUp())
  car:setPosRot(pos.x, pos.y, pos.z, rot.x, rot.y, rot.z, rot.w)
  car:resetBrokenFlexMesh()
end

function M.status(id)
  return vehicles[id] and vehicles[id].status or {ready = false, warnings = {}}
end

function M.remove(id)
  local s = vehicles[id]
  if not s then return end
  vehicles[id] = nil
  local car = getObjectByID(id)
  if car then
    car:queueLuaCommand("if extensions.gridcrewService then extensions.gridcrewService.detach(" .. s.token .. ") end")
  end
end

function M.clear()
  for id in pairs(vehicles) do M.remove(id) end
end

return M
