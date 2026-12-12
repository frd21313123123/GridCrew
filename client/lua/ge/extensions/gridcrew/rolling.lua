-- Mounted GridCrew wheels. Keep the vehicle's pressure structure, suspension,
-- mass, brake discs and damage. Only the rim and sidewall visuals are swapped.
-- Two axle nodes give steering/camber and an actual rim node gives the spin,
-- including on a burnout, lock-up, jump, reverse or a network correction.
local M={}
local V,abs,sqrt=vec3,math.abs,math.sqrt
local slots={FL=1,FR=2,RL=3,RR=4,LF=1,RF=2,LR=3}
local fleet={}
local function normal(v)
  local n=v:dot(v)
  if n>1e-10 and n<1e6 then return v*(1/sqrt(n)) end
end
local function projection(v,x)
  return normal(v-x*x:dot(v))
end
local function native(h,car)
  if not h.alpha then return end
  if car then
    for name,value in pairs(h.alpha) do
      if car:getMeshAlpha(name)==0 then car:setMeshAlpha(value,name,false) end
    end
  end
  h.alpha=nil
end
local function remove(id)
  local group=fleet[id]
  if not group then return end
  local car=getObjectByID(id)
  if car and group.wheels then
    for _,h in ipairs(group.wheels) do native(h,car) end
  end
  fleet[id]=nil
end
local function hide(h,car)
  if not h.alpha then
    local old={}
    for name in pairs(h.meshes) do
      local a=car:getMeshAlpha(name)
      if not a or a<.01 then return false end
      old[name]=a
    end
    h.alpha=old
    for name in pairs(old) do car:setMeshAlpha(0,name,false) end
  end
  return true
end
local function kind(fb)
  local name=tostring(fb.originalMesh or fb.mesh or ''):lower()
  local part=tostring(fb.partPath or ''):lower()
  if part:find('spare') or name:find('spare') or name:find('steering') or name:find('strap') or
    name:find('wheel_house') or name:find('wheel_arch') or name:find('brake') then return end
  if name:match('^tire_') or name:match('_tire_') or name:match('tyre_') or
    part:match('/tire_[fr]_') or part:match('/tyre_[fr]_') then return 'tyre' end
  if name:match('^wheel_') or name:match('_wheel_') or name:match('^rim_') or name:match('_rim_') or
    part:match('/wheel_[fr]_') then return 'rim' end
  if name:find('hubcap') or name:find('lugnut') then return 'trim' end
end

