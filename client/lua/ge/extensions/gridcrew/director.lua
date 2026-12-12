-- Local stage direction. A safety car is a separate owned vehicle, never a clone of a pilot.
local M={}
local sc, cinematic, startId
local up=vec3(0,0,1)
local function v(p) return vec3(p[1],p[2],p[3]) end

function M.grid(car,driver,s,track,now)
  if not (driver and car and track and s.phase=='race' and s.startAt and now<s.startAt-2.6
      and s.raceId~=startId and track.grid[driver.grid]) then return end
  startId=s.raceId
  local g=track.grid[driver.grid]
  local start=require('/lua/ge/extensions/gameplay/race/path')('GridCrew').startPositions:create('Grid')
  start:set(v(g.pos),quatFromDir(v(g.dir),up))
  start:moveResetVehicleTo(car:getID(),false,true)
end

function M.camera(car,driver,now,enabled,panel)
  local pit=driver and driver.pit
  if enabled and car and pit and not pit.preview and now>=pit.start and now<pit.finish then
    if not cinematic then
      if commands.isFreeCamera(0) then return end
      commands.setFreeCamera()
    end
    if not cinematic or cinematic.id~=pit.id then
      local f=car:getDirectionVector()
      cinematic={id=pit.id,center=car:getPosition()+up*.52,forward=vec3(f.x,f.y,0):normalized()}
    end
    -- The camera is on a dolly beside the stall. A chassis movement
    -- must be visible against the crew and must not shake the horizon.
    local f=cinematic.forward
    local t=now-pit.start
    local side=f:cross(up)
    local center=cinematic.center
    local span=math.min(1,t/math.max(1,pit.finish-pit.start))
    local pan=span*span*(3-2*span)
    local a=.31+pan*5.87
    if pit.fuelStart and not pit.tireStart then a=2.72+pan*1.35 end
    if pit.wheels and #pit.wheels>0 then
      local left,right=false,false
      for _,w in ipairs(pit.wheels) do
        if w.index%2==1 then left=true else right=true end
      end
      if left~=right then
        a=(left and math.pi or 0)+.72-1.44*pan
      elseif pit.side==nil and #pit.wheels==4 and pit.wheels[1].index==2 then
        -- Follow the two sides over the nose or around the back of the car.
        local change=pit.wheels[3].start-pit.start
        local x=math.max(0,math.min(1,(t-change)*.24+.5))
        local bend=x*x*(3-2*x)
        a=pit.wheels[2].start==pit.wheels[1].start and .34+2.42*bend or .48-3.74*bend
        a=a-.55*math.sin(2*math.pi*pan)
      end
    end
    -- Move around the car to the panel, then dolly toward the strike.
    -- Keep the orbit on the outside even when the dent is on the far side.
    local detail=0
    if panel and pit.repairStart and now>=pit.repairStart then
      local axis=-panel.inward
      local normal=(math.atan2 or math.atan)(axis:dot(f),axis:dot(side))
      local heading=normal-.56
      if not cinematic.panelOffset then
        cinematic.panelOffset=2*math.pi*math.floor((a-heading+math.pi)/(2*math.pi))
      end
      local s=math.min(1,(now-pit.repairStart)/1.44)
      detail=s*s*(3-2*s)
      a=a+(heading+cinematic.panelOffset-a)*detail
    end
    local look=center+f*(.81*math.sin(a))+side*(.56*math.cos(a))
    local height=1.56+.38*math.cos(2*a)+.46*math.sin(3.14*pan)
    local pos=center+side*(4.97*math.cos(a))+f*(5.84*math.sin(a))+up*height
    if detail>0 then
      local into=panel.inward
      local focus=panel.point-into*.185+up*.125
      local eye=focus-into*1.35-into:cross(up)*1.47+up*.68
      local travel=detail*detail*detail
      pos=pos+(eye-pos)*travel
      look=look+(focus-look)*detail
    end
    local delta=pos-look
    local hit=castRayStatic(look,delta:normalized(),delta:length())
    if hit and hit>1.5 and hit<delta:length() then pos=look+delta:normalized()*(hit-0.18) end
    local q=quatFromDir(look-pos,up)
    core_camera.setPosRot(0,pos.x,pos.y,pos.z,q.x,q.y,q.z,q.w)
  elseif cinematic then
    commands.setGameCamera()
    cinematic=nil
  end
end

