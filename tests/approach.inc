-- Drive a booked stop down the straight apron at Hirochi, with a temporary
-- entry and box ahead of the default spawn. No car warp. Keep the ETK
-- on the straight section before its natural drift reaches the pit wall.
local original,t,stage=M.onPreRender,0,0
local origin,center,forward,side
local axis=vec3(0,0,1)
local target=57
local series=M.fullField and 'F1' or M.cupField and 'NASCAR' or 'GT'
local markAt,armAt,entered,release,serviceAt,finishAt,leaveAt
local logAt,controlAt=0,0
local samples,people,previous,photos={},0,{},{}
local stored,rows,observeAt={},{},0
local motion={steps=0,entry=0,returning=0,peak=0,turn=0,delta=0,gap=0,enterMin=100,leaveMin=100,wheels=0}
local clipIndex,shotAt=6000,0
local function marker(s) log('I','gcLane',s) end
local function snap(s)
  if photos[s] or M.clip then return end
  screenshot.doScreenshot(nil,nil,'screenshots/gc_lane_'..series..'_'..s,'jpg')
  photos[s]=true
end
crew.probe=function(name,p,c,q)
  if name=='wheel' and c.gripIndex and serviceAt then
    local k=c.gripIndex
    stored[k]=c.gripPart=='stored' and (p-center):dot(side) or nil
    rows[k]=c.gripPart=='stored' and (p-center):dot(forward) or nil
    if c.gripPart=='recall' and t>=observeAt then
      observeAt=t+.207
      local j=c.s.carts[k]
      local a=j.collector and c.s.actors[j.collector]
      local function xy(pt)
        if not pt then return '-' end
        local v=pt-center
        return string.format('%.3f,%.3f',v:dot(side),v:dot(forward))
      end
      local m=j.collector and c.path[j.collector]
      marker(string.format('RETURN %.3f tyre%d #%d wheel%s base%s dest%s at%.3f',t,k,j.collector or 0,xy(p),
        xy(a and a.pos),xy(m and m.ground),j.recall and j.recall.at or 0))
    end
  end
  if (name=='body' or name=='far' or name=='far_low') and c.person and center then
    people=people+1
    local id=c.person
    local a=c.s.actors[id]
    samples[id]={p=vec3(p),lod=name~="body",base=a.pos,task=a.task,face=a.face,speed=a.actual or 0}
  end
  if c.mounted and name=='wheel' then motion.wheels=motion.wheels+1 end
end
if M.clip then
  crew.sfx=function(clock,name,vol,pitch,point)
    local v=point-core_camera.getPosition()
    local pan=v:dot(core_camera.getForward():cross(axis))/math.max(.001,v:length())
    log('I','gcLaneMix',string.format('%.6f %s %.4f %.5f %.3f %.3f',t,name,vol,pitch,v:length(),pan))
  end
end
local function show(id)
  stage,markAt=id,t
  marker('STEP '..id..' '..t)
end
local function drive(car,gas,brake,park)
  if t<controlAt and not park then return end
  controlAt=t+.018
  car:queueLuaCommand(string.format([[
    input.event('steering',0,FILTER_DIRECT)
    input.event('throttle',%f,FILTER_DIRECT)
    input.event('brake',%f,FILTER_DIRECT)
    input.event('parkingbrake',%d,FILTER_DIRECT)]],gas,brake,park and 1 or 0))
