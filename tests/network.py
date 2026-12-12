"""Cross-VM transport test. Does not connect to a real BeamMP server.
Real server entry point (Lua 5.3) and GE entry points (LuaJIT) in independent
states. Only the game world, clock, vehicles and transport APIs are emulated.
"""
import json
from pathlib import Path
import sys
import os
from collections import deque
ROOT=Path(__file__).resolve().parents[1]
os.chdir(ROOT)
sys.path.insert(0,str(ROOT/'.tools'))
from lupa import lua53,luajit21

def plain(value):
    if not hasattr(value,'items'):
        return value
    d={k:plain(v) for k,v in value.items()}
    if all(isinstance(k,int) for k in d) and set(d)==set(range(1,len(d)+1)):
        return list(d.values()) if not d else [d[i+1] for i in range(len(d))]
    return d

def encode(table):
    return json.dumps(plain(table),ensure_ascii=False,allow_nan=False,separators=(',',':'),sort_keys=True)

def init(vm):
    g=vm.globals()
    g.encode=encode
    g.decode=lambda x:vm.table_from(json.loads(x),recursive=True)
    vm.execute("package.path='./shared/?.lua;./client/lua/?.lua;./?.lua;'..package.path")
    return g

server=lua53.LuaRuntime(unpack_returned_tuples=True)
sv=init(server)
clients={}
incoming,outgoing=deque(),deque()
stats={'count':0,'biggest':0}
def packet(pid,event,payload):
    assert event=='GridCrewState'
    m=encode(payload)
    stats['count']+=1
    stats['biggest']=max(stats['biggest'],len(m.encode()))
    outgoing.append((pid,m))
    return True,''

