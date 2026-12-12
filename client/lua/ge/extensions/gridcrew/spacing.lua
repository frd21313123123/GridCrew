-- Work in the local plane of a stall (also on a bank or a sloping apron).
-- Project the crew's proposed positions as a group before solving arms. An
-- operator coupled to a tool has priority over people moving past them.
local M={}
local min,max,sqrt,abs=math.min,math.max,math.sqrt,math.abs
function M.clearance(c) return c.w+.306,c.l+1.018 end

function M.jackLoaded(c)
  local p=c.pit
  if c.idle or c.deploying or not p.tireEnd or c.now>=p.tireEnd then return false end
  -- The Cup side jack stays coupled during its stroke. F1 trolleys still
  -- roll into place during the lead-in to the first lift.
  return not c.f1 or c.now>=p.tireStart+.12
end

function M.add(c,id,base,f,task,knee,run,speed,age,pose)
  local v=base-c.center
  local x,y=v:dot(c.x),v:dot(c.y)
  local prev=pose and age>=0 and age<.38 and pose.pos-c.center or nil
  local px,py=x,y
  if prev then px,py=prev:dot(c.x),prev:dot(c.y) end
  local fx,fy=f:dot(c.x),f:dot(c.y)
  local moving=min(1,speed*.45)
  local lean=.046+.34*knee+.134*moving
  local jack=task=='lever' and (c.stock and id==4 or c.f1 and (id==13 or id==14))
  local tool=task=='nozzle' or task=='lever' or task=='airplug'
  local yield=1
  if jack and not c.idle and not c.deploying then
    -- A loaded jack is fixed to the chassis. Once off the car, the crew
    -- can roll the trolley around a passer-by even before pit release.
    if M.jackLoaded(c) then yield=0 end
  elseif not c.deploying and not c.idle then
    if tool then yield=(task=='nozzle' or c.stock and id==5) and .00035 or .006
    elseif task=='gun' or task=='mallet' then yield=1-.986*min(1,knee*2)
    elseif task=='tyre' or task=='panel' then yield=1-.89*min(1,knee*1.65)
    elseif task=='hose' then yield=.46
    elseif task=='rest' or task=='signal' then yield=1.55 end
  end
  -- The four F1 operators enter between a pair of tyre handlers. Give
  -- them a lane before they kneel, or they can get stuck behind a spare
  -- while the two assistants have already moved to either side of it.
  if c.f1 and task=='gun' and not c.preview and c.pit.tireStart and c.now>=c.pit.tireStart then
    yield=min(yield,.058)
  end
  c.path[id]={x=x,y=y,X=x,Y=y,px=px,py=py,dx=fx*lean,dy=fy*lean,drop=.577*knee+.063*moving,
    mobility=yield,moving=moving,standby=task=='rest',travel=prev and age or nil}
  if c.narrow and x*c.narrow>.55 then c.path[id].narrow=true end
end

-- Project the same helmet, shoulder and hip centres used by the detailed
-- rig. A crouched worker's helmet can otherwise pass through the chest of
-- a taller colleague even when neither pair of feet nor helmets touches.
function M.body(c,id,base,head,pelvis,chest)
  local a=c.path[id]
  local h,p,t=head-base,pelvis-base,chest-base
  local z=(base-c.center):dot(c.up)
  a.hx,a.hy,a.hz=h:dot(c.x),h:dot(c.y),z+h:dot(c.up)
  a.bx,a.by,a.bz=p:dot(c.x),p:dot(c.y),z+p:dot(c.up)
  a.cx,a.cy,a.cz=t:dot(c.x),t:dot(c.y),z+t:dot(c.up)
end
local function separate(a,b,dx,dy,d2,rad)
  if d2>=rad*rad-.00001 then return false end
  local distance=sqrt(d2)
  local w=a.mobility+b.mobility
  if w==0 then return false end
  if distance>.0001 then dx,dy=dx/distance,dy/distance
  else
    dx,dy=a.px-b.px,a.py-b.py
    local prev=sqrt(dx*dx+dy*dy)
    if prev>.001 then dx,dy=dx/prev,dy/prev else dx,dy=0,1 end
  end
  local amount=(rad-distance)/w
  a.x,a.y=a.x+dx*amount*a.mobility,a.y+dy*amount*a.mobility
  b.x,b.y=b.x-dx*amount*b.mobility,b.y-dy*amount*b.mobility
  return true
