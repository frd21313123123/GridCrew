"""Run from the project root. Only test dependency: lupa (pip install lupa)."""
from pathlib import Path
import sys, os, importlib
ROOT=Path(__file__).resolve().parents[1]
os.chdir(ROOT)
sys.path.insert(0,str(ROOT/'.tools'))
cases=[Path(x) for x in sys.argv[1:]] or sorted(Path('tests').glob('*.lua'))
for vm in ['luajit21','lua53']:
    L=importlib.import_module('lupa.'+vm).LuaRuntime
    files=[f for folder in ('client','shared','server','launch') for f in Path(folder).rglob('*.lua')]
    check=L()
    for path in files:
        check.compile(path.read_text(encoding='utf-8-sig'), name=str(path))
    print(vm,len(files),'compiled',flush=True)
    for path in cases:
        lua=L(unpack_returned_tuples=True)
        lua.execute("package.path='./shared/?.lua;./client/lua/?.lua;./client/?.lua;./?.lua;'..package.path")
        print('  ', path,flush=True)
        lua.execute(path.read_text(encoding='utf-8-sig'), name=str(path))
print('OK',flush=True)
