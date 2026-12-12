-- GridCrew GE bridge. This is the only extension automatically registered by the mod.
local M={}
local base='/lua/ge/extensions/gridcrew/'
local service=require(base..'service')
local raceModule=require(base..'race')
local editor=require(base..'editor')
local physics=require(base..'physics')
local director=require(base..'director')
local crew=require(base..'crew')
local bots=require(base..'bots')
local state,track,engine,level
local connected,registered,lastPacket,clock,now,helloAt,elapsed
local soloID,myID,seen,reported=nil,nil,{},{}
local nextBurstReport=0
local defaults={daytonaspeedway='@daytona',hirochi_raceway='@demo'}
local initialCircuit
local visible,edit,showGates,cinema,heatMap=false,false,true,false,false
local message,expires,guide,problem,wheelVisual,hinted
local function tell(s)
  message=tostring(s or '')
  expires=clock+5
  elapsed=1
end
local function player()
  return be and be:getPlayerVehicle(0)
end
local function own(car)
  return car and (not connected or (MPVehicleGE and MPVehicleGE.isOwn(car:getID())))
end
local function myCar()
  if connected and myID and myID~='' and MPVehicleGE then
    local entry=MPVehicleGE.getVehicleByServerID(myID)
    if entry and entry.gameVehicleID and entry.gameVehicleID>0 then return getObjectByID(entry.gameVehicleID) end
  elseif not connected and type(soloID)=='number' then return getObjectByID(soloID) end
  return player()
end
local function carFor(id)
  if connected then
    if not MPVehicleGE or not MPVehicleGE.getVehicleByServerID then return end
    local v=MPVehicleGE.getVehicleByServerID(id)
    if v and v.gameVehicleID and v.gameVehicleID>0 then return getObjectByID(v.gameVehicleID) end
  elseif id=='solo' then return myCar()
  else return bots.get(id) end
end
local function readID()
  local car=player()
  if not connected then return 'solo' end
  if own(car) then return MPVehicleGE.getServerVehicleID(car:getID()) or '' end
  return ''
end
local function getDriver(id)
  for _,d in ipairs(state.drivers) do if id==d.id then return d end end
end
local lane={}
local renderDt,drift=nil,0
local rtt,syncAt,mismatch=nil,-10,nil
local function laneLimit(car,d)
  if not (track and track.pitIn and d.status=='active' and state.phase~='lobby' and state.phase~='finished') then
    lane[d.id]=nil
    return
  end
  local inside=d.inPit
  if connected and car.getPosition then
    local prev=lane[d.id]
    if not prev or prev.version~=state.trackVersion or prev.race~=state.raceId or prev.id~=car:getID() then
      prev={version=state.trackVersion,race=state.raceId,id=car:getID()}
      lane[d.id]=prev
    end
    local p=car:getPosition()
    local pos={p.x,p.y,p.z}
    local cross=raceModule.pitCrossing(track,prev.pos,pos)
    prev.pos=pos
    if cross~=nil then prev.want,prev.untilAt=cross,clock+.85 end
    if prev.want~=nil then
      if prev.want==inside or clock>=prev.untilAt then prev.want=nil
      else inside=prev.want end
    end
  end
  if inside then return track.limit end
end
local function stop()
  if level and visible then guihooks.trigger('GridCrewHideSignal') end
  heatMap=false
  if registered and RemoveEventHandler then RemoveEventHandler('GridCrewState','gridcrew_main') end
  registered,rtt,syncAt,mismatch=nil,nil,-10,nil
  lane={}
  renderDt,drift=nil,0
  director.clear()
  crew.clear()
  physics.clear()
  if engine then bots.clear(engine) end
  editor.close()
  level,engine,track,soloID,myID,guide,lastPacket=nil,nil,nil,nil,nil,nil,nil
  connected,edit,problem,hinted=false,false,nil,nil
  reported,seen={},{}
  nextBurstReport=0
end
local function begin(key,mp)
  stop()
  clock,now,elapsed,helloAt,expires=0,0,1,-10,0
  level,connected=key,mp
  engine=raceModule.new(service)
  state=engine:snapshot(0)
  state.admin=not connected
  editor.reset()
  if not connected then myID='solo' end
  initialCircuit=not connected and defaults[key] or nil
