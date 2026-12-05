# Runs the Lua tests under Lua 5.1 via lupa (pip install lupa).
import os, sys
import lupa.lua51 as lupa

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
FILES = [
    "tests/wow_mock.lua",
    "Libs/LibStub/LibStub.lua",
    "Libs/CallbackHandler-1.0/CallbackHandler-1.0.lua",
    "LibEncounter-1.0.lua",
    "Encounters.lua",
    "tests/tests.lua",
]

lua = lupa.LuaRuntime()
lua.execute('function UnitFactionGroup() return "Horde" end')
for f in FILES:
    src = open(os.path.join(ROOT, f), encoding="utf-8").read()
    lua.eval("function(src, name) assert(loadstring(src, name))() end")(src, "@" + f)
sys.exit(1 if lua.globals().TEST_FAILED else 0)
