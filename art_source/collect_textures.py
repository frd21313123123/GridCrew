"""Collect only the GridCrew textures cooked by a fresh authoring profile."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import sys

root=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root))
from build import entries, textures


def collect(folder):
    files=dict(entries('client'))
    textures(files,True)
    output=Path(__file__).resolve().parent/'cooked'
    data={}
    manifest={}
    for path in sorted(files):
        if not path.startswith('art/gridcrew/') or not path.endswith('.png'):
            continue
        png=files[path]
        name=Path(path).with_suffix('.dds').name
        dds=(folder/name).read_bytes()
        width,height=struct.unpack_from('>2I',png,16)
        if dds[:4]!=b'DDS ' or struct.unpack_from('<2I',dds,12)!=(height,width):
            raise ValueError(f'Unexpected dimensions in {name}')
        data[name]=dds
        manifest[Path(path).name]=[hashlib.sha256(x).hexdigest() for x in (png,dds)]
    output.mkdir(exist_ok=True)
    for name,payload in data.items():
        (output/name).write_bytes(payload)
    (output/'manifest.json').write_bytes((json.dumps(manifest,indent=2)+'\n').encode())
    print(len(manifest),'textures collected')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder',type=Path,help='current/temp/art/gridcrew')
    collect(parser.parse_args().folder)
