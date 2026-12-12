"""Evaluate the live Lua animator, intercept poses before they reach the mesh pool."""
from pathlib import Path
import sys,os,math
root=Path(__file__).resolve().parents[1]
os.chdir(root)
sys.path.insert(0,str(root/'.tools'))
from lupa import luajit21
def script(path):
    return Path(path).read_text(encoding="utf-8-sig")
def test():
    env=luajit21.LuaRuntime(unpack_returned_tuples=True)
    env.execute("package.path='./shared/?.lua;./client/lua/?.lua;./client/?.lua;./?.lua;'..package.path")
    renderer=script('client/lua/ge/extensions/gridcrew/crew.lua')
    # Exact poses, not a reconstruction of gait or interpolation in Python.
    renderer=renderer.replace('c.s.actors[id]=nextPose','c.s.actors[id]=nextPose; checkBody(c,id,nextPose,foot)')
    renderer=renderer.replace("shape(c,shell,head,quatFromDir(axis,u))","shape(c,shell,head,quatFromDir(axis,u)); checkHead(c,id,head,pelvis,pelvis+up*(.425*length))")
    driver=script('tests/crew.lua').split('local function draw(t,at,custom,headcount)')[0]
    assert 'local crew=' in driver and 'local profile=' in driver
    env.globals().verbose='--detail' in sys.argv
    env.globals().extra='--extra' in sys.argv
    env.globals().neighbors='--pairs' in sys.argv
    env.globals().gap=next((float(x.split('=')[1]) for x in sys.argv if x.startswith('gap=')),None)
    env.globals().check='--check' in sys.argv
    env.globals().pick=next((x for x in ('GT','NASCAR','F1') if x in sys.argv),None)
    env.globals().simHz=next((int(x) for x in sys.argv if x.isnumeric()),30)
    env.globals().compiled=renderer
    code=driver.replace("local crew=require('ge/extensions/gridcrew/crew')","local crew=assert(loadstring(compiled))()")
    env.execute(code+script(Path(__file__).with_name("crowding.inc")))
if __name__=="__main__": test()
