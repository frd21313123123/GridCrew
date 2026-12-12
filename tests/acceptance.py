"""Verify the stored local BeamNG runs. Re-reading logs does not launch BeamNG."""
import json,re,sys,subprocess
from pathlib import Path
src=Path(__file__).parent
records=src/'evidence'
def read(key):
    data=(records/(key+'.txt')).read_text(encoding='utf-8-sig')
    assert '|E|' not in data and 'Timeout' not in data
    return data
def find(data,tag):
    return [l.split(tag,1)[-1] for l in data.splitlines() if tag in l]
def pair(line):
    d,pos=json.JSONDecoder().raw_decode(line)
    return d,json.loads(line[pos:])
for key in ('etk','scintilla'):
    subprocess.run([sys.executable,str(src/'measure.py'),str(records/(key+'.txt')),'--check'],check=True)
    subprocess.run([sys.executable,str(src/'contacts.py'),str(records/(key+'.txt')),'--check'],check=True)
# Follow the *rendered* static meshes in addition to the vLua compounds.
# ETK has four same-named wheels, renamed by the game with D, DD, DDD.
for vehicle,limit in (('etkc',30),('scintilla',60),('scintilla',80),('g7r',60)):
    road=read('road-%s-%d'%(vehicle,limit))
    def event(tag):
        row,=find(road,'gcRoad| '+tag+' ')
        return row
    def alphas(tag):
        return dict((key,int(val)) for key,val in re.findall(r'([A-Za-z0-9_]+)=([01])',event(tag)))
    srcAlpha=alphas('MODEL')
    assert len(srcAlpha)==8 and all(srcAlpha.values())
    assert alphas('RESTORE')==srcAlpha
    for tag in ('LEFT','TURN','SET','OUT'):
        seen=alphas(tag)
        assert seen.keys()==srcAlpha.keys()
        assert sum(seen.values())==(4 if tag in ('LEFT','TURN') else 0)
    assert alphas('LEFT')==alphas('TURN')
    assert json.JSONDecoder().raw_decode(event('LEFT'))[0]['fit']==['Soft','','Soft','']
    assert json.JSONDecoder().raw_decode(event('SET'))[0]['fit']==['Soft','Hard']*2
    v=json.loads(event('SUMMARY'))
    assert v['model']==vehicle and v['limit']==limit and 0<v['wear']<1
    assert limit-3<v['mean']<=v['peak']<limit+1.9 and v['after']>limit+7
    assert v['spin']>60 and v['steering']>20 and v['err']<.002 and v['skew']<.0001
    print('%s %d km/h: peak %.2f km/h, after exit %.2f km/h; aligned rims, steering + spin verified.'%
          (vehicle,limit,v['peak'],v['after']))
for series,count in [('gt',7),('f1',22),('nascar',5)]:
    lane=read('lane-'+series)
    stat=json.loads(find(lane,'gcLane| SUMMARY ')[0])
    done=json.loads(find(lane,'gcLane| COMPLETED ')[0])
    assert done['stops']==1 and done['fit']==['Soft']*4 and done['inPit']
    assert stat['s'].lower()==series and stat['gap']==0 and stat['wheels']>100
    assert stat['entry']>20 and stat['returning']>8 and stat['cueToWork']>stat['ahead']>1.5
    assert stat['peak']<8.5 and stat['turn']<9.5
    assert 'lead 0 ' in find(lane,'gcLane| SERVICE ')[0]
    points=find(lane,'gcLane| T ')
    assert any('limit60 actors%d work'%count in p for p in points) and 'limitnil actors%d idle'%count in points[-1]
    print('%s: dispatched %.2f s before entry, %d actors, continuous return, peak %.2f m/s.'%
          (series,stat['ahead'],count,stat['peak']))
clip=read('clip')
stamp={n:float(t) for n,t in re.findall(r'gcLane\| FRAME (gc_movie_\d+) ([0-9.]+)',clip)}
captures=re.findall(r"Saved screenshot 'screenshots/(gc_movie_\d+)\.jpg'",clip)
times=sorted(stamp[n] for n in captures)
assert len(times)==len(set(captures))>1500 and 30<times[-1]-times[0]<32
assert max(b-a for a,b in zip(times,times[1:]))<.10
assert json.loads(find(clip,'gcLane| SUMMARY ')[0])['gap']==0
assert all(name in clip for name in (' step ',' loosen ',' tighten ',' wheel ',' pump ',' jack '))
print('Continuous clip:', len(times),'source captures,',len(find(clip,'gcLaneMix| ')), 'spatial events.')
widget=read('widget')
driver,carStatus=pair(find(widget,'gcWidget| Interrupted ')[0])
assert driver['stops']==1 and driver['pitResult']['ok'] is False
assert driver['inPit'] and carStatus['limiter']==60 and carStatus['mounted'] and not carStatus['held']
assert driver['fit']==['Soft','Hard','Soft','Soft']==[w['compound'] for w in carStatus['tires']]
assert all(w['fitted'] for w in carStatus['tires'])
print('Quick start: first tyre confirmed before cancellation, three original compounds retained.')
weekend=read('weekend')
p,q,r=[json.loads(line) for line in find(weekend,'gcWeekend| RESULT ')]
assert p['flag']==q['flag']==r['flag']=='checkered'
assert [d['id'] for d in q['drivers']]==[d['id'] for d in sorted(r['drivers'],key=lambda x:x['grid'])]
assert len(r['drivers'])==2 and all(d['lap']==2 and d['stops']==1 and d['status']=='finished' and not d['penalty'] for d in r['drivers'])
assert all(d['best']>0 and len(d['lastSectors'])==3 for d in q['drivers'])
assert [d['points'] for d in r['teams']]==[25,18]
def participants(tag):
    rows=[l.split(' ',1) for l in find(weekend,'gcWeekend| '+tag+' ')]
    assert sorted(identity for identity,_ in rows)==['bot-1','bot-2']
    return {identity:json.loads(payload) for identity,payload in rows}
