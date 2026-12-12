-- Measurement and adjudication are deliberately separate. A telemetry
-- packet can open a case. Only the steward command can impose a sanction.
local M={}
local min,max=math.min,math.max
local function message(d,text,t,kind)
  d.notice,d.noticeUntil=text,t+8
  d.ruling={text=text,at=t,kind=kind}
end

local function record(r,d,t,text,decision,code,other)
  r.caseId=(r.caseId or 0)+1
  local lap=d.status=='finished' and max(1,d.lap) or d.lap+1
  local entry={id=r.caseId,target=d.id,lap=lap,at=t,elapsed=max(0,t-(r.startAt or t)),text=text,decision=decision,
    code=code,other=other}
  table.insert(r.logbook,1,entry)
  if #r.logbook>48 then table.remove(r.logbook) end
  r.serial=r.serial+1
  return entry
end

function M.warn(r,d,text,t,code,delay,other)
  if not d or d.disconnected or d.status=='dsq' then return end
  d.cooldown=d.cooldown or {}
  local key=(code or text)..(other or '')
  if t<(d.cooldown[key] or -1) then return end
  d.cooldown[key]=t+(delay or 3)
  d.warnings=(d.warnings or 0)+1
  record(r,d,t,text,nil,code,other)
  message(d,text,t,'review')
end

-- A sharp change of speed close to another car is evidence for review,
-- never proof of fault. One case covers both drivers, either may be
-- selected by the steward. The identities are bound to this session.
function M.contact(r,d,o,t)
  if (d.impactUntil or 0)>t or (o.impactUntil or 0)>t then return end
  d.impactUntil,o.impactUntil=t+6,t+6
  record(r,d,t,'Возможный контакт · '..d.name..' / '..o.name,nil,'contact',o.id)
  message(d,'Возможный контакт с '..o.name,t,'review')
  message(o,'Возможный контакт с '..d.name,t,'review')
end

local function served(r,d,text,t)
  d.sanction=nil
  record(r,d,t,text,'done')
  message(d,text,t,'done')
end

function M.reset(d)
  local p=d.sanction
  if p then p.attempt,p.since,p.failed,p.untilAt,p.complete=nil,nil,nil,nil,nil end
end

function M.pause(d)
  -- Unverified wall-clock time cannot serve a penalty. A full stop must
  -- be measured again, even if the driver was already in the stall.
  local p=d.sanction
  if p then p.since,p.untilAt=nil,nil end
  d.stillSince=nil
end

local function neutral(r)
  return r.flag=='SC' or r.flag=='VSC' or r.flag=='red' or r.rollingStart or r.restarting
end

function M.enter(r,d,t)
  M.reset(d)
  local p=d.sanction
  if not p or p.kind=='hold' then return end
  if neutral(r) or d.noPass then
    message(d,'Отбывание штрафа отложено до зелёного флага',t,'info')
    return
  end
  p.attempt=true
end

function M.separate(d)
  return d.sanction and d.sanction.kind~='hold' and d.sanction.attempt
end

-- The clock runs only for a continuous stop in the correct stall. A
-- drive-through and a stop & go never count as a mandatory service.
function M.stop(r,d,t,speed,stopped,free)
  local p=d.sanction
  if d.pit and not d.pit.preview then return false end
  if r.flag=='red' then M.pause(d) return true end
  if not p then return false end
  if p.kind=='drive' and p.attempt then
    if speed<.4 then
      p.since=p.since or t
      if t-p.since>=.5 and not p.failed then
        p.failed=true
        M.warn(r,d,'Остановка во время проезда по пит-лейну',t,'driveStop')
      end
    else p.since=nil end
    return true
  end
  if not (p.attempt or p.kind=='hold') then return false end
  if p.complete then return true end
  if not stopped or not free then
    if p.untilAt then
      message(d,'Отсчёт прерван. Остановитесь в своём боксе',t,'info')
      p.untilAt=nil
    end
    return p.kind~='hold'
  end
  p.untilAt=p.untilAt or (t+p.seconds)
  if t<p.untilAt then return true end
  if p.kind=='hold' then
    served(r,d,'Время отбыто. Обслуживание разрешено',t)
    return false
  end
  p.complete,p.untilAt=true,nil
  message(d,'Выдержка завершена. Выезжайте без обслуживания',t,'done')
  return true
end

function M.exit(r,d,t)
  local p=d.sanction
  if not p then return end
  if p.attempt and r.flag~='red' then
    if p.kind=='drive' and not p.failed or p.kind=='stopGo' and p.complete then
      served(r,d,'Штраф отбыт на пит-лейне',t)
    else M.warn(r,d,'Штраф не отбыт. Нужен ещё один заезд',t,'retry') end
  end
  M.reset(d)
end

function M.line(r,d,t)
  local p=d.sanction
  if not p or p.kind=='hold' or d.inPit or neutral(r) or d.noPass then return end
  p.crossings=p.crossings+1
  if p.crossings>p.lines and not p.late then
    p.late=true
    M.warn(r,d,'Срок отбывания истёк. Решение за судьёй',t,'late')
  end
