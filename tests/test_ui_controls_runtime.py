"""Interaction contracts for themed NobleNextLib controls."""
from pathlib import Path

from lua_runtime import LuaRuntimeCase


class UIControls(LuaRuntimeCase):
    def run_case(self, case):
        addons = Path(__file__).resolve().parents[1]
        fixture = (addons / "tests/fixtures/ui_controls.lua").as_posix()
        self.run_lua(f"assert(loadfile([[{fixture}]]))([[{addons.as_posix()}]], '{case}')")

    def test_cyrillic_button_labels_and_explicit_variant(self):
        self.run_case("buttons")

    def test_hover_tooltips_and_reenable_under_pointer(self):
        self.run_case("hover")

    def test_signed_steps_bounds_callbacks_and_disabled_controls(self):
        self.run_case("steps")

    def test_detail_and_compact_state_views(self):
        self.run_case("state")
