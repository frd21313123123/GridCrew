local R=require("race")
local service=require("service")
local function g(x,y,dx,dy,sector)
  return {pos={x,y,0},dir={dx or 1,dy or 0,0},width=8,sector=sector}
end
local function track()
  local t={version=1,level="test",width=10,limit=60,
    gates={g(0,0),g(30,0,1,0,true),g(30,40,-1,0,true),g(-10,0)},
    route={{-20,0,0},{40,0,0},{40,40,0},{-20,40,0}},
    pitIn=g(-15,-10),pitOut=g(12,-10),boxes={g(-5,-10)},
    safety={{-20,0,0},{40,0,0}}}
  t.boxes[1].team=1
  t.boxes[1].width=4
  return t
end
local function cmd(r,id,name,p,t,admin)
  local ok,err=r:command(id,name,p,t or 0,admin)
  assert(ok,err)
end
local function begin(phase,count,config,tr)
  local r=R.new(service)
  cmd(r,"","track",tr or track(),0,true)
  cmd(r,"","config",config or {rolling=false,laps=1},0,true)
  for i=1,count or 1 do cmd(r,tostring(i),"join",{name="Driver "..i,team=1}) end
  cmd(r,"","session",{phase=phase or "race"},0,true)
  return r
end
local function car(x,y,speed,z) return {pos={x,y,z or 0},speed=speed or 10} end
local function tick(r,t,c1,c2) r:tick(t,{["1"]=c1,["2"]=c2}) end
do
  local r=begin("race")
  cmd(r,"","flag",{flag="VSC"},6,true)
  for i=0,30 do tick(r,6+i/5,car(-4,0,30)) end
  assert(r.drivers["1"].penalty==0 and #r.logbook==1 and r.logbook[1].code=="vsc")
end
do
  local r=begin("practice",2)
  cmd(r,"1","order",{tires=true})
  cmd(r,"2","order",{tires=true})
  tick(r,1,car(-5,-10,0),car(-18,-10,5))
  tick(r,1.7,car(-5,-10,0),car(-12,-10,5))
  tick(r,2,car(-5,-10,0),car(-11,-10,0))
  local d=r.drivers["2"]
  assert(d.inPit and d.waiting and not d.stillSince,"warn before entering a teammate's stall")
  cmd(r,"1","abort",{},2.1)
  tick(r,2.2,car(-5,-10,0),car(-11,-10,0))
  assert(not d.waiting and d.pit.preview and not d.stillSince)
  tick(r,3,car(4,-10,1),car(-5,-10,0))
  assert(d.pit.preview)
  tick(r,3.55,car(8,-10,1),car(-5,-10,0))
  assert(not d.pit.preview and r.occupied[1]=="2")
end
do
  local r=begin("practice",2)
  cmd(r,"1","order",{tires=true})
  cmd(r,"2","order",{tires=true})
  tick(r,1,car(-5,-10,0),car(-18,-10,5))
  tick(r,1.7,car(-5,-10,0),car(-12,-10,5))
  local a,b=r.drivers["1"],r.drivers["2"]
  local t=a.pit.finish
  cmd(r,"1","report",{pitId=a.pit.id,ok=true},t)
  tick(r,t+.1,car(-5,-10,0),car(-11,-10,0))
  assert(a.stops==1 and b.waiting and not r.occupied[1],"teammate is released but still parked")
  tick(r,t+.4,car(-2,-10,3),car(-10,-10,1))
  assert(b.waiting)
  tick(r,t+1,car(1,-10,5),car(-8,-10,3))
  assert(not b.waiting and b.pit.preview and b.pit.cue==t+1)
  tick(r,t+2,car(5,-10,3),car(-5,-10,0))
  tick(r,t+2.6,car(9,-10,3),car(-5,-10,0))
  assert(r.occupied[1]=="2")
end
local function near(a,b) assert(math.abs(a-b)<0.0001,tostring(a).." ~= "..b) end
do
  local r=begin("practice",1,{lift=true})
  cmd(r,"1","order",{tires=true})
  tick(r,1,car(-5,-10,0)); tick(r,1.6,car(-5,-10,0))
  tick(r,4,car(-5,-10,0.82,0.1))
  assert(r.drivers["1"].pit,"suspension travel must not abort service")
  tick(r,5,car(-4.6,-10,0.48))
  assert(not r.drivers["1"].pit,"real drift must abort service")
end
do
  local r=begin("practice")
  cmd(r,"1","order",{tires=true})
  tick(r,1,car(-5,-10,0)); tick(r,1.6,car(-5,-10,0))
  assert(r.drivers["1"].pit and not r.drivers["1"].pit.preview)
  local race=begin("race")
  cmd(race,"1","order",{tires=true})
  tick(race,6,car(-5,-10,0)); tick(race,6.6,car(-5,-10,0))
  assert(not race.drivers["1"].pit)
end
local path={{-4,0},{4,0},{36,0},{40,40},{20,40},{-20,40},{-20,0},{-6,0},{6,0}}
local function lap(r,start,also,route)
  for i,v in ipairs(route or path) do
    local pace=car(v[1],v[2])
    tick(r,start+i-1,pace,also and car(v[1]-(i==4 and -1 or 1),v[2]))
  end
end

do
  local r=begin("race",12)
  assert(not r:command("","track",track(),0,false))
  assert(not r:command("1","flag",{flag="red"},0,false))
  assert(not r:command("3","join",{team=8},0,false))
  assert(not r:command("","config",{laps=9},0,true))
  cmd(r,"","session",{phase="practice"},1,true)
  assert(not r:command("13","join",{team=1},1,false))
  local bad=track()
  bad.boxes[2]=bad.boxes[1]
  assert(not R.validateTrack(bad))
  bad=track()
  bad.gates[1].dir={0,0,0}
  assert(not R.validateTrack(bad))
  bad.gates[1].dir={0/0,0,0}
  assert(not R.validateTrack(bad))
  assert(not R.validateTrack({gates={g(0,0)}}))
end

do
  local r=begin("race",12)
  r:remove("3",7)
  cmd(r,"","session",{phase="finished"},8,true)
  r:remove("5",9)
  assert(#r:snapshot(9).drivers==12)
  cmd(r,"5","join",{name="New Bot",team=2},10)
  cmd(r,"13","join",{name="New User",team=1},10)
  assert(not r.drivers["5"].disconnected and r.drivers["13"] and not r.drivers["3"])
  cmd(r,"","session",{phase="race"},11,true)
  assert(#r:snapshot(11).drivers==12 and r.drivers["5"].name=="New Bot")
end

do
  local r=begin("race",2)
  lap(r,5,true)
  local s=r:snapshot(14)
  assert(s.phase=="finished" and s.flag=="checkered" and #s.drivers==2)
  local a,b=s.drivers[1],s.drivers[2]
  assert(a.lap==1 and a.id=="1" and a.penalty==0)
  assert(a.lastValid and #a.lastSectors==3)
  near(a.last,7.5)
  near(a.lastSectors[1]+a.lastSectors[2]+a.lastSectors[3],a.last)
  near(b.gap,1/12)
  assert(a.points==25 and b.points==18 and s.teams[1].points==43)
  cmd(r,"","penalty",{target="1",seconds=5},15,true)
  assert(r:snapshot(15).drivers[1].id=="2")
end

do
  local r=begin("qualifying",2)
  lap(r,0,true)
  local s=r:snapshot(9)
  assert(s.drivers[1].id=="2","fastest flying lap must win qualifying")
  near(s.drivers[2].best,7)
  cmd(r,"","session",{phase="race"},10,true)
  assert(r.drivers["2"].grid==1 and not r.drivers["2"].best)
  cmd(r,"","flag",{flag="blue",target="1"},11,true)
  assert(r:snapshot(11).drivers[2].flag=="blue")
  cmd(r,"","flag",{flag="black",target="1"},11,true)
  assert(r:snapshot(12).drivers[2].status=="dsq")
  r:remove("2",12)
  tick(r,13)
  assert(r.phase=="finished")
end

do
  local r=begin()
  local d=r.drivers["1"]
  tick(r,0,car(400,0))
  r:reset("1",1)
  tick(r,2,car(-6,0))
  tick(r,3,car(-6,0))
  tick(r,4,car(-3,0))
  assert(d.penalty==0 and r.logbook[1].code=="jump")
  tick(r,5,car(-3,0))
  tick(r,6,car(2,0))
  assert(d.nextGate==2 and d.lap==0)
  tick(r,7,car(38,40))
  tick(r,8,car(22,40))
  assert(d.penalty==0 and r.logbook[1].code=="gate" and d.lap==0 and d.invalid)
  r:reset("1",9)
  assert(d.penalty==0 and r.logbook[1].code=="reset" and d.nextGate==1)
  tick(r,10,car(5,0))
  tick(r,11,car(-5,0))
  assert(d.nextGate==1,"backwards crossing")
  tick(r,12,car(5,0,10,30))
  assert(d.nextGate==1,"overpass")
  tick(r,13,car(-5,0))
  tick(r,15,car(5,0))
  assert(d.nextGate==1,"telemetry outage")
end

do
  local r=begin("race",1,{rolling=true,minutes=1,laps=1})
  assert(r:snapshot(5).rollingStart)
  lap(r,7)
  assert(r.phase=="race" and not r.rollingStart and r.drivers["1"].lap==1)
  near(r.endsAt,67.5)
  cmd(r,"","flag",{flag="red"},16,true)
  cmd(r,"","restart",{},21,true)
  assert(r.restarting and r.flag=="yellow")
  near(r.endsAt,72.5)
  for i=2,#path do tick(r,64+i,car(path[i][1],path[i][2])) end
  assert(not r.restarting and r.phase=="finished")
end

do
  local r=begin("race",1,{laps=1,mandatory=1,rolling=false})
  lap(r,5)
  assert(r.drivers["1"].penalty==0 and r.logbook[1].code=="mandatory")
  r=begin("race",1,{rolling=false,mandatory=1,laps=2})
  local d=r.drivers["1"]
  cmd(r,"1","order",{fuel=15},4)
  for i=1,6 do tick(r,4+i,car(path[i][1],path[i][2])) end
  tick(r,11,car(-20,-10))
  tick(r,12,car(-10,-10,20))
  assert(d.pit and d.pit.preview and d.inPit and d.penalty==0 and r.logbook[1].code=="speed")
  cmd(r,"1","order",{cancel=true},12)
  assert(not d.pit and not d.order)
  cmd(r,"1","order",{fuel=15},12.2)
  tick(r,13,car(-5,-10,0))
  tick(r,13.6,car(-5,-10,0))
  assert(d.pit and not d.pit.preview)
  local id,done=d.pit.id,d.pit.finish
  assert(not r:command("1","report",{pitId=id,ok=true},14))
  assert(not r:command("1","order",{cancel=true},14))
  for t=14,done,0.5 do tick(r,t,car(-5,-10,0)) end
  tick(r,done+0.1,car(-5,-10,0))
  assert(d.pit,"must wait for result")
  cmd(r,"1","report",{pitId=id,ok=true,message="OK"},done+0.2)
  assert(not d.pit and d.stops==1 and d.pitResult.ok)
  assert(not r:command("1","report",{pitId=id,ok=true},done+0.3))
  tick(r,done+1,car(5,-10))
  assert(d.lap==1 and d.nextGate==2 and d.penalty==0,"pit bypass")
  tick(r,done+2,car(15,-10))
  assert(not d.inPit and d.lap==1 and d.nextGate==2)
end

do
  local r=begin("practice",1)
  tick(r,0,car(8,-10))
  tick(r,1,car(16,-10))
  local d=r.drivers["1"]
  assert(d.lap==0 and d.nextGate==2,"out lap from garage must not score a lap")
  tick(r,601,car(16,-10))
  assert(r.phase=="finished")
end

do
  local r=begin("race",2,{rolling=false,fullRepair=true,fullTime=10})
  local a,b=r.drivers["1"],r.drivers["2"]
  cmd(r,"1","order",{repair="full",consent=true},5)
  cmd(r,"2","order",{tires=true},5)
  tick(r,5,car(-18,-10),car(-19,-10))
  tick(r,6,car(-5,-10,0),car(-5,-10,0))
  tick(r,7,car(-5,-10,0),car(-5,-10,0))
  assert(b.waiting and b.pit.preview and a.pit and not a.pit.preview)
  local at=a.pit.repairEnd
  r:reset("1",at)
  assert(a.penalty==0 and a.pit)
  r:reset("1",at+0.1)
  assert(a.penalty==0 and a.ruling.kind=="review" and not a.pit)
  tick(r,at+0.2,car(-5,-10,0),car(-5,-10,0))
  assert(not b.pit.preview and not b.waiting)
  cmd(r,"2","abort",{},at+1)
  assert(not b.pit and not r.occupied[1])
end

do
  local r=begin("race",2)
  tick(r,5,car(2,0,35),car(4,0,32))
  local function blockage(t) tick(r,t,car(3,0,0),car(5,0,0)) end
  blockage(5.1)
  assert(r.flag=="yellow")
  for t=5.3,9.1,0.2 do blockage(t) end
  assert(r.flag=="doubleYellow")
  for t=9.3,14.1,0.2 do blockage(t) end
  assert(r.flag=="SC" and r.scPending)
  cmd(r,"","sc",{id="0-3"},15,true)
  assert(r.sc=="0-3")
  tick(r,26,car(3,0,0),car(5,0,0))
  assert(r.flag=="VSC" and not r.sc)
  cmd(r,"","flag",{flag="green"},27,true)
  assert(r.flag=="green")
  cmd(r,"","flag",{flag="SC"},28,true)
  tick(r,44)
  assert(r.flag=="VSC","SC spawn timeout")
end

do
  -- 12 drivers, 3 minutes at 20 Hz. A race without a finish plateau
  -- exercises ring retention, snapshots, repeated crossings and tie-breaking.
  local tr=track()
  local r=begin("race",12,{rolling=false,laps=999},tr)
  local route={{-4,0},{40,0},{40,40},{-20,40},{-20,0},{-4,0}}
  local laps=0
  for frame=0,3600 do
    local phase=frame%200
    local ix=1+math.floor(phase/40)
    local p,q=route[ix],route[ix+1]
    local f=(phase%40)/40
    local s={}
    for i=1,12 do s[tostring(i)]=car(p[1]+f*(q[1]-p[1]),p[2]+f*(q[2]-p[2]),20) end
    local t=5+frame*0.05
    r:tick(t,s)
    if frame%4==0 then
      local snapshot=r:snapshot(t)
      assert(#snapshot.drivers==12 and snapshot.drivers[12].id=="12")
      assert(snapshot.drivers[1].lap>=laps)
      laps=snapshot.drivers[1].lap
    end
  end
  assert(laps==17 and r.drivers["1"].penalty==0)
end
