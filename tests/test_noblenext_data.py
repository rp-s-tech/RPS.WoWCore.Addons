"""Lazy catalog loading, sharing, cancellation and decoded-memory lifecycle."""
import unittest
import lua_runtime as runtime


class NobleNextDataRuntime(runtime.LuaRuntimeCase):
    def check_case(self, name):
        fixture = runtime.ROOT / "Addons/tests/fixtures/noblenext_data.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\n"
                     "local cases=assert(loadfile([[" + fixture.as_posix() + "]]))()\n"
                     "cases." + name + "()")

    def test_lod_and_yielding_decode_preserve_ids_and_saved_variables(self):
        self.check_case("lazy")

    def test_leases_share_decode_and_release_expanded_data(self):
        self.check_case("shared")

    def test_release_removes_all_expanded_table_references(self):
        self.check_case("collection")

    def test_only_requested_sex_is_expanded_and_released_independently(self):
        self.check_case("sex_isolation")

    def test_release_cancels_unstarted_and_in_progress_requests(self):
        self.check_case("cancel")

    def test_combat_defers_model_expansion_until_regen(self):
        self.check_case("combat")

    def test_unknown_models_races_and_invalid_data_report_errors(self):
        self.check_case("errors")

    def test_native_requirement_projection_and_unknown_dependencies(self):
        self.check_case("requirements")

    def test_signed_masks_flags_and_unsupported_context(self):
        self.check_case("masks_and_flags")


if __name__ == "__main__":
    unittest.main()
