-- Exercise the real GE entry point with two BeamMP avatars. No raw MP network or
-- running BeamNG required. The server may deliver its first snapshot mid-stop.
local base='/lua/ge/extensions/gridcrew/'
local S=require('service')
package.loaded[base..'service']=S
package.loaded[base..'race']=require('race')
local function nop() end
local function car(id)
  return {getID=function() return id end,getJBeamFilename=function() return 'etkc' end,
    getVelocity=function() return {length=function() return 0 end} end}
end
local world={[12]=car(12),[23]=car(23)}
local ownership,seen,err,view,clearCount,drawn=nil,{},nil,nil,0,{}
local onState
package.loaded[base..'physics']={update=function(v,d) assert(v==world[12]) ownership=d and d.id end,
  clear=function() clearCount=clearCount+1 end,remove=nop,receiveVehicle=nop,
  status=function() return {ready=true,canTires=true,canFuel=true,capacity=60,fuel=22} end}
package.loaded[base..'crew']={beginFrame=nop,endFrame=nop,clear=nop,mounted=nop,wait=nop,draw=function(v,d,now)
  assert(d.pit.box.team==d.team and d.pit.finish>now and d.pit.start<now)
  assert(#d.pit.wheels==4)
  drawn[d.id]=v:getID()
end}
package.loaded[base..'editor']={reset=nop,draw=nop,info=nop,profile=nop,close=nop}
package.loaded[base..'director']={grid=nop,camera=nop,safety=nop,clear=nop}
package.loaded[base..'bots']={clear=nop}
be={getPlayerVehicle=function() return world[12] end}
function getMissionFilename() return '/levels/test/main.level.json' end
function getCurrentLevelIdentifier() return 'test' end
function getObjectByID(id) return world[id] end
MPVehicleGE={
  isOwn=function(id) return id==12 end,
  getServerVehicleID=function(id) if id==12 then return '0-0' end end,
  getVehicleByServerID=function(id) return {gameVehicleID=id=='0-0' and 12 or 23} end}
MPCoreNetwork={isMPSession=function() return true end,getCurrentServer=function() return {} end}
function jsonEncode(p) return p end
function AddEventHandler(event,f) assert(event=='GridCrewState');onState=f end
function TriggerServerEvent(event,p) assert(event=='GridCrewCmd');seen[p.name]=p end
function log(_,_,s) err=s end
guihooks={trigger=function(k,p) if k=='GridCrewView' then view=p end end}
local applied=0
MPVehicleGE.getVehicles=function()
  return {a={spawnQueue={}},b={editQueue={}},c={}}
end
MPVehicleGE.applyQueuedEvents=function() applied=applied+1 end
local m=dofile('client/lua/ge/extensions/gridcrew/main.lua')
m.onUpdate(0.1,0.1); m.onPreRender(); assert(not err,err)
assert(onState and seen.hello)
local function g(x,i) return {pos={x,2,3},dir={0,1,0},team=i} end
local snap={now=30,config=S.defaults('GT'),trackVersion=1,admin=false,drivers={},phase='practice',
  track={level='test',name='Test',gates={g(1),g(15)},pitIn=g(-2),pitOut=g(20),boxes={g(2,1),g(6,2)}}}
for i=1,2 do
  snap.drivers[i]={id=(i-1)..'-0',team=i,status='active',pit={id='stop'..i,start=26,order={tires=true,fuel=0,repair='none'}}}
end
onState(snap)
m.ui({op='show'})
m.onUpdate(.1,.1); m.onPreRender()
assert(not err,err)
assert(ownership=='0-0' and drawn['0-0']==12 and drawn['1-0']==23)
assert(view.mp and view.online and view.track=='Test')
assert(view.queue==2 and seen.hello.version==S.version and seen.hello.stamp)
m.ui({op='syncCars'})
assert(applied==1)
local ref=world[12].getVelocity
world[12].getVelocity=function() return {length=function() return 5 end} end
m.ui({op='syncCars'})
assert(applied==1)
world[12].getVelocity=ref
m.ui({op='order',data={tires=true,compound='Hard',fuel=-1}})
assert(seen.order.id=='0-0' and seen.order.payload.space==38)
local n=clearCount
m.onUpdate(4.5,0); m.onPreRender()
assert(not err,err)
assert(clearCount>n and not view.online)
onState({now=120,boot=10,echo=4.5,version=S.version,drivers={},trackVersion=0,config=S.defaults('GT')})
m.onUpdate(.1,.1)
assert(view.online and view.ping and view.ping>0 and view.now>120.1)
onState({now=1,boot=11,version=S.version,drivers={},trackVersion=0,config=S.defaults('GT')})
m.onUpdate(.1,.1)
assert(view.online and view.now<2 and not view.ping)
onState({now=2,boot=11,version='2.0.0',drivers={},trackVersion=0,config=S.defaults('GT')})
m.onUpdate(.25,.25)
assert(not view.online and view.message:find('2%.0%.0'))
m.onExtensionUnloaded()
