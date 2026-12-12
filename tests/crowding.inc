local list,seenPairs,step,details={}, {}, 0, {}
local total,bad,minDist,minHead,minChest,minSeg,peak,reachError=0,0,9,9,9,9,0,0
local name
local offset=0
local function reset()
 total,bad,minDist,minHead,minChest,minSeg,peak,reachError=0,0,9,9,9,9,0,0
 list,seenPairs,details={},{},{}
end
function checkBody(c,id,pose,target)
 id=id+offset
 list[id]={name=tostring(id)..'-'..(pose.task or 'hand'),foot=pose.pos,task=pose.task or 'hand',c=pose.crouch,pose=pose,target=target}
 peak=math.max(peak,pose.actual or 0)
 local work=pose.task=='gun' or pose.task=='airplug' or pose.task=='lever' or pose.task=='tyre' or pose.task=='nozzle'
 if target and work and pose.crouch>.655 and (pose.actual or 0)<.1 then
   reachError=math.max(reachError,((pose.pos.x-target.x)^2+(pose.pos.y-target.y)^2)^.5)
 end
end
function checkHead(c,id,head,hip,chest)
 id=id+offset
 list[id].head,list[id].hip,list[id].chest=head,hip,chest
end
local function sq(a,b)
 return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2
end
local function measure(t,n,phase)
 local close=false
 assert(#list==n,table.concat({name,t,#list,n},' '))
 for i,a in ipairs(list) do
  for j=i+1,n do
   local b=list[j]
   local d2=sq(a.foot,b.foot)
   if d2<2.1 then
    local both=a.head and b.head
    assert(both or field or distant,'missing detailed pose')
    local h2=both and sq(a.head,b.head) or 100
    local c2,b2=both and sq(a.chest,b.chest) or 100,both and sq(a.hip,b.hip) or 100
    local f,h,r=math.sqrt(d2),math.sqrt(h2),math.sqrt(math.min(c2,b2))
    minDist,minHead,minChest=math.min(f,minDist),math.min(h,minHead),math.min(r,minChest)
    local seg=both and math.sqrt(math.min(sq(a.head,b.chest),sq(a.chest,b.head),sq(a.hip,b.chest),sq(a.chest,b.hip))) or 10
    minSeg=math.min(seg,minSeg)
    if f<.53 or h<.33 or r<.412 or seg<.36 then
     close=true
     local key=phase..' '..a.name..' '..b.name
     local pair=seenPairs[key] or {k=key,min=999,count=0}
     local score=math.min(f-.53,h-.33,r-.412,seg-.36)
     seenPairs[key]=pair
     pair.count=pair.count+1
     if score<pair.min then
      pair.min=score
      pair.info=string.format('%5.2f f%.2f/h%.2f/r%.2f/s%.2f at (%+.2f,%+.2f) (%+.2f,%+.2f)',t,f,h,r,seg,a.foot.x,a.foot.y,b.foot.x,b.foot.y)
     end
    end
   end
  end
 end
 total=total+1
 if close then bad=bad+1 end
end
local roadOnly=castRayStatic
local function wallAt(edge)
 local side=rightWall and 1 or -1
 return function(p,dir,limit)
   if dir.x*side>.8 and p.z<.68 then return math.min(limit,(edge-side*p.x)/(dir.x*side)) end
   if p.x*side>edge and dir.z<-.8 then return math.min(limit,(p.z-.68)/-dir.z) end
   return roadOnly(p,dir,limit)
 end
end
local function scenario(series,crewSize,mask,hz,custom,seed,rewind,wall)
 reset()
 cfg=service.defaults(series)
 cfg.crew=crewSize or cfg.crew
 d.team=seed or 4
 castRayStatic=wall and wallAt(wall) or roadOnly
 name=string.format('%s-%d mask%d %dfps team%d%s',series,cfg.crew,mask,hz,d.team,custom and ' custom' or wall and (' wall'..wall) or '')
 local order=assert(service.order(cfg,{tires=mask>0,wheelMask=mask,compound='Soft',fuel=series=='F1' and 0 or 41,repair='body'}))
 local box={pos={0,0,0},dir={0,1,0}}
 if custom then box.crewSpot={-3.63,0,0} end
 local pre=service.plan(cfg,order,6,'approach')
 pre.preview,pre.box=true,box
 local full=service.plan(cfg,order,9,'work')
 full.cue,full.box=6,box
 local t=5
 local first=true
 while t<full.finish+4.4 do
  local dt=(rewind and (.77+.53*math.sin(11.9*t)+.21*math.cos(3.43*t)) or 1)/hz
  if distant then camera=vec3(19,0,2) end
  crew.beginFrame(dt,(field or distant) and 264 or nil)
  list={}
  visible={}
  local phase=t<6 and 'idle' or t<9 and 'deploy' or t<full.tireEnd and 'tyres' or t<full.finish and 'panel' or 'home'
  if t<6 or t>=full.finish then
    crew.wait(car,d,t,cfg,box)
  else
    d.pit=t<9 and pre or full
    crew.draw(car,d,t,cfg,custom and profile or {})
  end
  crew.endFrame()
  measure(t,cfg.crew,phase)
  if wall and check then
   for _,a in ipairs(list) do
    assert(a.foot.x*(rightWall and 1 or -1)<wall-.22 and a.foot.z<.20,name..' wall '..a.name..' '..tostring(t)..' x='..a.foot.x)
   end
  end
  t=t+dt
 end
 crew.clear()
 local pairslist={}
 for k,p in pairs(seenPairs) do pairslist[#pairslist+1]=p end
 table.sort(pairslist,function(a,b) return a.min<b.min end)
 print(string.format("%-35s frames=%d close=%d min=%.3f helmet=%.3f body=%.3f cross=%.3f peak=%.2f reach=%.2f",name,total,bad,minDist,minHead,minChest,minSeg,peak,reachError))
 if verbose then
   for i=1,math.min(24,#pairslist) do local p=pairslist[i]; print('  '..p.k..' x'..p.count..' '..p.info) end
 end
 if check then assert(bad==0,'mechanics overlapped on '..name) end
end
local function twoBays(series,distance)
 reset()
 local car2=setmetatable({alpha={wheel_test=.85,tire_test=1}},{__index=car})
 function car2:getID() return 9 end
 -- Keep the actual stall centres fixed while both cars stop closer
 -- together. The original bug disappeared if the stalls moved with them.
 origin.y=inset
 local origin2=origin+vec3(0,distance-2*inset,0)
 function car2:getPosition() return origin2 end
 function getObjectByID(id) assert(id==8 or id==9); return id==8 and car or car2 end
 cfg=service.defaults(series)
 local crews={}
 for i=1,2 do
   local delay=stagger*(i-1)
   local box={team=i+2,pos={0,(i-1)*distance,0},dir={0,1,0}}
   local order=assert(service.order(cfg,{tires=true,compound=i==1 and 'Soft' or 'Hard',fuel=series=='F1' and 0 or 20}))
   local pre=service.plan(cfg,order,6+delay,'approach'..i)
   pre.preview,pre.box=true,box
   local stop=service.plan(cfg,order,9+delay,'active'..i)
   stop.cue,stop.box=pre.start,box
   crews[i]={driver={id=tostring(7+i),team=i+2},car=i==1 and car or car2,preview=pre,work=stop,box=box}
 end
 name=string.format('%s paired %.2fm inset %.2f delay %.2f %dfps',series,distance,inset,stagger,simHz)
 local t=5
 castRayStatic=wallAt(4)
 while t<crews[2].work.finish+4.4 do
   local dt=(.83+.28*math.sin(11.9*t)+.21*math.cos(3.43*t))/simHz
   crew.beginFrame(dt,nil,{[3]=crews[1].box,[4]=crews[2].box})
   list,visible={},{}
   -- The game draws working crews first, then approaching crews, then idle.
   for rank=2,0,-1 do
     for i,a in ipairs(crews) do
       local active=t>=a.work.start and t<a.work.finish
       local approaching=t>=a.preview.start and t<a.work.start
       if rank==(active and 2 or approaching and 1 or 0) then
         offset=(i-1)*cfg.crew
         if rank==0 then crew.wait(a.car,a.driver,t,cfg,a.box)
         else a.driver.pit=active and a.work or a.preview; crew.draw(a.car,a.driver,t,cfg,{}) end
       end
     end
   end
   crew.endFrame()
   measure(t,2*cfg.crew,'two')
   t=t+dt
 end
 crew.clear()
 offset=0
 origin.y=0
 print(string.format("%-35s frames=%d close=%d min=%.3f helmet=%.3f body=%.3f cross=%.3f peak=%.2f reach=%.2f",name,total,bad,minDist,minHead,minChest,minSeg,peak,reachError))
 if verbose then for _,p in pairs(seenPairs) do print('  '..p.k..' x'..p.count..' '..p.info) end end
 if check then assert(bad==0,'mechanics overlapped on '..name) end
end
for _,series in ipairs({'GT','NASCAR','F1'}) do
 if not pick or pick==series then
  if narrow then
    for _,edge in ipairs({1.68,1.94,2.24,2.52}) do scenario(series,nil,15,simHz,false,10,false,edge) end
  elseif neighbors then twoBays(series,gap or 9.53) else scenario(series,nil,15,simHz,false,4) end
  if extra and not neighbors then
    scenario(series,nil,15,18,false,1,true)
    scenario(series,nil,10,24,false,12)
    scenario(series,nil,5,45,false,7)
    scenario(series,nil,15,25,true,5)
    scenario(series,series=='F1' and 14 or series=='GT' and 3 or 5,15,20,false,3,true)
    scenario(series,22,15,16,false,9)
    scenario(series,nil,15,28,false,3,true,4)
    scenario(series,nil,15,23,false,5,true,2.9)
  end
 end
end
