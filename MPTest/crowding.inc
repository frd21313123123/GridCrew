local list,seenPairs,step,details={}, {}, 0, {}
local total,bad,minDist,minHead,minChest,minSeg,peak,reachError=0,0,9,9,9,9,0,0
local name
local function reset()
 total,bad,minDist,minHead,minChest,minSeg,peak,reachError=0,0,9,9,9,9,0,0
 list,seenPairs,details={},{},{}
end
function checkBody(c,id,pose,target)
 list[id]={name=tostring(id)..'-'..(pose.task or 'hand'),foot=pose.pos,task=pose.task or 'hand',c=pose.crouch,pose=pose,target=target}
 peak=math.max(peak,pose.actual or 0)
 local work=pose.task=='gun' or pose.task=='airplug' or pose.task=='lever' or pose.task=='tyre' or pose.task=='nozzle'
 if work and pose.crouch>.655 and (pose.actual or 0)<.1 then 
   reachError=math.max(reachError,((pose.pos.x-target.x)^2+(pose.pos.y-target.y)^2)^.5)
 end
end
function checkHead(c,id,head,hip,chest)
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
    local h2,c2,b2=sq(a.head,b.head),sq(a.chest,b.chest),sq(a.hip,b.hip)
    local f,h,r=math.sqrt(d2),math.sqrt(h2),math.sqrt(math.min(c2,b2))
    minDist,minHead,minChest=math.min(f,minDist),math.min(h,minHead),math.min(r,minChest)
    local seg=math.sqrt(math.min(sq(a.head,b.chest),sq(a.chest,b.head),sq(a.hip,b.chest),sq(a.chest,b.hip)))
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
local function scenario(series,crewSize,mask,hz,custom,seed,rewind)
 reset()
 cfg=service.defaults(series)
 cfg.crew=crewSize or cfg.crew
 d.team=seed or 4
 name=string.format('%s-%d mask%d %dfps team%d%s',series,cfg.crew,mask,hz,d.team,custom and ' custom' or '')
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
  crew.beginFrame(dt)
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
for _,series in ipairs({'GT','NASCAR','F1'}) do
 if not pick or pick==series then
  scenario(series,nil,15,simHz,false,4)
  if extra then
    scenario(series,nil,15,18,false,1,true)
    scenario(series,nil,10,24,false,12)
    scenario(series,nil,5,45,false,7)
    scenario(series,nil,15,25,true,5)
    scenario(series,series=='F1' and 14 or series=='GT' and 3 or 5,15,20,false,3,true)
    scenario(series,22,15,16,false,9)
  end
 end
end
