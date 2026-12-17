"""Staff view against the shared reputation transport (no game or DB)."""
import unittest

import lua_runtime as runtime


class ReputationGM(runtime.LuaRuntimeCase):
    def test_staff_case(self):
        fixture = runtime.ROOT / "Addons/tests/fixtures/reputation_gm.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nassert(loadfile([["
                     + fixture.as_posix() + "]]))()")


if __name__ == "__main__":
    unittest.main()
