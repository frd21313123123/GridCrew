"""Verify the stored ETK tests, or measure a local --lab --dent run.

An optional --pilot / --observer pair reads the gcLive test harness. Only
numeric samples and the service results are retained. Never copy raw logs.
"""
import argparse
import json
import math
import re
from pathlib import Path

evidence = Path(__file__).with_name('evidence') / 'repair051.json'
stages = ('DENT', 'MID', 'PART', 'HARD', 'WORK', 'FULL', 'ABORTEND', 'BLOCK', 'MIXED')


def read_solo(log):
    rows = {}
    for line in log.read_text(encoding='utf-8-sig', errors='replace').splitlines():
        if 'gcDent| ' not in line:
            continue
        assert '|E|' not in line, 'the game test failed'
        tag, raw = line.split('gcDent| ', 1)[1].split(' ', 1)
        if tag == 'PASS':
            rows['shift'] = float(raw.split('shift=')[1])
        elif tag in ('NEW','DENT','MID','PART','HARD','BEFORE','FULL'):
            data = json.loads(raw)
            rows[tag] = {k:data[k] for k in ('fender','door','fuel','time','eligible','broken','stops','penalty','held','compound')}
    return rows


def read_online(log,owner):
    text = log.read_text(encoding='utf-8-sig', errors='replace')
    assert 'HANDSHAKE v0.5.1' in text
    status, jobs, physical = {}, {}, {}
    for line in text.splitlines():
        if 'gcLive| STATUS world daytonaspeedway' in line and owner:
            match = re.search(r'etkc vec3\(([^)]+)\) (\{.*\})$',line)
            if match:
                status=json.loads(match[2])
                status['pos'] = [float(k) for k in match[1].split(',')]
        elif 'gcLive| JOB ' in line:
            tag, raw = line.split('gcLive| JOB ')[1].split(' ',1)
            if tag not in stages and tag not in ('BEFORE','ABORTMID'):
                continue
            data=json.loads(raw)
            assert data['full'] and data['penalty']==0
            row={'stops':data['stops'],'now':data['now']}
            if 'pit' in data:
                p=data['pit']
                row.update(start=p['start'],repair=p['order']['repair'],point=p['order']['profile']['body'])
                if row['repair']=='full':
                    assert p['order']['consent'] is True
                    row['before']=p['before']
            elif 'pitResult' in data:
                row['ok']=data['pitResult']['ok']
            if owner:
                assert status['allowed'] and status['canFull']
                row.update({k:status[k] for k in ('held','fuel','pos','compound','limit','body')})
            jobs[tag]=row
        elif 'libbeamng.gcDent:' in line and '| ' in line:
            tag, raw = line.split('| ',1)[1].split(' ',1)
            if tag in stages or tag in ('BEFORE','ABORTMID'):
                data=json.loads(raw)
                physical[tag]={k:data[k] for k in ('broken','plastic','hit')}
        elif 'gcLive| STATE ' in line:
            if '/0/3/0/in/-/Soft__Soft_' in line:
                jobs['afterFull']=['Soft','','Soft','']
            if '/0/4/0/in/-/Soft_Hard_Soft_Hard' in line:
                jobs['afterMixed']=['Soft','Hard','Soft','Hard']
    if owner:
        origin=jobs['BEFORE']['pos']
        for row in jobs.values():
            if isinstance(row,dict) and 'pos' in row:
                pos=row.pop('pos')
                row['driftXY']=math.dist(pos[:2],origin[:2])
                row['driftZ']=abs(pos[2]-origin[2])
    for tag,values in physical.items():
        jobs[tag].update(values)
    return jobs


def check_solo(s):
    assert s['NEW']['eligible']==0 and s['DENT']['eligible']>=1
    assert s['DENT']['fender']>.01 and s['DENT']['fender']>s['MID']['fender']>s['PART']['fender']
    assert s['PART']['fender']<.001 and s['PART']['stops']==1 and not s['PART']['held']
    assert s['HARD']['door']>.05 and s['HARD']['broken']>0
    pre,post=s['BEFORE'],s['FULL']
    assert pre['time']-s['HARD']['time']>59 and pre['broken']>0 and pre['held']
    assert post['stops']==2 and post['penalty']==0 and not post['held']
    assert post['door']<.001 and post['broken']==post['eligible']==0 and s['shift']<.08
    assert pre['compound']==post['compound'] and abs(post['fuel']-pre['fuel'])<.05
    print('Hirochi ETK: fender %.3f -> %.3f mm, door %.3f -> %.3f mm' %
          tuple(s[k][p]*1000 for k,p in [('DENT','fender'),('PART','fender'),('HARD','door'),('FULL','door')]))


