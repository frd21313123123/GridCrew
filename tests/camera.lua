local v={}
v.__index=v
function vec3(x,y,z) return setmetatable({x=x,y=y,z=z},v) end
function v.__add(a,b) return vec3(a.x+b.x,a.y+b.y,a.z+b.z) end
function v.__sub(a,b) return vec3(a.x-b.x,a.y-b.y,a.z-b.z) end
function v.__unm(a) return vec3(-a.x,-a.y,-a.z) end
function v:dot(b) return self.x*b.x+self.y*b.y+self.z*b.z end
function v.__mul(a,b) return vec3(a.x*b,a.y*b,a.z*b) end
function v:length() return math.sqrt(self.x^2+self.y^2+self.z^2) end
function v:normalized() return self*(1/self:length()) end
function v:cross(b) return vec3(self.y*b.z-self.z*b.y,self.z*b.x-self.x*b.z,self.x*b.y-self.y*b.x) end
function quatFromDir(f,u) return {x=f.x,y=f.y,z=f.z,w=0} end
local free,entered,exited=false,0,0
commands={isFreeCamera=function() return free end,
  setFreeCamera=function() free=true;entered=entered+1 end,
  setGameCamera=function() free=false;exited=exited+1 end}
local last,wall,z=nil,nil,.4
core_camera={setPosRot=function(_,...) last={...} end}
function castRayStatic(p,dir,length) return wall or length end
local car={getPosition=function() return vec3(0,0,z) end,getDirectionVector=function() return vec3(0,1,.02) end}
local cam=require('ge/extensions/gridcrew/director')
local d={pit={id='a',start=10,finish=30,tireStart=12}}
cam.camera(car,d,9,true)
assert(not last)
cam.camera(car,d,13,true)
local base=last
z=.515
cam.camera(car,d,13,true)
assert(free and entered==1)
for i,n in ipairs(last) do assert(n==base[i]) end
wall=2
cam.camera(car,d,13,true)
assert(last[3]<base[3])
cam.camera(car,d,14,false)
assert(not free and exited==1)
free=true
cam.camera(car,d,15,true)
cam.clear()
assert(free and entered==1 and exited==1)
free,wall=false,nil
-- A long repair must not introduce a sudden cut.
for _,duration in ipairs({3,6,12,16,60}) do
  local p={id=duration,start=10,finish=15+duration,repairStart=11,repairEnd=11+duration,
    order={repair='full'}}
  local before
  for i=0,math.ceil((p.finish-p.start)*60)-1 do
    cam.camera(car,{pit=p},p.start+i/60,true)
    local pos=vec3(last[1],last[2],last[3])
    assert(pos:length()>4.6)
    if before then assert((before-pos):length()<.46,'instantaneous camera cut') end
    before=pos
  end
  cam.clear()
end
-- Orbit to a panel without travelling through the vehicle.
for i,normal in ipairs({vec3(1,0,0),vec3(-1,0,0),vec3(0,1,0),vec3(0,-1,0)}) do
  local p={id='panel'..i,start=0,finish=19,repairStart=1.25,repairEnd=16.25,
    order={repair='full'}}
  local panel={point=normal*(i<=2 and .96 or 2.15)+vec3(0,0,.81),inward=-normal}
  local before
  for j=0,18*60 do
    cam.camera(car,{pit=p},j/60,true,j>=76 and panel or nil)
    local pos=vec3(last[1],last[2],last[3])
    assert(math.abs(pos.x)>1.14 or math.abs(pos.y)>2.38,'camera inside body')
    if before then assert((before-pos):length()<.46,'instantaneous panel camera cut') end
    if j==300 then
      assert(pos:dot(normal)>2 and (pos-panel.point):length()<2.4,'wrong side of dent')
    end
    before=pos
  end
  cam.clear()
end
