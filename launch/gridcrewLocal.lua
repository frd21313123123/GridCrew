-- Optional one-use helper for a dedicated local BeamMP profile. Only run
-- from the CLI on the operator's own Daytona server. No race permissions
-- are requested and no pit order is submitted automatically.
local M={}
local address,port='127.0.0.1',30814
local stage,time,entered='start',0,0
local view,listen,spawned,team,loaded,localCar,aid,done
local model,config='cupgen7','vehicles/cupgen7/superspeedway_chevy.pc'
local telemetry=false
-- Direct Lua connections do not open BeamMP's Vue loading screen. A second
-- connection from that menu cancels the first, even during mod verification.
local notice='gridcrewDaytonaLoading'
local showing=false
local function closeNotice()
  if showing then
    showing=false
    guihooks.trigger('toastrClose',notice)
  end
end
function M.selectETK(heat)
  if stage=='start' then
    model,config='etkc','vehicles/etkc/race_DCT.pc'
    telemetry=heat==true
  end
end
local function step(name)
  stage,entered=name,time
  log('I','gcLocal',name)
end
local function finish(name)
  closeNotice()
  if listen and RemoveEventHandler then RemoveEventHandler('GridCrewState','gc_local') end
  listen=nil
  step(name)
  done=true
end
local function widget()
  local ui=ui_appLayouts
  local layout=ui.getCurrentLayout() or {}
  local apps=deepcopy(layout.apps or {})
  for _,app in ipairs(apps) do if app.appName=='gridCrew' then return true end end
  if layout.type~='beammp' then return false end
  -- Use an independent layout. Do not edit the shipped BeamMP layout.
  for _,app in ipairs(apps) do
    if app.appName=='messages' then
      app.placement={position='absolute',top='52px',left='482px',width='385px',height='240px'}
    end
  end
  table.insert(apps,{appName='gridCrew',placement={left='16px',top='48px',width='446px',height='625px',position='absolute'}})
  local file=ui.createLayout({title='GridCrew · Daytona',type=layout.type,apps=apps})
  if not file then return false end
  ui.setUsedLayout(file)
  log('I','gcLocal','layout '..file)
  return true
end
local function onState(data)
  local s=type(data)=='table' and data or jsonDecode(data)
  if type(s)=='table' and s.drivers and s.config then view=s end
