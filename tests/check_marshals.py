"""Verify the actual Daytona practice and race. Keep only allowlisted telemetry.
Capture with --practice and --race pointing to two disposable BeamNG logs.
Use --save only after both in-game checks have shut down normally.
"""
from pathlib import Path
import argparse
import json
import re
from itertools import groupby

target = Path(__file__).parent / 'evidence' / 'daytona070.json'
modes = {'waiting', 'ready', 'deploy', 'collect', 'pace', 'inLap', 'pit'}


def lines(path, tag):
    raw = Path(path).read_text(encoding='utf-8', errors='replace')
    assert 'engine::MainLoop::shutdown' in raw
    assert not re.search(r'\|E\|(?:GELua\.[^\n|]*[Gg]rid[Cc]rew|.*\|.*(?:gcMarshal|gcSafety|modules/apps/GridCrew))', raw)
    assert 'Uncaught TypeError' not in raw
    data = [x.split('.' + tag + '|', 1)[1].strip()
            for x in raw.splitlines() if '.' + tag + '|' in x]
    assert data and data[0] == 'BEGIN 0.7.0'
    return data


def capture(practice, race):
    result = {'practice': [], 'race': [], 'sanctions': {}}
    for line in lines(practice, 'gcSafety'):
        row = line.split()
        if row[0] == 'OK':
            result['return'] = {'object': int(row[2]), 'metres': float(row[4]), 'bay': float(row[7])}
        elif row[0][0].isdigit() and row[2] != 'waiting':
            assert row[2] in modes
            result['practice'].append([float(row[0]), row[2], float(row[6]), float(row[8]), float(row[11])])
    data = lines(race, 'gcMarshal')
    assert 'SC IN PIT' in data and 'REVIEWS {}' in data
    assert data[-1] == 'OK three distinct penalties served, no stop credit'
    assert not any('INTERRUPTED' in line for line in data)
    for line in data:
        row = line.split()
        if line.startswith('FORMED '):
            q = json.loads(line[7:])
            assert q['joined'] and q['formed']
            result['count'] = int(q['count'])
        elif line.startswith('GREEN '):
            result['green'] = round(float(row[1]), 3)
        elif line.startswith('OK same ID '):
            result['raceCar'] = int(row[3])
            result['clearance'] = float(row[5])
        elif line.startswith('SERVED EVIDENCE '):
            stops = json.loads(line.split(' ', 2)[2])
            for i, kind in enumerate(('drive', 'stopGo', 'hold'), 1):
                stop = stops['bot-' + str(i)]
                assert stop['kind'] == kind
                result['sanctions'][kind] = {k: round(float(stop[k]), 3) for k in
                    ('entered', 'stop', 'released', 'completed', 'exit') if k in stop}
        elif line.startswith('DECISIONS '):
            judgments = json.loads(line[10:])
            assert sorted(x.get('decision', '-') for x in judgments) == ['done']*3 + ['drive', 'hold', 'stopGo']
        elif row[0][0].isdigit() and 'sanction' not in line and 'raceCar' not in result:
            assert row[2] in modes and row[1] in ('green', 'SC')
            result['race'].append([float(row[0]), row[1], row[2], float(row[5]),
                                   row.count('inside'), row.count('outside')])
    return result


def verify(result):
    practice = result['practice']
    race = result['race']
    assert [k for k, _ in groupby(p[1] for p in practice)] == [
        'ready', 'deploy', 'collect', 'inLap', 'pit', 'ready']
    assert practice[0][2] < .4 and practice[-1][2] < .4
    assert all(0 <= p[2] < 52 for p in practice)
    for p, q in zip(practice, practice[1:]):
        assert 0 < q[0] - p[0] < 4.5
        assert 0 <= q[3] - p[3] < 48*(q[0] - p[0]) + 1
    parked = result['return']
    assert 3850 < parked['metres'] < 4100 and parked['bay'] < 2.1
    assert [k for k, _ in groupby(p[2] for p in race)] == [
        'ready', 'deploy', 'collect', 'pace', 'inLap', 'pit', 'ready']
    assert result['count'] == 3 and result['clearance'] > 2.65
    assert sum(1 for p in race if p[2]=='inLap' and p[4]==2 and p[5]==1) >= 5
    assert any(p[1]=='SC' and p[2]=='pit' and p[0] < result['green'] for p in race)
    assert race[-1][1]=='green' and race[-1][0]>result['green'] and race[-1][3]<.4
    assert result['raceCar'] > 0 and parked['object'] > 0
    stops = result['sanctions']
    assert set(stops) == {'drive', 'stopGo', 'hold'}
    for stop in stops.values():
        assert result['green'] < stop['entered'] < stop['completed'] <= stop['exit']
    dt, sg, hold = (stops[k] for k in ('drive', 'stopGo', 'hold'))
    assert 'stop' not in dt and dt['completed']==dt['exit']
    assert 9.96 <= sg['released']-sg['stop'] < 10.1 and sg['completed']==sg['exit'] > sg['released']
    assert 4.96 <= hold['completed']-hold['stop'] < 5.1 and hold['completed'] < hold['exit']
    print('Daytona: parked SC, %.1f m, bay %.2f m, 3-car train, two files, green, DT, stop/go and hold OK' %
          (parked['metres'], parked['bay']))


if __name__ == '__main__':
    args = argparse.ArgumentParser()
    args.add_argument('--practice')
    args.add_argument('--race')
    args.add_argument('--save', action='store_true')
    opt = args.parse_args()
    if opt.practice or opt.race:
        assert opt.practice and opt.race
        telemetry = capture(opt.practice, opt.race)
        verify(telemetry)
        if opt.save:
            target.write_text(json.dumps(telemetry, allow_nan=False, separators=(',', ':')) + '\n', encoding='utf-8')
    else:
        assert not opt.save
        verify(json.loads(target.read_text(encoding='utf-8')))
