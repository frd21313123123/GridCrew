-- Observer/owner bench in two disposable test profiles. Not a game mod.
-- Keep the physical measurement independent of gridcrewService.
local M={}
local clean,initial,nodes,hit,force,stroke

local function position(id)
  return obj:getNodePositionRelative(id)
end

function M.inspect(tag)
  if tag=='NEW' then
    clean,initial,nodes,hit,force={},{},{},nil,nil
    for _,n in pairs(v.data.nodes) do
      if n.name then nodes[n.name]=n.cid end
      clean[n.cid]=position(n.cid)
    end
    for _,b in pairs(v.data.beams) do initial[b.cid]=obj:getBeamRestLength(b.cid) end
  end
  if not clean then return end
  local info={broken=0,plastic=0,hit=hit and position(hit):distance(clean[hit]) or 0}
  for _,b in pairs(v.data.beams) do
    local id=b.cid
    if obj:beamIsBroken(id) then
      info.broken=info.broken+1
    elseif math.abs(obj:getBeamRestLength(id)-initial[id])>.0005 then
      info.plastic=info.plastic+1
    end
  end
  log('I','gcDent',tag..' '..jsonEncode(info))
end

function M.strike(door)
  if not nodes or force then return end
  hit=assert(nodes[door and 'd5r' or 'fe4r'])
  stroke,force=0,door and 20000 or 18000
  if door then
    for _,b in pairs(v.data.beams) do
      if (b.partOrigin or ''):lower():find('bumper_r') and (b.beamType or 0)==0
        and not obj:beamIsBroken(b.cid) and obj:getBeamRestLength(b.cid)>.23 then
        obj:breakBeam(b.cid)
        break
      end
    end
  end
  enablePhysicsStepHook()
end

function M.onPhysicsStep(dt)
  if not force then return end
  stroke=stroke+dt
  if stroke>.034 or position(hit):distance(clean[hit])>.094 then force=nil;return end
  local inward=-obj:getDirectionVector():cross(obj:getDirectionVectorUp())
  obj:applyForceVector(hit,inward*(force*math.sin(math.pi*stroke/.034)))
end
return M
