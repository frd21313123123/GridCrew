-- Isolated two-VM game test, localhost restricted. Not included in the mod.
local M={}
local t,phase,stamp,nextPoll,seq,loginAt,subscribe,view,nap,carAt=0,'start',0,0,0,0,nil,nil,0,0
local function info(msg) log('I','gcLive',msg) end
local function step(what) phase,stamp=what,t; info(what) end
local function car() return be and be:getPlayerVehicle(0) end
local function which()
 local c=car()
 if c and MPVehicleGE and MPVehicleGE.isOwn(c:getID()) then return MPVehicleGE.getServerVehicleID(c:getID()) end
end
local seen,meter,armed='',{},nil
local function receive(data)
 local s=type(data)=='table' and data or jsonDecode(data)
 if not s then return end
 if not view then info('HANDSHAKE v'..tostring(s.version)..' pid='..tostring(s.pid)) end
 view=s
 local msg=table.concat({s.phase or '?',s.flag or '?',s.admin and 'admin' or 'driver',s.config and s.config.series or '?',tostring(s.trackVersion),tostring(#(s.drivers or {}))},' ')
 for _,d in ipairs(s.drivers or {}) do
   local tag=s.phase..' '..table.concat({d.id,d.grid,d.position,d.sector,d.nextGate or -1,d.lap,d.penalty,d.status,tostring(d.best),tostring(d.time),d.points or 0},'/')
   if meter[d.id]~=tag then
     info('SCORE '..string.format('%.3f',s.now)..' '..tag..' '..jsonEncode(d.lastSectors or d.sectors or {}))
     meter[d.id]=tag
   end
   msg=msg..' '..table.concat({d.id,d.team,d.status,d.lap,d.stops,d.penalty,d.waiting and 'queue' or d.inPit and 'in' or 'out',d.pit and (d.pit.id..(d.pit.preview and 'p' or 'w')) or '-',table.concat(d.fit or {},'_')},'/')
 end
 if msg~=seen or s.error then info('STATE '..string.format('%.3f',s.now)..' '..msg..' '..tostring(s.error or '')); seen=msg end
 if s.echo and not M.measured then M.measured=true;info('CLOCK '..tostring(s.echo)) end
 if s.track then info('TRACK '..s.track.level..' '..#s.track.boxes..' '..#s.track.gates) end
end
local function app()
  local ui=ui_appLayouts
  local layout=ui.getCurrentLayout() or {}
  local apps=deepcopy(layout.apps or {})
  local exists=false
  for _,item in ipairs(apps) do if item.appName=='gridCrew' then exists=true end end
  info('CURRENT layout='..tostring(layout.type)..' count='..#apps..' active='..tostring(exists))
  if not exists then
    table.insert(apps,{appName='gridCrew',placement={left='16px',top='37px',width='422px',height='588px',position='absolute'}})
    local filename=ui.createLayout({title='GridCrew',type=layout.type or 'freeroam',apps=apps})
    if filename then ui.setUsedLayout(filename) end
    info('NEW layout='..tostring(filename))
  end
end
local function status()
 local id=which()
 local gc=extensions.gridcrew_main
 local n,count=0,0
 local data={}
 if getAllVehicles then
  for _,car in ipairs(getAllVehicles()) do
   n=n+1
   local idx=MPVehicleGE and MPVehicleGE.getServerVehicleID(car:getID())
   if idx then
    count=count+1
    data[#data+1]=tostring(idx)..' '..car:getJBeamFilename()..' '..tostring(car:getPosition())
   end
  end
 end
 local ready=gc and 'loaded' or 'inactive'
 local v
 if gc and id then
   local phy=require('/lua/ge/extensions/gridcrew/physics')
   v=phy.status(car():getID())
 end
 info('STATUS '..phase..' '..tostring(getCurrentLevelIdentifier())..' GC '..ready..' '..tostring(id)..' '..count..'/'..n..' '..table.concat(data,'; ')..(v and ' '..jsonEncode({ready=v.ready,held=v.held,limit=v.limiter,wear=v.wear,fuel=v.fuel,ext=v.externalTires,compound=v.compound,mounted=v.mounted,reason=v.warnings,report=v.report}) or ''))
end
-- In this disposable profile only. Do not start BeamNG path AI after
-- the green lights, since that helper physically moves the car to point 1.
local robot
local function limit01(x) return math.max(0,math.min(1,x)) end
local function resetDrive(car)
  robot,armed=nil,nil
  car:queueLuaCommand("ai.setMode('disabled');input.event('steering',0,FILTER_DIRECT);input.event('throttle',0,FILTER_DIRECT);input.event('brake',0,FILTER_DIRECT);input.event('parkingbrake',1,FILTER_DIRECT)")
end
local function steerRobot(dt)
  local r=robot
  if not r or not view or not which() or not car():isReady() then return end
  local ego=car()
  if view.phase~=r.phase and (r.phase~='race' or view.phase~='finished') then return resetDrive(ego) end
  local path=r.path
  if not path then
    path={}
    local raw=jsonReadFile('/gridcrew/daytona.json').route
    for i,pt in ipairs(raw) do
      local dir=vec3(raw[i%#raw+1])-vec3(raw[(i-2)%#raw+1])
      local side=dir:normalized():cross(vec3(0,0,1))
      path[i]=vec3(pt)+side*r.offset
    end
    r.path,r.steer,r.last,r.since=path,0,0,t
    ego:queueLuaCommand("ai.setMode('disabled'); controller.mainController.setGearboxMode('arcade')")
    info('PEDALS '..which()..' at '..tostring(view.now)..' speed '..r.speed)
  end
  local pos=vec3(ego:getPosition())
  local speed=ego:getVelocity():length()
  local fw=vec3(ego:getDirectionVector())
  local right=fw:cross(vec3(ego:getDirectionVectorUp())):normalized()
  local best,index,proj=math.huge
  for i,q in ipairs(path) do
    local v=path[i%#path+1]-q
    local u=limit01((pos-q):dot(v)/v:squaredLength())
    local sample=q+v*u
    local d=(pos-sample):squaredLength()
    if d<best then best,index,proj=d,i,sample end
  end
  local goal=proj
  local length=7+speed*.389
  for i=0,5 do
    local q=path[(index+i)%#path+1]
    local v=q-goal
    if length<=v:length() then goal=goal+v:normalized()*length;break end
    length=length-v:length()
    goal=q
  end
  local dir=(goal-pos):normalized()
  local steer=math.asin(math.max(-1,math.min(1,right:dot(dir))))*(r.gain or 1.03)
  steer=math.max(-.49,math.min(.49,steer))
  r.steer=r.steer+(steer-r.steer)*(1-math.exp(-dt*13))
  local temp=r.speed
  if view.phase=='finished' or view.flag=='red' then temp=0 end
  local error=temp-speed
  local gas=math.min(.34+speed*.012,.63,limit01(.09+error*.21))
  local brake=limit01(-.2*error-.17)
  if temp==0 and speed<1 or best>9.5^2 or t-r.since>230 then info('PARK '..which()..' dist='..math.sqrt(best));resetDrive(ego);return end
  if t-r.last>2 then
    r.last=t
    info(string.format('PILOT %s i=%d dist=%.2f speed=%.1f steer=%.3f gas=%.2f',which(),index,math.sqrt(best),speed,r.steer,gas))
  end
  ego:queueLuaCommand(string.format("input.event('steering',%.5f,FILTER_DIRECT);input.event('throttle',%.4f,FILTER_DIRECT);input.event('brake',%.4f,FILTER_DIRECT);input.event('parkingbrake',0,FILTER_DIRECT)",r.steer,gas,brake))
end
local function action(a)
 if a.op=='quit' then
   if MPCoreNetwork and MPCoreNetwork.isMPSession() then MPCoreNetwork.leaveServer(false) end
   step('exiting')
 elseif a.op=='shot' then
   screenshot.doScreenshot(nil,nil,'screenshots/gc_live_'..a.name,'jpg')
 elseif a.op=='status' then status()
 elseif a.op=='cam' then
   if ui_visibility then ui_visibility.set(a.ui==true) end
   commands.setFreeCamera()
   local p=vec3(a.pos)
   local q=quatFromDir(vec3(a.aim)-p,vec3(0,0,1))
   core_camera.setPosRot(0,p.x,p.y,p.z,q.x,q.y,q.z,q.w)
 elseif a.op=='localcar' then
   local p=vec3(a.pos)
   core_vehicles.spawnNewVehicle(a.model or 'scintilla',{config=a.file or 'vehicles/scintilla/race.pc',pos=p,rot=quatFromDir(vec3(a.dir),vec3(0,0,1)),autoEnterVehicle=true})
 elseif a.op=='move' and which() then
   local p=vec3(a.pos)
   spawn.safeTeleport(car(),p,quatFromDir(vec3(a.dir),vec3(0,0,1)),nil,nil,false,false,true)
 elseif a.op=='brake' and which() then
   car():queueLuaCommand("input.event('parkingbrake',1,1)")
 elseif a.op=='fuel' and which() then
   car():queueLuaCommand("for _,tank in pairs(energyStorage.getStorages()) do if tank.type=='fuelTank' then tank:setRemainingVolume(10) end end")
 elseif a.op=='robot' then armed={phase=a.phase,speed=a.speed,offset=a.offset,gain=a.gain,pedals=true}
 elseif a.op=='retune' and robot then robot.speed=a.speed or robot.speed; robot.gain=a.gain or robot.gain
 elseif a.op=='clearAI' and which() then
   robot=nil
   car():queueLuaCommand("ai.setMode('disabled');input.event('throttle',0,1);input.event('brake',1,1);input.event('parkingbrake',1,1)")
   armed=nil
 elseif a.op=='gridhold' and which() then
   robot=nil
   car():queueLuaCommand("ai.setMode('disabled');input.event('throttle',0,1);input.event('brake',0,1);input.event('parkingbrake',1,1)")
   armed=nil
 elseif a.op=='layoutState' then
   local l=ui_appLayouts.getCurrentLayout() or {}
   for _,item in ipairs(l.apps or {}) do info('APP '..tostring(item.appName)..' '..jsonEncode(item.placement)) end
 elseif a.op=='armed' then armed={phase=a.phase,speed=a.speed,offset=a.offset}
 elseif a.op=='ai' and which() then
   local route=jsonReadFile('/gridcrew/daytona.json').route
   local path={}
   for i=1,#route+1 do
     local point=vec3(route[(i-1)%#route+1])
     local side=(vec3(route[i%#route+1])-point):normalized():cross(vec3(0,0,1))
     point=point+side*(a.offset or 0)
     path[i]={x=point.x,y=point.y,z=point.z,r=2.2}
   end
   local params={script=path,routeSpeed=a.speed or 36,routeSpeedMode='limit',avoidCars='on',aggression=.65,noOfLaps=4}
   car():queueLuaCommand("input.event('throttle',0,1);input.event('brake',0,1);input.event('parkingbrake',0,1);ai.driveUsingPath("..serialize(params)..")")
   info('GO '..which()..' at '..tostring(view.now)..' speed '..params.routeSpeed)
 elseif a.op=='disconnect' then MPCoreNetwork.leaveServer(true); step('left')
 elseif a.op=='retry' then step('start')
 elseif a.op=='layout' then app()
 elseif a.op=='quick' then guihooks.trigger('GridCrewQuickSetup',{localPractice=true})
 elseif a.op=='ui' then ui_visibility.set(a.enabled==true)
 elseif a.op=='follow' then commands.setGameCamera();ui_visibility.set(true)
 elseif a.op=='drive' and which() then
   car():queueLuaCommand(string.format("input.event('steering',%.3f,FILTER_DIRECT);input.event('parkingbrake',0,FILTER_DIRECT);input.event('throttle',%.3f,FILTER_DIRECT);input.event('brake',%.3f,FILTER_DIRECT)",a.steer or 0,a.gas or 0,a.brake or 0))
 elseif a.op=='activate' then
   if MPVehicleGE and MPVehicleGE.applyQueuedEvents then MPVehicleGE.applyQueuedEvents() end
 elseif extensions.gridcrew_main then extensions.gridcrew_main.ui(a)
 else info('NO CLIENT') end
end
local function run(dt)
 t=t+dt
 if phase=='exiting' then if t-stamp>1.3 then shutdown(0) end; return end
 if t>=nextPoll then
  nextPoll=t+.3
  local a=jsonReadFile('/gctest.json')
  if a and a.seq and a.seq>seq then
   seq=a.seq
   for _,act in ipairs(a.items or {}) do info('CMD '..seq..' '..act.op); action(act) end
  end
 end
 local mp=MPCoreNetwork
 if armed and view and view.phase==armed.phase and view.startAt and view.now>=view.startAt+.05 and which() then
   local a=armed; armed=nil; if a.pedals then robot=a else a.op='ai'; action(a) end
 end
 steerRobot(dt)
 if t>=nap then
  nap=t+20
  info('POLL '..tostring(math.floor(t))..' '..phase..' mp='..tostring(mp~=nil)..' launcher='..tostring(settings.getValue('launcherPort')))
  if phase=='world' then status() end
 end
 if t>3600 then action({op='quit'});return end
 if not mp then return end
 if phase=='start' and mp.isMPSession() then step('loading') elseif false then
  if mp.isLoggedIn() then step('login') else mp.login(); step('login') end
 elseif phase=='login' and mp.isLoggedIn() then
  mp.connectToServer('127.0.0.1',32789,'GridCrew localhost test',true)
  step('join')
 elseif phase=='join' and mp.isMPSession() then step('loading')
 elseif phase=='loading' and getCurrentLevelIdentifier() and getCurrentLevelIdentifier()~='' and mp.isMPSession() and not mp.isGoingMPSession() then
   step('world')
 end
 if phase=='world' and AddEventHandler and subscribe~=AddEventHandler then
   AddEventHandler('GridCrewState',receive,'gc_live')
   subscribe=AddEventHandler
   if extensions.gridcrew_main then extensions.gridcrew_main.ui({op='show'}) end
 end
end
function M.onUpdate(dt) local ok,e=xpcall(function() run(dt) end,debug.traceback); if not ok and M.err~=tostring(e) then M.err=tostring(e);log('E','gcLive',tostring(e)) end end
function M.onExtensionLoaded() setExtensionUnloadMode(M,'manual');info('HOOK');extensions.load('gridcrewLocal') end
return M
