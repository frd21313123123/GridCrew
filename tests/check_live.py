"""Replay selected observations from real BeamNG/BeamMP runs, without starting either program."""
import json
import math
from pathlib import Path
import re

base = Path(__file__).resolve().parent / 'evidence'


def read(name):
    return (base / (name + '.txt')).read_text(encoding='utf-8-sig').splitlines()


def run(tag):
    host, a, b = [read('mp-' + tag + '-' + actor) for actor in ('host', 'A', 'B')]
    assert 'BeamMP Server v3.9.3' in host[0]
    assert sum('now synced!' in msg for msg in host) >= 2
    assert any('Daytona / NASCAR / 24 gates / 12 boxes' in msg for msg in host)
    for i, log in enumerate((a, b)):
        assert 'HANDSHAKE v0.5.0 pid=' + str(i) in log
        assert 'TRACK daytonaspeedway 12 24' in log
        assert any(msg.startswith('CLOCK ') for msg in log)
        assert any(' 2/2 ' in msg and 'cupgen7' in msg and 'etkc' in msg for msg in log)
    return a, b


def status(log):
    return [json.loads(s[s.index('{'):]) for s in log if s.startswith('STATUS ') and '{' in s]


def states(log):
    return [re.sub(' (driver|admin) NASCAR ', ' NASCAR ', s) for s in log if s.startswith('STATE ')]


def check_pit():
    a, b = run('service')
    shared = set(states(a)).intersection(states(b))
    assert states(b)[0].endswith('0-0/3/active/0/0/0/in/2-2w/_Soft__Soft')
    assert sum('HANDSHAKE' in m for m in b) == 2  # Reconnected under a reused vehicle ID.
    assert any('Нужны права организатора' in msg for msg in b)
    for needle in ('/1/0/in/-/Soft_Soft_Soft_Soft',
                   '/2/0/in/-/Hard_Hard_Hard_Hard 1-0/4/active/0/1/0/in/-/Soft_Soft_Soft_Soft',
                   '/3/0/in/-/Medium_Hard_Medium_Hard 1-0/5/active/0/1/0/in/-/_Hard__Hard',
                   '/3/0/in/-/Medium_Hard_Medium_Hard 1-0/5/active/0/2/0/in/-/_Hard__Hard'):
        assert any(msg.endswith(needle) for msg in shared), needle
    assert any('practice SC' in s for s in shared)
    for log in (a, b):
        pts = [tuple(map(float, m.split(','))) for m in
               re.findall(r' 0-1 etkc vec3\(([^)]+)\)', '\n'.join(log))]
        assert any(math.dist(pts[0], p) > 40 for p in pts[1:])
    assert any('practice VSC driver NASCAR 1 1 1-0/' in s for s in b)
    i = next(i for i, m in enumerate(a) if m.endswith(' abort'))
    assert any(v.get('held') is False for v in status(a[i:i + 6]))
    repair = [v for v in status(b) if v.get('report', {}).get('pitId') == '2-18' and not v['held']][0]
    assert repair['report']['ok'] and repair['mounted'] and repair['limit'] == 88
    assert repair['report']['fitted'] == 0 and 13.9 < repair['fuel'] < 14.1
    print('BeamMP service: late join, matching partial and full fits, SC, abort, repair and VSC OK')


def scores(log, phase):
    for line in log:
        if not line.startswith('SCORE '):
            continue
        _, stamp, session, raw, sectors = line.split(' ', 4)
        if session == phase:
            yield stamp, raw.split('/'), json.loads(sectors)


def weekend(tag='weekend'):
    a, b = run(tag)
    shared = set(states(a)).intersection(states(b))
    assert any('0-0/3/active/0/1/0/in/-/Soft_Soft_Soft_Soft 1-0/4/active/0/1/0/in/-/Hard_Hard_Hard_Hard'
               in msg for msg in shared)
    if tag == 'complete':
        assert any('Loaded 27 Mods' in line for line in read('mp-complete-host'))
        # Real control inputs in the test profile, no AI teleport after green.
        for log in (a, b):
            assert sum(s.startswith('PEDALS ') for s in log) == 2
            assert not any(s.startswith('GO ') for s in log)
        assert any(s.endswith(' leave') for s in b)
        for suffix in (
            '1-0/4/active/0/0/0/out/-/Hard_Hard_Hard_Hard',
            'Soft_Medium_Soft_Medium 1-0/3/active/0/0/0/queue/2-7p/Hard_Hard_Hard_Hard',
            'Soft_Medium_Soft_Medium 1-0/3/active/0/1/0/in/-/Soft_Hard_Soft_Hard',
        ):
            assert any(s.endswith(suffix) for s in shared), suffix
        for line in shared:
            if '/queue/' in line:
                assert len(re.findall(r'/-?\d+-\d+w/', line)) == 1
        i = next(i for i, line in enumerate(b) if '/queue/' in line)
        waiting = status(b[i:i+4])
        assert waiting and all(not profile['held'] for profile in waiting)
        for log, fuel, tyre in [(a, 20, 'Soft'), (b, 17, 'Hard')]:
            assert any(row.get('limit') == 88 and not row['held'] and row.get('mounted')
                       and row['report']['ok'] and row['report']['fitted'] == 15
                       and row['compound'] == tyre and abs(row['fuel'] - fuel) < .1 for row in status(log))
    for phase in ('qualifying', 'race', 'finished'):
        rows = list(scores(a, phase))
        other = list(scores(b, phase))
        # A unicast sync reply can reach the same snapshot between two
        # broadcasts. Its packet clock is not the measured timing split.
        assert rows and len(rows) == len(other)
        assert [x[1:] for x in rows] == [x[1:] for x in other], phase
        skew = max(abs(float(x[0]) - float(y[0])) for x, y in zip(rows, other))
        assert skew <= .25, (phase, skew)
        if phase == 'finished':
            assert skew == 0
        if phase != 'finished':
            for car in ('0-0', '1-0'):
                assert {int(r[4]) for _, r, _ in rows if r[0] == car} == set(range(1, 25))
    assert len(rows) == 4
    for i, (_, r, sectors) in enumerate(rows):
        assert len(sectors) == 3 and abs(sum(sectors) - float(r[8])) < 1e-6
        assert r[5] == '1' and r[7] == 'finished'
        assert (r[0] == '1-0') == (i % 2 == 0)
        if i >= 2:
            # Stock script AI teleports to waypoint 1. The input-only controller does not.
            seconds = 30 if tag == 'weekend' else 0
            assert int(r[6]) == seconds and abs(float(r[9]) - float(r[8]) - seconds) < 1e-6
            assert r[1] == r[2] == str(i - 1) and int(r[10]) == (25 if i == 2 else 18)
    print(f'BeamMP {tag}: same 24 gates, sectors, qualifying grid, penalties and results on both clients')


