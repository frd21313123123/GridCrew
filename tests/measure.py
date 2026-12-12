"""Read the actual geometry and car telemetry emitted only by --lab --jacks."""
from pathlib import Path
import sys,statistics,json
path=Path(sys.argv[1]) if len(sys.argv)>1 else Path('GridTest/current/beamng.log')
data=path.read_text(encoding='utf-8-sig',errors='replace')
def report(data):
    baseline=None
    for series in ['GT','NASCAR','F1','ABORT']:
        rows=[]
        for line in data.splitlines():
            if 'gcJacks| S,'+series+',' in line:
                rows.append([float(x) for x in line.split('| S,')[1].split(',')[1:]])
        if not rows:
            assert '--check' not in sys.argv
            continue
        def values(i,a=-10,b=60):
            return [r[i] for r in rows if a<=r[0]<=b and (r[i] or i<4)]
        def span(i,a,b):
            v=values(i,a,b)
            return round((max(v)-min(v))*1000,3) if v else None
        ref=statistics.median(values(1,-1,.12))
        print(series,'samples',len(rows),'t',rows[-1][0],'start',ref)
        print('  lift mm %.2f residual %.2f peak +/- v %.3f %.3f roll %.3f %.3f count %d' %
              ((max(values(1))-ref)*1000,(rows[-1][1]-ref)*1000,max(values(2)),min(values(2)),
               min(values(3)),max(values(3)),max(values(11) or [0])))
        if len(rows[0])>=15:
            yaw=max(abs(r[13]) for r in rows)
            drift=max(r[14] for r in rows)
            print('  peak yaw degrees %.4f, max horizontal shift mm %.2f'%(yaw,drift*1000))
        if series!='F1':
            print('  mm ranges (coupled) shoe,hips,nozzle,station,foot,jack',*[span(i,2.1,12.7) for i in [4,5,6,7,9,8]])
            errs=[r[12] for r in rows if len(r)>12 and 2.12<r[0]<14 and r[12]>=0]
            if errs:print('  tip to selected cap, maximum mm',round(max(errs)*1000,4))
        if '--check' in sys.argv:
            assert len(rows[0])>=15 and yaw<1 and drift<.05
            assert len(rows)>80 and 'gcJacks| END '+series in data
            assert max(values(11))=={'GT':7,'F1':22,'NASCAR':5,'ABORT':7}[series]
            assert abs(rows[-1][1]-ref)<.008 and .045<max(values(1))-ref<.116
            assert max(abs(v) for v in values(2))<.55
            if series!='F1':
                assert len(errs)>20 and max(errs)<.001 and span(4,2.1,13.8)<1
                assert span(5,2.1,12.7)<8, 'fuel attendant moved with the chassis'
                if series!='ABORT':assert span(6,2.1,12.7)>40,'filler tip did not follow chassis'
            if series=='GT': assert span(7,2.1,13.8)<1 and span(9,2.1,12.7)<1
            if series=='NASCAR':
                assert max(values(3))-min(values(3))>.06
                # Side change takes place after lowering the first side.
                assert max(values(1,6.6,7.8))-ref<.015
                assert min(max(values(1,a,b))-ref for a,b in [(3,5),(10,11)])>.045
        if '--detail' in sys.argv:
            last=-1
            for r in rows:
                if r[0]<last+.15:continue
                last=r[0]
                print(' '.join('%6.3f'%v for v in [r[0],r[1]-ref,*r[2:10]]))
        for line in data.splitlines():
            tag='gcJacks| END '+series+' '
            if tag not in line: continue
            raw=line.split(tag)[1]
            d,idx=json.JSONDecoder().raw_decode(raw)
            car=json.loads(raw[idx:].strip())
            print('  stops %d, held %s, fuel %.3f, compound %s'%(d['stops'],car['held'],car['fuel'],car['compound']))
            if '--check' in sys.argv:
                assert d['stops']=={'GT':1,'NASCAR':2,'F1':3,'ABORT':3}[series]
                assert not car['held'] and not d.get('pit')
                if series!='ABORT': assert d['pitResult']['ok'] and car['compound']=='Soft'
                if series=='GT':baseline=car['fuel']
                if series in ('NASCAR','F1'):assert 13.9<car['fuel']-baseline<=14.001
                if series=='ABORT':assert not d['pitResult']['ok'] and 14<car['fuel']-baseline<28
report(data)
