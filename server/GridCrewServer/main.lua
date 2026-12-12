-- BeamMP Server 3.x. Only the server starts sessions and owns race timing.
local service=require("shared.service")
local race=require("shared.race").new(service)
local boot=os.time()
local autoPractice=false
local clock=MP.CreateTimer()
local connections,overrides,allowed,seen,configs={},{},{},{},{}
local host,organizer,standby
local sentAt,checkedAt,lastState=-1,-1,nil
local function now() return clock:GetCurrent() end
local function decode(raw)
  if type(raw)~="string" then return end
  local ok,value=pcall(Util.JsonDecode,raw)
  if ok and type(value)=="table" then return value end
end

local function levelName()
  local map=MP.Get(MP.Settings.Map)
  return type(map)=="string" and map:lower():gsub("\\","/"):match("levels/([^/]+)") or nil
end
local function readJSON(path)
  local f=io.open(path,"rb")
  if not f then return end
  local value=decode(f:read("*a"))
  f:close()
  return value
end

local function settings()
  -- The packaged plugin directory is already in BeamMP's Lua module path.
  local file=package.searchpath and package.searchpath("shared.race",package.path)
  local folder=file and file:match("^(.*[/\\])shared[/\\]race%.lua$")
  folder=folder or "Resources/Server/GridCrewServer/"
  local cfg=readJSON(folder.."config.json")
  -- The local launcher may opt in for its own process. This grants no
  -- operator rights and does not change the normal server configuration.
  local ok,env=pcall(os.getenv,"GRIDCREW_FULL_REPAIR")
  local allowFull=(cfg and cfg.fullRepair==true) or (ok and env=="1")
  if cfg and cfg.autoTrack~=false and levelName()=="daytonaspeedway" then
    local circuit=readJSON(folder.."tracks/daytona.json")
    if circuit and circuit.level==levelName() and race:command("","track",circuit,now(),true) then
      local preset=service.defaults("NASCAR")
      preset.lift,preset.practice=true,60
      race:command("","config",preset,now(),true)
      autoPractice=cfg.autoPractice~=false
      print("[GridCrew] Daytona / NASCAR / "..#race.track.gates.." gates / "..#race.track.boxes.." boxes")
    else
      print("[GridCrew] Проверьте tracks/daytona.json или загрузите трассу из редактора.")
    end
  end
  if allowFull then
    race:command("","config",{fullRepair=true},now(),true)
    print("[GridCrew] Full repair / "..race.config.fullTime.." s / driver confirmation required")
  end
  if not cfg or type(cfg.admins)~="table" then
    print("[GridCrew] Нет списка admins. Назначьте организатора через консоль.")
    return
  end
  for _,id in ipairs(cfg.admins) do
    if tostring(id):match("^%d+$") then allowed[tostring(id)]=true end
  end
end

local function connect(pid)
  local ids=MP.GetPlayerIdentifiers(pid) or {}
  local admin=not MP.IsPlayerGuest(pid) and allowed[tostring(ids.beammp)]==true
  connections[pid]={admin=admin,window=now(),count=0,parked={}}
end

local function isAdmin(pid)
  if not connections[pid] then return false end
  if overrides[pid]~=nil then return overrides[pid] end
  return connections[pid].admin
end

local function key(pid,vid) return tostring(pid).."-"..tostring(vid) end
local function owner(id) return tonumber((id:match("^(%d+)%-"))) end
local function vehicle(pid,id)
  if type(id)~="string" then return end
  local vid=tonumber((id:match("^%d+%-(%d+)$")))
  if not vid or key(pid,vid)~=id then return end
  local vehicles=MP.GetPlayerVehicles(pid)
  if vehicles then return vehicles[vid] end
end

-- Only actual setup edits invalidate a race entry. An edit veto would delete
-- the player's vehicle in BeamMP. Paint changes and repeated sync are harmless.
local function setup(raw)
  if type(raw)~="string" then return end
  local doc=decode(raw:match("({.*})"))
  if not doc or not doc.jbm then return end
  local c=type(doc.vcf)=="table" and doc.vcf or {}
  return Util.JsonEncode({model=doc.jbm,parts=c.parts,tree=c.partsTree,vars=c.vars})
end

local function networkSnapshot(t)
  local state=race:snapshot(t)
  -- The identical service.plan module reconstructs all per-wheel timestamps.
  -- Preview and active stops use the same compact format, including late joins.
  for _,d in ipairs(state.drivers) do
    local p=d.pit
    if p then
      d.pit={id=p.id,start=p.start,preview=p.preview,order=p.order,before=p.before,
             lead=p.lead,cue=p.cue,stopXY=p.stopXY}
    end
  end
  return state
end

local function send(pid,snapshot,includeTrack,err,echo)
  local packet={}
  for k,v in pairs(snapshot) do packet[k]=v end
  packet.host,packet.admin,packet.error=pid==host,isAdmin(pid),err
  packet.hasHost,packet.standby=host~=nil,standby or nil
  if not packet.admin then packet.logbook=nil end
  packet.version,packet.boot,packet.pid,packet.echo=service.version,boot,pid,echo
  if includeTrack then packet.track=race.track end
  MP.TriggerClientEventJson(pid,"GridCrewState",packet)
end

local function reconcileHost(t)
  if not race.pacePath then host,standby=nil,nil return end
  -- Keep the same administrator and the same car across sessions. A
  -- practice can start before the local owner types "admin".
  -- A temporary parking client may ONLY park a second vehicle. It has
  -- no steward privileges and can never deploy or drive it on track.
  if host and isAdmin(host) then standby=nil return end
  local nextHost,parking
  if isAdmin(organizer) then nextHost=organizer
  else
    for pid in pairs(connections) do
      if isAdmin(pid) and (not nextHost or pid<nextHost) then nextHost=pid end
    end
  end
  if not nextHost and race.flag~="SC" and (race.phase=="practice" or race.phase=="lobby") then
    for pid,client in pairs(connections) do
      if client.hello and (pid==host or not nextHost or nextHost~=host and pid<nextHost) then
        local cars=MP.GetPlayerVehicles(pid)
        if cars and next(cars)~=nil then nextHost,parking=pid,true end
      end
    end
  end
  if host and host~=nextHost then
    if race.sc then race:remove(race.sc,t)
    elseif race.flag=="SC" then race:command("","sc",{failed=true},t,true) end
    if nextHost and race.control.mode=="fault" then race:command("","sc",{retry=true},t,true) end
  end
  host,standby=nextHost,parking
  if not host and race.flag=="SC" then race:command("","sc",{failed=true},t,true) end
end

local function broadcast(t,includeTrack,periodic)
  reconcileHost(t)
  local snapshot=networkSnapshot(t)
  -- Only the clock changes on most ticks. Clients interpolate it between
  -- heartbeats. Keep immediate updates for commands, flags and new pit plans.
  snapshot.now=nil
  local signature=Util.JsonEncode(snapshot)
  snapshot.now=t
  checkedAt=t
  if periodic and t-sentAt<0.9 and signature==lastState then return end
  lastState=signature
  for pid in pairs(connections) do send(pid,snapshot,includeTrack) end
  sentAt=t
end

function GridCrewJoined(pid)
  if not connections[pid] then connect(pid) end
  reconcileHost(now())
  send(pid,networkSnapshot(now()),true)
end

function GridCrewLeft(pid)
  local t=now()
  connections[pid],overrides[pid]=nil,nil
  if organizer==pid then organizer=nil end
  local discard={}
  for id in pairs(race.drivers) do if owner(id)==pid then discard[#discard+1]=id end end
  for _,id in ipairs(discard) do
    race:remove(id,t)
    seen[id],configs[id]=nil,nil
  end
  broadcast(t)
end

function GridCrewConsole(input)
  if type(input)~="string" or not input:match("^gridcrew%s") then return end
  if input:match("^gridcrew%s+status%s*$") then
    local ids,count={},0
    for pid in pairs(connections) do ids[#ids+1]=tostring(pid)..(isAdmin(pid) and "*" or "") end
    for _,d in pairs(race.drivers) do if not d.disconnected then count=count+1 end end
    table.sort(ids)
    return string.format("GridCrew %s | %s | %s %s | %d pilots | ID (* admin) %s",
      service.version,race.track and race.track.name or "-",race.config.series,race.phase,count,table.concat(ids,", "))
  end
  local action,id=input:match("^gridcrew%s+(%a+)%s+(%d+)%s*$")
  local pid=tonumber(id)
  if not pid or (action~="admin" and action~="revoke") then
    return "gridcrew status / gridcrew admin <playerID> / gridcrew revoke <playerID>"
  end
  if not connections[pid] then return "GridCrew: игрок не подключён" end
  overrides[pid]=action=="admin"
  if overrides[pid] then organizer=pid end
  broadcast(now())
  return "GridCrew: "..MP.GetPlayerName(pid)..(overrides[pid] and " — организатор" or " — участник")
end

local pilotCommands={choose=true,join=true,leave=true,order=true,abort=true,report=true,burst=true}
function GridCrewCommand(pid,raw)
  if type(pid)~="number" or type(raw)~="string" then return end
  if not connections[pid] then
    if MP.GetPlayerName(pid)=="" then return end
    connect(pid)
  end
  local client,t=connections[pid],now()
  if t-client.window>=1 then client.window,client.count=t,0 end
  client.count=client.count+1
  if client.count>20 or #raw>(isAdmin(pid) and 1048576 or 4096) then return end
  local function reject(msg) send(pid,networkSnapshot(t),false,msg) end
  local cmd=decode(raw)
  if not cmd or type(cmd.name)~="string" or (cmd.payload and type(cmd.payload)~="table") then
    return reject("Некорректная команда")
  end
  local name,id,p=cmd.name,cmd.id or "",cmd.payload or {}
  if name=="hello" or name=="sync" then
    local echo=type(cmd.stamp)=="number" and cmd.stamp>=0 and cmd.stamp<1e10 and cmd.stamp or nil
    if name=="hello" then
      if client.hello and t-client.hello<.6 then return end
      client.hello=t
      reconcileHost(t)
    end
    return send(pid,networkSnapshot(t),name=="hello",nil,echo)
  end
  if cmd.version and cmd.version~=service.version then return reject("Обновите клиент GridCrew до "..service.version) end
  local car
  if pilotCommands[name] then
    car=vehicle(pid,id)
    if not car or id==race.sc then return reject("Выберите свою машину") end
    if name=="order" and not p.cancel and p.repair=="full" and p.consent~=true then
      return reject("Требуется согласие пилота на полный ремонт")
    end
    if name=="join" then
      for existing,d in pairs(race.drivers) do
        if owner(existing)==pid and existing~=id and not d.disconnected then
          return reject("Один пилот может зарегистрировать одну машину")
        end
      end
      p.name=MP.GetPlayerName(pid)
    end
  elseif name=="sc" then
    if host~=pid or (not p.failed and not p.retry and not vehicle(pid,p.id)) then
      return reject("Неверная машина безопасности или организатор")
    end
    if not isAdmin(pid) then
      if not standby or p.retry or race.flag=="SC" or (not p.failed and p.step~="ready")
          or (race.control.mode~="waiting" and race.control.mode~="ready") then
        return reject("Разрешена только стоянка SC")
      end
      if not p.failed then
        local second=false
        for vid in pairs(MP.GetPlayerVehicles(pid) or {}) do
          if key(pid,vid)~=p.id then second=true break end
        end
        if not second then return reject("Для стоянки нужна отдельная машина") end
      end
      -- Do not forward arbitrary commands with elevated permissions.
      local ok,err=race:command("","sc",{id=p.id,step="ready",failed=p.failed==true,
        cycle=p.cycle,trackVersion=p.trackVersion},t,true)
      if not ok then return reject(err) end
      return broadcast(t)
    end
  elseif not isAdmin(pid) then return reject("Нужны права организатора")
  elseif name=="track" and type(p.level)=="string" and p.level~="" then
    local level=levelName()
    if level and level~=p.level:lower() then return reject("Трасса для другой карты") end
  end
  -- Store confirmed tyre colours on the connection, never just by pid/vid.
  -- Withdrawing to use a second car must not make a confirmed set disappear
  -- for spectators if the driver returns to the first car during practice.
  local leaving=name=="leave" and race.drivers[id]
  local ok,err=race:command(id,name,p,t,isAdmin(pid))
  if not ok then return reject(err) end
  if name=="track" or name=="session" then autoPractice=false end
  if name=="join" then
    configs[id]=setup(car)
    local parked=client.parked[id]
    if parked and parked.setup==configs[id] then race.drivers[id].fit=parked.fit end
    client.parked[id]=nil
    -- Start the clock only when the first pilot actually registers.
    if autoPractice and race.phase=="lobby" then
      race:command("","session",{phase="practice"},t,true)
      autoPractice=false
    end
  elseif leaving then
    if leaving.fit then client.parked[id]={setup=configs[id],fit=leaving.fit} end
    seen[id],configs[id]=nil,nil
  end
  if name=="session" or (name=="flag" and p.flag=="SC") then organizer=pid end
  broadcast(t,name=="track")
end

function GridCrewDeleted(pid,vid)
  local id=key(pid,vid)
  seen[id],configs[id]=nil,nil
  if connections[pid] then connections[pid].parked[id]=nil end
  local relevant=race.drivers[id] or race.sc==id
  local t=now()
  race:remove(id,t)
  if relevant then broadcast(t) end
end

function GridCrewReset(pid,vid)
  local id=key(pid,vid)
  seen[id]=nil
  race:reset(id,now())
end

function GridCrewEdited(accepted,pid,vid,raw)
  if not accepted then return end
  local id=key(pid,vid)
  local current=setup(raw)
  if not current then return end
  if not race.drivers[id] then
    local c=connections[pid]
    if c and c.parked[id] and c.parked[id].setup~=current then c.parked[id]=nil end
    return
  end
  if configs[id] and current~=configs[id] then
    if race.phase=="race" then
      race:warn(id,"Изменение конфигурации в гонке",now(),"setup")
      broadcast(now())
    else race:reset(id,now()) end
  end
  configs[id]=current
end

local function sample(id,t)
  local pid,vid=id:match("^(%d+)%-(%d+)$")
  if not pid then return end
  local pos,err=MP.GetPositionRaw(tonumber(pid),tonumber(vid))
  if (err and err~="") or type(pos)~="table" or type(pos.vel)~="table" then return end
  local x,y,z=pos.vel[1],pos.vel[2],pos.vel[3]
  if type(x)~="number" or type(y)~="number" or type(z)~="number" then return end
  if pos.tim~=nil then
    if not seen[id] or seen[id].stamp~=pos.tim then seen[id]={stamp=pos.tim,time=t}
    elseif t-seen[id].time>0.6 then return end
  end
  return {pos=pos.pos,speed=math.sqrt(x*x+y*y+z*z)}
end

function GridCrewPulse(sender)
  if sender~=nil then return end -- a custom timer event must only run on the server
  local t,samples=now(),{}
  for id,d in pairs(race.drivers) do
    if d.status=="active" then
      local s=sample(id,t)
      if s then
        s.lane,s.gate,s.penalty,s.waiting=d.inPit,d.nextGate,d.penalty,d.waiting
        samples[id]=s
      end
    end
  end
  if race.sc then samples[race.sc]=sample(race.sc,t) end
  local oldFlag,oldPhase,serial=race.flag,race.phase,race.serial
  local mode=race.control and race.control.mode
  race:tick(t,samples)
  local changed=false
  -- Publish the split as soon as the server sees it. A unicast clock
  -- reply must not be the only driver update until the next 200 ms poll.
  for id,s in pairs(samples) do
    local d=race.drivers[id]
    if d and (s.gate~=d.nextGate or s.lane~=d.inPit or s.penalty~=d.penalty or s.waiting~=d.waiting) then
      changed=true; break
    end
  end
  if changed or race.flag~=oldFlag or race.phase~=oldPhase or race.serial~=serial or (race.control and race.control.mode~=mode) then
    broadcast(t)
  elseif t-checkedAt>=0.2 then
    broadcast(t,false,true)
  end
end

function onInit()
  settings()
  MP.RegisterEvent("onConsoleInput","GridCrewConsole")
  MP.RegisterEvent("onPlayerJoin","GridCrewJoined")
  MP.RegisterEvent("onPlayerDisconnect","GridCrewLeft")
  MP.RegisterEvent("postVehicleEdited","GridCrewEdited")
  MP.RegisterEvent("onVehicleDeleted","GridCrewDeleted")
  MP.RegisterEvent("onVehicleReset","GridCrewReset")
  MP.RegisterEvent("GridCrewCmd","GridCrewCommand")
  MP.RegisterEvent("GridCrewTimer","GridCrewPulse")
  MP.CreateEventTimer("GridCrewTimer",50)
  for pid in pairs(MP.GetPlayers()) do GridCrewJoined(pid) end
  print("[GridCrew] "..service.version.." | gridcrew status / gridcrew admin <playerID> / gridcrew revoke <playerID>")
end
