"""Check anonymised measurements from a four-stop ETK run (--lab --jacks).

The test extension reconstructs the tread and the contact point of each glove
from their final mesh transforms. A frame can contain several moving wheels.
Only samples above 0.065 m/s enter this report. For the approach/exit, see
handling.py as well: it checks for missing wheels and unreturned equipment.
"""
from argparse import ArgumentParser
import json
import math
from pathlib import Path
import re

evidence = Path(__file__).with_name('evidence') / 'tyres051.json'
cases = ('GT', 'NASCAR', 'F1', 'ABORT')


def collect(path):
    runs = {}
    row = {}
    for line in path.read_text(encoding='utf-8-sig', errors='replace').splitlines():
        if 'gcGrip| WHEEL ' in line:
            series, key, time, speed, gap = line.split('gcGrip| WHEEL ')[1].split()
            assert series in cases and re.fullmatch('[1-4](fresh|used|recall|stored)', key)
            assert all(math.isfinite(float(i)) for i in (time, speed, gap))
            assert 0.0649 <= float(speed) and float(gap) >= 0
            wheel = row.setdefault(key, dict(samples=0, maxGapMm=0, maxSpeed=0))
            wheel['samples'] += 1
            wheel['maxGapMm'] = max(wheel['maxGapMm'], round(1000*float(gap), 2))
            wheel['maxSpeed'] = max(wheel['maxSpeed'], float(speed))
        elif 'gcGrip| SOCKET ' in line:
            raise AssertionError(line.split('gcGrip| ')[1])
        elif 'gcJacks| END ' in line:
            name = line.split('gcJacks| END ')[1].split()[0]
            assert name == cases[len(runs)]
            runs[name], row = dict(sorted(row.items())), {}
    return runs


def check(runs):
    assert list(runs) == list(cases)
    for name, row in runs.items():
        kinds = ('fresh', 'used') if name != 'ABORT' else ('fresh', 'recall')
        for index in range(1, 5):
            for kind in kinds:
                assert row[str(index)+kind]['samples'] > 4, (name, index, kind)
        count = sum(x['samples'] for x in row.values())
        worst = max(x['maxGapMm'] for x in row.values())
        peak = max(x['maxSpeed'] for x in row.values())
        print(f'{name}: {count} moving samples, peak gap {worst:.2f} mm, peak speed {peak:.2f} m/s')
        assert count >= 200 and 0 <= worst <= 40 and 0 < peak < 7.6, name


if __name__ == '__main__':
    args = ArgumentParser()
    args.add_argument('log', type=Path, nargs='?')
    args.add_argument('--export', action='store_true', help='save checked summaries only')
    opts = args.parse_args()
    runs = collect(opts.log) if opts.log else json.loads(evidence.read_text(encoding='utf8'))
    check(runs)
    if opts.export:
        assert opts.log
        evidence.write_text(json.dumps(runs, indent=2)+'\n', encoding='utf8', newline='\n')
