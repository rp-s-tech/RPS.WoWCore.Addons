"""Actual command browser rendering, editable chat insertion and live access."""
import unittest
import lua_runtime as runtime


class CommandsBrowserUX(runtime.LuaRuntimeCase):
    def check(self, mode):
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nMODE='" + mode
                     + "'\nassert(loadfile(ROOT..'/Addons/tests/fixtures/commands_browser_ux.lua'))()")

    def test_two_line_rows_preserve_complete_utf8_description(self):
        self.check("presentation")

    def test_buttons_and_shift_click_insert_without_execution(self):
        self.check("insert")

    def test_revoked_access_blocks_existing_controls_and_rows(self):
        self.check("access")

    def test_explicit_execute_uses_defaults_and_rejects_invalid_format(self):
        self.check("execute")


if __name__ == "__main__":
    unittest.main()
