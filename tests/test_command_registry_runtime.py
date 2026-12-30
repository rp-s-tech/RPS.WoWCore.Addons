"""Exercise the production singleton catalog; no game/server/installation writes."""
from pathlib import Path
import json
import unittest
import lua_runtime as runtime

ROOT = Path(__file__).resolve().parents[2]


class CommandRegistryRuntime(unittest.TestCase):
    setUpClass = classmethod(runtime.LuaRuntimeCase.setUpClass.__func__)
    run_lua = runtime.LuaRuntimeCase.run_lua

    def scenario(self, mode):
        fixture = ROOT / "Addons/tests/fixtures/command_registry.lua"
        self.run_lua("ROOT=" + json.dumps(ROOT.as_posix()) + ";MODE=" + json.dumps(mode)
                     + ";assert(loadfile(" + json.dumps(fixture.as_posix()) + "))()")

    def test_empty_engine_and_cached_owner_facades(self):
        self.scenario("owners")

    def test_atomic_duplicate_and_alias_rejection(self):
        self.scenario("collisions")

    def test_idempotent_registration_and_defensive_copies(self):
        self.scenario("copies")

    def test_access_demotion_and_caps_are_both_required(self):
        self.scenario("access")

    def test_visible_roots_and_trailing_space_choices(self):
        self.scenario("completion")

    def test_home_move_permissions_and_guest_commands(self):
        self.scenario("home_moves")

    def test_gdecor_help_and_revision_checked_duplicate(self):
        self.scenario("gdecor")

    def test_gdecor_spawn_conversion_checks_access_and_keeps_spawn_guid(self):
        self.scenario("gdecor_spawn")

    def test_real_dm_and_gm_catalogs_extend_once(self):
        self.scenario("catalogs")


if __name__ == "__main__":
    unittest.main()
