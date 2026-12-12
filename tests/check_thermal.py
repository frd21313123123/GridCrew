"""Verify --lab --thermal logs and export whitelisted numeric samples only."""
import argparse
import json
import math
import re
from pathlib import Path

target=Path(__file__).parent/'evidence'/'thermal060.json'
stages={0:'start',1:'straight',2:'right',3:'left',5:'stopped',63:'cool',7:'box',10:'after'}
motors=('etkc','scintilla')


def clean(t):
    return dict(compound={'Medium':'Medium','Soft':'Soft'}[t['compound']],
                tread=[float(x) for x in t['surface']],mean=float(t['celsius']),
                core=float(t['core']),gas=float(t['air']),brake=float(t['brake']),
                kPa=float(t['kPa']),load=int(t['load']),grip=float(t['gain']),
                wear=round(float(t['wear'])*100,4),trim=int(t['trim']),serial=int(t['serial']),
                flat=float(t['flat']),grain=float(t['grain']),km=float(t['km']))


def process(file):
    text=Path(file).read_text('utf-8',errors='replace')
    car=re.findall(r'gcHeat\| DONE (\w+)',text)
    assert len(car)==1 and car[0] in motors, 'Missing completion marker'
    errors=[line[:140] for line in text.splitlines()
            if '|E|' in line and ('gridcrew' in line.lower() or 'gcHeat' in line)]
    assert not errors,errors[:5]
    read=[json.loads(line.split('gcHeat| SAMPLE ')[1]) for line in text.splitlines() if 'gcHeat| SAMPLE ' in line]
    samples=[r for r in read if r['step']!=0 or r.get('mode')=='active']
    assert len(samples)>150
    for r in samples:
        assert r['mode']=='active' and r['press'] and len(r['tires'])==4, r['step']
        assert abs(r['track']-r['atm']-12)<.2
        for t in r['tires']:
            assert not t['damaged'] and len(t['surface'])==len(t['zoneWear'])==len(t['bands'])==3
            assert all(i in range(1,6) for i in t['bands'])
            assert abs(sum(t['surface'])/3-t['celsius'])<.14
            assert abs(max(t['zoneWear'])-100*t['wear'])<.06
    out=dict(samples=len(samples),air=float(samples[-1]['atm']),road=float(samples[-1]['track']),
             peak=max(t['celsius'] for r in samples for t in r['tires']),
             maxSpeed=round(max(r['speed'] for r in samples)*3.6,1))
    for step,name in stages.items():
        row=[r for r in samples if r['step']==step][-1]
        out[name]=dict(time=round(float(row['t']),2),kmh=round(row['speed']*3.6,1),
                       stops=int(row['stops']),held=bool(row['held']),wheels=[clean(t) for t in row['tires']])
    return car[0],out


def verify(car,x):
    def tires(stage):
        return x[stage]['wheels']
    assert x['samples']>150 and x['maxSpeed']>145 and x['peak']>95
    assert x['after']['stops']==1 and not x['after']['held'] and x['box']['stops']==0
    assert x['start']['kmh']<1 and x['cool']['kmh']<1
    assert all(t['compound']=='Medium' and abs(t['mean']-x['air'])<2 for t in tires('start'))
    for stage in stages.values():
        assert len(tires(stage))==4
        for t in tires(stage):
            assert len(t['tread'])==3
            assert all(math.isfinite(z) and -70<=z<=224 for z in t['tread'])
            assert .46<=t['grip']<=1.06 and 70<t['kPa']<350 and 0<=t['wear']<=100
    left,right=tires('right')[:2]
    assert left['mean']>right['mean']+12 and left['tread'][2]>left['tread'][0]+5
    assert left['load']>right['load'] and left['wear']>right['wear']
    assert max(t['flat'] for t in tires('stopped'))>.04
    for i,(start,stop,cool,box,after) in enumerate(zip(*(tires(s) for s in ('start','stopped','cool','box','after')))):
        assert stop['mean']>cool['mean']+10 and cool['gas']>start['gas']+2
        assert stop['mean']>stop['core'] and cool['core']>start['core']
        assert cool['kPa']>start['kPa']+2 and cool['wear']>start['wear']
        assert abs(stop['wear']-cool['wear'])<.015 and stop['serial']==box['serial']
        if i in (0,2):
            assert after['compound']=='Soft' and after['serial']>box['serial']
            assert after['trim']==(-10 if i==0 else 15) and after['wear']<.02 and after['flat']==0
            assert 59<after['mean']<=71 and after['gas']>49 and after['core']>60
        else:
            assert after['compound']=='Medium' and after['trim']==0 and after['serial']==box['serial']
            assert abs(after['wear']-box['wear'])<.02 and after['flat']==box['flat']
    print(car,x['samples'],'samples, peak',x['peak'],'C, active pressure, selective stop OK')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('logs',nargs='*')
    parser.add_argument('--export',action='store_true')
    args=parser.parse_args()
    if args.export and not args.logs:
        parser.error('Supply one complete log for each car')
    records=dict(process(f) for f in args.logs) if args.logs else json.loads(target.read_text('utf-8'))
    for car,record in records.items():
        verify(car,record)
    if args.export or not args.logs:
        assert set(records)==set(motors)
    if args.export:
        target.write_text(json.dumps(records,ensure_ascii=True,allow_nan=False,indent=2)+'\n',encoding='utf-8')
