-- Wheel name suffixes, scrambled pressure-wheel order, partial stops and
-- late spectators. All transforms here use a real orthogonal basis.
local v={}
v.__index=v
function vec3(x,y,z)
  if type(x)=='table' then return vec3(x.x,x.y,x.z) end
  return setmetatable({x=x,y=y,z=z},v)
end
function v.__add(a,b) return vec3(a.x+b.x,a.y+b.y,a.z+b.z) end
function v.__sub(a,b) return vec3(a.x-b.x,a.y-b.y,a.z-b.z) end
function v.__mul(a,b) return vec3(a.x*b,a.y*b,a.z*b) end
function v:dot(b) return self.x*b.x+self.y*b.y+self.z*b.z end
function v:cross(b) return vec3(self.y*b.z-self.z*b.y,self.z*b.x-self.x*b.z,self.x*b.y-self.y*b.x) end
function v:length() return math.sqrt(self:dot(self)) end
function quatFromDir(y,z)
  assert(math.abs(y:dot(z))<1e-6 and math.abs(y:length()-1)<1e-6 and math.abs(z:length()-1)<1e-6)
  return {x=y:cross(z),y=y,z=z}
end
local rolling=require('ge/extensions/gridcrew/rolling')
local obj,offset={},vec3(23,105,.65)
local parts,alpha,pos,ax={},{},{},{}
local data={wheels={},nodes={},flexbodies=parts}
local colours={Soft='red',Medium='yellow',Hard='white'}
for i=1,4 do
  local x,y=(i%2==1 and .85 or -.85),(i<=2 and -1.35 or 1.35)
  local base=vec3(x,y,-.31)
  local k=i*10
  local s=i%2==1 and 1 or -1
  local d=vec3(.12*s,0,0)
  local nodes={base-d,base+d,base+vec3(0,0,.2),base+vec3(0,0,.34)}
  for n,p in ipairs(nodes) do data.nodes[k+n]={pos=p};pos[k+n]=vec3(-p.x,-p.y,p.z) end
  data.wheels[({3,1,0,2})[i]]={name='custom_'..i,node1=k+1,node2=k+2,nodes={k+3},treadNodes={k+4},radius=.34,tireWidth=.28}
  for _,kind in ipairs({'wheel','tire'}) do
    local name=kind..'_test'..string.rep('D',i-1)
    alpha[name]=.73
    table.insert(parts,{mesh=name,_group_nodes={1,k+(kind=='wheel' and 3 or 4)}})
  end
  ax[i]=vec3(-x,-y,-.31)
end
table.insert(parts,{mesh='steering_wheel_test',_group_nodes={13}})
table.insert(parts,{mesh='wheel_spare',_group_nodes={13}})
function obj:getID() return 7 end
function obj:getWheelCount() return 4 end
function obj:getPosition() return offset end
function obj:getDirectionVectorUp() return vec3(0,0,1) end
function obj:getNodePosition(id) return pos[id] end
function obj:getMeshAlpha(mesh) return assert(alpha[mesh],'unexpected '..mesh) end
function obj:setMeshAlpha(a,mesh) assert(alpha[mesh]);alpha[mesh]=a end
function getObjectByID(id) assert(id==7);return obj end
core_vehicle_manager={getVehicleData=function(id) assert(id==7);return {vdata=data} end}
local d={fit={'','Hard','','Soft'}}
local n=0
local function draw(t,status,camera)
  n=n+1
  local seen={}
  local function shape(c,name,p,q,col,scale)
    local i=c.corner
    assert(not seen[i] and name=='wheel' and math.abs(scale.x-1)<1e-6)
    assert((p-(offset+ax[i])):length()<1e-6 and q.x.x>.99)
    seen[i]={q=q,col=col}
  end
  local ok=rolling.draw(obj,d,t,status,{},shape,colours,n,camera or offset)
  rolling.finish(n)
  return seen,ok
end
local function mask(s)
  for i=1,4 do for _,kind in ipairs({'wheel','tire'}) do
    local a=alpha[kind..'_test'..string.rep('D',i-1)]
    assert(a==(s:sub(i,i)=='1' and 0 or .73),kind..i..' '..a)
  end end
end
local seen=draw(0)
assert(not seen[1] and seen[2].col=='white' and not seen[3] and seen[4].col=='red')
mask('0101')
d.burstMask=2
seen=draw(.01)
assert(not seen[2] and seen[4] and seen[4].col=='red')
mask('0001')
-- Owner's new tyre must show immediately even before the server echo.
seen=draw(.02,{tires={{},{fitted=true,compound='Soft'}}})
assert(seen[2].col=='red')
mask('0101')
d.burstMask=nil
pos[23]=ax[2]+vec3(0,.2,0)
assert(draw(.1)[2].q.z.y>.99,'rim spin')
-- An observer joining mid-change sees a bare axle, then a mounted wheel.
d.pit={id='fit',wheels={{index=1,start=1,finish=2}},tireStart=1,finish=3,order={compound='Medium'}}
seen=draw(1.48)
assert(not seen[1]);mask('1101')
assert(draw(1.72)[1].col=='yellow');mask('1101')
d.pit=nil
seen=draw(2,{mounted=true,tires={{compound='Medium',fitted=true},{damaged=true}}})
assert(seen[1] and not seen[2]);mask('1001')
draw(3,nil,vec3(0,-400,50));mask('0000')
draw(4);mask('0101')
rolling.clear();mask('0000')
-- A shared sidewall for two axles cannot be hidden independently.
table.insert(parts,{mesh='tire_both',_group_nodes={14,24}})
assert(select(2,draw(5))==false);mask('0000')
table.remove(parts)
rolling.clear()
-- A wheel hidden by another feature is never re-enabled by GridCrew.
alpha.wheel_testD=0
local hidden,ok=draw(6)
assert(not hidden[2] and ok==false)
rolling.clear()
assert(alpha.wheel_testD==0 and alpha.tire_testD==.73)
alpha.wheel_testD=.73
-- If a dashboard changes alpha later, respect its value.
draw(7);alpha.tire_testD=.55
rolling.finish(n+1)
assert(alpha.tire_testD==.55 and alpha.wheel_testD==.73)
rolling.clear()
alpha.tire_testD=.73
-- Unmodified rims stay visible in diagnostic mode. Left and right outer
-- shoulders have opposite axle offsets, despite scrambled wheel IDs.
local diag={tires={}}
local rings={['3889ff']=1,['31df87']=2,['ff382d']=3}
for i=1,4 do diag.tires[i]={bands={1,3,5},zoneWear={0,0,0}} end
local bands,sides=0,0
local function inspect(c,name,p,q,col,scale)
  local i,k=c.corner,assert(rings[col])
  local sign=i%2==1 and -1 or 1
  local delta=p-(offset+ax[i])
  if name=='treadBand' then
    bands=bands+1
    assert(math.abs(delta.x-sign*(k-2)*.069)<1e-6 and math.abs(delta.y)<1e-6)
  else
    assert(name=='treadSide')
    local face=i==1 and .162 or .154
    assert(math.abs(delta.x-sign*face)<1e-6)
    assert(math.abs(scale.y-(.269+.020*(k-1))/.3005)<1e-6)
    sides=sides+1
  end
end
data.wheels[3].hubWidth=.300
assert(rolling.draw(obj,{},1,diag,{heatMap=true},inspect,colours,n+2,offset))
assert(bands==12 and sides==12)
mask('0000')
diag.tires[1].damaged=true
bands,sides=0,0
rolling.draw(obj,{},2,diag,{heatMap=true},inspect,colours,n+3,offset)
assert(bands==9 and sides==9)
rolling.clear()
