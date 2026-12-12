"""Check distribution layout, the identical shared modules, and exclusion of lab code."""
from pathlib import Path
from zipfile import ZipFile
from hashlib import sha256
import json
root = Path(__file__).resolve().parents[1]
dist = root / 'dist'
def unpack(filename):
    with ZipFile(dist / filename) as package:
        assert package.testzip() is None
        assert len(set(package.namelist())) == len(package.namelist())
        assert all(not n.startswith('/') and '..' not in n.split('/') for n in package.namelist())
        return {n:package.read(n) for n in package.namelist()}
client = unpack('GridCrew.zip')
plugin = unpack('GridCrewServer.zip')
bundle = unpack('GridCrew_BeamMP.zip')
sources = unpack('GridCrew_Source.zip')
for helper in ('gridcrewTry', 'gridcrewLocal'):
    name = f'launch/{helper}.lua'
    assert sources[name] == (root / name).read_bytes()
    assert not any(helper in n for n in (*client, *plugin, *bundle))
assert not any(n.lower().startswith(('mptest/', 'gridcrewdrive/', 'backups/')) for n in sources)
assert not any(n.lower().endswith(('.toml', '.log', '.exe', '.zip', '.dll')) for n in sources)
assert 'GridCrew.local.json' not in sources
for name in ('GridCrew.local.example.json', 'Start-GridCrewLocal.ps1', 'GridCrew-Daytona.cmd',
             'DAYTONA_RU.md', 'art_source/portable.py', 'art_source/collect_textures.py'):
    assert sources[name] == (root / name).read_bytes()
assert b'File\x00' not in sources['art_source/crew_preview.png']
assert json.loads(client['ui/modules/apps/GridCrew/app.json'])['version']=='0.7.0'
assert bundle['RESULTS.md']==sources['tests/RESULTS.md']
assert bundle['README_RU.md']==sources['README_RU.md']
assert bundle['RACE_CONTROL_RU.md']==sources['RACE_CONTROL_RU.md']==(dist/'RACE_CONTROL_RU.md').read_bytes()
assert bundle['Resources/Client/GridCrew.zip'] == (dist/'GridCrew.zip').read_bytes()
for path,data in plugin.items():
    assert (dist/path).read_bytes() == data == bundle['Resources/Server/'+path]
assert json.loads(plugin['GridCrewServer/config.json']) == {'admins':[], 'autoTrack':True, 'autoPractice':True, 'fullRepair':False}
for name in ['race.lua','service.lua','neutral.lua','stewards.lua','circuit.lua']:
    assert client['lua/ge/extensions/gridcrew/'+name] == plugin['GridCrewServer/shared/'+name] == sources['shared/'+name]
for n in ['GridCrew.blend','GridCrew_Animation.blend','GridCrew_Safety.blend','build_pace.py','gc_collada.py','build_animation.py','build_crew.py','build_sound.py','surfaces.py','tailoring.py','slicks.py']:
    assert sources['art_source/'+n] == (root/'art_source'/n).read_bytes()
for contents in [client,plugin]:
    for path,b in contents.items():
        assert not path.endswith(('.inc','.blend','.py','.log','dentProbe.lua'))
        if path.endswith('.lua'):
            assert b'gcHeat' not in b and b'thermalClip' not in b
            assert all(x not in b for x in [b'gcSafety',b'gcMarshal',b'M.tryPenalties',b'gcLab',b'gcRoad',b'gcLane',b'gcWidget',b'gcField',b'gcJacks',b'gcOval',b'gcWeekend',b'gcRepair',b'gcFilm',b'gcMix',b'gcDaytona',b'gcLive',b'gcLocal',b'M.clip',b'M.probe',b'M.liftCount',b'shutdown(',b'screenshot.doScreenshot'])
