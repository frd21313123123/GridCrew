"""Verify the captured Daytona T3 scene on two independent BeamMP clients.

Pass both logs and --export only after a new controlled test. The evidence
contains numeric animation and service data only. Do not publish raw logs.
"""
import argparse
import json
from itertools import combinations
import math
from pathlib import Path
import re
from check_repair import read_online

evidence = Path(__file__).with_name("evidence")/"crew051.json"


def collect(path):
    text = path.read_text(encoding="utf-8-sig", errors="replace")
    assert 'gcLive| HANDSHAKE v0.5.1 ' in text and 'gcLive| TRACK daytonaspeedway' in text
    assert not re.search(r'\|E\|[^\n|]*(?:gridcrew|gridlab)', text, re.I)
    assert re.search(r'gcLive\| STATE [^\n]*/3/active/0/5/0/in/-/Soft_Medium_Soft_Medium', text)
    points, stops, times = [], [], []
    for line in text.splitlines():
        if "gcLive| " not in line:
            continue
        row = line.split('gcLive| ', 1)[1]
        if len(stops)<3 and row.startswith('STATE ') and '/3/active/' in row:
            time = float(row.split()[1])
            match = re.search(r'/3/active/0/(\d+)/0/in/([^/]+)/(\S*)', row)
            if not match:
                continue
            n, plan, wheels = match.groups()
            if plan.endswith(('p','w')):
                times.append(time)
            elif int(n) == len(stops)+1:
                assert times and points
                stops.append(dict(order=times[0], changes=times[1:], release=time,
                                  tyres=wheels.split('_'), entries=len(points)))
                times = []
        if row.startswith('GEOM '):
            phase, time, count, detail, _, _, size, *wheels = row.split()[1:]
            assert int(size) == len(wheels)
            points.append((phase, float(time), int(count), int(detail),
                           [list(map(float, s.split('/'))) for s in wheels]))
    assert len(stops) == 3, 'Expected orders at rest, on approach and stopped short'
    for k, stop in enumerate(stops):
        start = stop['entries']
        del stop['entries']
        after = [q for q in points[start:] if stop['release']+3.8 <= q[1] < stop['release']+9]
        assert after, 'Keep sampling for nine seconds after release'
        pose = after[-1][4]
        stop['parked'] = sorted([w for w in pose if w[0] < -1.98], key=lambda w: w[1])
        stop['atAxles'] = len(pose)-len(stop['parked'])
        active = [p for p in points if stop['order'] <= p[1] <= stop['release']+3.8]
        stop['samples'] = len(active)
        stop['minCrew'] = min(p[2] for p in active)
        stop['maxCrew'] = max(p[2] for p in active)
        stop['minDetail'] = min(p[3] for p in active)
        stop['maxDetail'] = max(p[3] for p in active)
    return stops


def check(session):
    for i, compound in enumerate(('Soft', 'Hard', 'Medium')):
        sides = [session[name][i] for name in ('pilot', 'observer')]
        for row in sides:
            assert row['minCrew'] == row['maxCrew'] == row['maxDetail'] == 5
            assert row['samples'] > 70 and row['tyres'] == [compound]*4
            assert row['atAxles'] == 4 and len(row['parked']) == 4
            assert all(p[0] < -1.98 and abs(p[1]) < 4.77 for p in row['parked'])
            assert min(math.dist(a,b) for a,b in combinations(row['parked'], 2)) > .68
            assert len(row['changes']) >= 3 and row['order'] < row['changes'][0] < row['release']
        a, b = sides
        for key in ('order', 'changes', 'release', 'tyres'):
            assert a[key] == b[key], (key, a[key], b[key])
        if i == 1:
            assert a['minDetail'] == 0 and a['changes'][0]-a['order'] > 3
        gap = max(math.dist(p,q) for p,q in zip(a['parked'], b['parked']))
        assert gap < .05, gap
        print(f"{compound}: {a['samples']}/{b['samples']} samples, five mechanics, "
              f"four separate tyres returned, largest slot difference {gap:.3f} m")

    driver, spectator = session['combined']
    for data in (driver, spectator):
        assert data['PART']['stops'] == 4 and data['PART']['ok']
        assert data['FULL']['stops'] == 5 and data['FULL']['ok']
        assert data['WORK']['before'] == ['Soft', 'Medium', 'Soft', 'Medium']
    for tag in ('MID', 'WORK'):
        for field in ('start', 'point', 'repair'):
            assert driver[tag][field] == spectator[tag][field]
    assert driver['DENT']['hit'] > driver['MID']['hit'] > driver['PART']['hit']
    assert driver['PART']['hit'] < .001 and not driver['PART']['held']
    assert 5.9 < driver['PART']['fuel']-driver['DENT']['fuel'] < 6.01
    before, after = driver['BEFORE'], driver['FULL']
    assert before['hit'] > .1 and before['broken'] and before['held']
    assert after['hit'] < .001 and after['broken'] == after['plastic'] == 0
    assert not after['held'] and after['limit'] == 88
    assert before['compound'] == after['compound']
    assert after['driftXY'] < .03 and after['driftZ'] < .06
    assert abs(before['fuel']-after['fuel']) < .05
    assert before['now'] < driver['WORK']['start']+60 < after['now']
    print("Combined tyre, body and fuel service, followed by full repair OK")


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--pilot', type=Path)
    parser.add_argument('--observer', type=Path)
    parser.add_argument('--export', action='store_true')
    options = parser.parse_args()
    if options.pilot or options.observer or options.export:
        assert options.pilot and options.observer
        assert not options.pilot.samefile(options.observer)
        results = dict(pilot=collect(options.pilot), observer=collect(options.observer))
        results['combined'] = [read_online(options.pilot, True), read_online(options.observer, False)]
    else:
        results = json.loads(evidence.read_text(encoding='utf8'))
    check(results)
    if options.export:
        evidence.write_text(json.dumps(results, indent=2)+'\n', encoding='utf8', newline='\n')