end
local function region(a,b,x,y,z,rad)
  if abs(z)>=rad then return false end
  x,y=a.x-b.x+x,a.y-b.y+y
  local d2=x*x+y*y
  if d2+z*z>=rad*rad-.00001 then return false end
  return separate(a,b,x,y,d2,sqrt(rad*rad-z*z))
end
local function pair(a,b)
  local x,y=a.x-b.x,a.y-b.y
  local r=x*x+y*y
  if r>2.05 then return false end
  local padding=.608+.067*max(a.moving,b.moving)
  if a.standby~=b.standby then padding=max(padding,.714) end
  if a.narrow and b.narrow then padding=max(padding,.836) end
  if b.travelMargin then padding=padding+b.travelMargin end
  local moved=separate(a,b,x,y,r,padding)
  if a.hx and b.hx then
    moved=region(a,b,a.bx-b.bx,a.by-b.by,a.bz-b.bz,.474) or moved
    moved=region(a,b,a.cx-b.cx,a.cy-b.cy,a.cz-b.cz,.502) or moved
    moved=region(a,b,a.hx-b.hx,a.hy-b.hy,a.hz-b.hz,.425+.036*max(a.moving,b.moving)) or moved
    -- Compare both diagonals. As a runner brakes a kneeling mechanic
    -- can be shorter at the shoulders but still taller at the helmet.
    local clearance=.433+.034*max(a.moving,b.moving)
    moved=region(a,b,a.hx-b.cx,a.hy-b.cy,a.hz-b.cz,clearance) or moved
    moved=region(a,b,a.cx-b.hx,a.cy-b.hy,a.cz-b.hz,clearance) or moved
    moved=region(a,b,a.cx-b.bx,a.cy-b.by,a.cz-b.bz,clearance) or moved
    moved=region(a,b,a.bx-b.cx,a.by-b.cy,a.bz-b.cz,clearance) or moved
    moved=region(a,b,a.hx-b.bx,a.hy-b.by,a.hz-b.bz,.402) or moved
    return region(a,b,a.bx-b.hx,a.by-b.hy,a.bz-b.hz,.402) or moved
  end
  x,y=a.x-b.x,a.y-b.y
  local dx,dy,dz=a.dx-b.dx,a.dy-b.dy,b.drop-a.drop
  local cx,cy=x+.66*dx,y+.66*dy
  if separate(a,b,cx,cy,cx*cx+cy*cy+dz*dz,.492) then moved=true end
  local hx,hy=x+dx,y+dy
  if separate(a,b,hx,hy,hx*hx+hy*hy+dz*dz,.407) then moved=true end
  return moved
end

-- Cast from the flat pad, not from the car roof. A continuous concrete
-- wall can be below waist level. Require hits in at least two rows so a
-- single post in the garage cannot squeeze an entire pit crew.
local function sideLimit(c,side)
  if not castRayStatic then return 100 end
  local direction=c.x*side
  local hits={}
  for j=-1,1 do
    local point=c.floor+c.y*(j*1.65)+c.up*.31
    local hit=castRayStatic(point,direction,5)
    hits[j+2]=(hit and hit>1.45 and hit<4.99) and hit or 100
  end
  table.sort(hits)
  return hits[2]-.385
end
function M.bounds(c)
  local s=c.s
  if not s.leftWall then s.leftWall,s.rightWall=sideLimit(c,-1),sideLimit(c,1) end
  local offset=(c.center-c.floor):dot(c.x)
  local w=M.clearance(c)
  c.left,c.right=min(-w,-s.leftWall-offset),max(w,s.rightWall-offset)
  -- There is no passing space between the sill and a close wall. Keep
  -- the three handlers per wheel in order and stage spare staff opposite.
  if c.f1 and min(-c.left,c.right)<w+.91 then
    c.fileSide=-c.left<c.right and -1 or 1
  elseif not c.f1 and min(-c.left,c.right)<w+.91 then
    c.narrow=-c.left<c.right and -1 or 1
  end
end
local function edge(a,w,l,left,right)
  if a.mobility==0 then return end
  a.x=max(left,min(right,a.x))
  -- The vehicle occupies the middle. Do not solve a conflict by pushing
  -- a running mechanic through a door or underneath the front bumper.
  local dx,dy=w-abs(a.x),l-abs(a.y)
  if dx>0 and dy>0 then
    if dx<dy then a.x=a.x<0 and -w or w else a.y=a.y<0 and -l or l end
  end
  if a.travel then
    local range=max(.00001,a.travel*7.14)
    local x,y=a.x-a.px,a.y-a.py
    local d=x*x+y*y
    if d>range*range then
      local scale=range/sqrt(d)
      a.x,a.y=a.px+x*scale,a.py+y*scale
    end
  end
