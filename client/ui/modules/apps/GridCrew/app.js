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
        black:'Чёрный',white:'Белый',checkered:'Финиш',SC:'Safety Car',VSC:'VSC'}
      s.colours=['#ee483c','#238eff','#ffc12e','#1bb587','#945be8','#f27f25','#23c6dc','#ee5890','#b2cf37','#eeeeee','#555969','#993729']
      s.circuits={gates:'Контрольные ворота',grid:'Стартовая позиция',boxes:'Бокс команды',pitIn:'Въезд в боксы',
        pitOut:'Выезд из боксов',scBay:'Стоянка Safety Car',restart:'Линия рестарта',route:'Маршрут',pitLine:'Пит-лейн',safety:'Путь Safety Car'}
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
      s.judge={seconds:5,target:'',kind:'warning'}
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
      // BeamNG nests each app in a transformed, clipped rectangle. Keep
      // the original Angular scope but place the driving signal directly
      // under the viewport; it takes no pointer or keyboard input.
      var overlay=element && element[0] && element[0].querySelector('.gc-marshals')
      if(overlay && typeof document!=='undefined' && document.body){
        document.body.appendChild(overlay)
      }
      var lastSignal,raised,oldSession,lastFrame,wasCounting
      var swatches={yellow:'#ffce30',doubleYellow:'#ffce30',SC:'#ffce30',VSC:'#ffce30',
        red:'#ff4145',blue:'#3199ff',green:'#26ec94',black:'#121922',white:'#f7fafc',checkered:'#f7fafc'}
      s.carName=function(id) {
        var list=s.a.drivers||[]
        for(var i=0;i<list.length;i++) if(list[i].id===id) return list[i].name
        return id||'SC'
      }
      s.modeText={waiting:'Ожидание машины',unavailable:'Нужны пит-лейн и маршрут',ready:'У выезда с пит-лейна',
        deploy:'Выезд на трассу',collect:'Сбор колонны',pace:'Ведёт колонну',inLap:'Заходит в боксы',
        pit:'На пит-лейне',fault:'Физическая машина недоступна'}
      s.pitText={open:'Пит-лейн открыт',closed:'Пит-лейн закрыт',lead:'Въезд только на круге лидера'}
      s.kinds={warning:'Предупреждение',time:'Прибавить или снять время',hold:'Выдержка до работ',
        drive:'Проезд по пит-лейну',stopGo:'Stop & Go',tail:'В конец колонны',deleteLap:'Удалить лучшее время',
        drop:'Потеря мест на старте',lap:'Вычесть круги',convert:'Заменить штраф секундами',
        cancel:'Отменить неотбытый штраф',black:'Дисквалификация',dismiss:'Закрыть без санкций'}
      s.unit=function(k){
        if(k==='time'||k==='hold'||k==='stopGo'||k==='convert')return 'с'
        if(k==='lap')return 'кр.'
        if(k==='drop')return 'мест'
      }
      function selectedDriver(){
        var a=s.a||{},series=(a.config||{}).series
        s.judgeDriver=null
        for(var k=0;k<(a.drivers||[]).length;k++)if(a.drivers[k].id===s.judge.target)s.judgeDriver=a.drivers[k]
        var racer=s.judgeDriver
        s.f1late=series==='F1' && racer && (racer.status==='finished'||(a.phase==='race'&&!a.endsAt&&a.config.laps-racer.lap<=3))
      }
      s.pickCase=function(item){
        s.judge.caseId=item.id;s.judge.target=item.target;s.judge.kind='warning';s.judge.reason=''
        s.judge.confirm=false
        s.currentCase=item
        selectedDriver()
      }
      s.clearCase=function(){s.currentCase=null;s.judge.caseId=null;s.judge.confirm=false;s.judge.reason=''}
      s.selectParty=function(){
        selectedDriver()
        var x=s.currentCase
        if(x && x.code==='contact' && (s.judge.target===x.target || s.judge.target===x.other)){
          s.judge.confirm=false
        }else s.clearCase()
      }
      s.quickRule=function(kind,seconds){
        s.judge.kind=kind;s.judge.seconds=seconds;s.judge.confirm=false
      }
      s.rule=function(){
        var x=s.judge
        if(!x.target || !x.kind || (x.kind==='black' && !x.confirm))return
        var p={kind:x.kind,target:x.target}
        if(s.unit(x.kind))p.seconds=x.seconds
        if(x.caseId)p.caseId=x.caseId
        else if(x.reason && x.reason.trim())p.reason=x.reason.trim()
        s.send('penalty',p)
        s.clearCase()
        x.kind='warning'
      }
      function sanction(p,now){
        if(!p)return ''
        var time=p.untilAt!=null?' · '+Math.max(0,p.untilAt-now).toFixed(1)+' с':''
        if(p.kind==='hold')return 'До работ · '+(time?time.slice(3):p.seconds+' с')
        if(p.complete)return 'Выезжайте без обслуживания'
        if(p.failed)return 'Проезд не засчитан · повторите заезд'
        var label=p.kind==='drive'?'Проезд без остановки':'Stop & Go'+(time||' · '+p.seconds+' с')
        if(p.attempt)return label+(p.kind==='stopGo'&&!time?' · в свой бокс':'')
        return label+(p.late?' · срок истёк':p.crossings>=p.lines?' · в боксы на этом круге':' · до въезда '+(p.lines-p.crossings)+' пересеч.')
      }
      function signals(){
        var d=s.d,a=s.a,m=s.me,c=a.control||{},f=m.follow||{},now=d.now
        var series=(a.config||{}).series,kind=s.flag
        var session=[a.boot,a.trackVersion,a.raceId,d.level].join('/')
        if(session!==oldSession || now<lastFrame-1){
          oldSession=session;lastSignal=null;raised=null;wasCounting=false
          s.clearCase()
        }
        lastFrame=now
        s.control=c
        s.scTitle=d.mp&&a.hasHost===false&&c.mode!=='unavailable'?'Нужен организатор':s.modeText[c.mode]
        s.penaltyText=sanction(m.sanction,now)
        s.scCall=a.flag==='SC'
        s.vscName=series==='GT'?'FCY':'VSC'
        s.deltaRule=series==='F1'&&(a.flag==='VSC'||s.scCall)
        s.reference=(a.config||{}).deltaSpeed||120
        s.deltaText=s.deltaRule && valid(m.delta)?'Δ '+(m.delta>=0?'+':'')+fixed(m.delta,1)+' с · '+(m.delta<-.1?'замедлитесь':'по графику'):''
        s.virtualPace=s.deltaRule?'График · '+s.reference+' км/ч':'80 км/ч'
        s.pitStatus=c.exitRed&&m.inPit?'Выезд закрыт · ждите':s.pitText[c.pits]
        s.safetyNote=''
        if(s.scCall){
          var name=f.ahead?s.carName(f.ahead):'SC'
          var follow=f.gap>=0?' · '+f.gap+' м':''
          if(m.wave) s.safetyNote='Разрешён обгон SC · затем в хвост'
          else if(m.inPit) s.safetyNote=c.exitRed?'Выезд закрыт · пропустите колонну':'После выезда займите место в конце'
          else if(f.lane) s.safetyNote='Ряд '+f.row+' · '+(f.lane==='inside'?'внутри':'снаружи')+(f.ahead?' · за '+name:'')
          else if(a.restarting) s.safetyNote=c.twoWide?'Сохраняйте ряд до линии старта':'Не обгоняйте до линии старта'
          else if(f.i) s.safetyNote=(f.joined?'За ':'Догоните ')+name+follow+(f.joined?' / '+f.max+' м':'')
          else s.safetyNote=s.scTitle
          if(s.deltaText)s.safetyNote+=' · '+s.deltaText
        }
        // BeamNG serialises an empty Lua table as {} in solo and [] in some MP builds.
        s.openCases=(Array.isArray(a.logbook)?a.logbook:[]).filter(function(x){return !x.decision})
        selectedDriver()
        s.currentCase=null
        for(var j=0;j<s.openCases.length;j++) if(s.openCases[j].id===s.judge.caseId)s.currentCase=s.openCases[j]
        if(!s.currentCase && s.judge.caseId)s.clearCase()
        if(!d.online || (a.phase==='lobby'&&!a.raisedInLobby) || !swatches[kind]){s.cue=null;lastSignal=null;return}
        var phase='',title='',action='',detail='',badge='',keep=true
        if(s.prestart){
          kind='red';phase='start';title=a.rollingStart?'До выезда':'До старта'
          action='Оставайтесь на месте'
          wasCounting=true
        }else if(s.formation){
          kind='yellow';phase='formation';title='Формировочный круг'
          action=m.grid===1?'Ведите колонну до сигнала':'Следуйте за лидером без обгонов'
        }else if(kind==='SC'){
          badge='SC'
          phase=m.wave?'wave':c.zone?'zone':a.restarting?'inLap':c.mode==='pace'?'pace':'out'
          title=m.wave?'Обгон разрешён':c.zone?'Зона рестарта':a.restarting?'SC в боксы':c.mode==='pace'?'За машиной безопасности':'Машина безопасности'
          action=m.wave?'Обойдите SC по указанию судьи':a.restarting?(c.twoWide?'Два ряда · темп задаёт лидер':'Темп задаёт лидер · без обгонов'):'Снизьте скорость · без обгонов'
          detail=s.safetyNote
          if(s.pitStatus && !m.inPit)detail+=(detail?'   ·   ':'')+s.pitStatus
          if(c.exitRed&&m.inPit)action='Стойте перед линией выезда'
        }else if(kind==='VSC'){
          phase=a.vscEnd?'end':'virtual'
          badge=s.vscName
          title=a.vscEnd?s.vscName+' завершается':series==='GT'?'Жёлтый на всей трассе':'Виртуальная SC'
          action=s.deltaRule?'Держите Δ ≥ 0 · без обгонов':'80 км/ч · без обгонов'
          detail=a.vscEnd?'Ждите зелёного · '+Math.max(0,Math.ceil(a.vscEnd-now))+' с':s.deltaRule?s.deltaText||s.virtualPace:(d.speed||0)+' / 80 км/ч'
        }else if(kind==='green'){
          title='Зелёный флаг';action=m.noPass&&series==='NASCAR'?'Держите ряд до линии старта':'Трасса свободна';keep=false
        }else if(kind==='yellow' || kind==='doubleYellow'){
          title=m.noPass?'До линии без обгонов':a.restarting?'Рестарт':kind==='yellow'?'Жёлтый флаг':'Двойной жёлтый'
          action=m.noPass?'Пересеките стартовую линию':a.restarting?'Следуйте за лидером до линии':kind==='yellow'?'Снизьте скорость · без обгонов':'Без обгонов · будьте готовы остановиться'
        }else if(kind==='red'){
          title='Красный флаг';action='Сессия остановлена · без обгонов'
        }else if(kind==='blue'){
          title='Синий флаг';action='Пропустите более быструю машину'
        }else if(kind==='white'){
          title='Белый флаг';action=series==='NASCAR'?'Последний круг':'Медленная машина впереди'
        }else if(kind==='black'){
          title='Чёрный флаг';action='Дисквалификация · вернитесь в боксы'
        }else if(kind==='checkered'){
          title='Финиш';action=m.status==='finished'?'Замедлитесь после финиша':'Завершите текущий круг';keep=false
        }
        var id=[session,a.flagSeq,kind,phase,kind==='blue'?m.blueAt:'',m.noPass&&series!=='NASCAR'?1:0].join(':')
        if(id!==lastSignal){
          // Do not announce a stale green on first connection. A new
          // command with the same colour still has a distinct sequence.
          raised=!lastSignal && kind==='green' && !wasCounting && (a.flagAt==null || now-a.flagAt>3)?now-4:now
          lastSignal=id
        }
        var age=now-raised
        s.cue=(keep||age<2.8)?{kind:kind,colour:swatches[kind],title:title,action:action,detail:detail,badge:badge,
          start:phase==='start',small:age>=2.6 && phase!=='start',ink:kind==='black'?'#f7fafc':swatches[kind]}:null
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
          s.statusText=!d.online?'Ожидание GridCrew':s.formation?'Формировочный круг':s.phases[s.a.phase]+' · '+(s.flag==='VSC'?(s.a.config.series==='GT'?'FCY · 80 км/ч':s.a.config.series==='F1'?'VSC · Δ':'VSC · 80 км/ч'):s.flags[s.flag])
          s.lamps=s.prestart?Math.max(1,Math.min(5,6-Math.ceil(s.left))):0
          signals()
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
      s.$on('GridCrewHideSignal',function(){s.$evalAsync(function(){s.cue=null;s.d.online=false})})
      s.$on('GridCrewFailure',function(_,err){s.$evalAsync(function(){s.error=err;s.cue=null;s.d.online=false})})
      s.$on('$destroy',function(){if(overlay && overlay.parentNode) overlay.parentNode.removeChild(overlay);if(layout) layout.disconnect();s.send('hide')})
      s.send('show')
    }
  }
})
