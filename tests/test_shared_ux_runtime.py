"""Shared layout, native dropdowns and display-only secret-value boundaries."""
import unittest
import lua_runtime as runtime


class SharedUX(runtime.LuaRuntimeCase):
    def test_scroll_sidebar_dropdown_and_safe_display_contracts(self):
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\n"
                     "assert(loadfile(ROOT..'/Addons/tests/fixtures/shared_ux.lua'))()")


if __name__ == '__main__':
    unittest.main()
