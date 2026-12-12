-- Solo only. BeamNG 0.40 drives the car via ai.setSlotTrafficTarget; the
-- route planner supplies a steering target and speed every 50 ms. Switching
-- paths never resets the car, so a pit stop retains its actual damage.
local M = {}
local min, max, abs, sqrt = math.min, math.max, math.abs, math.sqrt
local bots, circuit, lastTrack, session = {}, nil, nil, nil
local function xyz(p) return {p.x,p.y,p.z} end
local geometry=require((... or ''):sub(1,1)=='/' and '/lua/ge/extensions/gridcrew/circuit' or 'shared.circuit')
local offset,dist,path,at,project=geometry.offset,geometry.dist,geometry.path,geometry.at,geometry.project

local function pitPath(track,box)
  local entry,exit=track.pitIn,track.pitOut
  if not (entry and exit and box) then return end
  local a,_,gap=project(circuit,entry.pos)
  local b=project(circuit,exit.pos)
  local join=min(circuit.len*0.2,max(28,4*gap))
  -- The recorded lane may start before the speed gate and end after it.
  -- Follow those tapers once, without returning to the gate behind the car.
  local points={}
  for _,p in ipairs(track.pitLine) do points[#points+1]=p end
  if #points<2 then points={entry.pos,exit.pos} end
  local ref=path(points,false)
  if ref.len<1 then return end
  local entryS,_,entryD=project(ref,entry.pos)
  local exitS,_,exitD=project(ref,exit.pos)
  if entryS>=exitS or entryD>2 then table.insert(points,1,entry.pos) end
  if exitD>2 then points[#points+1]=exit.pos end
  local lane=path(points,false)
  if lane.len<1 then return end
  local mark=project(lane,box.pos)
  local start=project(circuit,points[1])
  local finish=project(circuit,points[#points])
  if dist(points[1],entry.pos)>8 then a,join=start,10 end
  if dist(points[#points],exit.pos)>8 then b=finish end
  local route={at(circuit,a-join),points[1]}
  for _,l in ipairs(lane.segments) do
    if l.s>1 and l.s<mark-15 then route[#route+1]=l.a end
  end
  for _,d in ipairs({-4,0,4}) do route[#route+1]=offset(box,d) end
  for _,l in ipairs(lane.segments) do
    if l.s>mark+15 then route[#route+1]=l.a end
  end
  route[#route+1]=points[#points]
  if dist(points[#points],exit.pos)<1 then route[#route+1]=offset(exit,5) end
  route[#route+1]=at(circuit,b+20)
  local r=path(route,false)
  -- A drive-through stays on the marked fast lane. Cutting through a
  -- box would put the car and the mechanics in an occupied stall.
  local through={route[1]}
  for _,point in ipairs(points) do through[#through+1]=point end
  if dist(points[#points],exit.pos)<1 then through[#through+1]=offset(exit,5) end
  through[#through+1]=route[#route]
  r.through=path(through,false)
  r.through.exit=project(r.through,points[#points])
  r.box=box
  r.approach=a-join
  r.stop=project(r,box.pos)
  r.exit=project(r,points[#points])
  return r
end

local function prepare(track)
  local line=track.route
  if #line<3 then
    line={}
    for i,g in ipairs(track.gates) do line[i]=g.pos end
  end
  circuit=path(line,true)
  local signedArea=0
  for i,p in ipairs(line) do
    local q=line[i%#line+1]
    signedArea=signedArea+p[1]*q[2]-q[1]*p[2]
  end
  circuit.inside=signedArea>=0 and -1 or 1
  lastTrack=track
  if #circuit.segments<3 or circuit.len<20 then
    return false,'Для соперников запишите замкнутую траекторию или расставьте хотя бы трое ворот'
  end
  return true
end

local function grid(track,index)
  local g=track.grid[index]
  if g then return g end
  local start=track.gates[1]
  local pos=offset(start,-9-(index-1)*7)
  local side=index%2==0 and 2 or -2
  pos[1],pos[2]=pos[1]+start.dir[2]*side,pos[2]-start.dir[1]*side
  return {pos=pos,dir=start.dir}
end

local function pose(g)
  local p=vec3(g.pos[1],g.pos[2],g.pos[3]+0.35)
  return p,quatFromDir(vec3(g.dir[1],g.dir[2],0),vec3(0,0,1))
end

local function target(car,pos,speed)
  car:queueLuaCommand(string.format('ai.setSlotTrafficTarget(%.5f,%.5f,%.5f,%.3f)',pos[1],pos[2],pos[3],speed))
end

function M.get(id)
  local b=bots[id]
  if not b then return end
  local car=getObjectByID(b.vid)
  if car and car:getDynDataFieldbyName('gridcrewBot',0)==id then return car end
end

function M.clear(race)
  local old=bots
  for id in pairs(old) do
    local car=M.get(id)
    old[id]=nil
    if race then race:remove(id,race.startAt or 0) end
    if car then car:delete() end
  end
  bots,circuit,lastTrack,session={},nil,nil,nil
end

function M.spawn(n,track,race,now)
  if not race or race.phase=='race' then return false,'Измените состав до старта гонки' end
  if not track then return false,'Выберите трассу' end
  n=math.floor(tonumber(n) or -1)
  if n<0 or n>11 then return false,'Допустимо от 0 до 11 соперников' end
  M.clear(race)
  if n==0 then return true end
  local ok,err=prepare(track)
  if not ok then return false,err end
  local used={}
  for _,d in pairs(race.drivers) do if not d.disconnected then used[d.team]=true end end
  local teams={}
  for _,box in ipairs(track.boxes) do if not used[box.team] then teams[#teams+1]=box.team end end
  for _,box in ipairs(track.boxes) do if used[box.team] then teams[#teams+1]=box.team end end
  for i=1,n do
    local id='bot-'..i
    local team=#teams>0 and teams[(i-1)%#teams+1] or i+1
    ok,err=race:command(id,'join',{team=team,name='ИИ '..i},now,false)
    if not ok then M.clear(race) return false,err end
    local g=grid(track,race.drivers[id].grid)
    local pos,rot=pose(g)
    local car=core_vehicles.spawnNewVehicle('etkc',{config='vehicles/etkc/race_DCT.pc',pos=pos,rot=rot,
      licenseText='GC'..i,autoEnterVehicle=false,removeTraffic=false})
    if not car then
      race:remove(id,now)
      M.clear(race)
      return false,'Игра не смогла создать ETK K-Series'
    end
    car:setDynDataFieldbyName('gridcrewBot',0,id)
    bots[id]={vid=car:getID(),number=i,pace=0.93+(i*3%7)*0.012}
    if car:isReady() then target(car,offset(g,12),0) end
  end
  return true
end

function M.samples(samples)
  for id in pairs(bots) do
    local car=M.get(id)
    if car and car:isReady() then samples[id]={pos=xyz(car:getPosition()),speed=car:getVelocity():length()} end
  end
end

-- Estimate one car at a time. Never learn consumption from a refuelling,
-- a reset or a lap on which the car changed tyres.
function M.strategy(b,d,snap,status,now)
  if not d.lapStart or snap.flag=='checkered' or snap.flag=='red' then return end
  local prev=b.reading
  if not prev or prev.lap~=d.lap then
    if prev and d.lap==prev.lap+1 and prev.stops==d.stops and not prev.invalid then
      if prev.fuel and status.canFuel and status.fuel then
        local used=prev.fuel-status.fuel
        if used>.035 and used<status.capacity*.6 then b.burn=b.burn and .65*b.burn+.35*used or used end
      end
      local wear=(status.wear or 0)-(prev.wear or 0)
      if wear>0 then b.deg=b.deg and .65*b.deg+.35*wear or wear end
    end
    b.reading={lap=d.lap,stops=d.stops,fuel=status.canFuel and status.fuel,wear=status.wear}
  end
  if d.inPit or d.pit or d.invalid then b.reading.invalid=true end
  if d.order or d.pit or d.inPit or now<(b.retry or 0) or status.ready==false then return end
  local c=snap.config
  local due=false
  if snap.phase=='race' and d.stops<c.mandatory then
    local fraction=(d.stops+1)/(c.mandatory+1)
    if snap.endsAt then
      due=now>=snap.startAt+(snap.endsAt-snap.startAt)*fraction
    else
      due=d.lap>=max(0,math.ceil(c.laps*fraction)-1)
    end
  end
  local laps=max(1,c.laps-d.lap)
  if snap.endsAt then
    laps=max(1,math.ceil((snap.endsAt-now)/max(10,d.best or b.expectedLap or 100)))
  end
  local spare=max(1,c.mandatory-d.stops)
  local stint=math.ceil(laps/spare)
  local damage=(status.damagedTires or 0)>0
  local worn=c.wear and (status.wear or 0)+(b.deg or 0)>.74
  local full=c.fullRepair and status.canFullRepair~=false and (status.wingBroken or (damage and not status.canTires))
  local tyres=(due or worn or damage) and (status.canTires~=false or full)
  local fuel,space=0,nil
  if c.refuel and status.canFuel then
    if b.burn then
      local reserve=max(1,b.burn*.58)
      local shortage=b.burn*stint+reserve-status.fuel
      if shortage>0 and (tyres or full or status.fuel<2*b.burn+reserve) then
        fuel=min(math.ceil(shortage),max(0,status.capacity-status.fuel))
      end
    elseif status.fuel<status.capacity*.16 then
      fuel,space=-1,status.capacity-status.fuel
    end
  end
  if not (tyres or fuel~=0 or full) then return end
  local repair=full and 'full' or (status.canBody and (status.body or 0)>4 and 'body' or 'none')
  local compound='Medium'
  if c.wear then
    if stint<=3 and (b.deg or 0)*stint<.42 then compound='Soft'
    elseif stint>=10 or (b.deg or 0)*stint>.64 then compound='Hard' end
  end
  return {tires=tyres==true,compound=compound,fuel=fuel,space=space,repair=repair,
    consent=repair=='full',profile=repair~='none' and {body=status.bodyPoint} or nil}
end
local function strategy(b,d,race,snap,status,now)
  if not b.lane then return end
  local order=M.strategy(b,d,snap,status,now)
  if not order then return end
  if not race:command(d.id,'order',order,now,false) then b.retry=now+5 end
end

-- Speed bound from the local circumradius, then a backward braking envelope.
local function cornerSpeed(r,s,pace)
  local a,m,c=at(r,s-8),at(r,s),at(r,s+8)
  local area=abs((m[1]-a[1])*(c[2]-a[2])-(m[2]-a[2])*(c[1]-a[1]))
  if area<0.01 then return 55*pace end
  local radius=dist(a,m)*dist(m,c)*dist(a,c)/(2*area)
  return max(5,sqrt(radius*7.7)*pace)
end

local function planSpeed(r,s,pace)
  local v=55*pace
  for ahead=0,240,6 do
    if ahead*9>v*v then break end
    local limit=cornerSpeed(r,s+ahead,pace)
    v=min(v,sqrt(limit*limit+ahead*9))
  end
  return v
end

local function traffic(b,race,d,p,dir,speed,limit,passing)
  local offset=0
  for id,other in pairs(race.drivers) do
    if id~=d.id and other.prev and abs(other.prev[3]-p[3])<3.5 then
      local dx,dy=other.prev[1]-p[1],other.prev[2]-p[2]
      local ahead,side=dx*dir.x+dy*dir.y,dx*dir.y-dy*dir.x
      if ahead>0 and ahead<max(15,speed*1.6) and abs(side)<2.7 then
        local rival=M.get(id)
        if not rival and getPlayerVehicle then rival=getPlayerVehicle(0) end
        local theirSpeed=rival and rival:getVelocity():length() or 0
        if passing and theirSpeed+2<speed and ahead>6 then offset=side>=0 and -3 or 3 end
        local follow=sqrt(theirSpeed^2+10*max(0,ahead-6))
        if ahead<6 then follow=max(0,theirSpeed-2) end
        limit=min(limit,follow)
      end
    end
  end
  return limit,offset
end

local flagSpeed={yellow=23,doubleYellow=13,VSC=21,red=0}

-- Approach a queue progressively instead of imposing one very slow speed
-- on all AI cars. The third car follows the second, not a moving point on
-- the far side of the circuit. Keep the chosen file through the Cup line.
local function safetyPace(race,d,snap)
  local c,f=snap.control,d.follow
  local base=snap.config.scSpeed/3.6
  if not c or not f or d.wave then return base+7 end
  if c.zone and c.leader==d.id then return 55 end
  local gap=f.gap
  local ref=f.ahead and race.drivers[f.ahead]
  local target=ref and ref.speed or race.scSpeed or base
  local margin=min(f.max*.63,17)
  if c.mode=='deploy' and not ref then return base*.87 end
  if snap.restarting and not ref then
    if not f.lane or c.leader==d.id then return base end
    ref=race.drivers[c.leader]
    if not ref or not ref.road or not d.road then return base end
    gap=geometry.gap(race.road,d.road,ref.road)
    target=ref.speed or base
    margin=2
  end
  if not gap or gap< -10 and not f.joined then return base+11 end
  local cap=max(0,target+(gap-margin)*.6)
  if margin>5 then
    cap=min(cap,sqrt(target*target+8*max(0,gap-9)))
    if gap<5 and gap>=0 then cap=0 end
    if gap< -8 then cap=max(5,base*.65) end
  end
  return min(base+12,cap)
end
-- Avoid aiming both lanes at the centreline at once. In particular,
-- when a standing start or a double-file restart has just released two
-- adjacent cars, merge only once the other front wing is clear.
local function sideBySide(race,d,r,s,p)
  if not d.road or not race.road then return end
  local base,dir=at(r,s)
  local lateral=(p[1]-base[1])*dir.y-(p[2]-base[2])*dir.x
  local side
  for _,o in pairs(race.drivers) do
    if o~=d and o.road and o.prev and not o.inPit and abs(o.prev[3]-p[3])<3
        and abs(geometry.gap(race.road,d.road,o.road))<7 then
      local bias=(o.prev[1]-p[1])*dir.y-(o.prev[2]-p[2])*dir.x
      if abs(bias)>.8 and abs(bias)<6.2 then
        local desired=bias>0 and -1 or 1
        if side and side~=desired then return lateral end
        side=desired
      end
    end
  end
  if side then return side*min(3,max(2.12,lateral*side)) end
end

-- Leave room for the car in the next stall. Aiming diagonally for the
-- fast lane makes a stationary neighbour invisible to a straight-line
-- traffic check. Hold until the neighbouring car clears our front wing.
local function blockedExit(race,d,r,p)
  if not r.box or not d.inPit or dist(r.box.pos,p)>9 then return false end
  local fx,fy=r.box.dir[1],r.box.dir[2]
  for _,o in pairs(race.drivers) do
    if o~=d and o.prev and not o.disconnected and o.inPit and abs(o.prev[3]-p[3])<3 then
      local x,y=o.prev[1]-p[1],o.prev[2]-p[2]
      local ahead=x*fx+y*fy
      if ahead>0 and ahead<13.5 and abs(x*fy-y*fx)<3.15 and (o.speed or 0)<2 then return true end
    end
  end
  return false
end

local function drive(b,car,d,track,race,snap,now)
  local p,speed=xyz(car:getPosition()),car:getVelocity():length()
  local r=b.branch and (b.through and b.lane.through or b.lane) or circuit
  local s,index=project(r,p,b.hint)
  local sanction=d.sanction
  local separate=sanction and sanction.kind~='hold' and
    (sanction.attempt or snap.flag=='green' and not d.noPass)
  local needStop=(d.order or separate or sanction and sanction.kind=='hold')
  if snap.flag=='SC' and snap.control.pits~='open' then needStop=false end
  if not b.branch and b.lane and (needStop or d.inPit) then
    local remaining=(b.lane.approach-s)%circuit.len
    if d.inPit or remaining<max(6,speed*0.4) or remaining>circuit.len-4 then
      b.through=separate and sanction.kind=='drive' or false
      b.branch,r=true,b.through and b.lane.through or b.lane
      s,index=project(r,p)
    end
  elseif b.branch and not d.inPit and s>=r.exit then
    b.branch,b.through,r,b.retry=false,false,circuit,now+15
    s,index=project(r,p)
  end
  b.hint=index
  local limit=flagSpeed[snap.flag] or 55
  if snap.flag=='SC' and not b.branch then limit=safetyPace(race,d,snap)
  elseif snap.rollingStart or snap.restarting then limit=min(limit,16) end
  if snap.config.series=='F1' and not b.branch and (snap.flag=='VSC' or snap.flag=='SC' and not d.grouped and not snap.restarting) then
    local pace=snap.config.deltaSpeed/3.6*.95
    if snap.flag=='VSC' then limit=pace else limit=min(limit,pace) end
    if d.delta and d.delta<0 then limit=min(limit,max(5,pace+d.delta*4)) end
  end
  if now<max(d.blueUntil or 0,d.autoBlue or 0) then limit=min(limit,22) end
  local ahead=max(6,min(27,4+speed*0.53))
  if b.branch then
    limit=min(limit,track.limit/3.6*0.90,13)
    ahead=min(ahead,8)
    if not b.through and (not separate and needStop or separate and sanction.kind=='stopGo' and not sanction.complete) then
      local occupied=race.occupied[d.team] and race.occupied[d.team]~=d.id
      local gap=r.stop-s-(occupied and 9 or 0)
      if gap>=-2 or occupied then
        limit=min(limit,sqrt(4.5*max(0,gap-0.8)))
        if gap<1.15 then limit=0 end
      end
    elseif not b.through and blockedExit(race,d,r,p) then
      limit=0
    end
  else
    limit=min(limit,planSpeed(r,s,b.pace))
    if b.lane and needStop then
      local remaining=(b.lane.approach-s)%r.len
      limit=min(limit,sqrt(min(12,track.limit/3.6*0.90)^2 + 8*max(0,remaining-8)))
    end
  end
  local aim,dir=at(r,s+ahead)
  local canPass=not b.branch and track.width>=11 and snap.flag=='green' and not snap.rollingStart and not d.noPass
  local targetSpeed,lateral=traffic(b,race,d,p,dir,speed,limit,canPass)
  if not b.branch and d.follow and d.follow.lane then
    b.file=d.follow.lane
  elseif not d.noPass then b.file=nil end
  if b.file and not b.branch then
    lateral=(b.file=='inside' and 1 or -1)*circuit.inside*min(2.16,track.width*.19)
  elseif not b.branch and track.width>=9 then
    lateral=sideBySide(race,d,r,s,p) or lateral
  end
  b.lateral=(b.lateral or 0)*0.8+lateral*0.2
  aim[1],aim[2]=aim[1]+dir.y*b.lateral,aim[2]-dir.x*b.lateral
  if (d.pit and not d.pit.preview) or d.waiting or d.stillSince or sanction and sanction.untilAt
     or now<(snap.startAt or 0) or
     d.status~='active' or snap.phase=='lobby' or snap.phase=='finished' then targetSpeed=0 end
  target(car,aim,targetSpeed)
end

function M.update(dt,track,race,snap,now,physics)
  if not track or not next(bots) then return end
  if lastTrack~=track then
    if not prepare(track) then M.clear(race) return end
    session=nil
  end
  local changed=session~=snap.raceId
  session=snap.raceId
  for id,b in pairs(bots) do
    local car,d=M.get(id),race.drivers[id]
    if not car then
      race:remove(id,now)
      bots[id]=nil
    elseif d and car:isReady() then
      if changed or b.session~=snap.raceId then
        b.session,b.through=snap.raceId,false
        b.reading,b.burn,b.deg,b.expectedLap=nil,nil,nil,circuit.len/27
        b.hint,b.branch,b.retry,b.lateral,b.lane,b.next,b.file=nil,nil,nil,nil,nil,0,nil
        for _,box in ipairs(track.boxes) do if box.team==d.team then b.lane=pitPath(track,box) break end end
        if snap.phase~='lobby' and snap.phase~='finished' then
          local pos,rot=pose(grid(track,d.grid))
          spawn.safeTeleport(car,pos,rot,nil,nil,false,false,true)
          -- The first sample of a session can still describe the pit
          -- stall occupied at the end of the preceding session.
          if snap.phase~='race' then race:reset(id,now) end
          d.prev,d.prevAt=nil,nil
        end
      end
      if now>=(b.next or 0) then
        b.next=now+0.05
        if snap.phase~='lobby' and snap.phase~='finished' and d.status=='active' then
          strategy(b,d,race,snap,physics.status(b.vid),now)
        end
        drive(b,car,d,track,race,snap,now)
      end
    end
  end
end

return M
