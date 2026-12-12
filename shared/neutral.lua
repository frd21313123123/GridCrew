-- Server/solo neutralisation logic. Only the assigned host steers the
-- physical car. No driver's client can release the field or award a penalty.
local root=(... or ''):match('^(.*[./])neutral$') or 'shared.'
local road=require(root..'circuit')
local stewards=require(root..'stewards')
local M={}
local min,max,abs,floor=math.min,math.max,math.abs,math.floor

local function clearDriver(d)
  d.noPass,d.follow,d.grouped,d.separating,d.wave,d.tail,d.laneChoice=nil,nil,nil,nil,nil,nil,nil
  d.scOrder,d.behindAt,d.releaseAt,d.passWatch,d.overPace,d.pacePenalty=nil,nil,nil,nil,nil,nil
  d.delta,d.reference,d.earlyRun,d.blueWatch=nil,nil,nil,nil
end
function M.setup(r)
  r.road=road.main(r.track)
  r.pacePath=road.pace(r.track)
  r.sc,r.scPending,r.scStill,r.scRoad,r.scHint=nil,nil,nil,nil,nil
  r.scMotion,r.scSpeed=nil,nil
  r.control={mode=r.pacePath and 'waiting' or 'unavailable',cycle=0}
  if r.road and r.track.pitOut then
    r.exitMark=road.project(r.road,r.track.pitOut.pos)
    r.mergeMark=road.project(r.road,r.track.pitLine[#r.track.pitLine] or r.track.pitOut.pos)
  else r.exitMark,r.mergeMark=nil,nil end
end

local function order(a,b)
  if (a.progress or 0)~=(b.progress or 0) then return (a.progress or 0)>(b.progress or 0) end
  if a.road and b.road and a.offset and b.offset and a.offset~=b.offset then return a.offset>b.offset end
  if a.lastCrossing~=b.lastCrossing then return (a.lastCrossing or 0)<(b.lastCrossing or 0) end
  return a.grid<b.grid
end

local function freezeOrder(r)
  local q={}
  for _,d in pairs(r.drivers) do
    if d.status=='active' and not d.inPit then q[#q+1]=d end
  end
  table.sort(q,order)
  for i,d in ipairs(q) do d.scOrder=i end
  r.nextOrder=#q
  r.control.leader=q[1] and q[1].id
end

local function back(r,d)
  r.nextOrder=(r.nextOrder or 0)+1
  d.scOrder,d.grouped,d.separating,d.laneChoice=r.nextOrder,nil,nil,nil
end

function M.change(r,old,t)
  local c=r.control
  if not c then return end
  r.restarting,r.scPending,r.vscEnd=nil,nil,nil
  c.request,c.exitRed,c.twoWide,c.pits,c.leader,c.formed,c.joined,c.count,c.zone=nil,nil,nil,nil,nil,nil,nil,nil,nil
  c.pitOverride,c.zoneSpeed=nil,nil
  for _,d in pairs(r.drivers) do
    clearDriver(d)
    d.autoBlue,d.blueAt,d.blueUntil=nil,nil,nil
  end
  if r.flag=='SC' then
    if not r.pacePath or c.mode=='pit' or c.mode=='inLap' then r.flag='VSC' return end
    c.cycle=c.cycle+1
    c.mode,c.pits='deploy',r.phase=='race' and r.config.series=='NASCAR' and 'closed' or 'open'
    r.scPending,r.scStill=not r.sc or nil,r.sc and t or nil
    r.paceBegan,r.clearSince,r.scRoad,r.scHint=nil,nil,nil,nil
    r.scMotion,r.scSpeed=nil,nil
    freezeOrder(r)
  elseif old=='SC' and not r.sc and c.mode=='deploy' then
    c.mode='waiting'
  elseif old=='SC' and r.sc and c.mode~='pit' and c.mode~='ready' then
    -- Red, chequered or explicit VSC: the physical car still has to get
    -- home. The vehicle controller finishes its route even after a finish.
    c.mode='inLap'
  end
end

function M.failure(r)
  local c=r.control
  r.sc,r.scPending,r.scStill,r.scRoad,r.scHint=nil,nil,nil,nil,nil
  r.scMotion,r.scSpeed=nil,nil
  if c and r.pacePath then c.mode='fault' end
end

function M.remove(r)
  M.failure(r)
  if r.control and r.pacePath then r.control.mode='waiting' end
end

-- The only accepted reports are those for this circuit, physical ID and
-- dispatch cycle. "pit" means past pit-in, "ready" means stopped in the bay.
function M.report(r,p,t)
  local c=r.control
  if not c or not r.pacePath or (p.trackVersion and p.trackVersion~=r.trackVersion)
    or (p.cycle and p.cycle~=c.cycle) then return false,'Устаревший отчёт SC' end
  if p.failed then M.failure(r) return true end
  if p.retry then
    if c.mode~='fault' or r.sc then return false,'Повторный вызов не нужен' end
    c.mode='waiting'
    return true
  end
  local id=p.id
  if type(id)~='string' or id=='' or r.drivers[id] or (r.sc and r.sc~=id) then
    return false,'Нужна отдельная машина безопасности'
  end
  if p.step=='pit' and r.sc==id and c.mode=='inLap' then
    c.mode,c.exitRed='pit',nil
    if r.flag=='SC' then r.restarting=true end
  elseif p.step=='track' and r.sc==id and c.mode=='deploy' then
    c.mode='collect'
  elseif p.step=='home' and r.sc==id and (c.mode=='pit' or c.mode=='inLap' and r.flag~='SC') then
    c.mode='ready'
  elseif not p.step or p.step=='ready' then
    if c.mode=='waiting' or c.mode=='fault' then c.mode='ready' end
    r.sc,r.scPending=id,nil
    if c.mode=='deploy' then r.scStill=r.scStill or t end
  elseif c.mode=='collect' and p.step=='track' or c.mode=='pit' and p.step=='pit'
      or c.mode=='ready' and p.step=='home' then return true
  else return false,'Неверный этап SC' end
  return true
end

local function recall(r)
  local c=r.control
  c.mode,c.request,c.twoWide='inLap',nil,r.config.series=='NASCAR' or nil
  r.restarting=true
  r.serial=r.serial+1
end

function M.restart(r,t,force)
  local c=r.control
  if r.flag=='VSC' then
    r.vscEnd=r.vscEnd or t+(r.config.series=='F1' and 12 or 5)
    return true
  end
  if r.flag~='SC' then return false,'Нет нейтрализации' end
  if r.restarting then return false,'Машина уже заходит в боксы' end
  if c.mode=='pace' and c.formed or (force or r.phase~='race') and (c.mode=='collect' or c.mode=='pace') then
    recall(r)
  else c.request=force and 'force' or 'whenReady' end
  return true
end

function M.control(r,p,t)
  local c=r.control
  if r.flag~='SC' or not c then return false,'Требуется режим SC' end
  local d=r.drivers[p.target]
  if p.action=='pits' and (p.value=='auto' or p.value=='closed' or p.value=='open' or p.value=='lead') then
    c.pitOverride=p.value~='auto' and p.value or nil
    c.pits=c.pitOverride or (r.config.series=='NASCAR' and not c.joined and 'closed' or 'open')
  elseif p.action=='wave' and d and d.status=='active' and not d.inPit and not r.restarting then
    if d.wave or p.cancel then d.wave=nil else d.wave={at=t} end
    d.passWatch=nil
  elseif p.action=='stay' and not r.restarting then c.request,r.automatic=nil,false
  elseif p.action=='lead' and d and d.status=='active' and not d.inPit and not r.restarting then
    d.scOrder=0
    for _,other in pairs(r.drivers) do if other.scOrder then other.scOrder=other.scOrder+1 end end
    r.nextOrder=(r.nextOrder or 0)+1
    c.leader=d.id
  else return false,'Проверьте этап и выбранного пилота' end
  return true
end

function M.choose(r,d,value)
  if not d or d.status~='active' or r.flag~='SC' or r.config.series~='NASCAR'
      or (value~='inside' and value~='outside') or r.control.zone then return false,'Выбор ряда недоступен' end
  d.laneChoice=value
  return true
end

function M.enter(r,d,t)
  local c=r.control
  d.passWatch,d.follow,d.grouped,d.noPass,d.wave=nil,nil,nil,nil,nil
  d.reference,d.delta,d.earlyRun,d.blueWatch=nil,nil,nil,nil
  if r.flag~='SC' then return end
  local lead=r.drivers[c.leader]
  if c.pits=='closed' or c.pits=='lead' and lead and lead.lap>d.lap then
    stewards.warn(r,d,'Заезд при закрытом пит-лейне',t,'pitClosed')
  end
end
function M.exit(r,d,t)
  if r.flag=='SC' then
    if r.control.exitRed then stewards.warn(r,d,'Выезд на красный сигнал пит-лейна',t,'exitRed') end
    back(r,d)
  end
  d.exitGrace=t+3
end

-- F1 minimum time under VSC and while catching the safety car. A BeamNG
-- circuit has gates, not FIA sectors or ECU maps. Integrate arc length on
-- the recorded route, compare elapsed time at each gate and show a live
-- signed delta. Never infer a violation from a teleport or a missing packet.
local function referencePace(r,d,t,s,gate)
  if r.config.series~='F1' or d.inPit or not s or not r.road or d.wave
      or not (r.flag=='VSC' or r.flag=='SC' and not d.grouped and not r.restarting)
      or t-r.flagAt<4 then
    d.reference,d.delta=nil,nil
    return
  end
  local p=d.reference
  local ds=p and road.gap(r.road,p.s,s) or 0
  local dt=p and t-p.t or 0
  if not p or dt<0 or dt>1.5 or ds< -5 or ds>dt*145+10 then
    d.reference={t=t,s=s,base=t,length=0}
    d.delta=0
    return
  end
  p.s,p.t,p.length=s,t,max(0,p.length+ds)
  local elapsed=t-p.base
  local delta=elapsed-p.length*3.6/r.config.deltaSpeed
  d.delta=floor(delta*10+.5)*.1
  if gate then
    if elapsed>=.8 and p.length>25 and delta< -.15 then
      stewards.warn(r,d,string.format('Раньше графика на %.2f с · ворота %d',-delta,gate),t,'delta',5)
    end
    p.base,p.length=t,0
  end
end

-- Return true only when the leader is released. GT and F1 drivers behind
-- the leader remain under the individual overtaking lock until their Line.
function M.cross(r,d,kind,index,t)
  local c=r.control
  if kind=='gate' and d.reference and r.road then
    referencePace(r,d,t,road.project(r.road,r.track.gates[index].pos),index)
  end
  if kind=='gate' and index==1 and d.noPass then
    d.noPass,d.passWatch,d.releaseAt=nil,nil,t
  end
  if not r.restarting or r.flag~='SC' or not c or (c.mode~='pit' and c.mode~='ready') or d.inPit then return end
  local line=kind=='gate' and index==1
  if line then d.restartCross=c.cycle end
  if c.leader and c.leader~=d.id then
    if line and r.config.series~='NASCAR' then stewards.warn(r,d,'Ранний рестарт перед лидером',t,'early') end
    return
  end
  if r.config.series=='NASCAR' and r.track.restart and kind=='restart' then
    c.zone=t
    c.zoneSpeed=d.speed or 0
    return
  end
  return line
end

function M.released(r,d,t)
  for _,v in pairs(r.drivers) do
    -- A Cup start may be called in the zone or on the line. Never lock
    -- somebody who already reached the line for this dispatch for a lap.
    if v.status=='active' and not v.inPit and v.restartCross~=r.control.cycle and (v~=d or r.config.series=='NASCAR') then
      v.noPass=true
      v.releaseAt=t
    end
  end
end

local function driving(d,now)
  return d and d.status=='active' and not d.inPit and d.road and d.speed and d.speed>3
    and d.prevAt and now-d.prevAt<.6 and not d.offSince and not d.stopped
    and not d.wave and now>=(d.exitGrace or 0)
end

-- Observe a pass only when two distinct positions have changed sides by
-- several metres and stayed changed. Ignore cars with obvious difficulties,
-- pit tapers, wave-bys and gaps in position data.
local function watch(r,d,key,h,now,gap,other)
  local limit=min(85,r.road.len*.28)
  if not gap or abs(gap)>limit then d.passWatch[key]=nil return end
  local w=d.passWatch[key]
  if gap>3 then
    d.passWatch[key]={at=now}
  elseif w and gap< -4 then
    w.flipped=w.flipped or now
    if now-w.flipped>.42 then
      stewards.warn(r,d,'Обгон под флагом · '..h,now,'pass',8,other)
      d.passWatch[key]=nil
    end
  elseif w then w.flipped=nil end
end

local function observe(r,d,t)
  local c=r.control
  local inRace=r.phase=='race' and not r.rollingStart and t>=r.startAt
  local allowed=driving(d,t)
  local locked=(d.noPass and r.config.series~='NASCAR') or r.flag=='yellow' or r.flag=='doubleYellow' or r.flag=='VSC' or r.flag=='SC'
  local scOn=r.flag=='SC' and (c.mode=='pace' or c.mode=='collect' or c.mode=='inLap')
  if not allowed or not locked or not inRace then d.passWatch=nil
  else
    d.passWatch=d.passWatch or {}
    if scOn and r.scRoad then
      watch(r,d,'sc','SC',t,road.gap(r.road,d.road,r.scRoad))
    else d.passWatch.sc=nil end
  end
  if not allowed or not inRace then
    d.blueWatch,d.earlyRun=nil,nil
    return
  end
  -- In Cup only the leader sets the restart in the marked zone. Do
  -- not flag the cars still catching up with the formation.
  if r.flag=='SC' and c.twoWide and c.leader==d.id and not c.zone and r.track.restart
      and (c.mode=='pit' or c.mode=='ready') and d.speed*3.6>r.config.scSpeed+12 then
    d.earlyRun=d.earlyRun or t
    if t-d.earlyRun>.5 then stewards.warn(r,d,'Ранний разгон до зоны рестарта',t,'earlyPace',15) end
  else d.earlyRun=nil end
  local blue
  for id,o in pairs(r.drivers) do
    if o~=d then
      if driving(o,t) and abs(d.prev[3]-o.prev[3])<5 then
        local gap=road.gap(r.road,d.road,o.road)
        if d.passWatch then
          local sameFile=not c.twoWide or not d.follow or not o.follow or d.follow.lane==o.follow.lane
          if sameFile and (not d.noPass or o.noPass) then watch(r,d,id,o.name,t,gap,id)
          else d.passWatch[id]=nil end
        elseif r.flag=='green' and not r.restarting and r.config.series~='NASCAR'
            and (o.progress or 0)-(d.progress or 0)>=#r.track.gates-1
            and o.lap>d.lap and gap< -3 and -gap<min(60,o.speed*1.35)
            and (o.speed>d.speed+.5 or d.blueWatch and d.blueWatch.id==id and o.speed>=d.speed-1) then
          if not blue or gap>blue.gap then blue={id=id,gap=gap,name=o.name} end
        end
      elseif d.passWatch then d.passWatch[id]=nil end
    end
  end
  if blue then
    if not d.autoBlue or t>d.autoBlue then d.blueAt=t end
    d.autoBlue=t+1.6
    if not d.blueWatch or d.blueWatch.id~=blue.id then d.blueWatch={id=blue.id,at=t} end
    if t-d.blueWatch.at>6 and not d.blueWatch.reviewed then
      stewards.warn(r,d,'Долгое движение под синим флагом · '..blue.name,t,'blue',30,blue.id)
      d.blueWatch.reviewed=true
    end
  elseif not d.autoBlue or t>d.autoBlue then d.blueWatch=nil end
end

local function recordCar(r,samples,t)
  local s=r.sc and samples[r.sc]
  if s and type(s.speed)=='number' and s.speed>=.7 and s.speed<200
    and type(s.pos)=='table' and type(s.pos[1])=='number' and type(s.pos[2])=='number' and type(s.pos[3])=='number' then
    -- BeamMP may repeat a stale non-zero velocity. Only actual motion
    -- refreshes the watchdog, and small suspension jitter does not count.
    if not r.scMotion or road.dist(s.pos,r.scMotion)>.75 then
      r.scStill=t
      r.scMotion={s.pos[1],s.pos[2],s.pos[3]}
    end
    r.scRoad,r.scHint=road.project(r.road,s.pos,r.scHint)
    r.scSpeed=s.speed
  end
end

local function queued(r,t)
  local q,c={},r.control
  local joined=true
  local cup=r.config.series=='NASCAR'
  local onTrack=c.mode=='pace' or c.mode=='collect'
  local maxGap=r.config.series=='F1' and 50 or cup and 45 or 25
  local exitRed=false
  for _,d in pairs(r.drivers) do
    if d.status=='active' and not d.inPit and not d.wave then
      if not d.scOrder then back(r,d) end
      if d.tail==c.cycle then back(r,d) d.tail=nil end
      q[#q+1]=d
    else
      d.follow=nil
      if d.wave and d.road and r.scRoad then
        local gap=road.gap(r.road,d.road,r.scRoad)
        if gap>1 and gap<100 then d.wave.close=true end
        if d.wave.close and gap< -7 or t-d.wave.at>180 then d.wave=nil back(r,d) end
      end
    end
  end
  table.sort(q,function(a,b) return a.scOrder<b.scOrder end)
  local first=q[1]
  c.count,c.leader=#q,first and first.id
  local rows={inside=0,outside=0}
  local front={}
  for i,d in ipairs(q) do
    local prev=q[i-1]
    local lane,row
    if c.twoWide then
      lane=d.laneChoice or (rows.inside<=rows.outside and 'inside' or 'outside')
      prev=front[lane]
      row=rows[lane]+1
      rows[lane],front[lane]=row,d
    end
    local target=prev and prev.road or not prev and onTrack and r.scRoad
    local gap=target and d.road and road.gap(r.road,d.road,target) or nil
    if gap and gap>3 and gap<=maxGap+6 and (d.speed or 0)>1 and (not prev or prev.grouped) then d.grouped=true end
    if not d.grouped or not gap or gap>maxGap+8 or gap<0 then joined=false end
    if onTrack and d.grouped and gap and gap>maxGap+6 and driving(d,t) then
      d.separating=d.separating or t
      if t-d.separating>3 then
        stewards.warn(r,d,'Большой разрыв в колонне · '..floor(gap)..' м',t,'gap',25)
      end
    else d.separating=nil end
    d.follow={i=i,ahead=prev and prev.id or nil,lane=lane,row=row,
      gap=gap and floor(gap+.5) or nil,max=maxGap,joined=d.grouped,
      choice=cup and d.laneChoice or nil}
    if not c.twoWide and d.road and d.grouped and r.exitMark then
      local dist=road.gap(r.road,d.road,r.exitMark)
      if dist> -25 and dist<maxGap+25 then exitRed=true end
    end
  end
  c.formed=#q>0 and joined or nil
  if onTrack and first and first.grouped then
    if c.mode=='collect' then
      c.mode='pace'
      r.paceBegan=t
    end
    c.joined=true
  end
  if r.scRoad and r.exitMark and (onTrack or c.mode=='inLap') then
    local dist=road.gap(r.road,r.scRoad,r.exitMark)
    if dist> -30 and dist<100 then exitRed=true end
  end
  c.exitRed=exitRed or nil
  if cup and r.phase=='race' and not c.pitOverride then
    c.pits=not c.joined and 'closed' or (r.paceBegan and t-r.paceBegan<7 and 'lead' or 'open')
  end
  return first
end

-- Returns a suggested flag change, never applies sanctions. A manual SC
-- stays out until recalled. An automatic one waits for the incident to
-- clear and the train to form. A frozen/absent car cannot start a restart.
function M.update(r,samples,t)
  local c=r.control
  if r.flag=='VSC' and r.vscEnd and t>=r.vscEnd then return 'green' end
  if not c or not r.road then return end
  local alert=false
  for _,d in pairs(r.drivers) do
    if d.status=='active' and d.prev then
      if not d.inPit then
        d.road,d.roadHint=road.project(r.road,d.prev,d.roadHint)
        if d.nextGate then
          local g=r.track.gates[d.nextGate]
          d.offset=-road.dist(d.prev,g.pos)
        end
        if d.stopped and t-d.stopped>2 or d.incidentUntil and d.incidentUntil>t then alert=true end
      else d.road,d.roadHint=nil,nil end
    end
  end
  if r.flag=='SC' then
    recordCar(r,samples,t)
    if (r.scPending and t-r.flagAt>=15) or (r.scStill and t-r.scStill>=10 and c.mode~='ready' and c.mode~='pit') then
      M.failure(r)
      return 'VSC'
    end
    local first=queued(r,t)
    if c.mode=='collect' or c.mode=='pace' then
      if alert then r.clearSince=nil else r.clearSince=r.clearSince or t end
      local cleared=r.automatic and r.clearSince and t-r.clearSince>=6 and r.paceBegan and t-r.paceBegan>8
      if (cleared or c.request) and (c.formed or c.request=='force' or r.phase~='race') then recall(r) end
    elseif c.mode=='pit' or c.mode=='ready' then
      if c.zone and first and (first.speed or 0)>c.zoneSpeed+1.6 then return 'green',first end
      if r.phase~='race' or not first then return 'green',first end
    end
  end
  for _,d in pairs(r.drivers) do
    if d.status=='active' then
      if d.prevAt==t then referencePace(r,d,t,d.road)
      elseif not d.prevAt or t-d.prevAt>1.5 then d.reference,d.delta=nil,nil end
      observe(r,d,t)
    end
  end
end

return M
