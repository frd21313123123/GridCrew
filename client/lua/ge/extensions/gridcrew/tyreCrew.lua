-- Wheel handling on the apron. Each selection owns one stock position,
-- one outward journey, a hand-off at the hub and one return journey.
-- Keep it separate from rolling.lua, which follows the live axle nodes.
local V,min,max,abs,cos,sin=vec3,math.min,math.max,math.abs,math.cos,math.sin
local atan=math.atan2 or math.atan
local unpack=unpack or table.unpack
local apron=require('/lua/ge/extensions/gridcrew/apron')
local function mix(a,b,x) return a+(b-a)*x end
local function frac(a,b,x) return max(0,min(1,(x-a)/(b-a))) end
local function smooth(a,b,x)
  local v=frac(a,b,x)
  return v*v*(3-2*v)
end
local function flat(p,u) return p-u*p:dot(u) end
local function bind(shape,actor,ground,unit,pace,workerId,compounds,wrench)
local M={}
local neutral='9a9da0'

-- The only tyre workers at the car are the ones assigned to this corner.
-- Helpers may prepare a spare on the apron before taking up their tools.
local function courier(c,i)
  if c.f1 then return workerId(c,i,3) or workerId(c,i,2) end
  if c.stock then return ({3,1,5,2})[i] end
  if c.count==3 and c.s.docks.side==1 then return ({1,3,2,3})[i] end
  -- With a minimum GT crew the fourth delivery is folded into the
  -- second run of the mechanic already on that side.
  return ({c.count>=6 and 6 or 3,1,min(5,c.count),2})[i]
end
local function upright(up,dir,angle)
  local a,b=cos(angle),sin(angle)
  return quatFromDir(dir*a-up*b,up*a+dir*b)
end
local function turn(up,first,last,v)
  local a=atan(first:cross(last):dot(up),first:dot(last))*v
  return first*cos(a)+up:cross(first)*sin(a)
end
local function angleTo(c,h)
  return unit(c.up:cross(h.out),c.y)*(h.out:dot(c.x)<0 and -1 or 1)
end
-- Sample the actual rack position. A fire hose beside the pickup slot
-- need not force a second, unobstructed slot out toward the car.
local function rackReach(station,up,outer,depth)
  if not castRayStatic then return depth end
  for _,z in ipairs({.19,.51,.73,1.31}) do
    local hit=castRayStatic(station+up*z,outer,5.25)
    if hit and hit>1.45 and hit<5.24 then depth=min(depth,hit-.867) end
  end
  return depth
end
-- Keep the home marks fixed in the stall, independent of the arriving
-- car's steering, approach speed, offset and jack stroke.
local function dock(c,i)
  local marks=c.s.docks
  local m=marks[i]
  if m then return m end
  local box=c.pit.box
  local base=box and box.pos and ground(c,V(unpack(box.pos))) or c.center
  local y=box and box.dir and unit(flat(V(unpack(box.dir)),c.up),c.y) or c.y
  local x=y:cross(c.up)
  local side=i%2==1 and -1 or 1
  local endSign=i<3 and 1 or -1
  local out=x*side
  local garage,depth=apron.garage(c,base,x)
  local across=garage and garage~=side
  local row=(c.f1 and (1.36*endSign+.694) or 1.94*endSign)
  local lane=base+y*row
  local dist=c.f1 and 3.03 or 3.26
  if castRayStatic then
    for _,z in ipairs({.19,.51,.73}) do
      local hit=castRayStatic(lane+c.up*z,out,4.6)
      if hit and hit>1.45 and hit<4.59 then dist=min(dist,hit-.867) end
    end
  end
  -- A custom pit wall may leave less than a metre outside the wheels.
  -- Use a single row against it instead of putting the tyre through it.
  local wall=side==1 and c.s.rightWall or c.s.leftWall
  local limit=wall<c.w+1.62 and max(c.w+.415,wall) or 100
  local mark=ground(c,lane+out*min(limit,max(c.w+1.235,dist)),true)
  -- Keep the take-off clear of the gunner. It arrives in the adjacent
  -- receiving slot, not across the path of a still kneeling mechanic.
  local back=ground(c,mark-y*((c.f1 and 1 or endSign)*(c.stock and .362 or 1.051)),true)
  m={p=mark,back=back,dir=-out,side=side,endSign=endSign,base=base,
     across=across,home=mark,returnTo=back,aisle=y*endSign}
  if garage then
    local outer=x*garage
    local span=c.space and c.space[endSign] or 10
    local row=across and min(max(3.21,c.l+1.877),max(2.23,span-.49)) or min(1.64,max(1.12,span-1.6))
    local edge=garage==1 and c.s.rightWall or c.s.leftWall
    local capacity=edge<c.w+1.62 and max(c.w+.415,edge) or 100
    if not across and c.fileSide==garage then row=i>2 and .913 or 1.853 end
    local line=base+m.aisle*row
    local radius=rackReach(line,c.up,outer,depth)
    m.home=ground(c,line+outer*min(capacity,max(c.w+1.232,radius)),true)
    m.returnTo=m.home
    m.rackDir=-outer
    -- On the far side leave a small hand-off space inside the stall.
    -- A second operator can pick up the old set without stepping into
    -- the open traffic lane while the tyre changer finishes at the car.
    if across then m.back=ground(c,base+out*(c.w+1.367)+m.aisle*1.52,true)
    else
      local slot=line-m.aisle*((c.f1 and i>2) and 0 or max(0,row-.88))
      m.back=ground(c,slot+outer*min(capacity,max(c.w+1.232,rackReach(slot,c.up,outer,depth))),true)
      m.returnTo=m.back
    end
  end
  marks[i]=m
  return m
