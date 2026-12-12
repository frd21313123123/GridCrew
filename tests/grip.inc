-- Lab only. Read final model transforms, independent of the animation's IK goals.
local function handSampler()
  local samples,gloves,last={},{},{}
  function crew.gripProbe(c,name,pos,q,scale)
    if name:match('^glove') then
      gloves[#gloves+1]=pos+q*vec3(0,.032,-.083)
    elseif name=='wheel' and c.gripIndex then
      local key=c.gripIndex..c.gripPart
      samples[key]={p=vec3(pos),x=q*vec3(1,0,0),r=.34*scale.y,w=.28*scale.x,
        series=c.s.series,now=c.now,t=c.now-(c.pit.ready or c.now),session=c.s.id,
        c=c,job=c.s.carts[c.gripIndex],index=c.gripIndex}
      c.gripIndex=nil
    elseif name=='gun' and c.pit.tireStart and not c.preview and not c.mounted then
      local shaft=pos+q*vec3(0,.221,.083)
      for _,w in ipairs(c.pit.wheels or {}) do
        local phase=(c.now-w.start)/(w.finish-w.start)
        local k=w.index
        local assigned=c.f1 and (k-1)*3+1 or c.stock and (k<=2 and 1 or 2) or 1
        if c.person==assigned and ((phase>=.254 and phase<=.297) or (phase>=.696 and phase<=.748)) then
          local h=c.wheels[k]
          local dist=(shaft-h.center-h.out*(.151*h.scale.x)):length()
          if dist>.001 then
            local a=c.s.actors[c.person]
            local rel=a.pos-c.center
            local target=c.path[c.person].ground-c.center
            log('I','gcGrip',string.format('SOCKET %s %d %.3f t%.3f dist%.3f base%.2f,%.2f target%.2f,%.2f low%.2f',
              c.s.series,k,c.now-c.pit.ready,phase,dist,rel:dot(c.x),rel:dot(c.y),target:dot(c.x),target:dot(c.y),a.crouch))
          end
        end
      end
    end
  end
  local function flush()
    for key,w in pairs(samples) do
      local old=last[key]
      if old and w.now>old.now and w.now-old.now<.25 and #gloves>=2 then
        local dist=(w.p-old.p):length()
        local speed=dist/(w.now-old.now)
        if speed>.065 then
          local best=99
          for _,p in ipairs(gloves) do
            local v=p-w.p
            local a=v:dot(w.x)
            local r=math.sqrt(math.max(0,v:dot(v)-a*a))
            best=math.min(best,math.sqrt(math.max(0,math.abs(a)-w.w*.5)^2+(r-w.r)^2))
          end
          -- The engine caps log size. Slow-motion film capture can
          -- overflow it with thousands of redundant sub-frame samples.
          local report=not M.clip or math.floor(w.now*60)~=math.floor(old.now*60)
          if report then log('I','gcGrip',string.format('WHEEL %s %s %.4f %.5f %.5f',w.series,key,w.t,speed,best)) end
          if best>.04 then
            local j,c=w.job,w.c
            local id=j and (j.collector or j.returnId or j.supply)
            local a=id and c.s.actors[id]
            local function xy(p)
              p=p-c.center
              return string.format('%.3f,%.3f',p:dot(c.x),p:dot(c.y))
            end
            if a and report then
              log('I','gcGrip',string.format('MISS %s T%.2f #%.0f ctr%s base%s wanted%s shift%.3f low%.2f',
                key,w.now,id,xy(w.p),xy(a.pos),xy(c.path[id].ground),c.path[id].shift:length(),a.crouch))
            end
          end
        end
      end
    end
    last,samples,gloves=samples,{},{}
  end
  local before=M.onPreRender
  function M.onPreRender(...)
    before(...)
    flush()
  end
end
handSampler()
