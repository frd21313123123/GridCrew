"""Verify the shipped COLLADA references, geometry and mono Vorbis headers."""
import json
import math
import struct
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ART = ROOT / 'client/art/gridcrew'
MATERIALS = json.loads((ART / 'main.materials.json').read_text())
MATERIALS.update(json.loads((ART / 'pace.materials.json').read_text()))
NS = '{http://www.collada.org/2005/11/COLLADASchema}'


def check_shape(path):
    root = ET.parse(path).getroot()
    assert root.tag == NS + 'COLLADA' and root.get('version') == '1.4.1'
    assert root.findtext('./{*}asset/{*}up_axis') == 'Z_UP'
    assert float(root.find('./{*}asset/{*}unit').get('meter')) == 1
    ids = {e.attrib['id']: e for e in root.iter() if 'id' in e.attrib}
    for node in root.iter():
        for field in ('source', 'url', 'target'):
            ref = node.get(field, '')
            if ref.startswith('#'):
                assert ref[1:] in ids, (path, ref)
    for ref in root.findall('.//{*}material'):
        mat = ref.get('name')
        assert MATERIALS[mat]['mapTo'] == mat
    lengths = {}
    for source in root.findall('.//{*}mesh/{*}source'):
        arr = source.find('{*}float_array')
        attr = source.find('./{*}technique_common/{*}accessor')
        values = list(map(float, arr.text.split()))
        assert all(map(math.isfinite, values))
        lengths[source.get('id')] = int(attr.get('count'))
        assert len(values) == int(arr.get('count')) == int(attr.get('count')) * int(attr.get('stride'))
    for vertices in root.findall('.//{*}vertices'):
        lengths[vertices.get('id')] = lengths[vertices.find('{*}input').get('source')[1:]]
    count = 0
    if path.stem in ('far','far_low'):
        assert len({t.get('material') for t in root.findall('.//{*}triangles')}) == 2
    for tri in root.findall('.//{*}triangles'):
        assert tri.get('material') in ids
        indices = list(map(int, tri.findtext('{*}p').split()))
        inputs = tri.findall('{*}input')
        n = int(tri.get('count'))
        assert len(indices) == n * 3 * len(inputs)
        for entry in inputs:
            sub = indices[int(entry.get('offset'))::len(inputs)]
            assert 0 <= min(sub) <= max(sub) < lengths[entry.get('source')[1:]]
        count += n
    assert count > 0
    return count


def coords(file):
    root=ET.parse(file).getroot()
    return list(map(float,root.findtext('.//{*}source/{*}float_array').split()))


def check_wheel_models():
    budgets=[]
    for name in ('wheel.dae','wheelRoad.dae'):
        p=ART/name
        vertices=coords(p)
        radius=max(math.hypot(y,z) for y,z in zip(vertices[1::3],vertices[2::3]))
        assert abs(radius-.34)<.0001, (name,radius)
        assert abs(min(vertices[::3])+.15)<.01 and abs(max(vertices[::3])-.15)<.01
        batches=ET.parse(p).findall('.//{*}triangles')
        assert any(t.get('material')=='gcPit_stripe-material' for t in batches)
        budgets.append(sum(int(t.get('count')) for t in batches))
    assert len(batches)==3 and budgets[1]<budgets[0]/10
    # Each recessed tread-depth indicator has an eight-vertex floor. There
    # are four on each of the inner, centre and outer tracks of the slick.
    vertices=coords(ART/'wheel.dae')
    wells=[x for x,y,z in zip(*[iter(vertices)]*3) if abs(x)<.1 and .334<math.hypot(y,z)<.337]
    assert len(wells)==96
    for location in [-.069,0,.069]:
        assert sum(abs(x-location)<.005 for x in wells)==32
    # Thermal meshes must sit just over the surface and stay cheap to draw.
    for name,rmin,rmax,width,budget in [('treadBand',.339,.344,.066,450),
                                          ('treadSide',.294,.307,.002,600),
                                          ('treadWear',.33656,.34234,.05679,1300)]:
        p=ART/(name+'.dae')
        xyz=coords(p)
        radii=[math.hypot(y,z) for y,z in zip(xyz[1::3],xyz[2::3])]
        assert abs(min(radii)-rmin)<.0001 and abs(max(radii)-rmax)<.0001, name
        assert abs(max(xyz[::3])-min(xyz[::3])-width)<.0001, name
        assert check_shape(p)<=budget
    print('Wheel LOD triangles',*budgets)


if __name__ == '__main__':
    check_wheel_models()
    files = sorted(f for f in ART.glob('*.dae') if f.name!='wing.dae')
    assert len(files) >= 35
    for mode in ('Grip','Open','Carry'):
        left=ART/('glove'+mode+'Left.dae')
        right=ART/('glove'+mode+'.dae')
        assert left.is_file() and right.is_file()
        a,b=coords(left),coords(right)
        assert len(a)==len(b) and max(a[2::3])>.02 and min(a[2::3])<-.1
        assert abs(min(a[::3])+max(b[::3]))<.001
        assert abs(max(a[::3])+min(b[::3]))<.001
        assert max(abs(z) for z in coords(ART/'forearm.dae')[2::3])<.295
    assert {'helmetAir','helmetTech','lever','forearmLeft','fuelVest'} <= {p.stem for p in files}
    for mat in MATERIALS.values():
        for stage in mat.get('Stages', []):
            for slot in ('baseColorMap','normalMap','roughnessMap'):
                if stage.get(slot):
                    tex=(ART / Path(stage[slot]).name).read_bytes()
                    assert tex[:8] == b'\x89PNG\r\n\x1a\n' and struct.unpack_from('>2I',tex,16)==(512,512)
    assert {'airfoot', 'airjack', 'airtank', 'airplug'} <= {p.stem for p in files}
    assert {'paceRoof','paceLeft','paceRight','pacePass'} <= {p.stem for p in files}
    triangle_count = sum(map(check_shape, files))
    assert triangle_count > 220000
    samples = sorted((ART / 'sfx').glob('*.ogg'))
    assert len(samples) >= 8
    for sample in samples:
        buf = sample.read_bytes()
        assert buf[:4] == b'OggS'
        pos = buf.index(b'\x01vorbis') + 7
        version, channels, hz = struct.unpack_from('<IBI', buf, pos)
        assert (version, channels, hz) == (0, 1, 44100)
    print(f'{len(files)} COLLADA objects, {triangle_count} triangles, {len(samples)} mono sounds. OK')
