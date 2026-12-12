-- GridCrew pit lane. All positions, tool contacts and sounds are sampled from
-- race time. No scene IDs or skeletal transforms are shared over the network.
local M = {}
local abs, min, max, sin, cos, sqrt, floor = math.abs, math.min, math.max, math.sin, math.cos, math.sqrt, math.floor
local tau = 2 * math.pi
local V, unpack = vec3, unpack or table.unpack
local UP, NORTH = V(0,0,1), V(0,1,0)
local path = '/art/gridcrew/'
local shapeRoot=path
local rolling=require('/lua/ge/extensions/gridcrew/rolling')
local spacing=require('/lua/ge/extensions/gridcrew/spacing')
local colours = {'ee483c','238eff','ffc12e','1bb587','945be8','f27f25','23c6dc','ee5890','b2cf37','eeeeee','555969','993729'}
local compounds = {Soft='ff3538', Medium='ffd338', Hard='f2f4fc'}
local sessions, pool, tintCache = {}, {}, {}
-- First registration compiles COLLADA. Import one shape at a time while
-- the driver is still on track, not all the limbs as the chase camera
-- crosses the detail boundary. Keep enough hidden limbs for the nearby
-- people. Registering a new body right at the LOD switch can leave a
-- floating helmet until the asynchronous mesh upload finishes.
local kit={'body','helmet','thigh','shin','boot','arm','forearm','forearmLeft',
  'gloveCarry','gloveCarryLeft','gloveOpen','gloveOpenLeft','helmetTech',
  'gloveGrip','gloveGripLeft','helmetAir','fuelVest','wheel','gun','paddle',
  'jack','lever','saddle','far_low','far','can','stand','nozzle','line',
  'airplug','airtank','airjack','airfoot','hammer','wheelRoad','treadBand','treadWear','treadSide'}
local warmed,reserved=0,0
local limbs={body=1,helmet=1,thigh=2,shin=2,boot=2,arm=2,forearm=1,forearmLeft=1,
  gloveCarry=1,gloveCarryLeft=1,gloveOpen=1,gloveOpenLeft=1,gloveGrip=1,gloveGripLeft=1}
local frame, clock, camera, loaded, detailRange = 0, 0, nil, false, 34
local detailedActors,remaining
local function materials()
  if not loaded then
    loadJsonMaterialsFile(path..'main.materials.json')
    loadJsonMaterialsFile(path..'pace.materials.json')
    loaded=true
  end
end
-- Once multiple full-size teams are in view, bound the number of
-- independently shaded limbs. Twelve Cup crews already total 60 people.
local detailLimit=32
local function clip(x) return max(0,min(1,x)) end
local function ease(x)
  x=clip(x)
  return x*x*(3-2*x)
end
local function smooth(a,b,t) return ease((t-a)/max(.0001,b-a)) end
local function window(t,a,b,d)
  return min(smooth(a,a+d,t),1-smooth(b-d,b,t))
end
local function mix(a,b,x) return a+(b-a)*x end
local function unit(v,fallback)
  local ll=v:dot(v)
  if ll<1e-10 then return fallback or NORTH end
  return v*(1/sqrt(ll))
end
local function reject(v,n) return v-n*v:dot(n) end
local function tint(hex)
  if not tintCache[hex] then
    local function f(i) return ((tonumber(hex:sub(i,i+1),16)/255+.055)/1.055)^2.4 end
    tintCache[hex]=string.format('%.6f %.6f %.6f 1',f(1),f(3),f(5))
  end
  return tintCache[hex]
end

-- A pool per silhouette, retained briefly across adjacent tasks/stops. Render
-- objects never join vehicle physics, collision queries or saved level data.
local function instance(name,pos,rgb)
  local obj=createObject('TSStatic')
  obj.canSave=false
  obj.dynamic=true
  obj.useInstanceRenderData=true
  obj:setField('shapeName',0,shapeRoot..name..'.dae')
  obj:setField('collisionType',0,'None')
  obj:setField('decalType',0,'None')
  obj:setField('instanceColor',0,tint(rgb))
  if obj.setPosition then obj:setPosition(pos) end
  obj:registerObject(Sim.getUniqueName('gcPit_'..name))
  return {obj=obj,rgb=rgb}
end
local function reserve(name,n)
  local slots=pool[name] or {count=0}
  pool[name]=slots
  slots.keep=n
  for i=#slots+1,n do
    local item=instance(name,camera-UP*30,colours[1])
    item.obj:setHidden(true)
    item.hidden=clock
    slots[i]=item
  end
end
local function preload(headcount)
  materials()
  while warmed<#kit do
    warmed=warmed+1
    local name=kit[warmed]
    if not pool[name] or not pool[name][1] then
      reserve(name,1)
      return
    end
  end
  local people=headcount<=detailLimit and headcount or headcount<=48 and 20 or 8
  if reserved<people then
    reserved=reserved+1
    for name,factor in pairs(limbs) do reserve(name,reserved*factor) end
    reserve('helmetTech',math.ceil(reserved/3))
    reserve('helmetAir',math.ceil(reserved/5))
  end
end
local function shape(c,name,pos,q,colour,scale)
  if c.planning then return end
  -- Keep the silhouettes and tall equipment in distant, busy stalls.
  -- Their actual wheels are still visible. Avoid allocating hundreds of
  -- additional drawables for hand tools, hose sections and wheel spares.
  if c.crowded and not c.near and name~='far' and name~='far_low' and
    name~='stand' and name~='paddle' and name~='jack' then return end
  if c.mounted and name=='wheel' and c.distance2 and c.distance2>(c.distant and 16 or 28)^2 then
    name='wheelRoad'
  end
  local p=pool[name]
  if not p then p={count=0} pool[name]=p end
  p.count=p.count+1
  local item=p[p.count]
  local rgb=colour or c.colour
  if not item then
    item=instance(name,pos,rgb)
    p[p.count]=item
  end
  local obj=item.obj
  if item.hidden then obj:setHidden(false) item.hidden=nil end
  if item.rgb~=rgb then
    obj:setField('instanceColor',0,tint(rgb))
    obj:updateInstanceRenderData()
    item.rgb=rgb
  end
  if name=='far' or name=='far_low' then
    -- Do not invalidate the scene graph every frame for a stationary
    -- low-detail silhouette. Moving actors still update every frame.
    if item.lastX==pos.x and item.lastY==pos.y and item.lastZ==pos.z and
        item.qx==q.x and item.qy==q.y and item.qz==q.z and item.qw==q.w then return end
    item.lastX,item.lastY,item.lastZ=pos.x,pos.y,pos.z
    item.qx,item.qy,item.qz,item.qw=q.x,q.y,q.z,q.w
  end
  if scale and (scale.x~=item.sx or scale.y~=item.sy or scale.z~=item.sz) then
    obj.scale=scale
    item.sx,item.sy,item.sz=scale.x,scale.y,scale.z
  end
  obj:setPosRot(pos.x,pos.y,pos.z,q.x,q.y,q.z,q.w)
end
local function releaseRope(s)
  if s.rope and destroyRopeVisual then pcall(destroyRopeVisual,s.rope) end
  s.rope=nil
end
local function makeRope(s,a,b)
  s.rope=createRopeVisual()
  local r=getRopeVisual(s.rope)
  r.anchorA,r.anchorB=a,b
  r.anchorAFixed,r.anchorBFixed=true,true
  r.diameter,r.nodeCount,r.lengthScale=.053,18,1.22
  r.useWorldCollision,r.useSelfCollision=false,false
  r.materialName,r.renderRope='gcPit_hose',true
  r:rebuild()
end
local function segmentedHose(c,a,b,width,bend)
  if c.planning then return end
  local from=a
  for j=1,7 do
    local to=mix(a,b,j/7)-c.up*(bend*sin(math.pi*j/7))
    local v=to-from
    local z=unit(v,c.up)
    shape(c,'line',from,quatFromDir(unit(reject(c.y,z),c.x),z),nil,V(width,width,v:length()+.009))
    from=to
  end
end
local function hose(c,a,b)
  if c.planning then return end
  local s=c.s
  if c.near and createRopeVisual and getRopeVisual and destroyRopeVisual and not s.noRope then
    if not s.rope then
      if not pcall(makeRope,s,a,b) then releaseRope(s) s.noRope=true end
    end
    local r=s.rope and getRopeVisual(s.rope)
    if r then
      r.anchorA,r.anchorB=a,b
      s.hoseFrame=frame
      return
    end
  end
  -- Also works on engine builds without the visual rope subsystem.
  segmentedHose(c,a,b,1,.51)
end
-- A guided hose has four constraints, including *both* gloved hands.
-- Use cubic spans around the grip, with a straight section in the palms.
local function guided(c,a,b,d,e,n)
  if c.planning then return end
  local start=a
  for j=1,n do
    local t=j/n
    local s=1-t
    local tip=a*(s*s*s)+b*(3*s*s*t)+d*(3*s*t*t)+e*(t*t*t)
    local v=tip-start
    local axis=unit(v,c.up)
    local f=unit(reject(c.y,axis),c.x)
    shape(c,'line',start-axis*.005,quatFromDir(f,axis),nil,V(1,1,v:length()+.01))
    start=tip
  end
end

-- Never replay the start of an operation for a late observer. A repeated
-- snapshot and a small backwards race-clock correction are both harmless.
local function sound(c,key,name,pos,when,volume,pitch)
  if c.planning or not c.audible or c.t<when or c.t-when>.14 or c.s.heard[key] then return end
  c.s.heard[key]=true
  if Engine and Engine.Audio and Engine.Audio.playOnce then
    Engine.Audio.playOnce('AudioDefault3D',path..'sfx/'..name..'.ogg',
       {position=pos,volume=volume or .6,pitch=pitch or 1})
  end
end
local function repeatSound(c,key,name,pos,from,to,period,volume)
  if c.t<from or c.t>to then return end
  local k=floor((c.t-from)/period)
  sound(c,key..k,name,pos,from+k*period,volume,.98+.018*(k%3))
end

-- Wheel names can be shared by all four corners. Mask only a recognised
-- complete group, supply stationary duplicates too, and restore each original
-- alpha on every exit (including cancellation, despawn or a camera cut).
local function restore(s)
  if not s.alpha then return end
  local car=getObjectByID(s.vehicle)
  if car then
    for mesh,alpha in pairs(s.alpha) do car:setMeshAlpha(alpha,mesh,false) end
  end
  s.alpha=nil
