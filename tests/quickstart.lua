-- The local profile must make only one connection even on a slow mod sync.
local function connect(outcome)
  local phase,attempts,shown,hidden,world='idle',0,0,0,false
  local server
  local ready=false
  log=function(level,tag,message)
    assert(level~='E',message)
    phase=message
  end
  setExtensionUnloadMode=function() end
  guihooks={trigger=function(event,notice)
    if event=='toastrMsg' then
      shown=shown+1
      assert(notice.label=='gridcrewDaytonaLoading' and notice.config.closeButton and notice.config.timeOut==0)
    else
      assert(event=='toastrClose' and notice=='gridcrewDaytonaLoading')
      hidden=hidden+1
    end
  end}
  MPCoreNetwork={
    isLauncherConnected=function() return true end,
    isLoggedIn=function() return true end,
    isMPSession=function() return ready end,
    isGoingMPSession=function() return server~=nil and not ready end,
    getCurrentServer=function() return server end,
    connectToServer=function(ip,port)
      assert(ip=='127.0.0.1' and port==30814)
      server={ip=ip,port=port}
      attempts=attempts+1
    end}
  extensions={gridcrew_main={}}
  MPVehicleGE,ui_appLayouts={},{}
  getCurrentLevelIdentifier=function() return 'daytonaspeedway' end
  AddEventHandler=function() world=true end
  jsonReadFile=function() return {} end
  local app=dofile('launch/gridcrewLocal.lua')
  app.onExtensionLoaded()
  app.selectETK(true)
  for _=1,240 do app.onUpdate(1) end
  assert(phase=='connecting' and attempts==1 and shown==1 and hidden==0 and not world)
  if outcome=='ready' then
    ready=true
    app.onUpdate(.1)
    assert(world and phase=='world')
  elseif outcome=='other' then
    server.port=30815
    app.onUpdate(.1)
    assert(not world and phase=='Another server selected')
  elseif outcome=='timeout' then
    for _=1,710 do app.onUpdate(1) end
    assert(not world and phase=='Load timeout')
  end
  if outcome~='unload' then assert(hidden==1) end
  app.onExtensionUnloaded()
  assert(hidden==1 and attempts==1)
end
for _,case in ipairs({'ready','other','timeout','unload'}) do connect(case) end
print('Daytona quick start, single connection, loading notice and dismissal OK')
