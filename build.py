"""Portable build. No BeamNG installation required, no files written to the game."""
from pathlib import Path
import json,shutil,hashlib,zipfile,sys
ROOT=Path(__file__).resolve().parent
def entries(src):
    for f in sorted((ROOT/src).rglob('*')):
        if f.is_file() and not f.name.startswith('.'):
            if f.suffix=='.json':
                json.loads(f.read_text(encoding='utf-8-sig'))
            yield f.relative_to(ROOT/src).as_posix(),f.read_bytes()

def make(file,content):
    file.parent.mkdir(parents=True,exist_ok=True)
    with zipfile.ZipFile(file,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=7) as z:
        for name,data in sorted(content.items()):
            z.writestr(zipfile.ZipInfo(name,date_time=(2026,1,1,0,0,0)),data,compress_type=zipfile.ZIP_DEFLATED)
    with zipfile.ZipFile(file) as z:
        assert not z.testzip()
    print(file.name,len(content),'files',file.stat().st_size,'bytes')

def textures(c, cook):
    # Keep Blender's filenames intact in the sources. The engine's texture
    # cooker needs its .normal suffix and resolves PNG references to DDS.
    prefix='art/gridcrew/'
    c[prefix+'twill.normal.png']=c.pop(prefix+'twill_n.png')
    mats=prefix+'main.materials.json'
    c[mats]=c[mats].replace(b'twill_n.png',b'twill.normal.png')
    if cook:
        return
    folder=ROOT/'art_source/cooked'
    checksums=json.loads((folder/'manifest.json').read_text(encoding='utf-8'))
    for path in sorted(c):
        if not path.startswith(prefix) or not path.endswith('.png'):
            continue
        name=Path(path).name
        raw=c.pop(path)
        dds=(folder/Path(name).with_suffix('.dds')).read_bytes()
        if checksums.get(name)!=[hashlib.sha256(x).hexdigest() for x in (raw,dds)]:
            raise ValueError(f'Update the cooked texture for {name}. See README_RU.md')
        c[path[:-4]+'.dds']=dds

