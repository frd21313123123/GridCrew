-- Reuse a 28.843 s sequence of recorded ETK K-Series wheel loads (0.6.0).
-- The same severe corner, skid and braking sequence repeats until a failure.
-- This tests vehicle Lua with recorded inputs, not the engine's tyre solver.
local rubber=require('vehicle/gridcrew/tyres')
local frames={}
for line in io.lines('tests/evidence/etk-wear-cycle.csv') do
  if line:match('^%d') then
    local fields={}
    for token in line:gmatch('[^,]+') do fields[#fields+1]=assert(tonumber(token)) end
    local t,speed,id=fields[1],fields[2],fields[3]
    assert(#fields==13 and id>=0 and id<=3)
    if id==0 then frames[#frames+1]={t=t,speed=speed,reading={}} end
    local f=frames[#frames]
    assert(f.t==t and not f.reading[id])
    f.reading[id]=fields
  end
end
assert(#frames==63)
local function replay(compound,hz)
  local air=101323.844
  local state={tires={},racing=true,wear=true,wearRate=1}
  local speed,calls,failed=0,0,nil
  local recorded,relative,pressure={},{},{}
  v={data={nodes={},pressureGroups={}}}
  wheels={wheels={}}
  for i,name in ipairs({'FL','FR','RL','RR'}) do
    local id=4-i
    local psi=i<=2 and 29 or 30
    v.data.nodes[id]={frictionCoef=1.1}
    v.data.pressureGroups[name]=id
    wheels.wheels[id]={name=name,radius=.32,pressureGroup=name}
    recorded[id]=101325+6894.76*psi
    relative[id]=1
    pressure[id]=recorded[id]
    state.tires[i]={id=id,compound=compound,wd={tireWidth=.265,radius=.32,node1=id,pressurePSI=psi,treadNodes={id}}}
  end
  obj={
    getEnvTemperature=function() return 288.15 end,
    getEnvPressure=function() return air end,
    getVelocity=function() return {length=function() return speed end} end,
    getGroupPressure=function(_,id) return pressure[id] end,
    setGroupPressure=function(_,id,p)
      pressure[id]=p
      -- The sample already contains the effect of tyre flex. Carry forward
      -- only the correction applied by GridCrew, once per physical write.
      relative[id]=p/recorded[id]
    end,
    playSFXOnceCT=function(_,event,id) calls=calls+1; failed=id end}
  rubber.init(state,{wear=true})
  local elapsed=0
  for cycle=1,80 do
    local last=0
    for _,frame in ipairs(frames) do
      local span=frame.t-last
      last=frame.t
      speed=frame.speed
      local count=math.ceil(span*hz)
      local dt=span/count
      for id=0,3 do
        local x,w=frame.reading[id],wheels.wheels[id]
        w.angularVelocity,w.downForce,w.downForceRaw=x[4],x[5],x[6]
        w.lastSlip,w.lastSideSlip,w.slipEnergy=x[7],x[8],x[9]
        w.brakeSurfaceTemperature,w.brakeCoreTemperature,w.brakingTorque=x[10],x[11],x[12]
        recorded[id]=x[13]
        pressure[id]=recorded[id]*relative[id]
      end
      for _=1,count do
        elapsed=elapsed+dt
        rubber.update(state,dt)
        if failed then
          local selected=state.tires[4-failed]
          assert(calls==1 and pressure[failed]==air and selected.burst and selected.wear==1)
          for _,t in ipairs(state.tires) do
            if t~=selected then assert(not t.burst and t.wear<1 and pressure[t.id]>air+50000) end
          end
          return wheels.wheels[failed].name,elapsed
        end
        for _,t in ipairs(state.tires) do assert(t.wear<1 and not t.burst) end
      end
    end
  end
  error('No tyre failed during recorded-load replay')
end
local previous=0
for _,compound in ipairs({'Soft','Medium','Hard'}) do
  local name,time=replay(compound,60)
  local slow,seconds=replay(compound,20)
  assert(slow==name and math.abs(time-seconds)<2)
  assert(time>previous)
  previous=time
  print(string.format('ETK recorded-load cycle, %s: %s at %.2f s (60 Hz) / %.2f s (20 Hz)',compound,name,time,seconds))
end
