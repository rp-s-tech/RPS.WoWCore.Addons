"""UnlimitedChatMessage integration and UTF-8 speech chunking.

Three cooperating layers are covered:

1. ``NobleNextLib/Core/Util.lua`` exposes
   ``ns.Util.ExtractSpeechPrefix`` / ``ns.Util.SplitPrefixedMessage``: speech
   command prefixes are recognised and long bodies are chunked UTF-8-safely
   with the prefix repeated in every chat-sized (<= 255 byte) piece.
2. ``NobleNext/NobleNext_Core.lua`` chunks long (or multi-line) ``.npc say`` /
   ``.nnsay`` / ``.pet say`` / ... GM whispers through ChatThrottleLib, with a
   ``SendChatMessage`` + ``C_Timer.After`` fallback.
3. ``NobleNextCompat/Patches/UnlimitedChatMessage.lua`` patches the pristine
   vendored UnlimitedChatMessage addon so in-chat speech commands are split
   with their prefix preserved, plain messages delegate to the original addon
   and ``/ucm`` keeps working on 12.1.5 without the removed
   ``InterfaceOptionsFrame_OpenToCategory`` global.

The runtime cases execute the real shipped Lua modules (NobleNextLib Util,
NobleNext_Core, the NobleNextCompat patch) in a sandboxed Lua 5.2 state. The
static checks are plain Python and stay runnable without liblua.
"""
from pathlib import Path
import json
import re
import unittest

import lua_runtime as runtime

ROOT = runtime.ROOT
ADDONS = ROOT / "Addons"
FIXTURE = ADDONS / "tests/fixtures/ucm_integration.lua"

UTIL = ADDONS / "NobleNextLib/Core/Util.lua"
CORE = ADDONS / "NobleNext/NobleNext_Core.lua"
PATCH = ADDONS / "NobleNextCompat/Patches/UnlimitedChatMessage.lua"
COMPAT_TOC = ADDONS / "NobleNextCompat/NobleNextCompat.toc"
VENDOR_CORE = ADDONS / "UnlimitedChatMessage/core.lua"
GITIGNORE = ADDONS / ".gitignore"
WORKFLOW = ADDONS / ".github/workflows/ui-text.yml"


# ---------------------------------------------------------------------------
# Static-source helpers (kept local so this module needs no Lua runtime).
# ---------------------------------------------------------------------------
def _blank(text):
    """Replace every character with a space but keep line structure intact."""
    return "".join("\n" if ch == "\n" else " " for ch in text)


def strip_lua(source, strip_strings=True):
    """Remove Lua comments (and optionally string literals) from ``source``.

    Newlines are preserved so reported line numbers stay meaningful. Long
    comments/strings (``--[[ ]]``, ``--[==[ ]==]``, ``[[ ]]``, ``[==[ ]==]``),
    short strings and escapes are handled.
    """
    out = []
    index = 0
    length = len(source)
    while index < length:
        char = source[index]
        if char == "-" and source.startswith("--", index):
            long_comment = re.match(r"--\[(=*)\[", source[index:])
            if long_comment:
                closer = "]" + long_comment.group(1) + "]"
                end = source.find(closer, index + long_comment.end())
                end = length if end < 0 else end + len(closer)
            else:
                end = source.find("\n", index)
                end = length if end < 0 else end
            out.append(_blank(source[index:end]))
            index = end
            continue
        if char == "[":
            long_string = re.match(r"\[(=*)\[", source[index:])
            if long_string:
                closer = "]" + long_string.group(1) + "]"
                end = source.find(closer, index + long_string.end())
                end = length if end < 0 else end + len(closer)
                chunk = source[index:end]
                out.append(_blank(chunk) if strip_strings else chunk)
                index = end
                continue
        if char in "\"'":
            quote = char
            end = index + 1
            while end < length:
                if source[end] == "\\":
                    end += 2
                    continue
                if source[end] == quote:
                    end += 1
                    break
                if source[end] == "\n":
                    break
                end += 1
            chunk = source[index:end]
            out.append(_blank(chunk) if strip_strings else chunk)
            index = end
            continue
        out.append(char)
        index += 1
    return "".join(out)


def read_lua(path):
    return path.read_text(encoding="utf-8-sig").replace("\r\n", "\n")


def read_text(path):
    return path.read_text(encoding="utf-8-sig").replace("\r\n", "\n")


# ---------------------------------------------------------------------------
# Runtime cases
# ---------------------------------------------------------------------------
class _UcmIntegrationRuntime(runtime.LuaRuntimeCase):
    def run_case(self, name):
        script = (
            "ROOT=" + json.dumps(ROOT.as_posix()) + "\n"
            "local cases=assert(loadfile(" + json.dumps(FIXTURE.as_posix()) + "))()\n"
            "local case=assert(cases[" + json.dumps(name) + "], 'missing case " + name + "')\n"
            "case()"
        )
        self.run_lua(script)


