-- Flat, distance-parameterised routes for the upright push across a stall.
-- Round each elbow of the route before sampling it. Distance along the
-- polyline drives the wheel rotation, including during acceleration.
local M={}
local min,max=math.min,math.max
local function unit(v,fallback)
  local length=v:length()
  if length<.0001 then return fallback end
  return v*(1/length)
end

function M.route(points,up)
  local route={length=0}
  local first=points[1]
  local prev=first
  local function line(p)
    local step=p-prev
    step=step-up*step:dot(up)
    local n=step:length()
    if n>.0001 then
      local dir=step*(1/n)
      local last=route[#route]
      local tangent=last and unit(dir+last.dir,dir) or dir
      if last then last.exit=tangent end
      route[#route+1]={at=route.length,start=prev,dir=dir,entry=tangent,exit=dir,d=n}
      route.length=route.length+n
      prev=prev+step
    end
  end
  for i=2,#points-1 do
    local mid=points[i]
    local a,b=points[i-1]-mid,points[i+1]-mid
    local r=min(.624,.45*a:length(),.45*b:length())
    if r>.01 then
      a,b=mid+a*(r/a:length()),mid+b*(r/b:length())
      line(a)
      for j=1,8 do
        local v=j*.125
        line(a*((1-v)^2)+mid*(2*v*(1-v))+b*(v*v))
      end
    else line(mid) end
  end
  line(points[#points])
  return route
end

function M.sample(route,ratio)
  local s=route.length*max(0,min(1,ratio))
  for i,leg in ipairs(route) do
    if leg.at+leg.d>=s or i==#route then
      local localS=s-leg.at
      local blend=min(.08,leg.d*.5)
      local a=max(0,1-localS/blend)
      local b=max(0,1-(leg.d-localS)/blend)
      local dir=unit(leg.entry*a+leg.dir*(1-a-b)+leg.exit*b,leg.dir)
      return leg.start+leg.dir*localS,dir,s
    end
  end
end

-- Keep the home side independent of where the incoming car actually
-- stops. Prefer an explicit crew mark, otherwise use the near pit wall.
function M.garage(c,base,x)
  local box=c.pit.box
  if not (box and box.pos) then return end
  local side=c.s.docks.side
  if not side then
    local mark=box.crewSpot and (vec3(box.crewSpot[1],box.crewSpot[2],box.crewSpot[3])-base):dot(x)
    if mark and math.abs(mark)>1 then side=mark<0 and -1 or 1
    else side=c.s.rightWall<c.s.leftWall and 1 or -1 end
    c.s.docks.side=side
    -- A hand-placed crew mark can be on the other side of a concrete
    -- barrier. Keep the tyres and the attendant in front of it.
    local wall=side==1 and c.s.rightWall or c.s.leftWall
    local depth=mark and math.abs(mark) or 3.24
    c.s.docks.depth=max(c.w+1.23,min(max(2.84,depth),4.12,wall-.472))
  end
  return side,c.s.docks.depth
end
return M