end
function M.waiting(c,id)
  if not c.idle then return end
  for i=1,4 do
    local bay=c.s.docks[i]
    if bay and bay.rackDir and courier(c,i)==id then
      return ground(c,(bay.parked and bay.parked.at or bay.home)-bay.rackDir*.436,true)
    end
  end
end
local function rubber(c,i,part,center,dir,spin,colour,scale,q)
  if c.planning then return end
  shape(c,'wheel',center,q or upright(c.up,dir,spin),colour,scale)
end
local function floorPoint(c,position,radius)
  return ground(c,position,c.near)+c.up*radius
end

-- Submit a rolling tyre with a pair of gloved hands on the tread. In
-- particular, the hands do not rotate with the spokes. The worker changes
-- grip as the tread rolls under the gloves. The radius is vehicle-specific.
local function hold(c,h,center,dir,face,grip,kind)
  local r=h.radius or .34
  local w=h.width or .28
  local axle=dir:cross(c.up)
  local side=face:cross(c.up)
  local weight=math.min(1,math.max(0,grip))
  local data={center=center,dir=dir,radius=r,width=w,grip=weight,mode=kind}
  local function at(k)
    local ax=(side:dot(axle)*k*.92-face:dot(axle)*.68)*w*.424
    local offset=(k*side:dot(dir)*.55-face:dot(dir)*.35)
    return center+axle*ax+dir*(r*sin(offset))+c.up*(r*cos(offset))
  end
  return at(-1),at(1),data
end
local function guide(c,h,id,base,face,center,dir,grip,low,move)
  local left,right,data=hold(c,h,center,dir,face,grip,'roll')
  if not c.f1 and (id==1 or c.stock and id==2) then
    -- The changer keeps the gun in his right glove during the approach.
    -- His free hand presses on the tread, clearing the nut and spokes.
    data.one=true
    right=base+c.up*(.993-low*.34)+face:cross(c.up)*.356+face*.148
    local operator=actor(c,id,base,face,low,move,left,right,center,'gun',data)
    if operator then wrench(c,operator,right,unit(operator.face*.54-c.up*.81),1) end
    return operator
  end
  return actor(c,id,base,face,low,move,left,right,center,'tyre',data)
end
local function heads(c,i)
  local endSign=i<3 and 1 or -1
  local way=c.f1 and 1 or endSign
  local out=c.x*(i%2==1 and -1 or 1)
  local y=c.y*way
  return out,y
