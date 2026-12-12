-- Same preset as launch/gridcrewTry.lua. Disposable isolated profile only.
local updateWidget,stage,stamp=M.onPreRender,0,0
local function runWidget(dt)
  local car=player()
  if not (level=='hirochi_raceway' and car and car:isReady()) then return end
  stamp=stamp+dt
  local function snap(id)
    screenshot.doScreenshot(nil,nil,'screenshots/gc_widget_'..id,'jpg')
    log('I','gcWidget',id..' '..stamp)
    stage=stage+1
  end
  if stamp>70 then error('widget timeout') end
  if stage==0 and stamp>7.5 then
    assert(visible and state.phase=='practice')
    local d,v=state.drivers[1],physics.status(car:getID())
    assert(d.team==3 and d.inPit and v.limiter==track.limit and not v.held)
    snap('ready')
  elseif stage==1 and stamp>8.3 then
    M.ui({op='config',data={tireTime=12,fuelRate=1,lift=true}})
    M.ui({op='order',data={tires=true,compound='Soft',fuel=10}})
    stage=2
  elseif stage==2 and stamp>13.3 then snap('work')
  elseif stage==3 and stamp>27 then
    local d,v=state.drivers[1],physics.status(car:getID())
    assert(d.stops==1 and not v.held and v.limiter==track.limit and v.mounted and wheelVisual)
    for i=1,4 do assert(d.fit[i]=='Soft' and v.tires[i].fitted) end
    snap('complete')
  elseif stage==4 and stamp>28.5 then
    M.ui({op='order',data={tires=true,compound='Hard'}})
    stage=5
  elseif stage==5 then
    local d=state.drivers[1]
    if d.pit and not d.pit.preview and now>d.pit.wheels[1].fitAt+.34 then
      M.ui({op='abort',data={pitId=d.pit.id}})
      stage=6
    end
  elseif stage==6 and stamp>41.5 then
    local d,v=state.drivers[1],physics.status(car:getID())
    assert(d.stops==1 and d.inPit and not v.held and v.limiter==track.limit and v.mounted and wheelVisual)
    for i=1,4 do
      local compound=i==2 and 'Hard' or 'Soft'
      assert(v.tires[i].compound==compound and d.fit[i]==compound)
    end
    log('I','gcWidget','Interrupted '..jsonEncode(d)..' '..jsonEncode(v))
    snap('partial')
  elseif stage==7 and stamp>42.5 then stop();shutdown(0) end
end
function M.onPreRender(dt,sim)
  updateWidget(dt,sim)
  local ok,err=xpcall(function() runWidget(sim or dt) end,debug.traceback)
  if not ok then log('E','gcWidget',err);stop();shutdown(1) end
end
