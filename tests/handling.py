"""Exercise the Lua pit crew and measure final TSStatic wheel/glove transforms."""
import os
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
os.chdir(root)
sys.path.insert(0, str(root/'.tools'))
from lupa import luajit21


def read(name):
    return Path(name).read_text(encoding='utf-8-sig')


def run():
    runtime = luajit21.LuaRuntime(unpack_returned_tuples=True)
    runtime.execute("package.path='./shared/?.lua;./client/lua/?.lua;./client/?.lua;./?.lua;'..package.path")
    # Tag loose tyres by corner. All geometry is measured on the resulting
    # scene objects, independently of the animation's target positions.
    code = read('client/lua/ge/extensions/gridcrew/tyreCrew.lua')
    marker = "  shape(c,'wheel',center"
    assert code.count(marker) == 1
    runtime.globals().tyreModule = code.replace(marker, "  markWheel(i,part,scale)\n"+marker)
    runtime.execute("package.preload['/lua/ge/extensions/gridcrew/tyreCrew']=assert(loadstring(tyreModule))")
    runtime.globals().extended = '--extra' in sys.argv
    runtime.globals().verbose = '--detail' in sys.argv
    runtime.globals().allMasks = '--masks' in sys.argv
    runtime.globals().highRates = '--fast' in sys.argv
    runtime.globals().edges = '--edges' in sys.argv
    runtime.globals().replicas = '--replicas' in sys.argv
    fixture = read('tests/crew.lua').split('local function draw(t,at,custom,headcount)')[0]
    runtime.execute(fixture+read('tests/handling.inc'))


if __name__ == '__main__':
    run()