local function bind(v)
  local definitions,nodes=v.wheels,v.nodes
  if not (definitions and nodes and v.flexbodies) then return end
  local wheels,named,links={},{},{}
  for i=0,3 do
    local w=definitions[i]
    if not (w and w.nodes and w.nodes[1] and w.treadNodes and w.node1 and w.node2 and
            nodes[w.node1] and nodes[w.node2] and nodes[w.nodes[1]]) then return end
    local p1,p2=V(nodes[w.node1].pos),V(nodes[w.node2].pos)
    local ax=p2-p1
    local length=ax:length()
    local radius,width=tonumber(w.radius),tonumber(w.tireWidth or w.hubWidth)
    if abs(ax.x)<.01 or not radius or radius<.15 or radius>.85 or not width or width<.1 or width>.65 then return end
    local offset=tonumber(w.wheelOffset) or 0
    if w.hubWidth then
      if w.offsetFromNode==1 then offset=offset+(w.hubWidth-length)*.5
      elseif w.offsetFromNode==2 then offset=offset+(length-w.hubWidth)*.5 end
    end
    local mid=(p1+p2)*.5+ax*(offset/length)
    local h={a=w.node1,b=w.node2,ray=w.nodes[1],offset=offset,length=length,sign=ax.x<0 and 1 or -1,
      x=mid.x,y=mid.y,radius=radius,width=width,meshes={},scale=V(width/.28,radius/.34,radius/.34)}
    -- Some stock wheels have a wider bead than tread (e.g. ETK race).
    -- Account for that lip and the slight bulge of the stock flexbody.
    h.stockFace=math.max(.154*h.scale.x,(tonumber(w.hubWidth) or width)*.5+.012)
    -- Runtime mesh names (including BeamNG's D, DD,... suffixes) are unique.
    -- Match by the pressure wheel's actual hub and tread bindings, never by
    -- an assumed order of the four flexbodies or a left/right name suffix.
    for _,n in pairs(w.nodes) do links[n]=h end
    for _,n in pairs(w.treadNodes) do links[n]=h end
    local number=slots[tostring(w.name):upper()]
    if number then named[number]=h end
    wheels[#wheels+1]=h
  end
  if named[1] and named[2] and named[3] and named[4] then wheels=named
  else
    table.sort(wheels,function(a,b) return a.y<b.y end)
    if wheels[3].y-wheels[2].y<.3 then return end
    for i=1,3,2 do
      if abs(wheels[i].x-wheels[i+1].x)<.3 then return end
      if wheels[i].x<wheels[i+1].x then wheels[i],wheels[i+1]=wheels[i+1],wheels[i] end
    end
  end
  local used={}
  for _,fb in pairs(v.flexbodies) do
    local tag=kind(fb)
    if tag and type(fb.mesh)=='string' then
      local h
      for _,n in pairs(fb._group_nodes or {}) do
        if links[n] then
          if h and links[n]~=h then return end
          h=links[n]
        end
      end
      if h then
        if used[fb.mesh] and used[fb.mesh]~=h then return end
        h[tag],h.meshes[fb.mesh],used[fb.mesh]=true,true,h
      end
    end
  end
  for _,h in ipairs(wheels) do if not h.tyre or not h.rim then return end end
  return wheels
end

function M.prepare(car,frame)
  if not core_vehicle_manager or car:getWheelCount()~=4 then return end
  local id=car:getID()
  local data=core_vehicle_manager.getVehicleData(id)
  local v=data and data.vdata
  if not v then return end
  local s=fleet[id]
  if not s or s.data~=v then
    if s then remove(id) end
    s={wheels=bind(v),data=v}
    fleet[id]=s
  end
  s.frame=frame
  return s.wheels
end
function M.axle(car,h)
  local a,b=V(car:getNodePosition(h.a)),V(car:getNodePosition(h.b))
  local v=b-a
  local ratio=v:length()/h.length
  if not (ratio>.67 and ratio<1.38) then return end
  local axis=normal(v)
  if axis then return (a+b)*.5+axis*h.offset,axis*h.sign end
end
local function transform(car,h,origin,fit)
  local mid,x=M.axle(car,h)
  if not mid then return end
  local ray=projection(V(car:getNodePosition(h.ray))-mid,x)
  if not ray then return end
  local across=x:cross(ray)
  if not h.cos or (fit and h.fit~=fit) then
    local up=projection(V(car:getDirectionVectorUp()),x)
    if not up then return end
    h.cos,h.sin,h.fit=ray:dot(up),across:dot(up),fit
  end
  local z=ray*h.cos+across*h.sin
  return origin+mid,quatFromDir(z:cross(x),z),x
end

local thermalColours={'3889ff','28d5ec','31df87','ff9c27','ff382d'}
local function tread(ctx,i,tire,h,shape,p,q,axis,installed)
  -- The axle is normalised towards the driver's right. Strip 1 sits on
  -- the inside on BOTH sides. The diagnostic never hides the stock rim.
  local diagnostics=ctx.heatMap and ctx.distance2<24*24 and tire.bands
  if not diagnostics and not (installed and ctx.distance2<9*9) then return end
  local sign=i%2==1 and -1 or 1
  for k=1,3 do
    local colour=diagnostics and thermalColours[tire.bands[k]]
    local worn=(tire.zoneWear and tire.zoneWear[k] or 0)>22 or
      (tire.grain or 0)>.28 or (tire.blister or 0)>.12
    if colour or (installed and worn and not diagnostics) then
      local center=p+axis*(sign*(k-2)*.069*h.scale.x)
      local scale=h.scale
      if colour and not installed then
        scale=V(h.scale.x,h.scale.y*1.022,h.scale.z*1.022)
      end
      shape(ctx,colour and 'treadBand' or 'treadWear',center,q,colour or 'ffffff',scale)
      if colour then
        local face=p+axis*(sign*(installed and .148*h.scale.x or h.stockFace))
        local radius=(.269+.020*(k-1))/.3005
        shape(ctx,'treadSide',face,q,colour,V(h.scale.x,h.scale.y*radius,h.scale.z*radius))
      end
    end
  end
end

function M.draw(car,d,now,status,ctx,shape,colours,frame,camera)
  local pit=d.pit
  local active=pit and not pit.preview and pit.tireStart and now>=pit.tireStart and now<pit.finish
  if not (ctx.heatMap or active or d.fit or (status and status.mounted)) then return end
  local origin=V(car:getPosition())
  local delta=origin-camera
  ctx.distance2=delta:dot(delta)
  if ctx.distance2>220*220 then return end
  local wheels=M.prepare(car,frame)
  if not wheels then return false end
  local complete=true
  for i,h in ipairs(wheels) do
    local tire=status and status.tires and status.tires[i]
    local compound=tire and tire.fitted and tire.compound or (d.fit and d.fit[i])
    local away,fit=false,nil
    if active then
      for _,w in ipairs(pit.wheels) do
        if w.index==i then
          local t=(now-w.start)/(w.finish-w.start)
          away=t>.355 and t<.648
          if t>=.648 then
            compound,fit=pit.order.compound,pit.id
          end
          break
        end
      end
    end
    local colour=colours[compound]
    local shown=false
    -- Never cover a failed tyre with an intact rigid slick. The owner has
    -- live diagnosis, observers (including late joins) have the corner mask.
    local damaged=tire and tire.damaged or (not status and d.burstMask and math.floor(d.burstMask/2^(i-1))%2==1)
    if (away or colour) and (away or not damaged) then
      local p,q,axis=transform(car,h,origin,fit)
      if p and hide(h,car) then
        if not away then
          ctx.corner=i
          shape(ctx,'wheel',p,q,colour,h.scale)
          if tire and not active then tread(ctx,i,tire,h,shape,p,q,axis,true) end
        end
        shown=true
      else complete=false end
    end
    if not shown then native(h,car) end
    if ctx.heatMap and not shown and not active and tire and not tire.damaged then
      local p,q,axis=transform(car,h,origin)
      if p then
        ctx.corner=i
        tread(ctx,i,tire,h,shape,p,q,axis,false)
      end
    end
  end
  fleet[car:getID()].drawn=frame
  return complete
end

function M.finish(frame)
  for id,s in pairs(fleet) do
    if s.frame~=frame then remove(id)
    elseif s.wheels and s.drawn~=frame then
      local car=getObjectByID(id)
      for _,h in ipairs(s.wheels) do native(h,car) end
    end
  end
end
function M.clear()
  for id in pairs(fleet) do remove(id) end
end
M.remove=remove
return M