end
local function meshList(c)
  if c.profile.wheelMeshes and #c.profile.wheelMeshes>0 then return c.profile.wheelMeshes end
  local data=core_vehicle_manager and core_vehicle_manager.getVehicleData(c.s.vehicle)
  local list,seen={},{}
  local tyres,rims=0,0
  for _,fb in pairs(data and data.vdata and data.vdata.flexbodies or {}) do
    local mesh=fb.mesh
    if type(mesh)=='string' then
      local name=mesh:lower()
      local part=tostring(fb.partPath or ''):lower()
      local isWheel=name:match('^wheel_') or name:match('_wheel_')
      local tyre=name:match('^tire_') or name:match('_tire_')
      if (tyre or isWheel) and not (part:find('spare') or name:find('spare') or name:find('steering')
          or name:find('strap') or name:find('wheel_house') or name:find('wheel_arch')) then
        if tyre then tyres=tyres+1 else rims=rims+1 end
        if not seen[mesh] then list[#list+1]=mesh seen[mesh]=true end
      end
    end
  end
  if tyres>=4 and rims>=4 then return list end
  return {}
end
local function mask(c)
  local s,car=c.s,c.car
  if not c.actualWheels then return false end
  if not s.alpha then
    s.meshes=s.meshes or meshList(c)
    if #s.meshes==0 then return false end
    local a={}
    for _,m in ipairs(s.meshes) do
      a[m]=car:getMeshAlpha(m)
      if not a[m] or a[m]<.01 then return false end
    end
    s.alpha=a
    for m in pairs(a) do car:setMeshAlpha(0,m,false) end
  end
  s.maskFrame=frame
  return true
end

local function ground(c,p,sample)
  local z=p-c.up*((p-c.floor):dot(c.up))
  if sample and castRayStatic then
    local d=castRayStatic(z+c.up*.7,-c.up,1.4)
    -- Never plant a foot on a low pit wall or the roof of equipment.
    if d and abs(.7-d)<.25 then z=z+c.up*(.7-d) end
  end
  return z
end
local function localToWorld(c,pt)
  return c.origin+c.carX*pt[1]+c.carY*pt[2]+c.carUp*pt[3]
end
-- Crew, stock and jack bases live on the road. Only the tool contacts
-- follow the sprung body. Keep those frames separate even on banked ovals.
local function onBody(c,base)
  if c.preview then return base end
  local delta=base-c.s.origin
  local a=c.s.rest
  return c.origin+c.carX*delta:dot(a.x)+c.carY*delta:dot(a.y)+c.carUp*delta:dot(a.up)
end
local function locate(c)
  local car=c.car
  local left,right,front,rear
  local wheel={}
  if not c.idle and car:getWheelCount()==4 then
    if not c.preview and c.pit.tireStart then c.hubs=rolling.prepare(car,frame) end
    local vx,vy,vz
    if c.preview then
      vy=unit(V(car:getDirectionVector()))
      vx=unit(vy:cross(V(car:getDirectionVectorUp())),c.x)
      vz=vx:cross(vy)
    end
    local data=core_vehicle_manager and core_vehicle_manager.getVehicleData(c.s.vehicle)
    local definitions=data and data.vdata and data.vdata.wheels
    c.s.radius=c.s.radius or {}
    for i=0,3 do
      local nodes=car:getWheelAxisNodes(i)
      if not nodes or not nodes[1] then break end
      local v=V(car:getNodePosition(nodes[1]))
      if nodes[2] then v=(v+V(car:getNodePosition(nodes[2])))*.5 end
      -- Even in the preview use the real car's off-centre reference node.
      -- Scintilla's driver reference is not its geometric centre.
      if vx then v=c.x*v:dot(vx)+c.y*v:dot(vy)+c.up*v:dot(vz) end
      -- Wheel IDs are zero-based in the source model, then sorted by corner.
      -- Never scale a tyre by a moving suspension or the jack's stroke.
      local wd=definitions and definitions[i]
      local radius=wd and tonumber(wd.radius)
      if not radius or radius<.15 or radius>.85 then
        local height=(c.origin+v-c.floor):dot(c.up)
        radius=c.s.radius[i] or (c.preview and .34 or max(.26,min(.47,height-c.jackTravel)))
      end
      c.s.radius[i]=radius
      local width=wd and tonumber(wd.tireWidth)
      wheel[#wheel+1]={center=c.origin+v,x=v:dot(c.x),y=v:dot(c.y),radius=radius,
        width=width and max(.15,min(.46,width)) or .28}
    end
  end
  if #wheel==4 then
    table.sort(wheel,function(a,b) return a.y>b.y end)
    if wheel[1].x>wheel[2].x then wheel[1],wheel[2]=wheel[2],wheel[1] end
    if wheel[3].x>wheel[4].x then wheel[3],wheel[4]=wheel[4],wheel[3] end
    left,right=(wheel[1].x+wheel[3].x)*.5,(wheel[2].x+wheel[4].x)*.5
    front,rear=(wheel[1].y+wheel[2].y)*.5,(wheel[3].y+wheel[4].y)*.5
    c.actualWheels=right-left>.7 and right-left<3.3 and front-rear>1 and front-rear<5.7
  end
  if not c.actualWheels then
    left,right,front,rear=-.81,.81,1.35,-1.35
    for i=1,4 do
      local x,y=i%2==1 and left or right,i<3 and front or rear
      wheel[i]={center=ground(c,c.origin+c.x*x+c.y*y)+c.up*.34,x=x,y=y}
    end
  end
  if not c.s.center or c.preview and not c.idle then
    c.s.center=ground(c,c.origin+c.x*((left+right)*.5)+c.y*((front+rear)*.5))
    c.s.width,c.s.length=(right-left)*.5,(front-rear)*.5
  end
  c.center,c.w,c.l=c.s.center,c.s.width,c.s.length
  c.wheels=wheel
  for i,h in ipairs(wheel) do
    h.out=c.x*(i%2==1 and -1 or 1)
    if c.hubs then
      local m=c.hubs[i]
      local pos,axis=rolling.axle(car,m)
      if pos then
        h.center,h.out=c.origin+pos,axis*(i%2==1 and -1 or 1)
        h.width,h.radius=m.width,m.radius
        h.q=quatFromDir(unit(c.up:cross(axis),c.y),unit(reject(c.up,axis),c.up))
      end
    end
    local radius=h.radius or .34
    h.scale=V((h.width or .28)/.28,radius/.34,radius/.34)
  end
end

-- Two-bone IK. The pole vector controls which way elbows and knees fold.
local function joint(a,b,pole,lenA,lenB)
  local v=b-a
  local d=min(lenA+lenB-.0001,max(abs(lenA-lenB)+.0001,v:length()))
  local dir=unit(v,-UP)
  local u=(lenA*lenA-lenB*lenB+d*d)/(2*d)
  return a+dir*u+unit(reject(pole,dir))*sqrt(max(0,lenA*lenA-u*u))
end
local function bone(c,name,a,b,facing,right)
  local up=unit(a-b,c.up)
  local dir=unit(up:cross(right),unit(reject(facing,up),c.y))
  shape(c,name,a,quatFromDir(dir,up))
end
-- Route a change of workstation along the outside of the car. A simple
-- left/right check misses the path from the nose straight to the rear.
-- Tangent legs to one or two corners suffice for a convex rectangle.
local function waypoint(c,old,new)
  local x,y=(old-c.center):dot(c.x),(old-c.center):dot(c.y)
  local u,v=(new-c.center):dot(c.x),(new-c.center):dot(c.y)
  -- The sole can land exactly on the solver's boundary, especially if
  -- the driver stops off-centre. Use the same clearance for pathfinding
  -- or a mechanic can get trapped, with no valid tangent to the nose.
  local w,l=spacing.clearance(c)
  local function clear(a,b,p,q)
    if min(a,p)>=w-.002 or max(a,p)<=.002-w or min(b,q)>=l-.002 or max(b,q)<=.002-l then return true end
    -- Separating axis normal to the segment.
    return abs(a*q-b*p)>=(w-.002)*abs(q-b)+(l-.002)*abs(p-a)
  end
  if clear(x,y,u,v) then return new end
  if abs(x)<w-.002 and abs(y)<l-.002 then
    -- The frame may have changed from the nominal box to the real car.
    -- Get back to the nearest free edge before crossing to the other side.
    if w-abs(x)<l-abs(y) then x=x<0 and -w or w else y=y<0 and -l or l end
    return c.center+c.x*x+c.y*y
  end
  if abs(u)<w and abs(v)<l then
    if w-abs(u)<l-abs(v) then u=u<0 and -w or w else v=v<0 and -l or l end
    new=c.center+c.x*u+c.y*v
    if clear(x,y,u,v) then return new end
  end
  local best,candidate=math.huge
  for i=-1,1,2 do
    for j=-1,1,2 do
      local a,b=w*i,l*j
      local first=sqrt((x-a)^2+(y-b)^2)
      if first>.002 and clear(x,y,a,b) then
        local function via(p,q,extra)
          if clear(p,q,u,v) then
            local d=first+extra+sqrt((p-u)^2+(q-v)^2)
            if d<best then best,candidate=d,c.center+c.x*a+c.y*b end
          end
        end
        via(a,b,0)
        via(-a,b,2*w)
        via(a,-b,2*l)
      end
    end
  end
  return candidate or new
end
-- The palm in glove*.dae wraps around local (0, .032, -.083). Solve
-- around that point, then roll the wrist without moving the fingers off it.
local handLength=sqrt(.032*.032+.083*.083)
local function reach(c,k,p,pose,age,shoulder,goal,kind,look,f,r)
  local u=c.up
  local span=goal-shoulder
  local reachLimit=.32+.258+handLength-.002
  if span:dot(span)>reachLimit^2 then goal=shoulder+unit(span)*reachLimit end
  p[k]=goal-shoulder
  if k==1 then p.hand=goal else p.left=goal end
  local elbow=joint(shoulder,goal,r*(k*.485)-f*.55-u*.62,.32,.258+handLength)
  local toward=unit(elbow-goal,u)
  local wrist=goal+toward*handLength
  local inside=r*(-k)
  local palm=inside-u*.13
  if kind=='tyre' or kind=='panel' then
    palm=look and unit(look-goal,inside)+inside*.23 or inside
  elseif kind=='lever' or kind=='hose' then
    palm=inside*.13-u
  elseif kind=='gun' and k<0 then
    palm=inside*.48+u*.88
  elseif kind=='wave' then palm=f end
  local last=pose and pose.palms[k]
  local bias=last and reject(last,toward) or reject(f,toward)
  local projected=reject(palm,toward)
  if projected:dot(projected)<.024 then projected=bias end
  local across=unit(projected,unit(reject(r,toward),unit(reject(f,toward),u)))
  if last and age>=0 and age<.28 then
    -- Bound the twist rate even when a handle crosses the elbow axis.
    local old=unit(bias,across)
    local y,x=old:cross(across):dot(toward),old:dot(across)
    local angle=math.atan2 and math.atan2(y,x) or math.atan(y,x)
    angle=max(-age*10,min(age*10,angle))
    across=old*cos(angle)+toward:cross(old)*sin(angle)
  end
  p.palms[k]=across
  local orient=quatFromDir(unit(across*.083-toward*.032),unit(toward*.083+across*.032))
  bone(c,'arm',shoulder,elbow,f,r)
  bone(c,k<0 and 'forearmLeft' or 'forearm',elbow,wrist,f,r)
  local hand=(not kind or kind=='wave' or kind=='rest' or kind=='mallet' and k<0) and 'gloveOpen'
    or (kind=='tyre' or kind=='panel') and 'gloveCarry' or 'gloveGrip'
  shape(c,k<0 and hand..'Left' or hand,wrist,orient)
end
local function actor(c,id,foot,facing,crouch,run,left,right,look,task,load)
  if c.occupied[id] or id<1 or id>c.count then return end
  c.occupied[id]=true
  local u=c.up
  local f=unit(reject(facing,u),c.y)
  local pose=c.s.actors[id]
  local detailed=c.near and (not detailedActors or detailedActors[pose] or not pose and remaining>0)
  if detailed then
    -- Switch per person. Keep the one-piece silhouette until the limbs
    -- are large enough to survive the engine's own small-object culling.
    local delta=foot-camera
    local range=(pose and pose.detailed) and 25 or 21.5
    detailed=delta:dot(delta)<range*range
  end
  if not c.planning and detailed and detailedActors and not pose then remaining=remaining-1 end
  local age=pose and c.now-pose.time or 1
  local draft=c.planning or c.batch
  local base=draft and ground(c,foot,detailed) or c.path[id].ground
  local targetGround=base
  local shift=not draft and c.path[id].shift
  local phase=(id*.239+c.seed*.131)*tau
  local travel,speed,actual=f,0,0
  local live=pose and age>=0 and age<.38
  local constrained=task=='lever' or task=='airplug' or task=='nozzle' or task=='hose'
  if live then
    -- Start, turn and brake over several frames. The last few centimetres
    -- of a jack stroke follow the handle exactly, without filtering away a
    -- real rise of the suspension.
    local delta=base-pose.pos
    local dist=delta:length()
    local sprint=task=='gun' or task=='tyre' or task=='lever' and id==4
    local returning=c.idle and load
    local top=returning and 4.46 or c.idle and 2.92 or task=='rest' and 3.32 or sprint and 6.52 or c.f1 and 5.2 or 4.65
    local accel=returning and 13.27 or c.idle and 6.84 or task=='rest' and 8.75 or sprint and 23 or 16.4
    if dist>.265 then
      local via=waypoint(c,pose.pos,base)
      delta=via-pose.pos
      dist=delta:length()
    end
    local ramp=(pose.actual or 0)+age*accel
    local follows=dist<.24 and pose.task==task and not c.idle and not c.deploying
    if follows then ramp=max(ramp,1.15) end
    -- Brake relative to the moving handhold. Treating every sample as a
    -- static destination makes a carrier fall behind on fast apron turns,
    -- especially when many small frames arrive in succession.
    local roll=load and load.mode=='roll' and pose.rolling and age>0
    local rolling=roll and max(0,(load.center-pose.rolling):dot(delta)/(max(.001,dist)*age)) or 0
    local brake=sqrt(2*accel*dist+min(4.5,rolling)^2)
    local step=min(dist,age*min(top,ramp,brake))
    if constrained and dist<age*7 and age>0 then step=dist end
    base=pose.pos+delta*(step/max(dist,.00001))
    if shift then base=base+shift end
    local motion=reject(base-pose.pos,u)
    actual=age>0 and motion:length()/age or pose.actual or 0
    local blend=1-math.exp(-age*17)
    speed=mix(pose.speed or 0,actual,blend)
    travel=actual>.14 and unit(motion,f) or pose.travel or f
    if pose.travel and speed>.38 and travel:dot(pose.travel)>-.92 then
      travel=unit(mix(pose.travel,travel,1-math.exp(-age*21)),travel)
    end
    local turn=smooth(.3,1.35,speed)*max(smooth(.09,.49,dist-step),task=='rest' and 1 or c.deploying and .94 or 0)
    if constrained then turn=0 end
    if turn>.001 then
      local angle=(math.atan2 or math.atan)(f:cross(travel):dot(u),f:dot(travel))
      f=f*cos(angle*turn)+u:cross(f)*sin(angle*turn)
    end
    local yaw=(math.atan2 or math.atan)(pose.face:cross(f):dot(u),pose.face:dot(f))
    local rate=c.idle and 5.24 or c.deploying and 6.68 or 8.44
    yaw=max(-rate*age,min(rate*age,constrained and yaw or yaw*(1-math.exp(-age*14.5))))
    f=unit(pose.face*cos(yaw)+u:cross(pose.face)*sin(yaw),f)
    local settle=smooth(.14,.67,(base-foot):length())
    if roll then settle=min(settle,smooth(.74,1.15,(base-load.center):length())) end
    crouch=crouch*(1-settle)
    local deep=crouch-pose.crouch
    crouch=pose.crouch+max(-age*3.85,min(age*3.85,deep*(1-math.exp(-age*22))))
    local effort=clip(speed/2.68)
    local gait=max(effort,smooth(.05,.46,speed)*.49,run*.37*smooth(.06,.68,speed))
    run=mix(pose.run,gait,1-math.exp(-age*16))
    -- Gait is driven by distance travelled. Standing mechanics never
    -- start a fresh stride because a new animation clip was selected.
    phase=pose.phase+tau*age*min(2.42,speed/(.976+.402*min(3.92,speed)))
  else
    run=0
    if shift then base=base+shift end
  end
  local r=f:cross(u)
  -- The handle of an unloaded jack moves with the operator. A sideways
  -- step around a colleague must not make him let go of the handle.
  local error=base-foot
  if shift and task=='lever' and not spacing.jackLoaded(c) then error=error-shift end
  local enRoute=smooth(.18,.78,error:length())
  local pulse=sin(c.now*2.7+id*1.6)
  local nextPose
  if draft then
    spacing.add(c,id,base,f,task,crouch,run,speed,age,pose)
    if load and load.grip>.62 then
      local member=c.path[id]
      member.mobility=min(member.mobility,.029)
    end
    c.path[id].ground=targetGround
    if c.batch then
      local body={time=c.now,pos=base,face=f,crouch=crouch,run=run,phase=phase,detailed=false,
        speed=speed,actual=actual,travel=travel,task=task,plant={},palms={}}
      c.path[id].body=body
      return body
    end
    if not detailed then return {face=f} end
  else
    nextPose={time=c.now,pos=base,face=f,crouch=crouch,run=run,phase=phase,plant={},palms={},detailed=detailed,
      speed=speed,actual=actual,travel=travel,task=task}
    nextPose.rolling=load and load.mode=='roll' and load.center
    c.s.actors[id]=nextPose
    if not detailed then
      shape(c,crouch>.48 and 'far_low' or 'far',base+u*(abs(sin(phase))*.048*run),quatFromDir(f,u))
      return nextPose
    end
  end
  local length=.954+.015*((id*5+c.seed)%7)
  local breadth=.934+.021*((id*11+c.seed)%8)
  local fast=smooth(1.35,3.54,speed)
  local walk=smooth(.035,1.13,speed)
  local sway=sin(phase+.54)
  local rhythm=cos(phase*2-.5)
  local height=.931-.466*crouch-(.046+.023*fast)*walk+(.013+.014*fast)*rhythm*walk+.0035*pulse
  local pelvis=base+u*height+r*(sway*(.03-.014*fast)*walk+.008*pulse*(1-walk)*(1-crouch))
  local leaning=constrained and .15 or travel:dot(f)
  local strideLean=(.094*walk+.126*run)*leaning
  if (c.f1 or c.narrow) and not constrained then
    -- In a shoulder-to-shoulder three-person wheel team a short sidestep
    -- must not snap the helmet forward the instant a foot changes direction.
    if live and pose.strideLean then strideLean=mix(pose.strideLean,strideLean,1-math.exp(-age*17)) end
    if nextPose then nextPose.strideLean=strideLean end
    -- Keep the shoulders over the planted foot on a turn in a tight
    -- lane. A large lean is appropriate for a free sprint, not a sidestep.
    if min(-c.left,c.right)<c.w+1.50 then strideLean=strideLean*.45 end
  end
  local lean=.049+strideLean+.48*crouch+.011*pulse
  if load then
    -- A rolling mechanic leans from the waist, leaving both legs free to
    -- walk. At the axle a kneeling mechanic rotates the upper body instead.
    local forward=math.max(0,(load.center-base):dot(f))
    local top=load.radius+(load.center-base):dot(u)
    local height=pelvis:dot(u)-base:dot(u)+.45*length
    local bend=clip((height-top-.389)*3.45)*load.grip
    lean=lean+bend*(load.mode=='roll' and .345 or .229)*clip((forward-.08)*3)
    pelvis=pelvis-u*(.069*bend)
  end
  -- Lean at the hips to keep a bent elbow when reaching recessed hubs.
  if task=='gun' and right and crouch>.25 and not load then
    local pivot=pelvis+(u*cos(lean)+f*sin(lean))*(.45*length)+r*(.198*breadth)
    local need=clip(((pivot-right):length()-.599)*7.5)*(1-enRoute)*smooth(.25,.87,crouch)
    lean=lean+.154*need
    pelvis=pelvis-u*(.065*need)
  end
  -- Shoulder rotation counters the planted leg. Ease it away at contact
  -- so the operator can lean on a tool without rocking a locked grip.
  local twist=sin(phase-.42)*(.107+.064*fast)*walk*(1-crouch)
  local chest=unit(f*cos(twist)+r*sin(twist),f)
  local up=u*cos(lean)+chest*sin(lean)
  local forward=chest*cos(lean)-u*sin(lean)
  local head=pelvis+up*(.531*length+.136)+forward*.028
  if c.planning then
    spacing.body(c,id,base,head,pelvis,pelvis+up*(.425*length))
    return {face=f}
  end
  -- Adjacent bays see the final turned and crouched pose in world space.
  nextPose.head,nextPose.hip,nextPose.chest=head,pelvis,pelvis+up*(.425*length)
  local suit,fit=quatFromDir(forward,up),V(breadth,1+(breadth-1)*.65,length)
  shape(c,'body',pelvis,suit,nil,fit)
  local gaze=look and mix(unit(look-head,f),f,enRoute) or f
  local axis=unit(f*.77+gaze*.56+r*(.036*pulse)-u*(.07+crouch*.18),f)
  if live and pose.gaze then
    axis=unit(mix(pose.gaze,axis,1-math.exp(-age*15.3)),axis)
  end
  nextPose.gaze=axis
  local fueler=c.s.fueler
  if id==fueler then shape(c,'fuelVest',pelvis,suit,nil,fit) end
  local shell=fueler==id and 'helmetAir' or id%3==0 and 'helmetTech' or 'helmet'
  shape(c,shell,head,quatFromDir(axis,u))
  if live and speed>.52 and id<9 then
    local step=floor(phase/math.pi)
    if step>floor(pose.phase/math.pi) then
      local time=c.t
      c.t=c.now
      sound(c,'foot'..id..'.'..step,'step',base,c.now,.065+.046*fast,.953+id*.015)
      c.t=time
    end
  end
  for k=-1,1,2 do
    -- One support interval followed by a longer airborne recovery on a
    -- sprint. Swing starts and ends with the sole at ground height.
    local cycle=(phase/tau+(k<0 and .5 or 0))%1
    local support=.59-.287*fast
    local air=clip((cycle-support)/(1-support))
    local stance=clip(cycle/support)
    local swing=cycle<support and 1-2*stance or -cos(math.pi*air)
    local lift=sin(math.pi*air)^2*walk
    local hip=pelvis+r*(k*.092)
    local stride=k*(.071*(1-walk)+crouch*(k<0 and .109 or .253))
    local angle=lift*(.29+.48*fast)*(1.32-air)+(k<0 and .61*crouch or 0)
    local stepSize=.5*support*(.976+.402*min(3.92,speed))*walk
    local footPos=base+r*(k*(.145-.036*walk+.056*crouch))+f*stride+travel*(swing*stepSize)
    if cycle<support and speed>.21 then
      local planted=live and pose.plant and pose.plant[k]
      if planted then
        local shift=(planted-footPos):length()
        local release=max(smooth(.09,.33,shift),smooth(.8,1,stance))
        footPos=mix(planted,footPos,release)
      end
      nextPose.plant[k]=footPos
    end
    -- Sample each sole separately on sloping aprons and raised grates.
    -- Take the maximum of the tread and the toe bumper support planes.
    local tilt=math.atan2 and math.atan2(sin(angle),sqrt(cos(angle)^2+.124^2)) or math.atan(sin(angle),sqrt(cos(angle)^2+.124^2))
    local height=max(.081*cos(tilt)+.188*sin(tilt),.072*cos(tilt)+.212*sin(tilt))
    local toe=f*cos(angle)+r*(k*.124)-u*sin(angle)
    local sole=unit(reject(toe,u),f)*(.061+.149*smooth(0,.35,angle))
    local ankle=ground(c,footPos+sole,true)-sole+u*(height+(.067+.089*fast)*lift)
    local bend=f+r*(k*crouch*.54)
    if k<0 then bend=mix(bend,f*.69-u,crouch) end
    local knee=joint(hip,ankle,bend,.437,.425)
    bone(c,'thigh',hip,knee,f,r)
    bone(c,'shin',knee,ankle,f,r)
    shape(c,'boot',ankle,quatFromDir(unit(toe),u))
    local shoulder=pelvis+up*(.45*length)+r*(k*.198*breadth)
    local rest=shoulder+r*(k*.062)+f*(.084-swing*walk*(.228+.132*fast)) - u*(.62-run*.167)
    local grip=right
    if k==-1 then grip=left end
    -- Swing the arms when changing jobs, reaching only as the mechanic
    -- arrives. Do not point both arms at a distant workstation while running.
    local touching=load and (k<0 or not load.one) and load.grip or 0
    local goal=grip and mix(grip,rest,enRoute*(1-touching)) or rest
    if touching>0 then
      local dir=load.dir
      local axle=dir:cross(u)
      local d=shoulder-load.center
      local offset=max(-.38,min(.38,d:dot(axle)/load.width))
      local angle=max(-.93,min(.93,(math.atan2 or math.atan)(d:dot(dir),d:dot(u))))
      local nearest=load.center+axle*(offset*load.width)+(dir*sin(angle)+u*cos(angle))*load.radius
      local dt=clip(((goal-shoulder):length()-.59)*12)
      goal=mix(goal,nearest,dt*touching)
      if task=='tyre' then goal=mix(rest,goal,touching) end
    end
    -- Blend reaching for / letting go of an object in shoulder space.
    -- A planted grip remains locked to a moving socket.
    if touching<.97 and live and pose[k] and not constrained then
      local delta=goal-shoulder-pose[k]
      local dist=delta:length()
      if dist>age*4.8 then goal=shoulder+pose[k]+delta*(age*4.8/dist) end
    end
    local kind=grip and (enRoute<.74 or task=='gun' and k>0) and (task or 'grip') or nil
    if touching>.35 then kind='tyre' end
    if kind=='signal' then kind=k<0 and 'wave' or 'grip' end
    reach(c,k,nextPose,pose,age,shoulder,goal,kind,look,f,r)
  end
  return nextPose
end

-- Keep the wrench in the solved grip even when running between wheels.
local function wrench(c,pose,tool,aim,contact,toolUp)
  if not pose then return end
  local axis=unit(mix(pose.face,aim,contact or 0),aim)
  pose.item={kind='gun'}
  shape(c,'gun',pose.hand or tool,quatFromDir(axis,toolUp or c.up))
end

local function pitPoint(c,x,y,z)
  return c.center+c.x*x+c.y*y+c.up*(z or 0)
end
-- Home marks stay fixed on the apron even when the car has left. The row
-- on either side keeps the centre of the stall open. At the end of a stop a
-- mechanic steps out to the NEAR side instead of crossing a departing car.
local function home(c,id)
  local sign=id%2==1 and -1 or 1
  local index=floor((id-1)/2)
  local y,depth=(index%6-2.5)*.81,floor(index/6)
  if c.f1 and id<=12 then
    local corner=floor((id-1)/3)+1
    sign=corner%2==1 and -1 or 1
    depth=id%3==0 and 0 or 1
    y=(corner<3 and 1 or -1)*1.36+({0,-.8,.8})[(id-1)%3+1]
  elseif c.f1 then
    y=id==13 and 3.11 or id==14 and -3.11 or (floor((id-15)/2)-2)*.79
    -- The two nose attendants belong ahead of the front wheel team.
    -- Starting beside the rear door traps them in the tyre lane on a
    -- narrow apron with a wall behind the trolley.
    if id==17 or id==18 then y=2.79 end
    depth=0
  elseif not c.stock then
    if id<=3 then sign=1; y=({1.98,-1.98,2.77})[id]
    elseif id==6 and c.count>=7 then sign=-1; y=1.98
    elseif id<=5 then sign=-1; y=id==4 and -.99 or -2.05
    else y=1.39-.79*((id-6)%5);depth=floor((id-6)/5) end
  else
    if id<=4 then sign=id==3 and -1 or 1;y=({1.94,-1.92,1.94,-.38})[id]
    elseif id==5 then sign=-1;y=-1.24 end
  end
  -- In the 14-person F1 preset the last mechanic carries the rear jack.
  -- Keep that trolley at the rear instead of the release marshal's mark.
  if id==c.count and id>5 and not (c.f1 and id==14) then sign=-1;y=2.28 end
  return sign,y,depth
end
-- On a one-person-wide apron the two ends of the wheel team must start
-- in the same order in which they work. Leave the two exits to the jacks.
local fileLeft={[8]=-3,[7]=-2,[9]=-1,[15]=0,[2]=1,[1]=2,[3]=3,[17]=4,[13]=5}
local fileRight={[14]=-4,[11]=-3,[10]=-2,[12]=-1,[16]=0,[5]=1,[4]=2,[6]=3,[18]=4}
local function fileRow(c,id)
  if c.fileSide then return (c.fileSide==-1 and fileLeft or fileRight)[id] end
end
local function staging(c,id)
  local marks=c.s.waiting
  local fixed=c.pit.box and c.pit.box.pos and ground(c,V(unpack(c.pit.box.pos))) or c.center
  if not marks then marks={} c.s.waiting=marks end
  if marks[id] then return marks[id] end
  local side,y,depth=home(c,id)
  if c.stock and c.narrow==-1 and id==5 and not c.idle and c.pit.tireStart then
    -- On a walled-in pit lane the fueler must vacate the left-rear
    -- collection path before the second changer comes round the tail.
    marks[id]=ground(c,c.center+c.x*(c.w+.529)-c.y*(c.l+2.526))
    return marks[id]
  end
  local row=fileRow(c,id)
  if row then
    local x=c.fileSide==-1 and c.left or c.right
    marks[id]=ground(c,c.center+c.x*x+c.y*(row*.705))
    return marks[id]
  end
  local pose=c.s.actors[id]
  if pose then
    local offset=(pose.pos-c.center):dot(c.x)
    if abs(offset)>.55 then side=offset<0 and -1 or 1 end
  end
  if c.fileSide and id>=19 then side=-c.fileSide end
  local marker=c.pit.box and c.pit.box.crewSpot
  if marker then
    local first=V(unpack(marker))
    local sign=(first-c.center):dot(c.x)<0 and -1 or 1
    -- The two F1 changers at each corner have separate working marks.
    -- Do not stack every gunner on the garage side behind the trolley.
    if sign==side or not pose and not c.f1 then
      marks[id]=ground(c,first)+c.y*(((id-1)%6-2.5)*.8)+c.x*(sign*floor((id-1)/6)*.68)
      return marks[id]
    end
  end
  local dir=c.x*side
  -- Reserve an individual mark on one of two staggered rows. Prefer the
  -- outer row behind the service area. Probe at shin, hip and helmet height, so
  -- an open doorway cannot put the next mechanic into a column or a bin.
  local layout=c.s.slots or {}
  c.s.slots=layout
  if not layout[side] then
    local places={}
    for j=-5,5 do
      local row=j*.785
      local clearance=4.04
      for i=-1,1 do
        for _,z in ipairs({.29,.68,1.44}) do
          local hit=castRayStatic(fixed+c.y*(row+.258*i)+c.up*z,dir,4.59)
          if hit and hit>0 and hit<4.589 then clearance=min(clearance,hit-.554) end
        end
      end
      local outer=min(clearance,3.54+.121*cos(j*2.7+side))
      for k=0,1 do
        local x=outer-.77*k
        if x>max(1.86,c.w+1.12) then
          places[#places+1]={p=fixed+dir*x+c.y*(row+.144*k),row=row,line=k}
        end
      end
    end
    layout[side]=places
  end
  local best,chosen=math.huge
  for _,slot in ipairs(layout[side]) do
    local score=abs(y-slot.row)+abs(slot.line-depth)*1.177
    local span=c.s.docks.space
    if span and abs(slot.row+.144*slot.line)>span[slot.row<0 and -1 or 1]-.368 then
      score=score+10
    end
    if pose then score=score+.66*(pose.pos-slot.p):length() end
    if score<best then
      local available=true
      for _,other in pairs(marks) do
        local diff=other-slot.p
        if diff:dot(diff)<.689^2 then available=false; break end
      end
      if available then best,chosen=score,slot.p end
    end
  end
  -- Extremely tight custom boxes can run out of safe marks.
  marks[id]=chosen or fixed+dir*(c.w+1.29)+c.y*((id%11-5)*.81)
  return marks[id]
end
-- Trapezoidal velocity leaves time to kneel after crossing the car.
local function pace(x)
  local r=.115
  x=clip(x)
  if x<r then return x*x/(2*r*(1-r)) end
  if x>1-r then return 1-(1-x)^2/(2*r*(1-r)) end
  return (x-.5*r)/(1-r)
end
local function transit(c,a,b,t,front,lane)
  -- Run around the bumper, never straight through the cockpit.
  local x1,x2=(a-c.center):dot(c.x),(b-c.center):dot(c.x)
  -- A target on the longitudinal axis (e.g. the front jack) may change
  -- sign by a few microns when the preview switches to actual wheel nodes.
  -- Keep the same side of the nose instead of rerouting via both corners.
  local end1,end2=(a-c.center):dot(c.y),(b-c.center):dot(c.y)
  if x1*x2>=0 or min(abs(x1),abs(x2))<.035 or
      (end1*end2>0 and min(abs(end1),abs(end2))>c.l+1.05) then return mix(a,b,t) end
  local y=(front and 1 or (a+b-c.center*2):dot(c.y)>0 and 1 or -1)*(c.l+1.355+(lane or 0))
  local p,q=pitPoint(c,x1,y),pitPoint(c,x2,y)
  local d1,d2,d3=(p-a):length(),abs(x1-x2),(b-q):length()
  local s=t*(d1+d2+d3)
  if s<d1 then return mix(a,p,s/d1) end
  if s>d1+d2 then return mix(q,b,(s-d1-d2)/max(.001,d3)) end
  return mix(p,q,(s-d1)/d2)
end
-- A staggered run-out sampled on race time. Keep props in the same moving
-- frame as their operator and carry the path across the preview/stop boundary.
local function deploy(c,id,target)
  if not c.deploying then return target,0 end
  local s=c.s
  local path=s.departures[id]
  if not path then
    local pose=s.actors[id]
    local first=pose and pose.pos or staging(c,id)
    local dist=(target-first):length()
    local delay=.024+((id*17+c.seed*7)%7)*.043
    local duration=max(.64,min(1.34,.436+dist*.244))
    path={first=first,delay=delay,duration=duration}
    s.departures[id]=path
  end
  local phase=clip((c.now-(c.pit.cue or c.pit.start)-path.delay)/path.duration)
  if phase>=1 then return target,0 end
  local targetOnRoad=ground(c,target)
  local progress=pace(phase)
  local at=transit(c,path.first,targetOnRoad,progress,true)
  return at+(target-targetOnRoad),sin(math.pi*progress)
end
local function workerId(c,i,role)
  if c.f1 then
    local k=(i-1)*3+role
    if k==12 and c.count==14 and c.pit.fuelStart then return nil end
    return k
  end
  if not c.stock then return role<=2 and role or nil end
  if role==1 then return i<=2 and 1 or 2 end
  if role==2 and i<=2 then return 3 end
end
local function tyreSpot(c,i,role)
  local h=c.wheels[i]
  local y=role==1 and 0 or role==2 and (c.f1 and -.635 or i<3 and -.638 or .638) or .635
  return ground(c,h.center+h.out*(role==1 and .866 or .735)+c.y*y)
end
local function workerPose(c,w,role,idx)
  local i=w.index
  local here,dir=tyreSpot(c,i,role),-c.wheels[i].out
  local t,a,b=c.t,w.start,w.finish
  local dt=(b-a)*.205
  local before,after
  for _,other in ipairs(c.pit.wheels) do
    if workerId(c,other.index,role)==idx then
      if other.finish<=a and (not before or other.finish>before.finish) then before=other end
      if other.start>=b and (not after or other.start<after.start) then after=other end
    end
  end
  if role==2 and not c.stock and not c.f1 and b-a<4.2 and
      ((before and before.index==4 and i==3) or (after and after.index==3 and i==4)) then
    -- On a shortened GT stop the carrier must leave the right hand
    -- receiving bay before the gunner starts the run round the tail.
    dt=(b-a)*.322
  end
  local pos,run,face=here,0,dir
  -- The carrier at the destination must get past the gunner to reach
  -- the inside edge of the hub. Take the short line round the bumper
  -- first, leaving the outer arc open for the gunner and his air line.
  local lane=role==2 and .727 or 0
  local function line(nextWheel,progress)
    if nextWheel and nextWheel.index%2~=i%2 and (i<=2)==(nextWheel.index<=2)
        and workerId(c,i,2) then
      local airLane=not c.stock and not c.f1 and i<=2 and .986 or 0
      lane=airLane+(role==2 and 0 or min(.71,max(.03,(b-a-3)*.255)))
      if role==2 then return pace(progress*1.325) end
      return pace(progress*1.082)
    elseif nextWheel and nextWheel.index%2==i%2 and role==1 then
      -- Along one sill the gunner goes first, inside the returning tyre.
      return pace(progress*1.31)
    end
    return pace(progress)
  end
  local back=here-dir*(c.f1 and .47 or .594)
  if t<a+dt then
    local v=before and line(before,(t-a+dt)/(2*dt)) or smooth(c.pit.ready or c.pit.start,a+dt,t)
    local src=before and tyreSpot(c,before.index,role) or back
    pos=transit(c,src,here,v,nil,lane)
    run=sin(v*math.pi)
    face=unit(mix(dir,unit(transit(c,src,here,min(1,v+.03),nil,lane)-pos,dir),run),dir)
  elseif t>b-dt then
    local v=after and line(after,(t-b+dt)/(2*dt)) or smooth(b-dt,b,t)
    local dst=after and tyreSpot(c,after.index,role) or back
    pos=transit(c,here,dst,v,nil,lane)
    run=sin(v*math.pi)
    if after then face=unit(mix(dir,unit(transit(c,here,dst,min(1,v+.03),nil,lane)-pos,dir),run),dir) end
  end
  if c.deploying then pos,run=deploy(c,idx,pos) end
  if c.stock and role==2 and i==2 and not before and not c.preview and t<a+(b-a)*.31 then
    -- The front carrier has just delivered the left spare. Send him
    -- around the nose with clearance for the bumper, rather than asking
    -- him to skim its exact corner on very small slow-motion frames.
    local prior=c.s.actors[idx]
    if prior then
      local old=prior.pos-c.center
      local x,y=old:dot(c.x),old:dot(c.y)
      if x<c.w+.372 then
        local gate=x<-.7 and y<c.l+1.136 and -1 or 1
        pos=pitPoint(c,gate*(c.w+.435),c.l+1.321)
      end
    end
  end
  if c.count==3 and c.s.docks.side==1 and role==1 and i==2 and not before and not c.preview then
    -- In a three-person GT team one of the changers has rolled the
    -- opposite spare. Slip behind the pneumatic coupling, not between
    -- the coupling and the front bumper.
    local prior=c.s.actors[idx]
    if prior then
      local old=prior.pos-c.center
      local x,y=old:dot(c.x),old:dot(c.y)
      if x<1.17 then
        pos=pitPoint(c,x<-.75 and y<c.l+2.01 and -1.61 or 1.57,c.l+2.4)
      end
    end
  end
  local fueling=c.pit.fuelEnd and t<c.pit.fuelEnd-.3 and t>c.pit.fuelStart
  local rearCross=before and before.index==4 and i==3 and t<a+(b-a)*.30 or
                  after and after.index==3 and i==4 and t>b-dt
  if rearCross and fueling and not c.f1 then
    local prior=c.s.actors[idx]
    local pump=c.s.actors[c.s.fueler]
    if prior and pump and (pump.pos-c.center):dot(c.x)<0 then
      local old=prior.pos-c.center
      local x,y=old:dot(c.x),old:dot(c.y)
      local px,py=(pump.pos-c.center):dot(c.x),(pump.pos-c.center):dot(c.y)
      -- Clearing the bumper is insufficient while the fueler is still
      -- behind the rear quarter. Pass around both his boots and the can.
      if role==2 and b-a<4.2 and x>=.85 then
        -- Leave the receipt slot on a diagonal. Returning to the previous
        -- hub first would send the two GT workers into the same aisle.
        pos=y> -c.l-1.026 and pitPoint(c,c.w+1.317,-c.l-1.68) or pitPoint(c,px-.857,py-.793)
      elseif y<py+.32 and x<.85 and x>px-.63 then
        pos=pitPoint(c,px-.857,py-.793)
      elseif y<py+.39 and x<=px-.63 then
        pos=pitPoint(c,px-.738,py+.693)
      end
    end
  end
  if role==2 and not c.f1 and before and before.index%2==i%2 and t<a+dt*1.20 then
    pos=pos-dir*(.95*(1-smooth(a+.28*dt,a+dt*1.20,t)))
  elseif role==2 and not c.f1 and after and after.index%2==i%2 and t>b-dt then
    pos=pos-dir*(.95*smooth(b-dt,b-.49*dt,t))
  end
  if c.stock and role==2 and i==1 and (before or c.s.docks.side==1) and t<a+(b-a)*.31 then
    local old=c.s.actors[idx]
    local outer=before and 1.12 or .45
    if old and (old.pos-c.center):dot(c.x)<-c.w-outer then
      -- Walk past the back of the left gunner before turning in. A
      -- diagonal from the tyre stack would run into his shoulders.
      local jack=c.s.actors[4]
      local passing=before and jack and (jack.pos-c.center):dot(c.y)>.155
      local outside=(old.pos-c.center):dot(c.y)>c.l-.438 or passing
      pos=pitPoint(c,-c.w-(outside and 1.936 or .55),c.l-(passing and .501 or .691))
    end
  end
  local bend=(b-a)*.205
  local low=window(t,a+bend*.48,b-bend*.37,bend*.685)
  return pos,face,low,run
end
local tyreCrew=require('/lua/ge/extensions/gridcrew/tyreCrew')(shape,actor,ground,unit,pace,workerId,compounds,wrench)
local function tyre(c,w,masked)
  local i=w.index
  local h=c.wheels[i]
  local o,hub,u=h.out,h.center,c.up
  local t=(c.t-w.start)/(w.finish-w.start)
  local q=h.q or c.q
  local key='w'..i
  local function at(v) return mix(w.start,w.finish,v) end
  local old=compounds[c.pit.before and c.pit.before[i]] or '9a9da0'
  local new=compounds[c.order.compound] or compounds.Medium
  local replaced=t>=.648
  local away=t>.355 and t<.648
  if masked and not c.hubs and not away then shape(c,'wheel',hub,q,replaced and new or old,h.scale) end
  local carrier=workerId(c,i,2)
  local fitter=workerId(c,i,3)
  local change=c.change[i]
  if t<0 or t>=1 then return end
  local gun=workerId(c,i,1)
  local pos,face,low,run=workerPose(c,w,1,gun)
  local impact=window(t,.181,.366,.069)+window(t,.623,.81,.062)
  local retreat=window(t,.30,.696,.114)
  pos=pos+o*(.273*retreat)
  local gRight=face:cross(u)
  -- The housing reacts to torque about the socket axis. The socket
  -- itself is engaged with the nut, so it must not vibrate off centre.
  local buzz=sin(c.t*151)*.062*impact
  local vertical=unit(reject(u,o),u)
  local toolUp=vertical*cos(buzz)+(-o):cross(vertical)*sin(buzz)
  local parked=pos+face*.341+u*(1.015-low*.537+.202*retreat)+gRight*.163
  -- Handle to socket .221 m, wheel centre to nut .151 m before scaling.
  local tool=mix(parked,hub+o*(.221+.151*h.scale.x)-toolUp*.083,impact)
  local aim=unit(mix(face,-o,impact),-o)
  local point=tool+aim*.071-gRight*.043+toolUp*.065
  local person=tyreCrew.gunner(c,change,pos,face,low,run,point,tool)
  if person then
    local aside=not fitter and max(window(t,.303,.683,.065),smooth(.763,.842,t)) or 0
    -- Keep the air gun in the right hand, angled down and clear of
    -- the tyre when the left glove guides the bead onto the hub.
    local axis=unit(mix(-o,person.face*.424-u*.901,aside),-o)
    wrench(c,person,tool,axis,max(impact,aside),toolUp)
  end
  sound(c,key..'off','loosen',hub,at(.241),.69,.975+i*.016)
  sound(c,key..'out','wheel',hub,at(.404),.3,1.08)
  sound(c,key..'in','wheel',hub,at(.648),.42,1.04)
  sound(c,key..'on','tighten',hub,at(.69),.71,1.03-i*.009)

  if carrier then
    tyreCrew.helper(c,change,carrier,2,workerPose(c,w,2,carrier))
  end
  if fitter then
    tyreCrew.helper(c,change,fitter,3,workerPose(c,w,3,fitter))
  end
end
-- Roll along the sill and around the nose. Parameterise by the path
-- length at the operator's feet, not the much smaller radius at the jack.
local function trolley(c,a,b)
  local half=c.pit.transfer or min(.78,(b-a)*.072)
  local t=c.pit.side and (c.pit.side==1 and 0 or 1) or pace(.5+(c.t-(a+b)*.5)/(2*half))
  local r,y=c.w+.05,c.l+1.068
  local radius=r+1.267
  local s=t*(2*y+math.pi*radius)
  local theta=max(0,min(math.pi,(s-y)/radius))
  local along=max(0,min(y,s,2*y+math.pi*radius-s))
  local out=c.x*cos(theta)+c.y*sin(theta)
  return c.center+out*r+c.y*along,-out,window(t,0,1,.14)
end
local function raiseJack(c,id,base,dir,lift,v,transfer)
  local old=c.s.actors[id]
  if old and (c.deploying or old.offDuty or c.idle) and lift<.001 then
    -- Follow the person pushing the trolley when the dispatch target is
    -- refined by a moving car. Never jump ahead of the operator's stride.
    local dt=c.now-old.time
    if dt>=0 and dt<.38 then
      local delta=reject(base-dir*1.267-old.pos,c.up)
      local d=delta:length()
      local step=dt*min(c.idle and 2.92 or 4.65,(old.actual or 0)+dt*16.4)
      if d>step and d>.0001 then base=base-delta*(1-step/d) end
    end
  end
  -- Stop rolling out at the wall. Move the idle jack with the operator
  -- so the handle stays in both hands even in a narrow garage.
  if lift<.001 then
    local x=(base-dir*1.267-c.center):dot(c.x)
    base=base+c.x*(max(c.left,min(c.right,x))-x)
  end
  local pos=base-dir*(1.267+.223*clip(lift/.101))
  if not c.planning and not c.batch and not spacing.jackLoaded(c) then
    base=base+c.path[id].shift
  end
  local q,right=quatFromDir(dir,c.up),dir:cross(c.up)
  shape(c,'jack',base,q)
  shape(c,'saddle',base+c.up*(.072+lift),q)
  local effort=clip(lift/.101)
  local angle=.31+.55*effort+.051*sin(v*math.pi)
  if c.stock then angle=angle+.112*sin(3*tau*effort)*sin(math.pi*effort) end
  local arm=c.up*cos(angle)-dir*sin(angle)
  local pivot=base-dir*.48+c.up*.126
  shape(c,'lever',pivot,quatFromDir(dir*cos(angle)+c.up*sin(angle),arm))
  local handle=pivot+arm*.775
  local operator=actor(c,id,pos,dir,.44+.32*effort+.06*sin(v*math.pi),max(transfer,sin(v*math.pi)),
        handle-right*.149,handle+right*.149,base,'lever')
  if operator then operator.item={kind='jack',dir=dir} end
  return operator
end
local bayLayout
local function jackLane(c,id,dir)
  if not c.f1 or not bayLayout then return dir end
  -- In short tandem stalls the front and rear trolley handles can meet
  -- between two cars. Splay the handles to opposite sides, rotating each
  -- entire assembly around its saddle so both grips stay within reach.
  local s=c.s
  s.jackLane=s.jackLane or {}
  if not s.jackLane[id] then
    local sign=id==13 and 1 or -1
    local bias=0
    local ref=c.pit.box and c.pit.box.pos and V(unpack(c.pit.box.pos)) or s.origin
    for team,b in pairs(bayLayout) do
      if team~=c.seed and b.pos then
        local delta=V(unpack(b.pos))-ref
        -- Allow for a driver stopping short or long. Keep the lateral
        -- choice tied to the stalls so the two handles diverge even on
        -- cars whose reference node is offset from the centreline.
        local offset=(s.origin-ref):dot(c.y)*sign
        local along=delta:dot(c.y)*sign-offset
        local x=delta:dot(c.x)
        if along>1 and along<9.21 and abs(x)<1.76 and abs(delta:dot(c.up))<1 then
          bias=abs(x)>.18 and (x>0 and .23 or -.23) or sign*.23
          -- If the driver stopped short, give the rear operator a little
          -- more time to roll the jack from the marked lane to the car.
          if id==14 then s.rearDelay=min(.123,max(0,offset)*.12) end
          break
        end
      end
    end
    s.jackLane[id]=bias
  end
  local bias=s.jackLane[id]
  if bias~=0 then return unit(dir+c.x*bias,dir) end
  return dir
end
local function jack(c,id,anchor,dir,a,b,transfer)
  dir=jackLane(c,id,dir)
  local v=window(c.t,c.pit.ready or c.pit.start,b,min(.51,(b-a)*.14))
  transfer=transfer or 0
  local lift=max(0,min(.165,(onBody(c,anchor)-anchor):dot(c.up)))*v*(1-transfer)
  local base=ground(c,anchor,true)-dir*((1-v)*.736)
  if c.f1 and id==14 then
    -- Leave a corridor for the arriving car until it stops on its marks.
    local clear=.117+(c.s.rearDelay or 0)
    base=base+c.x*(1.986*(1-smooth(c.pit.ready or c.pit.start,a+clear,c.t)))
  end
  if c.deploying then
    local pos=base-dir*1.267
    base=base+(deploy(c,id,pos)-pos)
  end
  raiseJack(c,id,base,dir,lift,v,transfer)
  sound(c,'jackUp'..id,'jack',base,a+.17,.45,1.09)
  if c.stock and not c.pit.side then
    local mid,gap=(a+b)*.5,c.pit.transfer or min(.78,(b-a)*.072)
    sound(c,'jackSwap','jack',base,mid-gap-.513,.38,.84)
    sound(c,'jackOther','jack',base,mid+gap+.17,.45,1.09)
  end
  sound(c,'jackDown'..id,'jack',base,b-.431,.38,.84)
end
local function airJacks(c,a,b)
  -- The pneumatic ram lives inside the sill, the foot stays planted as
  -- the chassis rises. Timing matches the owner-side physics controller.
  local u=c.up
  local extend=window(c.t,a-.03,b-.035,.13)
  local home=c.profile.jack and c.s.origin+c.s.rest.x*c.profile.jack[1]+c.s.rest.y*c.profile.jack[2]+c.s.rest.up*c.profile.jack[3]
    or pitPoint(c,c.w*.47,c.l+.787,.687)
  local port=onBody(c,home)
  local off=port-c.center
  local dir
  if abs(off:dot(c.y))>c.l then
    dir=off:dot(c.y)>0 and -c.y or c.y
  else
    dir=off:dot(c.x)>0 and -c.x or c.x
  end
  local right=dir:cross(u)
  local incoming=window(c.t,c.pit.ready or c.pit.start,b,.73)
  local connected=window(c.t,a-.411,b-.572,.428)
  local feet=deploy(c,3,ground(c,home)-dir*(.702+1.273*(1-incoming)))
  if c.occupied[3] then return end
  local tank=ground(c,home,true)-dir*1.216-right*1.29
  if c.pit.box and c.pit.box.airStand then tank=ground(c,V(unpack(c.pit.box.airStand)),true) end
  local tip=mix(feet+dir*.432+u*1.012,port-dir*.192,connected)
  local coupling=quatFromDir(dir,u)
  shape(c,'airtank',tank,coupling)
  shape(c,'airplug',tip,coupling)
  local bend=max(.08,min(.41,(tip-tank):dot(u)*.46))
  segmentedHose(c,tank+dir*.09+u*.833,tip-dir*.163,.447,bend)
  local low=clip((1.293-(home-c.center):dot(u))*1.13)*incoming
  actor(c,3,feet,dir,low,sin(incoming*math.pi),tip-dir*.082-right*.051,tip+dir*.041,port,'airplug')
  if extend>0 then
    for side=-1,1,2 do
      for axle=-1,1,2 do
        local groundPt=ground(c,pitPoint(c,side*c.w*.897,axle*c.l*.529),c.near)
        shape(c,'airjack',groundPt+u*(.091+c.jackTravel),c.q)
        shape(c,'airfoot',groundPt+u*(.094*(1-extend)),c.q)
      end
    end
  end
  sound(c,'airIn','click',port,a-.057,.501,1.21)
  sound(c,'airUp','jack',port,a+.083,.51,1.31)
  sound(c,'airDown','jack',port,b-.729,.475,.774)
  sound(c,'airOut','click',port,b-.837,.473,1.104)
end
local function wheels(c)
  local a,b=c.pit.tireStart,c.pit.tireEnd
  if not a or c.t>=b then return end
  local masked=not c.planning and not c.hubs and c.t>a+.1 and c.t<b-.095 and c.near and mask(c)
  -- Some vehicles share a single wheel mesh across all four corners.
  -- Keep untouched corners visible for the duration of a partial change.
  if masked and #c.pit.wheels<4 then
    for i,h in ipairs(c.wheels) do
      local selected=false
      for _,w in ipairs(c.pit.wheels) do if w.index==i then selected=true;break end end
      if not selected then shape(c,'wheel',h.center,c.q,'9a9da0',h.scale) end
    end
  end
  for _,w in ipairs(c.pit.wheels or {}) do
    if c.t<a then
      for role=1,3 do
        local id=workerId(c,w.index,role)
        if id and not c.occupied[id] then
          local pos,face,low,run=workerPose(c,w,role,id)
          if role==1 then
            local gun=pos+face*.34+c.up*1.014+face:cross(c.up)*.163
            wrench(c,actor(c,id,pos,face,low,run,gun+face*.06,gun,nil,'gun'),gun,face)
          else actor(c,id,pos,face,low,run) end
        end
      end
    else tyre(c,w,masked or c.hubs) end
  end
  local pt=c.profile.jack
  local front=pt and c.s.origin+c.s.rest.x*pt[1]+c.s.rest.y*pt[2]+c.s.rest.up*pt[3] or pitPoint(c,0,c.l+.72)
  if not c.stock and not c.f1 then
    airJacks(c,a,b)
  elseif c.stock and not c.profile.jack then
    local side,dir,transfer=trolley(c,a,b)
    jack(c,4,side,dir,a,b,transfer)
  else
    jack(c,c.f1 and 13 or 4,front,-c.y,a,b)
  end
  if c.f1 then
    jack(c,14,pitPoint(c,0,-c.l-.72),c.y,a,b)
    for k=15,18 do
      if k<=c.count and (k~=15 or not c.pit.fuelStart) then
        local side=k%2==1 and -1 or 1
        local f=k>16 and -c.y or c.x*(-side)
        local target=pitPoint(c,(k>16 and .73 or c.w+.063)*side,k>16 and c.l+.632 or 0,k>16 and .39 or .934)
        local v=window(c.t,c.pit.ready or c.pit.start,b,.461)
        local lead=1.06
        if k>16 and c.s.jackLane and c.s.jackLane[13]==0 then
          -- Stand inside the arc used to roll the front spare across.
          -- There is a dedicated outer position when the jack is skewed
          -- by the rear trolley of a neighbouring team.
          lead=-.133
        end
        local feet=ground(c,target)-f*(.662+lead*(1-v))
        if k>16 and c.s.jackLane and c.s.jackLane[13]~=0 then
          -- Clear the lane of a rear trolley from the next bay before
          -- backing away from the nose. Keep the final contact unchanged.
          feet=feet+c.x*(side*.79*(1-v))
        end
        local pos=deploy(c,k,feet)
        local grip=mix(pos+f*.328+c.up*.984,target,v)
        actor(c,k,pos,f,(k>16 and .94 or .46)*v,sin(v*math.pi),
              grip-f:cross(c.up)*.103,grip+f:cross(c.up)*.103,target,'panel')
      end
    end
  end
end

local function refuel(c)
  local a,b=c.pit.fuelStart,c.pit.fuelEnd
  if not a or c.t>=b then return end
  if c.t<a and c.pit.tireEnd and a>=c.pit.tireEnd then return end
  local id=c.stock and 5 or c.f1 and (c.count==14 and 12 or 15) or min(c.count,4)
  if c.occupied[id] then return end
  -- Set the working height, shoe marks and hose pedestal once. Raising
  -- the filler must move the nozzle and wrists, never the operator's hips.
  local ref=c.s.rest
  local pt=c.profile.fuel
  local home=pt and c.s.origin+ref.x*pt[1]+ref.y*pt[2]+ref.up*pt[3] or pitPoint(c,-c.w-.083,-c.l-.293,.941)
  local cap=onBody(c,home)
  local sign=(home-c.center):dot(c.x)<0 and -1 or 1
  local dir=c.x*(-sign)
  local corner=not c.f1 and c.pit.tireStart and (home-c.center):dot(c.y)<-c.l+.12
  if corner then dir=unit(dir*.53+c.y*.848) end
  local right=dir:cross(c.up)
  local v=window(c.t,a,b,.72)
  local reach=window(c.t,a+.366,b-.366,.434)
  local align=corner and ground(c,home)-dir*.731 or ground(c,home)-dir*.676-c.y*.364
  local foot=deploy(c,id,align-c.x*(-sign*(1-v)*1.20))
  if corner and c.stock and c.narrow==sign then
    -- Stand at the back of the quarter panel. There is only one track
    -- for the gunner between the fuel inlet and the pit wall.
    align=pitPoint(c,sign*.434,-c.l-1.081)
    dir=unit(reject(home-align,c.up),c.y)
    right=dir:cross(c.up)
    foot=deploy(c,id,align-c.y*((1-v)*.88))
  end
  if not c.stock and not c.f1 and corner and c.t<a then
    -- Leave the rear spare a clear path when it is being lined up with
    -- a car that stopped wide of the box. The nozzle is not coupled yet.
    local clear=1-smooth(a-.67,a,c.t)
    foot=foot-c.y*(clear*.74)
  end
  local last=c.s.actors[id]
  if last and v<.01 and c.pit.tireStart and c.now-last.time<.38 then
    -- A helper can be at the wheel rack when the fuel hand-off starts.
    -- Travel with the hands until he has reached the fuel mark.
    local delta=reject(foot-last.pos,c.up)
    local dt=max(0,c.now-last.time)
    local step=dt*min(4.65,(last.actual or 0)+dt*16.4)
    if delta:length()>step then foot=last.pos+unit(delta)*step end
  end
  local h=(home-c.floor):dot(c.up)
  local hand=mix(foot+dir*.42+c.up*1.04,cap,reach)
  local low=clip((1.292-h)*1.12)*v
  if c.stock then
    -- The can rotates about the spout and stays coupled while it pours.
    local f=dir*cos(.894*reach)-c.up*sin(.894*reach)
    local u=c.up*cos(.894*reach)+dir*sin(.894*reach)
    local center=hand-f*.300-u*.253
    shape(c,'can',center,quatFromDir(f,u))
    actor(c,id,foot,dir,low,sin(v*math.pi),center+u*.312-f*.082,center+right*.155-f*.056,cap,'lever')
  else
    local tower=ground(c,home,true)+c.x*(sign*2.821)-c.y*.595
    if c.pit.box and c.pit.box.fuelStand then tower=ground(c,V(unpack(c.pit.box.fuelStand)),true) end
    local mount=tower+dir*.81+c.up*1.738
    local nozzle=hand-dir*.195
    shape(c,'stand',tower,quatFromDir(dir,c.up))
    shape(c,'nozzle',nozzle,quatFromDir(dir,c.up))
    actor(c,id,foot,dir,low,sin(v*math.pi),
          nozzle-right*.135,nozzle+right*.135,cap,'nozzle')
    local endPt=nozzle-dir*.171
    if not c.f1 and c.count>=5 and not c.occupied[5] then
      -- Feed the line past the operator's forward elbow, not through
      -- their back. Keep the helper's helmet clear of the gantry too.
      local support=ground(c,tower)+dir*(.709+.347*v)+c.y*(corner and -1.087 or .964)
      if corner and sign<0 and c.left> -3.27 and not (c.pit.box and c.pit.box.fuelStand) then
        -- With a garage wall close to the filler the line must be fed
        -- from behind the crossing, leaving the passage around the
        -- nozzle open to both the changer and the carrier.
        local depth=c.space and c.space[-1] or 10
        support=pitPoint(c,max(c.left+.163,-c.w-1.487),-min(c.l+2.983,max(3.55,depth-.39)))
      end
      local assist=deploy(c,5,support)
      local focus=assist+dir*.407+c.y*.081+c.up*1.184
      local grip=unit(dir*.78+c.y*.62)
      local p1,p2=focus-grip*.114,focus+grip*.114
      actor(c,5,assist,dir,.057,.3*sin(v*math.pi),p1,p2,nozzle,'hose')
      if c.near then
        guided(c,mount,mount-c.up*.413,p1-grip*.237,p1,8)
        guided(c,p1,focus,focus,p2,1)
        guided(c,p2,p2+grip*.309-c.up*.207,endPt-dir*.376+c.y*.195-c.up*.197,endPt,11)
      else hose(c,mount,endPt) end
    elseif c.occupied[5] and not c.f1 then
      -- Keep the flexible line attached while its helper stages a wheel.
      segmentedHose(c,mount,endPt,1,.51)
    else hose(c,mount,endPt) end
  end
  sound(c,'attach','click',cap,a+.754,.581)
  repeatSound(c,'flow','pump',cap,a+.8,b-.8,.877,.37)
  sound(c,'detach','click',cap,b-.783,.514,.89)
end

-- Locate the most displaced accessible exterior node. Do this once per
-- stop, ignoring wheels and loose debris that have left the vehicle.
local function findDamage(c)
  local data=core_vehicle_manager and core_vehicle_manager.getVehicleData(c.s.vehicle)
  local vdata=data and data.vdata
  local ref=vdata and vdata.refNodes and vdata.refNodes[0]
  local nodes=vdata and vdata.nodes
  local refNode=ref and nodes and nodes[ref.ref]
  local target,best=nil,.043^2
  if refNode and refNode.pos then
    local base=V(refNode.pos)
    for _,node in pairs(nodes) do
      if node.pos and node.cid and not node.wheelID then
        local diff=V(node.pos)-base
        local rest=c.origin-c.x*diff.x-c.y*diff.y+c.up*diff.z
        local pt=rest-c.center
        local z=pt:dot(c.up)
        if z>.39 and z<1.34 and (abs(pt:dot(c.x))>c.w*.89 or abs(pt:dot(c.y))>c.l+.35) then
          local world=c.origin+V(c.car:getNodePosition(node.cid))
          local d=(rest-world):squaredLength()
          if d>best and d<.54^2 then
            target=mix(world,rest,.34)
            best=d
          end
        end
      end
    end
  end
  return target or pitPoint(c,c.w+.1,.32,.78)
end
function M.panelView(driver)
  local session=driver and driver.pit and sessions[tostring(driver.team or driver.id)]
  if session and session.id==driver.pit.id then return session.panel end
end
local function panel(c,a,b)
  if c.t<a or c.t>=b then return end
  if not c.s.dent then c.s.dent=c.profile.body and localToWorld(c,c.profile.body) or findDamage(c) end
  local target=c.s.dent
  local offset=target-c.center
  local side=offset:dot(c.x)
  local length=offset:dot(c.y)
  local f=abs(length)>c.l+.316 and c.y*(length<0 and 1 or -1) or c.x*(side<0 and 1 or -1)
  local r=f:cross(c.up)
  c.s.panel=c.s.panel or {point=target,inward=f}
  local enter=min((b-a)*.224,.81)
  local v=window(c.t,a,b,enter)
  local pos=ground(c,target)-f*(.674+1.428*(1-v))
  local low=clip((1.32-offset:dot(c.up))/.72)*v
  local cycle=(c.t-a-enter)/.534
  local recoil=(1-cos(cycle*tau))*.5
  -- The mallet strikes with its rubber face at local (0,.206,.097).
  -- The handle swings out on recovery, while the other palm braces the panel.
  local swing=.68*recoil*v+.35*(1-v)
  local head=f*cos(swing)-c.up*sin(swing)
  local shaft=-c.up*cos(swing)-f*sin(swing)
  local grip=mix(pos+f*.364+c.up*.949,
    target-f*(.097+.138*recoil)+c.up*(.206+.047*recoil),v)
  local brace=mix(pos+f*.363-r*.231+c.up*.973,target-r*.209-f*.056+c.up*.116,v)
  local hand=actor(c,1,pos,f,low,sin(v*math.pi),brace,grip,target,'mallet')
  if hand then shape(c,'hammer',hand.hand or grip,quatFromDir(shaft,head)) end
  repeatSound(c,'dent','mallet',target,a+enter,b-enter,.534,.65)
  if c.order.repair=='full' then
    local panelPos=pitPoint(c,-.54,c.l+.681,.727)
    local p2=ground(c,panelPos)+c.y*(.683+1.262*(1-v))
    local tool=mix(p2-c.y*.315+c.up,panelPos+c.y*.207+c.up*(.038*sin(cycle*3.6)),v)
    wrench(c,actor(c,2,p2,-c.y,v*.798,sin(v*math.pi),tool+c.x*.104,tool,panelPos,'gun'),tool,-c.y)
    repeatSound(c,'full','tighten',tool,a+enter+.311,b-enter,1.84,.39)
  end
end
local function repair(c)
  if c.pit.repairStart and c.order.repair~='none' then panel(c,c.pit.repairStart,c.pit.repairEnd) end
end
-- Step sideways first, then curve back to a reserved mark. A departing
-- crew must clear the driver's lane before returning to relaxed poses.
local function withdraw(c,i,dest)
  local s,now=c.s,c.now
  local pose=s.actors[i]
  if not pose then return dest,1 end
  local path=s.returns[i]
  -- A changer may have started walking off before the release, or a
  -- relay may just have filled his slot. Retarget him to the parked
  -- tyre so a repeat order starts with his hands at the rack.
  local moved=c.idle and path and s.waiting and s.waiting[i] and (path.goal-dest):length()>.05
  if moved or pose.task~='rest' and not pose.offDuty then
    local start=pose.pos
    local side=(dest-c.center):dot(c.x)<0 and -1 or 1
    local x=(start-c.center):dot(c.x)
    local across=c.x*(side*max(c.w+1.12,abs(x))-x)
    local p1=start+across
    local p2=dest+c.y*((start-dest):dot(c.y)*.442)
    local distance=(start-p1):length()+.68*(p1-p2):length()+(p2-dest):length()
    path={at=now,first=start,via=p1,control=p2,goal=dest,
      duration=max(.88,min(3.12,.34+distance*.394)),item=pose.item or moved and path.item}
    s.returns[i]=path
  end
  if not path then return dest,1 end
  local t=clip((now-path.at)/path.duration)
  local v=pace(t)
  local u=1-v
  local pos=path.first*(u^3)+path.via*(3*v*u*u)+path.control*(3*v*v*u)+path.goal*(v^3)
  return pos,t,path.item
end
local function parkEquipment(c,i,item,foot,v,head)
  local pose=c.s.actors[i]
  if not (item and pose) then return false end
  if item.kind=='jack' then
    -- Roll the unloaded trolley sideways while the mechanic holds the bar.
    local parked=raiseJack(c,i,ground(c,foot+item.dir*1.267,true),item.dir,0,0,0)
    if parked then parked.offDuty=true end
    return true
  end
  return false
end
local function standBy(c)
  if c.idle and not c.s.waiting then
    c.s.waiting={}
    for i=1,c.count do c.s.waiting[i]=tyreCrew.waiting(c,i) end
    if c.f1 then
      for i=17,min(18,c.count) do staging(c,i) end
    end
  end
  -- Reserve the marshal's mark at the front before the tyre crew takes
  -- the outer row. At a narrow wall there may be no clear passing lane.
  if c.idle and c.count>5 and not (c.f1 and c.count<=18) then staging(c,c.count) end
  local leaving=c.preview and 0 or smooth(c.pit.finish-.917,c.pit.finish-.17,c.t)
  -- With a five-person Cup crew the fueler doubles as release marshal.
  -- Keep them at the rear until the front carrier is through the aisle.
  -- Running for the paddle between jobs would block the left-front hub.
  local rearDuty=c.stock and c.count==5 and c.pit.tireStart and not c.pit.side
    and (c.preview or c.now<mix(c.pit.tireStart,c.pit.tireEnd,c.narrow==-1 and 1 or .721))
  for i=1,c.count do
    if not c.occupied[i] then
      if i==c.count and not c.idle and not rearDuty then
        local side=c.fileSide or c.stock and c.narrow or 1
        local foot=deploy(c,i,pitPoint(c,side*(-c.w-1.304-.54*leaving),c.l+1.32))
        local dir=unit(c.center-foot)
        local r=dir:cross(c.up)
        local guard=foot+c.up*1.766+dir*.353+r*.168
        local release=foot+c.up*1.396+c.y*.556
        local palm=mix(guard,release,leaving)
        local paddleUp=unit(c.up+r*(leaving*.9))
        local guide=mix(foot+c.up*.814-r*.239+dir*.081,
          foot+c.up*1.526-r*.465+dir*.365,sin(leaving*math.pi))
        local chief=actor(c,i,foot,dir,0,sin(leaving*math.pi),guide,palm,c.center+c.up,'signal')
        chief.item={kind='paddle',released=leaving>.57}
        shape(c,'paddle',chief.hand or palm,quatFromDir(dir,paddleUp),leaving>.57 and '20f388' or 'fb2124')
      else
        local foot,v,item=withdraw(c,i,not fileRow(c,i) and tyreCrew.waiting(c,i) or staging(c,i))
        local head=unit(reject(c.center-foot,c.up),c.y)
        if c.idle and not item and (c.f1 and (i==13 or i==14) or c.stock and i==4) then
          item={kind='jack',dir=c.stock and -c.x or i==13 and -c.y or c.y}
        end
        if not parkEquipment(c,i,item,foot,v,head) then
          local side=head:cross(c.up)
          local rhythm=c.t*.87+i*2.39
          local inspect=.026*(1+sin(rhythm))
          local focus=c.center+c.y*(c.l*sin(.57*rhythm))+c.up*(.83+.24*cos(rhythm*.7))
          local left,right
          -- Stagger waiting poses. Some check a glove, others rest a hand
          -- on a hip or briefly key the radio clipped to the right shoulder.
          local style=(i+c.seed)%4
          if style==0 then
            local palm=foot+c.up*(1.054+.042*cos(rhythm))+head*.32
            left,right=palm-side*.085,palm+side*.075+c.up*.033
          elseif style==1 then
            left=foot+c.up*1.001-side*.187+head*.075
            local mic=foot+c.up*1.354+head*.205+side*.144
            right=mix(foot+c.up*.802+side*.226+head*.079,mic,smooth(.05,.81,sin(rhythm)))
          elseif style==2 then
            right=foot+c.up*1.022+side*.195+head*.061
          end
          if v<.82 then left,right=nil,nil end
          if item then right=nil end
          local off=actor(c,i,foot,head,inspect,0,left,right,focus,'rest')
          if off and item and off.hand then
            local move=off.face
            local lean=smooth(.04,.59,v)
            if item.kind=='gun' then
              local aim=unit(move*(1-.63*lean)-c.up*(.45+.53*lean))
              shape(c,'gun',off.hand,quatFromDir(aim,c.up))
            elseif item.kind=='paddle' then
              local angle=1.02-lean*2.39
              local vertical=c.up*cos(angle)+move*sin(angle)
              shape(c,'paddle',off.hand,quatFromDir(move*cos(angle)-c.up*sin(angle),vertical),item.released and v<.82 and '20f388' or '222733')
            end
          end
        end
      end
    end
  end
end

local function stage(c)
  tyreCrew.run(c)
  if not c.idle and (c.preview or c.now<(c.pit.ready or c.pit.start)) then
    c.deploying=true
    c.t=c.pit.ready or c.pit.start
    wheels(c)
    refuel(c)
    c.t=c.now
  elseif not c.preview then
    wheels(c)
    refuel(c)
    repair(c)
  end
  standBy(c)
end

-- Distant meshes have no separate arms. Reuse their proposed stride
-- after separation instead of re-evaluating the whole tool animation.
local function silhouettes(c)
  for id=1,c.count do
    local point=c.path[id]
    local nextPose=point.body
    local old=c.s.actors[id]
    local pos=nextPose.pos+point.shift
    if old and point.travel and point.travel>.0001 then
      nextPose.actual=reject(pos-old.pos,c.up):length()/point.travel
      nextPose.speed=mix(old.speed or 0,nextPose.actual,1-math.exp(-point.travel*17))
    end
    nextPose.pos=pos
    local detailed=false
    c.s.actors[id]=nextPose
    shape(c,nextPose.crouch>.48 and 'far_low' or 'far',
      pos+c.up*(abs(sin(nextPose.phase))*.048*nextPose.run),quatFromDir(nextPose.face,c.up))
  end
end

local function render(car,driver,t,cfg,profile)
  local pit=driver.pit
  if not pit or not car or not pit.preview and (not pit.start or not pit.finish or t>=pit.finish) then return end
  local preview=pit.preview
  local box=pit.box
  if preview and not (box and box.pos and box.dir) then return end
  local origin=preview and V(unpack(box.pos)) or V(car:getPosition())
  local distance=(origin-camera):length()
  if distance>114 then return end
  local bodyUp=preview and UP or unit(V(car:getDirectionVectorUp()),UP)
  local bodyY=unit(preview and V(unpack(box.dir)) or V(car:getDirectionVector()))
  local bodyX=unit(bodyY:cross(bodyUp),V(1,0,0))
  bodyUp=bodyX:cross(bodyY)
  local key=tostring(driver.team or driver.id)
  local s=sessions[key]
  if not s or s.series~=cfg.series or s.id~=pit.id or not preview and s.vehicle~=car:getID() or
      (preview and (s.origin-origin):length()>.1) then
    local prev=s and s.series==cfg.series and (s.origin-origin):length()<5.5 and s or nil
    if s then restore(s) releaseRope(s) end
    local function road(pos)
      local hit=castRayStatic(pos+UP*1.2,-UP,4.2)
      if hit and hit>0 and hit<4.2 then return pos+UP*(1.2-hit) end
    end
    local floorPt=road(origin) or origin-UP*(preview and 0 or .355)
    local roadX=road(origin+bodyX*.84)
    local roadY=road(origin+bodyY*1.16)
    local u=roadX and roadY and unit((roadX-floorPt):cross(roadY-floorPt),UP) or UP
    if u.z<.91 then u=UP end
    local y=unit(reject(bodyY,u),NORTH)
    local x=unit(y:cross(u))
    local cue=pit.cue or pit.start
    local carry=prev and not pit.idle and prev.cue==cue
    s={id=pit.id,vehicle=car:getID(),series=cfg.series,heard={},actors=prev and prev.actors or {},x=x,y=y,up=u,floor=floorPt,
      cue=cue,departures=carry and prev.departures or {},returns=prev and pit.idle and prev.returns or {},
      waiting=prev and pit.idle and prev.waiting or nil,created=t,
      docks=prev and prev.docks or {},carts=(carry or pit.idle) and prev and prev.carts or {},
      fueler=pit.idle and prev and prev.fueler or nil,
      rest={x=bodyX,y=bodyY,up=bodyUp},origin=origin}
    sessions[key]=s
  end
  s.frame=frame
  materials()
  local c={s=s,car=car,t=t,now=t,origin=origin,x=s.x,y=s.y,up=s.up,q=quatFromDir(s.y,s.up),floor=s.floor,
    carX=bodyX,carY=bodyY,carUp=bodyUp,
    colour=colours[((tonumber(driver.team) or 1)-1)%#colours+1],pit=pit,order=pit.order or {},profile=profile or {},
    f1=cfg.series=='F1',stock=cfg.series=='NASCAR',count=cfg.crew or 7,preview=preview,idle=pit.idle,seed=tonumber(driver.team) or 1,
    near=distance<(pit.idle and min(24,detailRange) or detailRange),crowded=detailRange<=14,
    audible=distance<52,occupied={}}
  if preview and not pit.idle then
    -- Track small errors in the driver's stopping position while the car
    -- slows. Never let a distant or passing vehicle drag the crew along.
    local delta=V(car:getPosition())-origin
    local along=delta:dot(c.y)
    local side=delta:dot(c.x)
    local here=1-smooth(2.4,12,abs(along))
    local near=1-smooth(.4,2.4,abs(along))
    local offset=(c.x*max(-1.85,min(1.85,side))+c.y*(along*near))*here
    if s.offset then
      local dt=max(0,min(.1,t-s.lastPreview))
      local v=offset-s.offset
      offset=s.offset+v*min(1-math.exp(-dt*12.6),dt*2.15/max(.0001,v:length()))
    end
    s.offset,s.lastPreview=offset,t
    c.origin=origin+offset
  end
  if pit.fuelStart then s.fueler=c.stock and 5 or c.f1 and (c.count==14 and 12 or 15) or min(c.count,4) end
  c.jackTravel=cfg.lift and not preview and pit.tireStart and max(0,min(.17,(origin-s.origin):dot(s.up))) or 0
  locate(c)
  spacing.bounds(c)
  if not s.docks.space and box and box.pos and bayLayout then
    local ref=V(unpack(box.pos))
    local space={[-1]=10,[1]=10}
    for team,b in pairs(bayLayout) do
      if team~=c.seed and b.pos then
        local diff=V(unpack(b.pos))-ref
        local along=diff:dot(c.y)
        if abs(along)>1 and abs(diff:dot(c.x))<2.1 and abs(diff:dot(c.up))<2 then
          local sign=along>0 and 1 or -1
          space[sign]=min(space[sign],abs(along)*.5)
        end
      end
    end
    s.docks.space=space
  end
  c.space=s.docks.space
  -- Plan every role before posing anyone. Both passes see the previous
  -- frame, so two travellers cannot reserve the same space behind the car.
  c.batch=c.crowded and not c.near
  c.path,c.planning={},not c.batch
  stage(c)
  spacing.solve(c,sessions,frame)
  if c.batch then silhouettes(c); return end
  c.occupied,c.planning={},false
  stage(c)
end

function M.beginFrame(dt,headcount,boxes)
  bayLayout=boxes
  frame=frame+1
  clock=clock+(dt or .016)
  camera=core_camera.getPosition()
  if (headcount or 0)>0 and (warmed<#kit or reserved<min(headcount,detailLimit)) then preload(headcount) end
  -- A dense pit lane can otherwise put hundreds of full-resolution
  -- characters on screen. Keep close-ups detailed regardless of field size.
  detailRange=max(13,34*sqrt(32/max(32,headcount or 0)))
  if (headcount or 0)>detailLimit then detailRange=13 end
  -- Select the people closest to the camera, even if they work in two
  -- different stalls. A small hysteresis prevents repeated LOD switches.
  detailedActors=nil
  if (headcount or 0)>detailLimit then
    local options={}
    remaining=headcount<=48 and 20 or 8
    detailedActors={}
    for _,s in pairs(sessions) do
      if (s.origin-camera):length()<detailRange then
        for _,pose in pairs(s.actors) do
          options[#options+1]={pose=pose,distance=(pose.pos-camera):length()-(pose.detailed and .63 or 0)}
        end
      end
    end
    table.sort(options,function(a,b) return a.distance<b.distance end)
    for i=1,min(#options,remaining) do
      detailedActors[options[i].pose]=true
      remaining=remaining-1
    end
  end
  for _,p in pairs(pool) do p.count=0 end
end
local warned={}
function M.draw(car,driver,t,cfg,profile)
  local ok,err=pcall(render,car,driver,t,cfg,profile)
  if not ok then
    local s=sessions[tostring(driver.team or driver.id)]
    if s then restore(s) releaseRope(s) end
    if not warned[err] then
      warned[err]=true
      log('E','gridcrew.crew',tostring(err))
    end
  end
end
function M.wait(car,d,t,cfg,box)
  if not (box and box.pos) or (V(unpack(box.pos))-camera):length()>114 then return end
  local idle={box=box,id='idle'..d.team,preview=true,idle=true,order={},wheels={}}
  M.draw(car,{team=d.team,id=d.id,pit=idle},t,cfg,{})
end
function M.mounted(car,driver,t,status,inspect)
  if not (inspect or driver.fit or (driver.pit and driver.pit.tireStart) or (status and status.mounted)) then return end
  materials()
  local ok,value=pcall(rolling.draw,car,driver,t,status,{mounted=true,heatMap=inspect,distant=detailRange<=14,vehicle=car:getID(),t=t},shape,compounds,frame,camera)
  if ok then return value end
  rolling.remove(car:getID())
  if not warned[value] then
    warned[value]=true
    log('W','gridcrew.rolling',tostring(value))
  end
  return false
end
-- The roof board exists only on the dedicated ETK. Use its JBeam
-- reference frame, including roll on the banking. The lamps share the
-- server epoch, so a joining spectator sees the current double flash.
function M.pace(car,state,t)
  if not car or not car:isReady() or car:getJBeamFilename()~='etkc' then return end
  local p=car:getPosition()
  if (p-camera):squaredLength()>380^2 then return end
  local data=core_vehicle_manager.getVehicleData(car:getID())
  local body=data and data.vdata
  local refs=body and body.refNodes and body.refNodes[0]
  local ref=refs and body.nodes and body.nodes[refs.ref]
  if not ref or not ref.pos then return end
  local f=V(car:getDirectionVector())
  local u=V(car:getDirectionVectorUp())
  local r=f:cross(u):normalized()
  local base=V(ref.pos)
  local roof=p+r*base.x+f*(base.y-.39)+u*(1.337-base.z)
  local q=quatFromDir(f,u)
  local board={colour='ffffff'}
  materials()
  shape(board,'paceRoof',roof,q)
  local c=state.control
  if state.flag~='SC' or not c or (c.mode~='deploy' and c.mode~='collect' and c.mode~='pace') then return end
  local phase=(t-(state.flagAt or 0))%1.04
  local pulse=phase%.52
  if pulse<.13 or pulse>.21 and pulse<.35 then
    shape(board,phase<.52 and 'paceLeft' or 'paceRight',roof,q)
  end
  for _,d in ipairs(state.drivers) do
    if d.wave then shape(board,'pacePass',roof,q) break end
  end
end
function M.endFrame()
  rolling.finish(frame)
  for id,s in pairs(sessions) do
    if s.maskFrame~=frame then restore(s) end
    if s.hoseFrame~=frame then releaseRope(s) end
    if s.frame~=frame then sessions[id]=nil end
  end
  for _,p in pairs(pool) do
    for i=#p,p.count+1,-1 do
      local item=p[i]
      if not item.hidden then
        item.obj:setHidden(true)
        item.hidden=clock
      elseif i>(p.keep or 1) and clock-item.hidden>8 then
        item.obj:delete()
        p[i]=nil
      end
    end
  end
end
function M.clear()
  rolling.clear()
  for _,s in pairs(sessions) do restore(s) releaseRope(s) end
  for _,p in pairs(pool) do for _,item in ipairs(p) do item.obj:delete() end end
  sessions,pool,warned,loaded,warmed,reserved={},{},{},false,0,0
end
return M
