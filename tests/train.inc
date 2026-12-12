-- Physical queue exercise. A separate Daytona test profile, no network,
-- no control of a human pilot. Only the normal GridCrew bots drive.
local before=M.onPreRender
local t,stage,nextSample=0,0,0
local identity,previousMode,hold,shot,greenAt=nil,nil,nil,{},nil
local distance=math.huge
local evidence,assigned={},nil
local function marker(s) log('I','gcMarshal',s) end
local function photo(name)
  if not shot[name] then
    shot[name]=true
    screenshot.doScreenshot(nil,nil,'screenshots/gc_safety_race_'..name,'jpg')
  end
end
local function watch(dt)
  local playerCar=player()
  if not (level=='daytonaspeedway' and playerCar and playerCar:isReady()) then return end
  t=t+dt
  if t<3 then return end
  assert(t<480,'Race timeout '..stage..' '..tostring(message))
  if stage==0 then
    marker('BEGIN '..service.version)
    assert(track and track.level=='daytonaspeedway' and state.phase=='lobby','missing default oval')
    identity=director.vehicle() and director.vehicle():getID()
    assert(identity,'missing bay vehicle before first session')
    M.ui({op='preset',data={series='NASCAR'}})
    M.ui({op='config',data={rolling=false,wear=false,laps=4}})
    M.ui({op='session',data={phase='practice'}})
    local box=track.boxes[11]
    spawn.safeTeleport(playerCar,vec3(box.pos)+vec3(0,0,.4),quatFromDir(vec3(box.dir),vec3(0,0,1)),nil,nil,false,false,true)
    playerCar:queueLuaCommand("input.event('parkingbrake',1,1)")
    showGates=false
    commands.setFreeCamera()
    stage=1
    return
  end
  local c=state.control
  local sc=director.vehicle()
  local s=director.sample()
  if not sc or not s or not sc:isReady() then assert(t<18,'missing pace car') return end
  identity=identity or sc:getID()
  assert(sc:getID()==identity and playerCar:getID()~=identity,'unexpected vehicle change')
  if stage==1 and t>6 then
    assert(c.mode=='ready')
    M.ui({op='bots',data={count=3}})
    stage=2
    return
  end
  if stage==2 and t>9 then
    assert(#state.drivers==3,'missing bots')
    M.ui({op='session',data={phase='race'}})
    stage=3
    return
  end
  if stage<3 then return end
  local lead=bots.get(c.leader or state.drivers[1].id)
  if not lead or not lead:isReady() then return end
  local front=lead:getDirectionVector()
  local side=front:cross(vec3(0,0,1)):normalized()
  local ctr=lead:getPosition()
  local eye=ctr-front*14-side*6+vec3(0,0,4.7)
  local focus=ctr+front*3
  if stage==4 and c.mode=='pace' then
    eye=sc:getPosition()+front*8-side*5+vec3(0,0,3.8)
    focus=sc:getPosition()-front*6+vec3(0,0,.7)
  elseif stage==5 and t-hold>40 then
    eye=ctr+front*10-side*4+vec3(0,0,2.4)
    focus=ctr-front*1.5+vec3(0,0,.6)
  end
  local q=quatFromDir(focus-eye,vec3(0,0,1))
  core_camera.setPosRot(0,eye.x,eye.y,eye.z,q.x,q.y,q.z,q.w)
  if now>state.startAt then
    for i=1,3 do
      local a=bots.get('bot-'..i)
      if a then
        distance=math.min(distance,a:getPosition():distance(sc:getPosition()))
        for j=i+1,3 do
          local b=bots.get('bot-'..j)
          if b then distance=math.min(distance,a:getPosition():distance(b:getPosition())) end
        end
      end
    end
  end
  if c.mode~=previousMode or t>=nextSample or state.flag=='VSC' then
    local msg=string.format('%.1f %s %s %.0f %.0f %.1f min%.2f',t,state.flag,c.mode,s.pos[1],s.pos[2],s.speed,distance)
    for i=1,3 do
      local d=engine.drivers['bot-'..i]
      local f=d.follow or {}
      msg=msg..string.format(' | %d %d %d %.1f g%s %s %s',i,d.prev and d.prev[1] or 0,d.prev and d.prev[2] or 0,d.speed or 0,tostring(f.gap),f.lane or '-',d.nextGate)
    end
    marker(msg)
    previousMode,nextSample=c.mode,t+5
  end
  assert(state.flag~='VSC' and c.mode~='fault','fallback')
  if stage==3 and now>=state.startAt+4.8 then
    M.ui({op='flag',data={flag='SC'}})
    stage=4
  elseif stage==4 then
    if c.mode=='deploy' and t>23 then photo('deployed') end
    if c.mode=='pace' and c.formed then
      hold=hold or t
      if t-hold>=3 then photo('queue') end
      if t-hold>=8 then
        marker('FORMED '..jsonEncode(c))
        M.ui({op='restart'})
        stage=5
      end
    end
    assert(t<190,'field failed to form')
  elseif stage==5 and c.mode=='inLap' then
    assert(c.twoWide and state.flag=='SC')
    if t-hold>27 then photo('two') end
    if t-hold>50 then photo('pair') end
  elseif stage==5 and (c.mode=='pit' or c.mode=='ready') then
    marker('SC IN PIT')
    stage=6
  elseif stage==6 and state.flag=='green' then
    marker('GREEN '..t)
    greenAt=t
    stage=7
  elseif stage==7 then
    if t-greenAt>.6 then photo('green') end
    if t-greenAt>10 and c.mode=='ready' then
      for _,d in pairs(engine.drivers) do
        assert(d.status=='active' and d.penalty==0 and not d.noPass and d.lap>=1,'restart failed for '..d.id)
      end
      marker('REVIEWS '..jsonEncode(engine.logbook))
      assert(distance>2.65 and vec3(s.pos):distance(vec3(track.scBay.pos))<2.1,'clearance or parking')
      marker(string.format('OK same ID %d min %.2f',identity,distance))
      if not M.tryPenalties then stop();shutdown(0);return end
      assert(not next(engine.logbook),'unexpected warning in a clean caution')
      assigned=t
      for i,kind in ipairs({'drive','stopGo','hold'}) do
        local id='bot-'..i
        M.ui({op='penalty',data={target=id,kind=kind,seconds=i==2 and 10 or 5}})
        assert(engine.drivers[id].sanction.kind==kind,'missing sanction '..id)
        evidence[id]={kind=kind}
      end
      marker('BEGIN SERVING')
      stage=8
    end
  elseif stage==8 then
    local served=0
    for id,row in pairs(evidence) do
      local d=engine.drivers[id]
      local pen=d.sanction
      if d.inPit and not row.entered then
        row.entered=t
        marker('PIT IN '..id..' '..t)
      end
      if pen and pen.untilAt and not row.stop then
        row.stop=t
        marker('STOP '..id..' '..t..' until '..pen.untilAt)
      end
      if pen and pen.untilAt then
        row.running=true
      elseif pen and row.running then
        row.running=nil
        if pen.complete then
          marker('HOLD COMPLETE '..id..' '..t)
          row.released=t
        else
          marker('INTERRUPTED '..id..' '..t..' v='..d.speed..' at '..jsonEncode(d.prev))
          row.interrupted=true
        end
      end
      if not pen and not row.completed then
        assert(row.entered and d.penalty==0 and d.stops==0 and not d.pit,'sanction cleared with work or no gate')
        if row.kind=='drive' then assert(not row.stop and not d.inPit)
        elseif row.kind=='stopGo' then assert(row.stop and row.released and row.released-row.stop>=9.96 and not d.inPit)
        else assert(row.stop and t-row.stop>=4.96) end
        row.completed=t
        marker('SERVED '..id..' '..t)
      end
      if row.completed and not d.inPit then served=served+1 end
      if row.entered and not d.inPit and not row.exit then row.exit=t end
      assert(not d.pit and d.status=='active','unexpected service or retirement')
    end
    if served==3 or t-assigned>225 then
      marker('SERVED EVIDENCE '..jsonEncode(evidence))
      marker('DECISIONS '..jsonEncode(engine.logbook))
      assert(served==3,'failed to serve all three sanctions')
      assert(c.mode=='ready' and state.flag=='green','unexpected second neutralisation')
      marker('OK three distinct penalties served, no stop credit')
      stop();shutdown(0)
    end
  end
end
function M.onPreRender(dt,sim)
  before(dt,sim)
  local ok,err=xpcall(function() watch(sim or dt) end,debug.traceback)
  if not ok then log('E','gcMarshal',err);stop();shutdown(1) end
end