def build(lab=False):
    base=ROOT/'dist'
    c=dict(entries('client'))
    textures(c,lab and '--cook-textures' in sys.argv)
    sv=dict(entries('server/GridCrewServer'))
    sv['tracks/daytona.json']=c['gridcrew/daytona.json']
    # Keep the retired accessory in the Blender source only.
    c.pop('art/gridcrew/wing.dae',None)
    # BeamNG caches compiled COLLADA against the path. Archive dates are
    # deterministic, so an updated mesh needs a fresh resource name.
    meshes=sorted(n for n in c if n.endswith('.dae'))
    revision=hashlib.sha256(b''.join(c[n] for n in meshes)).hexdigest()[:12]
    key='lua/ge/extensions/gridcrew/crew.lua'
    assert b'local shapeRoot=path\n' in c[key]
    c[key]=c[key].replace(b'local shapeRoot=path\n',f"local shapeRoot=path..'mesh_{revision}/'\n".encode())
    for path in meshes:
        c[f'art/gridcrew/mesh_{revision}/'+Path(path).name]=c.pop(path)
    for name,data in entries('shared'):
        c['lua/ge/extensions/gridcrew/'+name]=data
        sv['shared/'+name]=data
    icon=ROOT/'art_source/crew_preview.png'
    if 'ui/modules/apps/GridCrew/app.json' in c:
        c['ui/modules/apps/GridCrew/app.png']=icon.read_bytes()
    if lab:
        # Only the disposable lab package contains the in-game test hook.
        key='lua/ge/extensions/gridcrew/main.lua'
        body=c[key].decode().rstrip()
        assert body.endswith('return M')
        harness=next(('tests/'+name+'.inc' for name in ('inspect','widget','road','approach','field','weekend','jacks','oval','repairs','daytona','safety','train','dent','thermal') if '--'+name in sys.argv),'tests/lab.inc')
        # A lab sampler must be installed inside shape(), never during
        # preloading. Reject ambiguous replacements before starting a run.
        assert c['lua/ge/extensions/gridcrew/crew.lua'].count(b'local p=pool[name]')==1
        if harness=='tests/dent.inc':
            c['lua/vehicle/extensions/dentProbe.lua']=(ROOT/'tests/dentProbe.inc').read_bytes()
        if '--penaltyrun' in sys.argv:
            assert '--train' in sys.argv
            body=body[:-8]+'M.tryPenalties=true\nreturn M'
        if '--pits-only' in sys.argv:
            assert '--field' in sys.argv
            body=body[:-8]+'M.pitsOnly=true\nreturn M'
        if '--f1' in sys.argv:
            assert '--field' in sys.argv or '--approach' in sys.argv
            body=body[:-8]+'M.fullField=true\nreturn M'
        if '--cup' in sys.argv:
            assert ('--field' in sys.argv or '--approach' in sys.argv) and '--f1' not in sys.argv
            body=body[:-8]+'M.cupField=true\nreturn M'
        if '--car-only' in sys.argv:
            assert '--oval' in sys.argv
            body=body[:-8]+'M.carOnly=true\nreturn M'
        if '--field' in sys.argv or '--approach' in sys.argv or '--daytona' in sys.argv:
            geom='lua/ge/extensions/gridcrew/crew.lua'
            body=body[:-8]+(ROOT/'tests/spacing.inc').read_text(encoding='utf8')+'\nreturn M'
            c[geom]=c[geom].replace(b'c.s.actors[id]=nextPose',b'c.s.actors[id]=nextPose; if not detailed then M.poseProbe(frame,c,id,nextPose) end')
            marker=b'shape(c,shell,head,quatFromDir(axis,u))'
            c[geom]=c[geom].replace(marker,marker+b'; M.poseProbe(frame,c,id,nextPose,head,pelvis,pelvis+up*(.425*length))')
        if '--field' in sys.argv:
            geom='lua/ge/extensions/gridcrew/crew.lua'
            c[geom]=c[geom].replace(b'frame=frame+1',b'frame=frame+1;M.detailCount,M.lodCount,M.liftCount,M.roadCount,M.allWheels=0,0,0,0,0')
            c[geom]=c[geom].replace(b'local p=pool[name]',b"if c.mounted then M.allWheels=M.allWheels+1; if name=='wheelRoad' then M.roadCount=M.roadCount+1 end end\n  local p=pool[name]")
            c[geom]=c[geom].replace(b'c.s.actors[id]=nextPose',b'c.s.actors[id]=nextPose; if detailed then M.detailCount=M.detailCount+1 else M.lodCount=M.lodCount+1 end')
            c[geom]=c[geom].replace(b'  locate(c)',b'  if c.jackTravel>.05 then M.liftCount=M.liftCount+1 end\n  locate(c)')
        if '--jacks' in sys.argv or '--repairs' in sys.argv or '--approach' in sys.argv:
            geom='lua/ge/extensions/gridcrew/crew.lua'
            if '--clip' in sys.argv:
                body=body[:-8]+'M.clip=true\nreturn M'
                marker=b'c.s.heard[key]=true'
                c[geom]=c[geom].replace(marker,marker+b'\n  if M.sfx then M.sfx(c.t-(c.pit.ready or c.t),name,volume or .6,pitch or 1,pos) end')
        if '--thermal' in sys.argv and '--clip' in sys.argv:
            body=body[:-8]+'M.thermalClip=true\nreturn M'
        if '--road' in sys.argv:
            geom='lua/ge/extensions/gridcrew/crew.lua'
            if '--low' in sys.argv: body=body[:-8]+'M.kmh=30\nreturn M'
            if '--fast' in sys.argv: body=body[:-8]+'M.kmh=80\nreturn M'
        if '--jacks' in sys.argv or '--repairs' in sys.argv or '--approach' in sys.argv or '--road' in sys.argv:
            c[geom]=c[geom].replace(b'local p=pool[name]',b'if M.probe then M.probe(name,pos,c,q) end\n  local p=pool[name]').replace(b'c.occupied[id]=true',b'c.occupied[id]=true; c.person=id')
            c[geom]=c[geom].replace(b'local cap=onBody(c,home)',b'local cap=onBody(c,home); c.testCap=cap')
        if '--jacks' in sys.argv or '--approach' in sys.argv:
            loose='lua/ge/extensions/gridcrew/tyreCrew.lua'
            c[loose]=c[loose].replace(b"  shape(c,'wheel',center",b"  c.gripPart,c.gripIndex=part,i; shape(c,'wheel',center")
            c[geom]=c[geom].replace(b'if M.probe then M.probe(name,pos,c,q) end',
                b'if M.probe then M.probe(name,pos,c,q) end; M.gripProbe(c,name,pos,q,scale)')
            body=body[:-8]+(ROOT/'tests/grip.inc').read_text(encoding='utf8')+'\nreturn M'
        c[key]=(body[:-8]+(ROOT/harness).read_text(encoding='utf8')+'\nreturn M\n').encode()
        make(ROOT/'.lab/mods/GridCrew.zip',c)
        return
    assert len([n for n in c if n.endswith('.dae')])>=35 and sum(n.endswith('.ogg') for n in c)>=8
    for name in ['scripts/gridcrew/modScript.lua','ui/modules/apps/GridCrew/app.json','lua/ge/extensions/gridcrew/main.lua','lua/vehicle/extensions/gridcrewService.lua','gridcrew/hirochi.json']:
        assert name in c, name
    make(base/'GridCrew.zip',c)
    server={'GridCrewServer/'+name:data for name,data in sv.items()}
    for name,data in server.items():
        dest=base/name
        dest.parent.mkdir(parents=True,exist_ok=True)
        dest.write_bytes(data)
    make(base/'GridCrewServer.zip',server)
    bundle={'Resources/Client/GridCrew.zip':(base/'GridCrew.zip').read_bytes(),
            'RESULTS.md':(ROOT/'tests/RESULTS.md').read_bytes(),
            'RACE_CONTROL_RU.md':(ROOT/'RACE_CONTROL_RU.md').read_bytes(),
            'README_RU.md':(ROOT/'README_RU.md').read_bytes()}
    bundle.update({'Resources/Server/'+n:b for n,b in server.items()})
    make(base/'GridCrew_BeamMP.zip',bundle)
    shutil.copyfile(ROOT/'README_RU.md',base/'README_RU.md')
    shutil.copyfile(ROOT/'RACE_CONTROL_RU.md',base/'RACE_CONTROL_RU.md')
    shutil.copyfile(ROOT/'tests/RESULTS.md',base/'RESULTS.md')
    sources={prefix+'/'+name:value for prefix in ['shared','tests','client','server','art_source','launch'] for name,value in entries(prefix)
             if '__pycache__' not in name and not name.endswith('.blend1')}
    for name in ('build.py','README_RU.md','RACE_CONTROL_RU.md','DAYTONA_RU.md','STATUS_RU.md','GridCrew-Daytona.cmd',
                 'GridCrew.local.example.json','Start-GridCrewLocal.ps1'):
        sources[name]=(ROOT/name).read_bytes()
    make(base/'GridCrew_Source.zip',sources)
    (base/'SHA256.txt').write_text(''.join(f'{hashlib.sha256(f.read_bytes()).hexdigest()}  {f.name}\n' for f in sorted(base.glob('*.zip'))))
if __name__=='__main__': build('--lab' in sys.argv)