end
local function run(dt)
  time=time+dt
  local mp=MPCoreNetwork
  local age=time-entered
  if stage=='start' then
    if time>120 then return finish('Launcher unavailable') end
    if time<4 or not mp or not mp.isLauncherConnected() then return end
    if mp.isMPSession() or mp.isGoingMPSession() then return finish('Session already open') end
    if not mp.isLoggedIn() then mp.login() end
    step('login')
    return
  end
  if not mp then return end
  if stage=='login' then
    if age>120 then return finish('Login timeout') end
    if mp.isLoggedIn() then
      mp.connectToServer(address,port,'GridCrew Daytona',true)
      step('connecting')
      showing=true
      guihooks.trigger('toastrMsg',{label=notice,type='info',title='GridCrew · Загружаем Daytona',
        msg='Вход уже начался. Оставайтесь в этом меню, пока BeamMP проверяет моды. Машина появится в боксе автоматически.',
        config={timeOut=0,closeButton=true}})
    end
    return
  end
  local server=mp.getCurrentServer()
  if server and (server.ip~=address or tonumber(server.port)~=port) then return finish('Another server selected') end
  if stage=='connecting' then
    if age>900 then return finish('Load timeout') end
    if server and mp.isMPSession() and not mp.isGoingMPSession() and
       getCurrentLevelIdentifier()=='daytonaspeedway' and extensions.gridcrew_main and MPVehicleGE and ui_appLayouts then
      closeNotice()
      AddEventHandler('GridCrewState',onState,'gc_local')
      listen=true
      loaded=jsonReadFile('/gridcrew/daytona.json')
      step('world')
    end
    return
  end
  if not server or not mp.isMPSession() or getCurrentLevelIdentifier()~='daytonaspeedway' then return finish('Session closed') end
  local gc=extensions.gridcrew_main
  if not gc or not MPVehicleGE then return end
  if age>70 then return finish('Setup timeout at '..stage) end
  if stage=='world' then
    if age<2.8 or not view or not loaded then return end
    if view.phase~='lobby' and view.phase~='practice' then return finish('Session already in progress') end
    if view.trackVersion~=1 or view.config.series~='NASCAR' then return finish('Track already edited') end
    if not widget() and age<10 then return end
    local occupied={}
    for _,d in ipairs(view.drivers) do occupied[d.team]=true end
    for _,id in ipairs({3,4,5,6,7,8,9,10,11,12,2,1}) do if not occupied[id] then team=id;break end end
    if not team then return finish('No free stall') end
    local box=loaded.boxes[team]
    if be:getPlayerVehicle(0) then return finish('Vehicle already selected') end
    spawned=core_vehicles.spawnNewVehicle(model,{config=config,
      pos=vec3(box.pos)+vec3(0,0,.43),rot=quatFromDir(vec3(box.dir),vec3(0,0,1)),autoEnterVehicle=true})
    if not spawned then return finish(model..' unavailable') end
    localCar=spawned:getID()
    step('spawned')
  elseif stage=='spawned' then
    local car=be:getPlayerVehicle(0)
    if not car or not car:isReady() or not MPVehicleGE.isOwn(car:getID()) then return end
    if car:getID()~=localCar then return finish('Vehicle changed') end
    aid=MPVehicleGE.getServerVehicleID(localCar)
    if not tostring(aid):match('^%d+%-%d+$') or age<1.6 then return end
    car:queueLuaCommand("input.event('parkingbrake',1,1); for _,tank in pairs(energyStorage.getStorages()) do if tank.type=='fuelTank' then tank:setRemainingVolume(math.min(10,tank.remainingVolume)) end end")
    gc.ui({op='join',data={team=team}})
    gc.ui({op='settings',data={cinema=true,gates=true}})
    step('registered T'..team)
  elseif team and stage=='registered T'..team then
    if age<2.3 then return end
    for _,d in ipairs(view.drivers) do
      if d.id==aid and d.team==team and d.inPit and view.phase=='practice' then
        guihooks.trigger('GridCrewQuickSetup',{localPractice=true,repairTest=model=='etkc',thermalTest=telemetry})
        return step('practice')
      end
    end
  elseif stage=='practice' and age>3 then
    local car=be:getPlayerVehicle(0)
    if car and car:getID()==localCar then
      local v=require('/lua/ge/extensions/gridcrew/physics').status(localCar)
      log('I','gcLocal',string.format('Daytona T%d %s limiter=%s fuel=%.1f admin=%s',team,car:getJBeamFilename(),tostring(v.limiter),v.fuel or 0,tostring(view.admin)))
      log('I','gcLocal',string.format('Repairs body=%s full=%s permitted=%s duration=%s',tostring(v.canBody),tostring(v.canFullRepair),tostring(view.config.fullRepair),tostring(view.config.fullTime)))
      if telemetry then
        local n=0
        for _,wheel in ipairs(v.tires or {}) do n=n+#(wheel.surface or {}) end
        log('I','gcLocal',string.format('Tyres %s / %d zones / dynamic pressure %s',tostring(v.thermalMode),n,tostring(v.canPressure)))
      end
    end
    if screenshot then screenshot.doScreenshot(nil,nil,'temp/gridcrew-online','jpg') end
    finish('Ready for driver')
  end
end
function M.onUpdate(dt)
  if done then return end
  local ok,err=xpcall(function() run(dt) end,debug.traceback)
  if not ok then log('E','gcLocal',tostring(err)); finish('Quick setup stopped') end
end
M.onExtensionUnloaded=closeNotice
function M.onExtensionLoaded() setExtensionUnloadMode(M,'manual'); step('start') end
return M
