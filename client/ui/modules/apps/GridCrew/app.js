angular.module('beamng.apps').directive('gridCrew', function() {
  return {
    templateUrl: '/ui/modules/apps/GridCrew/app.html',
    replace:true, restrict:'EA', scope:true,
    link:function(s,element) {
      var layout
      if(element && element[0] && typeof ResizeObserver!=='undefined'){
        layout=new ResizeObserver(function(list){
          var small=list[0].contentRect.width<385
          if(s.narrow!==small) s.$evalAsync(function(){s.narrow=small})
        })
        layout.observe(element[0])
      }
      s.send=function(op,data){
        bngApi.engineLua('if extensions.gridcrew_main then extensions.gridcrew_main.ui('+
          bngApi.serializeToLua({op:op,data:data||{}})+') end')
      }
      s.sections=[['race','Заезд'],['pit','Бокс'],['heat','Шины'],['rank','Зачёт'],['track','Трасса'],['control','Судья']]
      s.phases={lobby:'Подготовка',practice:'Практика',qualifying:'Квалификация',race:'Гонка',finished:'Итоги'}
      s.flags={green:'Зелёный',yellow:'Жёлтый',doubleYellow:'Двойной жёлтый',blue:'Синий',red:'Красный',
        black:'Чёрный',checkered:'Финиш',SC:'Safety Car',VSC:'VSC · 80 км/ч'}
      s.colours=['#ee483c','#238eff','#ffc12e','#1bb587','#945be8','#f27f25','#23c6dc','#ee5890','#b2cf37','#eeeeee','#555969','#993729']
      s.circuits={gates:'Контрольные ворота',grid:'Стартовая позиция',boxes:'Бокс команды',pitIn:'Въезд в боксы',
        pitOut:'Выезд из боксов',restart:'Линия рестарта',route:'Маршрут',pitLine:'Пит-лейн',safety:'Путь Safety Car'}
      s.selectTab=function(k){s.tab=k; s.send('tab',{name:k})}
      s.fold=function(){s.closed=!s.closed; s.send('tab',{name:s.closed?'':s.tab})}
      s.time=function(t) {
        if(typeof t!=='number'||t<0||!isFinite(t)) return '–'
        var ms=Math.round(1000*t)
        return Math.floor(ms/60000)+':'+('0'+Math.floor(ms/1000)%60).slice(-2)+'.'+('00'+ms%1000).slice(-3)
      }
      s.me={}; s.v={}; s.a={}; s.d={}; s.e={}; s.cfg={}
      s.tab='race'; s.user={name:'Пилот',team:1,count:3}
      s.order={tires:true,compound:'Medium',fuel:0,repair:'none',consent:false}
      s.corners=[true,true,true,true]
      // Build the display once per telemetry sample. Simulation and pressure
      // belong to the owning vehicle, never to the browser or a remote client.
      var labels=['ПЛ','ПП','ЗЛ','ЗП'], wheelNames=['Передняя левая','Передняя правая','Задняя левая','Задняя правая']
      s.burstCorners=function(mask){
        return labels.filter(function(_,i){return mask & (1<<i)}).join(' · ')
      }
      s.burstOrder=function(){
        if(!s.v.burstMask || s.live) return
        s.closed=false
        s.selectTab('pit')
        s.order.tires=true
        s.corners=labels.map(function(_,i){return !!(s.v.burstMask & (1<<i))})
      }
      s.wearPercent=function(wear){
        if(!valid(wear)) return 0
        // A 99.5% tyre can still complete a corner. Reserve 100 for failure.
        return wear>=1?100:Math.min(99,Math.round(wear*100))
      }
      var zoneNames=['Внутренняя','Центр','Внешняя']
      var bands=['Нет данных','Холодная','Прогрев','В окне','Горячая','Перегрев']
      var colours=['#7b8fa0','#79b6ff','#55d6e1','#60e4a4','#ffb54e','#ff7369']
      var history=[[],[],[],[]], stamp, source, prevVehicle, oldId
      s.tyreIndex=0
      s.units='бар'
      s.heatPrefs={pin:true}; s.expand={trim:false}
      s.trims={front:0,rear:0}
      s.heat=[]
      s.zoneNames=zoneNames
      s.wheelNames=wheelNames
      s.bands=bands
      s.inks=colours
      function valid(x){return typeof x==='number' && isFinite(x)}
      function degrees(x){return valid(x)?Math.round(x)+'°':'—'}
      function fixed(x,n){return valid(x)?x.toFixed(n).replace('.',','):'—'}
      s.pressureText=function(n,offset){
        if(!valid(n)) return '—'
        return (offset && n>0?'+':'')+(s.units==='бар'?fixed(n*.01,2):fixed(n/6.89476,1))
      }
      s.adj=function(end,increment){s.trims[end]=Math.max(-20,Math.min(20,s.trims[end]+increment))}
      s.unitSwap=function(){s.units=s.units==='бар'?'psi':'бар'}
      s.selectTyre=function(i){
        s.tyreIndex=i
        if(s.closed){s.closed=false}
        if(s.tab!=='heat') s.selectTab('heat')
        focus()
      }
      function band(x,limits){
        if(!valid(x)||!limits) return 0
        x=Math.round(x)
        return x<limits[0]-25?1:x<limits[0]?2:x<=limits[1]?3:x<limits[1]+18?4:5
      }
      function formatTyre(t,i){
        var limits=(s.v.thermalWindows||{})[t.compound], level=band(t.celsius,limits)
        var parts=(i%2?[0,1,2]:[2,1,0]).map(function(z){
          var temp=(t.surface||[])[z], stage=band(temp,limits), wear=(t.zoneWear||[])[z]
          return {key:z,degrees:degrees(temp),zone:zoneNames[z],stage:stage,ink:colours[stage],
            wear:valid(wear)?fixed(wear,1)+'%':'—'}
        })
        var high=parts.reduce(function(k,p){return Math.max(k,p.stage)},level)
        var condition=t.burst?'Лопнула':t.damaged?'Повреждение':t.override?'Давление':t.locked?'Блокировка':
          t.spinning?'Пробуксовка':high===5?'Перегрев':t.wear>=.92?'Заменить':
          t.flat>=.14?'Плоское пятно':t.blister>.15?'Пузыри':t.grain>.19?'Гранулирование':''
        var header=condition || bands[level]
        var ink=t.damaged || high===5 || t.wear>=.92?colours[5]:condition?colours[4]:colours[level]
        return {name:labels[i],text:wheelNames[i],range:limits?limits.join('–')+' °C':'—',
          parts:parts,t:t,ink:ink,avg:degrees(t.celsius),header:header,condition:condition,level:level,
          wear:s.wearPercent(t.wear),
          gain:valid(t.gain)?Math.round(t.gain*100)+'%':'—',
          load:valid(t.load)?fixed(t.load*.001,1)+' кН':'—',
          core:degrees(t.core),gas:t.burst?'—':degrees(t.air),brake:degrees(t.brake)}
      }
      function focus(){
        var i=s.tyreIndex, selected=s.heat[i], points=history[i]
        s.pick=selected
        s.plot=null
        if(!selected || !points || points.length<2) return
        var latest=points[points.length-1], limits=(s.v.thermalWindows||{})[selected.t.compound]
        if(!limits) return
        var min=Math.min(0,Math.floor(Math.min.apply(null,points.map(function(p){return Math.min(p[1],p[2])}))/20)*20)
        var max=Math.max(130,Math.ceil(Math.max.apply(null,points.map(function(p){return Math.max(p[1],p[2])}))/20)*20+10)
        function y(n){return Math.round((max-n)/(max-min)*44)+2}
        function line(n){
          return points.map(function(q){return Math.round(300-5*(latest[0]-q[0]))+','+y(q[n])}).join(' ')
        }
        s.plot={surface:line(1),core:line(2),top:y(limits[1]),height:y(limits[0])-y(limits[1]),
          last:y(latest[1]),age:Math.round(latest[0]-points[0][0])}
      }
      function telemetry(){
        var now=s.d.now, v=s.v, a=s.a, rows=v.tires
        var key=[a.boot,a.raceId,s.d.me,s.d.model,v.thermalMode].join('/')
        if(key!==source || now<stamp){
          history=[[],[],[],[]];source=key; stamp=undefined;oldId=undefined
        }
        if(prevVehicle===v) return
        prevVehicle=v
        if(!s.d.online || !rows || rows.length!==4){
          s.heat=[];s.pick=null;s.plot=null;return
        }
        s.heat=rows.map(formatTyre)
        if(valid(now) && (stamp===undefined || now-stamp>=.45)){
          stamp=now
          rows.forEach(function(r,i){
            var points=history[i], code=r.serial+'-'+r.compound
            if(points.length && points[0][3]!==code) points.length=0
            if(!valid(r.celsius)||!valid(r.core)) return
            points.push([now,r.celsius,r.core,code])
            while(points.length>130 || now-points[0][0]>60) points.shift()
          })
        }
        var id=[s.d.me,s.d.model,a.raceId].join('/')
        if(id!==oldId){s.trims={front:0,rear:0};oldId=id}
        focus()
      }
      s.selection=function(){return s.corners.reduce(function(m,v,i){return m+(v?1<<i:0)},0)}
      s.chooseRepair=function(mode){
        if(mode!==s.order.repair) s.order.consent=false
        s.order.repair=mode
      }
      s.canOrder=function(){
        var o=s.order, c=s.a.config||{}
        if(o.repair==='full' && !(o.consent && c.fullRepair && s.v.canFullRepair)) return false
        if(o.repair==='body' && !(s.v.canBody && s.v.body>0)) return false
        if(o.tires && !s.selection()) return false
        if(o.tires && s.v.canTires===false && o.repair!=='full') return false
        return o.repair!=='none' || o.tires || (c.refuel && s.v.canFuel && (s.topUp || o.fuel>0))
      }
      s.submitOrder=function(){
        if(!s.canOrder()) return
        var o=angular.copy(s.order)
        if(o.tires){
          o.wheelMask=s.selection()
          if(!o.wheelMask) return
          if(s.v.canPressure && s.a.config.wear){
            if((o.wheelMask&3) && s.trims.front) o.trimFront=s.trims.front
            if((o.wheelMask&12) && s.trims.rear) o.trimRear=s.trims.rear
          }
        }
        o.fuel=s.topUp?-1:(Number(o.fuel)||0)
        if(!s.a.config.refuel || s.v.canFuel===false) o.fuel=0
        s.send('order',o)
        s.order.consent=false
      }
      s.edit={kind:'gates',index:1,team:1,width:14,count:12,limit:60}
      s.ed=function(op,k){var p=angular.copy(s.edit); p.op=op; p.kind=k||p.kind; s.send('edit',p)}
      s.judge={seconds:5,target:''}
      s.profile={point:'fuel',x:-0.9,y:-1.3,z:0.6}
      s.readPoint=function(){
        var pt=(s.d.profile||{})[s.profile.point]
        if(!pt) pt=s.profile.point==='fuel'?[-0.9,-1.3,0.6]:[0,2,-0.23]
        s.profile.x=pt[0];s.profile.y=pt[1];s.profile.z=pt[2]
      }
      var prev,prevEditor,model,entry,suggested,consentFor
      function availableStalls(d,row) {
        s.freeTeam=null; s.boxUsers={}; s.hasBox={}
        if(!d.mp || !d.online || !d.stalls || !d.stalls.length) return
        row.forEach(function(r){
          if(!r.disconnected && r.id!==d.me) s.boxUsers[r.team]=(s.boxUsers[r.team]||0)+1
        })
        d.stalls.forEach(function(id){
          s.hasBox[id]=true
          if(s.freeTeam===null && !s.boxUsers[id]) s.freeTeam=id
        })
        // Seed the entry once. Updates from a teammate or a heartbeat
        // must never replace a number the pilot typed intentionally.
        var key=[s.a.boot,s.a.pid,s.a.trackVersion].join('/')
        if(suggested!==key){
          suggested=key
          if(!s.me.id && s.freeTeam!==null) s.user.team=s.freeTeam
        }
      }
      s.$on('GridCrewView',function(_,d){
        s.$evalAsync(function(){
          s.error=''
          s.d=d; s.a=d.state; s.v=d.vehicle||{}; s.e=d.editor
          telemetry()
          var row=(s.a.drivers||[])
          s.me={}
          for(var i=0;i<row.length;i++) if(row[i].id===d.me) s.me=row[i]
          var currentEntry=s.me.id && s.me.id+'/'+s.me.team
          if(currentEntry && entry!==currentEntry) {
            s.user.team=s.me.team
            if(!d.mp) s.user.name=s.me.name
          }
          var target=[s.a.boot,s.a.raceId,currentEntry,d.model,(s.a.config||{}).fullTime].join('/')
          if(target!==consentFor || !d.online || !(s.a.config||{}).fullRepair || !s.v.canFullRepair) s.order.consent=false
          consentFor=target
          entry=currentEntry
          availableStalls(d,row)
          s.flag=s.me.flag||s.a.flag
          s.timer=s.a.endedAt||s.a.redAt||d.now
          s.lapTime=s.me.status==='finished'?s.me.last:(typeof s.me.lapStart==='number'?s.timer-s.me.lapStart:null)
          s.left=s.a.startAt-s.timer
          s.prestart=d.online && s.a.phase==='race' && s.flag==='green' && s.left>0
          // A green race flag is not a release during a rolling formation lap.
          s.formation=!!(d.online && s.a.rollingStart && s.a.phase==='race' && s.flag==='green')
          s.runningLap=(s.me.lap||0)+(s.me.status==='active' && !s.formation?1:0)
          s.statusText=!d.online?'Ожидание GridCrew':s.formation?'Формировочный круг':s.phases[s.a.phase]+' · '+s.flags[s.flag]
          s.lamps=s.prestart?Math.max(1,Math.min(5,6-Math.ceil(s.left))):0
          s.live=s.me.pit&&!s.me.pit.preview?s.me.pit:null
          if (d.cinema && s.live && !s.autoFold) {
            s.autoFold=true; s.restoreFold=!!s.closed; s.closed=true
          } else if (s.autoFold && (!d.cinema || !s.live)) {
            s.autoFold=false; s.closed=s.restoreFold
          }
          s.work=''
          if(s.live){
            var p=s.live
            if(d.now>=p.tireStart && d.now<p.tireEnd) s.work='Смена шин'
            if(d.now>=p.fuelStart && d.now<p.fuelEnd) s.work+=(s.work?' + ':'')+'Заправка'
            if(d.now>=p.repairStart && d.now<p.repairEnd) s.work=p.order.repair==='full'?'Полный ремонт':'Рихтовка'
            if(!s.work) s.work=d.now<(p.ready||p.start)+1.4?'Подготовка':'Выход из бокса'
          }
          if(model!==d.model){model=d.model; s.readPoint()}
          var key=JSON.stringify(s.a.config)
          if(key!==prev){s.cfg=angular.copy(s.a.config);prev=key}
          var ed=d.level+'/'+s.e.name
          if(prevEditor!==ed){
            s.edit.name=s.e.name;s.edit.width=s.e.width;s.edit.limit=s.e.limit;prevEditor=ed
          }
          if(s.a.phase==='finished' && s.a.raceId!==s.resultsId){s.resultsId=s.a.raceId;s.tab='rank';s.closed=false}
        })
      })
      // Optional local quick start. Prefill only, never order on the
      // player's behalf. Subsequent UI refreshes keep manual edits.
      s.$on('GridCrewQuickSetup',function(_,request){
        s.$evalAsync(function(){
          if(s.quickSet || (s.d.mp && !(request && request.localPractice)) || s.a.phase!=='practice' || !s.me.id || s.live) return
          s.quickSet=true
          if(request && request.thermalTest){
            s.order.tires=true
            s.order.compound='Soft'
            s.order.fuel=0
          } else if(request && request.repairTest){
            s.order.tires=false
            s.order.fuel=0
          } else {
            s.order.compound='Soft'
            s.order.fuel=s.a.config.refuel ? 10 : 0
          }
          s.closed=false
          s.selectTab(request && request.thermalTest?'heat':'pit')
        })
      })
      s.$on('GridCrewFailure',function(_,err){s.$evalAsync(function(){s.error=err})})
      s.$on('$destroy',function(){if(layout) layout.disconnect();s.send('hide')})
      s.send('show')
    }
  }
})