end
local function run(dt)
  local car=player()
  if not (level=='hirochi_raceway' and car and car:isReady()) then return end
  t=t+dt
  if t<3 then return end
  if t>64 then error('lane timeout') end
  local p=vec3(car:getPosition())
  local speed=car:getVelocity():length()
  if stage==0 then
    -- Leave the screenshot writer enough time even on the close-ups.
    if M.clip then simTimeAuthority.setInstant(.1) end
    origin=p
    local f=vec3(car:getDirectionVector())
    forward=vec3(f.x,f.y,0):normalized()
    side=forward:cross(axis)
    if car:getJBeamFilename()=='etkc' then target=41 end
    center=origin+forward*target
    local function g(d)
      local pt=origin+forward*d
      return {team=3,dir={forward.x,forward.y,0},pos={pt.x,pt.y,pt.z},width=6}
    end
    local tr={level=level,version=1,name='GridCrew test',width=12,limit=60,
      gates={g(198),g(330)},pitIn=g(target==41 and 18 or 31),pitOut=g(target==41 and 52 or 77),boxes={g(target)}}
    assert(command('track',tr))
    M.ui({op='join',data={team=3,name='Lane'}})
    M.ui({op='preset',data={series=series}})
    M.ui({op='config',data={tireTime=series=='F1' and 3.2 or series=='NASCAR' and 11 or 14,lift=true,fuelRate=1}})
    M.ui({op='session',data={phase='practice'}})
    car:queueLuaCommand("for _,tank in pairs(energyStorage.getStorages()) do if tank.type=='fuelTank' then tank:setRemainingVolume(16) end end")
    commands.setFreeCamera()
    showGates=false
    if ui_visibility then ui_visibility.set(false) end
    marker('MODEL '..car:getJBeamFilename()..' '..series)
    show(1)
    return
  end
  local s=(p-origin):dot(forward)
  local lateral=(p-origin):dot(side)
  local d,v=state.drivers[1],physics.status(car:getID())
  local a=t-markAt
  local preview=d.pit and d.pit.preview
  local work=d.pit and not preview
  if preview and not armAt then armAt=t;marker(string.format('CUE %.4f %.3f',t,s)) end
  if d.inPit and not entered then entered=t;marker(string.format('ENTER %.4f %.3f',t,s)) end
  if work and not serviceAt then
    serviceAt,finishAt=t+(d.pit.ready-now),t+(d.pit.finish-now)
    marker('SERVICE '..t..' lead '..d.pit.lead..' position '..s..' offset '..lateral)
  end
  local phase=serviceAt and t-serviceAt or -1
  local cue=armAt and t-armAt or -1
  if stage==1 and a>1.3 then
    snap('idle')
    M.ui({op='order',data={tires=true,compound='Soft',fuel=series=='F1' and 0 or 10}})
    show(2)
  elseif stage==2 then
    local remaining=target-s
    if remaining<.4 then
      drive(car,0,1,true)
      snap('stop')
      show(3)
    else
      local want=math.min(10,math.sqrt(6.6*remaining))
      drive(car,math.max(0,math.min(.42,(want-speed)*.202+.092)),math.max(0,math.min(.64,(speed-want)*.21)),false)
    end
    if cue>.57 then snap('run') end
    if cue>1.24 then snap('ready') end
    if s>target-16 then snap('arrive') end
  elseif stage==3 then
    if phase>1.86 then snap('work') end
    if phase>4.05 then snap('work2') end
    if finishAt and t>=finishAt-.63 then snap('clear') end
    if d.stops==1 and not d.pit then
      release=t
      marker('COMPLETED '..jsonEncode(d))
      snap('release')
      drive(car,0,0,true)
      show(4)
    end
  elseif stage==4 then
    if a>.74 then snap('retreat') end
    if a>5.28 then
      drive(car,.38,0,false)
      leaveAt=t
      snap('home')
      show(5)
    end
  elseif stage==5 then
    if s>target+(target==41 and 4 or 9) then snap('depart') end
    if s>target+(target==41 and 12 or 25) then snap('after') end
    if s>target+(target==41 and 15 or 29) then
      motion.ahead=entered-armAt
      motion.cueToWork=serviceAt-armAt
      motion.s=series
      motion.time=t
      motion.model=car:getJBeamFilename()
      motion.stored=stored
      motion.rows=rows
      crew.measureSpacing('gcLane')
      marker('SUMMARY '..jsonEncode(motion))
      assert(motion.entry>20 and motion.returning>8 and motion.gap==0 and motion.ahead>.52)
      assert(not d.inPit and not v.limiter and d.stops==1 and d.fit[4]=='Soft')
      for i=1,4 do
        assert(stored[i] and stored[i]<-2.1,'wheel outside garage '..i)
        for j=1,i-1 do
          assert((stored[i]-stored[j])^2+(rows[i]-rows[j])^2>.68^2,'shared tyre slot '..i..' '..j)
        end
      end
      stop();shutdown(0);return
    end
  end
  if t>=logAt then
    logAt=t+.29
    marker(string.format('T %.4f s%.3f x%.3f v%.3f limit%s actors%d %s',t,s,lateral,speed,tostring(v.limiter),people,work and 'work' or preview and 'ready' or 'idle'))
  end
  if t>3.74 then
    if people~=state.config.crew then motion.gap=motion.gap+1 end
    for id,row in pairs(samples) do
      local last=previous[id]
      if last and not row.lod and not last.lod then
        local shift=(row.p-last.p):length()
        motion.turn=math.max(motion.turn,(row.face-last.face):length()/math.max(.0001,dt))
        motion.delta=math.max(motion.delta,shift)
        motion.peak=math.max(motion.peak,shift/math.max(.0001,dt))
      end
      motion.steps=motion.steps+1
      local off=math.abs((row.base-center):dot(side))
      local along=(row.base-center):dot(forward)
      if preview then
        if row.speed>.55 then motion.entry=motion.entry+1 end
        if along<2.1 then motion.enterMin=math.min(motion.enterMin,off) end
      elseif release or finishAt and t>=finishAt-1 then
        if row.speed>.55 then motion.returning=motion.returning+1 end
        if along>-2.2 then motion.leaveMin=math.min(motion.leaveMin,off) end
      end
      if not M.clip and not row.lod and math.floor(t*28)~=math.floor((t-dt)*28) then
        marker(string.format('P %.5f %d %.5f %.5f %.5f %.5f %.5f %.5f %.5f %.5f %s',t,id,(row.base-center):dot(side),along,
          (row.p-center):dot(side),(row.p-center):dot(forward),row.p.z-center.z,row.face:dot(side),row.face:dot(forward),row.speed,row.task or '-'))
      end
    end
  end
  previous=samples
  local focus=center+axis*.711
  local eye=center+side*7.82+forward*6.97+axis*3.13
  if M.clip and stage<5 then
    -- Keep the first view continuous so the run-out and the approach are
    -- readable. The three close-ups use the same car and the same stop.
    local u=math.max(0,math.min(1,(t-4)/8))
    u=u*u*(3-2*u)
    focus=center+axis*.627-forward*(1.46*(1-u))
    eye=center+side*(7.2-1.42*u)+forward*(6.85-1.72*u)+axis*(2.68-.817*u)
    if series=='NASCAR' then
      -- Show the whole push out of the bay before cutting in to the
      -- gun, the side change and the walk back around the tail.
      eye=center+side*(5.98-.48*u)+forward*(4.41+.38*u)+axis*(3.747-1.42*u)
      focus=center+axis*.622-forward*(1.16*(1-u))-side*(.78*(1-u))
      if phase>.92 and phase<4.17 then
        eye=p+side*(3.34+.076*phase)+forward*3.79+axis*1.396
        focus=p+side*1.542+forward*1.284+axis*.424
      elseif phase>=4.17 and phase<7.64 then
        eye=p+side*(1.54-.37*(phase-4.17))+forward*2.997+axis*8.15
        focus=p+forward*1.12+axis*.34
      elseif phase>=7.64 and phase<9.76 then
        eye=p-side*2.88-forward*(3.46-.18*(phase-7.64))+axis*3.47
        focus=p-side*1.387-forward*1.323+axis*.37
      elseif phase>=9.76 and phase<12.4 then
        eye=p-side*1.578+forward*(3.76+.135*(phase-9.76))+axis*1.527
        focus=p-side*1.261+forward*1.38+axis*.481
      elseif phase>=12.4 then
        local exit=math.min(1,(phase-12.4)*.162)
        eye=center+side*(4.13+.61*exit)-forward*(5.267+.28*exit)+axis*(3.89-1.46*exit)
        focus=center-forward*1.13+axis*.59
      end
    elseif stage==3 and series=='GT' then
      if phase>.78 and phase<4.64 then
        eye=p+side*(2.61+.083*phase)+forward*3.23+axis*1.193
        focus=p+side*1.262+forward*1.19+axis*.369
      elseif phase>=4.64 and phase<8.51 then
        eye=p-side*3.06+forward*(.678-.144*(phase-4.64))+axis*1.224
        focus=p-side*1.311-forward*1.63+axis*.536
      elseif phase>=8.51 and phase<11.63 then
        eye=p-side*1.601-forward*(4.46-.11*(phase-8.51))+axis*.952
        focus=p-side*1.211-forward*1.43+axis*.361
      elseif phase>=11.63 and phase<14.93 then
        eye=p-side*(2.22-.17*(phase-11.63))+forward*2.85+axis*1.043
        focus=p-side*1.214+forward*1.17+axis*.322
      end
    end
  end
  if t>3 and stage>=5 then
    local offset=math.min(1,(s-target)/13)
    local follow=math.max(0,math.min(1,(t-leaveAt)*.78))
    follow=follow*follow*(3-2*follow)
    if M.clip then
      focus=center+axis*.627
      eye=center+side*5.78+forward*5.13+axis*1.863
      if series=='NASCAR' then
        eye=center+side*4.74-forward*5.547+axis*2.43
        focus=center-forward*1.13+axis*.59
      end
    end
    focus=focus+forward*((s-target)*follow)
    eye=eye+forward*((s-target-5.22*offset)*follow)-side*(M.clip and 2.92 or 1.1)*follow-axis*(M.clip and 1.137 or 1.91)*follow
    if M.clip and series=='NASCAR' then eye=eye+forward*(5.22*offset*follow) end
  end
  local q=quatFromDir(focus-eye,axis)
  core_camera.setPosRot(0,eye.x,eye.y,eye.z,q.x,q.y,q.z,q.w)
  if M.clip and t>3.53 and t>=shotAt then
    local name='gc_movie_'..clipIndex
    screenshot.doScreenshot(nil,nil,'screenshots/'..name,'jpg')
    marker(string.format('FRAME %s %.6f',name,t))
    clipIndex=clipIndex+1
    shotAt=(math.floor(t*60)+1)/60
  end
end
function M.onPreRender(dt,sim)
  samples,people={},0
  original(dt,sim)
  local ok,err=xpcall(function() run(sim or dt) end,debug.traceback)
  if not ok then log('E','gcLane',err);stop();shutdown(1) end
end
