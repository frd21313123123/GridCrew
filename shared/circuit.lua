-- Metre-based geometry shared by timing, solo AI and the physical safety car.
-- All points here are plain arrays so BeamMP and BeamNG run identical maths.
local M = {}
local min,max,sqrt=math.min,math.max,math.sqrt
local function offset(g,d)
  return {g.pos[1]+g.dir[1]*d,g.pos[2]+g.dir[2]*d,g.pos[3]}
end
local function dist(a,b)
  return sqrt((a[1]-b[1])^2+(a[2]-b[2])^2+(a[3]-b[3])^2)
end

-- Arc lengths in metres, not point indices. Track recordings have variable
-- sample spacing, especially where the driver stopped or turned sharply.
local function path(points,loop)
  local r={loop=loop,len=0,segments={}}
  for i=1,#points-(loop and 0 or 1) do
    local a,b=points[i],points[i%#points+1]
    local length=dist(a,b)
    if length>0.05 then
      r.segments[#r.segments+1]={a=a,s=r.len,length=length,
        x=(b[1]-a[1])/length,y=(b[2]-a[2])/length,z=(b[3]-a[3])/length}
      r.len=r.len+length
    end
  end
  return r
end

local function at(r,s)
  s=r.loop and s%r.len or min(r.len,max(0,s))
  local lo,hi=1,#r.segments
  while lo<hi do
    local m=math.ceil((lo+hi)*0.5)
    if r.segments[m].s<=s then lo=m else hi=m-1 end
  end
  local l=r.segments[lo]
  local t=s-l.s
  return {l.a[1]+t*l.x,l.a[2]+t*l.y,l.a[3]+t*l.z},l
end

local function project(r,p,hint)
  local best,s,index=math.huge,0,1
  local n=#r.segments
  local from,to=1,n
  if hint and n>24 then from,to=hint-8,hint+15 end
  for i=from,to do
    local k=r.loop and (i-1)%n+1 or i
    local l=r.segments[k]
    if l then
      local x,y,z=p[1]-l.a[1],p[2]-l.a[2],p[3]-l.a[3]
      local t=max(0,min(l.length,x*l.x+y*l.y+z*l.z))
      local d=(x-t*l.x)^2+(y-t*l.y)^2+(z-t*l.z)^2
      if d<best then best,s,index=d,l.s+t,k end
    end
  end
  if hint and best>225 then return project(r,p) end
  return s,index,sqrt(best)
end

M.path,M.project,M.at,M.dist,M.offset=path,project,at,dist,offset

function M.main(track)
  local pts=track.route
  if #pts<3 then
    pts={}
    for i,g in ipairs(track.gates) do pts[i]=g.pos end
  end
  local r=path(pts,true)
  if r.len>1 then return r end
end

-- Signed distance over the short arc; crossing the timing line never flips
-- the order of two nearby cars. One lap back is still physically nearby.
function M.gap(r,from,to)
  return (to-from+r.len*.5)%r.len-r.len*.5
end

-- Legacy routes get a bay on the inside shoulder of pit exit. Authors can
-- override its position and heading with a single scBay gate in the editor.
function M.bay(track,main)
  if track.scBay then return track.scBay end
  local exit=track.pitOut
  if not exit then return end
  local p=offset(exit,-14)
  local side=min(4,max(2.65,exit.width*.37))
  local dx,dy=exit.dir[2]*side,-exit.dir[1]*side
  local a={p[1]+dx,p[2]+dy,p[3]}
  local b={p[1]-dx,p[2]-dy,p[3]}
  if main then
    local _,_,x=project(main,a)
    local _,_,y=project(main,b)
    if x<y then a=b end
  end
  return {pos=a,dir=exit.dir,width=3}
end

-- Entry and exit tapers are part of the recording, even when they extend
-- several hundred metres beyond the gates. The bay is the only stopping
-- point. Never spawn the car on the racing line, or cut across the infield.
function M.pace(track)
  if not (track.pitIn and track.pitOut) then return end
  local loop=#track.safety>=3 and path(track.safety,true) or M.main(track)
  if not loop or loop.len<20 or #loop.segments<3 then return end
  local bay=M.bay(track,loop)
  local entry,exit=track.pitIn.pos,track.pitOut.pos
  local points=track.pitLine
  local lane=path(points,false)
  if lane.len<1 or project(lane,entry)>=project(lane,exit) then
    points={entry,exit}
    lane=path(points,false)
  end
  if lane.len<1 then return end
  local mark=project(lane,bay.pos)
  local first,last=points[1],points[#points]
  local a,_,ea=project(loop,first)
  local b,_,eb=project(loop,last)
  local approach=(a-min(loop.len*.18,max(18,ea*4)))%loop.len
  local merge=(b+min(loop.len*.18,max(24,eb*4)))%loop.len
  local inbound={(at(loop,approach))}
  local outbound={bay.pos,offset(bay,4)}
  for _,l in ipairs(lane.segments) do
    if l.s<mark-16 then inbound[#inbound+1]=l.a end
    if l.s>mark+14 then outbound[#outbound+1]=l.a end
  end
  if #inbound==1 and mark>3 then inbound[#inbound+1]=first end
  inbound[#inbound+1]=offset(bay,-6)
  inbound[#inbound+1]=bay.pos
  inbound[#inbound+1]=offset(bay,6)
  if lane.len>mark+6 then outbound[#outbound+1]=last end
  outbound[#outbound+1]=at(loop,merge)
  local into=path(inbound,false)
  local out=path(outbound,false)
  if into.len<1 or out.len<1 then return end
  return {loop=loop,bay=bay,into=into,out=out,approach=approach,merge=merge,
    stop=project(into,bay.pos),entry=project(into,entry),exit=project(out,exit)}
end

return M