end
local function incoming(raw)
  if not connected then return end
  local s=raw
  if type(raw)=='string' then
    local ok,t=pcall(jsonDecode,raw)
    if not ok then return end
    s=t
  end
  if type(s)~='table' or type(s.now)~='number' or not s.config or not s.drivers then return end
  if s.version and s.version~=service.version then
    mismatch='GridCrew '..service.version..' · сервер '..tostring(s.version)..'. Переподключитесь после обновления.'
    return
  end
  mismatch=nil
  if lastPacket and state.boot and s.boot and state.boot~=s.boot then
    if s.boot<state.boot and clock-lastPacket<3 then return end
    physics.clear(); crew.clear(); director.clear()
    rtt,lastPacket,track,helloAt=nil,nil,nil,-10
    reported,seen,lane={},{},{}
  end
  if lastPacket and s.now<state.now and clock-lastPacket<3 then return end
  if type(s.echo)=='number' and s.echo<=clock and clock-s.echo<1.6 then
    local roundTrip=clock-s.echo
    -- Prefer the less congested round trips. Do not chase an isolated
    -- download or a long frame when a second car is being instantiated.
    local gain=rtt and roundTrip>rtt and .16 or .68
    rtt=rtt and rtt+(roundTrip-rtt)*gain or roundTrip
  end
  for _,d in ipairs(s.drivers) do
    local p=d.pit
    if p and not p.finish then
      d.pit=service.plan(s.config,p.order,p.start,p.id,p.lead)
      d.pit.cue=p.cue
      d.pit.stopXY=p.stopXY
      d.pit.preview,d.pit.before=p.preview,p.before
    end
  end
  if s.track then
    local t,err=raceModule.validateTrack(s.track)
    if t and (t.level=='' or t.level:lower()==level) then
      track=t
      if not edit then editor.reset(t) end
    else tell(err or 'Карта не совпадает с сервером') end
    s.track=nil
  elseif s.trackVersion~=state.trackVersion then track=nil; helloAt=-10 end
  local target=s.now+math.min(.32,(rtt or 0)*.5)
  if not lastPacket or math.abs(target-now)>1.25 then now,drift=target,0
  else drift=target-now end
  state,lastPacket=s,clock
  if s.error then tell(s.error) end
end
local function network()
  return type(AddEventHandler)=='function' and type(TriggerServerEvent)=='function' and
    MPVehicleGE~=nil and MPCoreNetwork~=nil and
    (not MPCoreNetwork.isMPSession or MPCoreNetwork.isMPSession()) and MPCoreNetwork.getCurrentServer and
    not not MPCoreNetwork.getCurrentServer() or false
end
local function command(name,payload,id)
  id=id or myID or ''
  if connected then
    if name~='hello' and (mismatch or not lastPacket or clock-lastPacket>4) then
      tell(mismatch or 'Нет ответа сервера GridCrew'); return false
    end
    local stamp=(name=='hello' or name=='sync') and clock or nil
    TriggerServerEvent('GridCrewCmd',jsonEncode({name=name,id=id,payload=payload or {},stamp=stamp,version=service.version}))
    return true
  end
  local ok,err=engine:command(id,name,payload,now,true)
  if not ok then tell(err) else track=engine.track end
  return ok
end
local function sample(car)
  if not car then return end
  local p=car:getPosition()
  return {pos={p.x,p.y,p.z},speed=car:getVelocity():length()}
end
local function pendingVehicles()
  if not connected or not MPVehicleGE or not MPVehicleGE.getVehicles then return 0 end
  local count=0
  for _,entry in pairs(MPVehicleGE.getVehicles() or {}) do
    if entry.spawnQueue or entry.editQueue then count=count+1 end
  end
  return count
