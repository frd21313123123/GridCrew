"""Evaluate the live Lua animator, intercept poses before they reach the mesh pool."""
from pathlib import Path
import sys,os,math
root=Path(__file__).resolve().parents[1]
os.chdir(root)
sys.path.insert(0,str(root/'.tools'))
from lupa import luajit21
def script(path):
    return Path(path).read_text(encoding="utf-8-sig")
def test(options):
    env=luajit21.LuaRuntime(unpack_returned_tuples=True)
    env.execute("package.path='./shared/?.lua;./client/lua/?.lua;./client/?.lua;./?.lua;'..package.path")
    renderer=script('client/lua/ge/extensions/gridcrew/crew.lua')
    # Exact poses, not a reconstruction of gait or interpolation in Python.
    renderer=renderer.replace('c.s.actors[id]=nextPose','c.s.actors[id]=nextPose; checkBody(c,id,nextPose,foot)')
    renderer=renderer.replace("shape(c,shell,head,quatFromDir(axis,u))","shape(c,shell,head,quatFromDir(axis,u)); checkHead(c,id,head,pelvis,pelvis+up*(.425*length))")
    driver=script('tests/crew.lua').split('local function draw(t,at,custom,headcount)')[0]
    assert 'local crew=' in driver and 'local profile=' in driver
    env.globals().verbose='--detail' in options
    env.globals().extra='--extra' in options
    env.globals().neighbors='--pairs' in options
    env.globals().narrow='--narrow' in options
    env.globals().rightWall='--right' in options
    env.globals().field='--field' in options
    env.globals().distant='--distant' in options
    env.globals().gap=next((float(x.split('=')[1]) for x in options if x.startswith('gap=')),None)
    env.globals().inset=next((float(x.split('=')[1]) for x in options if x.startswith('inset=')),0)
    env.globals().stagger=next((float(x.split('=')[1]) for x in options if x.startswith('delay=')),2.26)
    env.globals().check='--check' in options
    env.globals().pick=next((x for x in ('GT','NASCAR','F1') if x in options),None)
    env.globals().simHz=next((int(x) for x in options if x.isnumeric()),30)
    env.globals().compiled=renderer
    code=driver.replace("local crew=require('ge/extensions/gridcrew/crew')","local crew=assert(loadstring(compiled))()")
    env.execute(code+script(Path(__file__).with_name("crowding.inc")))

if __name__=="__main__":
    if '--narrow-matrix' in sys.argv:
        # Full detail, mixed LOD under load, then the far meshes alone.
        for side in ([], ['--right']):
            for mode in ([], ['--field'], ['--distant']):
                print('Wall',side or 'left', mode or 'full', flush=True)
                test(['--narrow', '--check', '--detail', '20', *side, *mode])
    elif '--matrix' in sys.argv:
        # 21 configurations across all three series, plus seven extra
        # timings for the 44-person double stop. Reload the Lua modules
        # between layouts to include the first-frame allocation path.
        cases = [
            '', 'inset=1.5', 'inset=2', 'inset=2 delay=0', 'gap=6', 'gap=5.5',
            'F1 inset=1.75', 'F1 inset=1.25', 'F1 inset=2 20', 'F1 inset=2 45',
            'F1 inset=2 delay=1', 'F1 inset=2 delay=3', 'F1 inset=2 delay=4',
            'inset=2 18', 'inset=2 24', 'inset=2 60',
            'inset=2 delay=1.27', 'inset=2 delay=3.31', 'inset=2 delay=4.57',
            'inset=1.5 delay=1.98', 'inset=1.5 delay=0 25', 'inset=1.5 delay=3.15 24',
            'inset=2 delay=0.46 24', 'inset=2 delay=6.5 24', 'inset=2 delay=9.09 24',
            'gap=6.6', 'gap=7.5', 'gap=8.5',
        ]
        for case in cases:
            test(['--pairs','--check','--detail',*case.split()])
    else:
        test(sys.argv[1:])
