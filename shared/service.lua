-- Pure Lua. Times are seconds on the race clock, never local frame counters.
local M = {version='0.7.0'}
local spec = {
  F1     = {22, 3.2, 0, false, false},
  GT     = { 7, 24,  3, true, true},
  NASCAR = { 5, 11,  6, true, true}
}
local function bounded(x,lo,hi,def)
  if type(x) ~= 'number' or x ~= x or math.abs(x) == math.huge then return def end
  return math.max(lo,math.min(hi,x))
end
function M.defaults(series)
  if not spec[series] then series = 'GT' end
  local s = spec[series]
  return {series=series, crew=s[1], tireTime=s[2], fuelRate=math.max(1,s[3]), refuel=s[4],
    rolling=s[5], parallel=true, wear=true, lift=false, fullRepair=false, repairTime=12, fullTime=60,
    blankets=series=='F1', trackHeat=8, wearRate=1,
    scSpeed=series=='F1' and 100 or series=='NASCAR' and 88 or 80,deltaSpeed=120,
    practice=10, qualifying=10, laps=5, minutes=0, mandatory=0}
end
function M.config(prev,patch)
  patch = type(patch)=='table' and patch or {}
  prev = type(prev)=='table' and prev or M.defaults()
  local s = spec[patch.series] and patch.series or prev.series
  local t = M.defaults(s)
  local function value(k)
    if type(patch[k]) == type(t[k]) then return patch[k] end
    if s==prev.series and type(prev[k])==type(t[k]) then return prev[k] end
    return t[k]
  end
  for _,k in ipairs({'refuel','parallel','wear','lift','fullRepair','rolling','blankets'}) do t[k]=value(k) end
  t.wearRate=math.floor(bounded(value('wearRate'),.25,4,1)*4+.5)/4
  for k,limits in pairs({crew={s=='NASCAR' and 5 or s=='F1' and 14 or 3,22},
      scSpeed={40,150},deltaSpeed={60,200},laps={1,999},minutes={0,1440},practice={1,240},qualifying={1,240},mandatory={0,30},trackHeat={-15,40},
      tireTime={s=='F1' and 2 or s=='GT' and 8 or 5,120},fuelRate={0.1,25},repairTime={3,180},fullTime={10,600}}) do
    local v=bounded(value(k),limits[1],limits[2],t[k])
    t[k]=(k=='fuelRate' or k=='tireTime') and v or math.floor(v)
  end
  return t
end
function M.order(cfg,p)
  if type(p)~='table' then return nil,'Нет данных заказа' end
  local o={tires=p.tires==true,compound=p.compound or 'Medium',fuel=bounded(p.fuel,0,500,0),
    repair=p.repair or 'none'}
  if p.fuel==-1 then o.fuel=-1 end
  if cfg.wear and o.tires then
    for _,k in ipairs({'trimFront','trimRear'}) do
      local n=p[k]
      if n~=nil and (type(n)~='number' or n%1~=0 or n < -20 or n > 20) then
        return nil,'Поправка давления должна быть в пределах ±20 кПа'
      end
      if n and n~=0 then o[k]=n end
    end
  end
  if o.tires and p.wheelMask~=nil then
    local mask=p.wheelMask
    if type(mask)~='number' or mask%1~=0 or mask<1 or mask>15 then return nil,'Выберите шины для замены' end
    o.wheelMask=mask
  end
  if o.fuel~=0 and not cfg.refuel then return nil,'Дозаправка запрещена регламентом' end
  if o.compound~='Soft' and o.compound~='Medium' and o.compound~='Hard' then return nil,'Неизвестный состав' end
  if o.repair~='none' and o.repair~='body' and o.repair~='full' then return nil,'Неизвестный вид ремонта' end
  if o.repair=='full' and not cfg.fullRepair then return nil,'Организатор запретил полный ремонт' end
  if o.repair=='full' then
    if p.consent~=true then return nil,'Подтвердите полный ремонт' end
    o.consent=true
  end
  if o.repair=='none' and not o.tires and o.fuel==0 then return nil,'Выберите хотя бы одну работу' end
  if o.fuel==-1 then o.space=bounded(p.space,0,500,60) end
  -- Freeze service anchors with the booking. Remote spectators must not
  -- apply their own garage profile to the owner's car.
  if type(p.profile)=='table' then
    for _,key in ipairs({'fuel','jack','body'}) do
      local a=p.profile[key]
      if type(a)=='table' then
        local x,y,z=bounded(a[1],-15,15),bounded(a[2],-30,30),bounded(a[3],-8,8)
        if x and y and z then
          o.profile=o.profile or {}
          o.profile[key]={x,y,z}
        end
      end
    end
  end
  return o
end
function M.plan(c,o,now,id,lead)
  local p={id=tostring(id),order=o,start=now,wheels={},lead=bounded(lead,0,3,0)}
  p.ready=now+p.lead
  local from = p.ready + (c.series=='F1' and 0.35 or 1.25)
  local done = from
  if o.tires then
    p.tireStart=from
    local batches=c.series=='GT' and {{2},{4},{3},{1}} or
      (c.series=='NASCAR' and {{2,4},{1,3}} or {{1,2,3,4}})
    local span=c.tireTime/#batches
    local step=0
    for i,batch in ipairs(batches) do
      local worked=false
      for _,index in ipairs(batch) do
        if math.floor((o.wheelMask or 15)/2^(index-1))%2==1 then
          -- Physical change is committed when the new wheel has been seated
          -- and tightened, before the carrier leaves for the next corner.
          table.insert(p.wheels,{index=index,start=from+step*span,fitAt=from+(step+.80)*span,finish=from+(step+1)*span})
          worked=true
        end
      end
      if worked then step=step+1 end
    end
    if c.series=='NASCAR' and step==1 then p.side=p.wheels[1].index%2==0 and 1 or -1 end
    p.tireEnd=from+step*span
    if c.series=='NASCAR' and step==2 then
      p.transfer=math.min(1.13,(p.tireEnd-from)*.096)
    end
    done=p.tireEnd
  end
  if o.fuel~=0 then
    -- A small custom crew cannot simultaneously handle the hose and both tyre tasks.
    local parallel=c.parallel and (c.series~='GT' or c.crew>=6)
    p.fuelStart=parallel and from or done
    p.fuelEnd=p.fuelStart+1.6+(o.fuel==-1 and (o.space or 60) or o.fuel)/c.fuelRate
    done=math.max(done,p.fuelEnd)
  end
  if o.repair~='none' then
    p.repairStart=done
    p.repairEnd=done+(o.repair=='full' and c.fullTime or c.repairTime)
    done=p.repairEnd
  end
  p.finish=done+(o.repair=='full' and 4 or 1)
  return p
end
return M
