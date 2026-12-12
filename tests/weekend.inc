-- Live practice, timed qualification and two-lap race in an isolated userpath.
local frame,elapsed,stage,nextLog=M.onUpdate,0,0,0
local last,orders,post={},{},{}
local seeded=false
local signals={}
local function check(dt)
  if level~='hirochi_raceway' or not player() or not player():isReady() then return end
  elapsed=elapsed+dt
  if elapsed<3 then return end
  if stage==3 then
    for _,d in ipairs(state.drivers) do
      local car=bots.get(d.id)
      local v=car and physics.status(car:getID())
      local row=signals[d.id] or {}
      signals[d.id]=row
      if d.pit and d.pit.preview and not d.inPit and not row.call then row.call=elapsed end
      if d.inPit and not row.entry then row.entry=elapsed end
      if v and v.limiter and not row.limited then row.limited=elapsed end
      if row.limited and not d.inPit and v and not v.limiter and not row.exit then
        row.exit=elapsed
        row.fit=d.fit
        log('I','gcWeekend','PIT '..d.id..' '..jsonEncode(row))
      end
    end
  end
  if stage==0 then
    if ui_visibility then ui_visibility.set(false) end
    M.ui({op='load',data={file='@demo',apply=true}})
    M.ui({op='config',data={practice=1,qualifying=3,mandatory=1,lift=true,laps=2,tireTime=14,rolling=false}})
    M.ui({op='bots',data={count=2}})
    M.ui({op='session',data={phase='practice'}})
    stage=1
  elseif elapsed>655 then
    log('E','gcWeekend','Timeout '..jsonEncode(state))
    stop(); shutdown(1);return
  elseif state.phase=='finished' then
    log('I','gcWeekend','RESULT '..jsonEncode(state))
    if stage==3 then
      assert(#state.drivers==2 and orders['bot-1'] and orders['bot-2'])
      assert(orders['bot-1'].fuel==0 and orders['bot-2'].fuel==-1)
      for _,d in ipairs(state.drivers) do
        assert(d.lap==2 and d.stops==1 and d.penalty==0 and d.pitResult and d.pitResult.ok)
        assert(post[d.id] and post[d.id].compound=='Soft' and not post[d.id].held)
        assert(signals[d.id] and signals[d.id].exit and post[d.id].mounted)
      end
      stop(); shutdown(0);return
    end
    if stage==2 then
      for _,d in ipairs(state.drivers) do assert(d.best and d.best>0) end
    end
    M.ui({op='session',data={phase=stage==1 and 'qualifying' or 'race'}})
    stage=stage+1
  elseif stage==3 and not seeded and now>state.startAt-3 then
    -- Different starting fuel loads. The cars request their own stops.
    bots.get('bot-2'):queueLuaCommand("for _,tank in pairs(energyStorage.getStorages()) do if tank.type=='fuelTank' then tank:setRemainingVolume(tank.capacity*.12) end end")
    seeded=true
  elseif elapsed>=nextLog then
    nextLog=elapsed+1
    for _,d in ipairs(state.drivers) do
      local car=bots.get(d.id)
      if car then
        local p=car:getPosition()
        if stage==3 and d.order and not orders[d.id] then
          orders[d.id]=d.order
          log('I','gcWeekend','ORDER '..d.id..' '..jsonEncode(d.order))
        end
        if stage==3 and d.stops>0 and not post[d.id] and not d.inPit and d.status=='active' and not physics.status(car:getID()).limiter then
          post[d.id]=physics.status(car:getID())
          log('I','gcWeekend','CAR '..d.id..' '..jsonEncode(post[d.id]))
        end
        local activity=d.pit and (d.pit.preview and 'enter' or 'work') or d.inPit and 'exit' or d.order and 'box' or d.status
        local key=state.phase..d.nextGate..activity
        if key~=last[d.id] or d.inPit or elapsed%5<1 then
          log('I','gcWeekend',string.format('%.1f %s %s %.1f %.1f %.1f v%.1f gate%d lap%d stops%d penalty%d %s %s',elapsed,d.id,state.phase,p.x,p.y,p.z,car:getVelocity():length(),d.nextGate,d.lap,d.stops,d.penalty,activity,state.flag))
          if key~=last[d.id] and d.id=='bot-1' and d.pit then screenshot.doScreenshot(nil,nil,'screenshots/bot_'..activity,'jpg') end
        end
        last[d.id]=key
      end
    end
  end
end
function M.onUpdate(dt,sim)
  frame(dt,sim)
  local ok,err=xpcall(function() check(sim or dt) end,debug.traceback)
  if not ok then log('E','gcWeekend',err); shutdown(1) end
end
