-- Disposable ETK test build only. Measure actual node movement, independently
-- of GridCrew's own diagnosis. Never call setBeamLength to manufacture a dent.
local M={}
local nodes,clean={},{}
local hit,power,time
local function position(name)
  return obj:getNodePositionRelative(assert(nodes[name],name))
end
local function displacement(name)
  return position(name):distance(clean[name])
end
function M.sample(tag)
  if tag=='NEW' then
    for _,n in pairs(v.data.nodes) do if n.name then nodes[n.name]=n.cid end end
    clean.fe4r,clean.d5r=position('fe4r'),position('d5r')
  end
  local broken=0
  for _,b in pairs(v.data.beams) do if obj:beamIsBroken(b.cid) then broken=broken+1 end end
  obj:queueGameEngineLua(string.format("extensions.gridcrew_main.dentSample(%q,%.10f,%.10f,%d)",
    tag,displacement('fe4r'),displacement('d5r'),broken))
end
function M.strike(name)
  if name=='d5r' then
    local cid
    for _,b in pairs(v.data.beams) do
      local part=(b.partOrigin or ''):lower()
      if part:find('bumper_r') and (b.beamType or 0)==0 and obj:getBeamRestLength(b.cid)>.23
        and (not cid or b.cid<cid) then cid=b.cid end
    end
    obj:breakBeam(assert(cid))
  end
  hit,power,time=name,name=='fe4r' and 18000 or 20000,0
  enablePhysicsStepHook()
end
function M.onPhysicsStep(dt)
  if not hit then return end
  time=time+dt
  if time>.034 or displacement(hit)>.094 then hit=nil;return end
  local inward=-obj:getDirectionVector():cross(obj:getDirectionVectorUp())
  obj:applyForceVector(nodes[hit],inward*(power*math.sin(math.pi*time/.034)))
end
return M
