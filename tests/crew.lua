-- Offline contract tests for the GE renderer. The vectors and scene handles
-- below are strict stand-ins. They cannot verify BeamNG's actual graphics.
local v={}
v.__index=v
function vec3(x,y,z)
  if type(x)=='table' then x,y,z=x.x,x.y,x.z end
  assert(x and y and z and x==x and y==y and z==z,'bad vector')
  return setmetatable({x=x,y=y,z=z},v)
end
function v.__add(a,b) return vec3(a.x+b.x,a.y+b.y,a.z+b.z) end
function v.__sub(a,b) return vec3(a.x-b.x,a.y-b.y,a.z-b.z) end
function v.__unm(a) return vec3(-a.x,-a.y,-a.z) end
function v.__mul(a,b) return vec3(a.x*b,a.y*b,a.z*b) end
function v:dot(b) return self.x*b.x+self.y*b.y+self.z*b.z end
function v:cross(b) return vec3(self.y*b.z-self.z*b.y,self.z*b.x-self.x*b.z,self.x*b.y-self.y*b.x) end
function v:squaredLength() return self:dot(self) end
function v:length() return math.sqrt(self:dot(self)) end
function quatFromDir(f,u)
  assert(f:length()>.99 and u:length()>.99,'zero axis')
  assert(math.abs(f:dot(u))<.99999,'collinear axes')
  -- The renderer passes w through to setPosRot. Send the actual basis
  -- transform here so that grip tests are independent of its IK math.
  local y=f*(1/f:length())
  local x=y:cross(u)
  x=x*(1/x:length())
  local z=x:cross(y)
  return {x=0,y=0,z=0,w=function(p) return x*p.x+y*p.y+z*p.z end}
end
local camera=vec3(3,-2,2)
core_camera={getPosition=function() return camera end}
function castRayStatic(p,d,limit) return math.min(limit,-p.z/d.z) end
local assets={}
local function file(p)
  if assets[p] then return end
  local f=assert(io.open('client'..p,'rb'))
  assert(f:seek('end')>128,p)
  f:close()
  assets[p]=true
end
function loadJsonMaterialsFile(path) file(path) end
function log(kind,source,err) error(source..': '..err) end
local alive,visible,sequence=0,{},0
local tyreRadius,contacts,filler
local watchChassis=false
local observe
local obj={}
obj.__index=obj
function obj:setField(k,ndx,val)
  assert(ndx==0)
  self[k]=val
end
function obj:registerObject(name)
  assert(self.collisionType=='None' and self.decalType=='None' and not self.canSave)
  assert(name and self.dynamic)
  file(self.shapeName)
  self.part=self.shapeName:match('/(%w+[_%w]*)%.dae')
  alive=alive+1
end
function obj:setHidden(b) self.hidden=b end
function obj:updateInstanceRenderData() end
function obj:setPosRot(x,y,z,rx,ry,rz,rotate)
  assert(not self.hidden and not self.deleted)
  assert(math.abs(x)<100 and math.abs(y)<100 and z>-.5 and z<5,'bad transform '..self.part)
  visible[self.part]=(visible[self.part] or 0)+1
  if observe then observe(self.part,vec3(x,y,z),rotate) end
  if watchChassis and self.part=='body' then
    assert(math.abs(x)>1.05 or math.abs(y)>2.24,('mechanic inside body x=%.3f y=%.3f'):format(x,y))
  end
  if self.part=='wheel' then tyreRadius=self.scale.y*.34 end
  if contacts then
    if self.part=='nozzle' then filler=true end
    if (filler and (self.part=='boot' or self.part=='body' or self.part=='nozzle')) or
        self.part=='stand' or self.part=='airfoot' or self.part=='airtank' then
      contacts[self.part]=vec3(x,y,z)
      if self.part=='boot' then filler=false end
    end
  end
