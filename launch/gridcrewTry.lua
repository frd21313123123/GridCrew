-- Optional one-session launcher. Only loaded via -onLevelLoad_ext gridcrewTry.
local M = {}
local elapsed,done,preview,prepared = 0,false,false,false
local function start(car)
  local gc=extensions.gridcrew_main
  local ui=ui_appLayouts
  local layout=ui.getCurrentLayout() or {}
  local apps=deepcopy(layout.apps or {})
  local exists=false
  for _,app in ipairs(apps) do if app.appName=='gridCrew' then exists=true end end
  if not exists then
    table.insert(apps,{appName='gridCrew',placement={left='22px',top='68px',width='435px',height='520px',position='absolute'}})
    local filename=ui.createLayout({title='GridCrew',type='freeroam',apps=apps})
    if filename then ui.setUsedLayout(filename) end
    log('I','GridCrewQuick','Layout '..tostring(filename))
  end
  gc.ui({op='load',data={file='@demo',apply=true}})
  gc.ui({op='join',data={team=3,name='Пилот'}})
  gc.ui({op='config',data={practice=60,lift=true}})
  gc.ui({op='session',data={phase='practice'}})
  gc.ui({op='settings',data={cinema=true,gates=true}})
  if car:getJBeamFilename()=='scintilla' then
    car:queueLuaCommand("for _,tank in pairs(energyStorage.getStorages()) do if tank.type=='fuelTank' then tank:setRemainingVolume(math.min(10,tank.remainingVolume)) end end")
  end
  local pos=car:getPosition()
  log('I','GridCrewQuick','Practice T3 '..car:getJBeamFilename()..' at '..tostring(pos))
end
function M.onUpdate(dt)
  if preview or not be or not getCurrentLevelIdentifier or getCurrentLevelIdentifier()~='hirochi_raceway' then return end
  if MPCoreNetwork and MPCoreNetwork.isMPSession and MPCoreNetwork.isMPSession() then preview=true;return end
  local car=be:getPlayerVehicle(0)
  if not car or not car:isReady() or not ui_appLayouts or not extensions.gridcrew_main then return end
  elapsed=elapsed+dt
  if elapsed>2.5 and not done then
    done=true
    local ok,err=pcall(start,car)
    if not ok then log('E','GridCrewQuick',tostring(err)) end
  elseif elapsed>5.1 and done and not prepared then
    prepared=true
    guihooks.trigger('GridCrewQuickSetup',{})
  elseif elapsed>6.5 and done then
    preview=true
    if screenshot then screenshot.doScreenshot(nil,nil,'temp/gridcrew-start-check','jpg') end
    log('I','GridCrewQuick','Ready for driver')
  end
end
return M
