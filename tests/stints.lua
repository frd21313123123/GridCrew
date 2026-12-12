local bots=require('ge/extensions/gridcrew/bots')
local c=require('service').defaults('GT')
local snap={config=c,phase='race',flag='green'}
local b,d={}, {lap=0,stops=0,lapStart=5}
local status={wear=.03,fuel=12,capacity=50,canFuel=true,canTires=true}
local function plan() return bots.strategy(b,d,snap,status,35) end
c.laps=12
assert(not plan())
status.fuel,status.wear,d.lap=9,.112,1
assert(not plan() and b.burn==3)
status.fuel,d.lap=6,2
assert(plan().fuel==26 and not plan().tires)
c.refuel=false
assert(not plan())
c.mandatory=1
d.lap=5
assert(plan().tires and plan().compound=='Medium')
c.laps=15
d.lap=7
assert(plan().compound=='Hard')
c.laps=9
assert(plan().compound=='Soft')
c.wear=false
assert(plan().compound=='Medium')
c.mandatory=0
assert(not plan())
status.damagedTires,status.canTires=1,false
assert(not plan())
c.fullRepair=true
assert(plan().repair=='full')
snap.flag='checkered'
assert(not plan())
snap.flag='green'
status.canTires,status.damagedTires=true,0
c.refuel=true
d.inPit=true
assert(not plan())
d.inPit,d.lap,status.fuel,d.stops=false,8,2,1
assert(plan().fuel==3 and b.burn==3)