end
local function pitTeleport()
  local car,d=myCar(),getDriver(myID)
  if not (state.phase=='practice' and track and d and d.status=='active' and own(car)) then
    return tell('Доступно зарегистрированному пилоту на практике')
  end
  if d.pit or car:getVelocity():length()>.5 then return tell('Остановитесь и завершите обслуживание') end
  if pendingVehicles()>0 then return tell('Сначала загрузите машины из очереди BeamMP') end
  local box
  for _,b in ipairs(track.boxes) do if b.team==d.team then box=b;break end end
  if not box then return tell('У команды нет бокса') end
  local center=vec3(box.pos)
  for _,v in ipairs(getAllVehicles()) do
    if v:getID()~=car:getID() and (v:getPosition()-center):length()<5.5 then
      return tell('Бокс занят другой машиной')
    end
  end
  if (car:getPosition()-center):length()<.58 then return tell('Машина уже в боксе') end
  spawn.safeTeleport(car,center+vec3(0,0,.35),quatFromDir(vec3(box.dir),vec3(0,0,1)),nil,nil,false,false,false)
  tell('Бокс T'..d.team)
end
local function uiUpdate(car)
  if not visible then return end
  local ui={state=state,now=now,me=myID,mp=connected,online=not connected or (lastPacket~=nil and clock-lastPacket<4),
    track=track and track.name or '',limit=track and track.limit,level=level,guide=guide,editor=editor.info(),cinema=cinema,gates=showGates,heatMap=heatMap,
    message=mismatch or clock<expires and message or '', count=track and #track.grid or 0}
  if connected then
    ui.queue=pendingVehicles()
    if track then
      ui.stalls={}
      for _,box in ipairs(track.boxes) do ui.stalls[#ui.stalls+1]=box.team end
    end
    ui.ping=rtt and math.floor(rtt*1000+.5)
    ui.version=service.version
    if mismatch then ui.online=false end
  end
  if car and own(car) then
    ui.vehicle=physics.status(car:getID())
    ui.wheelVisual=wheelVisual
    ui.model=car:getJBeamFilename()
    ui.profile=editor.profile(car)
    ui.speed=math.floor(car:getVelocity():length()*3.6+0.5)
  end
  guihooks.trigger('GridCrewView',ui)
end
local function order(p)
  if p.cancel then return command('order',{cancel=true}) end
  local car=myCar()
  if not own(car) then return tell('Выберите свою машину') end
  local v=physics.status(car:getID())
  if not v.ready then return tell('Дождитесь диагностики автомобиля') end
  if p.repair=='full' then
    if not state.config.fullRepair then return tell('Организатор не разрешил полный ремонт') end
    if p.consent~=true then return tell('Подтвердите полный ремонт') end
    if not v.canFullRepair then return tell('Не удаётся сохранить топливо или состояние шин') end
  elseif p.repair=='body' then
    if not v.canBody then return tell('Наружные панели не распознаны') end
    if v.body==0 then
      return tell((v.bodyBroken or 0)>0 and 'Есть разрывы. Нужен полный ремонт' or 'Доступных вмятин нет')
    end
  end
  p.wing=nil
  if p.tires and not v.canTires and p.repair~='full' then return tell('Недоступна замена шин на этой машине') end
  if p.fuel and p.fuel~=0 then
    if not v.canFuel then return tell('Недоступна дозаправка') end
    p.space=math.max(0,v.capacity-v.fuel)
    if p.space<0.05 then
      if not (p.tires or (p.repair and p.repair~='none')) then return tell('Бак уже полон') end
      p.fuel=0
    else
      p.fuel=math.min(p.fuel,p.space)
    end
  end
  local profile=editor.profile(car) or {}
  p.profile={fuel=profile.fuel,jack=profile.jack,body=p.repair~='none' and v.bodyPoint or nil}
  if command('order',p) then tell(connected and 'Заказ отправлен' or 'Бригада получила заказ') end
end
function M.ui(a)
  if type(a)~='table' then return end
  local op,p=a.op,a.data or {}
  if op=='hide' then visible=false; edit=false; heatMap=false; editor.close(); return end
  visible=true
  if not level then return end
  elapsed=1
  if op=='show' then return
  elseif op=='retrySC' then command('sc',{retry=true})
  elseif op=='tab' then edit=p.name=='track'; if not edit and editor.camera then editor.close() end
  elseif op=='settings' then cinema=p.cinema==true; showGates=p.gates==true
  elseif op=='heatMap' then heatMap=p.on==true
  elseif op=='edit' then initialCircuit=nil; tell(editor.action(p,player()))
  elseif op=='profile' then tell(editor.point(myCar(),p))
  elseif op=='load' then
    initialCircuit=nil
    local t,err=editor.load(p.file)
    if not t then return tell(err) end
    if p.apply then command('track',t) else tell('Открыто в редакторе') end
  elseif op=='publish' then
    local t,err=raceModule.validateTrack(editor.track)
    if not t then return tell(err) end
    if command('track',t) then editor.close(); tell(connected and 'Трасса отправлена' or 'Трасса активна') end
  elseif op=='join' then
    local car=player()
    if not own(car) then return tell('Нужна своя машина') end
    if director.vehicle and director.vehicle()==car then return tell('Выберите гоночную машину') end
    local id=readID()
    if id=='' then return tell('Дождитесь появления машины в BeamMP') end
    if not connected then soloID=car:getID() end
    if command('join',{name=p.name or 'Пилот',team=p.team},id) then myID=id end
  elseif op=='syncCars' and connected then
    local car=myCar()
    if car and own(car) and (car:getVelocity():length()>.5 or physics.status(car:getID()).held) then
      return tell('Остановитесь и дождитесь завершения работ')
    end
    if not MPVehicleGE.applyQueuedEvents then return tell('Используйте очередь BeamMP') end
    MPVehicleGE.applyQueuedEvents()
    tell('Очередь BeamMP обработана')
  elseif op=='box' then pitTeleport()
  elseif op=='leave' then command('leave')
  elseif op=='order' then order(p)
  elseif op=='bots' and not connected and engine.phase~='race' then
    if not track then return tell('Выберите трассу') end
    if p.count==0 then bots.clear(engine); return tell('Соперники удалены') end
    local ok,err=bots.spawn(math.floor(math.max(1,math.min(11,p.count or 1))),track,engine,now)
    tell(ok and 'Соперники добавлены' or err)
  elseif op=='grid' then
    if state.phase=='race' or not track or not own(myCar()) then return tell('Расстановка доступна перед гонкой') end
    local d=getDriver(myID)
    local g=d and track.grid[d.grid]
    if not g then return tell('Зарегистрируйтесь и проверьте стартовые места') end
    local start=require('/lua/ge/extensions/gameplay/race/path')('GridCrew').startPositions:create('Grid')
    start:set(vec3(g.pos),quatFromDir(vec3(g.dir),vec3(0,0,1)))
    start:moveResetVehicleTo(myCar():getID(),false,true)
  elseif op=='preset' then
    local preset=service.defaults(p.series)
    preset.lift=state.config.lift
    preset.fullRepair,preset.fullTime=state.config.fullRepair,state.config.fullTime
    command('config',preset)
  elseif op=='config' or op=='control' or op=='choose' or op=='abort' or op=='flag' or op=='session' or op=='penalty' or op=='restart' then
    if op=='session' then
      if p.phase=='race' and track and #track.grid>0 and #track.grid<#state.drivers then return tell('Не хватает стартовых мест') end
      edit=false; editor.close()
    end
    command(op,p)
  end
end

local function report(car,d)
  local v=physics.status(car:getID())
  -- Send only a change of state. Drivers, including solo AI, never run
  -- another vehicle's blowout physics in response to a network message.
  if d and d.status=='active' and v.ready then
    local mask=v.burstMask or 0
    if mask~=(d.burstMask or 0) and (not connected or clock>=nextBurstReport) then
      if command('burst',{mask=mask,raceId=state.raceId},d.id) then nextBurstReport=clock+.5 end
    end
  end
  local pit=d and d.pit
  if not pit or pit.preview or reported[d.id]==pit.id then return end
  if now<pit.finish then
    local work=v.work
    if work and work.pitId==pit.id then
      local key=pit.id..'/'..work.fitted
      if reported[d.id]~=key and command('report',{partial=true,pitId=pit.id,fitted=work.fitted},d.id) then
        reported[d.id]=key
      end
    end
    return
  end
  local r=v.report
  if r and r.pitId==pit.id then
    if command('report',r,d.id) then reported[d.id]=pit.id end
  end
end
local function tick(dtReal,dtSim)
  local levelPath=getMissionFilename()
  if not levelPath or levelPath=='' then return end
  local key=(getCurrentLevelIdentifier() or ''):lower()
  if key=='' then return end
  local mp=network()
  if level~=key or mp~=connected then begin(key,mp) end
  clock=clock+dtReal
  elapsed=elapsed+dtReal
  local dt=connected and dtReal or dtSim
  -- Slew small corrections over multiple frames. An arriving packet must
  -- never restart a stride or move a hand backwards on a tightened nut.
  if connected and drift~=0 then
    local correction=math.max(-.14*dt,math.min(.14*dt,drift*math.min(1,dt*4)))
    dt,drift=dt+correction,drift-correction
  end
  now=now+dt
  if connected then
    if registered~=AddEventHandler then
      AddEventHandler('GridCrewState',incoming,'gridcrew_main')
      registered=AddEventHandler
    end
    if clock-helloAt>=3 and (not lastPacket or clock-lastPacket>2 or (not track and state.trackVersion>0)) then
      command('hello',{}); helloAt,syncAt=clock,clock
    elseif lastPacket and state.version and clock-syncAt>=5 and clock-lastPacket<2 and not mismatch then
      command('sync'); syncAt=clock
    end
    if mismatch or lastPacket and clock-lastPacket>4 then
      if not problem then physics.clear(); crew.clear(); director.clear(); problem=true end
      if elapsed>=0.2 then uiUpdate(myCar()); elapsed=0 end
      return
    end
    problem=nil
    if not hinted and lastPacket and clock>8 then
      hinted=true
      if not visible and ui_message then
        ui_message('GridCrew · Добавьте «GridCrew • Гонки» в редакторе приложений интерфейса BeamMP.',10,'gridcrew')
      end
    end
    if not myID or not getDriver(myID) then
      -- A client can reconnect with its camera on another car. Recover
      -- the one registered entry by owner and ignore stale DNF rows.
      myID=readID()
      if state.pid~=nil then
        for _,d in ipairs(state.drivers) do
          if not d.disconnected and tonumber(d.id:match('^(%d+)%-'))==state.pid then myID=d.id;break end
        end
      end
    end
  elseif not visible and not engine.track and not next(engine.drivers) then return
  else
    -- Load the matching built-in circuit when the GridCrew app is active.
    -- No automatic registration, session, or edits to a custom draft.
    if initialCircuit and visible and not edit and not engine.track and not next(engine.drivers)
        and clock>.8 and player() and player():isReady() then
      local file=initialCircuit
      initialCircuit=nil
      local t,err=editor.load(file)
      if t and command('track',t) then
        if file=='@daytona' then
          local preset=service.defaults('NASCAR')
          preset.lift=state.config.lift
          preset.fullRepair,preset.fullTime=state.config.fullRepair,state.config.fullTime
          command('config',preset)
        end
      elseif err then tell(err) end
    end
    local samples={solo=sample(myCar()),safety=director.sample()}
    bots.samples(samples)
    engine:tick(now,samples)
    state=engine:snapshot(now)
    state.admin=true
    bots.update(dt,track,engine,state,now,physics)
  end
  local car=myCar()
  local me=getDriver(myID)
  if own(car) then
    director.grid(car,me,state,track,now)
    if not me and visible then physics.update(car,nil,now,state.config) end
  end
  local leader=state.drivers[1] and carFor(state.drivers[1].id)
  director.safety(track,leader,state,now,connected,function(p) command('sc',p) end,carFor)
  director.camera(car,me,now,cinema and not edit and own(car),cinema and crew.panelView(me))
  guide=editor.draw(track,me,car,showGates,edit,state)
  local alive={}
  for _,d in ipairs(state.drivers) do
    local obj=carFor(d.id)
    if own(obj) then
      alive[obj:getID()]=true
      physics.update(obj,d,now,state.config,laneLimit(obj,d))
      report(obj,d)
    end
  end
  for id in pairs(seen) do if not alive[id] then physics.remove(id) end end
  seen=alive
  if elapsed>=0.1 then uiUpdate(car); elapsed=0 end
  renderDt=dt
end
-- BeamNG advances the suspension and tyres between onUpdate and onPreRender.
-- Sample the final node positions in the same frame as the vehicle renderer.
local function present(dt)
  -- One crew belongs to a physical team stall, even with two orders.
  -- Running service wins, then the earliest approach, then a resting team.
  local boxes,teams,headcount={},{},0
  if track and state.phase~='lobby' then
    for _,box in ipairs(track.boxes) do boxes[box.team]=box end
    for _,d in ipairs(state.drivers) do
      if not d.disconnected and boxes[d.team] and (d.status=='active' or d.status=='finished') then
        local p=d.pit
        local rank=(not p or d.waiting or (not p.preview and now>=p.finish)) and 0 or not p.preview and 3 or d.inPit and 2 or 1
        local current=teams[d.team]
        if not current or rank>current.rank or (rank==current.rank and rank>0 and p.start<current.start) then
          if not current then headcount=headcount+(state.config.crew or 7) end
          teams[d.team]={driver=d,rank=rank,start=p and p.start}
        end
      end
    end
  end
  crew.beginFrame(dt,headcount,boxes)
  if state.sc then
    local paceCar=connected and carFor(state.sc) or not connected and director.vehicle()
    if paceCar then crew.pace(paceCar,state,now) end
  end
  wheelVisual=nil
  -- Standings are reordered on every timing split. Draw in fixed stall
  -- order so an overtake cannot reverse the right of way in the pit lane.
  -- Mechanics on duty get space before those waiting along the wall.
  if headcount>0 then
    for rank=3,0,-1 do
      for _,box in ipairs(track.boxes) do
        local team=teams[box.team]
        if team and team.rank==rank then
          local d=team.driver
          local obj=carFor(d.id)
          if obj then
            if rank>0 then
              d.pit.box=box
              local points=d.pit.order.profile or (not connected and editor.profile(obj)) or {}
              crew.draw(obj,d,now,state.config,points)
            else crew.wait(obj,d,now,state.config,box) end
          end
        end
      end
    end
  end
  for _,d in ipairs(state.drivers) do
    local obj=carFor(d.id)
    if obj and not d.disconnected then
      local inspect=heatMap and d.id==myID and own(obj)
      if inspect or d.fit or (d.pit and d.pit.tireStart) or (own(obj) and physics.status(obj:getID()).mounted) then
        local shown=crew.mounted(obj,d,now,own(obj) and physics.status(obj:getID()),inspect)
        if d.id==myID then wheelVisual=shown end
      end
    end
  end
  crew.endFrame()
end
local retry=0
function M.onPreRender()
  if not renderDt or not level or problem or retry>0 then return end
  local dt=renderDt
  renderDt=nil
  local ok,err=xpcall(function() present(dt) end,debug.traceback)
  if not ok then
    log('E','GridCrew.render',tostring(err))
    pcall(crew.clear); pcall(physics.clear); pcall(director.clear)
    retry=2
    guihooks.trigger('GridCrewFailure',tostring(err))
  end
end
function M.onUpdate(dtReal,dtSim)
  renderDt=nil
  if retry>0 then retry=retry-dtReal; return end
  local ok,why=xpcall(function() tick(dtReal,dtSim or dtReal) end,debug.traceback)
  if not ok then
    log('E','GridCrew',tostring(why))
    pcall(physics.clear); pcall(crew.clear); pcall(director.clear)
    retry=2
    guihooks.trigger('GridCrewFailure',tostring(why))
  end
end
function M.onVehicleDestroyed(id)
  physics.remove(id)
  if not connected and soloID==id and engine then
    engine:remove('solo',now)
    soloID=nil
  end
end
function M.onVehicleResetted(id)
  for k,entry in pairs(lane) do if entry.id==id then lane[k]=nil end end
  if not connected and engine and id==soloID then engine:reset('solo',now) end
end
function M.onClientEndMission() stop() end
function M.onExtensionUnloaded()
  stop()
end
M.receiveVehicle=physics.receiveVehicle
return M