-- Physical pace car. One non-entered vehicle on the organiser's PC,
-- kept through sessions. A vehicle ID alone is not proof of ownership.
local geometry=require((... or ''):sub(1,1)=='/' and '/lua/ge/extensions/gridcrew/circuit' or 'shared.circuit')
local min,max,sqrt=math.min,math.max,math.sqrt
local function owned()
  if not sc or not sc.gameID then return end
  local car=getObjectByID(sc.gameID)
  if car and car:getDynDataFieldbyName('gridcrewPace',0)==sc.token and
      car:getJBeamFilename()=='etkc' then return car end
end

local function despawn()
  local car=owned()
  if car and (not sc.mp or not MPVehicleGE or MPVehicleGE.isOwn(sc.gameID)) then
    car:delete()
  end
  sc=nil
end
function M.clear()
  M.camera()
  despawn()
  startId=nil
end
function M.sample()
  local car=owned()
  if car then
    local p=car:getPosition()
    return {pos={p.x,p.y,p.z},speed=car:getVelocity():length()}
  end
end
function M.vehicle() return owned() end

local function spawnPace(track,s,now,mp)
  local route=geometry.pace(track)
  if not route then return end
  local bay=route.bay
  local paint=createVehiclePaint({x=1,y=.43,z=.035,w=1},{.13,.28,.8,.15})
  local car=core_vehicles.spawnNewVehicle('etkc',{config='vehicles/etkc/kc6x_360_A.pc',paint=paint,
    pos=v(bay.pos)+up*.35,rot=quatFromDir(v(bay.dir),up),licenseText='SAFETY',
    autoEnterVehicle=false,vehicleName='gridcrewSafety',removeTraffic=false,cling=true})
  if not car then return end
  local token=s.trackVersion..'-'..car:getID()..'-'..tostring(now)
  car.playerUsable=false
  car:setDynDataFieldbyName('gridcrewPace',0,token)
  return {gameID=car:getID(),route=route,token=token,mp=mp,started=now,
    version=s.trackVersion,mode='park',next=now}
end

local function target(car,pos,speed)
  car:queueLuaCommand(string.format('ai.setSlotTrafficTarget(%.5f,%.5f,%.5f,%.3f)',pos[1],pos[2],pos[3],speed))
end

-- Limit approach speed in curves, with braking distance before each one.
local function safeSpeed(r,s,limit)
  for delta=0,120,8 do
    if delta*8>limit*limit then break end
    local a,b,c=geometry.at(r,s+delta-8),geometry.at(r,s+delta),geometry.at(r,s+delta+8)
    local area=math.abs((b[1]-a[1])*(c[2]-a[2])-(b[2]-a[2])*(c[1]-a[1]))
    if area>.01 then
      local radius=geometry.dist(a,b)*geometry.dist(b,c)*geometry.dist(a,c)/(2*area)
      limit=min(limit,sqrt(max(25,radius*5.2)+delta*8))
    end
  end
  return limit
end

local function traffic(s,resolve,pos,dir,limit)
  if not resolve then return limit end
  for _,d in ipairs(s.drivers) do
    local other=resolve(d.id)
    if other and other:getID()~=sc.gameID then
      local p=other:getPosition()
      local dx,dy=p.x-pos[1],p.y-pos[2]
      local ahead=dx*dir.x+dy*dir.y
      if ahead>0 and ahead<85 and math.abs(p.z-pos[3])<3 and math.abs(dx*dir.y-dy*dir.x)<2.45 then
        local speed=other:getVelocity():length()
        if ahead<6 then limit=0 else limit=min(limit,sqrt(speed*speed+8*max(0,ahead-9))) end
      end
    end
  end
  return limit
end

