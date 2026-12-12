-- Measurement run in an isolated profile. No gameplay helpers in the release build.
local runFrame=M.onPreRender
local stamp,start,workAt=0,nil,nil
local b=0
local series={'GT','NASCAR','F1','ABORT'}
local lastShot,nextLog=0,0
local sample={}
local fixed,shotAt,idx,slow=nil,-1,1000,false
local shots={.14,1.56,2.1,3.8,5.75,7.2,9.43,11.3,11.68,12.02,12.7,14.4,16.9}
-- Recover contact points from final TSStatic transforms. Targets are local
-- coordinates of the handles in the Blender props, independent of the IK.
local handles={
  nozzle={vec3(-.135,0,0),vec3(.135,0,0)},
  can={vec3(0,-.082,.312),vec3(.155,-.056,0)},
  lever={vec3(-.149,0,.775),vec3(.149,0,.775)},
  airplug={vec3(-.051,-.082,0),vec3(0,.041,0)}
}
local function probe(name,p,c,q)
  if b==0 or c.preview then return end
  if name:match('^glove') and not name:match('Left$') then
    sample.palm=p+q*vec3(0,.032,-.083)
    sample.owner=c.person
  elseif name=='gun' and sample.owner==c.person and sample.palm then
    sample.gun=math.max(sample.gun or 0,(sample.palm-p):length())
    local socket=p+q*vec3(0,.221,.083)
    local nearest=math.huge
    for _,h in ipairs(c.wheels) do
      nearest=math.min(nearest,(socket-(h.center+h.out*(.151*h.scale.x))):length())
    end
    sample.socket=math.max(sample.socket or 0,nearest)
  end
  if handles[name] then
    sample.held={prop=name,p=p,q=q}
  elseif name=='body' then
    sample.tool,sample.held=sample.held,nil
  elseif sample.tool and name:match('^glove') then
    local tool=sample.tool
    local hand=handles[tool.prop][name:match('Left$') and 1 or 2]
    if hand then
      local r=((p+q*vec3(0,.032,-.083))-(tool.p+tool.q*hand)):length()
      sample[tool.prop]=math.max(sample[tool.prop] or 0,r)
    end
  end
  if b~=3 and c.person==(b==2 and 5 or 4) then
    if name=='boot' then sample.foot=sample.foot or p
    elseif name=='body' then sample.body=p end
  end
  if name=='stand' then sample.stand=p end
  if name=='nozzle' or name=='can' then
    sample.tip=p+q*(name=='nozzle' and vec3(0,.195,0) or vec3(0,.3,.253))
    sample.gap=(sample.tip-c.testCap):length()
  end
  if name=='airfoot' then sample.pad=p end
  if name=='saddle' then sample.saddle=p end
  if name=='jack' then sample.jack=p end
  if name=='airjack' then sample.jack=p end
  if name:match('^helmet') then sample.count=(sample.count or 0)+1 end
  if name=='wheel' then sample.wheel=sample.wheel or p end
end
crew.probe=probe
if M.clip then
  crew.sfx=function(t,name,vol,pitch,pos)
    if b<1 or b>3 then return end
    local v=pos-core_camera.getPosition()
    local pan=v:dot(core_camera.getForward():cross(vec3(0,0,1)))/math.max(.001,v:length())
    log('I','gcMix',string.format('%d %.5f %s %.4f %.5f %.3f %.3f',b,t,name,vol,pitch,v:length(),pan))
  end
end
local function launch()
  b=b+1
  if not series[b] then stop(); shutdown(0);return end
  M.ui({op='preset',data={series=b==4 and 'GT' or series[b]}})
  M.ui({op='config',data={tireTime=b==3 and 3.2 or 12, fuelRate=1,lift=true}})
  M.ui({op='order',data={tires=true,compound='Soft',fuel=b~=3 and 14 or 0,repair='none'}})
  lastShot,nextLog=0,0
  fixed,shotAt,workAt=nil,-1,nil
  start=stamp
