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

local function despawn()
  local car=sc and sc.gameID and getObjectByID(sc.gameID)
  if car and car:getJBeamFilename()=='etkc' and not (MPVehicleGE and MPVehicleGE.isOwn and sc.mp and not MPVehicleGE.isOwn(sc.gameID)) then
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
  local car=sc and sc.gameID and getObjectByID(sc.gameID)
  if car then
    local p=car:getPosition()
    return {pos={p.x,p.y,p.z},speed=car:getVelocity():length()}
  end
end

local function dispatch(track,leader,mp,now)
  local points=track.safety
  local first=1
  if leader then
    local p=leader:getPosition()
    local closest=math.huge
    for i,pt in ipairs(points) do
      local dist=v(pt):distance(p)
      if dist<closest then first=i; closest=dist end
    end
    -- Choose a clear stretch ahead. Skip stationary cars at the scene of an incident.
    local distance=0
    for _=1,#points do
      local nextId=first%#points+1
      distance=distance+v(points[nextId]):distance(v(points[first]))
      first=nextId
      if distance>=100 then break end
    end
  end
  local path={}
  for i=0,#points do
    local p=points[(first+i-1)%#points+1]
    path[#path+1]={x=p[1],y=p[2],z=p[3],r=math.max(2,track.width*0.35)}
  end
  local pos=v(points[first])
  local rot=quatFromDir(v(points[first%#points+1])-pos,up)
  local car=core_vehicles.spawnNewVehicle('etkc',{config='kc6x_340_police_highway_A',
    pos=pos+up*0.45,rot=rot,autoEnterVehicle=false,vehicleName='gridcrewSafety',cling=true})
  if not car then return nil end
  return {gameID=car:getID(),path=path,mp=mp,started=now}
end
function M.safety(track,leader,s,now,mp,notify)
  if not track or s.flag~='SC' or (mp and not s.host) then
    if sc then despawn() end
    return
  end
  if not sc then
    if not s.scPending then return end
    if #track.safety>1 then
      local ok,out=pcall(dispatch,track,leader,mp,now)
      if ok then sc=out end
    end
    if not sc then sc={failed=true}; notify({failed=true}); return end
  end
  if sc.failed or sc.sent then return end
  local car=getObjectByID(sc.gameID)
  if not car or now-sc.started>10 then sc.failed=true; notify({failed=true}); return end
  if car:isReady() and (not mp or MPVehicleGE.isOwn(sc.gameID)) then
    local id='safety'
    if mp then id=MPVehicleGE.getServerVehicleID(sc.gameID) end
    if mp and not tostring(id):find('^%d+%-%d+$') then return end
    car:queueLuaCommand("electrics.set_lightbar_signal(1); ai.driveUsingPath("..serialize({
      script=sc.path,routeSpeed=19.4,routeSpeedMode='limit',avoidCars='on',aggression=0.48,noOfLaps=1000
    })..")")
    sc.sent=true
    notify({id=id})
  end
end
return M
