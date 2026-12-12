"""Read the actual per-person transforms captured by tests/approach.inc."""
import sys,math,json,re
from pathlib import Path
from collections import defaultdict
path=next((x for x in sys.argv[1:] if not x.startswith('--')),'GridTest/current/beamng.log')
data=Path(path).read_text(encoding="utf-8-sig",errors="replace")
records=[s.split("gcLane| ",1)[1] for s in data.splitlines() if 'gcLane| ' in s]
people=defaultdict(list)
marks={}
for row in records:
    k=row.split()
    if k[0]=='P':
        people[int(k[2])].append([float(k[1]),*map(float,k[3:-1]),k[-1]])
    if k[0] in ('SERVICE','CUE','ENTER'):marks[k[0]]=float(k[1])
    if k[0]=='STEP':marks[k[1]]=float(k[2])
def stats(values,frac=.99):
    return sorted(values)[int(frac*(len(values)-1))]
def rate(cur,prev,lo,hi):
    return math.dist(cur[lo:hi],prev[lo:hi])/(cur[0]-prev[0])
def stamp(a):return f"{a[0]:.3f} {a[-1]}"
print(marks)
for person,r in sorted(people.items()):
    samples=[(b,a) for b,a in zip(r[1:],r) if b[0]-a[0]>.0001]
    if not samples:continue
    values=[rate(b,a,3,6) for b,a in samples]
    angular=[rate(b,a,6,8) for b,a in samples]
    peak=samples[values.index(max(values))][0]
    turn=samples[angular.index(max(angular))][0]
    print('%2d'%person,len(values),'max speed %.2f p99 %.2f'% (max(values),stats(values)),stamp(peak),
          'yaw %.2f'%max(angular),stamp(turn),
          'end %.2f %.2f'%(r[-1][1],r[-1][2]))
    if '--detail' in sys.argv:
        for i,(b,a) in enumerate(samples):
            if values[i]>7.5 or angular[i]>10:
                print(stamp(b),'%.2f %.2f %.2f %.2f'% (values[i],angular[i],b[1],b[2]))
summaries=[json.loads(s[8:]) for s in records if s.startswith('SUMMARY ')]
if summaries:print(summaries[-1])
if '--check' in sys.argv:
    assert len(summaries)==1 and '|E|GELua.gridcrew_main.gcLane|' not in data
    result=summaries[0]
    assert marks['CUE'] < marks['ENTER'] < marks['SERVICE'] < marks['4'] < marks['5']
    assert result['entry']>20 and result['returning']>8 and result['gap']==0
    assert len(result['stored'])==4 and all(offset < -2.1 for offset in result['stored'])
    if 'rows' in result:
        positions=list(zip(result['stored'],result['rows']))
        assert len(positions)==4 and min(math.dist(p,q) for i,p in enumerate(positions) for q in positions[:i])>.68
    spacing=[dict(re.findall(r'(\w+)=([0-9.]+)',r)) for r in records if r.startswith('spacing ')]
    assert len(spacing)==1 and int(spacing[0]['close'])==0
    moves=[line.split('gcGrip| WHEEL ')[1].split() for line in data.splitlines() if 'gcGrip| WHEEL ' in line]
    assert 'gcGrip| SOCKET ' not in data and len(moves)>100
    assert {str(i)+k for i in range(1,5) for k in ('fresh','used')} <= {x[1] for x in moves}
    peak=max(float(x[-1]) for x in moves)
    assert 0<=peak<=.04
    print('All four wheels back in the garage,',len(moves),'moving samples, peak gap %.2f mm'%(peak*1000))
