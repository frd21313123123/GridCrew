-- Simulate only the BeamMP edge. Exercise the actual plugin and shared engine.
local time,events,last,packets=0,{},{},{}
local cars={[0]={[0]="0-0:{a}",[1]="0-1:{b}"},[1]={[0]="1-0:{c}"},[2]={}}
local players={[0]="Host",[1]="Racer",[2]="Spectator"}
local docs={
  ["{a}"]={jbm="car",vcf={parts="stock"}},
  ["{b}"]={jbm="pace",vcf={parts="lights"}},
  ["{c}"]={jbm="car",vcf={parts="race"}},
  ["{paint}"]={jbm="car",vcf={parts="race",paints="blue"}},
  ["{changed}"]={jbm="car",vcf={parts="turbo"}}
}
local sent=0
Util={
  JsonDecode=function(raw)
    if raw:find('"admins"') then return {admins={"600"}} end
    return docs[raw]
  end,
  JsonEncode=function(a)
    if not a.drivers then return tostring(a.model).."|"..tostring(a.parts) end
    local key=a.phase..a.flag
    for _,d in ipairs(a.drivers) do key=key..d.status..d.nextGate..d.penalty end
    return key
  end
}
MP={
  Settings={Map=4},
  Get=function(i) assert(i==4) return "/levels/test/info.json" end,
  GetPlayerIdentifiers=function(pid) return {beammp=tostring(600+pid)} end,
  IsPlayerGuest=function(pid) return pid==2 end,
  GetPlayers=function() return players end,
  GetPlayerName=function(pid) return players[pid] or "" end,
  GetPlayerVehicles=function(pid) return cars[pid] end,
  GetPositionRaw=function(pid,vid)
    assert(cars[pid][vid])
    return packets[pid],packets[pid] and "" or "not spawned"
  end,
  CreateTimer=function() return {GetCurrent=function() return time end} end,
  CreateEventTimer=function(name,interval) assert(events[name] and interval==50) end,
  RegisterEvent=function(name,handler)
    events[name]=assert(_G[handler])
  end,
  TriggerClientEventJson=function(pid,name,payload)
    assert(name=="GridCrewState" and players[pid])
    sent=sent+1
    last[pid]=payload
  end
}
local function cmd(pid,id,name,payload)
  docs.command={id=id,name=name,payload=payload}
  events.GridCrewCmd(pid,"command")
  return last[pid]
end
local function tick(dt,x)
  time=time+dt
  packets[0]={tim=time,pos={x,0,0},vel={10,0,0}}
  packets[1]={tim=time,pos={x-1,0,0},vel={10,0,0}}
  events.GridCrewTimer()
end
local function g(x) return {pos={x,0,0},dir={1,0,0},width=8} end
local tr={name="T1",level="test",gates={g(0),g(20)},safety={{0,0,0},{40,0,0},{0,30,0}},
  pitIn=g(1),pitOut=g(29),boxes={g(12)}}
