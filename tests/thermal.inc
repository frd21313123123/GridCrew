-- Single-car instrumented run. This file is injected by --lab --thermal only.
-- In a disposable Small Grid profile: launch, right bend, left bend, lockup,
-- stationary cooling, then a selective stop on the two left tyres.
local original,t,nextRead,stage,at=M.onPreRender,0,0,-1,0
local function marker(s) log('I','gcHeat',s) end
local function snap(s) screenshot.doScreenshot(nil,nil,'screenshots/gc_heat_'..s,'jpg') end
local function closeup(car,arc)
  local v=core_vehicle_manager.getVehicleData(car:getID()).vdata
  local f=vec3(car:getDirectionVector())
  local up=vec3(car:getDirectionVectorUp())
  local right=f:cross(up)
  for _,w in pairs(v.wheels) do
    if w.name=='FL' then
      local centre=vec3(car:getPosition())+(vec3(car:getNodePosition(w.node1))+vec3(car:getNodePosition(w.node2)))*.5
      local blend=arc or 0
      local eye=centre-right*(.75+.27*blend)+f*(.79-1.36*blend)+up*(.15+.09*blend)
      local aim=centre+right*(.29-.24*blend)+f*(.32*blend)
      local q=quatFromDir(aim-eye,up)
      if not arc then commands.setFreeCamera() end
      core_camera.setPosRot(0,eye.x,eye.y,eye.z,q.x,q.y,q.z,q.w)
      return
    end
  end
end
-- Optional 24 Hz footage. Slow down the host while capturing, never the film.
local function pitView(car)
  local v=core_vehicle_manager.getVehicleData(car:getID()).vdata
  local centre=vec3(car:getPosition())
  for _,w in pairs(v.wheels) do
    centre=centre+(vec3(car:getNodePosition(w.node1))+vec3(car:getNodePosition(w.node2)))*.125
  end
  local f=vec3(car:getDirectionVector())
  local up=vec3(0,0,1)
  local right=f:cross(up)
  local eye=centre-right*4.86+f*4.16+up*2.15
  local aim=centre+f*1.38+up*.36
  local q=quatFromDir(aim-eye,up)
  commands.setFreeCamera()
  core_camera.setPosRot(0,eye.x,eye.y,eye.z,q.x,q.y,q.z,q.w)
end
local clip,frame,shotAt=nil,0,0
local function film(a)
  local cut=(stage==1 and a>=8 and 1) or (stage==2 and a>3 and 2) or
    (stage==3 and a>3 and 3) or (stage==4 and 4) or (stage==5 and 5) or
    (stage==62 and 6) or (stage==8 and 7) or (stage==11 and 8) or
    (stage==12 and 9) or (stage==13 and 10)
  if cut~=clip then
    if not cut or not clip then simTimeAuthority.setInstant(cut==7 and .12 or cut and .18 or 1) end
    clip,shotAt=cut,t
  end
  if not cut or t<shotAt then return end
  local file=string.format('view_%04d',frame)
  snap(file)
  log('I','gcFilm',string.format('gc_heat_%s %d %.5f',file,cut,t))
  shotAt=shotAt+1/24
  frame=frame+1
