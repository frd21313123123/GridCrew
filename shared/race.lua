-- GridCrew race director. Standard Lua 5.1–5.3, same rules for solo and BeamMP.
-- All positions are metric arrays, clocks in seconds, sample speeds in m/s.
local root=(... or ''):match('^(.*[./])race$') or 'shared.'
local neutral=require(root..'neutral')
local stewards=require(root..'stewards')
local M, Engine = {}, {}
Engine.__index = Engine
local abs, sqrt, min, max = math.abs, math.sqrt, math.min, math.max
local scores = {25,18,15,12,10,8,6,4,2,1}
local flags = {green=true, yellow=true, doubleYellow=true, red=true,
               SC=true, VSC=true, checkered=true, black=true, blue=true, white=true}

local function number(n, low, high)
  return type(n) == "number" and n >= low and n <= high
end

local function label(s, fallback)
  if type(s) ~= "string" or #s > 200 or not s:find("%S") then return fallback end
  return (s:gsub("[%c<>]", ""))
end

local function vec(v)
  if type(v) ~= "table" then return end
  local x,y,z = v[1] or v.x, v[2] or v.y, v[3] or v.z
  if number(x,-1e7,1e7) and number(y,-1e7,1e7) and number(z,-1e7,1e7) then
    return {x,y,z}
  end
end

local function dist2(a,b)
  local x,y,z = a[1]-b[1], a[2]-b[2], a[3]-b[3]
  return x*x+y*y+z*z
end

local function gate(g,width)
  if type(g) ~= "table" then return end
  local p,v = vec(g.pos),vec(g.dir)
  if not p or not v then return end
  local length = sqrt(v[1]*v[1]+v[2]*v[2])
  if length < 0.0001 then return end
  return {pos=p,dir={v[1]/length,v[2]/length,0},
          width=number(g.width,1,300) and g.width or width, sector=g.sector==true}
end

local function list(raw,limit,parse)
  if raw == nil then return {} end
  if type(raw) ~= "table" or #raw > limit then return end
  local result = {}
  for i=1,#raw do
    result[i]=parse(raw[i])
    if not result[i] then return end
  end
  return result
end

