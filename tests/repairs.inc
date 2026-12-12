-- This simulated damage is injected only in the isolated Hirochi test profile.
local original,t,stage=M.onPreRender,0,0
local position,up,forward,fuel,wear,base
local idx,nextShot,slow=2000,0,false
local hammerIdx=3000
local grip
local err={hammer=0,gun=0,paddle=0}
local counts={hammer=0,gun=0,paddle=0}
local function measure(part,distance)
  counts[part]=counts[part]+1
  err[part]=math.max(err[part],distance)
end
crew.probe=function(name,p,c,q)
  if c.preview then return end
  assert(name~='wing')
  if name:match('^glove') then
    local left=name:match('Left$')
    local palm=p+q*vec3(0,.032,-.083)
    if not left then grip=palm end
  elseif name=='hammer' or name=='paddle' or name=='gun' then
    if grip then measure(name,(p-grip):length()) end
  end
end
if M.clip then
  crew.sfx=function(clock,name,vol,pitch,pos)
    local panel=stage==5 or stage==6
    if not panel and stage~=7 and stage~=71 and stage~=8 then return end
    local v=pos-core_camera.getPosition()
    local pan=v:dot(core_camera.getForward():cross(vec3(0,0,1)))/math.max(.001,v:length())
    log('I','gcMix',string.format('%d %.5f %s %.4f %.5f %.3f %.3f',panel and 5 or 4,clock,name,vol,pitch,v:length(),pan))
  end