sv.packet=packet
server.execute('''
time=0
Util={JsonDecode=decode, JsonEncode=encode}
events={}
MP={
 Settings={Map=1},Get=function() return "/levels/hirochi_raceway/info.json" end,
 GetPlayerIdentifiers=function(i) return {beammp=tostring(31000+i)} end,
 IsPlayerGuest=function() return false end,GetPlayers=function() return {} end,
 GetPlayerName=function(i) return 'Пилот '..i end,
 GetPlayerVehicles=function(i)
   local list={[0]=i..'-0:{"jbm":"etkc"}'}
   if i==0 then list[1]='0-1:{"jbm":"etkc"}' end
   return list
 end,
 GetPositionRaw=function(i,vid)
   if i==0 and vid==1 then return {tim=time,pos=demo.scBay.pos,vel={0,0,0}},"" end
   assert(vid==0)
   return {tim=time,pos=demo.boxes[i+1].pos,vel={0,0,0}},""
 end,
 CreateTimer=function() return {GetCurrent=function() return time end} end,
 CreateEventTimer=function(n,t) assert(t==50 and events[n]) end,
 RegisterEvent=function(n,f) events[n]=assert(_G[f]) end,
 TriggerClientEventJson=packet
}
dofile("server/GridCrewServer/main.lua")
onInit()
''')
demo=json.loads(Path('client/gridcrew/hirochi.json').read_text(encoding='utf8'))
sv.demo=server.table_from(demo,recursive=True)
client_code='''
local base='/lua/ge/extensions/gridcrew/'
package.loaded[base..'service']=require('service')
package.loaded[base..'race']=require('race')
local function noop() end
local function object(id)
  return {getID=function() return id end,getJBeamFilename=function() return 'etkc' end,
      getPosition=function()
        local box=demo.boxes[math.min(pid+1,12)].pos
        return observedPos or {x=box[1],y=box[2],z=box[3]}
      end,
      getVelocity=function() return {length=function() return 0 end} end}
end
function getObjectByID(id) return object(id) end
function getMissionFilename() return '/levels/hirochi_raceway/main.level.json' end
function getCurrentLevelIdentifier() return 'hirochi_raceway' end
local function localId(i) return 100+i*2+pid end
be={getPlayerVehicle=function() return object(localId(pid)) end}
MPCoreNetwork={isMPSession=function() return true end,getCurrentServer=function() return {} end}
MPVehicleGE={
 isOwn=function(id) return id==localId(pid) end,
 getServerVehicleID=function(id) assert(id==localId(pid));return pid..'-0' end,
 getVehicleByServerID=function(key)
   local i=tonumber(key:match('^(%d+)%-0$'))
   return i and {gameVehicleID=localId(i)}
 end}
jsonEncode=encode
jsonDecode=decode
function TriggerServerEvent(k,p) sendToServer(k,p) end
function AddEventHandler(k,fn) assert(k=='GridCrewState');receive=fn end
function log(level,tag,msg) if level=='E' then error(msg) end end
guihooks={trigger=function(k,p) if k=='GridCrewView' then view=p end end}
local actual={ready=true,canTires=true,canFuel=true,capacity=60,fuel=22}
function setFailures(mask) actual.burstMask=mask end
package.loaded[base..'physics']={update=function(v,d,now,cfg,limit)
    limiter=limit
    assert(v:getID()==localId(pid))
    if d then
      assert(d.id==pid..'-0')
      if d.pit and not d.pit.preview then
        local mask=0
        for _,w in ipairs(d.pit.wheels) do
          if now>=w.fitAt then
            local bit=2^(w.index-1)
            mask=mask+bit
            if actual.burstMask and math.floor(actual.burstMask/bit)%2==1 then
              actual.burstMask=actual.burstMask-bit
            end
          end
        end
        if mask>0 then actual.work={pitId=d.pit.id,fitted=mask} end
        if now>=d.pit.finish-.2 then
          actual.report={ok=true,pitId=d.pit.id,fitted=mask,message="Подтверждено"}
        end
      end
    end
  end,status=function() return actual end,clear=function() limiter=nil; detached=(detached or 0)+1 end,remove=noop}
package.loaded[base..'crew']={beginFrame=function() rendered={};waiting={};rims={} end,
  endFrame=noop,clear=noop,mounted=function(v,d)
    if d.fit then rims[d.id]=d.fit end
  end,wait=function(v,d,now,cfg,box)
    assert(box.team==d.team and not waiting[d.team])
    waiting[d.team]=d.id
  end,
  draw=function(v,d,now)
    assert(v:getID()==localId(tonumber(d.id:match('^%d+'))))
    if d.pit.preview then return end
    assert(d.pit.box.team==d.team and #d.pit.wheels==4)
    assert(d.pit.stopXY and #d.pit.stopXY==2)
    local idx=0
    for i,w in ipairs(d.pit.wheels) do
      if now>=w.start and now<w.finish then idx=i end
    end
    rendered[d.id]={d.pit.id,idx,d.pit.start,d.pit.finish,d.pit.fuelEnd,d.pit.wheels,d.pit.stopXY,d.pit.order.trimFront,d.pit.order.trimRear}
  end}
-- Real director, simulated world. All peers see the same server vehicle
-- with different local IDs. Only the host can create it and send AI inputs.
local vec={}
vec.__index=vec
function vec3(x,y,z) return setmetatable({x=x,y=y,z=z},vec) end
function vec.__add(a,b) return vec3(a.x+b.x,a.y+b.y,a.z+b.z) end
function vec.__mul(a,n) return vec3(a.x*n,a.y*n,a.z*n) end
function quatFromDir(f) return f end
function createVehiclePaint() return {} end
local paceId=9000+pid
local bay=demo.scBay.pos
local aiCar=object(paceId)
function aiCar:getPosition()return vec3(bay[1],bay[2],bay[3])end
function aiCar:isReady()return true end
function aiCar:setDynDataFieldbyName(k,i,s)self[k]=s end
function aiCar:getDynDataFieldbyName(k,i)return self[k]end
function aiCar:queueLuaCommand(s)
  assert(pid==0)
  local v=tonumber(s:match('([%d%.]+)%)$'))
  assert(v)
  requestedSpeed=v
end
function aiCar:delete()deleted=true end
core_vehicles={spawnNewVehicle=function(model,opt)
  assert(pid==0 and model=='etkc' and not opt.autoEnterVehicle)
  assert(math.abs(opt.pos.x-bay[1])<.001 and math.abs(opt.pos.y-bay[2])<.001)
  spawned=(spawned or 0)+1
  return aiCar
end}
function getObjectByID(id) return id==paceId and aiCar or object(id) end
local isOwn,byID,serverID=MPVehicleGE.isOwn,MPVehicleGE.getVehicleByServerID,MPVehicleGE.getServerVehicleID
MPVehicleGE.isOwn=function(id)return pid==0 and id==paceId or isOwn(id)end
MPVehicleGE.getVehicleByServerID=function(key)
  if key=='0-1' then return {gameVehicleID=paceId} end
  return byID(key)
end
MPVehicleGE.getServerVehicleID=function(id)
  if id==paceId then return '0-1' end
  return serverID(id)
end
package.loaded[base..'crew'].pace=function(car,state,now)
  assert(car:getID()==paceId and state.sc=='0-1')
  lastMode=state.control.mode
end
package.loaded[base..'director']=require('ge/extensions/gridcrew/director')
package.loaded[base..'bots']={clear=noop}
package.loaded[base..'editor']={reset=noop,draw=noop,info=noop,profile=noop,close=noop,
  load=function() return demo end}
client=dofile('client/lua/ge/extensions/gridcrew/main.lua')
client.onUpdate(.05,.05)
client.ui({op='show'})
'''
def connect(pid):
    def send(k,m):
        assert k=='GridCrewCmd' and isinstance(m,str)
        incoming.append((pid,m))
    vm=luajit21.LuaRuntime(unpack_returned_tuples=True)
    g=init(vm)
    g.sendToServer=send
    g.pid=pid
    g.demo=vm.table_from(demo,recursive=True)
    vm.execute(client_code)
    clients[pid]=(vm,g)
    sv.events.onPlayerJoin(pid)

