import unittest
import lua_runtime as runtime


class DmUxRuntime(runtime.LuaRuntimeCase):
    def test_dm_panels_and_command_contracts(self):
        fixture = runtime.ROOT / 'Addons/tests/fixtures/dm_ux.lua'
        self.run_lua('ROOT=[[' + runtime.ROOT.as_posix() + ']]\nassert(loadfile([[' + fixture.as_posix() + ']]))()')


if __name__ == '__main__':
    unittest.main()