end
local damage=[[
local wing,body=0,0
for _,b in pairs(v.data.beams) do
  local part=string.lower(b.partOrigin or (b.partPath or ''):match('[^/]+$') or '')
  if (b.beamType or 0)==0 and not b.wheelID and not b.precompressionRange and (b.beamPrecompression or 1)==1 and
     obj:getOriginalNodePositionRelative(b.id1):distance(obj:getOriginalNodePositionRelative(b.id2))>.13 then
    if part:find('spoiler') or part:find('_wing') or part:find('bigwing') or part:find('rearwing') then
      obj:breakBeam(b.cid)
      wing=wing+1
    elseif body<8 and (part:find('bumper') or part:find('fender')) and not part:find('support') then
      local len=obj:getBeamRestLength(b.cid)
      obj:setBeamLength(b.cid,len*.967)
      body=body+1
    end
  end
end
log('I','gcRepair','Controlled damage to wing and panels '..wing..' '..body)
]]
local function run(dt)
  if level~='hirochi_raceway' or not player() or not player():isReady() then return end
  t=t+math.min(.1,dt)
  if t<3 then return end
  if t>99 then error('Timeout') end
  local car=player()
  local panel=stage==5 or stage==6
  if M.clip and (panel or stage==7 or stage==71 or stage==8) then
    local pit=state.drivers[1].pit
    local time=pit and now-pit.start or 0
    local first,last=panel and 2.71 or 9.64,panel and 6.46 or 16.57
    local film=time>first-.19 and time<last+.18
    if slow~=film then
      slow=film
      simTimeAuthority.setInstant(slow and .25 or 1)
    end
    if time>first and time<last and time>=nextShot then
      local name='gc_movie_'..(panel and hammerIdx or idx)
      screenshot.doScreenshot(nil,nil,'screenshots/'..name,'jpg')
      log('I','gcFilm',string.format('%s %d %.5f',name,panel and 6 or 5,time))
      if panel then hammerIdx=hammerIdx+1 else idx=idx+1 end
      nextShot=(math.floor(time*24)+1)/24
    end
  end
  local function record(k)
    local v=physics.status(soloID)
    log('I','gcRepair',k..' '..jsonEncode(v))
    log('I','gcRepair','DIRECTION '..k..' '..tostring(car:getDirectionVector()))
    return v
  end
  if stage==0 then
    log('I','gcRepair','MODEL '..car:getJBeamFilename())
    M.ui({op='load',data={file='@demo',apply=true}})
    M.ui({op='join',data={team=3,name='Test'}})
    M.ui({op='config',data={tireTime=9,fullRepair=true,repairTime=6,fullTime=15,lift=true}})
    M.ui({op='session',data={phase='practice'}})
    M.ui({op='settings',data={cinema=true}})
    if ui_visibility then ui_visibility.set(false) end
    car:queueLuaCommand("for _,tank in pairs(energyStorage.getStorages()) do if tank.type=='fuelTank' then tank:setRemainingVolume(9) end end")
    stage=1
  elseif stage==1 and t>6 then
    base=record('FRESH')
    M.ui({op='order',data={tires=true,compound='Hard',fuel=6,repair='none'}})
    stage=2
  elseif stage==2 and t>11 then
    screenshot.doScreenshot(nil,nil,'screenshots/gc_repair_fuel','jpg')
    stage=3
  elseif stage==3 and t>20 then
    local v=record('WHEELS')
    assert(v.compound=='Hard' and v.fuel>base.fuel+5.88 and not v.held)
    car:queueLuaCommand(damage)
    stage=4
  elseif stage==4 and t>23 then
    local v=record('DAMAGED')
    assert(v.wingBroken)
    M.ui({op='order',data={repair='body'}})
    stage=5
  elseif stage==5 and t>27 then
    screenshot.doScreenshot(nil,nil,'screenshots/gc_repair_hammer','jpg')
    stage=6
  elseif stage==6 and t>34.2 then
    local v=record('PARTIAL')
    assert(v.wingBroken and not v.held)
    position,up,forward=vec3(car:getPosition()),vec3(car:getDirectionVectorUp()):normalized(),vec3(car:getDirectionVector()):normalized()
    log('I','gcRepair','BEFORE '..tostring(forward)..' '..tostring(quat(car:getRotation())))
    fuel,wear=v.fuel,v.wear
    nextShot=0
    M.ui({op='order',data={repair='full',consent=true}})
    stage=7
  elseif stage==7 and t>45 then
    if not M.clip then screenshot.doScreenshot(nil,nil,'screenshots/gc_repair_panel','jpg') end
    stage=71
  elseif stage==71 and t>48 then
    if not M.clip then screenshot.doScreenshot(nil,nil,'screenshots/gc_repair_fit','jpg') end
    stage=8
  elseif stage==8 and t>57 then
    local v=record('FULL')
    log('I','gcRepair','GRIPS '..jsonEncode({samples=counts,maxError=err}))
    local d=state.drivers[1]
    local diff=(position-car:getPosition()):length()
    local facing=vec3(car:getDirectionVector()):normalized()
    log('I','gcRepair','AFTER '..tostring(facing)..' '..tostring(quat(car:getRotation())))
    log('I','gcRepair',string.format('offset %.5f up %.6f heading %.6f fuelDelta %.5f wearDelta %.8f stops %d penalty %d',diff,up:dot(vec3(car:getDirectionVectorUp()):normalized()),forward:dot(facing),v.fuel-fuel,v.wear-wear,d.stops,d.penalty))
    assert(v.compound=='Hard' and not v.held and not v.wingBroken and d.stops==3)
    assert(diff<.12 and forward:dot(facing)>.999 and math.abs(v.fuel-fuel)<.17 and math.abs(v.wear-wear)<.001)
    M.ui({op='session',data={phase='finished'}})
    M.ui({op='config',data={rolling=false}})
    M.ui({op='session',data={phase='race'}})
    stage=81
  elseif stage==81 and t>63.5 then
    M.ui({op='flag',data={flag='SC'}})
    stage=9
  elseif stage==9 and t>74 then
    log('I','gcRepair','SC '..jsonEncode(director.sample())..' '..state.flag)
    M.ui({op='flag',data={flag='red'}})
    stage=10
  elseif stage==10 and t>76 then
    assert(director.sample() and state.flag=='red' and state.control.mode=='inLap')
    M.ui({op='restart',data={}})
    assert(engine.restarting)
    log('I','gcRepair','RESTART '..jsonEncode(engine:snapshot(now)))
    stop(); shutdown(0)
  end
end
function M.onPreRender(dt,sim)
  grip=nil
  original(dt,sim)
  local ok,err=xpcall(function() run(sim or dt) end,debug.traceback)
  if not ok then log('E','gcRepair',err); shutdown(1) end
end