end
local function prepare(c,i,h,w)
  local bay=dock(c,i)
  local job=c.s.carts[i]
  local r=h.radius or .34
  local out,y=heads(c,i)
  local cue=c.pit.cue or c.pit.start
  local fitter=workerId(c,i,3)
  local carrier=workerId(c,i,2)
  local courierId=courier(c,i)
  local tail=c.count==3 and courierId==3 and i>2
  local delay=.056+((courierId*13+c.seed*7)%7)*.021
  local begin,finish=cue+delay,cue+1.41+delay
  if not c.f1 and not c.stock and c.count==3 then
    begin=cue+delay*.4
    finish=begin+1.01
    if tail then begin,finish=finish+.68,finish+1.92 end
  end
  if bay.across then
    begin,finish=cue+.023,cue+2.886
  end
  if not job then
    local fixed=bay.p+bay.dir*max(0,min(.34,(bay.p-c.center):dot(out)-c.w-.453),
      (bay.p-c.center):dot(out)-c.w-.857)
    local prior=bay.parked
    job={home=prior and prior.at or bay.home,back=bay.back,way=bay.dir,stand=ground(c,fixed,true),supply=courierId,
         initial=prior and prior.spin or 0,heading=prior and prior.dir or bay.rackDir or bay.dir,
         bay=bay,returnTo=bay.returnTo,
         start=begin,finish=finish,scale=h.scale,r=r,colour=compounds[c.order.compound] or compounds.Medium,
         old=compounds[c.pit.before and c.pit.before[i]] or neutral}
    c.s.carts[i]=job
    if bay.across then
      local arc=max((job.home-c.center):dot(bay.aisle),c.l+1.855)
      local entry=job.home+bay.aisle*(arc-(job.home-c.center):dot(bay.aisle))
      local elbow=job.stand+bay.aisle*(arc-(job.stand-c.center):dot(bay.aisle))
      job.cross=apron.route({job.home,entry,elbow,job.stand},c.up)
    end
    job.turn=job.initial+(job.cross and job.cross.length or (job.stand-job.home):length())/r
  end
  local t=c.preview and -1 or (c.now-w.start)/(w.finish-w.start)
  -- A local wheel centre on the ground is meaningful even when the
  -- physical wheel is off the ground during the jack stroke.
  local aligned=ground(c,h.center+out*.436+y*(max(.69,2*r+.035)))
  if not c.preview and not job.spot then
    job.spot=aligned
    if c.stock and not bay.across then
      -- A short stop near a wall can put the usual receiving slot on the
      -- far side of the jack handle. Return alongside the sill instead.
      local lateral=(bay.home-c.center):dot(out)
      -- On the front axle roll out between the gunner and the jack. A
      -- diagonal towards the front rack would cut across the gunner's
      -- knees before the wheel clears the handle.
      local lane=i<=2 and max(.76,min(.96,(h.center-c.center):dot(y)*.61))
        or .851+max(0,min(.679,(lateral-2.475)*.887))
      -- A short stop shifts the pickup point, not the four storage
      -- slots. Keep each inner tyre on its own side of the stall centre
      -- and leave room for the outer tyre arriving around the bumper.
      local finalLane
      if bay.rackDir then
        local offset=(c.center-bay.base):dot(y)
        local space=c.space and c.space[bay.endSign] or 10
        local outer=min(max(3.21,c.l+1.877),max(2.23,space-.49))
        -- Use the server stop for the rack only. Keep the pickup, hands
        -- and jack relative to the actual wheels on this client.
        local target=offset+lane
        local xy=c.pit.stopXY
        if xy then
          local origin=c.s.origin
          local delta=V(xy[1]-origin.x,xy[2]-origin.y,0)
          target=target+max(-.65,min(.65,delta:dot(y)))
        end
        finalLane=max(max(.425,r+.055),min(outer-max(.91,r*2+.16),target))-offset
        if i>2 and finalLane>.37 or abs(finalLane-lane)<.067 then lane=finalLane end
      end
      -- A post or fire extinguisher at the pickup point should not
      -- shorten the return trip to an otherwise clear part of the wall.
      if bay.rackDir and castRayStatic then
        local station=c.center+y*lane
        local reach=(bay.base-station):dot(out)+c.s.docks.depth
        lateral=max(lateral,rackReach(station,c.up,out,reach))
      end
      if c.narrow==bay.side then lateral=min(lateral,bay.side==-1 and -c.left or c.right) end
      job.back=ground(c,c.center+out*lateral+y*lane,true)
      job.returnTo=job.back
      -- When the changer is far from his mark, a diagonal return
      -- would cut through the gunner or the jack. Brake in the free lane
      -- short of the rack. A free mechanic finishes the push past them.
      if finalLane and abs(finalLane-lane)>.001 then
        job.transfer=true
        job.back=ground(c,c.center+out*max(c.w+.94,lateral-.94)+y*lane,true)
        job.returnTo=ground(c,c.center+out*lateral+y*finalLane,true)
      end
    elseif bay.across then
      local behind=i==4 and not c.stock and not c.f1
      job.back=ground(c,c.center+out*(c.w+(c.stock and 1.94 or behind and 1.724 or 1.32))
        +bay.aisle*(c.stock and 1.079 or behind and 1.867 or 1.492),true)
    end
    -- Before kneeling, correct for a car stopped short or over the line.
    -- Hold the spare on the apron until the driver actually stops.
    local slide=flat(aligned-job.stand,c.up)
    if not tail and not (c.count==3 and courierId==3) then
      job.adjust=slide*max(0,1-.392/max(.001,slide:length()))
      if job.adjust:length()<=.025 then job.adjust=nil end
    end
    job.ready=c.pit.ready or c.pit.start
    job.stage=job.stand+(job.adjust or slide*0)
  end
  local spare=job.spot or aligned
  local handed=carrier or workerId(c,i,1)
  local last=true
  for _,other in ipairs(c.pit.wheels) do
    if other.start>=w.finish and (workerId(c,other.index,2) or workerId(c,other.index,1))==handed then last=false end
  end
  return {i=i,h=h,w=w,job=job,up=c.up,r=r,out=out,y=y,front=angleTo(c,h),
    fitter=fitter,carrier=carrier,handed=handed,spare=spare,hub=h.center,t=t,last=last,
    gun=workerId(c,i,1),span=w.finish-w.start}
