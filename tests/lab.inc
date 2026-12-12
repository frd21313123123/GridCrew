-- Local smoke harness used exclusively by build.py --lab in an isolated userpath.
local runFrame=M.onUpdate
local testTime,stage,watch=0,0,0
local baseHeight=0
local function lab(dt)
  watch=watch+dt
  if watch>280 then log('E','gcLab','Timeout'); shutdown(1); return end
  if not level or level~='hirochi_raceway' or not player() or not player():isReady() then return end
  testTime=testTime+dt
  if testTime<2 then return end
  if stage==0 then
    log('I','gcLab','START '..player():getJBeamFilename())
    M.ui({op='load',data={file='@demo',apply=true}})
    M.ui({op='join',data={team=3,name='Пилот'}})
    M.ui({op='session',data={phase='practice'}})
    if ui_appLayouts then
      local name=ui_appLayouts.createLayout({title='GC Test',type='freeroam',apps={{appName='gridCrew',
        placement={left='16px',top='44px',width='411px',height='490px',position='absolute'}}}})
      if name then ui_appLayouts.setUsedLayout(name) end
    end
    if player():getJBeamFilename()=='etkc' then
      M.ui({op='preset',data={series='F1'}})
    else
      player():queueLuaCommand("for _,tank in pairs(energyStorage.getStorages()) do if tank.type=='fuelTank' then tank:setRemainingVolume(10) end end")
    end
    stage=1
  elseif stage==1 and testTime>3 and testTime<6 then
    log('I','gcLab','UI mounted: '..tostring(visible))
    stage=11
  elseif stage==11 and testTime>7 then
    log('I','gcLab','STATUS '..jsonEncode(physics.status(soloID)))
    M.ui({op='config',data={tireTime=12,fuelRate=1,fullRepair=true,fullTime=10,lift=true}})
    if player():getJBeamFilename()=='etkc' then
      M.ui({op='order',data={tires=true,compound='Soft',fuel=0,repair='none'}})
    else
      M.ui({op='order',data={tires=true,compound='Soft',fuel=8,repair='full',consent=true}})
    end
    local pos=player():getPosition()
    baseHeight=pos.z
    cinema=true
    stage=2
  elseif stage==2 and testTime>12.2 then
    log('I','gcLab','Raised '..(player():getPosition().z-baseHeight))
    screenshot.doScreenshot(nil,nil,'screenshots/gc_mid','jpg')
    log('I','gcLab','MID '..jsonEncode(state.drivers[1])..' '..jsonEncode(physics.status(soloID)))
    stage=3
  elseif stage==3 and testTime>15 then
    log('I','gcLab','Height '..(player():getPosition().z-baseHeight))
    screenshot.doScreenshot(nil,nil,'screenshots/gc_wheel','jpg')
    stage=31
  elseif stage==31 and testTime>29 then
    screenshot.doScreenshot(nil,nil,'screenshots/gc_repair','jpg')
    stage=4
  elseif stage==4 and testTime>39 then
    log('I','gcLab','After stop '..(player():getPosition().z-baseHeight))
    log('I','gcLab','END '..jsonEncode(state.drivers[1])..' '..jsonEncode(physics.status(soloID)))
    M.ui({op='preset',data={series='NASCAR'}})
    M.ui({op='config',data={lift=true}})
    M.ui({op='order',data={tires=true,compound='Hard',fuel=5,repair='none'}})
    stage=41
  elseif stage==41 and testTime>44 then
    screenshot.doScreenshot(nil,nil,'screenshots/gc_cup','jpg')
    stage=42
  elseif stage==42 and testTime>56 then
    log('I','gcLab','CUP '..jsonEncode(state.drivers[1])..' '..jsonEncode(physics.status(soloID)))
    M.ui({op='config',data={rolling=false}})
    M.ui({op='bots',data={count=1}})
    M.ui({op='session',data={phase='qualifying'}})
    stage=5
  elseif stage==5 and testTime>60 then
    M.ui({op='session',data={phase='race'}})
    stage=6
  elseif stage==6 and testTime>67 then
    M.ui({op='flag',data={flag='SC'}})
    stage=7
  elseif stage==7 and testTime>79 then
    log('I','gcLab','SC telemetry '..jsonEncode(director.sample()))
    log('I','gcLab','SC '..jsonEncode(state))
    M.ui({op='session',data={phase='finished'}})
    stage=8
  elseif stage==8 and testTime>83 then
    log('I','gcLab','FINISH '..jsonEncode(state))
    engine:remove('solo',now)
    M.ui({op='config',data={laps=1,rolling=false}})
    M.ui({op='session',data={phase='race'}})
    stage=9
  elseif stage==9 and testTime>85 then
    local d=state.drivers[1]
    if d and d.nextGate~=M.labGate then
      log('I','gcLab','GATE '..d.nextGate..' '..d.status..' '..d.lap)
      M.labGate=d.nextGate
    end
    if state.phase~='finished' and testTime<250 then return end
    log('I','gcLab','LAP '..jsonEncode(state))
    stop()
    shutdown(0)
  end
end
function M.onUpdate(dt,sim)
  runFrame(dt,sim)
  local ok,err=xpcall(function() lab(dt) end,debug.traceback)
  if not ok then log('E','gcLab',err); shutdown(1) end
end