plans,signals,cars=map(participants,('ORDER','PIT','CAR'))
assert plans['bot-1']['fuel']==0 and plans['bot-2']['fuel']==-1
for identity,order in plans.items():
    state,s=cars[identity],signals[identity]
    assert order['compound']=='Soft' and s['fit']==['Soft']*4
    assert s['call']<s['entry']<=s['limited']<s['exit']
    assert s['entry']-s['call']>1.5 and s['limited']-s['entry']<.35
    assert state['mounted'] and not state['held'] and not state.get('limiter')
    assert state['report']['ok'] and state['report']['fitted']==15 and state['compound']=='Soft'
    assert all(t['fitted'] and t['compound']=='Soft' for t in state['tires'])
    print('%s: dispatched %.2f s before entry, limiter confirmed in %.3f s, exited on four Soft.'%(
        identity,s['entry']-s['call'],s['limited']-s['entry']))
assert all(d['fit']==['Soft']*4 for d in r['drivers'])
print('Hirochi: practice, timed qualification, grid by time, 2 finishes, 2 stops, 2 different orders.')
oval=read('oval')
driver,v=pair(find(oval,'gcOval| AFTER ')[0])
assert v['mounted'] and v['limiter']==60 and driver['fit']==['','Hard','','Hard']
assert v['report']['ok'] and v['report']['fitted']==10
assert [bool(w.get('fitted')) for w in v['tires']]==[False,True]*2
assert 'MODEL g7r' in oval and driver['stops']==1 and not v['held'] and 11.8<v['fuel']<12.1
assert [w['compound'] for w in v['tires']]==['Medium','Hard']*2
assert 'rolling gate1' in oval and 'green gate2' in oval
ai=json.loads(find(oval,'gcOval| RESULT ')[0])['drivers'][0]
assert ai['lap']==2 and ai['status']=='finished' and ai['penalty']==0 and ai['stops']==1
assert ai['fit']==['Soft']*4 and ai['pitResult']['ok']
print('Oval: Vortex partial change, rolling start, 1 AI, 2 laps, 1 stop, no penalties.')
for key,count,series in (('gt12',84,'GT'),('f112',264,'F1'),('cup12',60,'NASCAR')):
    report=read(key)
    assert 'clients=12 peak=12 completed=12' in report and 'series='+series in report
    near,far,elevated=map(int,re.search(r'near=(\d+) simplified=(\d+) elevated=(\d+)',report).groups())
    assert 0<near<=8 and near+far==count and elevated==12
    idle,success,mounted,distant=map(int,re.search(
        r'waiting=(\d+) cars=(\d+) mounted=(\d+) distant=(\d+)',report).groups())
    assert idle==count and success==12 and mounted==48 and 0<distant<48
    print(key,re.search(r'fps=[0-9.]+',report)[0])
extra=read('repair-etkc')
for step in ('PARTIAL','FULL'):
    v=json.loads(find(extra,'gcRepair| '+step+' ')[0])
    assert not v['held'] and v['mounted'] and all(w['fitted'] and w['compound']=='Hard' for w in v['tires'])
    assert v['wingBroken']==(step=='PARTIAL')
repair=read('repair')
assert 'gcRepair| MODEL scintilla' in repair
def car(tag):
    return json.loads(find(repair,'gcRepair| '+tag+' ')[0])
assert car('DAMAGED')['wingBroken'] and car('PARTIAL')['wingBroken'] and not car('FULL')['wingBroken']
assert car('DAMAGED')['body']>car('PARTIAL')['body']
assert car('WHEELS')['compound']==car('FULL')['compound']=='Hard'
assert not car('FULL')['held'] and abs(car('FULL')['fuel']-car('PARTIAL')['fuel'])<.17
assert abs(car('FULL')['wear']-car('PARTIAL')['wear'])<.001
assert float(find(repair,'gcRepair| offset ')[0].split()[0])<.12
assert float(find(repair,' heading ')[0].split()[0])>.999
assert 'stops 3 penalty 0' in repair and find(repair,'gcRepair| RESTART ')
sc,flag=find(repair,'gcRepair| SC ')[0].rsplit(' ',1)
assert flag=='SC' and json.loads(sc)['speed']>2
assert json.loads(find(repair,'gcRepair| RESTART ')[0])['restarting']
print('Repair: broken wing preserved on partial service, full reset validated.')
contacts=json.loads(find(repair,'gcRepair| GRIPS ')[0])
for part in ('paddle','hammer','gun'):
    assert contacts['samples'][part]>200 and contacts['maxError'][part]<.001, part
assert not contacts['samples'].get('wing')
print('Grip checks on repair tools and release paddle OK. Removed accessory absent.')
