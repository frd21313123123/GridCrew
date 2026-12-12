"""Two real clients sharing a T3 stall session on Daytona. See MPTest/PIT_RU.md.
Only export numeric observations and the names of the three allowed compounds.
"""
import argparse
import json
from pathlib import Path
import re

target=Path(__file__).parent/'evidence'/'tyres-mp060.json'
left=['Hard','','Hard','']
right=['Hard','Soft','Hard','Soft']
full=['Soft']*4


def collect(file,owner):
    log=Path(file).read_text('utf-8-sig',errors='replace')
    assert 'gcLive| HANDSHAKE v0.6.0 ' in log and 'gcLive| TRACK daytonaspeedway 12 24' in log
    assert not re.search(r'\|E\|[^\n|]*(?:gridcrew|gridlab|gridtyrelab)',log,re.I)
    phases=[]
    jobs=[]
    pit={}
    laps={}
    rows=[]
    sawMap=False
    carStarted=False
    driver=False
    for line in log.splitlines():
        if 'gcLive| ' not in line: continue
        row=line.split('gcLive| ',1)[1]
        if row.startswith('THERMAL '):
            data=json.loads(row.split(' ',1)[1])
            assert data['stage']=='practice' and data['mode']=='NASCAR' and data['penalty']==0
            assert data['team']==3 and data['rings']==data['stripes'] and data['rings'] in (0,12)
            if data['rings']:
                assert owner
                sawMap=True
            if 'job' in data:
                job=data['job']
                assert job['tires'] and job['compound'] in ('Soft','Hard')
                sample=[job['compound'],int(job['wheelMask']),int(job['trimFront']),int(job['trimRear'])]
                if sample not in jobs: jobs.append(sample)
        elif row.startswith('STATE ') and '/3/active/' in row:
            m=re.search(r'/3/active/(\d+)/(\d+)/(\d+)/(in|out)/([^/]+)/(\S*)',row)
            assert m and int(m[3])==0
            if m[6]:
                fitted=m[6].split('_')
                assert fitted in (left,right,full)
                snapshot=[int(m[2]),fitted]
                if not phases or phases[-1][1:]!=snapshot:
                    phases.append([float(row.split()[1]),*snapshot])
        elif row.startswith('GO '):
            carStarted=True
        elif row.startswith('SCORE ') and ' practice ' in row:
            parts=row.split()
            tag=parts[3].split('/')
            if int(tag[5])>0 and tag[7]=='active' and int(tag[5])<=3:
                lap=int(tag[5])
                if lap not in laps:
                    sectors=json.loads(parts[4])
                    assert len(sectors)==3
                    laps[lap]=[float(parts[1]),round(sum(sectors),3)]
        elif row.startswith('STATUS world ') and 'etkc vec3(' in row:
            driver=True
            if not owner: continue
            assert '{' in row
            obj=json.loads(row[row.index('{'):])
            if not obj.get('mode')=='active': continue
            ts=obj['tires']
            assert len(ts)==4 and obj['pressure'] and not obj['ext']
            assert all(len(t['surface'])==3 and not t['damaged'] for t in ts)
            if carStarted:
                rows.append(dict(km=float(ts[0]['km']),surface=[float(t['celsius']) for t in ts],
                                 gas=[float(t['air']) for t in ts],kPa=[float(t['kPa']) for t in ts],
                                 wear=round(float(obj['wear'])*100,2)))
            elif not obj['held'] and (obj.get('report') or {}).get('ok'):
                names=[t['compound'] for t in ts]
                assert names in (full,['Hard','Medium','Hard','Medium'])
                label='all' if names==full else 'left'
                pit[label]=dict(trim=[int(t['trim']) for t in ts],kPa=[float(t['kPa']) for t in ts],
                                compounds=names)
    assert driver and owner==sawMap
    assert len(laps)==3
    out=dict(jobs=jobs,phases=phases,laps=list(laps.values()),localMap=sawMap)
    if owner:
        assert len(rows)>=12 and rows[-1]['km']>=12
        out.update(pit=pit,samples=len(rows),run=[min(rows,key=lambda s:abs(s['km']-km)) for km in (4,8,12)])
    return out


def verify(result,control=False):
    pilot,observer=result['pilot'],result['observer']
    assert pilot['localMap'] and not observer['localMap']
    assert pilot['jobs']==observer['jobs']==[['Hard',5,-10,15],['Soft',15,5,-5]]
    assert [entry[1:] for entry in pilot['phases']]==[[0,left],[1,left],[1,right],[1,full],[2,full]]
    assert pilot['phases']==observer['phases'] and pilot['laps']==observer['laps']
    assert len(pilot['laps'])==3 and all(60<t<120 for _,t in pilot['laps'])
    assert pilot['pit']['left']['trim']==[-10,0,15,0] and pilot['pit']['all']['trim']==[5,5,-5,-5]
    assert pilot['pit']['left']['compounds']==['Hard','Medium','Hard','Medium']
    assert pilot['pit']['all']['compounds']==full
    a,b,c=pilot['run']
    for km,row in zip((4,8,12),pilot['run']):
        assert abs(km-row['km'])<.32
        assert all(5<t<130 for t in row['surface'])
        assert all(140<p<330 for p in row['kPa'])
    assert 0<a['wear']<b['wear']<c['wear']<60
    assert all(x<y<z for x,y,z in zip(a['gas'],b['gas'],c['gas']))
    if not control:
        assert max(c['surface'])>=72 and c['wear']<35
        assert min(c['surface'])>65
    print('Two stops, pressure trims, local-only map, 3 identical laps. km / C / wear %')
    for sample in pilot['run']:print(sample['km'],sample['surface'],sample['wear'])


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--pilot')
    parser.add_argument('--observer')
    parser.add_argument('--export',action='store_true')
    args=parser.parse_args()
    if args.pilot and args.observer:
        result=dict(pilot=collect(args.pilot,True),observer=collect(args.observer,False))
    elif args.export or args.pilot or args.observer:
        parser.error('Supply both logs')
    else:
        result=json.loads(target.read_text('utf-8'))
    verify(result)
    if args.export:
        target.write_text(json.dumps(result,allow_nan=False,indent=2)+'\n',encoding='utf-8')