end
local function run(dt)
  local car=player()
  if not (level=='smallgrid' and car and car:isReady()) then return end
  t=t+math.min(.15,dt)
  if t<3 then return end
  if t>128 then error('test timeout, stage '..stage) end
  local function step(n,turn,power,brake,hand)
    stage,at=n,t
    marker(string.format('STAGE %d t=%.2f',n,t))
    car:queueLuaCommand(string.format([[input.event('steering',%.3f,FILTER_DIRECT)
        input.event('parkingbrake',%d,FILTER_DIRECT)
        input.event('brake',%.2f,FILTER_DIRECT)
        input.event('throttle',%.2f,FILTER_DIRECT)]],turn or 0,hand or 0,brake or 0,power or 0))
  end
  if stage==-1 then
    local origin=vec3(car:getPosition())
    local heading=vec3(car:getDirectionVector())
    local f=vec3(heading.x,heading.y,0):normalized()
    local function g(d)
      local pt=origin+f*d
      return {team=3,dir={f.x,f.y,0},pos={pt.x,pt.y,pt.z},width=85}
    end
    local tr={level=level,version=1,name='GridCrew telemetry',width=100,limit=88,
      gates={g(4700),g(5600)},pitIn=g(-25),pitOut=g(32),boxes={g(0)}}
    assert(command('track',tr))
    M.ui({op='join',data={team=3,name='Test'}})
    M.ui({op='config',data={tireTime=9,blankets=false,wear=true,trackHeat=12}})
    M.ui({op='session',data={phase='practice'}})
    showGates=false
    local ui=ui_appLayouts
    local layout=ui and ui.getCurrentLayout() or {}
    local apps=deepcopy(layout.apps or {})
    local exists=false
    for _,app in ipairs(apps) do if app.appName=='gridCrew' then exists=true end end
    if ui and not exists then
      table.insert(apps,{appName='gridCrew',placement={left='16px',top='38px',width='446px',height='650px',position='absolute'}})
      local filename=ui.createLayout({title='GridCrew · Telemetry',type='freeroam',apps=apps})
      if filename then ui.setUsedLayout(filename) end
    end
    step(0)
    return
  end
  local a=t-at
  if stage==62 or stage==13 then
    local x=math.min(1,math.max(0,(a-.35)/3.45))
    closeup(car,x*x*(3-2*x))
    if a>3.97 and a-dt<=3.97 then snap(stage==62 and 'side' or 'sidefit') end
  end
  if M.thermalClip then film(a) end
  local v=physics.status(car:getID())
  local speed=car:getVelocity():length()
  local d=state and state.drivers and state.drivers[1]
  if stage<=1 and visible and d then
    guihooks.trigger('GridCrewQuickSetup',{thermalTest=true,repairTest=true})
  end
  if t>=nextRead then
    nextRead=t+.32
    marker('SAMPLE '..jsonEncode({t=t,step=stage,speed=speed,mode=v.thermalMode,atm=v.air,
      track=v.trackTemp,press=v.canPressure,tires=v.tires,stops=d and d.stops,held=v.held}))
  end
  if stage==0 and a>2.2 then
    assert(v.thermalMode=='active' and #v.tires==4,jsonEncode(v))
    snap('start')
    step(1,0,.34)
  elseif stage==1 then
    local gas=math.min(.95,.34+a*.05)
    car:queueLuaCommand(string.format("input.event('throttle',%.2f,FILTER_DIRECT)",gas))
    if a>13 then step(2,.145,.43) end
  elseif stage==2 and a>9 then
    snap('right')
    step(3,-.16,.41)
  elseif stage==3 and a>8 then
    snap('left')
    -- Prevent arcade mode from selecting reverse as speed approaches zero.
    car:queueLuaCommand("controller.mainController.setGearboxMode('realistic');controller.mainController.shiftToGearIndex(0)")
    step(4,0,0,1,1)
  elseif stage==4 and speed<.65 and a>.25 then
    step(5,0,0,0,1)
  elseif stage==5 and a>2 then
    snap('brake')
    step(6,-.94,0,0,1)
    M.ui({op='heatMap',data={on=true}})
  elseif stage==6 and a>2 then
    closeup(car)
    step(61,-.94,0,0,1)
  elseif stage==61 and a>1.3 then
    snap('inspection')
    step(62,-.94,0,0,1)
  elseif stage==62 and a>4.5 then
    M.ui({op='heatMap',data={on=false}})
    commands.setGameCamera()
    step(63,0,0,0,1)
  elseif stage==63 and a>17 then
    snap('cool')
    M.ui({op='config',data={blankets=true}})
    M.ui({op='box'})
    step(7,0,0,0,1)
  elseif stage==7 and a>3 and d.inPit and speed<.25 then
    if M.thermalClip then pitView(car) end
    M.ui({op='order',data={tires=true,compound='Soft',wheelMask=5,trimFront=-10,trimRear=15}})
    step(8,0,0,0,1)
  elseif stage==8 and d.stops==1 and not d.pit then
    step(9,0,0,0,1)
  elseif stage==9 and a>3.1 then
    assert(v.tires[1].compound=='Soft' and v.tires[2].compound=='Medium' and not v.held)
    snap('fit')
    step(10,0,0,0,1)
  elseif stage==10 and a>1.5 then
    step(11,-.94,0,0,1)
    closeup(car)
  elseif stage==11 and a>2 then
    snap('slick')
    step(12,-.94,0,0,1)
  elseif stage==12 and a>1.5 then
    M.ui({op='heatMap',data={on=true}})
    step(13,-.94,0,0,1)
  elseif stage==13 and a>4.5 then
    snap('fittedmap')
    step(14,-.94,0,0,1)
  elseif stage==14 and a>1.3 then
    marker('DONE '..car:getJBeamFilename())
    stop()
    shutdown(0)
  end
end
function M.onPreRender(dt,sim)
  original(dt,sim)
  local ok,err=xpcall(function() run(sim or dt) end,debug.traceback)
  if not ok then log('E','gcHeat',tostring(err));stop();shutdown(1) end
end