tr.boxes[1].team=1
-- The test runner supplies shared modules from the source tree, before packaging.
local lookup=package.searchpath
package.searchpath=function() return "./server/GridCrewServer/shared/race.lua" end
dofile("server/GridCrewServer/main.lua")
onInit()
package.searchpath=lookup
assert(last[0].admin and not last[1].admin and not last[2].admin)
assert(last[1].version==require('service').version and last[1].pid==1)
assert(events.onConsoleInput('gridcrew status'):find('0%*'))
docs.ping={name='sync',stamp=123.456}
events.GridCrewCmd(1,'ping')
assert(last[1].echo==123.456 and not last[1].track)
docs.legacy={name='join',version='0.1.0',id='1-0',payload={team=1}}
events.GridCrewCmd(1,'legacy')
assert(last[1].error and #last[1].drivers==0)
assert(cmd(1,"0-0","join",{team=1}).error)
assert(cmd(1,"1-0","track",tr).error)
assert(cmd(0,"","track",{level="wrong",gates=tr.gates}).error)
assert(cmd(0,"","track",tr).track.name=="T1" and last[2].track)
assert(cmd(0,"0-0","join",{team=1}).drivers[1].name=="Host")
assert(cmd(0,"0-1","join",{team=1}).error)
assert(cmd(1,'0-0','leave').error)
assert(#cmd(1,'1-0','join',{team=2}).drivers==2)
assert(#cmd(1,'1-0','leave').drivers==1)
assert(cmd(1,"1-0","join",{name="Host",team=2}).drivers[2].name=="Racer")
assert(not cmd(1,"1-0","hello").host)
assert(cmd(0,"","config",{rolling=false}).config.rolling==false)
assert(cmd(0,"","config",{fullRepair=true}).config.fullRepair)
assert(cmd(0,"0-0","order",{repair="full"}).error)
assert(cmd(0,"0-0","order",{repair="full",consent=true}).drivers[1].order.repair=="full")
assert(cmd(0,"0-0","order",{tires=true}).drivers[1].order.tires)
assert(cmd(0,"","session",{phase="race"}).startAt==5)
assert(cmd(1,'1-0','leave').error)
local before=sent
events.GridCrewTimer(1,"malformed")
assert(sent==before)

tick(5,-3)
local sentBeforeGate=sent
tick(.1,.5)
assert(sent>sentBeforeGate and last[1].drivers[1].nextGate==2,'gate must precede the periodic broadcast')
tick(0.2,3)
assert(last[0].drivers[1].nextGate==2 and not last[0].track)
local compact=last[0].drivers[1].pit
assert(compact.preview and not compact.wheels and not compact.finish)
assert(#require("service").plan(last[0].config,compact.order,compact.start,compact.id).wheels==4)
before=sent
tick(0.3,4)
assert(sent==before,"no redundant snapshots")
tick(0.7,4)
assert(sent>before,"heartbeat")
assert(cmd(2,"","hello").track.name=="T1")
assert(cmd(2,"","hello").drivers[1].nextGate==2)
events.onVehicleReset(1,0,"{}")
tick(0.3,6)
assert(last[1].drivers[2].penalty==0 and last[0].logbook[1].code=="reset" and not last[1].logbook)
events.postVehicleEdited(true,1,0,"1-0:{paint}")
tick(0.3,8)
assert(last[1].drivers[2].status=="active")
events.postVehicleEdited(true,1,0,"1-0:{changed}")
tick(0.3,10)
assert(last[1].drivers[2].status=="active" and last[0].logbook[1].code=="setup")
assert(cmd(1,"","penalty",{target="1-0",kind="black"}).error)
assert(cmd(0,"","penalty",{target="1-0",kind="black",caseId=last[0].logbook[1].id}).drivers[2].status=="dsq")
assert(cmd(0,"","flag",{flag="SC"}).host)
assert(not last[1].host and not last[2].host)
assert(cmd(0,"","sc",{id="1-0"}).error)
assert(cmd(0,"","sc",{id="0-1"}).sc=="0-1")
events.onVehicleDeleted(0,1)
tick(0.3,12)
assert(last[0].flag=="VSC")
events.onConsoleInput("gridcrew admin 2")
events.onConsoleInput("gridcrew revoke 0")
assert(last[2].admin)
cmd(2,"","flag",{flag="SC"})
assert(last[2].host)
events.onPlayerDisconnect(2)
assert(last[0].flag=="VSC")
events.onPlayerJoin(2)
assert(not last[2].admin,"reused pid must not inherit temporary privilege")
events.onConsoleInput("gridcrew revoke 0")
assert(not last[0].admin)
assert(cmd(0,"","session",{phase="finished"}).error)
events.onPlayerDisconnect(0)
tick(0.3,15)
assert(last[1].phase=="finished")
events.GridCrewCmd(1,"invalid")
assert(last[1].error)
before=sent
events.GridCrewCmd(1,string.rep("x",8192))
assert(sent==before)

-- Pre-stage a single car before the console assigns a practice organiser.
events.onPlayerJoin(0)
assert(cmd(0,"","session",{phase="practice"}).phase=="practice")
events.onConsoleInput("gridcrew revoke 0")
tick(1.3,17)
local guest=cmd(1,"","hello")
assert(guest.host and guest.standby and not guest.admin and not guest.logbook)
assert(cmd(1,"","sc",{id="1-0",step="ready"}).error)
cars[1][1]="1-1:{b}"
assert(cmd(1,"","sc",{id="1-1",step="ready"}).sc=="1-1")
assert(cmd(1,"","sc",{id="1-1",step="track"}).error)
assert(cmd(1,"","flag",{flag="SC"}).error)
assert(cmd(1,"","penalty",{target="1-0",kind="time",seconds=5}).error)
assert(cmd(0,"","sc",{id="0-1",step="ready"}).error)
events.onConsoleInput("gridcrew admin 1")
assert(last[1].admin and last[1].host and not last[1].standby and last[1].sc=="1-1")
assert(cmd(1,"","flag",{flag="SC"}).control.mode=="deploy")
events.onPlayerDisconnect(1)
assert(last[0].flag=="VSC" and not last[0].sc)
print("Single parked standby without administrator rights, promotion and safe host loss OK")
