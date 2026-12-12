-- Observe final render positions, across stalls as well as within a crew.
local groups = {}
local minimum={base=100,head=100,torso=100,cross=100,adjacent=100,frames=0,poses=0,close=0}
local previous=0
local function length2(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2
end
local function compare(a,b)
  local base=length2(a.pos,b.pos)
  minimum.base=math.min(base,minimum.base)
  local close=base<.53^2
  if a.h and b.h and base<2.1 then
    local h=length2(a.h,b.h)
    local torso=math.min(length2(a.c,b.c),length2(a.p,b.p))
    local cross=math.min(length2(a.c,b.h),length2(a.h,b.c),length2(a.p,b.c),length2(a.c,b.p))
    minimum.head,minimum.torso,minimum.cross=math.min(h,minimum.head),math.min(torso,minimum.torso),math.min(cross,minimum.cross)
    if h<.33^2 or torso<.412^2 or cross<.36^2 then close=true end
  end
  if a.team~=b.team then minimum.adjacent=math.min(minimum.adjacent,base) end
  if close then
    minimum.close=minimum.close+1
    if minimum.close<=12 then
      log('I','gcSpacing',string.format('time %.3f %d/%d %s %d/%d %s base %.3f',now,a.team,a.id,a.task or '-',b.team,b.id,b.task or '-',math.sqrt(base)))
      for _,meter in ipairs({a,b}) do
        local p=meter.path
        log('I','gcSpacing',string.format('actor %d L/R %.2f/%.2f dt %.3f previous %.2f %.2f target %.2f %.2f solved %.2f %.2f mobility %.3f',
          meter.id,meter.left,meter.right,p.travel or 0,p.px,p.py,p.X,p.Y,p.x,p.y,p.mobility))
      end
    end
  end
end
function crew.poseProbe(frame,c,id,pose,head,pelvis,chest)
  if frame~=previous then previous,groups=frame,{};minimum.frames=minimum.frames+1 end
  local a={team=c.seed,id=id,pos=pose.pos,h=head,p=pelvis,c=chest,task=pose.task,
           path=c.path[id],left=c.left,right=c.right}
  local x,y=math.floor(pose.pos.x/2),math.floor(pose.pos.y/2)
  for s=x-1,x+1 do
    for t=y-1,y+1 do
      local cell=groups[s*100000+t]
      if cell then
        for _,b in ipairs(cell) do compare(a,b) end
      end
    end
  end
  minimum.poses=minimum.poses+1
  local key=x*100000+y
  if not groups[key] then groups[key]={} end
  table.insert(groups[key],a)
end
function crew.measureSpacing(tag)
  local m=minimum
  log('I',tag,string.format('spacing frames=%d poses=%d close=%d base=%.3f helmet=%.3f torso=%.3f cross=%.3f',m.frames,m.poses,m.close,math.sqrt(m.base),math.sqrt(m.head),math.sqrt(m.torso),math.sqrt(m.cross)))
end
