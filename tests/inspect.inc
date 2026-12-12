-- Inspect only the active test car in a disposable BeamNG profile.
local runFrame=M.onUpdate
local stamp=0
local function reportWheel(objID,v)
  local function num(a) return type(a)=='table' and (#a..'/'..tostring(a[0])..'/'..tostring(a[1])) or tostring(a) end
  if not v then return end
  for i=0,3 do
    local wd=v.wheels[i]
    if wd then
      local m={idx=i}
      for k,d in pairs(wd) do if i==0 or k=='name' or k=='node1' or k=='node2' or k=='nodes' then m[k]=num(d) end end
      if wd.nodes then
        for j,n in ipairs({wd.node1,wd.node2,wd.nodes[1],wd.nodes[2],wd.nodes[3],wd.nodes[4]}) do
          m['point'..j]=tostring(v.nodes[n].pos)
        end
      end
      log('I','gcInspect','W '..jsonEncode(m))
    end
  end
  local links={}
  for i=0,3 do
    local h=v.wheels[i]
    if h then
      for _,n in pairs(h.nodes or {}) do links[n]=h.name..'_hub' end
      for _,n in pairs(h.treadNodes or {}) do links[n]=h.name..'_tire' end
    end
  end
  for k,fb in pairs(v.flexbodies or {}) do
    local group={}
    for _,n in pairs(fb._group_nodes or {}) do
      if links[n] then group[links[n]]=(group[links[n]] or 0)+1 end
    end
    if next(group) then log('I','gcInspect','G '..jsonEncode({name=fb.mesh,path=fb.partPath,group=group})) end
    local a=tostring(fb.mesh)
    if a:find('wheel') or a:find('tire') or a:find('brake') or a:find('lugnut') or a:find('rim_') then
      local ix=fb._group_nodes and fb._group_nodes[1]
      local car=getObjectByID(objID)
      log('I','gcInspect','F '..jsonEncode({k,fb.fid or -1,a,fb.originalMesh or '',fb.partPath or '',num(fb._group_nodes),ix and tostring(v.nodes[ix].pos) or '-',fb.pos or {},fb.rot or {},car and fb.fid and car:getMeshAlpha(a) or -1}))
    end
  end
end
local function inspect(dt)
  local car=player()
  if not car or not car:isReady() then return end
  local t=stamp
  stamp=stamp+dt
  if t<2 and stamp>=2 then
    local id=car:getID()
    local v=core_vehicle_manager.getVehicleData(id).vdata
    reportWheel(id,v)
    for i=0,3 do
      local ax=car:getWheelAxisNodes(i)
      local w=v.wheels[i]
      log('I','gcInspect','A '..tostring(w.name)..' '..jsonEncode(ax)..' '..tostring(car:getNodePosition(ax[1]))..' '..tostring(car:getNodePosition(ax[2]))..' '..tostring(car:getNodePosition(w.nodes[1]))..' '..tostring(car:getDirectionVector()))
    end
  end
  if stamp>3 then stop(); shutdown(0) end
end
function M.onUpdate(dt,sim)
  runFrame(dt,sim)
  local ok,err=xpcall(function() inspect(sim or dt) end,debug.traceback)
  if not ok then log('E','gcInspect',err); shutdown(1) end
end