assert client['lua/ge/extensions/gridcrew/main.lua'] == sources['client/lua/ge/extensions/gridcrew/main.lua']
assert not any(n.endswith('/wing.dae') for n in client)
assert 'антикрыл' not in client['ui/modules/apps/GridCrew/app.html'].decode().lower()
assert client['gridcrew/daytona.json']==plugin['GridCrewServer/tracks/daytona.json']==sources['client/gridcrew/daytona.json']
assert 'lua/ge/extensions/gridcrew/spacing.lua' in client
assert 'lua/ge/extensions/gridcrew/rolling.lua' in client
for name in ['thermal','tyres','blowout']:
    n='lua/vehicle/gridcrew/'+name+'.lua'
    assert client[n]==sources['client/'+n]
assert client['art/gridcrew/pace.materials.json']==sources['client/art/gridcrew/pace.materials.json']
for circuit in ['daytona','hirochi','oval']:
    track=json.loads(client['gridcrew/'+circuit+'.json'])
    assert 'pos' in track['scBay'] and 'dir' in track['scBay']
for name in ['paceRoof','paceLeft','paceRight','pacePass','treadBand','treadSide','treadWear']:
    mesh=[n for n in client if n.startswith('art/gridcrew/mesh_') and n.endswith('/'+name+'.dae')]
    assert len(mesh)==1 and client[mesh[0]]==sources['client/art/gridcrew/'+name+'.dae']
assert json.loads(sources['tests/evidence/daytona070.json'])['count']==3
assert json.loads(sources['tests/evidence/thermal060.json'])['etkc']['after']['stops']==1
assert len([n for n in client if n.endswith('.dae')]) >= 35
assert any(n.endswith('/fuelVest.dae') for n in client)
assert any(n.endswith('/wheelRoad.dae') for n in client)
for mode in ('Grip','Open','Carry'):
    for hand in ('','Left'):
        assert any(n.endswith('/glove'+mode+hand+'.dae') for n in client)
for material in ('quilt','braid','machined','slick','hide'):
    for slot in ('normal','color','data'):
        assert 'art/gridcrew/'+material+'.'+slot+'.dds' in client
assert any(n.endswith('/forearmLeft.dae') for n in client) and 'art/gridcrew/twill.normal.dds' in client
assert not any(n.startswith('art/gridcrew/') and n.endswith('.png') for n in client)
materials=json.loads(client['art/gridcrew/main.materials.json'])
for mat in materials.values():
    for stage in mat['Stages']:
        for key in ('baseColorMap','normalMap','roughnessMap'):
            if key in stage:
                ref=stage[key]
                assert ref.endswith('.png') and client[ref[1:-4]+'.dds'].startswith(b'DDS ')
meshes=sorted(n for n in client if n.endswith('.dae'))
revision=sha256(b''.join(client[n] for n in meshes)).hexdigest()[:12]
assert all(n.startswith('art/gridcrew/mesh_'+revision+'/') for n in meshes)
assert ("'mesh_"+revision+"/'").encode() in client['lua/ge/extensions/gridcrew/crew.lua']
assert len([n for n in client if n.endswith('.ogg')]) == 8
demo=json.loads(client['gridcrew/hirochi.json'])
assert len(demo['gates'])==17 and len(demo['grid'])==12 and len(demo['boxes'])==12
assert sorted(b['team'] for b in demo['boxes']) == list(range(1,13))
oval=json.loads(client['gridcrew/oval.json'])
assert len(oval['gates'])==len(oval['grid'])==len(oval['boxes'])==12
assert oval['level']=='smallgrid' and len(oval['route'])==200
import math
length=sum(math.dist(p,oval['route'][i-1]) for i,p in enumerate(oval['route']))
assert abs(length-1000)<.1
for line in (dist/'SHA256.txt').read_text().splitlines():
    digest,name=line.split()
    assert digest == sha256((dist/name).read_bytes()).hexdigest()
print("Distribution layout, shared code, source, release isolation and hashes OK")
