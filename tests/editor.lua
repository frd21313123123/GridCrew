local R=require('race')
package.loaded['/lua/ge/extensions/gridcrew/race']=R
local E=require('ge/extensions/gridcrew/editor')
local v={};v.__index=v
function vec3(x,y,z) return setmetatable({x=x,y=y,z=z},v) end
function v.__add(a,b) return vec3(a.x+b.x,a.y+b.y,a.z+b.z) end
function v.__sub(a,b) return vec3(a.x-b.x,a.y-b.y,a.z-b.z) end
function v.__unm(a) return vec3(-a.x,-a.y,-a.z) end
function v.__mul(a,b) return vec3(a.x*b,a.y*b,a.z*b) end
function v:dot(b) return self.x*b.x+self.y*b.y+self.z*b.z end
function v:cross(b) return vec3(self.y*b.z-self.z*b.y,self.z*b.x-self.x*b.z,self.x*b.y-self.y*b.x) end
function v:length() return math.sqrt(self:dot(self)) end
function v:distance(q) return (self-q):length() end
function v:normalized() return self*(1/self:length()) end
function deepcopy(t)
  if type(t)~='table' then return t end
  local n={}
  for k,o in pairs(t) do n[k]=deepcopy(o) end
  return n
end
local function nop() end
debugDrawer={drawLine=nop,drawSphere=nop,drawTextAdvanced=nop}
ColorF,ColorI,String=nop,nop,tostring
local files,cam={},false
FS={directoryExists=function() return true end,findFiles=function()
  local a={};for k in pairs(files) do a[#a+1]=k end; return a
end}
function jsonWriteFile(path,t) files[path]=deepcopy(t) return true end
function jsonReadFile(path) return deepcopy(files[path]) end
function getCurrentLevelIdentifier() return 'test' end
commands={setFreeCamera=function() cam=true end,setGameCamera=function() cam=false end,isFreeCamera=function() return cam end}
core_camera={getPosition=function() return vec3(10,12,10) end,getForward=function() return vec3(0,.6,-.8) end}
function castRayStatic(p,d) return -p.z/d.z end
local pos=vec3(0,0,0)
local c={getPosition=function() return pos end,getDirectionVector=function() return vec3(0,1,0) end,
  getJBeamFilename=function() return 'mockcar' end}
local function action(op,kind,index,params)
  local a=params or {}
  a.op,a.kind,a.index=op,kind,index
  return E.action(a,c)
end
E.reset()
action('record','route')
for _,xy in ipairs({{0,0},{100,0},{100,100},{0,100},{0,5}}) do
  pos=vec3(xy[1],xy[2],0)
  E.draw(nil,nil,c,false,true)
end
action('record')
assert(E.info().gates==4 and E.info().safety==5 and E.info().route==5)
action('grid',nil,nil,{count=12})
assert(E.info().grid==12)
action('record','pitLine')
for i=1,6 do pos=vec3(10*i,-5,0); E.draw(nil,nil,c,false,true) end
action('record')
assert(E.info().pitIn and E.info().pitOut)
action('camera'); E.draw(nil,nil,c,false,true)
action('add','boxes',1,{team=3})
action('fuelStand','boxes',1)
action('airStand','boxes',1)
action('crewSpot','boxes',1)
assert(E.track.boxes[1].pos[2]==19.5 and E.track.boxes[1].dir[2]==1)
action('camera');assert(not cam)
action('reverse','boxes',1); assert(E.track.boxes[1].dir[2]==-1)
action('undo'); assert(E.track.boxes[1].dir[2]==1)
action('save',nil,nil,{name='Мой круг',width=14,limit=60})
assert(#E.info().files==1)
action('new')
assert(R.validateTrack(assert(E.load('Мой круг'))))
assert(E.track.boxes[1].fuelStand[1]==10 and E.track.boxes[1].crewSpot[2]==19.5)
local bad=deepcopy(E.track)
bad.boxes[1].airStand={1000,0,0}
assert(not R.validateTrack(bad))
action('clearStation','boxes',1)
assert(not E.track.boxes[1].crewSpot)
assert(not E.load('../wrong'))
files['/settings/gridcrew/bad.circuit.json']={version=1,level='test',gates={{pos='bad'}}}
assert(not E.load('bad') and E.info().boxes==1)
E.point(c,{point='fuel',x=.8,y=-1.5,z=.4})
assert(E.profile(c).fuel[1]==.8)
E.point(c,{clear=true})
assert(not E.profile(c).fuel)
