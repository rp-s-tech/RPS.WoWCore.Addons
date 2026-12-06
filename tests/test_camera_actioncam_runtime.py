"""Camera (`.rps camera`, `.rps group ...`), action camera and countdown contracts.

The static check guards the NobleNextLua bootstrap wiring; every behavioural case
runs the real modules in a Lua 5.2 sandbox through ``lua_runtime`` — the server
handlers against a mocked Eluna world and the AIO client bridges against mocked
WoW UI globals. No live client, server or database is involved.

The group camera (``.rps group targetcam`` / ``.rps group selfcam``) binds every
online group member on the anchor's map through their own ``BIND_SIGHT`` aura:
several players may watch the same target at once, so an individual
``.rps camera off`` removes only that caster's aura while ``.rps group ...
off`` releases the whole group and despawns the ``WORLD_TRIGGER`` selfcam
anchor.

The countdown module (``Modules/Countdown/NNCountdownInit.lua`` +
``NNCountdownClient.lua``) ships alongside the camera modules as another new AIO
channel for 12.1.5, so all three contracts share this regression suite: the
client hooks ``C_PartyInfo.DoCountdown``, the server broadcasts
``NNCountdown/Show`` to every group member, and each client drives the native
Blizzard timer through ``TimerTracker_OnEvent``.

``.rps group rotatecam`` turns the group towards a target WITHOUT touching the
camera (no ``AddAura``/``SetViewpoint``): each ActionCam member gets
``AIO "NNActionCam"/"RotateSmooth", 2.5`` (the client temporarily sets the
smooth-turn CVars 30/12/4 and restores them on its own timer) plus
``Unit:SetFacingToObject(target)``. All camera keys go through
``tostring(GetGUIDLow())`` because Eluna 12.1.5 returns a fresh ``uint64``
userdata on every call.
"""
import json
import unittest

import lua_runtime as runtime

ROOT = runtime.ROOT
FIXTURE = ROOT / "Addons/tests/fixtures/camera_actioncam.lua"
BOOTSTRAP = ROOT / "NobleNextLua/00_NobleNext.lua"

CAMERA_MODULES = (
    "Modules.Camera.NNActionCamClient",
    "Modules.Camera.NNActionCamInit",
    "Modules.Camera.NNCameraInit",
)

COUNTDOWN_MODULES = (
    "Modules.Countdown.NNCountdownClient",
    "Modules.Countdown.NNCountdownInit",
)


def _bootstrap_positions(test_case, modules):
    text = BOOTSTRAP.read_text(encoding="utf-8")
    positions = []
    for module in modules:
        entry = '"%s"' % module
        test_case.assertIn(entry, text, f"{module} is missing from the 00_NobleNext.lua MODULES list")
        positions.append(text.index(entry))
    return text, positions


class CameraBootstrapStatic(unittest.TestCase):
    def test_bootstrap_requires_the_camera_modules(self):
        text, positions = _bootstrap_positions(self, CAMERA_MODULES)
        # The three camera modules form the tail of the Modules block: the
        # client addon first (it registers the AIO handlers before the server
        # side starts sending Apply messages), then the two Init modules.
        self.assertEqual(positions, sorted(positions),
                         "camera modules must keep the documented load order")

    def test_bootstrap_requires_the_countdown_modules(self):
        text, positions = _bootstrap_positions(self, COUNTDOWN_MODULES)
        # Client first (it calls AIO.AddAddon() and registers the Show handler
        # before the server side can broadcast), then the Init module.
        self.assertEqual(positions, sorted(positions),
                         "countdown modules must keep the documented load order")
        camera_tail = text.index('"Modules.Camera.NNCameraInit"')
        self.assertGreater(positions[0], camera_tail,
                           "countdown modules must be appended after the camera block")


class CameraTestWiring(unittest.TestCase):
    """A fresh checkout must actually ship and run this suite."""

    def test_gitignore_whitelists_the_new_test_files(self):
        gitignore = (ROOT / "Addons/.gitignore").read_text(encoding="utf-8")
        for entry in ("!/tests/test_camera_actioncam_runtime.py",
                      "!/tests/fixtures/camera_actioncam.lua"):
            self.assertIn(entry, gitignore, f"{entry} must be whitelisted in Addons/.gitignore")

    def test_ui_text_workflow_runs_the_suite(self):
        workflow = (ROOT / "Addons/.github/workflows/ui-text.yml").read_text(encoding="utf-8")
        self.assertIn("test_camera_actioncam_runtime.py", workflow,
                      "the ui-text workflow must run the camera/actioncam suite")


class _FixtureRuntime(runtime.LuaRuntimeCase):
    def run_case(self, name):
        script = (
            "ROOT=" + json.dumps(ROOT.as_posix()) + "\n"
            "local cases=assert(loadfile(" + json.dumps(FIXTURE.as_posix()) + "))()\n"
            "local case=assert(cases[" + json.dumps(name) + "], 'missing case " + name + "')\n"
            "case()"
        )
        self.run_lua(script)


