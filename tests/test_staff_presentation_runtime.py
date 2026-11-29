import unittest
import lua_runtime as runtime


class StaffPresentationRuntime(unittest.TestCase):
    setUpClass = classmethod(runtime.LuaRuntimeCase.setUpClass.__func__)
    run_lua = runtime.LuaRuntimeCase.run_lua

    def check(self, scenario):
        fixture = runtime.ROOT / "Addons/tests/fixtures/staff_presentation.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nSCENARIO='" + scenario
                     + "'\nassert(loadfile([[" + fixture.as_posix() + "]]))()")

    def test_chat_completion_popup_and_hooks_obey_demotion_and_regain(self): self.check("completion")
    def test_poi_pins_details_external_callbacks_and_sync_revoke(self): self.check("poi")
    def test_lod_initializers_and_selection_subscription_without_fake_login(self): self.check("lod")
    def test_selection_context_updates_group_once_and_preserves_aio_mover(self): self.check("selection")


if __name__ == "__main__": unittest.main()
