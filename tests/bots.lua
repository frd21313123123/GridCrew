local bots=require('ge/extensions/gridcrew/bots')
local race=require('race').new(require('service'))
local objects,uid,teleports={},100,0
function vec3(x,y,z) return {x=x,y=y,z=z} end
function quatFromDir(f) return f end
function getObjectByID(id) return objects[id] end
local failSpawn
core_vehicles={
  spawnNewVehicle=function(model,opt)
    if failSpawn then return nil end
    assert(model=='etkc' and not opt.autoEnterVehicle)
    uid=uid+1
    local c={pos=opt.pos,id=uid,speed=0}
    function c:getID() return self.id end
    function c:isReady() return true end
    function c:getDynDataFieldbyName(k) return self[k] end
    function c:setDynDataFieldbyName(k,_,value) self[k]=value end
    function c:getPosition() return self.pos end
    function c:getVelocity() return {length=function() return self.speed end} end
    function c:delete() objects[self.id]=nil end
    function c:queueLuaCommand(msg)
      local x,y,z,s=msg:match('ai.setSlotTrafficTarget%(([^,]+),([^,]+),([^,]+),([^%)]+)%)')
      assert(tonumber(x) and tonumber(y) and tonumber(z) and tonumber(s))
      self.aim,self.limit={tonumber(x),tonumber(y)},tonumber(s)
    end
    objects[uid]=c
    return c
  end
}
spawn={safeTeleport=function(c,pos) c.pos=pos teleports=teleports+1 end}
local function gate(x,y,dx)
  return {pos={x,y,0},dir={dx or 1,0,0},width=6}
end
local box=gate(140,12)
box.team=3
local route={{-80,0,0},{220,0,0},{220,100,0},{-80,100,0}}
local raw={name='Solo',route=route,gates={gate(0,0),gate(110,100,-1)},limit=45,
  grid={gate(-9,2),gate(-16,-2)},boxes={box},pitIn=gate(100,8),pitOut=gate(180,8),
  pitLine={{100,8,0},{110,8,0},{135,8,0},{170,8,0},{180,8,0}}}
local now=0
assert(race:command('self','track',raw,now,true))
local track=race.track
assert(race:command('self','join',{team=3,name='Player'},now))
assert(race:command('self','config',{mandatory=1,laps=2,rolling=false,tireTime=8},now,true))
assert(not bots.spawn(12,track,race,now))
failSpawn=true
assert(not bots.spawn(1,track,race,now) and not race.drivers['bot-1'])
failSpawn=false
assert(bots.spawn(2,track,race,now))
assert(bots.get('bot-1') and bots.get('bot-2') and not bots.get('self'))
assert(bots.spawn(1,track,race,now))
assert(not bots.get('bot-2'))
local car=bots.get('bot-1')
assert(car.pos.x==-16)
local physics={status=function(id)
  assert(id==car.id)
  return {wear=0.1,canFuel=true,canTires=true,capacity=50,fuel=6}
end}
local function tick(x,y,speed,dt)
  if x then car.pos=vec3(x,y,0) end
  car.speed=speed or 0
  dt=dt or 0.1
  now=now+dt
  local samples={}
  bots.samples(samples)
  assert(samples['bot-1'].speed==car.speed)
  race:tick(now,samples)
  bots.update(dt,track,race,race:snapshot(now),now,physics)
end
tick()
assert(car.limit==0)
assert(race:command('self','session',{phase='race'},now,true))
assert(not bots.spawn(1,track,race,now))
for i=1,49 do tick() end
assert(teleports==1 and car.limit==0)
for i=1,4 do tick() end
assert(car.limit>0 and car.aim[1]>-16)
assert(race:command('self','flag',{flag='red'},now,true))
tick()
assert(car.limit==0)
assert(race:command('self','flag',{flag='green'},now,true))
tick(-8,0,8)
tick(2,0,15)
local d=race.drivers['bot-1']
assert(d.order and d.order.tires and d.order.fuel==-1 and d.order.space==44)
tick(20,0,18)
tick(40,0,15)
tick(55,0,12)
tick(67,0,10)
assert(car.aim[2]>0 and car.limit<12.5)
tick(80,4,10)
tick(96,8,10)
tick(102,8,9)
assert(d.inPit and d.pit.preview)
tick(120,8,8)
tick(132,11,5)
assert(car.limit<7)
for i=1,8 do tick(139.5,12,0) end
assert(car.limit==0 and d.pit and not d.pit.preview)
while now<d.pit.finish do tick() end
assert(race:command(d.id,'report',{pitId=d.pit.id,ok=true,message='Done'},now,false))
tick()
assert(car.limit>0 and d.stops==1)
tick(150,11,5)
tick(170,8,8)
tick(182,8,9)
assert(not d.inPit and d.penalty==0 and teleports==1)
assert(race:command('self','session',{phase='finished'},now,true))
tick()
assert(car.limit==0)
-- A separate drive-through stays on the straight pit lane even with a
-- new order for mechanical work. It must not steer into the T3 box.
assert(race:command('self','session',{phase='practice'},now,true))
tick()
d=race.drivers['bot-1']
assert(race:command('self','penalty',{target=d.id,kind='drive'},now,true))
assert(race:command(d.id,'order',{tires=true},now,false))
tick(-8,0,8)
tick(2,0,15)
tick(20,0,18)
tick(40,0,15)
tick(55,0,12)
tick(67,0,10)
tick(80,4,10)
tick(96,8,10)
tick(102,8,9)
assert(d.inPit and d.sanction.attempt and not d.pit)
for x=110,170,5 do
  tick(x,8,8)
  assert(car.limit>0 and math.abs(car.aim[2]-8)<.01 and not d.pit)
end
tick(182,8,9)
assert(not d.inPit and not d.sanction and d.order and d.stops==0)
bots.clear(race)
assert(not next(objects) and not bots.get('bot-1'))