class CameraServerRuntime(_FixtureRuntime):
    def test_selected_target_gets_bind_sight_without_possess(self):
        self.run_case("camera_bind_selection")

    def test_add_aura_fallback_uses_the_next_bind_sight_spell(self):
        self.run_case("camera_spell_fallback")

    def test_total_add_aura_failure_is_rejected(self):
        self.run_case("camera_all_spells_fail")

    def test_switching_target_detaches_the_previous_camera_first(self):
        self.run_case("camera_switch_detaches_previous")

    def test_off_command_detaches_the_camera(self):
        self.run_case("camera_off_detaches")

    def test_missing_target_is_rejected(self):
        self.run_case("camera_no_target_is_rejected")

    def test_self_target_never_binds_and_detaches(self):
        self.run_case("camera_self_target_detaches")

    def test_named_player_on_the_same_map_is_found(self):
        self.run_case("camera_named_player_same_map")

    def test_named_player_on_another_map_is_rejected(self):
        self.run_case("camera_named_player_other_map_rejected")

    def test_logout_detaches_the_camera(self):
        self.run_case("camera_logout_detaches")

    def test_throttle_window_and_clear(self):
        self.run_case("camera_throttle")

    def test_unrelated_commands_fall_through(self):
        self.run_case("camera_foreign_commands")

    def test_player_key_uses_tostring_of_the_volatile_guid_low(self):
        # Eluna 12.1.5: GetGUIDLow() returns a NEW uint64 userdata on every call,
        # so activeCameras/lastCommandAt (and NNActionCamInit.playerMode) must key
        # on tostring(low); otherwise GetActive/IsEnabled lose the player.
        self.run_case("player_key_uses_tostring_low")


class GroupCameraServerRuntime(_FixtureRuntime):
    """`.rps group targetcam` / `.rps group selfcam` in NNCameraInit.lua.

    The group camera binds every online group member on the target's map through
    their own bind sight aura, so a target can be watched by several players at
    once and an individual `.rps camera off` must only drop that caster's aura.
    `selfcam` uses a spawned WORLD_TRIGGER (entry 12999) as the shared anchor.
    """

    def test_targetcam_on_npc_connects_every_member_on_the_map(self):
        self.run_case("group_targetcam_on_npc")

    def test_targetcam_on_player_never_binds_the_target_to_itself(self):
        self.run_case("group_targetcam_on_player_skips_self")

    def test_individual_camera_off_keeps_the_other_watchers(self):
        self.run_case("group_individual_camera_off_keeps_others")

    def test_targetcam_off_detaches_every_member(self):
        self.run_case("group_targetcam_off_detaches_everyone")

    def test_selfcam_spawns_world_trigger_anchor_at_the_caller(self):
        self.run_case("group_selfcam_spawns_anchor_and_binds_group")

    def test_selfcam_rebind_and_off_despawn_the_anchor(self):
        self.run_case("group_selfcam_off_and_rebind_despawn_anchor")

    def test_targetcam_after_selfcam_despawns_the_anchor(self):
        self.run_case("group_targetcam_after_selfcam_despawns_anchor")

    def test_access_needs_leader_assistant_or_gm(self):
        self.run_case("group_access_control")

    def test_foreign_group_commands_fall_through(self):
        self.run_case("group_foreign_commands")

    def test_group_help_and_status(self):
        self.run_case("group_help_and_status")

    # --- ActionCam filter (only members with ActionCam enabled) -------------
    def test_targetcam_skips_members_without_actioncam(self):
        self.run_case("group_targetcam_actioncam_filter")

    def test_selfcam_skips_members_without_actioncam(self):
        self.run_case("group_selfcam_actioncam_filter")

    def test_group_cameras_connect_nobody_when_actioncam_is_off_for_all(self):
        self.run_case("group_actioncam_all_disabled")

    # --- .rps group streamcam / .rps group streamcam --------------------------
    def test_streamcam_requires_an_active_personal_camera(self):
        self.run_case("group_streamcam_requires_active_camera")

    def test_streamcam_broadcasts_the_active_camera_to_actioncam_members(self):
        self.run_case("group_streamcam_broadcasts_active_camera")

    def test_streamcam_alias_applies_the_same_contract(self):
        self.run_case("group_streamcam_alias_and_filter")

    def test_streamcam_never_binds_the_watched_player_to_itself(self):
        self.run_case("group_streamcam_skips_target_player")

    # --- .rps group stopcam --------------------------------------------------
    def test_stopcam_detaches_everyone_and_despawns_the_anchor(self):
        self.run_case("group_stopcam_stops_everything")

    def test_stopcam_needs_leader_assistant_or_gm(self):
        self.run_case("group_stopcam_access_control")


