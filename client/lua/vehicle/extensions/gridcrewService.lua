-- Vehicle Lua for the local driver's car. The GE bridge supplies normalized
-- progress derived from server time. No operation depends on the frame count.
local M = {}
local abs, min, max = math.abs, math.min, math.max
local compounds = {
  Soft   = {distance = 35000, grip = 1.045},
  Medium = {distance = 55000, grip = 1.000},
  Hard   = {distance = 80000, grip = 0.970}
}
local state

local function number(n)
  return type(n) == 'number' and n > -math.huge and n < math.huge
end

local function tanks()
  local all = energyStorage and energyStorage.getStorages and energyStorage.getStorages() or {}
  local result, fuel, capacity, leak, unsupported = {}, 0, 0, false, false
  for _, tank in pairs(all) do
    if tank.type == 'fuelTank' then
      if number(tank.capacity) and tank.capacity > 0 and number(tank.remainingVolume) and tank.setRemainingVolume then
        result[#result + 1] = tank
        fuel = fuel + tank.remainingVolume
        capacity = capacity + tank.capacity
        leak = leak or (tank.currentLeakRate or 0) > 0
      else
        unsupported = true
      end
    end
  end
  return result, fuel, capacity, leak, unsupported
end

local function warn(p, text)
  if not p.seen[text] then
    p.seen[text] = true
    p.errors[#p.errors + 1] = text
  end
end

-- Each pulse is an increment of the *total* requested litres, distributed
-- over all tanks in proportion to free space. Late and repeated pulses are safe.
local function refuel(p, data)
  local fraction = data.fuelProgress
  if data.fuel == 0 or fraction <= 0 or p.fuelDone then return end
  local list, current, capacity, leak, unsupported = tanks()
  if not data.allowFuel or capacity == 0 or leak or unsupported then
    warn(p, leak and 'Обнаружена течь бака' or 'Дозаправка недоступна')
    p.fuelDone = true
    return
  end
  local free = max(0, capacity - current)
  if not p.goal then p.goal = data.fuel == -1 and free or min(free, max(0, data.fuel)) end
  local amount = min(free, max(0, p.goal * fraction - p.added))
  if fraction >= 1 and data.fuel == -1 then amount = free end
  if amount > 0 then
    for _, tank in ipairs(list) do
      tank:setRemainingVolume(tank.remainingVolume + (tank.capacity - tank.remainingVolume) * amount / free)
    end
    p.added = p.added + amount
    p.checkFuel = current + amount
  end
  p.fuelDone = fraction >= 1
end

local corner = {FL = 1, FR = 2, RL = 3, RR = 4, LF = 1, RF = 2, LR = 3}

local function discoverTires()
  local list, named, count = {}, {}, 0
  for id, wheel in pairs(wheels and wheels.wheels or {}) do
    if wheel.hasTire ~= false and wheel.rotatorType ~= 'rotator' then
      local wd = v.data.wheels[id]
      if not wd or not wd.treadNodes or not next(wd.treadNodes) or not wd.node1 then return {} end
      local at = obj:getOriginalNodePositionRelative(wd.node1)
      local tire = {id = id, at = at, wd = wd, wear = 0, compound = 'Medium'}
      count = count + 1
      list[count] = tire
      local index = corner[string.upper(wheel.name or '')]
      if index then named[index] = tire end
    end
  end
  if count ~= 4 then return {} end
  if named[1] and named[2] and named[3] and named[4] then return named end
  -- Custom four-wheel JBeams sometimes omit FL/FR/RL/RR. A JBeam's +X
  -- points left and -Y points forward, irrespective of its heading in the map.
  table.sort(list, function(a, b) return a.at.y < b.at.y end)
  if list[3].at.y - list[2].at.y < 0.3 then return {} end
  for i = 1, 3, 2 do
    if abs(list[i].at.x - list[i+1].at.x) < 0.3 then return {} end
    if list[i].at.x < list[i+1].at.x then list[i], list[i+1] = list[i+1], list[i] end
  end
  return list
end

-- Optional Node Based Tire Wear controller. Merely having its ZIP mounted
-- is not enough. Probe the controller on this vehicle, once per vehicle VM.
local function tireController(tires)
  if #tires~=4 or not controller or type(controller.getController)~='function' then return end
  local ok,api=pcall(controller.getController,'wheeldamage')
  if ok and type(api)=='table' and type(api.replaceTire)=='function'
    and type(api.getWheelDamage)=='function' and type(api.getWheelThermals)=='function' then
    for _,tire in ipairs(tires) do
      local w=wheels.wheels[tire.id]
      if not w or type(w.wheelCollision)~='table' or type(w.treadNodes)~='table' then return end
    end
    return api
  end
end

local function externalReading(api,tire)
  local ok,map=pcall(api.getWheelDamage,tire.id)
  if ok and type(map)=='table' then
    local worst=0
    for _,n in pairs(map) do if number(n) then worst=max(worst,n) end end
    tire.wear=min(1,worst*.01)
  end
  local read,thermal=pcall(api.getWheelThermals,tire.id)
  if read and type(thermal)=='table' and number(thermal.treadSurfaceTemperature) then
    tire.celsius=thermal.treadSurfaceTemperature
  end
end

local function friction(tire, factor)
  if state.external then return end
  if not tire.factor and factor == 1 then return end
  if factor ~= 1 and tire.factor and abs(tire.factor - factor) < 0.001 then return end
  local w = wheels.wheels[tire.id]
  -- BeamNG installs its own reduced grip on a collapsed tire. Never undo that.
  if not w or w.isBroken or w.isTireDeflated then tire.factor = nil return end
  for _, id in pairs(tire.wd.treadNodes) do
    local node = v.data.nodes[id]
    local base = number(node.frictionCoef) and node.frictionCoef or 1
    local sliding = number(node.slidingFrictionCoef) and node.slidingFrictionCoef or base
    obj:setNodeFrictionSlidingCoefs(id, base * factor, sliding * factor)
  end
  tire.factor = factor ~= 1 and factor or nil
end

local function updateWear(dt)
  for _, tire in ipairs(state.tires) do
    local w = wheels.wheels[tire.id]
    if w and not w.isBroken and not w.isTireDeflated and not w.isPunctured then
      local c = compounds[tire.compound]
      if (w.downForceRaw or 0) > 0 then
        -- A locked tire and a spinning tire both wear even if wheel speed or
        -- vehicle speed alone would suggest they had stopped.
        local speed = abs((w.angularVelocity or 0) * (w.radius or 0))
        local slip = min(80, abs(w.lastSlip or 0) + abs(w.lastSideSlip or 0))
        -- Use filtered wheel load and BeamNG's Kelvin telemetry when available.
        -- Bound both multipliers to keep spikes from consuming an entire set.
        local load = min(1.7, max(.6, ((w.downForce or w.downForceRaw)/3500)^.42))
        local kelvin = obj.getWheelAvgTemperature and obj:getWheelAvgTemperature(w.wheelID or tire.id)
        tire.celsius = number(kelvin) and kelvin>170 and kelvin-273.15 or nil
        local heat = min(1.8, 1 + max(0,(tire.celsius or 80)-95)/70)
        tire.wear = min(1, tire.wear + (speed + 5 * slip) * load * heat * dt / c.distance)
      end
      friction(tire, c.grip * (1 - 0.28 * tire.wear ^ 2))
    end
  end
end

local function changeTire(tire, compound)
  local w, wd = wheels.wheels[tire.id], tire.wd
  if not w or w.isBroken or w.isTireDeflated then return false end
  local group = v.data.pressureGroups and v.data.pressureGroups[w.pressureGroup]
  local pressure = wd.pressurePSI and (wd.pressurePSI * 6894.76 + 101325)
  if w.isPunctured then
    if not group or not pressure then return false end
    -- Restore only the four groups softened by wheels.lua during a slow leak.
    -- A broken pressure structure is not repairable by setting its pressure.
    local groups = {wd.treadBeams or {}, wd.sideBeams or {}, wd.peripheryBeams or {}, wd.reinfBeams or {}}
    for _, groupIds in ipairs(groups) do
      for _, id in pairs(groupIds) do
        local beam = v.data.beams[id]
        if obj:beamIsBroken(id) or not beam or not number(beam.beamSpring) or not number(beam.beamDamp) then
          return false
        end
      end
    end
    for _, groupIds in ipairs(groups) do
      for _, id in pairs(groupIds) do
        local beam = v.data.beams[id]
        obj:setBeamSpringDamp(id, beam.beamSpring, beam.beamDamp, beam.springExpansion or -1, beam.dampExpansion or -1)
      end
    end
    if w.tirePunctureLoop then obj:stopSFX(w.tirePunctureLoop) end
    w.isPunctured, w.punctureAngle = false, 0
  end
  if state.external then
    local ok,result=pcall(state.external.replaceTire,tire.id)
    if not ok or result==false then return false,'Внешний контроллер не подтвердил смену шины' end
  elseif group and pressure then obj:setGroupPressure(group, pressure) end
  tire.fitted = true
  tire.wear, tire.compound = 0, compounds[compound] and compound or 'Medium'
  if state.wear then friction(tire, compounds[tire.compound].grip) end
  return true
end

local function swap(p, data)
  if not data.tires or p.tiresDone then return end
  if #state.tires ~= 4 then
    warn(p, 'Не удалось определить четыре шины')
    p.tiresDone = true
    return
  end
  local count = 0
  for index, tire in ipairs(state.tires) do
    if data.selected and not data.selected[index] then
      p.changed[index]=true
    elseif not p.changed[index] and (data.changed[index] or data.tireProgress >= 1) then
      local ok,reason=changeTire(tire, data.compound)
      if ok then
        p.changed[index] = true
        p.fitted = p.fitted + 2^(index - 1)
        state.publishIn = 0
      elseif data.repair ~= 'full' or p.repaired then
        warn(p, reason or 'Повреждение колеса требует полного ремонта')
        p.changed[index] = true
      end
    end
    if p.changed[index] then count = count + 1 end
  end
  p.tiresDone = count == 4
end

-- A small plastic dent changes the *rest* length even when the beam has
-- no damage tracker and getBeamDeformation() still returns zero. Compare
-- to the immutable reference length, not to the current node separation.
-- The latter also changes with gravity, moving doors and a running engine.
local tolerance = 0.0005
local function partName(b)
  return string.lower(b.partOrigin or (b.partPath or ''):match('[^/]+$') or '')
end
local function exterior(part)
  return part:find('fender') or part:find('bumper') or part:find('door') or
    part:find('hood') or part:find('bonnet') or part:find('trunk') or part:find('quarterpanel') or
    part:find('tailgate') or part:find('hatch') or part:find('sideskirt')
end

local function discoverPanels()
  local panels = {}
  if not (obj.getBeamRestLength and obj.setBeamLength and obj.beamIsBroken) then return panels end
  for _, b in pairs(v.data.beams or {}) do
    local part = partName(b)
    local wing = part:find('spoiler') or part:find('_wing') or part:find('bigwing') or part:find('rearwing')
    if (wing or exterior(part)) and not (part:find('glass') or part:find('support') or part:find('hinge')
        or part:find('light') and not part:find('lightweight') or part:find('reinforcement') or part:find('radiator')
        or part:find('suspension') or part:find('frame') or part:find('latch') or part:find('strut')) and
        (b.beamType or 0) == 0 and not b.wheelID and not b.precompressionRange and not b.beamPrecompressionRange
        and (b.beamPrecompression or 1) == 1 and b.id1 and b.id2 then
      local rest = obj.getBeamRefLength and obj:getBeamRefLength(b.cid)
      if not number(rest) then
        rest = obj:getOriginalNodePositionRelative(b.id1):distance(obj:getOriginalNodePositionRelative(b.id2))
      end
      if rest > 0.03 then
        panels[#panels + 1] = {cid = b.cid, a = b.id1, b = b.id2, wing = wing ~= nil, rest = rest, part = part}
      end
    end
  end
  return panels
end

local function attached(b)
  local ref = v.data.refNodes and v.data.refNodes[0]
  return not (ref and ref.ref and obj.inSameNodeCluster) or
    (obj:inSameNodeCluster(b.a,ref.ref) and obj:inSameNodeCluster(b.b,ref.ref))
end

local function inspectPanels(p)
  local body, bodyCount, wingCount, wingDamage, wingBroken = 0, 0, 0, false, false
  local parts, count, broken, point, most, seen = {}, 0, 0, nil, 0, {}
  local function locate(id)
    if seen[id] or not obj.getNodePositionRelative then return end
    seen[id] = true
    local rest = obj:getOriginalNodePositionRelative(id)
    local offset = obj:getNodePositionRelative(id):distance(rest)
    if offset > most and offset < 0.6 then
      -- Vehicle Lua uses left/back/up, the crew uses right/forward/up.
      most, point = offset, {-rest.x,-rest.y,rest.z}
    end
  end
  for _, b in ipairs(state.panels) do
    if b.wing then wingCount = wingCount + 1 else bodyCount = bodyCount + 1 end
    if obj:beamIsBroken(b.cid) then
      if b.wing then wingDamage, wingBroken = true, true else broken = broken + 1 end
    else
      local current = obj:getBeamRestLength(b.cid)
      local delta = b.rest - current
      if abs(delta) > tolerance then
        if b.wing then
          wingDamage = true
        elseif not attached(b) then
          broken = broken + 1
        else
          body = body + 1
          if not parts[b.part] then count, parts[b.part] = count + 1, true end
          if p then p.targets[#p.targets + 1] = {beam = b, from = current, amount = delta} end
          locate(b.a)
          locate(b.b)
        end
      end
    end
  end
  state.body, state.canBody = body, bodyCount > 0
  state.dented, state.bodyBroken, state.bodyPoint = count, broken, point
  state.wingSupported, state.wingDamaged, state.wingBroken = wingCount > 0, wingDamage, wingBroken
  state.inspectIn = 0.5
end

local function straighten(p, data, dt)
  if not p.targets then
    p.targets = {}
    inspectPanels(p)
    if #p.targets == 0 then
      p.repaired = true
      p.noDent = state.bodyBroken > 0 and 'Есть разрывы. Нужен полный ремонт' or 'Доступных вмятин нет'
      if not data.tires and data.fuel == 0 then warn(p,p.noDent) end
      return
    end
  end
  -- Limit each increment, including the first frame after a lag spike.
  -- Leave time for the solver to settle and read back the physical result.
  local step = min(0.001, dt * 0.025)
  local progress = min(1, data.repairProgress / 0.9)
  local improved, fixed = 0, data.repairProgress >= 1 and {} or nil
  for _, t in ipairs(p.targets) do
    local b = t.beam
    if not obj:beamIsBroken(b.cid) and attached(b) then
      local current = obj:getBeamRestLength(b.cid)
      local delta = t.from + progress * t.amount - current
      if data.repairProgress < 1 and abs(delta) > 0.00001 then
        obj:setBeamLength(b.cid, current + min(step, max(-step, delta)))
      end
      if fixed and abs(b.rest - current) + 0.0001 < abs(t.amount) then
        improved, fixed[b.part] = improved + 1, true
      end
    end
  end
  p.repaired = data.repairProgress >= 1
  if p.repaired then
    p.panels = 0
    for _ in pairs(fixed) do p.panels = p.panels + 1 end
    if improved == 0 then warn(p,'Рихтовка не помогла. Нужен полный ремонт') end
  end
end

local function holding()
  return electrics and electrics.values and electrics.values.freezeState == true
end

-- Guard the existing pedal signals; don't synthesize throttle, engage cruise
-- control, change gears, or clear a separate controller's speed setting.
-- Vehicle speed, unlike driven-wheel speed, is valid while tyres slip.
local function clearPedals(l)
  local e=electrics and electrics.values
  if not e or not l then return end
  if l.gas~=nil and e.throttleOverride==l.gas then e.throttleOverride=l.prevGas end
  if l.brake~=nil and e.brakeOverride==l.brake then e.brakeOverride=l.prevBrake end
  l.gas,l.brake=nil,nil
end
local function limitTo(kmh)
  local l=state.limiter
  if l and l.kmh==kmh then return end
  clearPedals(l)
  state.limiter=nil
  if number(kmh) and kmh>=5 and kmh<=300 and input and electrics and electrics.values and controller and controller.mainController then
    state.limiter={kmh=kmh,target=kmh/3.6,accel=0}
  end
  if l or state.limiter then state.publishIn=0 end
end
local function limitSpeed(dt)
  local l=state.limiter
  if not l then return end
  clearPedals(l)
  local e=electrics.values
  local v=obj:getVelocity():length()
  local a=l.speed and min(15,max(-15,(v-l.speed)/max(.001,dt))) or 0
  l.accel=l.accel+(a-l.accel)*min(1,dt*12)
  l.speed=v
  if holding() or v<l.target-5 then return end
  local reverse=controller.mainController.isArcadeSwitched
  l.prevGas,l.prevBrake=e.throttleOverride,e.brakeOverride
  local throttle=l.prevGas or input.throttle or 0
  local brake=l.prevBrake or input.brake or 0
  local power,stop=throttle,brake
  if reverse then power,stop=brake,throttle end
  -- Lead the powertrain by its response time and a frame of input latency.
  -- Keep the driver's full braking authority. On descents progressively use
  -- the service brake only above the limit, never the parking brake.
  local lead=max(0,l.accel)*min(.32,.102+dt*1.6+min(.142,max(0,l.accel-2)*.027))
  local cap=max(0,min(1,(l.target-v-lead-.117)*.5))
  local retard=min(.55,max(0,(v-l.target-.035)*.30))
  power=min(power,cap)
  stop=max(stop,retard)
  if reverse then power,stop=stop,power end
  if power~=throttle then l.gas=power; e.throttleOverride=power end
  if stop~=brake then l.brake=stop; e.brakeOverride=stop end
end

-- Optional jack assist. Counter gravity at the chassis cluster instead of
-- moving nodes directly. Unverified wheel layouts keep the visual jack only.
local liftHook=false
local function jack(p,data)
  if not p.lift and data.lift<=0 then return end
  if #state.tires~=4 or not enablePhysicsStepHook or not obj.applyClusterLinearAngularAccel then return end
  if not p.lift then
    local ref=v.data.refNodes and v.data.refNodes[0]
    if not ref or not ref.ref or abs(obj:getGravity()+9.81)>0.6 then return end
    local weight=0
    for _,tire in ipairs(state.tires) do
      local w=wheels.wheels[tire.id]
      if not w or w.isBroken or w.isTireDeflated or (w.downForceRaw or 0)<100 then return end
      weight=weight+w.downForceRaw
    end
    local up=obj:getDirectionVectorUp()
    if up.z<.975 or weight<3000 then return end
    if not liftHook then enablePhysicsStepHook(); liftHook=true end
    local forward=obj:getDirectionVector()
    p.lift={id=ref.ref,base=obj:getPosition(),target=0,current=0,weight=weight,
      up=up,right=forward:cross(up),forward=forward,prevForward=forward,last=up,omega=vec3(0,0,0),
      supported=1,fade=0,side=0}
  end
  p.lift.side=data.liftSide or 0
  p.lift.target=(p.lift.side==0 and .103 or .063)*data.lift
end
function M.onPhysicsStep(dt)
  local p=state and (state.pit or state.lowering)
  local j=p and p.lift
  if not j or p.cancelled then return end
  if state.reset or not p.lowering and not holding() then p.lift=nil; return end
  local pos=obj:getPosition()-j.base
  local vel=obj:getClusterVelocityWithoutWheels(j.id)
  local up=obj:getDirectionVectorUp()
  if pos.z>.19 or pos.z<-.10 or pos.x*pos.x+pos.y*pos.y>.04 or vel:length()>.7 or up:dot(j.up)<.986 then
    p.lift=nil
    p.liftCancelled=true
    return
  end
  if dt<=0 then return end
  j.current=j.current+min(.245*dt,max(-.245*dt,j.target-j.current))
  j.fade=min(1,max(0,j.fade+((j.target>0 or j.current>.012) and 8 or -3.2)*dt))
  if j.fade<=0 then p.lift=nil; return end
  -- The tyres carry the initial load. Applying a full g while all four
  -- contact patches still push back causes an impulse and a second bounce.
  local load=0
  for _,t in ipairs(state.tires) do
    local wheel=wheels.wheels[t.id]
    if not wheel or wheel.isBroken then p.lift=nil; p.liftCancelled=true; return end
    load=load+max(0,wheel.downForceRaw or 0)
  end
  j.supported=j.supported+(min(1.25,load/j.weight)-j.supported)*min(1,dt*68)
  local az=-obj:getGravity()*(1-j.supported)+300*(j.current-pos.z)-32*vel.z
  az=max(0,min(13,az))*j.fade
  -- Stabilise the original attitude. On the side jack, roll the body about
  -- the opposite pair of tyres instead of lifting both sides together.
  local desired=j.up-j.right*(j.side*j.current*1.15)
  -- The up vector alone cannot see yaw. Track the forward axis separately
  -- or the chassis can slowly spin while the tyres are off the road.
  local forward=obj:getDirectionVector()
  local yaw=forward:cross(j.forward):dot(j.up)
  local dv=(j.last:cross(up)+up*j.prevForward:cross(forward):dot(up))*(1/dt)
  j.omega=j.omega+(dv-j.omega)*min(1,dt*46)
  j.last,j.prevForward=up,forward
  local torque=up:cross(desired)*170+up*(yaw*145)-j.omega*23
  torque=torque*(j.fade*min(1,5/max(1e-5,torque:length())))
  local xy=p.lowering and 0 or 1
  obj:applyClusterLinearAngularAccel(j.id,vec3(xy*(-12*vel.x-25*pos.x),xy*(-12*vel.y-25*pos.y),az),torque)
end

local function release()
  if state and state.pit and state.pit.ownsHold then
    controller.setFreeze(0)
    state.pit.ownsHold = false
  end
end

local function report(p, failed)
  local ok = not failed and #p.errors == 0
  local text = p.errors[1] or 'Обслуживание завершено'
  if ok then
    if p.fullDone then text = 'Полный ремонт выполнен'
    elseif p.noDent then text = p.noDent
    elseif p.panels then
      text = 'Выправлено панелей — '..p.panels
      if state.bodyBroken > 0 or state.body > 0 then text = text..'. Остались повреждения' end
    end
    if p.added > 0 then text = text..string.format('. Залито %.1f л', p.added) end
  end
  state.report = {pitId = p.id, ok = ok, message = text, fitted = p.fitted}
  state.publishIn = 0
end

local function abort(p, reason)
  warn(p, reason)
  p.cancelled = true
  release()
  report(p, true)
end

local function sendStatus(status)
  obj:queueGameEngineLua(string.format(
    'if extensions.gridcrew_main then extensions.gridcrew_main.receiveVehicle(%d,%d,%s) end',
    obj:getId(), state.token, serialize(status)))
end

-- A reset is irreversible. Refuse it before starting if we cannot put the
-- old fuel in the same stores or restore a third-party tyre controller.
local function canRestore(list,unsupported)
  if unsupported then return false end
  local api = state.external
  if api and (type(api.setWheelDamage)~='function' or type(api.setWheelThermals)~='function') then return false end
  local seen={}
  for _,tank in ipairs(list) do
    if not tank.name or seen[tank.name] or tank.remainingVolume<0 or tank.remainingVolume>tank.capacity+.01 then
      return false
    end
    seen[tank.name]=true
  end
  return true
end

local function publish()
  local list, fuel, capacity, leak, unsupported = tanks()
  local p = state.pit
  local status = {
    limiter = state.limiter and state.limiter.kmh,
    ready = true, held = p ~= nil and not p.cancelled and holding() or false, report = state.report,
    fuel = fuel, capacity = capacity, leaking = leak, canFuel = capacity > 0 and not leak and not unsupported,
    tireCount = #state.tires, externalTires=state.external~=nil, wear = 0, compound = 'Medium', damagedTires = 0, tires = {},
    work = p and p.fitted > 0 and {pitId=p.id,fitted=p.fitted} or nil,
    canTires = #state.tires == 4, body = state.body, canBody = state.canBody,
    dented = state.dented, bodyBroken = state.bodyBroken, bodyPoint = state.bodyPoint,
    wingSupported = state.wingSupported, wingDamaged = state.wingDamaged, wingBroken = state.wingBroken,
    canFullRepair = canRestore(list,unsupported), warnings = {}
  }
  for index, tire in ipairs(state.tires) do
    local w = wheels.wheels[tire.id]
    if state.external then externalReading(state.external,tire) end
    local damage = not w or w.isBroken or w.isTireDeflated or w.isPunctured or false
    if tire.fitted then status.mounted = true end
    if damage then status.damagedTires = status.damagedTires + 1 end
    if not w or w.isBroken or w.isTireDeflated then status.canTires = false end
    status.tires[index] = {wear = tire.wear, compound = tire.compound, damaged = damage, fitted=tire.fitted, celsius=tire.celsius}
    status.wear = max(status.wear, tire.wear)
    if index==1 then status.compound=tire.compound
    elseif status.compound~=tire.compound then status.compound='Разные' end
  end
  local warnings = status.warnings
  if leak then warnings[#warnings + 1] = 'Обнаружена течь бака' end
  if unsupported then warnings[#warnings + 1] = 'Нестандартный бак' end
  if not status.canTires then
    warnings[#warnings + 1] = status.tireCount == 0 and 'Шины не распознаны' or 'Колесо требует полного ремонта'
  end
  if p then
    for _, text in ipairs(p.errors) do warnings[#warnings + 1] = text end
    if p.resetPending and not p.cancelled then status.requestReset = p.id end
  end
  sendStatus(status)
  state.publishIn = p and 0.15 or 0.5
end

local function requestFullRepair(p, data)
  local list, _, _, _, unsupported = tanks()
  if not data.allowReset or not canRestore(list,unsupported) then
    warn(p, data.allowReset and 'Не удаётся сохранить топливо или состояние шин' or 'Полный ремонт запрещён')
    p.repaired = true
    return
  end
  if state.external then
    local api=state.external
    p.kept={}
    for i,tire in ipairs(state.tires) do
      local ok,damage=pcall(api.getWheelDamage,tire.id)
      local valid,heat=pcall(api.getWheelThermals,tire.id)
      if not (ok and valid and type(damage)=='table' and type(heat)=='table') then
        warn(p,'Полный ремонт отменён. Невозможно сохранить данные внешних шин')
        p.repaired=true
        return
      end
      local copy,temps={},{}
      for k,n in pairs(damage) do copy[k]=n end
      for k,n in pairs(heat) do temps[k]=n end
      p.kept[i]={id=tire.id,damage=copy,heat=temps}
    end
  end
  inspectPanels()
  p.damageBefore = state.body + state.bodyBroken
  p.restore = {}
  for _, tank in ipairs(list) do p.restore[tank.name] = tank.remainingVolume end
  p.resetPending, p.resetWait, state.publishIn = true, 0, 0
end

-- BeamNG invokes onReset *before* resetting the controller, wheels and tanks.
-- Reapply the captured state only on the following simulation frame.
function M.onReset()
  if state then limitTo(nil); state.reset = true end
end

local function afterReset()
  local p = state.pit
  state.reset, state.publishIn, state.inspectIn = false, 0, 0
  for _, tire in ipairs(state.tires) do tire.factor = nil end
  if not p then return end
  if not p.resetPending then
    abort(p, 'Обслуживание прервано сбросом машины')
    return
  end
  local list,_,_,_,unsupported = tanks()
  if not canRestore(list,unsupported) then warn(p,'Изменился состав баков') end
  p.checkFuel = 0
  for _, tank in ipairs(list) do
    local amount = p.restore[tank.name]
    if amount then
      tank:setRemainingVolume(amount)
      p.checkFuel = p.checkFuel + amount
    else
      warn(p, 'Изменился состав баков')
    end
  end
  if p.kept then
    for _,saved in ipairs(p.kept) do
      local ok,result=pcall(state.external.setWheelDamage,saved.id,saved.damage)
      local valid,heat=pcall(state.external.setWheelThermals,saved.id,saved.heat)
      if not ok or not valid or result==false or heat==false then warn(p,'Контроллер не восстановил состояние шины') end
    end
  end
  p.resetPending, p.repaired, p.fullDone = false, true, true
  if not p.cancelled then
    controller.setFreeze(1)
    p.wait = 0
  end
end

local function runService(dt)
  local p, data = state.pit, state.data
  if not p or p.cancelled then return end
  if p.resetPending then
    p.resetWait = p.resetWait + dt
    if p.resetWait > 2 then abort(p, 'Игра не подтвердила полный ремонт') end
    return
  end
  local velocity=obj:getVelocity()
  if obj:getPosition():distance(p.position) > 0.85 or velocity.x^2+velocity.y^2 > 0.75^2 or abs(velocity.z)>1.5 then
    abort(p, 'Машина покинула позицию обслуживания')
    return
  end
  if not holding() then
    p.wait = p.wait + dt
    if p.wait > 0.6 then abort(p, 'Не удалось удержать машину') end
    return
  end
  p.wait = 0
  if not p.liftCancelled and data.lift then jack(p,data) end
  if state.report then return end
  if p.checkFuel then
    local list, amount = tanks()
    if abs(amount - p.checkFuel) > 0.05 then warn(p, 'Игра не подтвердила уровень топлива') end
    if p.fullDone then
      for _,tank in ipairs(list) do
        local expected=p.restore[tank.name]
        if not expected or abs(tank.remainingVolume-expected)>.05 then warn(p,'Проверьте топливо в баках') end
        if tank.name then p.restore[tank.name]=nil end
      end
      if next(p.restore) then warn(p,'Изменился состав баков') end
    end
    p.checkFuel = nil
  end
  refuel(p, data)
  swap(p, data)
  if not p.repaired and data.repairProgress > 0 then
    if data.repair == 'full' then
      if data.repairProgress >= 1 and not p.checkFuel then requestFullRepair(p, data) end
    elseif data.repair == 'body' then
      straighten(p, data, dt)
    end
  end
  if p.tiresDone and p.fuelDone and not p.checkFuel and p.repaired then
    inspectPanels()
    if p.fullDone and p.damageBefore>0 and state.body+state.bodyBroken>=p.damageBefore then
      warn(p,'Игра не подтвердила восстановление кузова')
    end
    report(p)
  end
end

function M.detach(token)
  if not state or (token and state.token ~= token) then return end
  if state.reset and state.pit and state.pit.resetPending then afterReset() end
  release()
  limitTo(nil)
  for _, tire in ipairs(state.tires) do friction(tire, 1) end
  state = nil
end

function M.onExtensionUnloaded()
  M.detach()
end

local function control(msg)
  if not state or msg.token ~= state.token then
    M.detach()
    state = {token = msg.token, tires = discoverTires(), panels = discoverPanels(), publishIn = 0, inspectIn = 0}
    state.external=tireController(state.tires)
  end
  if state.reset then
    afterReset()
    state.waitForFuel = true
  end
  state.timeout = 2
  limitTo(msg.racing and msg.pitLimit or nil)
  if state.wear and not msg.wear then
    for _, tire in ipairs(state.tires) do friction(tire, 1) end
  end
  if state.racing and not msg.racing then
    for _, tire in ipairs(state.tires) do tire.wear = 0 end
    state.report = nil
  end
  -- A reconnect can recreate the vehicle Lua VM. Restore compounds from
  -- the confirmed race state without refilling pressure or repairing damage.
  if msg.fit then
    for i, tire in ipairs(state.tires) do
      if not tire.fitted and compounds[msg.fit[i]] then
        tire.fitted, tire.compound = true, msg.fit[i]
      end
    end
  end
  state.racing, state.wear = msg.racing, msg.wear
  local data = msg.pit
  if state.pit and (not data or state.pit.id ~= data.id) then
    -- On a voluntary abort, release the brakes immediately. Unload the
    -- jack smoothly, without pulling a departing car back to the stall.
    local j=state.pit.lift
    if not data and j and not state.pit.cancelled and holding() then
      j.target=0
      state.lowering={lift=j,lowering=true}
    end
    release()
    state.pit, state.publishIn = nil, 0
  end
  state.data = data
  if not data or state.pit then return end
  state.lowering=nil
  state.report, state.publishIn, state.inspectIn = nil, 0, 0
  local p = {id = data.id, wait = 0, position = obj:getPosition(), added = 0, fitted = 0, errors = {}, seen = {}, changed = {},
    fuelDone = data.fuel == 0, tiresDone = not data.tires, repaired = data.repair == 'none'}
  state.pit = p
  if not controller or not controller.setFreeze or obj:getVelocity():length() > 0.75 then
    abort(p, 'Для обслуживания остановите машину')
  elseif not holding() then
    p.ownsHold = true
    controller.setFreeze(1)
  end
end

local function update(dt)
  state.timeout = state.timeout - dt
  if state.timeout <= 0 then M.detach() return end
  if state.reset then afterReset() return end
  if state.waitForFuel then state.waitForFuel = nil return end
  limitSpeed(dt)
  state.inspectIn = state.inspectIn - dt
  state.publishIn = state.publishIn - dt
  if state.inspectIn <= 0 then inspectPanels() end
  if state.wear and not state.external then updateWear(dt) end
  runService(dt)
  if state.publishIn <= 0 then publish() end
end

-- A custom vehicle controller or energy store can implement only part of
-- BeamNG's interface. Never leave the brake applied or retry a partial job
-- after an error; a new vehicle or a fresh GE session re-probes the adapter.
local function unsupported(token, pit, err)
  local message = 'Машина не поддерживает обслуживание'
  if err and log then log('E', 'gridcrewService', tostring(err)) end
  if state then
    pcall(release)
    pcall(limitTo,nil)
    for _, tire in ipairs(state.tires) do pcall(friction, tire, 1) end
  end
  state = {token = token, tires = {}, failed = true}
  sendStatus({ready = false, held = false, warnings = {message},
    report = pit and {pitId = pit.id, ok = false, message = message} or nil})
end

function M.control(msg)
  if state and state.failed and state.token == msg.token then
    if msg.pit and msg.pit.id ~= state.lastPit then
      unsupported(msg.token, msg.pit)
      state.lastPit = msg.pit.id
    end
    return
  end
  local ok, err = pcall(control, msg)
  if not ok then unsupported(msg.token, msg.pit, err) end
end

function M.updateGFX(dt)
  if not state or state.failed or dt <= 0 then return end
  local ok, err = pcall(update, dt)
  if not ok and state then unsupported(state.token, state.data, err) end
end

return M