def read_scintilla(log):
    rows={}
    for line in log.read_text(encoding='utf-8-sig',errors='replace').splitlines():
        m=re.search(r'(?:libbeamng\.gcDent:\d+|main\.gcDent)\| (DENT|PART|DENT2|FULL) (\{.*\})$',line)
        if m:
            row=rows.setdefault(m[1],{})
            data=json.loads(m[2])
            row.update({k:data[k] for k in ('fuel','broken','hit','plastic','stops') if k in data})
    return rows


def check_scintilla(data):
    dent,part,before,after=[data[k] for k in ('DENT','PART','DENT2','FULL')]
    assert dent['hit']>.01 and part['hit']<.001 and part['stops']==1
    assert dent['plastic']>part['plastic']==0 and part['broken']==dent['broken']>0
    assert before['broken']>0 and after['broken']==0 and after['stops']==2
    assert abs(before['fuel']-after['fuel'])<.05
    print('Hirochi Scintilla: fender %.3f -> %.3f mm, %d broken links restored by full service' %
          (1000*dent['hit'],1000*part['hit'],before['broken']))


def check_mp(owner,remote):
    for t in stages:
        assert owner[t]['stops']==remote[t]['stops'] and owner[t]['limit']==88
        assert owner[t].get('ok')==remote[t].get('ok')
    for tag in ('MID','WORK'):
        for k in ('start','repair','point'):
            assert owner[tag][k]==remote[tag][k]
    assert owner['DENT']['hit']>owner['MID']['hit']>owner['PART']['hit']
    assert owner['PART']['hit']<.001 and owner['PART']['ok'] and owner['PART']['stops']==1
    assert owner['WORK']['held'] and owner['BEFORE']['broken']>0 and owner['HARD']['hit']>.05
    assert owner['BEFORE']['now']-owner['WORK']['start']<60
    end=owner['FULL']
    assert end['now']-owner['WORK']['start']>60 and end['ok'] and end['stops']==3
    assert not end['held'] and end['broken']==end['plastic']==0 and end['hit']<.001
    assert end['driftXY']<.03 and end['driftZ']<.06 and abs(end['fuel']-owner['BEFORE']['fuel'])<.05
    assert owner['WORK']['before']==owner['afterFull']==remote['afterFull']
    assert owner['afterMixed']==remote['afterMixed']==['Soft','Hard','Soft','Hard']
    assert owner['ABORTMID']['held'] and not owner['ABORTEND']['held']
    assert owner['BLOCK']['hit']>.01 and owner['BLOCK']['stops']==3 and not owner['ABORTEND']['ok']
    assert owner['MIXED']['hit']<.001 and owner['MIXED']['ok'] and owner['MIXED']['stops']==4
    assert 2.90<owner['MIXED']['fuel']-owner['BLOCK']['fuel']<3.01
    print('Daytona ETK: owner physics, timings, anchor, stop results, cancellation and compounds OK')
    print('Dent observed in spectator physics before repair:',remote['DENT']['plastic']>0)


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    for name in ('solo','stock','scintilla','pilot','observer','export'):
        parser.add_argument('--'+name,type=Path)
    args=parser.parse_args()
    assert bool(args.pilot)==bool(args.observer)
    data={} if any((args.solo,args.pilot,args.stock,args.scintilla)) else json.loads(evidence.read_text(encoding='utf-8'))
    if args.solo:
        data['solo']=read_solo(args.solo)
    if args.stock:
        data['stock']=read_solo(args.stock)
    if args.scintilla:
        data['scintilla']=read_scintilla(args.scintilla)
    if args.pilot:
        data.update(pilot=read_online(args.pilot,True),observer=read_online(args.observer,False))
    if 'solo' in data:
        check_solo(data['solo'])
    if 'stock' in data:
        check_solo(data['stock'])
    if 'scintilla' in data:
        check_scintilla(data['scintilla'])
    if 'pilot' in data:
        check_mp(data['pilot'],data['observer'])
    if args.export:
        assert set(data)=={'solo','stock','scintilla','pilot','observer'}
        args.export.write_text(json.dumps(data,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
