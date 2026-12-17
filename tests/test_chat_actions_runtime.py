"""Run actual GM chat filter/dispatcher against GO target output shapes."""
import unittest
import lua_runtime as runtime


class ChatActionsRuntime(unittest.TestCase):
    setUpClass = classmethod(runtime.LuaRuntimeCase.setUpClass.__func__)
    run_lua = runtime.LuaRuntimeCase.run_lua

    def check(self, scenario):
        fixture = runtime.ROOT / "Addons/tests/fixtures/chat_actions.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nSCENARIO='" + scenario
                     + "'\nassert(loadfile([[" + fixture.as_posix() + "]]))()")

    def test_multiline_target_output_one_selection_per_system_event(self): self.check("multiline")
    def test_native_colored_target_updates_gui_without_matching_near_or_npc(self): self.check("native_color_target")
    def test_split_header_plain_and_hyperlink_selected_record(self): self.check("split")
    def test_split_context_is_bounded_and_does_not_match_npcs(self): self.check("context_bounds")
    def test_npc_info_buttons_use_ids_from_the_clicked_row(self): self.check("npc_info")
    def test_unrelated_near_list_and_add_rows_cannot_consume_target_header(self): self.check("unrelated_go_rows")
    def test_access_rechecked_on_filter_click_tooltip_and_delayed_delete(self): self.check("access_and_clicks")
    def test_repeat_load_has_one_filter_dispatcher_and_tooltip_hook(self): self.check("registration")
    def test_missing_chat_apis_do_not_latch_registration_as_successful(self): self.check("late_registration")


if __name__ == "__main__": unittest.main()
