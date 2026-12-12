-- Exercise the real physics controls, wheel transforms and vehicle meshes.
-- Compiled into a disposable local test profile only.
local original,t,stage=M.onPreRender,0,0
local up=vec3(0,0,1)
local limit=M.kmh or 60
local origin,f,x,stageAt,logAt,roadAt,exitAt
local mounts={}
local maxErr,skew,spin,steer=0,0,0,0
local maxK,sum,n=0,0,0
local length=limit/3.6*12
local ax,old
local function marker(value)
  log('I','gcRoad',value)
end
local function snap(s)
  screenshot.doScreenshot(nil,nil,'screenshots/gc_road_'..s,'jpg')
end
local function show(id)
  stage,stageAt=id,t
  marker('STEP '..id..' '..t)
end
local function roadControls(car)
  car:queueLuaCommand([[input.event('steering',0,FILTER_DIRECT)
    input.event('parkingbrake',0,FILTER_DIRECT)
    input.event('brake',0,FILTER_DIRECT)
    input.event('throttle',1,FILTER_DIRECT)]])
end
local function alpha(car)
  local v=core_vehicle_manager.getVehicleData(car:getID()).vdata
  local info={}
  for k,fb in pairs(v.flexbodies) do
    if fb.mesh:find('^wheel_') or fb.mesh:find('^tire_') or fb.mesh:find('_rim_') or fb.mesh:find('_tire_') then
      info[#info+1]=fb.mesh..'='..car:getMeshAlpha(fb.mesh)
    end
  end
  return table.concat(info,',')
end
crew.probe=function(name,p,c,q)
  if c.mounted then
    assert(name=='wheel' and not mounts[c.corner])
    mounts[c.corner]={p=p,ax=q*vec3(1,0,0),z=q*up}
  end
end
local function run(dt)
  local car=player()
  if not (level and car and car:isReady()) then return end
  t=t+math.min(.1,dt)
  if t<2.8 then return end
  if t>76 then error('road timeout') end
  local p=vec3(car:getPosition())
  local speed=car:getVelocity():length()*3.6
  if stage==0 then
    f=vec3(car:getDirectionVector())
    f=vec3(f.x,f.y,0):normalized()
    x=f:cross(up)
    origin=p
    local function g(d)
      local pt=p+f*d
      return {team=3,dir={f.x,f.y,0},pos={pt.x,pt.y,pt.z},width=85}
    end
    local tr={level=level,version=1,name='GridCrew test',width=100,limit=limit,
      gates={g(length+250),g(length+500)},pitIn=g(-15),pitOut=g(length),boxes={g(0)}}
    assert(command('track',tr))
    M.ui({op='join',data={team=3,name='Road'}})
    M.ui({op='session',data={phase='practice'}})
    M.ui({op='config',data={tireTime=9,lift=true}})
    showGates=false
    commands.setFreeCamera()
    if ui_visibility then ui_visibility.set(false) end
    logAt=0
    marker('MODEL '..car:getJBeamFilename()..' '..alpha(car))
    show(1)
    return
  end
  local d,v=state.drivers[1],physics.status(car:getID())
  local a=t-stageAt
  local s=(p-origin):dot(f)
  local side=vec3(car:getDirectionVector()):cross(up)
  local target=p+up*.43
  local eye=p-side*5.64+f*2.9+up*1.41
  if stage==3 then
    target=p+f*1.16+up*.322-side*.653
    eye=p-side*2.75+f*1.76+up*.628
  elseif stage>=6 then
    eye=p-side*5.5+f*.23+up*.753
  end
  local q=quatFromDir(target-eye,up)
  core_camera.setPosRot(0,eye.x,eye.y,eye.z,q.x,q.y,q.z,q.w)
  if mounts[1] then
    local vdata=core_vehicle_manager.getVehicleData(car:getID()).vdata
    for i=0,3 do
      local w=vdata.wheels[i]
      local corner=({FL=1,FR=2,RL=3,RR=4})[w.name]
      local h=mounts[corner]
      if h then
        local a=vec3(car:getNodePosition(w.node1))
        local b=vec3(car:getNodePosition(w.node2))
        local dir=(b-a):normalized()
        local hub=p+(a+b)*.5+dir*(w.wheelOffset or 0)
        maxErr=math.max(maxErr,(hub-h.p):length())
        skew=math.max(skew,1-math.abs(dir:dot(h.ax)))
      end
    end
    local m=mounts[1]
    if stage==3 and ax then steer=math.max(steer,math.acos(math.min(1,math.abs(ax:dot(m.ax))))) end
    if stage>=6 then
      if old then spin=spin+math.acos(math.min(1,math.max(-1,old:dot(m.z)))) end
      old=m.z
    end
  end
  if stage==1 and a>1.3 then
    marker('IN '..jsonEncode(v))
    assert(v.limiter==limit and d.inPit)
    snap('before')
    M.ui({op='order',data={tires=true,compound='Soft',wheelMask=5}})
    show(2)
  elseif stage==2 and d.stops==1 and not d.pit then
    marker('LEFT '..jsonEncode(d)..' '..alpha(car))
    assert(d.fit[1]=='Soft' and d.fit[2]=='' and d.fit[3]=='Soft' and d.fit[4]=='')
    assert(mounts[1] and not mounts[2] and mounts[3] and not mounts[4])
    ax=mounts[1].ax
    car:queueLuaCommand("input.event('steering',.92,FILTER_DIRECT)")
    show(3)
  elseif stage==3 and a>2.65 then
    snap('turn')
    marker('TURN '..steer..' '..alpha(car))
    car:queueLuaCommand("input.event('steering',0,FILTER_DIRECT)")
    show(4)
  elseif stage==4 and a>1.55 then
    M.ui({op='order',data={tires=true,compound='Hard',wheelMask=10}})
    show(5)
  elseif stage==5 and d.stops==2 and not d.pit then
    marker('SET '..jsonEncode(d)..' '..alpha(car))
    assert(d.fit[2]=='Hard' and d.fit[4]=='Hard' and d.fit[1]=='Soft' and d.fit[3]=='Soft')
    show(6)
  elseif stage==6 and a>3 then
    snap('depart')
    roadControls(car)
    roadAt=t
    show(7)
  elseif stage>=7 then
    if not d.inPit and not exitAt then
      exitAt=t
      marker('OUT '..s..' '..speed..' '..alpha(car))
      snap('exit')
    end
    if d.inPit then
      maxK=math.max(maxK,speed)
      if s>length*.56 then sum,n=sum+speed,n+1 end
      assert(v.limiter==limit)
    end
    assert(#mounts==4,'lost wheels '..tostring(wheelVisual))
    if t>=logAt then
      logAt=t+.35
      marker(string.format('K %.3f %.3f %.3f %s %s %.3f %.3f',t-roadAt,s,speed,tostring(v.limiter),tostring(d.inPit),spin,v.wear))
      car:queueLuaCommand([[local e=electrics.values; log('I','gcInput',table.concat({input.throttle or -1,e.throttle or -1,e.throttleOverride or -1,e.brakeOverride or -1,e.gear or '-',e.parkingbrake or -1},','))]])
    end
    if stage==7 and s>length*.5 then
      snap('rolling')
      show(8)
    end
    if stage==8 and exitAt and t-exitAt>2.2 then
      local result={limit=limit,peak=maxK,mean=sum/math.max(1,n),after=speed,spin=spin,steering=math.deg(steer),
        err=maxErr,skew=skew,model=car:getJBeamFilename(),meters=s,wear=v.wear}
      marker('SUMMARY '..jsonEncode(result))
      snap('free')
      assert(not v.limiter and speed>limit+7 and maxK<=limit+1.9 and n>0 and result.mean>limit-3)
      assert(spin>60 and steer>.1 and maxErr<.002 and skew<.0001)
      show(9)
    elseif stage==9 and a>1 then
      stop()
      marker('RESTORE '..alpha(car))
      shutdown(0)
    end
  end
end
function M.onPreRender(dt,sim)
  mounts={}
  original(dt,sim)
  local ok,err=xpcall(function() run(sim or dt) end,debug.traceback)
  if not ok then log('E','gcRoad',err); stop(); shutdown(1) end
end
