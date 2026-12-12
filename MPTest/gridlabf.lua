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
   msg=msg..' '..table.concat({d.id,d.team,d.status,d.lap,d.stops,d.penalty,d.inPit and 'in' or 'out',d.pit and (d.pit.id..(d.pit.preview and 'p' or 'w')) or '-',table.concat(d.fit or {},'_')},'/')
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
 local sample=v and {ready=v.ready,held=v.held,limit=v.limiter,body=v.body,broken=v.bodyBroken,
   point=v.bodyPoint,canFull=v.canFullRepair,allowed=view and view.config.fullRepair,
   wear=v.wear,fuel=v.fuel,ext=v.externalTires,compound=v.compound,mounted=v.mounted,
   reason=v.warnings,report=v.report,mode=v.thermalMode,pressure=v.canPressure,tires=v.tires,
   asphalt=v.trackTemp,air=v.air}
 info('STATUS '..phase..' '..tostring(getCurrentLevelIdentifier())..' GC '..ready..' '..tostring(id)..' '..count..'/'..n..' '..table.concat(data,'; ')..(sample and ' '..jsonEncode(sample) or ''))
end
-- Instrumentation for the optional Daytona T3 two-client test. The public
-- mod is unmodified. Inspect the live scene after the previous render.
local watch, hold, lastState
local cache, seenAt={},0
local function listPieces()
  cache={}
  for _,name in ipairs(scenetree.findClassObjects('TSStatic') or {}) do
    local part=tostring(name):match('^gcPit_([%a_]+)')
    if part=='body' or part=='far' or part=='far_low' or part=='wheel' or part=='wheelRoad' then
      cache[#cache+1]={name,part}
    end
  end
  seenAt=t
end
local function report(refreshed)
 if not watch then return end
 if t-seenAt>.34 or seenAt==0 then listPieces() end
 local count,near,rolling,stored=0,0,0,0
 local data={}
 for _,g in ipairs(cache) do
   local o=scenetree.findObject(g[1])
   if o and not o:isHidden() then
     if g[2]=='wheel' or g[2]=='wheelRoad' then
       local p=o:getPosition()
       local along,side=-p.x-173.73,p.y-414.36
       if math.abs(side)>1.3 or math.abs(along)>2.57 then rolling=rolling+1 end
       if side< -1.98 then stored=stored+1 end
       data[#data+1]=string.format('%.2f/%.2f',side,along)
     else
       count=count+1
       if g[2]=='body' then near=near+1 end
     end
   end
 end
 -- A different LOD may have acquired a new mesh since the last scene scan.
 -- Recheck on the same frame. A missing actor is still recorded if confirmed.
 if count~=5 and not refreshed then
   listPieces()
   return report(true)
 end
 local stamp=string.format('%.3f %d %d %d %d %d ',view and view.now or 0,count,near,rolling,stored,#data)
 local d=view and view.drivers and view.drivers[1]
 local phase=d and (d.pit and (d.pit.preview and 'preview' or 'work') or 'ready') or 'no'
 if phase~=lastState or count~=5 or not hold or t>=hold then
   info('GEOM '..phase..' '..stamp..table.concat(data,' '))
   hold=t+.125
 end
 lastState=phase
end
local function rings()
 local stripes,rings,wheels=0,0,0
 for _,name in ipairs(scenetree.findClassObjects('TSStatic') or {}) do
   local part=tostring(name):match('^gcPit_([%a_]+)')
   if part=='treadBand' or part=='treadSide' or part=='wheel' then
     local o=scenetree.findObject(name)
     if o and not o:isHidden() then
       if part=='treadBand' then stripes=stripes+1 elseif part=='treadSide' then rings=rings+1 else wheels=wheels+1 end
     end
   end
 end
 local d=view and view.drivers and view.drivers[1]
 info('THERMAL '..jsonEncode({stage=view and view.phase,mode=view and view.config.series,
   team=d and d.team,flag=view and view.flag,now=view and view.now,penalty=d and d.penalty,stops=d and d.stops,
   wheels=wheels,fit=d and d.fit,stripes=stripes,rings=rings,job=d and d.pit and d.pit.order,stopId=d and d.pit and d.pit.id}))
 status()
end
local function action(a)
 if a.op=='readTyres' then rings();return end
 if a.op=='quit' then
   if MPCoreNetwork and MPCoreNetwork.isMPSession() then MPCoreNetwork.leaveServer(false) end
   step('exiting')
 elseif a.op=='shot' then
   screenshot.doScreenshot(nil,nil,'screenshots/gc_live_'..a.name,'jpg')
 elseif a.op=='watch' then watch=a.enabled~=false;seenAt=0;lastState=nil;status()
 elseif a.op=='check' and type(a.tag)=='string' and a.tag:match('^[A-Z0-9]+$') and view and view.phase=='practice' then
   for _,c in ipairs(getAllVehicles()) do
     if c:getJBeamFilename()=='etkc' then
       c:queueLuaCommand("if not extensions.dentProbe then extensions.load('dentProbe') end; extensions.dentProbe.inspect('"..a.tag.."')")
     end
   end
   status()
   local d=view.drivers and view.drivers[1]
   if d then
     info('JOB '..a.tag..' '..jsonEncode({now=view.now,full=view.config.fullRepair,
       stops=d.stops,penalty=d.penalty,pit=d.pit,pitResult=d.pitResult}))
   end
 elseif (a.op=='impact' or a.op=='door') and which() and car():getJBeamFilename()=='etkc'
   and view and view.phase=='practice' then
   car():queueLuaCommand('if extensions.dentProbe then extensions.dentProbe.strike('..tostring(a.op=='door')..') end')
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
 elseif a.op=='clearAI' and which() then
   car():queueLuaCommand("ai.setMode('disabled');input.event('throttle',0,1);input.event('brake',1,1);input.event('parkingbrake',1,1)")
   armed=nil
 elseif a.op=='gridhold' and which() then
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
 elseif a.op=='quick' then guihooks.trigger('GridCrewQuickSetup',{localPractice=true,thermalTest=a.thermalTest==true})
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
 if watch then
   local ok,err=pcall(report)
   if not ok then watch=false;log('E','gcLive',tostring(err)) end
 end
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
   local a=armed; armed=nil; a.op='ai'; action(a)
 end
 if t>=nap then
  nap=t+20
  info('POLL '..tostring(math.floor(t))..' '..phase..' mp='..tostring(mp~=nil)..' launcher='..tostring(settings.getValue('launcherPort')))
  if phase=='world' then status() end
 end
 if t>3600 then action({op='quit'});return end
 if not mp then return end
 if phase=='start' and t>4 and mp.isLauncherConnected() then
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
function M.onExtensionLoaded() setExtensionUnloadMode(M,'manual');info('HOOK') end
return M