local function steer(car,track,s,now,send,resolve)
  local c,route=s.control,sc.route
  local sample=M.sample()
  local p,speed=sample.pos,sample.speed
  local returning=c.mode=='inLap' or c.mode=='pit'
  local deployed=s.flag=='SC' and s.sc==sc.id and c.mode~='ready'
  if sc.mode=='park' and deployed and c.mode=='deploy' then
    sc.mode,sc.hint,sc.departed='out',nil,now
    sc.pit,sc.tracked=nil,nil
  end
  if sc.mode=='park' then
    target(car,geometry.offset(route.bay,10),0)
    -- A red flag may have overtaken the deployment packet. No need to
    -- drive a whole lap if this car was still at the bay.
    if c.mode=='pit' or c.mode=='inLap' and s.flag~='SC' then send('home') end
    return
  end
  local limit=(s.config.scSpeed or 80)/3.6
  local pitLimit=min(track.limit/3.6*.92,19)
  local r=sc.mode=='out' and route.out or sc.mode=='in' and route.into or route.loop
  local pos,index,lateral=geometry.project(r,p,sc.hint)
  sc.hint=index
  if sc.mode=='out' and pos>=r.len-max(4,speed*.3) then
    sc.mode,r,sc.hint='loop',route.loop,nil
    pos=geometry.project(r,p)
  end
  if sc.mode=='loop' and not returning and c.mode=='deploy' then send('track') end
  if sc.mode=='loop' and returning then
    local remaining=(route.approach-pos)%r.len
    if remaining<max(10,speed*.55) or remaining>r.len-4 then
      r,sc.mode,sc.hint=route.into,'in',nil
      pos=geometry.project(r,p)
    else
      limit=min(limit*1.35,sqrt(pitLimit*pitLimit+7*max(0,remaining+route.entry-9)))
    end
  end
  if sc.mode=='out' then
    if pos<route.exit then limit=min(limit,pitLimit) end
    if returning then limit=max(10,limit) end
  elseif sc.mode=='loop' and c.mode=='collect' then
    limit=limit*.85
  elseif sc.mode=='in' then
    local gap=route.stop-pos
    local line=route.entry-pos
    limit=min(limit*1.28,sqrt(pitLimit*pitLimit+7*max(0,line-9)),sqrt(4.2*max(0,gap-.65)))
    if line<=0 and c.mode=='inLap' then send('pit') end
    if gap<=1.1 then
      limit=0
      if speed<.4 and lateral<4 then
        sc.mode,sc.hint='park',nil
        if c.mode=='pit' then send('home') end
      end
    end
  end
  local aim=pos+min(25,max(6,4+speed*.54))
  local point,dir=geometry.at(r,aim)
  local cap=traffic(s,resolve,p,dir,safeSpeed(r,pos,limit))
  target(car,point,cap)
end

function M.safety(track,leader,s,now,mp,notify,resolve)
  local c=s.control
  if sc and (not track or sc.mp~=mp or (mp and not s.host)) then despawn() end
  if sc and sc.version~=s.trackVersion then
    local replacement=geometry.pace(track)
    if sc.mode=='park' and owned() and replacement
        and geometry.dist(sc.route.bay.pos,replacement.bay.pos)<.5
        and geometry.dist(sc.route.bay.dir,replacement.bay.dir)<.05 then
      sc.route,sc.version,sc.last,sc.started=replacement,s.trackVersion,nil,now
    else despawn() end
  end
  if not track or not c or (mp and not s.host) or c.mode=='unavailable' then return end
  if c.mode=='fault' then if sc then despawn() end return end
  if not sc then
    -- Wait for the player car to exist; BeamMP otherwise treats the SC as
    -- the primary vehicle and the first spawn steals the driver's camera.
    local primary=be:getPlayerVehicle(0)
    if not primary or mp and not MPVehicleGE.isOwn(primary:getID()) then return end
    if mp and not tostring(MPVehicleGE.getServerVehicleID(primary:getID())):find('^%d+%-%d+$') then return end
    local ok,out=pcall(spawnPace,track,s,now,mp)
    if ok then sc=out end
    if not sc then
      sc={failed=true,version=s.trackVersion,mp=mp}
      notify({failed=true,cycle=c.cycle,trackVersion=s.trackVersion})
      return
    end
  end
  if sc.failed or now<(sc.next or 0) then return end
  sc.next=now+.045
  local car=owned()
  local function send(step)
    if sc.last==step and sc.cycle==c.cycle and now<sc.sent+.8 then return end
    sc.last,sc.sent,sc.cycle=step,now,c.cycle
    notify({id=sc.id,step=step,cycle=c.cycle,trackVersion=s.trackVersion,failed=step=='failed' or nil})
  end
  if not car or not car:isReady() or (mp and not MPVehicleGE.isOwn(sc.gameID)) then
    if sc.id or now-sc.started>12 then sc.failed=true send('failed') end
    return
  end
  if car.playerUsable~=false then car.playerUsable=false end
  if not sc.id then
    local id='safety'
    if mp then
      id=MPVehicleGE.getServerVehicleID(sc.gameID)
      if not tostring(id):find('^%d+%-%d+$') then
        if now-sc.started>12 then sc.failed=true send('failed') end
        return
      end
    end
    sc.id=id
  end
  if s.sc~=sc.id then send('ready') end
  if s.standby then
    target(car,geometry.offset(sc.route.bay,10),0)
    return
  end
  local ok,err=pcall(steer,car,track,s,now,send,resolve)
  if not ok then
    log('E','GridCrew','Safety car: '..tostring(err))
    sc.failed=true
    send('failed')
  end
end
return M
