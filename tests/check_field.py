"""Verify three 12-car runs captured with tests/field.inc on Hirochi Raceway."""
import argparse
import json
from pathlib import Path
import re

evidence = Path(__file__).with_name("evidence") / "field051.json"
crews = {"F1": 22, "GT": 7, "NASCAR": 5}
groups = (
    "frames poses close base helmet torso cross",
    "clients peak completed fps series",
    "near simplified elevated",
    "waiting cars mounted distant",
)


def collect(path):
    text = path.read_text(encoding="utf-8-sig", errors="replace")
    assert "Level loaded: /levels/hirochi_raceway/" in text
    assert "engine::MainLoop::shutdown" in text
    assert not re.search(r"\|E\|[^\n|]*(?:gridcrew|gcField)", text, re.I)
    rows = [s.split("gcField| ", 1)[1] for s in text.splitlines() if "gcField| " in s]
    result = {}
    for group in groups:
        keys = group.split()
        row, = (r for r in rows if re.match(r"(?:spacing |geometry )?" + keys[0] + "=", r))
        values = dict(re.findall(r"(\w+)=([\w.]+)", row))
        assert set(values) == set(keys)
        for key in keys:
            value = values[key]
            result[key] = value if key == "series" else (float(value) if "." in value else int(value))
    return result


def verify(captures):
    assert set(captures) == set(crews)
    for series, size in crews.items():
        row = captures[series]
        assert row["series"] == series
        assert all(row[k] == 12 for k in ("clients", "peak", "completed", "elevated", "cars"))
        assert row["mounted"] == 48 and row["waiting"] == size * 12
        assert row["near"] > 0 and row["simplified"] > 0
        assert row["frames"] > 0 and row["fps"] > 0
        assert row["poses"] == row["frames"] * row["waiting"]
        assert row["close"] == 0
        for key, limit in (("base", .53), ("helmet", .33), ("torso", .412), ("cross", .36)):
            assert row[key] >= limit, (series, key, row[key])
        print(f'{series}: {row["frames"]} frames, {row["waiting"]} people, '
              f'{row["fps"]:.2f} fps, all 12 cars on Hard, no clearance violations')


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--logs", nargs=3, type=Path, metavar=("F1", "GT", "NASCAR"))
    parser.add_argument("--export", action="store_true", help="save verified numerical evidence")
    args = parser.parse_args()
    if args.export and not args.logs:
        parser.error("--export requires --logs")
    data = ({k: collect(v) for k, v in zip(crews, args.logs)}
            if args.logs else json.loads(evidence.read_text(encoding="utf-8")))
    verify(data)
    if args.export:
        evidence.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8", newline="\n")
