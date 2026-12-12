"""Drive the packaged Daytona through the authoritative Lua race engine."""
from pathlib import Path
import sys,os,math,json,importlib
ROOT=Path(__file__).resolve().parents[1]
os.chdir(ROOT)
sys.path.insert(0,str(ROOT/'.tools'))
D=json.loads(Path('client/gridcrew/daytona.json').read_text(encoding="utf-8"))
assert len(D['gates'])==24 and len(D['boxes'])==len(D['grid'])==12
assert D['level']=='daytonaspeedway' and D['limit']==88
R=D['route']
length=round(sum(math.dist(p,R[i-1]) for i,p in enumerate(R)),1)
assert 4000<length<4020
for engine in ('luajit21','lua53'):
    vm=importlib.import_module('lupa.'+engine).LuaRuntime(unpack_returned_tuples=True)
    env=vm.globals()
    env.D=vm.table_from(D,recursive=True)
    vm.execute("""
    package.path='./shared/?.lua;'..package.path
    local mod,service=require('race'),require('service')
    function reset(running,team)
      race=mod.new(service)
      function cmd(op,data)
        assert(race:command('0-0',op,data,time or 0,true))
      end
      time=0
      cmd('track',D)
      cmd('config',{series='NASCAR',rolling=false,practice=60,laps=4})
      cmd('join',{team=team or 3})
      cmd('session',{phase=running and 'race' or 'practice'})
      d=race.drivers['0-0']
      time=6
    end
    function step(x,y,z,dt,speed)
      time=time+dt
      race:tick(time,{['0-0']={pos={x,y,z},speed=speed}})
      return d.inPit
    end
    """)
    def drive(pts,speed=22,hz=20):
        prev=pts[0]
        events=[]
        lane=env.d.inPit
        for p in pts:
            dist=math.dist(prev,p)
            steps=max(1,int(math.ceil(dist/speed*hz)))
            for n in range(1,steps+1):
                q=[a+(b-a)*n/steps for a,b in zip(prev,p)]
                inside=env.step(*q,dist/speed/steps if dist else .01,speed)
                if inside!=lane:
                    events.append((inside,q[0]))
                    lane=inside
            prev=p
        return events
    env.reset(False)
    assert not drive(R[-1:]+R*2+R[:2],75)
    assert env.d.lap==2 and env.d.lastValid and len(env.d.lastSectors)==3
    for team,b in enumerate(D['boxes'],1):
        env.reset(False,team)
        assert env.step(*b['pos'],.1,0) and env.d.inPit
        env.cmd('order',vm.table_from({'tires':True,'compound':'Hard'}))
        env.step(*b['pos'],.01,0)
        env.step(*b['pos'],.65,0)
        assert env.d.pit and not env.d.pit.preview and env.race.occupied[team]=='0-0'
    for hz in (6,20):
        for offset in (0,-8,4):
            env.reset(True)
            pit=[[x,y+offset*min(1,max(0,(490-abs(x))/205)),z] for x,y,z in D['pitLine']]
            events=drive(R[-1:]+R[:166]+pit+R[28:]+R[:2],22,hz)
            assert len(events)==2 and 250<events[0][1]<256 and -232<events[1][1]<-227,events
            assert env.d.lap==2 and env.d.lastValid and env.d.penalty==0,(offset,env.d.lap,env.d.notice,env.d.nextGate,env.d.penalty)
            assert not env.d.inPit
    env.reset(True)
    drive(R[-1:]+R[:166]+D['pitLine']+R[28:]+R[:2],27)
    assert env.d.penalty==0 and env.d.lap==2 and env.d.warnings==1
    case=env.race.logbook[1]
    assert case.code=='speed' and case.target=='0-0' and not case.decision
    env.cmd('penalty',vm.table_from({'caseId':case.id,'kind':'time','seconds':5,'target':'0-0'}))
    assert env.d.penalty==5 and case.decision=='time'
    env.reset(True)
    # A parallel route through the infield misses the limited section and
    # cannot count a finish or substitute for a missed checkpoint.
    cheat=[[x,y+27,z] for x,y,z in D['pitLine'][9:26]]
    assert not drive(R[-1:]+R[:166]+cheat+R[28:]+R[:2])
    assert env.d.penalty==0 and env.d.warnings>0 and env.d.lap<2
    assert any(entry.code=='gate' for entry in env.race.logbook.values())
    print(engine,length,'m, 24 gates, sectors, 12 stalls, 6 legal paths, steward-reviewed speeding and infield OK')
