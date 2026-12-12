angular.module('beamng.apps').directive('gridCrew', function() {
  return {
    templateUrl: '/ui/modules/apps/GridCrew/app.html',
    replace:true, restrict:'EA', scope:true,
    link:function(s) {
      s.send=function(op,data){
        bngApi.engineLua('if extensions.gridcrew_main then extensions.gridcrew_main.ui('+
          bngApi.serializeToLua({op:op,data:data||{}})+') end')
      }
      s.sections=[['race','Заезд'],['pit','Бокс'],['rank','Зачёт'],['track','Трасса'],['control','Судья']]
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
          if(request && request.repairTest){
            s.order.tires=false
            s.order.fuel=0
          } else {
            s.order.compound='Soft'
            s.order.fuel=s.a.config.refuel ? 10 : 0
          }
          s.closed=false
          s.selectTab('pit')
        })
      })
      s.$on('GridCrewFailure',function(_,err){s.$evalAsync(function(){s.error=err})})
      s.$on('$destroy',function(){s.send('hide')})
      s.send('show')
    }
  }
})
