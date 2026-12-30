"""Object search UI using actual native lookup results and addon command framing."""
from pathlib import Path
import json
import os
import shutil
import subprocess
import tempfile

import lua_runtime as runtime


def function_source(source, signature):
    start = source.index(signature)
    opening = source.index("{", start)
    depth = 0
    for end in range(opening, len(source)):
        depth += (source[end] == "{") - (source[end] == "}")
        if not depth:
            return source[start:end+1]
    raise AssertionError("Unclosed native function: " + signature)


class ObjectSearch(runtime.LuaRuntimeCase):
    def run_case(self, name, packets=()):
        fixture = runtime.ROOT / "Addons/tests/fixtures/object_search.lua"
        wire = ",".join(json.dumps(value, ensure_ascii=False) for value in packets)
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nNATIVE_PACKETS={" + wire + "}\n"
                     "local cases=assert(loadfile([[" + fixture.as_posix() + "]]))()\ncases." + name + "()")

    def test_actual_native_lookup_and_addon_wire(self):
        compiler = shutil.which("c++")
        if os.name != "posix" or not compiler:
            self.skipTest("Run in WSL with a C++ compiler")
        core = runtime.ROOT / "RPS.WoWCore/src/server"
        lookup = (core / "scripts/Commands/cs_lookup.cpp").read_text()
        chat = (core / "game/Chat/Chat.cpp").read_text()
        with tempfile.TemporaryDirectory(prefix="nn-object-search-") as directory:
            temp = Path(directory)
            (temp / "native_lookup.inc").write_text(function_source(lookup, "static bool HandleLookupObjectLikeCommand("), encoding="utf-8")
            signatures = ("bool AddonChannelCommandHandler::ParseCommands(", "void AddonChannelCommandHandler::SendAck(",
                          "void AddonChannelCommandHandler::SendOK(", "void AddonChannelCommandHandler::SendFailed(",
                          "void AddonChannelCommandHandler::SendSysMessage(")
            (temp / "native_addon.inc").write_text("\n".join(function_source(chat, signature) for signature in signatures), encoding="utf-8")
            fixture = runtime.ROOT / "Addons/tests/fixtures/object_lookup.cpp"
            binary = temp / "lookup"
            result = subprocess.run([compiler, "-std=c++20", "-O1", "-I", str(temp), str(fixture), "-o", str(binary)],
                                    capture_output=True, text=True, timeout=45)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.run_case("native_wire", result.stdout.splitlines())

    def test_selection_never_spawns_and_spawn_uses_selected_entry(self): self.run_case("select_and_spawn")
    def test_selected_entry_grants_to_target_collection(self): self.run_case("collection_grant")
    def test_fifty_results_per_page_and_stable_selection_scroll(self): self.run_case("pages_scroll")
    def test_spoofed_late_responses_and_character_change(self): self.run_case("identity_and_late")
    def test_close_timeout_no_automatic_retry(self): self.run_case("close_and_timeout")
    def test_permission_error_empty_and_server_limit_messages(self): self.run_case("errors_and_notices")
    def test_utf8_query_validation_and_send_failure(self): self.run_case("validation_and_send_failure")
    def test_access_revocation_and_reopening(self): self.run_case("access_revocation")
    def test_window_bounds_and_virtual_rows(self): self.run_case("bounds")
    def test_bounded_results_without_losing_last_page(self): self.run_case("bounded_results")
    def test_query_edit_disables_installation_of_previous_selection(self): self.run_case("query_edit_invalidates_selection")

    def test_nearby_spawns_select_guid_and_entry(self): self.run_case("nearby_selection")
    def test_radar_ignores_previous_lookup_reply(self): self.run_case("radar_cancels_old_lookup")
    def test_radar_replaces_only_the_confirmed_service_spawn(self): self.run_case("radar_wmo_conversion")
    def test_confirmed_conversion_retires_only_the_original_spawn(self): self.run_case("radar_conversion_receipts")