-- Only copy supported fields. The same canonical route is sent to every client.
function M.validateTrack(raw,draft)
  if type(raw) ~= "table" or (raw.version and raw.version ~= 1) then
    return nil,"Нужна трасса формата GridCrew 1"
  end
  local width = number(raw.width,2,300) and raw.width or 14
  local function line(g) return gate(g,width) end
  local t={version=1,name=label(raw.name,"GridCrew"), level=label(raw.level,""), width=width,
    limit=number(raw.limit,5,300) and raw.limit or 60,
    route=list(raw.route,8192,vec), gates=list(raw.gates,256,line), grid=list(raw.grid,64,line),
    boxes=list(raw.boxes,64,line), pitLine=list(raw.pitLine,2048,vec),
    safety=list(raw.safety,8192,vec), pitIn=line(raw.pitIn),pitOut=line(raw.pitOut),
    restart=line(raw.restart),scBay=line(raw.scBay)}
  if not t.gates or (not draft and #t.gates<2) then return nil,"Поставьте старт и хотя бы одни контрольные ворота" end
  if not t.grid or not t.route or not t.safety or not t.pitLine or not t.boxes
    or (raw.scBay and not t.scBay) or (raw.restart and not t.restart) or (raw.pitIn and not t.pitIn) or (raw.pitOut and not t.pitOut) then return nil,"Проверьте координаты разметки" end
  if not draft and (raw.pitIn or raw.pitOut or #t.boxes>0) and not (t.pitIn and t.pitOut) then
    return nil,"Укажите въезд и выезд с пит-лейна"
  end
  if not draft and t.scBay and (not t.pitOut or dist2(t.scBay.pos,t.pitOut.pos)>100^2) then
    return nil,"Разместите стоянку SC в пределах 100 м от выезда с пит-лейна"
  end
  local teams={}
  for i,box in ipairs(t.boxes) do
    local team=raw.boxes[i].team
    if not number(team,1,99) or team%1~=0 or (not draft and teams[team]) then
      return nil,"У каждой команды должен быть один бокс с уникальным номером от 1 до 99"
    end
    teams[team],box.team=true,team
    for _,key in ipairs({"fuelStand","crewSpot","airStand"}) do
      local anchor=raw.boxes[i][key]
      if anchor then
        local position=vec(anchor)
        if not position or dist2(position,box.pos)>15^2 then
          return nil,"Разместите бригаду и оборудование в пределах 15 м от бокса"
        end
        box[key]=position
      end
    end
  end
  if draft then return t end
  for i,g in ipairs(t.gates) do
    if dist2(g.pos,t.gates[i%#t.gates+1].pos)<1 then return nil,"Разнесите соседние ворота" end
  end
  return t
end

-- Swept, forward-only crossing. A car can cross multiple gates in one network tick.
local function cross(g,a,b,width)
  local nx,ny=g.dir[1],g.dir[2]
  local p=g.pos
  local dx,dy=a[1]-p[1],a[2]-p[2]
  local s=dx*nx+dy*ny
  if s>=0 then return end
  local e=(b[1]-p[1])*nx+(b[2]-p[2])*ny
  if e<0 then return end
  local f=s/(s-e)
  if abs(a[3]+(b[3]-a[3])*f-p[3])>5 then return end
  if abs((dy+(b[2]-a[2])*f)*nx-(dx+(b[1]-a[1])*f)*ny)<=(width or g.width)/2 then
    return f
  end
end

-- Owners can anticipate the authoritative lane flag over a network round
-- trip using exactly the same directional gates as the server.
function M.pitCrossing(track,a,b)
  if not (a and b and track and track.pitIn and track.pitOut) or dist2(a,b)>35*35 then return end
  local enter,exit=cross(track.pitIn,a,b),cross(track.pitOut,a,b)
  if enter or exit then return enter~=nil and (not exit or enter>exit) end
end

-- Distance from the recorded road centreline, including elevation on bridges.
local function roadDistance(points,p,open)
  local best,where=math.huge,0
  local a=points[open and 1 or #points]
  for i,b in ipairs(points) do
    local x,y,z=b[1]-a[1],b[2]-a[2],b[3]-a[3]
    local u,v,w=p[1]-a[1],p[2]-a[2],p[3]-a[3]
    local f=max(0,min(1,(x*u+y*v+z*w)/max(1e-8,x*x+y*y+z*z)))
    u,v,w=u-f*x,v-f*y,w-f*z
    local r=u*u+v*v+w*w
    if r<best then best,where=r,open and max(0,i-2+f) or (i-2+f)%#points end
    a=b
  end
  return sqrt(best),where
end

-- A pit branch replaces only gates between pit entry and exit, never an
-- earlier missed checkpoint. Distances are projected once when loading a track.
local function pitBranch(tr)
  if not tr.pitIn then return end
  local pts=tr.route
  if #pts<3 then
    pts={}
    for i,g in ipairs(tr.gates) do pts[i]=g.pos end
  end
  local _,a=roadDistance(pts,tr.pitIn.pos)
  local _,b=roadDistance(pts,tr.pitOut.pos)
  local branch={skip={},tapers={}}
  local length=(b-a)%#pts
  for i,g in ipairs(tr.gates) do
    local _,where=roadDistance(pts,g.pos)
    local offset=(where-a)%#pts
    if offset>0 and offset<=length then branch.skip[i]=true end
  end
  if #tr.pitLine>=2 then
    _,branch.entry=roadDistance(tr.pitLine,tr.pitIn.pos,true)
    _,branch.exit=roadDistance(tr.pitLine,tr.pitOut.pos,true)
    -- A long entry or merge can already be well outside a normal gate.
    -- Project each timing line onto the recorded branch, keeping its real
    -- width and elevation there. Never open the intervening infield.
    for i,g in ipairs(tr.gates) do
      local nearest
      for j=2,#tr.pitLine do
        local u,v=tr.pitLine[j-1],tr.pitLine[j]
        local f=cross(g,u,v,600)
        if f then
          local along=j-2+f
          local limited=along>branch.entry and along<branch.exit
          if not limited or i==1 then
            local q={u[1]+(v[1]-u[1])*f,u[2]+(v[2]-u[2])*f,u[3]+(v[3]-u[3])*f}
            local r=dist2(g.pos,q)
            if not nearest or r<nearest then
              nearest=r
              branch.tapers[i]={pos=q,dir=g.dir,width=limited and max(tr.pitIn.width,tr.pitOut.width,tr.width+4)
                or tr.width+4,limited=limited}
            end
          end
        end
      end
    end
  end
  return branch
end

local function ownBox(self,d)
  if not self.track then return end
  for _,b in ipairs(self.track.boxes) do if b.team==d.team then return b end end
end

local function inBox(b,p)
  local x,y=p[1]-b.pos[1],p[2]-b.pos[2]
  return abs(x*b.dir[1]+y*b.dir[2])<=2.5 and abs(x*b.dir[2]-y*b.dir[1])<=min(2,b.width/2)
    and abs(p[3]-b.pos[3])<3
end

function M.new(service)
  return setmetatable({service=service,config=service.defaults("GT"),drivers={},occupied={},departing={},
    phase="lobby",flag="green",raceId=0,serial=0,trackVersion=0,logbook={},flagSeq=0},Engine)
end

local function driver(id,name,team,grid)
  return {id=id,name=name,team=team,grid=grid,status="active",
    lap=0,sector=1,sectors={},times={},penalty=0,stops=0,nextGate=1,inPit=false}
end

local function notify(d,msg,now)
  d.notice,d.noticeUntil=msg,now+7
end

local function warn(self,d,msg,now,code,delay)
  stewards.warn(self,d,msg,now,code,delay)
end

local function release(self,d,msg,now)
  if self.occupied[d.team]==d.id then
    self.occupied[d.team]=nil
    self.vacated=self.vacated or {}
    self.vacated[d.team]=now
  end
  d.lastApproach=nil
  if d.pit and not d.pit.preview and msg then
    d.pitResult={id=d.pit.id,ok=false,message=msg}
    notify(d,msg,now)
  end
  if d.pit then self.serial=self.serial+1 end
  d.pit,d.waiting,d.stillSince,d.resetUsed,d.report=nil,nil,nil,nil,nil
end

local function finishDriver(self,d,now)
  if d.status~="active" then return end
  release(self,d,"Обслуживание прервано финишем",now)
  d.status,d.finishedAt="finished",now
  if self.phase=="race" and d.stops<self.config.mandatory then
    warn(self,d,"Пропущен обязательный пит-стоп",now,"mandatory")
  end
  stewards.finish(self,d,now)
end

local function setFlag(self,flag,now,automatic)
  local old=self.flag
  self.flag,self.flagAt,self.automatic=flag,now,automatic==true
  self.flagSeq=self.flagSeq+1
  neutral.change(self,old,now)
  if flag=="green" then
    self.suppressUntil=now+5
  elseif flag=="red" then
    self.redAt=self.redAt or now
    for _,d in pairs(self.drivers) do stewards.pause(d) end
  end
  if self.flag~="red" and self.redAt then
    local paused=now-self.redAt
    if self.endsAt then self.endsAt=self.endsAt+paused end
    if self.startAt then self.startAt=self.startAt+paused end
    for _,d in pairs(self.drivers) do
      if d.lapStart then d.lapStart,d.splitAt=d.lapStart+paused,d.splitAt+paused end
      d.prev=nil
    end
    self.redAt=nil
  end
end

local function finish(self,now)
  for _,d in pairs(self.drivers) do finishDriver(self,d,now) end
  self.phase,self.endedAt,self.rollingStart="finished",now,nil
  if self.flag~="checkered" then setFlag(self,"checkered",now) end
end

local function start(self,phase,now)
  local active={}
  for _,d in pairs(self.drivers) do
    if not d.disconnected then active[#active+1]=d end
  end
  if phase=="race" and #active==0 then return false,"Нет зарегистрированных пилотов" end
  if phase=="race" and #self.track.grid>0 and #self.track.grid<#active then
    return false,"Не хватает стартовых мест"
  end
  if phase=="race" and self.config.mandatory>0 then
    for _,d in ipairs(active) do
      if not ownBox(self,d) then return false,"Нет бокса команды "..d.team end
    end
  end
  local useQual=self.session=="qualifying" and phase=="race"
  table.sort(active,function(a,b)
    if useQual and a.best~=b.best then return (a.best or math.huge)<(b.best or math.huge) end
    return a.grid<b.grid
  end)
  if phase=="race" then
    for i=#active,1,-1 do
      if active[i].drop then
        local d=table.remove(active,i)
        table.insert(active,min(#active+1,i+d.drop),d)
      end
    end
  end
  self.logbook,self.raisedInLobby={},nil
  self.phase,self.session,self.raceId=phase,phase,self.raceId+1
  self.startAt=now+(phase=="race" and 5 or 0)
  self.rollingStart=phase=="race" and self.config.rolling or false
  local minutes=(phase=="race" and self.config.minutes) or self.config[phase] or 0
  self.endsAt=minutes>0 and self.startAt+60*minutes or nil
  self.redAt,self.endedAt,self.checkeredAt,self.drivers,self.occupied=nil,nil,nil,{},{}
  self.departing,self.vacated={},nil
  setFlag(self,"green",now)
  for i,d in ipairs(active) do
    local fresh=driver(d.id,d.name,d.team,i)
    fresh.order,fresh.fit,fresh.burstMask=d.order,d.fit,d.burstMask
    if phase~="race" then fresh.drop=d.drop end
    self.drivers[d.id]=fresh
  end
  return true
end

local function makePlan(self,d,now,preview)
  self.serial=self.serial+1
  local id=self.raceId.."-"..self.serial
  local cue=not preview and d.pit and d.pit.preview and d.pit.start or now
  if self.vacated then cue=max(cue,self.vacated[d.team] or cue) end
  -- The outer pair must round the bumpers if the driver books in the
  -- stall. An early booking already supplied the crew with this time.
  local lead=not preview and max(0,(d.order.tires and 3 or 1.66)-(now-cue)) or 0
  d.pit=self.service.plan(self.config,d.order,now,id,lead)
  d.pit.cue=cue
  d.pit.preview=preview
  d.pit.before=d.fit
  if not preview then
    -- The remote car may still be catching up with the owner at this point.
    -- The tyre rack needs one common stop reference, even for a late join.
    if d.order.tires and d.pitAnchor then
      d.pit.stopXY={d.pitAnchor[1],d.pitAnchor[2]}
    end
    self.occupied[d.team]=d.id
    d.waiting,d.order,d.pitResult=nil,nil,nil
  end
end

local function preview(self,d,now)
  if d.inPit and d.order and not d.pit and not stewards.separate(d) and ownBox(self,d) then makePlan(self,d,now,true) end
end

-- Only the owner can acknowledge a wheel and only after its tightening
-- window. A cancelled stop can have completed wheels without earning a stop.
-- Replace the table instead of mutating the snapshot of the old set.
local function fitted(d,mask,now)
  if not number(mask,0,15) or mask%1~=0 then return false end
  local fit,applied,burst={},0,d.burstMask or 0
  for i=1,4 do fit[i]=d.fit and d.fit[i] or '' end
  for _,w in ipairs(d.pit.wheels) do
    local bit=2^(w.index-1)
    if math.floor(mask/bit)%2==1 and now>=(w.fitAt or w.finish)-.15 then
      fit[w.index]=d.pit.order.compound
      applied=applied+bit
      if math.floor(burst/bit)%2==1 then burst=burst-bit end
    end
  end
  if applied~=mask then return false end
  if mask>0 then
    d.fit=fit
    d.burstMask=burst>0 and burst or nil
  end
  return true
end

local function confirm(self,d,now)
  local report=d.report
  d.pitResult=report
  if report.ok then
    d.stops=d.stops+1
    self.departing[d.team]=d.id
  end
  release(self,d,nil,now)
  notify(d,report.message,now)
end

function Engine:command(id,name,p,now,isAdmin)
  p=p or {}
  if type(p)~="table" or type(id)~="string" then return false,"Неверный формат команды" end
  local d=self.drivers[id]
  if name=="choose" then return neutral.choose(self,d,p.lane) end
  if name=="join" then
    if id==self.sc then return false,"Машина безопасности не участвует в зачёте" end
    if self.phase=="race" then return false,"Регистрация закрыта до конца гонки" end
    if not number(p.team,1,99) or p.team%1~=0 then return false,"Номер команды от 1 до 99" end
    if d and d.pit then return false,"Сначала завершите обслуживание" end
    -- Preserve DNF rows for results until registration resumes. BeamMP may
    -- reuse both IDs, and a disconnected slot must never own the next entry.
    local count,grid,slots=0,1,{}
    for key,v in pairs(self.drivers) do
      if v.disconnected then self.drivers[key]=nil
      else count,slots[v.grid]=count+1,true end
    end
    d=self.drivers[id]
    while slots[grid] do grid=grid+1 end
    if not d and count>=12 then return false,"В заезде уже 12 пилотов" end
    if not d then d=driver(id,label(p.name,id),p.team,grid) self.drivers[id]=d end
    if d.team~=p.team then d.order=nil end
    d.team,d.name=p.team,label(p.name,d.name)
    return true
  elseif name=="leave" then
    if not d or d.disconnected then return false,"Нет активной заявки" end
    if self.phase~="lobby" and self.phase~="practice" then return false,"Сменить машину можно до квалификации" end
    if d.pit and not d.pit.preview then return false,"Сначала прервите обслуживание" end
    self:remove(id,now)
    return true
  elseif name=="burst" then
    -- This is only an owner's display state. It cannot change the car,
    -- fitted compounds, elapsed service, penalties or pit-stop credit.
    if not d or d.disconnected or d.status~="active" or p.raceId~=self.raceId or
        not number(p.mask,0,15) or p.mask%1~=0 then return false,"Неверное состояние шин" end
    d.burstMask=p.mask>0 and p.mask or nil
    return true
  elseif name=="order" or name=="report" or name=="abort" then
    if not d or d.status~="active" then return false,"Зарегистрируйтесь в заезде" end
    if name=="order" then
      if d.pit and not d.pit.preview then return false,"Идёт обслуживание" end
      local order,err
      if not p.cancel then
        if not ownBox(self,d) then return false,"Нет бокса для вашей команды" end
        order,err=self.service.order(self.config,p)
        if not order then return false,err end
      end
      release(self,d,nil,now)
      d.order=order
      preview(self,d,now)
      return true
    end
    if not d.pit or d.pit.preview or (p.pitId and p.pitId~=d.pit.id) then
      return false,"Нет такого пит-стопа"
    end
    if name=="abort" then
      release(self,d,"Пит-стоп прерван",now)
      return true
    end
    if p.pitId~=d.pit.id then return false,"Неверный отчёт" end
    if p.partial==true then
      if not fitted(d,p.fitted,now) then return false,"Проверьте этап замены колёс" end
      return true
    end
    if type(p.ok)~="boolean" then return false,"Неверный отчёт" end
    if p.ok and now<d.pit.finish-0.5 then return false,"Обслуживание ещё не закончено" end
    local mask=p.fitted
    if p.ok and d.pit.order.tires then
      local selected=d.pit.order.wheelMask or 15
      if mask~=nil and mask~=selected then return false,"Установлены не все заказанные колёса" end
      mask=selected
    end
    if mask and not fitted(d,mask,now) then return false,"Неверные данные о колёсах" end
    d.report={id=p.pitId,ok=p.ok,message=label(p.message,p.ok and "Готово" or "Ошибка обслуживания")}
    if not p.ok or now>=d.pit.finish then confirm(self,d,now) end
    return true
  end
  if not isAdmin then return false,"Нужны права организатора" end
  if name=="track" then
    if self.phase=="race" then return false,"Для смены трассы завершите гонку" end
    local t,err=M.validateTrack(p)
    if not t then return false,err end
    self.track,self.trackVersion,self.branch=t,self.trackVersion+1,pitBranch(t)
    neutral.setup(self)
    return start(self,"lobby",now)
  elseif name=="config" then
    if self.phase=="race" then return false,"Настройки гонки зафиксированы" end
    for _,v in pairs(self.drivers) do
      if v.pit and not v.pit.preview then return false,"Дождитесь конца обслуживания" end
    end
    self.config=self.service.config(self.config,p)
    for _,v in pairs(self.drivers) do
      if v.order then
        v.order=self.service.order(self.config,v.order)
        release(self,v,nil,now)
        preview(self,v,now)
      end
    end
    return true
  elseif name=="session" then
    if p.phase=="finished" then finish(self,now) return true end
    if p.phase~="practice" and p.phase~="qualifying" and p.phase~="race" then
      return false,"Неизвестный тип сессии"
    end
    if not self.track then return false,"Сначала выберите трассу" end
    return start(self,p.phase,now)
  elseif name=="flag" then
    if not flags[p.flag] then return false,"Неизвестный флаг" end
    if p.flag=="black" or p.flag=="blue" then
      local target=self.drivers[p.target]
      if not target then return false,"Выберите пилота" end
      if p.flag=="black" then
        local ok,err=stewards.decide(self,target,{kind="black",caseId=p.caseId},now)
        if ok then release(self,target,"Дисквалификация",now) end
        return ok,err
      else target.blueAt,target.blueUntil=now,now+15 end
    elseif p.flag=="checkered" then finish(self,now)
    elseif p.flag=="green" and self.flag=="SC" then return neutral.restart(self,now,true)
    elseif p.flag=="SC" and self.flag=="SC" then return false,"SC уже на трассе"
    elseif p.flag=="SC" and (self.phase=="lobby" or self.phase=="finished" or self.rollingStart
        or self.startAt and now<self.startAt) then return false,"Дождитесь старта сессии"
    else
      if self.phase=="lobby" then self.raisedInLobby=true end
      setFlag(self,p.flag,now)
    end
    return true
  elseif name=="penalty" then
    local target=self.drivers[p.target]
    local ok,err=stewards.decide(self,target,p,now)
    if ok and target.status=="dsq" then release(self,target,"Дисквалификация",now) end
    if ok and not stewards.separate(target) then preview(self,target,now) end
    return ok,err
  elseif name=="control" then
    return neutral.control(self,p,now)
  elseif name=="restart" then
    if self.flag=="SC" or self.flag=="VSC" then return neutral.restart(self,now,p.force==true) end
    if self.phase~="race" or self.flag=="green" then return false,"Рестарт доступен при остановке гонки" end
    setFlag(self,"yellow",now)
    self.restarting=true
    return true
  elseif name=="sc" then
    local ok,err=neutral.report(self,p,now)
    if ok and p.failed and self.flag=="SC" then setFlag(self,"VSC",now) end
    return ok,err
  end
  return false,"Неизвестная команда"
end

local function loseLap(d)
  d.nextGate,d.lapStart,d.splitAt,d.sector,d.invalid=1,nil,nil,1,nil
  d.sectors,d.cut={},nil
  d.progress,d.lastCrossing=nil,nil
end

function Engine:warn(id,msg,t,code)
  warn(self,self.drivers[id],msg,t,code)
end

function Engine:reset(id,now)
  local d=self.drivers[id]
  if not d or d.status~="active" then return end
  d.prev,d.stopped,d.movingSince,d.braking=nil,nil,nil,nil
  if self.phase=="race" and now<self.startAt-2.5 then d.anchor=nil return end
  local pit=d.pit
  if pit and not pit.preview and pit.order.repair=="full" and not d.resetUsed
     and now>=pit.repairEnd-0.8 and now<=pit.repairEnd+2 then
    d.resetUsed=true
    return
  end
  release(self,d,"Пит-стоп прерван сбросом",now)
  d.inPit,d.speeding,d.speedSince,d.enteredAt=false,nil,nil,nil
  d.road,d.roadHint,d.passWatch,d.reference,d.delta=nil,nil,nil,nil,nil
  stewards.reset(d)
  loseLap(d)
  if self.phase=="race" then
    warn(self,d,"Запрещённый сброс",now,"reset")
  end
end

function Engine:remove(id,now)
  if id==self.sc then
    neutral.remove(self)
    if self.flag=="SC" then setFlag(self,"VSC",now) end
  end
  local d=self.drivers[id]
  if not d then return end
  release(self,d,"Пилот вышел",now)
  if self.phase=="race" or self.phase=="finished" then
    if d.status=="active" then d.status="dnf" end
    d.disconnected=true
  else self.drivers[id]=nil end
end

-- Pre-stage a booked team before the entry gate. Check the projected
-- crossing as well as range so driving past on a parallel straight does
-- not summon a crew. The approach never changes lane or penalty state.
local function approaching(g,d,p,speed)
  if not g or not d.prev or speed<1 or abs(p[3]-g.pos[3])>7 then return false end
  local dx,dy=p[1]-g.pos[1],p[2]-g.pos[2]
  local vx,vy=p[1]-d.prev[1],p[2]-d.prev[2]
  local nx,ny=g.dir[1],g.dir[2]
  local left=-(dx*nx+dy*ny)
  if left<0 or left>min(96,max(18,speed*4.2)) then return false end
  local along=vx*nx+vy*ny
  if along<.001 or along*along<(vx*vx+vy*vy)*.32 then return false end
  local across=dx*ny-dy*nx
  return abs(across)<g.width*.5+left*.54 and
    abs(across+(vx*ny-vy*nx)*left/along)<=g.width*.5+min(4,left*.12)
end
local function pitTick(self,d,p,speed,now)
  -- Practice can start at the pit-lane spawn rather than before the entry gate.
  if self.phase~="race" and self.track.pitIn and not d.inPit and not d.lapStart and speed<0.5 then
    -- BeamMP can place several entrants at one common pit-lane spawn.
    for _,box in ipairs(self.track.boxes) do
      if inBox(box,p) then d.inPit=true; d.offSince=nil; break end
    end
    if not d.inPit and self.branch.entry then
      local dist,where=roadDistance(self.track.pitLine,p,true)
      if dist<=min(6,self.track.width/2) and where>=self.branch.entry and where<=self.branch.exit then
        local main=#self.track.route>=3 and roadDistance(self.track.route,p) or math.huge
        if main>dist then d.inPit=true; d.offSince=nil end
      end
    end
  end
  if not d.inPit then
    local separate=d.sanction and d.sanction.kind~="hold" and self.flag=="green" and not d.noPass
    if separate and d.pit and d.pit.preview then release(self,d,nil,now) end
    if d.order and not separate and ownBox(self,d) then
      if approaching(self.track.pitIn,d,p,speed) then
        d.lastApproach=now
        if not d.pit then makePlan(self,d,now,true) end
      elseif d.pit and d.pit.preview and now-(d.lastApproach or d.pit.start)>1.65 then
        release(self,d,nil,now)
      end
    end
    return
  end
  -- Safe teleport and first vehicle sync can have a non-physical single
  -- frame velocity. Require a sustained excess in the timed lane.
  if speed*3.6>self.track.limit+2 then
    d.speedSince=d.speedSince or d.enteredAt or now
    if not d.speeding and now-d.speedSince>=.16 then
      d.speeding=true
      warn(self,d,string.format("Пит-лейн · %.0f / %.0f км/ч",speed*3.6,self.track.limit),now,"speed")
    end
  else d.speedSince=nil end
  d.enteredAt=nil
  local box=ownBox(self,d)
  local stopped=box and speed<0.5 and inBox(box,p)
  local free=not (self.occupied[d.team] or self.departing[d.team] or self.holding[d.team])
  if stewards.stop(self,d,now,speed,stopped,free or self.holding[d.team]==d.id) then
    if d.sanction and d.sanction.untilAt then self.holding[d.team]=d.id end
    return
  end
  if not box then return end
  if d.pit and not d.pit.preview then
    -- Jack travel and suspension rebound are vertical. While a service is
    -- active, use lateral displacement from the actual stop, also in BeamMP.
    if self.config.lift and d.pit.tireEnd and inBox(box,p) then
      local a=d.pitAnchor or p
      stopped=(p[1]-a[1])^2+(p[2]-a[2])^2<0.35^2 and abs(p[3]-a[3])<0.35 and speed<1.6
    end
    if d.report and now>=d.pit.finish then confirm(self,d,now)
    elseif now>d.pit.finish+5 then release(self,d,"Нет подтверждения обслуживания",now)
    elseif not stopped and now<d.pit.finish then
      release(self,d,"Машина покинула бокс",now)
    end
  elseif d.order then
    preview(self,d,now)
    -- Show the queue before the second driver would have to enter the
    -- occupied space. Time stopped outside the marks never counts.
    local blocker=self.occupied[d.team] or self.departing[d.team] or self.holding[d.team]
    local queued=d.waiting
    d.waiting=blocker and blocker~=d.id and true or nil
    if queued and not d.waiting and d.pit and d.pit.preview then makePlan(self,d,now,true) end
    if not stopped then d.stillSince=nil return end
    d.stillSince=d.stillSince or now
    if not d.waiting and now-d.stillSince>=0.5 then d.pitAnchor=p; makePlan(self,d,now,false) end
  end
end

-- Keep an index for each split on the current/recent laps. Rivals' gaps are
-- compared at the same timing line, not by subtracting unrelated lap times.
local function checkpoint(self,d,index,at)
  local gates=self.track.gates
  if index~=d.nextGate then
    if not d.lapStart then return end
    if not d.cut then warn(self,d,"Пропуск ворот",at,"gate") end
    d.cut,d.invalid=true,true
    if index~=1 then return end
    loseLap(d)
  end
  if index==1 then
    if d.lapStart then
      stewards.line(self,d,at)
      local elapsed=at-d.lapStart
      d.sectors[d.sector]=at-d.splitAt
      d.lastSectors,d.lastValid=d.sectors,not d.invalid
      d.last=elapsed
      if not d.invalid then stewards.lap(d,elapsed) end
      if not d.invalid or self.phase=="race" then d.lap=d.lap+1 end
      if self.phase=="race" then
        local timeUp=self.endsAt and at>=self.endsAt
        if timeUp then
          for _,other in pairs(self.drivers) do
            if other~=d and other.status=="active" and other.lap>=d.lap then timeUp=false break end
          end
        end
        if self.checkeredAt or timeUp
          or (not self.endsAt and d.lap>=self.config.laps) then
          self.checkeredAt=self.checkeredAt or at
          if self.flag~="checkered" then setFlag(self,"checkered",at) end
          finishDriver(self,d,at)
        end
      end
    end
    local start=at
    if self.phase=="race" and d.lap==0 and not d.invalid and not self.config.rolling and not d.rearmed then
      start=self.startAt
    end
    d.lapStart,d.splitAt,d.sector,d.sectors=start,start,1,{}
    d.invalid,d.cut,d.rearmed=nil,nil,true
  elseif gates[index].sector then
    d.sectors[d.sector]=at-d.splitAt
    d.sector,d.splitAt=d.sector+1,at
  end
  d.nextGate=index%#gates+1
  d.progress=d.lap*#gates+index
  d.times[d.progress]=at
  d.times[d.progress-2*#gates]=nil
  d.lastCrossing=at
end

local function leader(self)
  local first
  for _,d in pairs(self.drivers) do
    if d.status=="active" and (not first or (d.progress or 0)>(first.progress or 0)
      or ((d.progress or 0)==(first.progress or 0) and (d.lastCrossing or d.grid)<(first.lastCrossing or first.grid))) then
      first=d
    end
  end
  return first
end

local function jumpStart(self,d,now)
  if not d.jumped then
    d.jumped=true
    warn(self,d,"Фальстарт",now,"jump")
  end
end

local function passPitGates(self,d,at,exit)
  local skip=self.branch.skip
  if not d.lapStart and d.nextGate==1 and not skip[1] then return end
  for _=1,#self.track.gates do
    if not skip[d.nextGate] or d.status~="active" then break end
    if not exit and d.nextGate==1 then break end
    checkpoint(self,d,d.nextGate,at)
  end
end

local function crossing(self,e)
  local d,at=e.driver,e.time
  if d.status~="active" then return end
  if e.kind=="enter" then
    if not d.inPit then
      d.inPit,d.enteredAt=true,at
      neutral.enter(self,d,at)
      stewards.enter(self,d,at)
      if stewards.separate(d) and d.pit and d.pit.preview then release(self,d,nil,at) end
      preview(self,d,at)
    end
    return
  elseif e.kind=="exit" then
    if self.flag~="red" and at>=self.startAt and not self.rollingStart then
      if d.inPit or not d.lapStart then passPitGates(self,d,at,true) end
    end
    if d.inPit then
      neutral.exit(self,d,at)
      stewards.exit(self,d,at)
      release(self,d,"Выезд до завершения обслуживания",at)
      d.inPit,d.speeding,d.enteredAt,d.speedSince=false,nil,nil,nil
    end
    return
  end
  if self.flag=="red" then return end
  if e.inLane and not d.inPit then return end
  if self.phase=="race" and at<self.startAt then
    if e.index==1 then
      jumpStart(self,d,at)
      if not self.rollingStart and not d.lapStart then checkpoint(self,d,1,self.startAt) end
    end
    return
  end
  local restartLine=e.kind=="restart" or (e.index==1 and not self.track.restart)
  if neutral.cross(self,d,e.kind,e.index,at) then
    setFlag(self,"green",at)
    neutral.released(self,d,at)
  elseif (self.rollingStart or self.restarting and self.flag~="SC") and restartLine and leader(self)==d then
    if self.rollingStart then
      if self.endsAt then self.endsAt=self.endsAt+at-self.startAt end
      self.startAt,self.rollingStart=at,false
    end
    setFlag(self,"green",at)
  end
  if e.kind~="gate" then return end
  if self.rollingStart then
    if e.index==1 and not self.track.restart then jumpStart(self,d,at) end
    return
  end
  if d.inPit then
    if e.index~=1 then return end
    passPitGates(self,d,at,false)
  end
  checkpoint(self,d,e.index,at)
end

local function collectCrossings(self,d,p,now,events)
  local a,t=d.prev,d.prevAt
  if not a or now<=t or now-t>1.5 then return end
  if self.phase=="race" and t<self.startAt-2.5 then return end
  -- Teleports must not sweep an entire track in a single position update.
  if dist2(a,p)>(12+180*(now-t))^2 then
    self:reset(d.id,now)
    return
  end
  local function event(g,kind,index,allowPit)
    local f=cross(g,a,p)
    local lane=false
    local alt=index and self.branch and self.branch.tapers[index]
    if not f and alt then
      f=cross(alt,a,p)
      lane=alt.limited
    elseif not f and allowPit then
      -- Legacy tracks can have entry/exit marks but no pit centreline.
      f=cross(g,a,p,max(g.width,150))
      lane=true
    end
    if f then
      events[#events+1]={driver=d,time=t+(now-t)*f,kind=kind,index=index,inLane=lane}
    end
  end
  local tr=self.track
  if tr.pitIn then event(tr.pitIn,"enter") event(tr.pitOut,"exit") end
  if tr.restart then event(tr.restart,"restart") end
  for i,g in ipairs(tr.gates) do event(g,"gate",i,i==1 and tr.pitIn~=nil) end
end

local function observe(self,d,p,speed,now)
  -- Give drivers time to brake, then open a review once per continuous
  -- excess. The same warning policy applies in solo and multiplayer.
  if self.flag=="VSC" and self.config.series~="F1" and not d.inPit and now-self.flagAt>=4 and speed*3.6>82 then
    d.overPace=d.overPace or now
    if now-d.overPace>=1 and not d.pacePenalty then
      warn(self,d,self.config.series=="GT" and "Превышение 80 км/ч под FCY" or "Превышение 80 км/ч под VSC",now,"vsc")
      d.pacePenalty=true
    end
  else d.overPace,d.pacePenalty=nil,nil end
  if self.flag=="red" and not d.inPit and now-self.flagAt>=6 and speed>12 then
    warn(self,d,"Движение под красным флагом",now,"red",20)
  end
  if d.inPit or self.flag=="red" or (self.phase=="race" and (now<self.startAt or self.rollingStart)) then
    d.offSince,d.stopped,d.braking,d.incidentUntil=nil,nil,nil,nil
    return
  end
  if not d.checkedAt or now-d.checkedAt>=0.2 then
    d.checkedAt=now
    d.distance=#self.track.route>=3 and roadDistance(self.track.route,p) or 0
    local off=d.distance>self.track.width/2+2
    -- Entry and exit tapers are legal even outside the speed-limited section.
    if off and self.branch and self.branch.entry then
      local lateral,where=roadDistance(self.track.pitLine,p,true)
      if lateral<self.track.width/2+2 and (where<=self.branch.entry or where>=self.branch.exit) then
        off=false
      end
    end
    if off then
      d.offSince=d.offSince or now
      if now-d.offSince>1 and not d.limitWarned then
        warn(self,d,"Выход за границы трассы",now,"limits")
        d.limitWarned=true
      end
    else d.offSince,d.limitWarned=nil,nil end
  end
  if speed>4 then d.hasRun=true end
  if not d.hasRun or (d.distance or 0)>self.track.width/2 then
    d.stopped,d.braking=nil,nil
    return
  end
  if d.prevAt and d.prev and now-d.prevAt>0 and now-d.prevAt<=.36
      and d.speed and d.speed<145 and d.speed-speed>max(9,32*(now-d.prevAt))
      and dist2(p,d.prev)<(3+d.speed*(now-d.prevAt)*1.5)^2 then
    d.impact=now
  end
  if not d.braking or now-d.braking.time>0.4 or speed>d.braking.speed then
    d.braking={speed=speed,time=now}
  elseif d.braking.speed-speed>18 and speed<10 then
    d.incidentUntil=now+7
  end
  if speed<1 then d.stopped=d.stopped or now else d.stopped=nil end
end

local function autoFlags(self,samples,now)
  -- Evaluate only after all fresh samples have arrived. Neither packet
  -- order nor the pilot who lost more speed identifies a culprit.
  for _,d in pairs(self.drivers) do
    if d.impact==now and d.prev and d.status=="active" and not d.inPit then
      local nearest,range=nil,5.6^2
      for _,o in pairs(self.drivers) do
        if d~=o and o.status=="active" and not o.inPit and o.prev and now-o.prevAt<.2 and abs(o.prev[3]-d.prev[3])<1.6 then
          local gap=dist2(o.prev,d.prev)
          if gap<range then nearest,range=o,gap end
        end
      end
      if nearest then stewards.contact(self,d,nearest,now) end
    end
  end
  local change,driver=neutral.update(self,samples,now)
  if change then
    setFlag(self,change,now)
    if driver then neutral.released(self,driver,now) end
    return
  end
  if self.flag=="SC" then return end
  if self.restarting or self.rollingStart or now<(self.suppressUntil or 0)
    or (self.flag~="green" and not self.automatic) or self.flag=="VSC" then return end
  local stopped,alert={},false
  for _,d in pairs(self.drivers) do
    if d.status=="active" and d.prev and not d.inPit then
      if d.incidentUntil and d.incidentUntil>now then alert=true end
      if d.stopped and now-d.stopped>=3 then
        for _,other in ipairs(stopped) do
          if dist2(d.prev,other.prev)<225 then
            if self.phase=="race" and now-max(d.stopped,other.stopped)>8 then
              setFlag(self,"SC",now,true)
            elseif self.flag~="doubleYellow" then setFlag(self,"doubleYellow",now,true) end
            return
          end
        end
        stopped[#stopped+1]=d
        alert=true
      end
    end
  end
  if alert then
    if self.flag~="yellow" then setFlag(self,"yellow",now,true) end
  elseif self.automatic and now-self.flagAt>=3 then setFlag(self,"green",now) end
end

local function eventOrder(a,b)
  if a.time~=b.time then return a.time<b.time end
  if a.kind~=b.kind then return a.kind=="restart" or (b.kind~="restart" and a.kind<b.kind) end
  return a.driver.grid<b.driver.grid
end

function Engine:tick(now,samples)
  if self.phase=="lobby" or self.phase=="finished" or not self.track then return end
  samples=samples or {}
  local events,updates={},{}
  self.holding={}
  for id,d in pairs(self.drivers) do
    if d.sanction and d.prevAt and now-d.prevAt>1.5 then
      stewards.pause(d)
      stewards.reset(d)
    end
    if d.sanction and d.sanction.untilAt and d.status=="active" and d.inPit then self.holding[d.team]=id end
    local s=samples[id]
    local p=s and vec(s.pos)
    if d.status=="active" and p and number(s.speed,0,5000) then
      if self.phase=="race" and now>=self.startAt-2.5 and now<self.startAt and not self.config.rolling then
        d.anchor=d.anchor or p
        if dist2(d.anchor,p)>1 then jumpStart(self,d,now) end
      end
      collectCrossings(self,d,p,now,events)
      updates[#updates+1]={driver=d,p=p,speed=s.speed}
    elseif d.prevAt and now-d.prevAt>1.5 then
      d.prev,d.stopped,d.stillSince,d.braking=nil,nil,nil,nil
      d.road,d.roadHint,d.passWatch,d.speedSince=nil,nil,nil,nil
      stewards.reset(d)
      if d.pit then release(self,d,"Нет данных о положении машины",now) end
    end
  end
  -- Confirmation releases the brakes, but the car can still be parked
  -- between the pit boards. The next crew must wait until it pulls clear.
  for team,id in pairs(self.departing) do
    local d=self.drivers[id]
    local p=samples[id] and vec(samples[id].pos)
    local box=d and ownBox(self,d)
    if not d or d.disconnected or d.team~=team or not box or d.status~="active"
        or p and dist2(p,box.pos)>5.5^2 or not p and (not d.prevAt or now-d.prevAt>1.5) then
      self.departing[team]=nil
      self.vacated[team]=now
    end
  end
  table.sort(events,eventOrder)
  for _,event in ipairs(events) do crossing(self,event) end
  table.sort(updates,function(a,b)
    local x,y=a.driver,b.driver
    if x.stillSince~=y.stillSince then return (x.stillSince or math.huge)<(y.stillSince or math.huge) end
    return x.grid<y.grid
  end)
  for _,u in ipairs(updates) do
    local d=u.driver
    if d.status=="active" then
      pitTick(self,d,u.p,u.speed,now)
      observe(self,d,u.p,u.speed,now)
      d.prev,d.prevAt,d.speed=u.p,now,u.speed
    end
  end
  if self.phase=="race" then
    local any=false
    for _,d in pairs(self.drivers) do
      if d.status=="active" then
        if self.checkeredAt and now-self.checkeredAt>180 then
          d.status="dnf"
          release(self,d,"Истекло время финиша",now)
        else any=true end
      end
    end
    if not any then finish(self,now) return end
  elseif self.endsAt and now>=self.endsAt and self.flag~="red" then finish(self,now) return end
  autoFlags(self,samples,now)
end

local function rank(a,b,race)
  local status={finished=1,active=2,dnf=3,dsq=4}
  if a.status~=b.status then return status[a.status]<status[b.status] end
  if not race then
    if a.best~=b.best then return (a.best or math.huge)<(b.best or math.huge) end
  elseif a.lap~=b.lap then return a.lap>b.lap
  elseif a.finishedAt and b.finishedAt then
    if a.finishedAt==b.finishedAt and (a.progress or 0)~=(b.progress or 0) then
      return (a.progress or 0)>(b.progress or 0)
    end
    local ta,tb=a.finishedAt+a.penalty,b.finishedAt+b.penalty
    if ta~=tb then return ta<tb end
  elseif a.progress~=b.progress then return (a.progress or 0)>(b.progress or 0)
  elseif a.lastCrossing~=b.lastCrossing then return (a.lastCrossing or 0)<(b.lastCrossing or 0) end
  return a.grid<b.grid
end

function Engine:snapshot(now)
  local s={now=now,phase=self.phase,session=self.session,flag=self.flag,config=self.config,
    startAt=self.startAt,endsAt=self.endsAt,endedAt=self.endedAt,raceId=self.raceId,
    trackVersion=self.trackVersion,rollingStart=self.rollingStart,restarting=self.restarting,
    flagAt=self.flagAt,flagSeq=self.flagSeq,raisedInLobby=self.raisedInLobby,automatic=self.automatic,vscEnd=self.vscEnd,
    control=self.control,logbook=self.logbook,
    sc=self.sc,scPending=self.scPending,redAt=self.redAt,drivers={},teams={}}
  local rows,teams={},{}
  for _,d in pairs(self.drivers) do rows[#rows+1]=d end
  local race=self.session=="race"
  table.sort(rows,function(a,b) return rank(a,b,race) end)
  local first=rows[1]
  for i,d in ipairs(rows) do
    local gap=0
    if race and i>1 and d.progress then
      local reference=first.times[d.progress]
      if reference then gap=max(0,d.lastCrossing-reference+d.penalty-first.penalty) end
    elseif d.best and first.best then gap=d.best-first.best end
    local points=race and d.status~="dsq" and d.status~="dnf" and scores[i] or 0
    local flag=self.flag
    if d.status=="dsq" then flag="black"
    elseif d.status=="finished" then flag="checkered"
    elseif flag=="green" and not self.rollingStart then
      if d.noPass and self.config.series~="NASCAR" then flag="yellow"
      elseif (d.blueUntil or 0)>now or (d.autoBlue or 0)>now then flag="blue"
      elseif self.config.series=="NASCAR" and self.phase=="race" and d.lapStart and not self.endsAt
        and d.lap==self.config.laps-1 then flag="white" end
    end
    local elapsed=d.finishedAt and self.startAt and d.finishedAt-self.startAt+d.penalty or nil
    local behind=first.progress and d.progress and
      math.floor((first.progress-d.progress)/#self.track.gates) or first.lap-d.lap
    s.drivers[i]={id=d.id,name=d.name,team=d.team,grid=d.grid,position=i,lap=d.lap,sector=d.sector,
      sectors=d.sectors,lastSectors=d.lastSectors,lastValid=d.lastValid,best=d.best,last=d.last,
      gap=gap,gapLaps=max(0,behind),penalty=d.penalty,points=points,time=elapsed,
      inPit=d.inPit,fit=d.fit,burstMask=d.burstMask,flag=flag,pit=d.pit,order=d.order,pitResult=d.pitResult,waiting=d.waiting,
      status=d.status,disconnected=d.disconnected,nextGate=d.nextGate,lapStart=d.lapStart,stops=d.stops,invalid=d.invalid,
      blueAt=d.blueAt,delta=d.delta,follow=d.follow,noPass=d.noPass,wave=d.wave~=nil or nil,drop=d.drop,
      sanction=d.sanction,warnings=d.warnings,ruling=d.ruling and now-d.ruling.at<=9 and d.ruling or nil,
      notice=d.noticeUntil and now<=d.noticeUntil and d.notice or nil}
    if not teams[d.team] then
      teams[d.team]={team=d.team,drivers=0,lap=0,points=0,bestPosition=i}
      s.teams[#s.teams+1]=teams[d.team]
    end
    local t=teams[d.team]
    t.drivers,t.lap,t.points=t.drivers+1,t.lap+d.lap,t.points+points
  end
  table.sort(s.teams,function(a,b)
    if a.points~=b.points then return a.points>b.points end
    return a.bestPosition<b.bestPosition
  end)
  for i,t in ipairs(s.teams) do t.position=i end
  return s
end

return M
