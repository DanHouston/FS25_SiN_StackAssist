"""Run engine-independent Lua regression tests with the local test runtime."""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / ".test-tools"))
from lupa import LuaRuntime

lua = LuaRuntime()
compile_file = lua.eval("function(path) assert(loadfile(path)) end")
for path in ROOT.glob("*.lua"):
    compile_file(str(path))
for directory in (ROOT / "scripts", ROOT / "events"):
    for path in directory.glob("*.lua"):
        compile_file(str(path))
lua.globals().dofile("tests/test_overhang.lua")