end
function obj:delete() assert(not self.deleted) self.deleted=true alive=alive-1 end
function createObject(kind) assert(kind=='TSStatic') return setmetatable({},obj) end
Sim={getUniqueName=function(name) sequence=sequence+1 return name..sequence end}
local soundCount,heard=0,{}
Engine={Audio={playOnce=function(channel,path,opt)
  assert(channel=='AudioDefault3D' and opt.position)
  file(path)
  heard[path:match('/(%a+)%.ogg')]=true
  soundCount=soundCount+1
end}}
local rope
function createRopeVisual() assert(not rope) rope={rebuild=function() end} return 24 end
function getRopeVisual(id) assert(id==24) return rope end
function destroyRopeVisual(id) assert(id==24) rope=nil end
local origin=vec3(0,0,.4)
local car={alpha={wheel_test=.85,tire_test=1}}
function car:getID() return 8 end
function car:getDirectionVector() return vec3(0,1,0) end
function car:getDirectionVectorUp() return vec3(0,0,1) end
function car:getPosition() return origin end
function car:getWheelCount() return 4 end
function car:getWheelAxisNodes(i) return {i*2,i*2+1} end
function car:getNodePosition(i)
  if i==10 then return vec3(.76,.19,.38) end
  return vec3((i%4<2 and 1 or -1)*(.78+(i%2)*.06),i<4 and -1.32 or 1.32,-.06)
end
function car:getMeshAlpha(m) return assert(self.alpha[m]) end
function car:setMeshAlpha(a,m)
  assert(self.alpha[m]~=nil,'unrelated mesh hidden')
  self.alpha[m]=a
