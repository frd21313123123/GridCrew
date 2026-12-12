-- Editors share the same world coordinates as the race engine. No level is modified.
local E = {}
local root='/settings/gridcrew/'
local series={gates=true,grid=true,boxes=true,route=true,pitLine=true,safety=true}
local simple={pitIn=true,pitOut=true,restart=true,scBay=true}
local lines={route=true,pitLine=true,safety=true}
local function pack(p) return {p.x,p.y,p.z} end
local function vec(p) return vec3(p[1],p[2],p[3]) end
local function heading(p)
  p.z=0
  if p:length()<0.01 then p=vec3(0,1,0) end
  return pack(p:normalized())
end
local function trim(name)
  return tostring(name or ''):gsub('[%c/\\:*?"<>|%.]','_'):gsub('^%s+',''):gsub('%s+$','')
end
local function validName(name)
  return type(name)=='string' and #name>0 and #name<=120 and trim(name)==name
end
local function activeLevel() return (getCurrentLevelIdentifier() or ''):lower() end
local function makeDir()
  if not FS:directoryExists(root) then FS:directoryCreate(root,true) end
end
local function blank()
  return {version=1,name='Новая трасса',level=activeLevel(),width=14,limit=60,
    route={},gates={},grid={},boxes={},safety={},pitLine={}}
end
local function copy(t) return deepcopy(t) end
local function limits(n,l,h) return math.min(h,math.max(l,tonumber(n) or l)) end
local function mark(p,d,w,team)
  return {pos=pack(p),dir=heading(d),width=w,team=team}
end
function E.reset(track)
  E.close()
  E.track=track and copy(track) or blank()
  E.history={}
  E.all={}
  if FS:directoryExists(root) then
    for _,path in ipairs(FS:findFiles(root,'*.circuit.json',0,true,false) or {}) do
      local s=path:match('([^/]+)%.circuit%.json$')
      if s and validName(s) then table.insert(E.all,s) end
    end
  end
  table.sort(E.all)
end
function E.close()
  if E.camera and commands.isFreeCamera(0) then commands.setGameCamera() end
  E.camera,E.recording,E.aim=false,nil,nil
end
local function backup()
  table.insert(E.history,copy(E.track))
  if #E.history>12 then table.remove(E.history,1) end