class SpeechChunkingRuntime(_UcmIntegrationRuntime):
    """NobleNextLib Util: prefix extraction and UTF-8 prefixed chunking."""

    def test_extract_speech_prefix_covers_every_command_form(self):
        # All 12 shipped speech commands (.nnsay, .nnsayemote, .nnemote, .nnyell,
        # .npc say/yell/textemote/whisper <target>, .pet say/emote,
        # .rps say/emote) are recognised; ordinary commands are not.
        self.run_case("util_extract_prefix")

    def test_split_respects_byte_budget_and_utf8(self):
        # Cyrillic, long words and four-byte codepoints: every chunk is a valid
        # UTF-8 string, carries the prefix and stays within 255 bytes.
        self.run_case("util_split_utf8")

    def test_split_never_breaks_hyperlinks(self):
        # A |Hitem:...|h[link]|h atom is never cut in half.
        self.run_case("util_split_hyperlink")

    def test_split_handles_newlines(self):
        # Newlines trigger a split, never travel inside a chat chunk and keep
        # the original line order.
        self.run_case("util_split_newlines")

    def test_split_supports_small_budgets_and_empty_bodies(self):
        # Explicit small maxBytes, empty bodies and the 255-byte default.
        self.run_case("util_split_edges")


class GmWhisperChunkingRuntime(_UcmIntegrationRuntime):
    """NobleNext_Core.SendGmWhisper: chunking and ChatThrottleLib fallback."""

    def test_long_speech_is_sent_through_chatthrottlelib(self):
        self.run_case("core_whisper_long_ctl")

    def test_every_speech_form_is_chunked_with_its_prefix(self):
        self.run_case("core_whisper_every_speech_form")

    def test_newlines_force_chunking_even_when_short(self):
        self.run_case("core_whisper_newline_ctl")

    def test_short_messages_stay_single_and_plain_commands_are_unchanged(self):
        self.run_case("core_whisper_short")

    def test_missing_chatthrottlelib_falls_back_to_sendchatmessage(self):
        self.run_case("core_whisper_fallback")

    def test_modern_whispers_without_globals_and_no_retry_on_restriction(self):
        self.run_case("core_modern_whisper")

    def test_secret_values_are_rejected_and_structured_queries_stay_on_addon_channel(self):
        self.run_case("core_whisper_secret_and_structured")


class UnlimitedChatMessageCompatRuntime(_UcmIntegrationRuntime):
    """NobleNextCompat patch around the vendored UnlimitedChatMessage addon."""

    def test_long_speech_chunks_keep_the_command_prefix(self):
        self.run_case("compat_long_speech_prefixed_chunks")

    def test_every_speech_form_is_split_with_its_prefix(self):
        self.run_case("compat_every_speech_form")

    def test_whisper_target_and_channel_are_forwarded(self):
        self.run_case("compat_whisper_keeps_target_and_channel")

    def test_newline_forces_chunking_below_255_bytes(self):
        self.run_case("compat_newline_is_chunked")

    def test_plain_and_short_messages_delegate_to_the_original_ucm(self):
        self.run_case("compat_plain_messages_delegate")

    def test_combat_lockdown_delegates_to_the_original_ucm(self):
        self.run_case("compat_combat_delegates")

    def test_missing_chatthrottlelib_uses_the_saved_raw_hook(self):
        self.run_case("compat_fallback_without_chatthrottlelib")

    def test_reuses_noblelib_util_when_available(self):
        self.run_case("compat_reuses_noblelib_util")

    def test_builtin_splitter_works_without_noblelib(self):
        self.run_case("compat_builtin_chunking_without_noblelib")

    def test_slash_ucm_does_not_crash_without_12_1_5_global(self):
        self.run_case("compat_slash_is_safe_in_12_1_5")

    def test_slash_ucm_falls_back_to_settings_api(self):
        self.run_case("compat_slash_uses_settings_fallback")

    def test_slash_ucm_delegates_when_the_legacy_global_exists(self):
        self.run_case("compat_slash_delegates_when_global_exists")

    def test_patch_is_silent_without_unlimitedchatmessage(self):
        self.run_case("compat_absent_ucm")

    def test_patch_is_idempotent(self):
        self.run_case("compat_idempotent")


# ---------------------------------------------------------------------------
# Static contracts
# ---------------------------------------------------------------------------
SPEECH_COMMAND_TOKENS = (
    "nnsay", "nnsayemote", "nnemote", "nnyell", "textemote", "whisper", "pet", "rps",
)