end

function M.solve(c,others,frame)
  local path=c.path
  local n=c.count
  local w,l=M.clearance(c)
  local left,right=c.left,c.right
  -- The chassis is an obstacle even on a completely open apron. In
  -- particular the tyre carrier may start on the inside of a turn.
  for i=1,n do edge(path[i],w,l,left,right) end
  local size=n
  -- Stalls can be adjacent. Earlier calls in the same frame are fixed
  -- obstacles. Keep these out of the all-pairs loop on a normal pit lane.
  for _,s in pairs(others) do
    -- Reserve the other team's last complete pose until it is drawn.
    -- In particular, a returning tyre may be beyond the nose of a car
    -- which stopped long, next to a gunner from the neighbouring stall.
    local previous=s.frame==frame-1 and c.s.series==s.series
    if s~=c.s and (s.frame==frame or previous) and s.center then
      local delta=s.center-c.center
      if delta:dot(delta)<121 and abs(delta.z)<3 then
        for id,pose in pairs(s.actors) do
          local v=pose.pos-c.center
          local x,y=v:dot(c.x),v:dot(c.y)
          if abs(x)<5.4 and abs(y)<7.52 and abs(v:dot(c.up))<.8 then
            local f=pose.face
            local lean=.046+.34*pose.crouch+.134*min(1,pose.speed*.45)
            size=size+1
            path[size]={x=x,y=y,px=x,py=y,dx=f:dot(c.x)*lean,dy=f:dot(c.y)*lean,
              drop=.577*pose.crouch,moving=0,mobility=0,standby=pose.task=='rest'}
            -- The adjacent operator can still move before its next draw.
            -- Cap the margin so a passing tool cannot displace an entire
            -- row of crouching mechanics onto one another.
            if previous then
              path[size].travelMargin=min(c.stock and .18 or .09,(pose.actual or 0)*max(0,c.now-pose.time))
            end
            if pose.head then M.body(c,size,pose.pos,pose.head,pose.hip,pose.chest) end
          end
        end
      end
    end
  end
  -- A newly visible stall has no previous spacing to start from. A wall
  -- can push an entire row into the next, so converge before drawing the
  -- first frame. Steady frames exit as soon as the contacts settle.
  local budget=path[1].travel and (size>n and 14 or 10) or 44
  for iteration=1,budget+8 do
    if iteration==budget+1 then
      -- A higher-priority operator may have pushed a runner up against a
      -- sill, rail or another crew. If still squeezed, let both take a
      -- short step instead of repeatedly pushing into the same obstacle.
      local squeezed=false
      for i=1,n do
        local a=path[i]
        for j=i+1,size do
          local b=path[j]
          local dx,dy=a.x-b.x,a.y-b.y
          if dx*dx+dy*dy<.567^2 then
            squeezed=true
            if a.mobility>=.01 then a.mobility=max(.54,a.mobility) end
            if b.mobility>=.01 then b.mobility=max(.54,b.mobility) end
          end
        end
      end
      if not squeezed then break end
    end
    local changed=false
    for i=1,n do
      local a=path[i]
      for j=i+1,size do
        if pair(a,path[j]) then changed=true end
      end
    end
    if not changed then break end
    for i=1,n do edge(path[i],w,l,left,right) end
  end
  -- The wall and sill can absorb both halves of a sideways correction.
  -- Resolve the remaining distance along the file, without swapping places.
  if c.fileSide then
    for pass=1,6 do
      local moved=false
      for i=1,n do
        local a=path[i]
        if a.x*c.fileSide>.55 then
          for j=i+1,n do
            local b=path[j]
            local x,y=a.x-b.x,a.y-b.y
            if b.x*c.fileSide>.55 and x*x+y*y<.567^2 then
              local gap=sqrt(.574^2-x*x)
              if separate(a,b,0,y,y*y,gap) then
                edge(a,w,l,left,right)
                edge(b,w,l,left,right)
                moved=true
              end
            end
          end
        end
      end
      if not moved then break end
    end
  end
  for i=1,n do
    local a=path[i]
    a.shift=c.x*(a.x-a.X)+c.y*(a.y-a.Y)
  end
end
return M
