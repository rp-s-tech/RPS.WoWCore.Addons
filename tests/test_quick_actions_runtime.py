"""Quick navigation: game-only defaults, explicit staff opt-in, no client role gate."""
import unittest
import lua_runtime as runtime


class QuickActionsRuntime(runtime.LuaRuntimeCase):
    def check(self, scenario):
        fixture = runtime.ROOT / "Addons/tests/fixtures/quick_actions.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nSCENARIO='" + scenario
                     + "'\nassert(loadfile([[" + fixture.as_posix() + "]]))()")

    def test_navigation_hides_staff_by_default_and_enables_on_request(self):
        self.check("navigation")

    def test_module_clicks_open_compact_popout_and_external_modules_keep_their_window(self):
        self.check("popout")

    def test_extension_owner_and_minimum_cannot_be_lowered(self):
        self.check("ownership")

    def test_context_and_compartment_only_execute_explicit_selection(self):
        self.check("menu")

    def test_selection_persists_without_running_or_granting_actions(self):
        self.check("selection")

    def test_world_tools_route_fixed_commands_and_track_the_settings_aura(self):
        self.check("worldobjects")


if __name__ == "__main__":
    unittest.main()