end
-- Roll straight out of the bay, then turn the tyre on its contact patch.
-- Release only after it comes to rest. A stationary spare never tracks
-- the driver's approach or moves along with the camera.
local function deliver(c,a)
  local j=a.job
  local duration=j.finish-j.start
  local time=(c.now-j.start)/duration
  local v=pace(frac(.157,.885,time))
  local along=j.stand-j.home
  local dir=unit(flat(along,c.up),j.way)
  local delta=along:length()
  local heading=turn(c.up,j.heading,dir,smooth(.005,.157,time))
  heading=turn(c.up,heading,c.y,smooth(.792,1,time))
  local pos=floorPoint(c,j.home+along*v,a.r)
  local spin=j.initial+v*delta/a.r
  if j.cross then
    local point,direction,s=apron.sample(j.cross,v)
    pos=floorPoint(c,point,a.r)
    -- Walk around the end of the car. As the wheel turns onto the
    -- service mark the operator changes from pushing to guiding it.
    local endDir=a.i<3 and -c.y or c.y
    heading=turn(c.up,j.heading,direction,smooth(.012,.153,time))
    heading=turn(c.up,heading,endDir,smooth(.812,.99,time))
    dir=turn(c.up,j.bay.rackDir,-j.bay.aisle,smooth(.475,.72,v))
    dir=turn(c.up,dir,j.way,smooth(.736,.998,v))
    spin=j.initial+s/a.r
  end
  local release=smooth(.975,1.08,time)
  if j.adjust and j.adjust:length()>.025 and time>=1 then
    local length=j.adjust:length()
    local duration=c.f1 and .338 or min(.81,.256+length*.294)
    local step=(c.now-j.ready)/duration
    local u=pace(frac(.12,.90,step))
    local track=unit(j.adjust,c.y)
    local steering=smooth(0,.255,step)*(1-smooth(.788,.999,step))
    pos=floorPoint(c,j.stand+j.adjust*u,a.r)
    local face=j.cross and a.i<3 and -c.y or c.y
    local sign=face:dot(track)<0 and -1 or 1
    heading=turn(c.up,face,track*sign,steering)
    spin=spin+sign*u*length/a.r
    release=smooth(.91,1.08,step)
  elseif time>=1 and (c.count>3 or j.supply~=3) then
    release=c.preview and 0 or smooth(j.ready,j.ready+.15,c.now)
  end
  if release<1 and not c.occupied[j.supply] then
    local step=j.cross and smooth(.60,.81,v)*(1-smooth(.91,1,v)) or 0
    local base=ground(c,pos-dir*(.436-.074*step))
    local contact=smooth(.008,.142,time)*(1-release)
    local low=.12+(.308+.146*step)*contact
    guide(c,a.h,j.supply,base,dir,pos,heading,contact,low,sin(math.pi*v))
  end
  return pos,heading,spin
end
-- If the driver cancels, assign a nearby free pair of hands to each
-- remaining wheel. A changer may have delivered the spare on the other
-- axle. Never book him twice or take a jack out of the jackman's hands.
local function available(c,id)
  if c.f1 and (id==13 or id==14) or c.stock and id==4 then return false end
  if c.idle then return true end
  local p=c.pit
  if id==c.count and (not c.stock or p.finish-c.now<4.03) then return false end
  if c.stock and id==5 and not p.side and c.now<mix(p.tireStart,p.tireEnd,.659) then return false end
  if p.repairStart and id<=2 then return false end
  if p.fuelEnd and c.now<p.fuelEnd+.1 and (id==c.s.fueler or id==5 and not c.stock) then return false end
  if c.now>=p.tireEnd then return true end
  if c.f1 then return id>14 end
  if c.stock then return id>=5 end
  return id>=4
