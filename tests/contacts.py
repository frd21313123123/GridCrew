"""Compare rendered glove pivots with independent Blender prop geometry."""
from pathlib import Path
import sys,math
path=next((x for x in sys.argv[1:] if not x.startswith('--')),'GridTest/current/beamng.log')
data=Path(path).read_text(encoding="utf-8-sig",errors="replace")
mapping={1:'nozzle',2:'can',3:'lever',4:'airplug',5:'gun',6:'socket'}
expected={'GT':{'nozzle','airplug'},'NASCAR':{'can','lever'},'F1':{'lever'}}
checking='--check' in sys.argv
def isAtWork(series,prop,t):
    # Race clock starts at service.start. Opening and closing phases are
    # excluded from the settled grip, but included in the all-frame report.
    if prop in ('can','nozzle'): return 2.2<t<15.8
    if prop=='airplug': return 1.7<t<12.5
    start=.35 if series=='F1' else 1.25
    span=3.2 if series=='F1' else 12
    x=(t-start)/span
    if not 0<x<1:return False
    if prop=='lever':return .16<x<.84 and (series!='NASCAR' or abs(x-.5)>.14)
    if prop in ('gun','socket'):
        local=(x*{'GT':4,'NASCAR':2,'F1':1}[series])%1
        # Full socket engagement excludes the smooth entry and withdrawal.
        return .185+.069<=local<=.366-.069 or .634+.062<=local<=.81-.062
def report(series):
    rows=[list(map(float,line.split('gcJacks| H,'+series+',',1)[1].split(','))) for line in data.splitlines() if 'gcJacks| H,'+series+',' in line]
    if checking:
        assert len(rows)>120 and all(len(r)==7 and all(map(math.isfinite,r)) for r in rows),series
        # End-of-service telemetry switches to a separate post-stop timer.
        active=[r for r in rows if any(v>=0 for v in r[1:])]
        assert all(r[0]<=s[0] for r,s in zip(active,active[1:])),series
    if not rows:return
    print(series)
    verified=set()
    for i,name in mapping.items():
        allpts=[(r[0],r[i]*1000) for r in rows if len(r)>i and r[i]>=0]
        if not allpts: continue
        settled=[(t,d) for t,d in allpts if isAtWork(series,name,t)]
        if not settled:continue
        p=sorted(d for t,d in settled)
        peak=max(settled,key=lambda e:e[1])
        # A detached socket is intentional outside the two tightening
        # windows. A handle must stay in the palm even during transitions.
        continuous=settled if name=='socket' else allpts
        error=max(d for t,d in continuous)
        print('  %-8s n=%3d median=%7.3f p95=%7.3f max=%7.3f @ %6.2f checked=%7.3f mm'%(name,len(p),p[len(p)//2],p[int(len(p)*.95)],peak[1],peak[0],error))
        if checking:
            assert len(p)>=6 and error<1.0,(series,name,len(p),error)
            if name=='socket':
                batches={'GT':4,'NASCAR':2,'F1':1}[series]
                start,span=(.35,3.2) if series=='F1' else (1.25,12)
                seen={int((t-start)/span*batches*2) for t,d in settled}
                assert seen==set(range(2*batches)),(series,seen)
            verified.add(name)
        if '--detail' in sys.argv:
            last=-1
            for t,d in (settled if name=='socket' else allpts):
                if d>=3 and t-last>.21:
                    print('    %.2f sec %.2f mm'%(t,d))
                    last=t
    if checking:assert verified==expected[series]|{'socket','gun'},(series,verified)
for s in ('GT','NASCAR','F1'):report(s)