class ActionCamServerRuntime(_FixtureRuntime):
    def test_bare_command_toggles_basic_and_off(self):
        self.run_case("actioncam_toggle")

    def test_modes_map_to_the_expected_aio_payloads(self):
        self.run_case("actioncam_modes")

    def test_shoulder_values_are_numbers_and_invalid_ones_are_rejected(self):
        self.run_case("actioncam_shoulder")

    def test_help_is_local_and_never_touches_aio(self):
        self.run_case("actioncam_help_has_no_aio")

    def test_throttle_and_foreign_commands(self):
        self.run_case("actioncam_throttle_and_foreign")

    def test_console_invocations_fall_through(self):
        self.run_case("actioncam_console_ignored")

    def test_is_enabled_tracks_modes_and_publishes_the_api(self):
        self.run_case("actioncam_is_enabled_state")


class ActionCamClientRuntime(_FixtureRuntime):
    def test_basic_preset_and_experimental_warning_is_hidden(self):
        self.run_case("client_basic_preset")

    def test_full_preset(self):
        self.run_case("client_full_preset")

    def test_on_alias_uses_the_basic_preset(self):
        self.run_case("client_on_alias_uses_basic")

    def test_shoulder_override_and_rejection(self):
        self.run_case("client_shoulder")

    def test_off_resets_every_camera_cvar(self):
        self.run_case("client_off_resets")

    def test_reset_alias_behaves_like_off(self):
        self.run_case("client_reset_alias_off")

    def test_status_prints_the_camera_cvars(self):
        self.run_case("client_status")

    def test_experimental_warning_event_is_restored(self):
        self.run_case("client_warning_event_is_restored")

    def test_unknown_mode_changes_nothing(self):
        self.run_case("client_invalid_mode")

    # --- Smooth turning (cameraYaw/PitchSmoothSpeed, cameraSmoothStyle) -----
    def test_smooth_cvars_follow_basic_full_and_off(self):
        self.run_case("client_smooth_presets")

    def test_smooth_focus_true_applies_and_false_restores(self):
        self.run_case("client_smooth_focus_toggle")

    def test_smooth_focus_rejects_invalid_values(self):
        self.run_case("client_smooth_focus_invalid")

    def test_console_exec_cannot_overwrite_the_preset_shoulder_value(self):
        self.run_case("client_console_exec_does_not_overwrite_preset")


class CountdownServerRuntime(_FixtureRuntime):
    def test_group_countdown_is_broadcast_to_every_member(self):
        self.run_case("countdown_group_broadcast")

    def test_raid_countdown_is_broadcast_to_every_member(self):
        self.run_case("countdown_raid_broadcast")

    def test_zero_cancels_immediately_and_clears_the_throttle(self):
        self.run_case("countdown_zero_cancels")

    def test_throttle_is_one_second_per_group(self):
        self.run_case("countdown_throttle_per_group")

    def test_clear_throttle_releases_group_or_everything(self):
        self.run_case("countdown_clear_throttle")

    def test_invalid_values_are_rejected_without_traffic(self):
        self.run_case("countdown_invalid_values")

    def test_solo_player_is_handled_by_the_client_only(self):
        self.run_case("countdown_solo_player_is_silent")

    def test_missing_aio_keeps_the_module_loaded(self):
        self.run_case("countdown_without_aio")

    def test_module_reload_does_not_reregister_the_handler(self):
        self.run_case("countdown_module_reload")


class CountdownClientRuntime(_FixtureRuntime):
    def test_do_countdown_hook_is_installed(self):
        self.run_case("countdown_client_hook_installed")

    def test_grouped_do_countdown_forwards_to_the_server(self):
        self.run_case("countdown_client_group_forwards")

    def test_solo_do_countdown_is_native_passthrough(self):
        self.run_case("countdown_client_solo_passthrough")

    def test_invalid_values_are_not_forwarded(self):
        self.run_case("countdown_client_invalid_is_not_forwarded")

    def test_show_starts_the_native_player_countdown(self):
        self.run_case("countdown_client_show_start")

    def test_show_zero_cancels_the_native_player_countdown(self):
        self.run_case("countdown_client_show_cancel")

    def test_show_rejects_invalid_values(self):
        self.run_case("countdown_client_show_invalid")

    def test_show_without_native_tracker_is_a_no_op(self):
        self.run_case("countdown_client_show_without_native_tracker")

    def test_show_falls_back_to_start_timer(self):
        self.run_case("countdown_client_show_fallback")

    def test_aio_failure_is_reported_in_chat(self):
        self.run_case("countdown_client_handle_error")

    def test_client_reload_is_idempotent(self):
        self.run_case("countdown_client_reload_is_idempotent")

    def test_missing_hook_is_tolerated(self):
        self.run_case("countdown_client_hook_failure_is_tolerated")


if __name__ == "__main__":
    unittest.main()