def deliver():
    while incoming:
        p,m=incoming.popleft()
        sv.events.GridCrewCmd(p,m)
    while outgoing:
        p,m=outgoing.popleft()
        if p in clients:
            clients[p][1].receive(m)
def ui(pid,op,**kw):
    vm,g=clients[pid]
    g.client.ui(vm.table_from(dict(op=op,data=kw),recursive=True))
    deliver()
def tick(n=1):
    for i in range(n):
        sv.time=round(sv.time+.05,3)
        sv.events.GridCrewTimer()
        deliver()
        for vm,g in clients.values():g.client.onUpdate(.05,.05);g.client.onPreRender()
        deliver()
def standings():
    return [plain(g.view.state.drivers) for vm,g in clients.values()]

for i in range(12):connect(i)
deliver()
sv.events.onConsoleInput('gridcrew admin 0')
deliver()
tick(4)
ui(0,'load',file='@demo',apply=True)
ui(0,'config',tireTime=11,lift=True,wearRate=1.75,blankets=True,trackHeat=-3)
for i,b in enumerate(demo['boxes']):ui(i,'join',team=b['team'])
ui(0,'session',phase='practice')
clients[6][1].setFailures(9)  # left front and right rear on the same car
for i in range(12):
    ui(i,'order',tires=True,compound='Hard',fuel=i+1,trimFront=-5*(1+i%4),trimRear=5*(1+i%3))
tick(67)
connect(12)
deliver()
tick(6)
assert clients[0][1].spawned==1 and clients[0][1].requestedSpeed==0
assert all(g.lastMode=='ready' and g.view.state.sc=='0-1' and g.view.state.control.mode=='ready'
           for _,g in clients.values()), 'standby must reach late joiners'
assert all(not g.spawned for i,(_,g) in clients.items() if i!=0)
frames=[plain(g.rendered) for vm,g in clients.values()]
assert len(frames[0])==12 and all(f==frames[0] for f in frames),[len(f) for f in frames]
for _,g in clients.values():
    rules=g.view.state.config
    assert rules.wearRate==1.75 and rules.blankets and rules.trackHeat==-3
for id,work in frames[-1].items():
    i=int(id.split('-')[0])
    assert work[7:]==[-5*(1+i%4),5*(1+i%3)]
# Drivers booked from rest: all twelve crews must still be preparing
# before the first nut, including on the late observer's first snapshot.
assert all(d[1]==0 and d[5][0]['start']>sv.time for d in frames[0].values())
def failures(mask):
    for rows in standings():
        assert len(rows)==12
        assert all(d.get('burstMask',0)==(mask if d['id']=='6-0' else 0) for d in rows)
failures(9)  # includes the observer who arrived after the punctures
race_id=clients[6][1].view.state.raceId
for src,who,mask,rid in [(5,6,0,race_id),(6,6,16,race_id),(6,6,3.5,race_id),
                         (6,6,0,race_id-1),(6,6,'0',race_id)]:
    sv.events.GridCrewCmd(src,json.dumps(dict(name='burst',id=f'{who}-0',payload=dict(mask=mask,raceId=rid))))
    assert outgoing and json.loads(outgoing[-1][1])['error']
    deliver()