end
function E.info()
  local t=E.track
  return {name=t.name,level=t.level,width=t.width,limit=t.limit,route=#t.route,gates=#t.gates,grid=#t.grid,
    boxes=#t.boxes,pitLine=#t.pitLine,safety=#t.safety,pitIn=t.pitIn~=nil,pitOut=t.pitOut~=nil,
    restart=t.restart~=nil,scBay=t.scBay~=nil,recording=E.recording or '',camera=E.camera==true,files=E.all,undo=#E.history}
end
function E.load(file)
  local t
  if file=='@demo' then
    t=jsonReadFile('/gridcrew/hirochi.json')
  elseif file=='@daytona' then
    t=jsonReadFile('/gridcrew/daytona.json')
  elseif file=='@oval' then
    t=jsonReadFile('/gridcrew/oval.json')
  elseif validName(file) then
    t=jsonReadFile(root..file..'.circuit.json')
  end
  if type(t)~='table' or t.version~=1 or type(t.gates)~='table' then return nil,'Файл трассы не найден или несовместим' end
  local err
  t,err=require('/lua/ge/extensions/gridcrew/race').validateTrack(t,true)
  if not t then return nil,err end
  if t.level:lower()~=activeLevel() then return nil,'Загрузите карту '..t.level end
  E.reset(t)
  return t
end
local function autoGates(t)
  local pts=t.route
  if #pts<4 then return end
  local span=0
  t.gates={}
  for i,node in ipairs(pts) do
    local pos=vec(node)
    if i>1 then span=span+pos:distance(vec(pts[i-1])) end
    if i==1 or (span>75 and pos:distance(vec(pts[1]))>25) then
      local dir=vec(pts[i+1] or pts[1])-vec(pts[i-1] or pts[#pts])
      table.insert(t.gates,mark(pos,dir,t.width))
      span=0
    end
  end
  for i=1,2 do local g=t.gates[1+math.floor(#t.gates*i/3)]; if g and g~=t.gates[1] then g.sector=true end end
  if #t.safety==0 then t.safety=copy(pts) end
end
local function makeGrid(t,n)
  if not t.gates[1] then return false end
  local g=t.gates[1]
  local f=vec(g.dir)
  local right=f:cross(vec3(0,0,1))
  t.grid={}
  for i=1,n do
    local p=vec(g.pos)-f*(9+7*(i-1))+right*(i%2==0 and 2 or -2)
    local dist=castRayStatic(p+vec3(0,0,5),vec3(0,0,-1),12)
    if dist<12 then p.z=p.z+5-dist end
    t.grid[i]=mark(p,vec(g.dir),4)
  end
  return true
end
function E.action(a,car)
  local t,k,op=E.track,a.kind,a.op
  if op=='new' then E.reset(); return 'Новая трасса' end
  if op=='undo' then
    if not E.history[1] then return 'История пуста' end
    E.recording=nil
    E.track=table.remove(E.history)
    return 'Изменение отменено'
  end
  if op=='camera' then
    if E.camera then E.close() else E.recording=nil; commands.setFreeCamera(); E.camera=true end
    return E.camera and 'Наведите центр экрана на дорогу' or 'Камера пилота'
  end
  if op=='record' then
    if E.recording then
      local prev=E.recording
      E.recording=nil
      if prev=='route' then autoGates(t)
      elseif prev=='pitLine' and #t.pitLine>=2 then
        local r=t.pitLine
        t.pitIn=mark(vec(r[1]),vec(r[2])-vec(r[1]),8)
        t.pitOut=mark(vec(r[#r]),vec(r[#r])-vec(r[#r-1]),8)
      end
      return 'Запись завершена'
    end
    if not car or not lines[k] then return 'Выберите автомобиль' end
    E.close(); backup()
    t[k]={}; E.recording=k
    return 'Запись началась. Проедьте маршрут'
  end
  if E.recording then return 'Остановите запись' end
  if op=='save' then
    t.name=trim(a.name)
    if not validName(t.name) then return 'Нужно название до 120 байт' end
    t.width=limits(a.width,4,100); t.limit=limits(a.limit,10,200)
    makeDir()
    if jsonWriteFile(root..t.name..'.circuit.json',t,true)==false then return 'Ошибка сохранения трассы' end
    E.reset(t)
    return 'Трасса сохранена'
  end
  if op=='grid' then
    backup()
    return makeGrid(t,math.floor(limits(a.count or 12,1,12))) and 'Проверьте места на прямой' or 'Сначала установите старт'
  end
  if op=='settings' then
    backup()
    t.name=trim(a.name); t.width=limits(a.width,4,100); t.limit=limits(a.limit,10,200)
    for _,g in ipairs(t.gates) do g.width=t.width end
    return 'Параметры применены'
  end
  if not (series[k] or simple[k]) then return 'Не выбран объект' end
  local i=math.floor(limits(a.index or 1,1,2000))
  local old=series[k] and t[k][i] or nil
  if simple[k] then old=t[k] end
  if op=='clearStation' and k=='boxes' then
    if not old then return 'Сначала добавьте бокс' end
    backup()
    old.fuelStand,old.airStand,old.crewSpot=nil,nil,nil
    return 'Автоматическое размещение бригады и оборудования'
  end
  if op=='delete' then
    if not old then return 'Нет точки с таким номером' end
    backup()
    if simple[k] then t[k]=nil else table.remove(t[k],i) end
    return 'Точка удалена'
  end
  if op=='reverse' or op=='sector' or op=='resize' then
    if not old or lines[k] then return 'Выберите ворота с нужным номером' end
    backup()
    if op=='sector' then old.sector=not old.sector
    elseif op=='resize' then old.width=limits(a.width,2,100)
    else old.dir=pack(-vec(old.dir)) end
    return 'Точка обновлена'
  end
  if not car and not E.camera then return 'Нужна машина или свободная камера' end
  local p,dir
  if E.camera then p,dir=E.aim,core_camera.getForward()
  else p,dir=car:getPosition(),car:getDirectionVector() end
  if not p then return 'Наведите центр камеры на покрытие' end
  if k=='boxes' and (op=='fuelStand' or op=='airStand' or op=='crewSpot') then
    if not old then return 'Сначала добавьте бокс' end
    if p:distance(vec(old.pos))>15 then return 'Выберите точку в пределах 15 м от бокса' end
    backup()
    old[op]=pack(p)
    return 'Точка установлена для T'..old.team
  end
  local m=lines[k] and pack(p) or mark(p,dir,limits(a.width or t.width,2,100))
  if k=='boxes' then m.team=math.floor(limits(a.team or 1,1,12)); m.width=4 end
  if k=='gates' then m.sector=a.sector==true end
  if op=='replace' and not old then return 'Нет точки с таким номером' end
  backup()
  if simple[k] then t[k]=m
  elseif op=='replace' then t[k][i]=m
  elseif op=='insert' then table.insert(t[k],math.min(i,#t[k]+1),m)
  else table.insert(t[k],m) end
  return 'Точка установлена'
end
local function label(p,name,col)
  debugDrawer:drawTextAdvanced(p,String(name),col,true,false,ColorI(8,14,24,210),false,false)
end
local function gate(g,col,name,box)
  local up=vec3(0,0,1)
  local p=vec(g.pos)+up*0.15
  local right=vec(g.dir):cross(up)*(g.width or 10)*0.5
  local fwd=vec(g.dir)
  local a,b=p-right,p+right
  debugDrawer:drawLine(a,b,col)
  if box then
    debugDrawer:drawLine(a-fwd*3,a+fwd*3,col); debugDrawer:drawLine(b-fwd*3,b+fwd*3,col)
    debugDrawer:drawLine(a-fwd*3,b-fwd*3,col); debugDrawer:drawLine(a+fwd*3,b+fwd*3,col)
  else
    debugDrawer:drawLine(a,a+up*2,col); debugDrawer:drawLine(b,b+up*2,col)
  end
  debugDrawer:drawLine(p,p+fwd*3,col)
  debugDrawer:drawSphere(p+fwd*3,0.12,col)
  label(p+up*1.7,name,col)
end
function E.draw(t,d,car,show,edit,state)
  if E.recording and car then
    local arr=E.track[E.recording]
    local p=car:getPosition()
    if not arr[1] or p:distance(vec(arr[#arr]))>=(E.recording=='pitLine' and 3 or 8) then
      if #arr<1800 then table.insert(arr,pack(p)) else E.recording=nil end
    end
  end
  local orange=ColorF(1,0.39,0.08,1)
  local cyan=ColorF(0.1,0.9,1,1)
  local green=ColorF(0.3,1,0.55,1)
  if E.camera then
    local p,dir=core_camera.getPosition(),core_camera.getForward()
    local dist=castRayStatic(p,dir,1000)
    E.aim=dist and dist<1000 and p+dir*dist or nil
    if E.aim then debugDrawer:drawSphere(E.aim,0.18,orange) end
  end
  if edit or E.camera or E.recording then
    local draft=E.track
    for k in pairs(lines) do
      local col=k=='pitLine' and orange or k=='route' and cyan or green
      for i=2,#draft[k] do
        local off=vec3(0,0,k=='safety' and 0.28 or 0.18)
        debugDrawer:drawLine(vec(draft[k][i-1])+off,vec(draft[k][i])+off,col)
      end
    end
    for i,g in ipairs(draft.gates) do gate(g,g.sector and green or cyan,i==1 and 'СТАРТ / ФИНИШ' or tostring(i)) end
    for i,g in ipairs(draft.grid) do gate(g,green,'P'..i,true) end
    for i,g in ipairs(draft.boxes) do
      gate(g,orange,'Бокс '..i..' • T'..g.team,true)
      for k,title in pairs({fuelStand='Топливо',airStand='Воздух',crewSpot='Бригада'}) do
        if g[k] then
          local p=vec(g[k])+vec3(0,0,.2)
          debugDrawer:drawSphere(p,.13,cyan)
          label(p+vec3(0,0,.6),title..' • T'..g.team,cyan)
        end
      end
    end
    for key in pairs(simple) do if draft[key] then gate(draft[key],orange,key=='scBay' and 'СТОЯНКА SC' or key,key=='scBay') end end
  elseif t and d then
    if d.pit and not d.pit.preview then return end
    if show and t.level=='smallgrid' and #t.route>=3 then
      -- The empty grid has no physical track edges. Give both sides of
      -- the racing surface and the pit lane continuous visible markings.
      local function stripe(route,width,closed)
        local a,b=vec(route[1]),vec(route[2])
        local up=vec3(0,0,1)
        local prevL,prevR
        for i=1,#route+(closed and 1 or 0) do
          local j=(i-1)%#route+1
          a=vec(route[j])
          local prev=vec(route[j-1] or (closed and route[#route] or route[j]))
          b=vec(route[j+1] or (closed and route[1] or route[j]))
          local side=(b-prev):cross(up)
          if side:length()>.001 then
            side=side:normalized()*(width*.5)
            local l,r=a+up*.085-side,a+up*.085+side
            if prevL then
              debugDrawer:drawLine(prevL,l,closed and cyan or orange)
              debugDrawer:drawLine(prevR,r,closed and cyan or orange)
              if closed and i%4==0 then
                debugDrawer:drawSphere(l,.15,cyan)
                debugDrawer:drawSphere(r,.15,cyan)
              end
            end
            prevL,prevR=l,r
          end
        end
      end
      stripe(t.route,t.width,true)
      if #t.pitLine>1 then stripe(t.pitLine,8,false) end
    end
    local c=state and state.control or {}
    local red=ColorF(1,.17,.13,1)
    local yellow=ColorF(1,.82,.16,1)
    local cup=state and state.config and state.config.series=='NASCAR'
    local restart=state and (state.rollingStart or state.restarting and (state.flag~='SC' or cup))
    if show and not d.inPit then
      if t.gates[d.nextGate] then
        local line=d.nextGate==1
        local hold=line and (d.noPass or state and state.restarting)
        gate(t.gates[d.nextGate],hold and yellow or cyan,hold and 'ЛИНИЯ РЕСТАРТА' or line and 'ФИНИШ' or tostring(d.nextGate))
      end
      if t.restart and restart and not c.zone then gate(t.restart,yellow,cup and 'ЗОНА РЕСТАРТА' or 'РЕСТАРТ') end
    end
    local sanction=d.sanction
    if d.order or d.inPit or sanction or c.pits then
      if show and not d.inPit and t.pitIn then
        local closed=c.pits=='closed' or state and state.flag=='red'
        local title=closed and 'ПИТ ЗАКРЫТ' or c.pits=='lead' and 'ПИТ • КРУГ ЛИДЕРА' or 'ПИТ • '..t.limit..' км/ч'
        gate(t.pitIn,closed and red or orange,title)
      end
      if show and d.inPit and t.pitOut then
        local wait=c.exitRed or state and state.flag=='red'
        gate(t.pitOut,wait and red or green,wait and 'СТОП • ВЫЕЗД ЗАКРЫТ' or 'ВЫЕЗД')
      end
      if not d.inPit and not (d.order or sanction) then return end
      if sanction and (sanction.complete or sanction.kind=='drive' and (sanction.attempt or not d.inPit and not d.order)) then return end
      for _,box in ipairs(t.boxes or {}) do
        if box.team==d.team then
          if show then
            local hold=sanction and (sanction.kind=='hold' or sanction.kind=='stopGo' and sanction.attempt)
            local title=d.waiting and 'ЗАНЯТО' or hold and 'СТОП • '..sanction.seconds..' с' or 'T'..d.team
            gate(box,d.waiting and orange or hold and yellow or green,title,true)
          end
          if car then
            local delta=vec(box.pos)-car:getPosition()
            return {distance=delta:length(),along=delta:dot(vec(box.dir)),side=delta:dot(vec(box.dir):cross(vec3(0,0,1)))}
          end
        end
      end
    end
  end
end
local profiles
local function model(car)
  return car:getJBeamFilename()
end
function E.profile(car)
  if not profiles then profiles=jsonReadFile(root..'profiles.json') or {} end
  return profiles[model(car)] or {}
end
function E.point(car,a)
  if not car then return 'Нет машины' end
  local q=E.profile(car)
  if a.clear then q={}
  elseif a.point=='fuel' or a.point=='jack' then
    q[a.point]={limits(a.x,-15,15),limits(a.y,-30,30),limits(a.z,-8,8)}
  else return 'Неизвестная точка' end
  profiles[model(car)]=q
  makeDir()
  jsonWriteFile(root..'profiles.json',profiles,true)
  return 'Профиль сохранён для '..model(car)
end
return E
