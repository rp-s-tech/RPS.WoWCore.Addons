"""Native Edit Mode transaction boundaries for addon-owned launcher settings."""
import unittest
import lua_runtime as runtime


class LauncherEditModeRuntime(runtime.LuaRuntimeCase):
    def check(self, mode):
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nMODE='" + mode
                     + "'\nassert(loadfile(ROOT..'/Addons/tests/fixtures/launcher_edit_mode.lua'))()")

    def test_save_and_native_dirty_flags(self):
        self.check("save")

    def test_revert_exit_and_switch_layout(self):
        self.check("revert")

    def test_native_buttons_keep_their_pre_hook_captured_handlers(self):
        self.check("captured_buttons")

    def test_preset_save_internal_revert_and_cancel(self):
        self.check("preset")

    def test_native_controls_access_and_combat(self):
        self.check("controls")


if __name__ == "__main__":
    unittest.main()