failures(9)
tick(27)
frames=[plain(g.rendered) for vm,g in clients.values()]
assert len(frames[0])==12 and all(f==frames[0] for f in frames)
assert all(d[1]==1 for d in frames[0].values())
assert clients[12][1].view.track==demo['name']
assert clients[0][1].view.state.admin and not clients[1][1].view.state.admin
tick(108)
frames=[plain(g.rendered) for vm,g in clients.values()]
assert all(f==frames[0] for f in frames) and all(d[1]==3 for d in frames[0].values())
partial=[plain(g.rims) for vm,g in clients.values()]
assert len(partial[0])==12 and all(m==partial[0] for m in partial)
assert all(f==['','Hard','','Hard'] for f in partial[0].values()),partial[0]
failures(1)  # NASCAR's first wave fitted the right rear only
assert all(clients[i][1].limiter==demo['limit'] for i in range(12))
tick(161)
views=standings()
assert len(views[0])==12 and all(v==views[0] for v in views)
assert all(d['stops']==1 and d['pitResult']['ok'] for d in views[0]),views[0][0]
assert all(d['fit']==['Hard']*4 for d in views[0])
failures(0)
print('OK: owner-only burst telemetry, late observer, selected refits, no extra stop credit')
for vm,g in clients.values():
    assert len(plain(g.waiting))==12
    assert len(plain(g.rims))==12
    assert all(f==['Hard']*4 for f in plain(g.rims).values())
# A confirmed set follows a car that withdraws and returns. Vehicle and
# connection IDs can be reused, so dropping either must drop the stored set.
def by_id(pid):
    return [next(d for d in v if d['id']==f'{pid}-0') for v in standings()]
ui(8,'leave')
tick(4)
assert all(len(v)==11 for v in standings())
ui(8,'join',team=9)
tick(4)
assert all(d['fit']==['Hard']*4 and d['stops']==0 for d in by_id(8))
ui(8,'leave')
sv.events.onVehicleDeleted(8,0)
ui(8,'join',team=9)
tick(4)
assert all(not d.get('fit') for d in by_id(8))
ui(9,'leave')
sv.events.onPlayerDisconnect(9)
sv.events.onPlayerJoin(9)
ui(9,'join',team=10)
tick(4)
assert all(not d.get('fit') for d in by_id(9))
# Cross the pit-out line on the owner's screen before the position has
# reached BeamMP. A delayed packet should not produce a one-frame flash
# of the limiter, nor should a prediction override the server indefinitely.
vm,own=clients[4]
def move_at_gate(distance):
    gate=demo['pitOut']
    pos=[p+distance*a for p,a in zip(gate['pos'],gate['dir'])]
    own.observedPos=vm.table_from(dict(zip('xyz',pos)))
    tick()
move_at_gate(-.5)
assert own.limiter==demo['limit']
move_at_gate(.5)
assert own.limiter is None
tick(7)
assert own.limiter is None and clients[5][1].limiter==demo['limit']
tick(15)
assert own.limiter==demo['limit']
ui(1,'flag',flag='SC')
tick(4)
assert all(g.view.state.flag=='green' for _,g in clients.values())
ui(0,'flag',flag='SC')
tick(4)
assert clients[0][1].view.state.host
assert clients[0][1].requestedSpeed>0 and clients[0][1].spawned==1
assert all(g.view.state.control.mode=='deploy' and g.lastMode=='deploy' and g.view.state.sc=='0-1'
           for _,g in clients.values())
assert all(not g.requestedSpeed for i,(_,g) in clients.items() if i!=0)
ui(1,'penalty',kind='time',seconds=30,target='0-0')
tick(3)
assert all(x['penalty']==0 for x in standings()[0])
ui(0,'penalty',kind='time',seconds=5,target='1-0')
tick(3)
assert all(next(x for x in row if x['id']=='1-0')['penalty']==5 for row in standings())
assert clients[0][1].view.state.logbook[1].decision=='time'
assert not any(g.view.state.logbook for i,(_,g) in clients.items() if i!=0)
print('OK: one parked SC, host AI, late observers, roles, private steward log and synchronised penalty')
del clients[0]
sv.events.onPlayerDisconnect(0)
deliver()
tick(4)
assert all(g.view.state.flag=='VSC' for vm,g in clients.values())
# Stop delivering state to one driver while the vehicle remains in lane.
# The watchdog must detach and free the pedal override on the owner alone.
vm,own=clients[5]
before=own.detached or 0
assert own.limiter==demo['limit']
for _ in range(90):
    own.client.onUpdate(.05,.05)
    own.client.onPreRender()
assert own.limiter is None and own.detached==before+1 and not own.view.online
assert clients[6][1].limiter==demo['limit']
print('OK: exit prediction, stale-packet recovery and owner-only disconnect cleanup')
print('OK: 1 Lua 5.3 server, 12 LuaJIT GE clients + late observer, identical pit timings, owner-only changes, 12 limiters, partial wheels, 12 results + resting crews, host loss -> VSC')
print('JSON packets',stats['count'],'peak encoded bytes',stats['biggest'])
