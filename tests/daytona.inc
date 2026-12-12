-- Disposable Daytona profile. Exercise a side change with a real wall
-- and a real chassis. Optional ETK config uses the Wheel Damage part.
local draw,t,stage,goal,done=M.onPreRender,0,0
local ext,carName,ordered,shot,left=false,'',nil,{},99
local function marker(s) log('I','gcDaytona',s) end
local function photo(name,pos)
  if shot[name] then return end
  shot[name]=true
  if pos then
    local q=quatFromDir(goal+vec3(0,0,.61)-pos,vec3(0,0,1))
    core_camera.setPosRot(0,pos.x,pos.y,pos.z,q.x,q.y,q.z,q.w)
  end
  screenshot.doScreenshot(nil,nil,'screenshots/gc_daytest_'..carName..'_'..name,'jpg')
end
local inspectPose=crew.poseProbe
function crew.poseProbe(frame,c,id,pose,...)
  inspectPose(frame,c,id,pose,...)
  if goal then left=math.min(left,pose.pos.y-(goal.y-4)) end
end
local function run(dt)
  local car=player()
  if not (level=='daytonaspeedway' and car and car:isReady()) then return end
  t=t+dt
  if t<3 then return end
  if t>48 then error('Daytona timeout '..stage..' '..tostring(message)) end
  local p=car:getPosition()
  if stage==0 then
    carName=car:getJBeamFilename()
    ext=carName=='etkc'
    M.ui({op='load',data={file='@daytona',apply=true}})
    M.ui({op='join',data={team=3}})
    M.ui({op='preset',data={series='NASCAR'}})
    M.ui({op='config',data={tireTime=13,lift=true,fuelRate=2}})
    M.ui({op='session',data={phase='practice'}})
    goal=vec3(track.boxes[3].pos)
    car:queueLuaCommand("input.event('parkingbrake',1,1); for _,tank in pairs(energyStorage.getStorages()) do if tank.type=='fuelTank' then tank:setRemainingVolume(10) end end")
    commands.setFreeCamera()
    showGates=false
    if ui_visibility then ui_visibility.set(false) end
    marker('SPAWN '..carName..' '..tostring(p))
    stage=1
    return
  end
  local d,v=state.drivers[1],physics.status(car:getID())
  if stage==1 and t>4.5 then
    marker('BEFORE '..jsonEncode({fuel=v.fuel,limiter=v.limiter,external=v.externalTires}))
    assert(math.abs(v.fuel-10)<.2)
    M.ui({op='box'})
    stage=2
  elseif stage==2 and t>6.5 then
    marker('BOX '..tostring(p)..' '..jsonEncode({inPit=d.inPit,limit=v.limiter,ext=v.externalTires,fuel=v.fuel}))
    assert(d.inPit and v.limiter==88 and math.abs(v.fuel-10)<.2 and p:distance(goal)<.65)
    if ext then
      assert(v.externalTires,'missing optional wheel controller')
      car:queueLuaCommand([[
        local wd=controller.getController('wheeldamage')
        for k,w in pairs(wheels.wheels) do
          local d={}
          for _,id in pairs(w.treadNodes) do d[id]=37 end
          wd.setWheelDamage(k,d)
        end
      ]])
    end
    photo('idle',goal+vec3(.11,-1,10.6))
    stage=3
  elseif stage==3 and t>8 then
    marker('START '..jsonEncode(v.tires))
    if ext then for _,wheel in ipairs(v.tires) do assert(wheel.wear>.36) end end
    M.ui({op='order',data={tires=true,compound='Soft',fuel=9,wheelMask=ext and 5 or 15}})
    ordered=t
    stage=4
  elseif stage==4 then
    local u=t-ordered
    if u>4.9 then photo('first',goal+vec3(-4.3,6.6,2.52)) end
    if u>6.1 then photo('kneel') end
    if u>10.9 then photo('side',goal+vec3(-1.3,-1.7,10.9)) end
    if u>12.01 then photo('top') end
    if d.stops==1 and not d.pit then done,stage=t,5 end
  elseif stage==5 and t>done+3.45 then
    photo('return',goal+vec3(.11,-1,10.6))
    marker('RESULT '..jsonEncode({model=carName,external=v.externalTires or false,limiter=v.limiter,stops=d.stops,fuel=v.fuel,
      fit=d.fit,report=v.report,held=v.held,tires=v.tires,left=left,offset=p:distance(goal)}))
    crew.measureSpacing('gcDaytona')
    assert(v.report and v.report.ok and not v.held and math.abs(v.fuel-19)<.24)
    assert(v.mounted and d.fit[1]=='Soft' and d.fit[3]=='Soft' and left>.218)
    if ext then
      assert(d.fit[2]=='' and d.fit[4]=='')
      for i,w in ipairs(v.tires) do
        if i%2==0 then assert(w.wear>.36) else assert(w.wear<.05) end
      end
    end
    stage=6
  elseif stage==6 and t>done+4 then
    marker('OK')
    stop();shutdown(0)
  end
end
function M.onPreRender(dt,sim)
  draw(dt,sim)
  local ok,err=xpcall(function() run(sim or dt) end,debug.traceback)
  if not ok then log('E','gcDaytona',err);stop();shutdown(1) end
end
