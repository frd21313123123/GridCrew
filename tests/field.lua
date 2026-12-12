-- Race-clock load test with 12 occupied team stalls and late observers.
local R,S=require('race'),require('service')
local function mark(x,y,i)
  return {pos={x,y,0},dir={1,0,0},team=i,width=4}
end
for _,series in ipairs({'GT','NASCAR','F1'}) do
  local cfg=S.defaults(series)
  cfg.lift=true
  local race=R.new(S)
  local cars,t={}, {level='mock',name='12',gates={mark(0,0),mark(350,0)},boxes={},
    pitIn=mark(0,-10),pitOut=mark(320,-10)}
  for i=1,12 do
    t.boxes[i]=mark(8*i,-10,i)
    cars[tostring(i)]={pos=t.boxes[i].pos,speed=0}
  end
  assert(race:command('','track',t,0,true))
  assert(race:command('','config',cfg,0,true))
  for i=1,12 do assert(race:command(tostring(i),'join',{team=i},0)) end
  assert(race:command('','session',{phase='practice'},0,true))
  for i=1,12 do
    assert(race:command(tostring(i),'order',{tires=true,compound='Hard',fuel=cfg.refuel and i or 0},0))
  end
  for frame=0,620 do
    local now=frame*.05
    race:tick(now,cars)
    if frame%4==0 then
      local snap=race:snapshot(now)
      assert(#snap.drivers==12)
      for _,d in ipairs(snap.drivers) do
        if frame==36 then
          assert(d.pit and not d.pit.preview and race.occupied[d.team]==d.id)
          local late=S.plan(snap.config,d.pit.order,d.pit.start,d.pit.id,d.pit.lead)
          assert(late.finish==d.pit.finish and #late.wheels==4)
        end
        if d.pit and not d.pit.preview and now>=d.pit.finish then
          assert(race:command(d.id,'report',{pitId=d.pit.id,ok=true},now))
        end
      end
    end
  end
  assert(not next(race.occupied))
  for _,d in pairs(race.drivers) do assert(d.stops==1 and d.pitResult.ok) end
end
