-- Test a user car at the stalls, then a rolling NASCAR start with an ETK AI.
local original,t,stage,last=M.onUpdate,0,0,0
local function run(dt)
  if level~='smallgrid' or not player() or not player():isReady() then return end
  t=t+math.min(.1,dt)
  if t>283 then log('E','gcOval','Timeout '..jsonEncode(state)); stop(); shutdown(1);return end
  if t<3 then return end
  local car=player()
  if stage==0 then
    M.ui({op='load',data={file='@oval',apply=true}})
    M.ui({op='preset',data={series='NASCAR'}})
    M.ui({op='config',data={lift=true,laps=2,tireTime=11,mandatory=1,rolling=true}})
    M.ui({op='join',data={team=3,name='Vortex'}})
    local p=track.boxes[3].pos
    spawn.safeTeleport(car,vec3(p[1],p[2],.4),quatFromDir(vec3(1,0,0),vec3(0,0,1)),nil,nil,false,false,true)
    log('I','gcOval','MODEL '..car:getJBeamFilename())
    M.ui({op='session',data={phase='practice'}})
    if ui_visibility then ui_visibility.set(false) end
    stage=1
  elseif stage==1 and t>6 and physics.status(soloID).ready then
    log('I','gcOval','BEFORE '..jsonEncode(physics.status(soloID)))
    M.ui({op='settings',data={cinema=true,gates=true}})
    local v=physics.status(soloID)
    if v.canFuel then
      car:queueLuaCommand("for _,tank in pairs(energyStorage.getStorages()) do if tank.type=='fuelTank' then tank:setRemainingVolume(6) end end")
    end
    stage=2
  elseif stage==2 and t>8 then
    local v=physics.status(soloID)
    M.ui({op='order',data={tires=v.canTires,wheelMask=10,compound='Hard',fuel=v.canFuel and 6 or 0,repair='none'}})
    stage=3
  elseif stage==3 and t>12.2 then
    screenshot.doScreenshot(nil,nil,'screenshots/gc_oval_car','jpg')
    log('I','gcOval','DURING '..jsonEncode(physics.status(soloID)))
    stage=4
  elseif stage==4 and t>25 then
    local v=physics.status(soloID)
    log('I','gcOval','AFTER '..jsonEncode(state.drivers[1])..' '..jsonEncode(v))
    assert(state.drivers[1].stops==1 and v.fuel>11.8 and not v.held and v.limiter==track.limit and v.mounted)
    for i,w in ipairs(v.tires) do assert(w.compound==(i%2==0 and 'Hard' or 'Medium')) end
    if M.carOnly then stop(); shutdown(0); return end
    M.ui({op='session',data={phase='finished'}})
    engine:remove('solo',now)
    spawn.safeTeleport(car,vec3(0,0,.4),quatFromDir(vec3(1,0,0),vec3(0,0,1)),nil,nil,false,false,true)
    M.ui({op='bots',data={count=1}})
    M.ui({op='session',data={phase='race'}})
    commands.setFreeCamera()
    local pos=vec3(0,-153,54)
    local q=quatFromDir(vec3(0,-67,0)-pos,vec3(0,0,1))
    core_camera.setPosRot(0,pos.x,pos.y,pos.z,q.x,q.y,q.z,q.w)
    stage=5
  elseif stage==5 and state.phase=='finished' then
    log('I','gcOval','RESULT '..jsonEncode(state))
    local d=state.drivers[1]
    assert(d and d.lap==2 and d.stops==1 and d.penalty==0)
    stop(); shutdown(0)
  elseif stage==5 and t>last+1 then
    last=t
    local d=state.drivers[1]
    local bot=bots.get(d.id)
    if bot then
      local p=bot:getPosition()
      log('I','gcOval',string.format('%.1f (%.1f,%.1f) v%.1f %s gate%d lap%d stops%d penalty%d %s',t,p.x,p.y,bot:getVelocity():length(),state.rollingStart and 'rolling' or state.flag,d.nextGate,d.lap,d.stops,d.penalty,d.inPit and 'pit' or 'road'))
    end
  end
end
function M.onUpdate(dt,sim)
  original(dt,sim)
  local ok,err=xpcall(function() run(sim or dt) end,debug.traceback)
  if not ok then log('E','gcOval',err); shutdown(1) end
end
