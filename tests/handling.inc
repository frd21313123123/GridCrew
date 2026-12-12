local hands,loose,pending
function markWheel(index,kind,scale)
  assert(not pending)
  pending={index=index,part=kind,width=scale.x*.28,r=scale.z*.34}
end
observe=function(name,pos,rotation)
  if name:match('^glove') then
    hands[#hands+1]=pos+rotation(vec3(0,.032,-.083))
  elseif pending then
    assert(name=='wheel')
    local key=pending.index..pending.part
    assert(not loose[key],'duplicate wheel '..key)
    pending.pos=pos
    pending.x=rotation(vec3(1,0,0))
    pending.z=rotation(vec3(0,0,1))
    loose[key],pending=pending,nil
  end
end
local function contact(w)
  local best=99
  for _,p in ipairs(hands) do
    local v=p-w.pos
    local ax=v:dot(w.x)
    local radius=math.sqrt(math.max(0,v:dot(v)-ax*ax))
    local error=math.sqrt(math.max(0,math.abs(ax)-w.width*.5)^2+(radius-w.r)^2)
    if error<best then best=error end
  end
  return best
end
local function test(name,hz,dx,dy,mask,cancel,side,n,late,longFuel,epoch,again,quick,stopY)
  epoch=epoch or 0
  cfg=service.defaults(name)
  if quick then cfg.tireTime=quick end
  cfg.crew=n or cfg.crew
  if longFuel then cfg.fuelRate=1 end
  local order=service.order(cfg,{tires=true,wheelMask=mask,compound='Soft',fuel=name=='F1' and 0 or longFuel or 20})
  local box={team=3,dir={0,1,0},pos={0,0,0}}
  if side then box.crewSpot={side*3.35,0,0} end
  local cue=epoch+1
  local p=service.plan(cfg,order,cue,'preview')
  p.box,p.preview,p.cue=box,true,cue
  local a=service.plan(cfg,order,late and cue or epoch+5,'stop',late and 3 or 0)
  a.box,a.cue=box,cue
  if stopY then a.stopXY={dx,stopY} end
  local previous,delivery,returned={},{},{}
  local checked,miss,peak,fast,spin=0,0,0,0,0
  local finish=(cancel or a.finish)+6.4
  local label=string.format('%s %dfps mask%d x%.2f y%.2f%s',name,hz,mask,dx,dy,cancel and ' cancel '..cancel or '')
  if side then label=label..' side '..side end
  if n then label=label..' crew '..n end
  if late then label=label..' late' end
  if longFuel then label=label..' fuel '..longFuel end
  if epoch>0 then label=label..' next' end
  if quick then label=label..' wall' end
  if stopY then label=label..' anchor '..stopY end
  local wheels={}
  for _,w in ipairs(a.wheels) do wheels[w.index]=w end
  for k=0,math.ceil((finish-epoch)*hz) do
    local t=k/hz+epoch
    origin=vec3(dx,not late and t<epoch+4.5 and (t-epoch-4.5)*10 or dy,.4)
    hands,loose,visible={},{},{}
    crew.beginFrame(1/hz,cfg.crew,{[3]=box})
    if t<cue or t>=(cancel or a.finish) then crew.wait(car,d,t,cfg,box)
    else
      d.pit=t<a.start and p or a
      crew.draw(car,d,t,cfg,{})
    end
    crew.endFrame()
    assert(not pending and visible.body==cfg.crew,'vanished at '..label..' '..t)
    for i=1,4 do
      local w=wheels[i]
      local stock,fresh,old=loose[i..'stored'],loose[i..'fresh'],loose[i..'used']
      if w and t>=cue and t<(cancel or a.finish) then
        local phase=(t-w.start)/(w.finish-w.start)
        assert((not not fresh)==(phase<.648),label..' missing spare '..t)
        if phase<1 then
          assert((not not old)==(phase>.355),label..' missing take-off '..t)
        else
          assert(old or stock or loose[i..'recall'],label..' lost take-off on return '..t)
        end
      elseif t>=finish-.2 or t<cue or not w then
        local depth=stock and stock.pos.x*(side or -1) or 0
        local docked=quick and math.abs(depth-(3.575-.867))<.01 or not quick and depth>2.8
        assert(stock and docked and math.abs(stock.pos.z-stock.r)<.003,label..' loose tyre still in lane '..i..' '..t)
        for other=1,i-1 do
          local peer=loose[other..'stored']
          if peer then
            assert((stock.pos-peer.pos):length()>=stock.r+peer.r,label..' stacked tyres '..i..' and '..other)
          end
        end
      end
    end
    for key,u in pairs(loose) do
      local old=previous[key]
      local w=wheels[u.index]
      if old and w then
        local delta=u.pos-old.pos
        local speed=delta:length()*hz
        fast=math.max(fast,speed)
        if speed>.065 then
          local tarmac=math.abs(u.pos.z-u.r)<.005
          local error=contact(u)
          peak=math.max(peak,error)
          checked=checked+1
          if error>.04 then
            miss=miss+1
            if verbose then print(string.format('   %.3f %s %.3f m gap, speed %.3f',t,key,error,speed)) end
          end
          local phase=(t-w.start)/(w.finish-w.start)
          local inbound=u.part=='fresh' and t<epoch+4
          local outbound=u.part=='used' and phase>.59
          if inbound or outbound then
            assert(tarmac,label..' lifted off the apron '..key..' '..t)
            local length=delta:length()
            local traveled=inbound and delivery or returned
            traveled[u.index]=(traveled[u.index] or 0)+length
            if (u.x-old.x):length()<.0001 and math.abs(delta:dot(u.x))<.0005 then
              local angle=math.acos(math.max(-1,math.min(1,u.z:dot(old.z))))
              assert(math.abs(angle*u.r-length)<.002,label..' sliding '..key..' '..t)
              spin=spin+1
            end
          end
        end
      end
    end
    previous=loose
  end
  if not cancel then
    for i in pairs(wheels) do
      assert((delivery[i] or 0)>.75 and (returned[i] or 0)>.28,label..' wheel '..i..' never returned')
    end
    assert(spin>8)
  end
  print(string.format('%-42s moving=%d gap=%d peak=%.4fm speed=%.2f rolling=%d',label,checked,miss,peak,fast,spin))
  assert(miss==0,label..' tyre moved beyond glove reach')
  assert(fast<7.6,label..' wheel teleported')
  if again then
    -- Keep the real mesh pool, attendants, cart positions and wheel rolls.
    -- Confirm the next driver can collect the spares from the last marks.
    test(name,hz,0,0,again,nil,side,n,false,6,finish+1)
  else crew.clear() end
  return loose
end
if replicas then
  -- The simulated replica may stop several decimetres away from the owner.
  -- Each gets its own pickup pose, but the four return marks must agree.
  for _,side in ipairs({-1,1}) do
    for _,y in ipairs({-2,-.55,0,.7,1.9}) do
      local function driver(delta)
        return test('NASCAR',30,-.27,y+delta,15,nil,side==1 and 1 or nil,
                    nil,false,6,nil,nil,nil,y)
      end
      local original=driver(0)
      for _,delta in ipairs({-.45,.45}) do
        local copy=driver(delta)
        for i=1,4 do
          local key=i..'stored'
          assert((original[key].pos-copy[key].pos):length()<.02,
                 'different return marks '..side..' '..y..' '..delta..' '..i)
        end
      end
    end
  end
end
if edges then
  -- Each stall is valid up to 2.5 m short or long. The Cup jack and the
  -- rear tyre collection path share the wall side on a short stop.
  for _,side in ipairs({-1,1}) do
    for _,x in ipairs({-.65,.04,.72}) do
      for _,y in ipairs({-2.45,-2.05,-1.7,-1.3,-.88,0,.8,1.3,1.65,2.1,2.45}) do
        local again=x==.04 and (y==-2.05 and 15 or y==2.1 and 5 or nil) or nil
        test('NASCAR',30,x,y,15,nil,side==1 and 1 or nil,nil,false,6,nil,again)
      end
    end
  end
  -- The garage wall at Hirochi narrows the crossing between the fuel
  -- hose and the GT changers. Reproduce the 14-second, 10-litre order.
  local cast=castRayStatic
  function castRayStatic(pt,dir,limit)
    if dir.x<-.8 then return math.min(limit,(-3.575-pt.x)/dir.x) end
    if dir.z>-.01 then return limit end
    return cast(pt,dir,limit)
  end
  for _,p in ipairs({{30,-.59,-.14},{60,-.69,-.33},{60,-.73,-.08},{90,-.58,-.22}}) do
    test('GT',p[1],p[2],p[3],15,nil,nil,nil,false,10,nil,nil,14)
  end
  castRayStatic=cast
end
for _,series in ipairs({'GT','NASCAR','F1'}) do
  test(series,30,0,0,15)
  if allMasks then
    for mask=1,14 do test(series,24,0,0,mask) end
  end
  if highRates then
    for _,hz in ipairs({75,120,165}) do
      test(series,hz,0,0,15)
      test(series,hz,-.66,-.48,15)
    end
  end
  if extended then
    test(series,18,0,0,15)
    test(series,30,-1.05,-.15,15)
    test(series,45,-.3,.5,10)
    test(series,24,.4,-.23,5)
    test(series,30,0,0,15,2.1)
    test(series,30,0,0,15,8.48)
    test(series,60,.75,.45,15)
    test(series,30,0,0,15,nil,1)
    test(series,30,0,0,15,nil,nil,nil,true)
    if series=='NASCAR' then
      -- The fueler is still busy when the last pair is fitted. A
      -- changer must fetch the old rear tyre and clear the traffic lane.
      test(series,60,-.65,-.22,15,nil,nil,nil,false,10)
      test(series,30,0,0,15,nil,nil,nil,false,14)
    end
  end
end
