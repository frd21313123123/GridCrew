local S=require('service')
do
  local cfg=S.defaults('NASCAR')
  local o=S.order(cfg,{tires=true,profile={fuel={-1,4,0.7},jack={10,200,-302},unknown=true}})
  assert(o.profile.fuel[2]==4 and o.profile.jack[2]==30 and o.profile.jack[3]==-8 and not o.profile.unknown)
  assert(not S.order(cfg,{fuel=2,profile={jack={'a',2,3},fuel='bad'}}).profile)
end
for _,name in ipairs({'F1','NASCAR','GT'}) do
  local c=S.defaults(name)
  assert(not S.order(c,{repair='full'}))
  assert(not S.order(c,{}))
  assert(not S.order(c,{repair='wing'}))
  assert(not S.order(c,{wing=true}))
  assert(not S.order(c,{tires=true,wing=true}).wing)
  for _,bad in ipairs({0,-2,16,1.2,'bad',false}) do assert(not S.order(c,{tires=true,wheelMask=bad})) end
  for mask=1,15 do
    local part=S.plan(c,assert(S.order(c,{tires=true,wheelMask=mask})),0,'one')
    local total=0
    for _,w in ipairs(part.wheels) do
      total=total+2^(w.index-1)
      assert(w.finish<=part.tireEnd and w.finish>w.start)
    end
    assert(total==mask)
    if name=='NASCAR' and mask==5 then assert(part.side==-1) end
    if name=='NASCAR' and mask==10 then assert(part.side==1) end
  end
  local o=S.order(c,{tires=true,compound='Soft',fuel=10})
  assert((o==nil)==(name=='F1'))
  c=S.config(c,{refuel=true,fullRepair=true,parallel=false})
  assert(not S.order(c,{repair='full'}))
  assert(not S.order(c,{repair='full',consent='true'}))
  local p=S.plan(c,S.order(c,{tires=true,repair='full',consent=true,fuel=-1,space=30}),100,'123')
  assert(p.order.consent and S.order(c,p.order).consent)
  assert(#p.wheels==4 and p.tireEnd==p.fuelStart and p.fuelEnd==p.repairStart)
  assert(p.finish-p.repairEnd==4 and math.abs(p.repairEnd-p.repairStart-60)<1e-6)
  assert(math.abs(p.fuelEnd-p.fuelStart-1.6-30/c.fuelRate)<1e-6)
  if name=='NASCAR' then assert(p.wheels[1].index==2 and p.wheels[2].index==4 and p.wheels[3].start>=p.wheels[2].finish)
  elseif name=='GT' then assert(p.wheels[2].start>=p.wheels[1].finish)
  else assert(p.wheels[4].start==p.wheels[1].start) end
end
assert(S.config(nil,{laps=0/0}).laps==5)