end
local function run(dt)
  if not level or level~='hirochi_raceway' or not player() or not player():isReady() then return end
  stamp=stamp+dt
  if stamp<2 then return end
  if stamp>100 then log('E','gcJacks','Timeout'); stop(); shutdown(1);return end
  if not start then
    M.ui({op='load',data={file='@demo',apply=true}})
    M.ui({op='join',data={team=3,name='Test'}})
    M.ui({op='session',data={phase='practice'}})
    player():queueLuaCommand("for _,tank in pairs(energyStorage.getStorages()) do if tank.type=='fuelTank' then tank:setRemainingVolume(6) end end")
    commands.setFreeCamera()
    if ui_visibility then ui_visibility.set(false) end
    start=stamp
  elseif b==0 then
    if stamp>6 then launch() end
  elseif stamp-start>(b==4 and 11 or b==3 and 12 or 24) then
    log('I','gcJacks','END '..series[b]..' '..jsonEncode(state.drivers[1])..' '..jsonEncode(physics.status(soloID)))
    assert(not physics.status(soloID).held and state.drivers[1].stops==math.min(b,3))
    launch()
  else
    local d=state.drivers[1]
    local car=player()
    if d.pit and not d.pit.preview then workAt=d.pit.ready end
    local t=workAt and now-workAt or stamp-start-1.79
    if M.clip then
      local filming=b==1 and (t<6.56 or (t>10 and t<13.45)) or b==2 and t>1 and t<5.96 or b==3 and t<4.6
      if filming~=slow then
        slow=filming
        simTimeAuthority.setInstant(slow and .25 or 1)
      end
    end
    if b==4 and t>3.1 and d.pit then M.ui({op='abort',data={}}) end
    local p=car:getPosition()
    local f=car:getDirectionVector()
    local u=vec3(0,0,1)
    local x=f:cross(u)
    if not fixed then fixed={p=p,x=x,f=f} end
    p,x,f=fixed.p,fixed.x,fixed.f
    local pos,target
    if b==1 and t<5 then
      target=p-x*1.31-f*1.63+u*.536
      pos=p-x*3.10+f*.42+u*1.24
    elseif b==1 and t<8 then
      target=p-x*1.32-f*1.68+u*.536
      pos=p-x*1.4-f*5+u*.86
    elseif b==1 then
      target=p-x*1.27+f*1.1+u*.232
      pos=p-x*1.58+f*2.26+u*1.26
    elseif b==2 then
      local side=t<7 and 1 or -1
      pos=p+x*(side*(side>0 and 4.38 or 3.03))+f*.82+u*1.24
      target=p+x*(side*1.05)+u*.21
    else
      pos=p+x*3.67+f*4.72+u*1.67
      target=p+x*.42+u*.46
    end
    local q=quatFromDir(target-pos,u)
    core_camera.setPosRot(0,pos.x,pos.y,pos.z,q.x,q.y,q.z,q.w)
    p=car:getPosition()
    if M.clip and b~=4 and t>=0 and t>=shotAt then
      local span=(b==1 and (t<6.45 or (t>10.23 and t<13.39))) or (b==2 and t>1.3 and t<5.85) or (b==3 and t<4.4)
      if span then
        local cut=b==1 and (t<6.45 and 1 or 2) or b+1
        local filename=string.format('gc_movie_%04d',idx)
        screenshot.doScreenshot(nil,nil,'screenshots/'..filename,'jpg')
        log('I','gcFilm',string.format('%s %d %.5f',filename,cut,t))
        idx=idx+1
      end
      shotAt=(math.floor(t*24)+1)/24
    elseif not M.clip and b~=4 and t>=(shots[lastShot+1] or 1e5) then
      lastShot=lastShot+1
      screenshot.doScreenshot(nil,nil,'screenshots/gc_'..series[b]..'_'..lastShot,'jpg')
    end
    if stamp>=nextLog then
      nextLog=stamp+.018
      local up=car:getDirectionVectorUp()
      local function z(v) return v and v.z or 0 end
      local heading=car:getDirectionVector()
      local yaw=math.deg(math.atan2(f:cross(heading).z,heading.x*f.x+heading.y*f.y))
      local offset=math.sqrt((p.x-fixed.p.x)^2+(p.y-fixed.p.y)^2)
      log('I','gcJacks',string.format('H,%s,%.5f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f',series[b],t,sample.nozzle or -1,sample.can or -1,sample.lever or -1,sample.airplug or -1,sample.gun or -1,sample.socket or -1))
      log('I','gcJacks',string.format('S,%s,%.5f,%.6f,%.5f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%d,%.8f,%.6f,%.6f',series[b],t,p.z,car:getVelocity().z,up:dot(x),z(sample.foot),z(sample.body),z(sample.tip),z(sample.stand),z(sample.jack),z(sample.pad),z(sample.wheel),sample.count or 0,sample.gap or -1,yaw,offset))
    end
  end
end
function M.onPreRender(dt,sim)
  sample={}
  runFrame(dt,sim)
  local ok,err=xpcall(function() run(sim or dt) end,debug.traceback)
  if not ok then log('E','gcJacks',err); shutdown(1) end
end
