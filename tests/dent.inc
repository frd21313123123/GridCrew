-- Run only via build.py --lab --dent in an isolated profile, without BeamMP.
local original,elapsed,stage=M.onPreRender,0,0
local samples,fullAt,checkAt={},nil,nil
local function probe(car,method,tag)
  car:queueLuaCommand(string.format("if not extensions.dentProbe then extensions.load('dentProbe') end; extensions.dentProbe.%s(%q)",method,tag))
end
function M.dentSample(tag,fender,door,broken)
  local v,d=physics.status(soloID),state.drivers[1]
  local r={fender=fender,door=door,broken=broken,eligible=v.body,fuel=v.fuel,
    stops=d.stops,penalty=d.penalty,held=v.held,compound=v.compound,time=now}
  samples[tag]=r
  log('I','gcDent',tag..' '..jsonEncode(r))
end
local function run(dt)
  if connected or level~='hirochi_raceway' or not player() or not player():isReady() then return end
  local car=player()
  if car:getJBeamFilename()~='etkc' then return end
  elapsed=elapsed+math.min(.1,dt)
  if elapsed<3 then return end
  assert(elapsed<120,'ETK test timeout at '..stage)
  if stage==0 then
    M.ui({op='load',data={file='@demo',apply=true}})
    M.ui({op='join',data={team=3,name='Test'}})
    M.ui({op='config',data={fullRepair=true,lift=false}})
    M.ui({op='session',data={phase='practice'}})
    M.ui({op='settings',data={cinema=false,gates=false}})
    car:queueLuaCommand("input.event('parkingbrake',1,1); for _,tank in pairs(energyStorage.getStorages()) do if tank.type=='fuelTank' then tank:setRemainingVolume(9) end end")
    stage=1
  elseif stage==1 and elapsed>5 then
    probe(car,'sample','NEW')
    stage=2
  elseif stage==2 and elapsed>6.8 and samples.NEW then
    assert(samples.NEW.eligible==0 and samples.NEW.broken==0)
    probe(car,'strike','fe4r')
    stage=3
  elseif stage==3 and elapsed>9.2 then
    probe(car,'sample','DENT')
    stage=4
  elseif stage==4 and samples.DENT then
    assert(samples.DENT.fender>.01 and samples.DENT.eligible>0)
    M.ui({op='order',data={repair='body'}})
    stage=5
  elseif stage==5 and elapsed>17.6 then
    probe(car,'sample','MID')
    stage=6
  elseif stage==6 and elapsed>28 then
    probe(car,'sample','PART')
    stage=7
  elseif stage==7 and samples.PART then
    assert(samples.MID.fender<samples.DENT.fender and samples.MID.fender>samples.PART.fender)
    assert(samples.PART.fender<.001 and samples.PART.eligible==0 and samples.PART.stops==1)
    assert(not samples.PART.held and samples.PART.fuel>8.8 and samples.PART.fuel<=9)
    probe(car,'strike','d5r')
    stage=8
  elseif stage==8 and elapsed>30.8 then
    probe(car,'sample','HARD')
    stage=9
  elseif stage==9 and samples.HARD then
    assert(samples.HARD.door>.05 and samples.HARD.broken>0)
    M.ui({op='order',data={repair='full',consent=false}})
    stage=10
  elseif stage==10 and elapsed>32 then
    assert(not state.drivers[1].pit)
    M.ui({op='order',data={repair='full',consent=true}})
    stage=11
  elseif stage==11 then
    local pit=state.drivers[1].pit
    if not pit or pit.preview then return end
    assert(math.abs(pit.repairEnd-pit.repairStart-60)<1e-4)
    checkAt=pit.repairEnd
    if now>checkAt-1 then
      fullAt=car:getPosition()
      probe(car,'sample','BEFORE')
      stage=12
    end
  elseif stage==12 and now>=checkAt+5 then
    probe(car,'sample','FULL')
    stage=13
  elseif stage==13 and samples.FULL then
    local pre,after=samples.BEFORE,samples.FULL
    assert(pre.held and pre.broken>0 and pre.door>.05)
    assert(not after.held and after.broken==0 and after.door<.001 and after.eligible==0)
    assert(math.abs(after.fuel-pre.fuel)<.05 and pre.compound==after.compound)
    assert(after.stops==2 and after.penalty==0 and state.drivers[1].pitResult.ok)
    local shift=car:getPosition():distance(fullAt)
    assert(shift<.08)
    log('I','gcDent','PASS shift='..shift)
    stop()
    shutdown(0)
  end
end
function M.onPreRender(dt,sim)
  original(dt,sim)
  local ok,err=xpcall(function() run(sim or dt) end,debug.traceback)
  if not ok then log('E','gcDent',err); shutdown(1) end
end
