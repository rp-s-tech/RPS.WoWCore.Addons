"""Auras and emotes: server command handler, client catalogs, sorting, tags, details,
favorites and macros.

Static checks cover the generated catalogs and the shipped sources without a Lua
runtime; the remaining cases execute the real Lua modules in a Lua 5.2 sandbox.
"""
from pathlib import Path
import json
import unittest

import lua_runtime as runtime

ROOT = runtime.ROOT
FIXTURE = ROOT / "Addons/tests/fixtures/aura_emote_runtime.lua"

# The third-party export brand must never leak into owned sources. The token is
# assembled from fragments so this assertion does not add a verbatim mention.
BRAND_TOKEN = "avi" "ana"

BRAND_FREE_SOURCES = (
    "Addons/NobleNextDB/auras_emotes/Auras.lua",
    "Addons/NobleNextDB/auras_emotes/Emotes.lua",
    "NobleNextLua/Modules/AurasEmotes/NNAuraEmoteData.lua",
    "NobleNextLua/Modules/AurasEmotes/NNAuraEmoteInit.lua",
    "Addons/NobleNext/Modules/AurasEmotes/Init.lua",
    "Addons/tools/build_aura_emote_catalog.py",
)


class AuraEmoteStaticData(unittest.TestCase):
    def test_camouflage_is_cosmetic_and_uses_catalog_id(self):
        client = (ROOT / "Addons/NobleNextDB/auras_emotes/Auras.lua").read_text(encoding="utf-8")
        server = (ROOT / "NobleNextLua/Modules/AurasEmotes/NNAuraEmoteData.lua").read_text(encoding="utf-8")
        self.assertIn('[1] = { spellId = 95047, name = "Камуфляж" }', server)
        row = next(line for line in client.splitlines() if '{ id = 1,' in line)
        self.assertIn('name = "Камуфляж"', row)
        self.assertIn("не даёт невидимости", row.lower())
        self.assertNotIn("95047", row)

    def test_brand_token_is_absent_from_owned_sources(self):
        for relative in BRAND_FREE_SOURCES:
            with self.subTest(source=relative):
                path = ROOT / relative
                self.assertTrue(path.is_file(), relative)
                text = path.read_text(encoding="utf-8")
                self.assertEqual(
                    text.lower().count(BRAND_TOKEN), 0,
                    f"{relative} must not mention the export brand")

    def test_client_aura_catalog_never_carries_server_spell_ids(self):
        text = (ROOT / "Addons/NobleNextDB/auras_emotes/Auras.lua").read_text(encoding="utf-8")
        lowered = text.lower()
        self.assertNotIn("spellid", lowered,
                         "the client aura catalog must not expose spellId")
        self.assertNotIn("blizzid", lowered,
                         "the client aura catalog must not expose BlizzID")


class _AuraEmoteRuntime(runtime.LuaRuntimeCase):
    def run_case(self, name):
        script = (
            "ROOT=" + json.dumps(ROOT.as_posix()) + "\n"
            "local cases=assert(loadfile(" + json.dumps(FIXTURE.as_posix()) + "))()\n"
            "local case=assert(cases[" + json.dumps(name) + "], 'missing case " + name + "')\n"
            "case()"
        )
        self.run_lua(script)


class AuraEmoteServerRuntime(_AuraEmoteRuntime):
    def test_aura_toggles_only_on_the_player(self):
        self.run_case("server_toggle_aura")

    def test_off_and_clear_remove_player_auras(self):
        self.run_case("server_off_and_clear")

    def test_bad_aura_ids_are_rejected(self):
        self.run_case("server_rejects_bad_aura_ids")

    def test_emote_states_apply_to_the_player(self):
        self.run_case("server_emotes")

    def test_unrelated_commands_fall_through(self):
        self.run_case("server_unrelated_commands")

    def test_throttle_is_per_player_and_cleared_by_logout(self):
        self.run_case("server_throttle")


class AuraEmoteClientRuntime(_AuraEmoteRuntime):
    def test_catalog_loads_without_server_ids(self):
        self.run_case("client_catalog")

    def test_rows_are_sorted_by_numeric_id(self):
        self.run_case("client_sort_by_id")

    def test_search_filters_by_id_name_and_about(self):
        self.run_case("client_search")

    def test_tag_filter_uses_counters_and_quick_chips(self):
        self.run_case("client_tag_filter")

    def test_search_and_filters_understand_tags(self):
        self.run_case("client_tag_search")

    def test_cyrillic_truncation_is_utf8_safe(self):
        self.run_case("client_truncate_utf8")

    def test_detail_panel_follows_hover_and_click(self):
        self.run_case("client_detail_box")

    def test_favorites_persist_and_filter(self):
        self.run_case("client_favorites")

    def test_apply_sends_a_self_whisper(self):
        self.run_case("client_apply")

    def test_macro_button_creates_updates_and_respects_combat(self):
        self.run_case("client_macro")


if __name__ == "__main__":
    unittest.main()
