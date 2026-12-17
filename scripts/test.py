from pathlib import Path
from lupa.luajit21 import LuaRuntime

root = Path(__file__).resolve().parents[1]
plugin = root / "plainread.koplugin"
for source in sorted(plugin.glob("*.lua")):
    vm = LuaRuntime(unpack_returned_tuples=True)
    vm.compile(source.read_text(encoding="utf-8"), name=source.name)
    print("Syntax:", source.name)
for test in sorted((root / "tests").glob("test_*.lua")):
    vm = LuaRuntime(unpack_returned_tuples=True)
    vm.globals().PLUGIN_DIR = plugin.as_posix()
    vm.execute('package.path = PLUGIN_DIR .. "/?.lua;" .. package.path')
    vm.execute(test.read_text(encoding="utf-8"), name=test.name)
    print("PASS:", test.name)