end

function M.finish(r,d,t)
  local p=d.sanction
  if not p then return end
  if p.kind=='hold' then
    -- The steward already imposed this exact time. Carry it to the result
    -- only if it was never served at the team's stall.
    d.penalty=d.penalty+p.seconds
    served(r,d,'К результату добавлена выдержка +'..p.seconds..' с',t)
  else
    M.reset(d)
    M.warn(r,d,'Финиш с неотбытым штрафом. Решение за судьёй',t,'pending')
  end
end

function M.lap(d,value)
  d.validLaps=d.validLaps or {}
  d.validLaps[#d.validLaps+1]=value
  d.best=min(d.best or math.huge,value)
end

local function valid(n,a,b)
  return type(n)=='number' and n>=a and n<=b and n%1==0
end

-- All quantities and the target are revalidated on the race authority.
-- A case may be resolved once. The ID never repeats across sessions.
function M.decide(r,d,p,t)
  if not d then return false,'Выберите пилота' end
  local item
  if p.caseId~=nil then
    for _,v in ipairs(r.logbook) do if v.id==p.caseId then item=v break end end
    if not item or item.decision or (item.target~=d.id and not (item.code=='contact' and item.other==d.id)) then
      return false,'Эпизод уже закрыт или устарел'
    end
  end
  local key,n,text=p.kind or 'time',p.seconds
  local reason=item and item.text
  if not reason and p.reason~=nil then
    if type(p.reason)~='string' or #p.reason>150 or p.reason:find('%c') then return false,'Проверьте причину решения' end
    reason=p.reason:match('^%s*(.-)%s*$')
    if reason=='' then reason=nil end
  end
  if key=='dismiss' and item then
    text='Эпизод закрыт без санкций'
  elseif key=='warning' then
    text='Официальное предупреждение'
  elseif key=='time' or key=='convert' then
    if type(n)~='number' or not (n>=-3600 and n<=3600) or n==0 then return false,'Укажите время в секундах' end
    if key=='convert' then
      if not d.sanction or n<0 then return false,'Нет неотбытого штрафа' end
      d.sanction=nil
    end
    local prev=d.penalty
    d.penalty=max(0,prev+n)
    text=string.format('К результату %+.4g с',d.penalty-prev)
  elseif key=='drive' or key=='stopGo' or key=='hold' then
    if d.status~='active' or not (r.track and r.track.pitIn and r.track.pitOut) then return false,'Нужен активный пилот и пит-лейн' end
    if d.sanction then return false,'Есть неотбытый штраф. Сначала отмените или замените его' end
    if key~='drive' then
      if not valid(n,1,600) then return false,'Выдержка от 1 до 600 секунд' end
      local box=false
      for _,b in ipairs(r.track.boxes) do if b.team==d.team then box=true break end end
      if not box then return false,'Нет бокса команды' end
    end
    d.sanction={kind=key,seconds=key=='drive' and 0 or n,crossings=0,lines=2,at=t}
    text=key=='drive' and 'Проезд по пит-лейну без остановки' or
      key=='stopGo' and ('Stop & Go · '..n..' с без работ') or ('Выдержка '..n..' с до работ')
  elseif key=='cancel' and d.sanction then
    d.sanction=nil
    text='Неотбытый штраф отменён'
  elseif key=='deleteLap' and d.best then
    for i,x in ipairs(d.validLaps or {}) do
      if x==d.best then table.remove(d.validLaps,i) break end
    end
    d.best=nil
    for _,x in ipairs(d.validLaps or {}) do d.best=min(d.best or math.huge,x) end
    text='Лучшее время круга аннулировано'
  elseif key=='drop' and r.phase~='race' and valid(n,1,11) then
    d.drop=n
    text='Потеря '..n..' мест на старте'
  elseif key=='lap' and valid(n,1,99) and d.lap>=n then
    d.lap=d.lap-n
    if d.progress then d.progress=d.progress-n*#r.track.gates end
    d.times={}
    text='Штраф в кругах · '..n
  elseif key=='tail' and r.flag=='SC' and d.status=='active' and not d.inPit then
    d.tail=r.control.cycle
    text='В конец колонны'
  elseif key=='black' and d.status~='dsq' then
    d.status,d.sanction='dsq',nil
    text='Дисквалификация'
  else return false,'Решение недоступно. Проверьте сессию, пилота и величину штрафа' end
  if item then item.decision=key end
  if reason then text=text..' · '..reason end
  if item and item.code=='contact' then
    local second=r.drivers[item.target==d.id and item.other or item.target]
    if second then message(second,'Контакт рассмотрен. Эпизод закрыт',t,'done') end
  end
  record(r,d,t,text,key)
  message(d,text,t,key=='dismiss' and 'done' or 'penalty')
  return true
end
return M