class SpeechChunkingStaticContracts(unittest.TestCase):
    """Cheap guards that do not need a Lua runtime."""

    def test_util_declares_the_speech_prefix_contract(self):
        self.assertTrue(UTIL.is_file(), UTIL)
        raw = read_lua(UTIL)
        code = strip_lua(raw)
        for name in ("ExtractSpeechPrefix", "SplitPrefixedMessage"):
            self.assertIn(name, code,
                          f"{UTIL.relative_to(ADDONS).as_posix()} must define {name}")
            self.assertRegex(
                code, r"(?:function\s+Util\." + re.escape(name)
                       + r"\b|Util\." + re.escape(name) + r"\s*=\s*function)",
                f"{name} must be a Util member function")
        lowered = raw.lower()
        for token in SPEECH_COMMAND_TOKENS:
            self.assertIn(token, lowered,
                          f"Util.lua must know the {token} speech command")
        self.assertIn("255", raw, "the chat byte budget belongs in Util")
        self.assertIn("|H", raw, "hyperlink atoms must be handled explicitly")

    def test_core_routes_long_speech_through_chatthrottlelib(self):
        self.assertTrue(CORE.is_file(), CORE)
        code = strip_lua(read_lua(CORE))
        self.assertIn("SendGmWhisper", code)
        for name in ("ChatThrottleLib", "SendChatMessage", "C_Timer",
                     "ExtractSpeechPrefix", "SplitPrefixedMessage"):
            self.assertIn(name, code,
                          f"NobleNext_Core.lua must reference {name} for chunked whispers")


class CompatPatchStaticContracts(unittest.TestCase):
    """The 12.1.5 patch must stay non-invasive and self-guarding."""

    def test_patch_file_exists_and_targets_ucm(self):
        self.assertTrue(PATCH.is_file(), PATCH)
        raw = read_lua(PATCH)
        code = strip_lua(raw)
        # AceAddon major names live in string literals, so look at the raw text;
        # behavioural identifiers are checked in the stripped code.
        for name in ("AceAddon-3.0", "GetAddon", "NobleNextCompat"):
            self.assertIn(name, raw, f"the patch must locate UCM via {name}")
        for name in ("ChatThrottleLib", "ExtractSpeechPrefix", "SplitPrefixedMessage"):
            self.assertIn(name, code,
                          f"the patch must use {name} for prefixed chunking")
        for key in ("UCM_CommandPrefixSplit", "UCM_Settings12_1_5"):
            self.assertIn(key, raw, f"the applied-patch key {key} must be stable")
        self.assertIn("InCombatLockdown", code,
                      "chunking must be disabled during combat lockdown")
        for name in ("Settings", "OpenToCategory"):
            self.assertIn(name, code,
                          f"/ucm must fall back to {name} on 12.1.5")
        self.assertIn("pcall", code, "client API fallbacks must be pcalled")

    def test_vendored_unlimitedchatmessage_stays_pristine(self):
        # The upstream addon is shipped untouched; every fix lives in
        # NobleNextCompat/Patches instead of an in-place edit.
        raw = read_lua(VENDOR_CORE)
        self.assertIn("function core:SendChatMessage", raw)
        self.assertIn("InterfaceOptionsFrame_OpenToCategory(coreOpts)", raw)

    def test_compat_toc_loads_the_patch_after_ucm(self):
        toc = read_text(COMPAT_TOC)
        self.assertIn("Patches/UnlimitedChatMessage.lua", toc)
        optional_deps = [line for line in toc.splitlines() if "OptionalDeps" in line]
        self.assertTrue(optional_deps, "NobleNextCompat.toc declares OptionalDeps")
        self.assertIn("UnlimitedChatMessage", optional_deps[0],
                      "UCM must load before the NobleNextCompat patch")


class UcmTestWiring(unittest.TestCase):
    """A fresh checkout must actually ship and run this suite."""

    def test_gitignore_whitelists_the_new_test_files(self):
        gitignore = read_text(GITIGNORE)
        for entry in ("!/tests/test_ucm_integration_runtime.py",
                      "!/tests/fixtures/ucm_integration.lua"):
            self.assertIn(entry, gitignore,
                          f"{entry} must be whitelisted in Addons/.gitignore")

    def test_ui_text_workflow_runs_the_suite(self):
        workflow = read_text(WORKFLOW)
        self.assertIn("test_ucm_integration_runtime.py", workflow,
                      "the ui-text workflow must run the UCM integration suite")


if __name__ == "__main__":
    unittest.main()
