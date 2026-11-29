"""Custom NPC selection, appearance creation and stale-response boundaries."""
import unittest
import lua_runtime as runtime


class CustomNpcRuntime(runtime.LuaRuntimeCase):
    def check_case(self, name):
        fixture = runtime.ROOT / "Addons/tests/fixtures/custom_npc_ui.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\n"
                     "local cases=assert(loadfile([[" + fixture.as_posix() + "]]))()\n"
                     "cases." + name + "()")

    def test_single_model_visible_and_copy_uses_selected_server_index(self):
        self.check_case("copy")

    def test_late_details_and_face_options_do_not_replace_selected_model(self):
        self.check_case("stale")

    def test_catalog_pages_and_local_search_preserve_selection(self):
        self.check_case("catalog")

    def test_creation_uses_server_key_even_for_duplicate_names(self):
        self.check_case("creation")

    def test_denied_and_failed_model_creation_does_not_claim_success(self):
        self.check_case("failure")

    def test_lost_response_refreshes_lists_without_retrying_mutation(self):
        self.check_case("timeout")

    def test_deletion_blocks_edits_until_remaining_model_is_confirmed(self):
        self.check_case("remove")

    def test_external_model_removal_clamps_selection_before_editing(self):
        self.check_case("external_remove")

    def test_face_ids_locks_and_canonical_mutation_response(self):
        self.check_case("face_ids")

    def test_face_pages_reject_old_same_option_responses(self):
        self.check_case("face_stale")

    def test_legacy_face_indices_are_explicit_and_not_sent_as_db2_ids(self):
        self.check_case("face_legacy")

    def test_local_catalog_preview_and_close_release_lease(self):
        self.check_case("face_catalog")

    def test_draft_projection_uses_npc_context_and_keeps_server_authoritative(self):
        self.check_case("face_projection")

    def test_missing_optional_catalog_preserves_server_ui_and_stops_loading(self):
        self.check_case("face_catalog_failure")

    def test_skin_first_available_only_readable_rows_and_actual_color_swatches(self):
        self.check_case("face_swatches")

    def test_real_tab_widgets_switch_hosts_and_equipment_source_is_explicit(self):
        self.check_case("equipment_tabs")

    def test_world_refresh_scope_replies_timeout_and_reload_reconcile_selection(self):
        self.check_case("world_actions")

    def test_face_failures_and_timeout_never_retry_or_unlock_stale_requests(self):
        self.check_case("face_failure")

    def test_compact_native_selectors_filter_races_without_hiding_existing_models(self):
        self.check_case("compact_selectors")

    def test_appearance_and_apply_require_canonical_response_and_editable_model(self):
        self.check_case("appearance_actions")

    def test_detail_read_generation_does_not_overwrite_newer_changes(self):
        self.check_case("detail_requests")

    def test_model_reply_from_timed_out_request_never_unlocks_or_selects_newer_request(self):
        self.check_case("model_late")


if __name__ == "__main__":
    unittest.main()
