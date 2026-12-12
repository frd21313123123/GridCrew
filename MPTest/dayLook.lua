local M={}
local t,step,nextAt=0,0,4
local poses={
 {'boxes',-169,412,557,-169,412.15,520.6},
 {'stalls',-90,412,642,-90,412.2,520.6},
 {'entrance',288,410,677,288,410.2,520},
 {'exit',-282,410,677,-282,410.2,520},
 {'start',40,490,574,40,490.2,523},
 {'approach',405,361,670,405,361.2,521},
 {'return',-398,350,687,-398,350.2,521},
 {'curve',-600,96,920,-600,96.2,521},
 {'overview',32,80,1700,32,80.2,520},
}
function M.onUpdate(dt)
 local car=be and be:getPlayerVehicle(0)
 if not car or not car:isReady() then return end
 t=t+dt
 if t<nextAt then return end
 if step==0 then
    log('I','gcDay','SPAWN '..car:getJBeamFilename()..' '..tostring(car:getPosition())..' '..tostring(car:getDirectionVector()))
    if ui_visibility then ui_visibility.set(false) end
    commands.setFreeCamera()
 elseif step%2==1 then screenshot.doScreenshot(nil,nil,'screenshots/gc_day_'..poses[(step+1)/2][1],'jpg')
 end
 if step%2==0 then
   local p=poses[step/2+1]
   if not p then shutdown(0); step=step+1000;return end
   local q=quatFromDir(vec3(p[5]-p[2],p[6]-p[3],p[7]-p[4]),vec3(0,0,1))
   core_camera.setPosRot(0,p[2],p[3],p[4],q.x,q.y,q.z,q.w)
   nextAt=t+1.3
 else nextAt=t+.33 end
 step=step+1
end
return M
