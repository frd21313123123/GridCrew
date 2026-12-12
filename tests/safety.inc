-- Disposable Daytona profile. Exercise a physical ETK independently from
-- the player car. This module is never imported by the public game client.
local before=M.onPreRender
local t,stage,nextSample=0,0,0
local identity,previous,travel,captured=nil,nil,0,{}
local priorMode,lastCommand,done=nil,0,nil
local function marker(s) log('I','gcSafety',s) end
local function shoot(name)
  if captured[name] then return end
  captured[name]=true
  screenshot.doScreenshot(nil,nil,'screenshots/gc_safety_'..name,'jpg')
end
local function flag(name)
  M.ui({op='flag',data={flag=name,target='solo'}})
  lastCommand=t
end
local function run(dt)
  local car=player()
  if not (level=='daytonaspeedway' and car and car:isReady()) then return end
  t=t+dt
  if t<3 then return end
  assert(t<360,'Daytona timeout '..stage..' '..tostring(message))
  if stage==0 then
    marker('BEGIN '..service.version)
    local layout=ui_appLayouts.getCurrentLayout() or {}
    local apps=deepcopy(layout.apps or {})
    local exists=false
    for _,app in ipairs(apps) do if app.appName=='gridCrew' then exists=true end end
    if not exists then
      table.insert(apps,{appName='gridCrew',placement={left='22px',top='68px',width='380px',height='490px',position='absolute'}})
      local filename=ui_appLayouts.createLayout({title='GridCrew SC',type='freeroam',apps=apps})
      if filename then ui_appLayouts.setUsedLayout(filename) end
    end
    M.ui({op='load',data={file='@daytona',apply=true}})
    M.ui({op='join',data={team=3}})
    M.ui({op='preset',data={series='NASCAR'}})
    M.ui({op='session',data={phase='practice'}})
    car:queueLuaCommand("input.event('parkingbrake',1,1)")
    showGates=false
    commands.setFreeCamera()
    stage=1
    return
  end
  local c=state.control
  assert(c and c.mode~='fault' and state.flag~='VSC','unexpected fallback '..tostring(c and c.mode))
  local vehicle=director.vehicle()
  local s=director.sample()
  if not vehicle or not s or not vehicle:isReady() then assert(t<16,'vehicle never spawned') return end
  assert(car:getID()~=vehicle:getID(),'player focus changed')
  assert(vehicle.playerUsable==false,'pace car must not be a player vehicle')
  identity=identity or vehicle:getID()
  assert(identity==vehicle:getID(),'new SC id')
  local p=vec3(s.pos)
  local delta=previous and previous:distance(p) or 0
  assert(delta<8,'SC discontinuity '..delta)
  travel=travel+delta
  previous=p
  local distance=p:distance(vec3(track.scBay.pos))
  if c.mode~=priorMode or t>=nextSample then
    marker(string.format('%.3f %s %s %.2f %.2f %.2f %.2f m/s %.1f m bay %.2f m',t,state.flag,c.mode,p.x,p.y,p.z,s.speed,travel,distance))
    priorMode,nextSample=c.mode,t+4
  end
  local front=vehicle:getDirectionVector()
  local range=front:cross(vec3(0,0,1))
  local eye=p+front*6-range*6+vec3(0,0,2.4)
  if t>5.35 and t<6.45 then eye=p-front*3.5+range*.75+vec3(0,0,1.66) end
  local q=quatFromDir(p+vec3(0,0,.7)-eye,vec3(0,0,1))
  core_camera.setPosRot(0,eye.x,eye.y,eye.z,q.x,q.y,q.z,q.w)
  if stage==1 and t>5 then
    assert(c.mode=='ready' and distance<1.6 and s.speed<.4)
    M.ui({op='box'})
    stage=2
  elseif stage==2 and t>5.87 and t<6.4 then
    shoot('lamp')
  elseif stage==2 and t>7 then
    assert(#engine.logbook==0,'spurious incident at practice spawn')
    shoot('ready')
    flag('doubleYellow')
    stage=3
  elseif stage==3 and t>8 then
    shoot('yellow')
    if t>10 then
      flag('green')
      flag('blue')
      stage=4
    end
  elseif stage==4 and t>11 then
    shoot('blue')
    if t>12 then flag('red') stage=5 end -- a global red overrides the personal flag
  elseif stage==5 and t>13 then
    shoot('red')
    if t>15 then flag('green') stage=6 end
  elseif stage==6 and t>16 then
    shoot('green')
    if t>18 then
      assert(s.speed<.5 and distance<1.6,'car did not stay in bay')
      flag('SC')
      stage=7
    end
  elseif stage==7 and t>19 then
    shoot('call')
    if s.speed>7 and distance>23 then shoot('depart') end
    if distance>150 then shoot('flash') end
    if c.mode=='collect' then
      assert(state.flag=='SC' and s.speed>5)
      shoot('merge')
      M.ui({op='restart'})
      lastCommand=t
      stage=8
    end
  elseif stage==8 then
    if t-lastCommand>1 then shoot('recall') end
    if c.mode=='pit' then
      assert(travel>3000 and distance>200,'missing lap')
      stage=9
    end
  elseif stage==9 then
    if state.flag=='green' then shoot('return') end
    if c.mode=='ready' then
      assert(state.flag=='green' and distance<2.1 and s.speed<.6)
      done=t
      stage=10
    end
  elseif stage==10 and t-done>2 then
    shoot('park')
    assert(s.speed<.4 and distance<2.1)
    if t-done>2.7 then
      marker(string.format('OK id %d travel %.1f m bay %.2f m',identity,travel,distance))
      stop();shutdown(0)
    end
  end
end
function M.onPreRender(dt,sim)
  before(dt,sim)
  local ok,err=xpcall(function() run(sim or dt) end,debug.traceback)
  if not ok then log('E','gcSafety',err);stop();shutdown(1) end
end