end
local function collect(c)
  local taken,open={},{}
  for i=1,4 do
    local j=c.s.carts[i]
    -- In GT the single gun travels around the rear before the collector
    -- can cross in the opposite direction. Keep the take-off in its
    -- receiving slot until the gunner has reached the next corner.
    local clear=true
    -- In a single-file Cup stall the collector reaches the same rear
    -- passage as the gunner. Keep the removed tyre at rest until he leaves.
    if j and j.relay and c.stock and c.narrow==-1 and not c.idle and i>2
        and c.now<c.pit.tireEnd then clear=false end
    if j and j.relay and i>2 and not (c.f1 or c.stock or c.idle) then
      -- Along a narrow wall, keep the collector out of the corridor
      -- from the rear wheel to the front until the single gun has gone by.
      if c.left> -3.27 and j.bay.across and c.now<c.pit.tireEnd-.39 then clear=false end
      for _,w in ipairs(c.pit.wheels) do
        if w.index==7-i and c.now>=w.start and c.now<w.start+min(1.48,(w.finish-w.start)*.31) then
          clear=false
        end
      end
    end
    if j and clear and not j.stowed and (c.idle or j.relay) then
      if j.collector then taken[j.collector]=true
      else open[#open+1]=j end
    end
  end
  while #open>0 do
    local best,index,worker=math.huge
    for k,j in ipairs(open) do
      local p=j.last or j.stand
      for id=1,c.count do
        local pose=c.s.actors[id]
        if pose and available(c,id) and not taken[id] then
          local cost=flat(pose.pos-p,c.up):length()
          if id==(j.returnId or j.supply) then cost=cost-.34 end
          if id==c.s.fueler or id==c.count and c.count>5 then cost=cost+.62 end
          if cost<best then best,index,worker=cost,k,id end
        end
      end
    end
    if not worker then break end
    table.remove(open,index).collector=worker
    taken[worker]=true
  end
end
local function recall(c,j,i)
  local id=j.collector
  local path=j.recall
  if not path then
    local start=j.last or floorPoint(c,j.stand,j.r)
    local goal=j.used and j.returnTo or j.home
    local drift=flat(goal-start,c.up)
    local length=drift:length()
    path={created=c.now,first=start,goal=goal,dir=unit(drift,-j.way),
      duration=.476+length*.435,distance=length}
    if j.bay.across and length>.05 then
      local bay=j.bay
      local outer=-j.way
      local at=ground(c,start)
      -- Walk up to the end of the sill and turn across the bumper.
      -- Use the fixed gate for every frame, also after pit release.
      local aisle=max((goal-c.center):dot(bay.aisle),c.l+1.881)
      local gate=at+bay.aisle*max(0,aisle-(at-c.center):dot(bay.aisle))
      local corner=goal+bay.aisle*(aisle-(goal-c.center):dot(bay.aisle))
      local track=apron.route({at,gate,corner,goal},c.up)
      if track.length>.05 then
        path.walk=track
        path.distance=track.length
        path.duration=.52+track.length*.356
        path.dir=track[#track].dir
        path.side=outer
      end
    end
    j.recall=path
  end
  local pose=id and c.s.actors[id]
  local offset=path.side and path.side*.401 or c.y*(i<3 and .417 or -.417)-j.way*.138
  if not path.at and not c.occupied[id] and (c.planning or c.batch) and pose then
    -- On an emergency abort the normal carrier may have moved on to
    -- another corner. The spare stays put until he gets back to it.
    local near=flat(pose.pos-path.first-offset,c.up):length()
    local wait=c.now-path.created
    if near<.217 and pose.crouch>.18 and wait>.108 or near<.42 and wait>.59 then path.at=c.now end
  end
  if path.at and path.foot and pose and (c.planning or c.batch) then
    -- If another worker crosses this aisle, brake the tyre with the
    -- handler. A prop must never continue alone while he yields.
    local behind=flat(pose.pos-path.foot,c.up):length()
    local dt=min(.12,max(0,c.now-pose.time))
    path.at=path.at+dt*smooth(.107,.358,behind)
  end
  local t=path.at and (c.now-path.at)/path.duration or 0
  if t>=1 or path.distance<.05 then return false end
  local v=pace(frac(path.walk and .107 or .21,.92,t))
  local center=floorPoint(c,mix(path.first,path.goal,v),j.r)
  local target=path.dir
  if path.walk then
    local point,tangent=apron.sample(path.walk,v)
    center=floorPoint(c,point,j.r)
    target=tangent
  end
  center=mix(path.first,center,smooth(0,.19,t))
  local dir=turn(c.up,j.lastDir or c.y,target,smooth(0,path.walk and .141 or .255,t))
  if id and not c.occupied[id] then
    local base=ground(c,center+offset)
    path.foot=base
    local face=unit(flat(center-base,c.up),j.way)
    local contact=smooth(0,.192,c.now-path.created)*(1-smooth(.95,1,t))
    if pose and not path.at then
      -- Approach the pickup in the outer lane. The original changer may
      -- still be coming the other way along the edge of the bumper.
      local old=pose.pos-c.center
      contact=contact*(1-smooth(.27,.677,flat(pose.pos-base,c.up):length()))
      if path.side and old:dot(path.side)<c.w+.37 then
        local aisle=j.bay.aisle
        local sign=old:dot(aisle)
        local across=old:dot(path.side)
        local stretch=c.l+1.808
        if across<-.81 and sign<stretch-.075 then
          -- The Cup side jack occupies the inner lane. Get outside its
          -- handle before heading to the rear, even if a fuel order ends
          -- early and the operator starts from the front of the stall.
          local limit=path.side:dot(c.x)>0 and -c.left or c.right
          -- Once behind the jack, turn in towards the bumper. Continuing
          -- to run next to the wall would meet the returning fueler.
          local wide=c.stock and sign<.83 and c.pit.tireEnd and c.now<c.pit.tireEnd
          local outside=min(limit-.066,c.w+(wide and 2.242 or .535))
          local pass=c.stock and sign<.29 and across>.29-outside and sign or stretch
          base=ground(c,c.center-path.side*outside+aisle*pass)
        else
          base=ground(c,c.center+path.side*(c.w+.533)+aisle*stretch)
        end
        face=unit(flat(base-pose.pos,c.up),face)
        contact=0
      end
    end
    guide(c,{radius=j.r,width=j.scale.x*.28},id,base,face,center,dir,contact,.436,sin(math.pi*v))
  end
  local spin=(j.lastSpin or 0)+v*path.distance/j.r
  rubber(c,i,'recall',center,dir,spin,j.used and j.old or j.colour,j.scale)
  j.dockDir,j.dockSpin=path.dir,(j.lastSpin or 0)+path.distance/j.r
  return true
end
-- A fresh wheel stays upright on the ground until it enters the fitter's
-- hands. Roll the last short distance to a car stopped off-centre, lift at
-- the sidewall and only then slide it along the actual steered hub axis.
local function install(c,a)
  local j,t,h,r=a.job,a.t,a.h,a.r
  if t<.0 then return deliver(c,a) end
  local fit=not not a.fitter
  local incoming=fit and .298 or a.carrier and .396 or .525
  local guideEnd=fit and .496 or a.carrier and .505 or .568
  local roll=pace(frac(incoming,guideEnd,t))
  local point=j.stage or j.stand
  local d=flat(a.spare-point,c.up)
  local dist=d:length()
  local startDir=j.cross and a.i<3 and -c.y or c.y
  local angle=unit(d,startDir)
  if angle:dot(startDir)<0 then angle=-angle end
  local side=d:dot(angle)
  local steer=turn(c.up,startDir,angle,smooth(incoming-.055,incoming+.042,t)*(1-smooth(guideEnd-.038,guideEnd+.031,t)))
  local center=floorPoint(c,mix(point,a.spare,roll),r)
  local offset=j.adjust and (j.adjust:dot(startDir)<0 and -1 or 1)*j.adjust:length() or 0
  local spin=j.turn+(offset+roll*side)/r
  local up=c.up
  local lift=smooth(guideEnd-.013,a.carrier and .592 or .611,t)
  local press=smooth(a.carrier and .571 or .598,.648,t)
  local above=a.hub+h.out*(.402*(1-press))+up*(.069*(1-press))
  center=mix(center,above,lift)
  -- A hand on each side rotates the valve to the upright mounting mark
  -- along the shortest arc. Do not rewind entire turns during the lift.
  spin=spin-smooth(guideEnd-.014,.648,t)*atan(sin(spin),cos(spin))
  return center,turn(up,steer,a.front,lift),spin,t>.57 and lift or 0
end
-- First slide clear of the hub and brake disc, lower the wheel to its
-- tread, pivot it and roll along the ground. The one-person rear station
-- in Cup sets it down while the gunner seats and tightens the new wheel.
local function frontRoute(c,a,p)
  local j=a.job
  local elbow=c.center+a.out*(c.w+1.96)
  local start=elbow+c.y*max(.716,(p-c.center):dot(c.y))
  -- The Cup side jack runs inside the wide tyre route. The stationary
  -- nose trolley in F1 needs another metre for the handle and operator.
  local lane=c.l+(c.f1 and 2.935 or 2.296)
  local cross=elbow+c.y*lane
  local endPt=j.returnTo+c.y*max(0,lane-(j.returnTo-c.center):dot(c.y))
  j.direct=apron.route({ground(c,p),start,cross,endPt,j.returnTo},c.up)
end
local function remove(c,a)
  local t,h=a.t,a.h
  local hub=a.hub
  local pull=smooth(.355,.423,t)
  local swing=smooth(.392,a.carrier and .493 or .457,t)
  local raised=hub+(h.out*.419+c.up*.077)*pull
  local set=floorPoint(c,hub+a.out*.516-a.y*max(.695,2*a.r+.041),a.r)
  local first=mix(raised,set,swing)
  local start=a.carrier and .524 or .798
  local finish=a.carrier and (a.last and .954 or .798) or (a.last and .983 or .899)
  if not c.f1 and not c.stock and a.i==4 and not a.last and a.span<4.2 then start,finish=.5,.693 end
  if a.job.bay.across and a.i<=2 and (c.stock and a.span>=4.8 or c.f1 and a.span>=3) then
    if not a.job.direct then frontRoute(c,a,set) end
    local route=a.job.direct
    finish=1+(c.f1 and 1.72 or .183)/a.span
    a.job.from,a.job.untilTime=a.w.start+start*a.span,a.w.start+finish*a.span
    local v=pace(frac(start,finish,t))
    local at,direction,s=apron.sample(route,v)
    if v>0 then first=floorPoint(c,at,a.r) end
    local heading=turn(c.up,a.front,direction,smooth(start-.045,start+.052,t))
    return first,heading,s/a.r,v,start,finish
  end
  local turnIn=smooth(start-.045,start+.052,t)
  local roll=pace(frac(start,finish,t))
  local path=flat(a.job.back-set,c.up)
  local heading=unit(path,a.out)
  local dir=turn(c.up,a.front,heading,turnIn)
  local p=first
  if roll>0 then p=floorPoint(c,set+path*roll,a.r) end
  return p,dir,roll*path:length()/a.r,roll,start,finish
end
local function escort(c,a)
  local pos=ground(c,a.used)
  -- Keep pushing outwards until both feet have passed the side jack.
  -- An early pivot steers the operator's near foot into the handle.
  local face=turn(c.up,a.out,c.y,smooth(c.stock and .119 or .048,c.stock and .244 or .205,a.roll))
  face=turn(c.up,face,-a.out,smooth(.297,.534,a.roll))
  return pos-face*.425,face
end
local function park(j,at,dir,spin)
  j.bay.parked={at=at,dir=dir,spin=spin,paint=j.used and j.old or j.colour,r=j.r,scale=j.scale}
  j.stowed=true
end
-- Once the nose is clear the marshal can release the car. Let the F1
-- attendant finish the last steps to the stack at the same rolling pace.
local function finishWalk(c,i,j)
  local v=pace(frac(j.from,j.untilTime,c.now))
  local at,dir,dist=apron.sample(j.direct,v)
  local center=floorPoint(c,at,j.r)
  local spin=dist/j.r
  local grip=1-smooth(j.untilTime,j.untilTime+.174,c.now)
  if grip>0 then
    local face=j.way
    local step=smooth(.68,.862,v)
    guide(c,{radius=j.r,width=j.scale.x*.28},j.collector,at-face*(.425-.05*step),face,
      center,dir,grip,.435+.046*step,sin(v*math.pi))
  else park(j,j.returnTo,dir,spin) end
  rubber(c,i,'used',center,dir,spin,j.old,j.scale)
end
-- Return values for the gunner and the tyre changers. Only the provider
-- of the active grip receives a target, never all crew on the same wheel.
function M.run(c)
  c.change={}
  local order={}
  if not c.idle then for _,w in ipairs(c.pit.wheels or {}) do order[w.index]=w end end
  if c.planning or c.batch then collect(c) end
  for i,h in ipairs(c.wheels) do
    local bay=dock(c,i)
    local j,w=c.s.carts[i],order[i]
    if c.idle and j and j.walking and not j.stowed then
      finishWalk(c,i,j)
    elseif w and not (j and j.relay) then
      local a=prepare(c,i,h,w)
      c.change[i]=a
      j=a.job
      if a.t<.648 then
        local p,f,spin,lock=install(c,a)
        a.fresh,a.freshDir=p,f
        -- Until seating begins, cancelling restores the original wheel
        -- at the hub. Collect the still loose spare, not a second copy.
        if not c.planning and a.t<=.57 then j.last,j.lastDir,j.lastSpin=p,f,spin end
        local seat=lock and lock>0 and h.q and a.t>.645 and h.q
        rubber(c,i,'fresh',p,f,spin,j.colour,j.scale,seat)
      end
      if a.t>.355 then
        local p,f,spin,v,start,finish=remove(c,a)
        a.used,a.usedDir,a.roll,a.leave,a.stow=p,f,v,start,finish
        if j.direct and a.t>=1 and a.t<finish+.044 then
          local foot,look=escort(c,a)
          guide(c,a.h,a.carrier,foot,look,p,f,1-smooth(finish,finish+.044,a.t),.435,sin(v*math.pi))
        end
        if not c.planning and a.t>.57 then
          j.last,j.lastDir,j.lastSpin,j.used,j.returnId,j.stowed=p,f,spin,true,a.handed,v>=1
          if j.direct and a.t>=1 then j.walking,j.collector=true,a.carrier end
          if j.stowed then
            if j.direct then
              if not j.parked then park(j,j.returnTo,f,spin) j.parked=true end
            elseif bay.across or j.transfer then
              j.stowed=false
              if a.t>=1 then j.relay=true end
            elseif not bay.parked or bay.parked.at~=j.back then
              park(j,j.back,f,spin)
            end
          end
        end
        rubber(c,i,'used',p,f,spin,j.old,j.scale,a.t<.357 and h.q)
      end
    elseif not (j and not j.stowed and recall(c,j,i)) then
      if j and not j.stowed then
        park(j,j.used and j.returnTo or j.home,j.dockDir or j.lastDir,j.dockSpin or j.lastSpin)
      end
      local parked=bay.parked
      -- The mark already contains a ground hit. Resampling it when the
      -- camera crosses an LOD boundary made a stationary tyre jump.
      local p=(parked and parked.at or bay.home)+c.up*(parked and parked.r or h.radius or .34)
      rubber(c,i,'stored',p,parked and parked.dir or bay.rackDir or bay.dir,parked and parked.spin or 0,
             parked and parked.paint or neutral,parked and parked.scale or h.scale)
    end
  end
end
function M.gunner(c,a,pos,face,low,run,left,right)
  local t=a.t
  local center,dir,weight
  if not a.fitter then
    -- The front changer and GT operator can pass the outgoing tyre
    -- directly to a helper. The rear Cup gunner handles both in turn.
    if not a.carrier and t<.484 then
      center,dir=a.used or a.hub,a.usedDir or a.front
      weight=smooth(.307,.353,t)*(1-smooth(.46,.484,t))
    elseif t<.70 then
      center,dir=a.fresh or a.hub,a.freshDir or a.front
      weight=smooth(a.carrier and .327 or .484,a.carrier and .382 or .525,t)*(1-smooth(.647,.673,t))
    end
  end
  if not a.carrier and t>=.754 then
    local v=smooth(.754,.798,t)*(1-smooth(a.stow,a.stow+.061,t))
    local f=unit(flat(a.job.back-a.used,c.up),a.out)
    local toward=unit(mix(-a.out,f,smooth(.764,.874,t)),f)
    local side=a.y
    local heel=ground(c,a.used+side*.421-f*.144)
    local look=unit(f*.711-side*.694,f)
    pos=mix(pos,heel,v)
    face=unit(mix(toward,look,v),look)
    low=mix(low,.438,v)
    center,dir=a.used,a.usedDir
    weight=v*(1-smooth(a.stow-.009,a.stow+.041,t))
    left=select(1,hold(c,a.h,center,dir,face,weight,'roll'))
    right=pos+face*.216+c.up*(1.015-low*.537)+face:cross(c.up)*.251
    local data={mode='roll',center=center,dir=dir,radius=a.r,width=a.h.width or .28,grip=weight,one=true}
    return actor(c,a.gun,pos,face,low,run,left,right,center,'gun',data)
  end
  local info
  if weight and weight>.001 then
    local reach=ground(c,center)+a.out*.481
    local delta=reach-pos
    local step=delta*min(.89,.481/max(.001,delta:length()))
    pos=pos+step*weight
    face=unit(mix(face,unit(flat(center-pos,c.up),face),weight*.94),face)
    local takeL,unused
    takeL,unused,info=hold(c,a.h,center,dir,face,weight,'change')
    info.one=true
    local safe=pos+face*.204+c.up*(1.021-low*.508)+face:cross(c.up)*.398
    left,right=mix(left,takeL,weight),mix(right,safe,weight)
  end
  return actor(c,a.gun,pos,face,low,run,left,right,center or a.hub,'gun',info)
end
function M.helper(c,a,id,role,pos,face,low,run)
  if c.occupied[id] then return end
  local t,h=a.t,a.h
  local taking=role==2 and (a.fitter or not c.f1)
  local center,dir= a.hub,a.front
  local amount
  if taking or (not a.fitter and t<.49) then
    center,dir=a.used or a.hub,a.usedDir or a.front
    local v=a.roll or 0
    local first=smooth(.183,.335,t)
    local last=smooth((a.stow or .954)-.001,(a.stow or .954)+.031,t)
    amount=first*(1-last)
    local shift=smooth(.32,.468,t)
    local heel=ground(c,center)+a.out*.486-a.y*(.33*(1-shift))
    if a.used and a.carrier then
      -- Walk beside the tyre so the retreat does not require the carrier
      -- to pass through the newly fitted wheel or the returning jack.
      local to=unit(flat(a.job.back-center,c.up),a.out)
      local station=ground(c,center)-a.y*.421-to*.146
      if c.stock then
        -- Follow the rear of the tread. The side jack occupies the
        -- inside lane next to the front changer during this transfer.
        station=ground(c,center)-a.out*.424-a.y*.104
      end
      if a.job.direct then station=escort(c,a) end
      local moving=smooth(.418,.54,t)
      heel=mix(heel,station,moving)
      low=mix(low,.418,moving*(1-last))
    end
    pos=mix(pos,heel,amount)
  else
    amount=smooth(.064,.23,t)*(1-smooth(.628,.726,t))
    center,dir=a.fresh or a.hub,a.freshDir or a.front
    local heel=ground(c,center)+a.out*.487+a.y*(.401*smooth(.488,.642,t))
    pos=mix(pos,heel,amount)
  end
  face=unit(mix(face,unit(flat(center-pos,c.up),face),amount),face)
  local pushing=a.job.direct and taking and a.used and t>=a.leave
  local left,right,data=hold(c,h,center,dir,face,amount,pushing and 'roll' or 'change')
  return actor(c,id,pos,face,low,run,left,right,center,'tyre',data)
end
return M
end
return bind
