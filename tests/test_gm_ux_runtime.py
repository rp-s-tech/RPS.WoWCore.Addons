"""GM presentation callbacks against the current command/AIO contracts."""
import unittest
import lua_runtime as runtime


class GmUxRuntime(runtime.LuaRuntimeCase):
    def test_gm_editor_inputs_dropdowns_and_command_routing(self):
        fixture = runtime.ROOT / "Addons/tests/fixtures/gm_ux.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nassert(loadfile([["
                     + fixture.as_posix() + "]]))()")


if __name__ == "__main__":
    unittest.main()