def rolling():
    a, b = run('rolling')
    assert any('Loaded 27 Mods' in line for line in read('mp-rolling-host'))
    shared = set(states(a)).intersection(states(b))
    left = 'Soft_Medium_Soft_Medium'
    right = 'Soft_Hard_Soft_Hard'
    parked = next(line for line in shared if
                  f'0-0/3/active/0/2/0/in/-/{left} 1-0/3/active/0/1/0/queue/' in line)
    free = min((line for line in shared if
                f'0-0/3/active/0/2/0/in/-/{left} 1-0/3/active/0/1/0/in/' in line),
               key=lambda line: float(line.split()[1]))
    assert free.endswith('p/Hard_Hard_Hard_Hard')
    # The first driver remained parked on the marks for a deliberate pause.
    assert float(free.split()[1]) - float(parked.split()[1]) >= 20
    idle = b.index(next(s for s in b if s.startswith('STATE ' + parked.split()[1] + ' ')))
    moving = b.index(next(s for s in b if s.startswith('STATE ' + free.split()[1] + ' ')))
    waiting = status(b[idle:moving])
    assert waiting and all(not profile['held'] and profile['limit'] == 88 for profile in waiting)
    assert any(s.endswith(f'0-0/3/active/0/2/0/in/-/{left} 1-0/3/active/0/2/0/in/-/{right}')
               for s in shared)
    for log, mask in [(a, 10), (b, 5)]:
        assert any(p.get('report', {}).get('fitted') == mask and not p['held'] and p['mounted']
                   and p.get('limit') == 88 for p in status(log))
    # No gate is counted before the leader reaches the restart line.
    race = list(scores(a, 'race'))
    assert race == list(scores(b, 'race'))
    assert float(race[2][0]) - float(race[0][0]) > 90
    for car in ('0-0', '1-0'):
        assert {int(r[4]) for _, r, _ in race if r[0] == car} == set(range(1, 25))
    result = list(scores(a, 'finished'))
    assert len(result) == 2 and result == list(scores(b, 'finished'))
    for i, (_, r, sectors) in enumerate(result):
        assert r[0] == str(i)+'-0' and r[5:8] == ['1', '0', 'finished']
        assert len(sectors) == 3 and abs(sum(sectors)-float(r[8])) < 1e-6
        # The common race clock starts at the restart line before the lap timing line.
        assert float(r[9]) >= float(r[8])
    print('BeamMP rolling: one shared stall until the car moves, formation lap, immediate matching splits and finish OK')


def spacing():
    scenarios = read('spacing')
    assert len(scenarios) >= 39
    for line in scenarios:
        assert 'close=0 ' in line and 'frames=' in line, line
    for family, count in [('gt', 7), ('f1', 22), ('cup', 5)]:
        records = read('new' + family + '12')
        assert any('clients=12 peak=12 completed=12 ' in s for s in records)
        assert any(f'waiting={count*12} cars=12 mounted=48' in s for s in records)
        lane = read('lane-new' + family)
        summary = json.loads(next(s.split('SUMMARY ')[1] for s in lane if 'SUMMARY ' in s))
        assert summary['gap'] == 0 and summary['ahead'] > 1 and summary['returning'] > 0
        for log in (records, lane):
            measured = next(s for s in log if 'spacing frames=' in s)
            assert ' close=0 ' in measured, measured
    for model in ('cupgen7', 'etkc'):
        log = read('dstop-' + model)
        def record(key):
            row = next(s for s in log if 'gcDaytona| ' + key in s)
            return json.loads(row[row.index('{'):])
        before, box, done = record('BEFORE'), record('BOX'), record('RESULT')
        assert abs(box['fuel'] - before['fuel']) < .05
        assert box['limit'] == done['limiter'] == 88 and 18.9 < done['fuel'] < 19.1
        assert done['report']['ok'] and not done['held'] and done['left'] > .36
        assert done['stops'] == 1 and done['offset'] < .35
        assert any(' close=0 ' in s for s in log)
        if model == 'etkc':
            assert done['external'] and done['fit'] == ['Soft', '', 'Soft', '']
            assert [round(t['wear'], 2) for t in done['tires']] == [0, .37, 0, .37]
        else:
            assert done['fit'] == ['Soft']*4
    print(f'{len(scenarios)} spacing scenarios, 12 concurrent stops per series, wall clearance and partial tyre wear OK')


if __name__ == '__main__':
    check_pit()
    weekend()
    weekend('complete')
    rolling()
    spacing()
