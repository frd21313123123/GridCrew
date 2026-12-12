-- Disposable profile only. Use the actual GE service, vehicle VM and renderer.
local savedUpdate=M.onPreRender
local stamp,stage,spent,frames,peak=0,0,0,0,0
local hi,lo,lifted=0,0,0
local across,late
local savedBots=bots.update
local function run(dt)
  if not level or level~='hirochi_raceway' or not player() or not player():isReady() then return end
  stamp=stamp+dt
  if stamp<3 then return end
  if stage==0 then
    if ui_visibility then ui_visibility.set(false) end
    M.ui({op='load',data={file='@demo',apply=true}})
    M.ui({op='join',data={team=3,name='T3'}})
    if M.fullField then M.ui({op='preset',data={series='F1'}}) end
    if M.cupField then M.ui({op='preset',data={series='NASCAR'}}) end
    M.ui({op='config',data={tireTime=11,rolling=false,laps=1,lift=true}})
    -- Spawn test cars in their stalls. Stop their driving AI for the pit test.
    local previous=track.grid
    track.grid={track.boxes[3],track.boxes[1],track.boxes[2]}
    for i=4,12 do track.grid[i]=track.boxes[i] end
    bots.update=function() end
    M.ui({op='bots',data={count=11}})
    M.ui({op='session',data={phase='practice'}})
    track.grid=previous
    stage=1
  elseif stage==1 and stamp>11 then
    for id,d in pairs(engine.drivers) do
      log('I','gcField',id..' '..tostring(d.inPit)..' '..jsonEncode(d.prev))
      assert(engine:command(id,'order',{tires=true,compound='Hard'},now))
    end
    commands.setFreeCamera()
    local pos=vec3(-441,337,31)
    local q=quatFromDir(vec3(-429,337,25)-pos,vec3(0,0,1))
    core_camera.setPosRot(0,pos.x,pos.y,pos.z,q.x,q.y,q.z,q.w)
    stage=2
  elseif stage==2 then
    local n=0
    for _,d in ipairs(state.drivers) do
      if d.pit and not d.pit.preview then n=n+1 end
    end
    if n>peak then peak=n end
    if stamp>14 and stamp<22 then
      hi=math.max(hi,crew.detailCount)
      lo=math.max(lo,crew.lodCount)
      lifted=math.max(lifted,crew.liftCount)
      frames=frames+1;spent=spent+dt
      if stamp>17 and not across then
        screenshot.doScreenshot(nil,nil,'screenshots/gc_12_mid','jpg')
        across=true
      elseif stamp>20.5 and not late then
        screenshot.doScreenshot(nil,nil,'screenshots/gc_12_late','jpg')
        late=true
      end
    elseif stamp>28 then
      local success=0
      for _,d in ipairs(state.drivers) do if d.stops>0 then success=success+1 end end
      crew.measureSpacing('gcField')
      log('I','gcField',string.format('clients=%d peak=%d completed=%d fps=%.2f series=%s',#state.drivers,peak,success,frames/math.max(.1,spent),state.config.series))
      log('I','gcField',string.format('geometry near=%d simplified=%d elevated=%d',hi,lo,lifted))
      local complete=0
      for _,d in ipairs(state.drivers) do
        if d.fit and table.concat(d.fit,',')=='Hard,Hard,Hard,Hard' then complete=complete+1 end
      end
      log('I','gcField',string.format('waiting=%d cars=%d mounted=%d distant=%d',crew.detailCount+crew.lodCount,complete,crew.allWheels,crew.roadCount))
      if complete~=12 or crew.allWheels~=48 or crew.detailCount+crew.lodCount~=12*state.config.crew then
        log('E','gcField','Incomplete after release');stop();shutdown(1);return
      end
      if peak~=12 or success~=12 then log('E','gcField','Incomplete'); stop(); shutdown(1);return end
      if M.pitsOnly then stop(); shutdown(0); return end
      commands.setGameCamera()
      M.ui({op='session',data={phase='finished'}})
      M.ui({op='bots',data={count=0}})
      engine:remove('solo',now)
      bots.update=savedBots
      stage=3
    end
  elseif stage==3 and stamp>32 then
    M.ui({op='bots',data={count=1}})
    M.ui({op='session',data={phase='race'}})
    stage=4
  elseif stage==4 and stamp>36 then
    local d=state.drivers[1]
    if d and d.nextGate~=M.labGate then
      log('I','gcField','GATE '..d.nextGate..' '..d.status..' '..d.lap)
      M.labGate=d.nextGate
    end
    if state.phase~='finished' and stamp<210 then return end
    log('I','gcField','LAP '..jsonEncode(state))
    stop()
    shutdown(0)
  end
end
function M.onPreRender(dt,sim)
  savedUpdate(dt,sim)
  local ok,err=xpcall(function() run(dt) end,debug.traceback)
  if not ok then log('E','gcField',err); shutdown(1) end
end
