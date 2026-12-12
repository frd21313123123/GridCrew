-- Solo only. BeamNG 0.40 drives the car via ai.setSlotTrafficTarget; the
-- route planner supplies a steering target and speed every 50 ms. Switching
-- paths never resets the car, so a pit stop retains its actual damage.
local M = {}
local min, max, abs, sqrt = math.min, math.max, math.abs, math.sqrt
local bots, circuit, lastTrack, session = {}, nil, nil, nil
local function xyz(p) return {p.x,p.y,p.z} end
local function offset(g,d)
  return {g.pos[1]+g.dir[1]*d,g.pos[2]+g.dir[2]*d,g.pos[3]}
end
local function dist(a,b)
  return sqrt((a[1]-b[1])^2+(a[2]-b[2])^2+(a[3]-b[3])^2)
end

-- Arc lengths in metres, not point indices. Track recordings have variable
-- sample spacing, especially where the driver stopped or turned sharply.
local function path(points,loop)
  local r={loop=loop,len=0,segments={}}
  for i=1,#points-(loop and 0 or 1) do
    local a,b=points[i],points[i%#points+1]
    local length=dist(a,b)
    if length>0.05 then
      r.segments[#r.segments+1]={a=a,s=r.len,length=length,
        x=(b[1]-a[1])/length,y=(b[2]-a[2])/length,z=(b[3]-a[3])/length}
      r.len=r.len+length
    end
  end
  return r
end

local function at(r,s)
  s=r.loop and s%r.len or min(r.len,max(0,s))
  local lo,hi=1,#r.segments
  while lo<hi do
    local m=math.ceil((lo+hi)*0.5)
    if r.segments[m].s<=s then lo=m else hi=m-1 end
  end
  local l=r.segments[lo]
  local t=s-l.s
  return {l.a[1]+t*l.x,l.a[2]+t*l.y,l.a[3]+t*l.z},l
end

local function project(r,p,hint)
  local best,s,index=math.huge,0,1
  local n=#r.segments
  local from,to=1,n
  if hint and n>24 then from,to=hint-8,hint+15 end
  for i=from,to do
    local k=r.loop and (i-1)%n+1 or i
    local l=r.segments[k]
    if l then
      local x,y,z=p[1]-l.a[1],p[2]-l.a[2],p[3]-l.a[3]
      local t=max(0,min(l.length,x*l.x+y*l.y+z*l.z))
      local d=(x-t*l.x)^2+(y-t*l.y)^2+(z-t*l.z)^2
      if d<best then best,s,index=d,l.s+t,k end
    end
  end
  if hint and best>225 then return project(r,p) end
  return s,index,sqrt(best)
end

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

local flagSpeed={yellow=23,doubleYellow=13,VSC=18,SC=16,red=0}
local function drive(b,car,d,track,race,snap,now)
  local p,speed=xyz(car:getPosition()),car:getVelocity():length()
  local r=b.branch and b.lane or circuit
  local s,index=project(r,p,b.hint)
  if not b.branch and b.lane and (d.order or d.inPit) then
    local remaining=(b.lane.approach-s)%circuit.len
    if d.inPit or remaining<max(6,speed*0.4) or remaining>circuit.len-4 then
      b.branch,r=true,b.lane
      s,index=project(r,p)
    end
  elseif b.branch and not d.inPit and s>=r.exit then
    b.branch,r,b.retry=false,circuit,now+15
    s,index=project(r,p)
  end
  b.hint=index
  local limit=flagSpeed[snap.flag] or 55
  if snap.rollingStart or snap.restarting then limit=min(limit,16) end
  if d.blueUntil and now<d.blueUntil then limit=min(limit,22) end
  local ahead=max(6,min(27,4+speed*0.53))
  if b.branch then
    limit=min(limit,track.limit/3.6*0.90,13)
    ahead=min(ahead,8)
    if d.order then
      local occupied=race.occupied[d.team] and race.occupied[d.team]~=d.id
      local gap=r.stop-s-(occupied and 9 or 0)
      if gap>=-2 or occupied then
        limit=min(limit,sqrt(4.5*max(0,gap-0.8)))
        if gap<1.15 then limit=0 end
      end
    end
  else
    limit=min(limit,planSpeed(r,s,b.pace))
    if b.lane and d.order then
      local remaining=(b.lane.approach-s)%r.len
      limit=min(limit,sqrt(min(12,track.limit/3.6*0.90)^2 + 8*max(0,remaining-8)))
    end
  end
  local aim,dir=at(r,s+ahead)
  local canPass=not b.branch and track.width>=11 and snap.flag=='green' and not snap.rollingStart
  local targetSpeed,lateral=traffic(b,race,d,p,dir,speed,limit,canPass)
  b.lateral=(b.lateral or 0)*0.8+lateral*0.2
  aim[1],aim[2]=aim[1]+dir.y*b.lateral,aim[2]-dir.x*b.lateral
  if (d.pit and not d.pit.preview) or d.waiting or d.stillSince or now<(snap.startAt or 0) or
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
        b.session=snap.raceId
        b.reading,b.burn,b.deg,b.expectedLap=nil,nil,nil,circuit.len/27
        b.hint,b.branch,b.retry,b.lateral,b.lane,b.next=nil,nil,nil,nil,nil,0
        for _,box in ipairs(track.boxes) do if box.team==d.team then b.lane=pitPath(track,box) break end end
        if snap.phase~='lobby' and snap.phase~='finished' then
          local pos,rot=pose(grid(track,d.grid))
          spawn.safeTeleport(car,pos,rot,nil,nil,false,false,true)
          d.prev=nil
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