end
function getObjectByID(id) assert(id==8) return car end
local fb={{mesh='steering_wheel_test'},{mesh='wheel_test',partPath='spare'}}
for i=1,4 do fb[#fb+1]={mesh='wheel_test'} fb[#fb+1]={mesh='tire_test'} end
local data={vdata={flexbodies=fb,refNodes={[0]={ref=0}},nodes={
  [0]={pos=vec3(0,0,0)},[10]={pos=vec3(-.84,-.19,.4),cid=10}
}}}
core_vehicle_manager={getVehicleData=function() return data end}
local crew=require('ge/extensions/gridcrew/crew')
local service=require('service')
local d={id='8',team=4}
local cfg
local profile={fuel={-.9,-1.34,.53},jack={0,2.1,-.27}}
local function draw(t,at,custom,headcount)
  visible={}
  crew.beginFrame(.082,headcount)
  if at then crew.draw(car,d,t,cfg,custom and profile or {}) end
  crew.endFrame()
  if at and camera.x<114 then
    local count=(visible.body or 0)+(visible.far or 0)+(visible.far_low or 0)
    assert(count==cfg.crew,'wrong crew number '..count..' / '..cfg.crew..' at '..t)
  end
end
local function restored()
  assert(car.alpha.wheel_test==.85 and car.alpha.tire_test==1 and not rope)
end
for _,series in ipairs({'GT','NASCAR','F1'}) do
  cfg=service.defaults(series)
  local order=assert(service.order(cfg,{tires=true,compound='Soft',fuel=series=='F1' and 0 or 41,
    repair='body'}))
  d.pit=service.plan(cfg,order,89,'preview')
  d.pit.preview,d.pit.box=true,{pos={0,0,0},dir={0,1,0}}
  local startCount=soundCount
  draw(99,true)
  assert(visible.gun and (series~="GT" or visible.nozzle) and soundCount==startCount)
  restored()
  local p=service.plan(cfg,order,100,series)
  if series=='GT' then p.box={fuelStand={-4,-3,0},airStand={-3,3,0},crewSpot={-4,0,0}} end
  d.pit=p
  local saw={}
  for i=0,math.ceil((p.finish-p.start)/.075)-1 do
    draw(p.start+i*.075,true,series=='F1')
    for k in pairs(visible) do saw[k]=true end
  end
  for _,kind in ipairs({'gun','wheel','helmet','boot','hammer'}) do
    assert(saw[kind],'missing '..kind..' in '..series)
  end
  if series=='GT' then
    assert(saw.stand and saw.nozzle and saw.airplug and saw.airtank and saw.airjack and saw.airfoot)
    assert(not saw.jack and not saw.saddle)
  else assert(saw.jack and saw.lever and saw.saddle and not saw.airjack) end
  assert(saw.helmetTech and (not p.fuelStart or saw.helmetAir and saw.fuelVest))
  if series=='NASCAR' then assert(saw.can and not saw.nozzle) end
  draw(p.finish,false)
  restored()
  draw(p.tireStart+.57,true)
  assert(car.alpha.wheel_test==0)
  draw(p.tireStart+.57,false)
  restored()
  -- Keep the player's nearby crew detailed under load. A distant crew
  -- must leave the native tyre meshes alone instead of creating duplicates.
  draw(p.tireStart+.57,true,false,264)
  assert(visible.gun and visible.body and car.alpha.wheel_test==0)
  draw(p.tireStart+.595,true,false,264)
  assert(visible.body==math.min(cfg.crew,8))
  draw(p.tireStart+.61,true,false,60)
  assert(visible.body==math.min(cfg.crew,8))
  camera=vec3(19,0,0)
  draw(p.tireStart+.57,true,false,264)
  assert(visible.far and not visible.gun and not visible.wheel and not visible.body)
  restored()
  camera=vec3(51,0,0)
  draw(p.tireStart+.57,true)
  assert(not visible.body and visible.far)
  camera=vec3(164,0,0)
  draw(p.tireStart+.6,true)
  assert(not next(visible))
  camera=vec3(3,0,2)
  restored()
  crew.clear()
  assert(alive==0)
end
-- Crew bounds, optional fuelling in F1, full service, low headcounts and
-- small legal timing windows exercise re-use of the same hand/tool slots.
for _,series in ipairs({'GT','NASCAR','F1'}) do
  cfg=service.config(service.defaults(series),{crew=1,refuel=true,fullRepair=true,tireTime=1,fullTime=10})
  local order=assert(service.order(cfg,{tires=true,fuel=1,repair='full',consent=true,wing=true}))
  d.pit=service.plan(cfg,order,21,'custom'..series)
  for i=0,math.ceil((d.pit.finish-d.pit.start)*10)-1 do draw(21+i*.1,true) end
  crew.clear()
  restored()
  assert(alive==0)
end
for _,name in ipairs({'jack','loosen','tighten','wheel','pump','mallet','step','click'}) do
  assert(heard[name],'missing sound '..name)
end
-- No complete wheel mesh group and no native rope. Keep the vehicle visible.
data.vdata.flexbodies={}
createRopeVisual=nil
cfg=service.defaults('GT')
d.pit=service.plan(cfg,{tires=true,fuel=30,repair='none'},0,'fallback')
draw(d.pit.tireStart+2.49,true)
assert(visible.line==27 and visible.wheel and visible.airjack==4 and visible.airfoot==4)
restored()
local previous=soundCount
draw(d.pit.tireStart+2.49,true)
assert(previous==soundCount,'duplicate sound in a repeated snapshot')
crew.clear()
assert(alive==0)
-- The inlet raises the car, not the tyre radius. Test a late join with the
-- chassis already in the air and a model that has explicit wheel dimensions.
cfg.lift=true
origin=vec3(0,0,.505)
data.vdata.wheels={}
for i=0,3 do data.vdata.wheels[i]={radius=.337,tireWidth=.249} end
d.pit=service.plan(cfg,{tires=true,fuel=0,repair='none'},0,'air')
draw(d.pit.tireStart+2.49,true,true)
assert(visible.airfoot==4 and visible.airjack==4 and visible.line==7 and not visible.nozzle)
assert(visible.wheel and math.abs(tyreRadius-.337)<1e-6)
crew.clear()
assert(alive==0)
-- Absolute coordinates, including a profile on a non-standard car. Only
-- the nozzle follows the sprung body. A sloped car must not tilt the crew.
for _,custom in ipairs({true,false}) do
  origin=vec3(0,0,.4)
  d.pit=service.plan(cfg,{tires=true,fuel=55,repair='none'},0,'measurement')
  local t=d.pit.tireStart+2
  contacts={}
  draw(t,true,custom)
  local baseline=contacts
  contacts={}
  origin=vec3(0,0,.505)
  draw(t,true,custom)
  assert(math.abs(contacts.nozzle.z-baseline.nozzle.z-.105)<.00001)
  for _,kind in ipairs({'boot','stand','body','airfoot','airtank'}) do
    assert((baseline[kind]-contacts[kind]):length()<.0001,'floating '..kind)
  end
  function car:getDirectionVectorUp() return vec3(.06,0,.998198) end
  draw(t,true,custom)
  assert((baseline.boot-contacts.boot):length()<.0001)
  assert((baseline.stand-contacts.stand):length()<.0001)
  function car:getDirectionVectorUp() return vec3(0,0,1) end
  crew.clear()
end
-- Even short-handed teams must avoid the body during repairs.
watchChassis=true
origin=vec3(0,0,.4)
for _,n in ipairs({3,5,7}) do
  cfg=service.config(service.defaults('GT'),{crew=n,fullRepair=true,fullTime=15})
  d.pit=service.plan(cfg,{repair='full',fuel=0},0,'bodywork')
  local palm
  observe=function(part,pos,rotate)
    if part:match('^glove') then palm=pos+rotate(vec3(0,.032,-.083)) end
    if part=='paddle' or part=='hammer' or part=='gun' then
      assert(palm and (pos-palm):length()<.0001,'loose '..part)
    end
  end
  for i=0,math.ceil(d.pit.finish*30)-1 do draw(i/30,true) end
  observe=nil
  crew.clear()
end
-- A single team stays on the apron through the preview, early cancellation,
-- service, release and a long idle period. The clearing direction must be
-- preserved even if the departing car moves away from its original marks.
for _,series in ipairs({'GT','NASCAR','F1'}) do
  cfg=service.defaults(series)
  local box={pos={0,0,0},dir={0,1,0}}
  local order=service.order(cfg,{tires=true,compound='Soft',fuel=0})
  local function atRest(t,check)
    visible={}
    crew.beginFrame(.04,cfg.crew)
    if check then
      observe=function(part,pos)
        assert(part~='wing')
        if part=='body' then assert(math.abs(pos.x)>1.65,'mechanic still in lane') end
      end
    end
    crew.wait(car,d,t,cfg,box)
    observe=nil
    crew.endFrame()
    assert(visible.body==cfg.crew,'missing waiting mechanics')
    assert(not visible.nozzle)
    restored()
  end
  origin=vec3(0,0,.4)
  atRest(0,true)
  d.pit=service.plan(cfg,order,.1,'preview')
  d.pit.preview,d.pit.box,d.pit.cue=true,box,.1
  for i=1,28 do draw(.1+i*.04,true) end
  for i=1,110 do atRest(1.22+i*.04,i>105) end
  local p=service.plan(cfg,order,6,'again',1.66)
  p.box,p.cue=box,6
  d.pit=p
  for i=0,math.ceil((p.finish-p.start)/.04)-1 do draw(p.start+i*.04,true) end
  for i=1,122 do
    origin=vec3(0,math.max(0,i*.16-2),.4)
    atRest(p.finish+i*.04,i>116)
  end
  atRest(p.finish+100,true)
  crew.clear()
  assert(alive==0)
end
origin=vec3(0,0,.4)
-- Low, high and varying render rates. Both hands stay on the bar,
-- the trolley never crosses the chassis and the wrench travels in-hand.
for _,dt in ipairs({1/18,1/60,0}) do
  cfg=service.defaults('NASCAR')
  d.pit=service.plan(cfg,{tires=true,repair='none',fuel=0},0,'trolley')
  local start,finish=d.pit.tireStart,d.pit.tireEnd
  local t,n,bar,grip,track=0,0,nil,nil,{}
  observe=function(part,pos,rotate)
    if part=='lever' then
      bar={pos+rotate(vec3(-.149,0,.775)),pos+rotate(vec3(.149,0,.775))}
    elseif part:match('^glove') then
      grip=pos+rotate(vec3(0,.032,-.083))
      if bar then
        local target=table.remove(bar,1)
        assert((target-grip):length()<.001,('detached trolley handle %.4f at %.3f'):format((target-grip):length(),t))
        if #bar==0 then bar=nil end
      end
    elseif part=='gun' then
      assert(grip and (pos-grip):length()<.0001,'wrench left the hand')
    elseif part=='wheel' then
      -- A rolling take-off now crosses the old fixed rack threshold.
      -- Check the entire jack corridor every frame, then require both
      -- take-offs actually in their return slots before release.
      local fraction=(t-start)/(finish-start)
      if math.abs(pos.x)>1.78 and math.abs(pos.x)<2.64 then
        assert(math.abs(pos.y)>.62,'tyre in side-jack corridor')
      end
      if (pos.x>1.8 and fraction>.496) or (pos.x< -1.8 and fraction>.994) then
        assert(math.abs(pos.x)>3.10 and math.abs(pos.y)>.62,'rim left on apron')
        track[(pos.x<0 and 'L' or 'R')..(pos.y<0 and 'R' or 'F')]=true
      end
    elseif part=='jack' then
      assert(math.abs(pos.x)>.805 or pos.y>2.36,'jack crossed the body')
      if t>=start and t<=finish then
        if pos.x>.8 then track.right=true end
        if pos.y>3 then track.front=true end
        if pos.x<-.8 then track.left=true end
      end
    end
  end
  while t<finish do
    draw(t,true)
    assert(not bar)
    n=n+1
    t=t+(dt>0 and dt or (n%6==0 and .083 or .017))
  end
  draw(finish-.0001,true)
  assert(track.right and track.front and track.left)
  assert(track.LF and track.RF and track.LR and track.RR,'missing used wheel at rack')
  observe=nil
  crew.clear()
end
