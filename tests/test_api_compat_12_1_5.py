"""Static regression guards for client APIs removed or changed in WoW 12.1.5.

Every check in this module is plain Python: no Lua runtime and no game client are
required, so CI (and any developer without ``liblua``) still enforces the API
contract. Lua-source checks operate on comment/string-stripped source so prose
comments that document the removal (e.g. "12.1.5 removed ...") are allowed while
real code references are rejected.
"""
from pathlib import Path
import re
import unittest

# ``tests/`` lives directly under the addon source root (the Addons repository in
# CI, the workspace ``Addons`` directory locally).
ADDONS = Path(__file__).resolve().parents[1]
WORKSPACE = ADDONS.parent
WOW_UI_SOURCE = WORKSPACE / "wow-ui-source"

NOBLE_PACKAGES = ("NobleNextLib", "NobleNext", "NobleNextDB", "NobleNextDM", "NobleNextGM")
# Packages whose TOC must declare the 12.1.5 interface id themselves.
# ``MogIt`` is intentionally absent: it is a byte-identical upstream v4.1.7 copy
# (`## Interface: 120000`) and must never be edited. ``NobleNextCompat``
# declares 120105 and owns the 12.1.5 runtime patches for the pristine vendor.
SHIPPED_PACKAGES = NOBLE_PACKAGES + ("AIO_Client", "HereBeDragons", "NobleNextCompat")


# Number of preceding lines searched for an existence guard before a call.
GUARD_WINDOW = 5
_BLOCK_BOUNDARY = re.compile(r"^(?:end|else|elseif)\b")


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


def _lua_files(*relative_dirs):
    for relative in relative_dirs:
        base = ADDONS / relative
        for path in sorted(base.rglob("*.lua")):
            yield path


def _line_number(text, offset):
    return text.count("\n", 0, offset) + 1


def _calls(source, name):
    """Direct (non-namespaced) calls of the global ``name`` in stripped source."""
    pattern = r"(?<![\w.:])" + re.escape(name) + r"\s*\("
    return [match.start() for match in re.finditer(pattern, source)]


def _is_guarded(lines, call_line, name):
    """True when the call sits under a nearby ``if <name>`` / ``type(<name>)`` guard."""
    start = call_line
    low = max(0, call_line - GUARD_WINDOW)
    for candidate in range(call_line - 1, low - 1, -1):
        if _BLOCK_BOUNDARY.match(lines[candidate].strip()):
            break
        start = candidate
    context = "\n".join(lines[start:call_line + 1])
    condition = r"\b(?:else)?if\b[^\n]*\b" + re.escape(name) + r"\b"
    typed = r"\btype\s*\(\s*" + re.escape(name) + r"\s*\)"
    return bool(re.search(condition, context) or re.search(typed, context))


def _unguarded_calls(source, name):
    """``(line_number, source_line)`` for each call of ``name`` with no guard."""
    lines = source.splitlines()
    problems = []
    for offset in _calls(source, name):
        line_index = _line_number(source, offset) - 1
        if _is_guarded(lines, line_index, name):
            continue
        problems.append((line_index + 1, lines[line_index].strip()))
    return problems


def _format_problems(problems, label):
    if not problems:
        return ""
    rendered = ", ".join(f"line {line}: {text}" for line, text in problems)
    return f"{label}: {rendered}"


class ApiCompatibility12_1_5(unittest.TestCase):
    """Static guards; intentionally usable without any Lua runtime."""

    def test_talking_head_play_current_global_is_never_referenced(self):
        # 12.1.5 removed the global (only TalkingHeadFrame:PlayCurrent() remains),
        # so NobleNext packages must render their own banner instead. Comments are
        # allowed; code and strings are not.
        offenders = []
        for path in _lua_files(*NOBLE_PACKAGES):
            source = path.read_text(encoding="utf-8-sig")
            if "TalkingHeadFrame_PlayCurrent" not in source:
                continue
            code = strip_lua(source, strip_strings=False)
            if "TalkingHeadFrame_PlayCurrent" in code:
                line = _line_number(code, code.index("TalkingHeadFrame_PlayCurrent"))
                offenders.append(f"{path.relative_to(ADDONS).as_posix()}:{line}")
        self.assertEqual(
            offenders, [],
            "TalkingHeadFrame_PlayCurrent was removed in 12.1.5; references found: "
            + ", ".join(offenders))

    def test_compat_addon_owns_dropdown_counting_shim(self):
        # 12.1.5 removed UIDropDownMenu_StartCounting/StopCounting. The pristine
        # upstream MogIt/Libs/Libra/Dropdown.lua still calls them unguarded, so
        # the no-op shims must live in NobleNextCompat instead of editing the
        # vendor file.
        patch = ADDONS / "NobleNextCompat/Patches/MogIt.lua"
        self.assertTrue(patch.is_file(), patch)
        code = strip_lua(patch.read_text(encoding="utf-8-sig"))
        for name in ("UIDropDownMenu_StartCounting", "UIDropDownMenu_StopCounting"):
            self.assertIn(
                name, code,
                f"{patch.relative_to(ADDONS).as_posix()} must shim {name}")
            self.assertRegex(
                code,
                r"if\s+_G\." + re.escape(name) + r"\s*==\s*nil\s+then",
                f"{name} must be shimmed only when the client lacks it")

        toc = (ADDONS / "NobleNextCompat/NobleNextCompat.toc").read_text(
            encoding="utf-8-sig")
        self.assertIn("Patches/MogIt.lua", toc)
        init = ADDONS / "NobleNextCompat/Init.lua"
        self.assertTrue(init.is_file(), init)
        self.assertIn("NobleNextCompat", init.read_text(encoding="utf-8-sig"))

    def test_modified_mogit_and_pristine_herebedragons_contracts(self):
        # MogIt upstream is archived/unmaintained, so we ship an explicitly
        # versioned 12.1.5 fork under NobleNextMogIt (v4.1.7-mod.0.1.0);
        # HereBeDragons stays pure upstream.
        mogit_toc = (ADDONS / "NobleNextMogIt/NobleNextMogIt.toc").read_text(encoding="utf-8-sig")
        self.assertIn("120105", mogit_toc)
        self.assertIn("## Version: v4.1.7-mod.0.1.0", mogit_toc)

        core = (ADDONS / "NobleNextMogIt/Core/Core.lua").read_text(encoding="utf-8-sig")
        self.assertIn("sourceInfo and sourceInfo.itemLink", core)
        options = (ADDONS / "NobleNextMogIt/Core/Options.lua").read_text(encoding="utf-8-sig")
        self.assertNotIn("Settings.RegisterCanvasLayoutCategory(frame, MogIt)", options)
        preview = (ADDONS / "NobleNextMogIt/Core/Preview.lua").read_text(encoding="utf-8-sig")
        self.assertIn('f:SetFrameStrata("HIGH")', preview)
        dropdown = (ADDONS / "NobleNextMogIt/Libs/Libra/Dropdown.lua").read_text(
            encoding="utf-8-sig")
        self.assertIn("if UIDropDownMenu_StopCounting then", dropdown)

        hbd_toc = (ADDONS / "HereBeDragons/HereBeDragons.toc").read_text(
            encoding="utf-8-sig")
        self.assertIn("## Version: 2.18-release", hbd_toc)
        self.assertIn("120105", hbd_toc)

    def test_compat_addon_toc_declares_contract(self):
        toc = (ADDONS / "NobleNextCompat/NobleNextCompat.toc").read_text(
            encoding="utf-8-sig")
        self.assertIn("## Version: 0.3.182", toc)
        self.assertIn(
            "## OptionalDeps: MogIt, NobleNextMogIt, HereBeDragons, NobleNext", toc)
        for path in ("Init.lua", "Patches/MogIt.lua"):
            self.assertIn(path, [line.strip() for line in toc.splitlines()])
        readme = (ADDONS / "NobleNextCompat/README.md").read_text(
            encoding="utf-8-sig")
        self.assertIn("never edit vendored", readme.lower())


    def test_gob_tooltip_uses_chatframe_event_registry(self):
        path = ADDONS / "NobleNextGM/GM/ChatActions/Kinds/Gob.lua"
        self.assertTrue(path.is_file(), path)
        raw = path.read_text(encoding="utf-8-sig")
        self.assertIn(
            "EventRegistry", strip_lua(raw),
            "Gob.lua tooltips must subscribe through EventRegistry, not the removed "
            "ChatFrame_OnHyperlinkEnter/Leave globals")
        for event in ("ChatFrame.OnHyperlinkEnter", "ChatFrame.OnHyperlinkLeave"):
            self.assertRegex(
                raw, r"RegisterCallback\s*\(\s*[\"']" + re.escape(event) + r"[\"']",
                f"Gob.lua must register the {event} EventRegistry callback")
        code = strip_lua(raw)
        for name in ("ChatFrame_OnHyperlinkEnter", "ChatFrame_OnHyperlinkLeave"):
            problems = _unguarded_calls(code, name)
            self.assertEqual(
                problems, [],
                f"{name} was removed in 12.1.5; legacy hook fallbacks must be guarded. "
                f"{_format_problems(problems, name)}")

    def test_transmog_inventory_slots_use_paperdoll_namespace(self):
        base = ADDONS / "NobleNext/Modules/Transmog"
        self.assertTrue(base.is_dir(), base)
        problems = []
        for path in sorted(base.rglob("*.lua")):
            source = path.read_text(encoding="utf-8-sig")
            if "GetInventorySlotInfo" not in source:
                continue
            code = strip_lua(source)
            for offset in _calls(code, "GetInventorySlotInfo"):
                line_index = _line_number(code, offset) - 1
                if _is_guarded(code.splitlines(), line_index, "GetInventorySlotInfo"):
                    continue
                problems.append(
                    f"{path.relative_to(ADDONS).as_posix()}:{line_index + 1}")
        self.assertEqual(
            problems, [],
            "GetInventorySlotInfo is deprecated in 12.1.5 (global only survives via "
            "Deprecated_PaperDoll); call C_PaperDollInfo.GetInventorySlotInfo(...) or a "
            "guarded fallback instead. Offending call sites: " + ", ".join(problems))

    def test_aio_errormessage_is_guarded(self):
        path = ADDONS / "AIO_Client/AIO.lua"
        self.assertTrue(path.is_file(), path)
        code = strip_lua(path.read_text(encoding="utf-8-sig"))
        problems = _unguarded_calls(code, "_ERRORMESSAGE")
        self.assertEqual(
            problems, [],
            "_ERRORMESSAGE was removed in 12.1.5 and must be guarded by a "
            "type()/existence check before being called. "
            + _format_problems(problems, "_ERRORMESSAGE"))

    def test_every_shipped_toc_declares_interface_120105(self):
        for name in SHIPPED_PACKAGES + ("UnlimitedChatMessage", "NobleNextMogIt"):
            path = ADDONS / name / (name + ".toc")
            self.assertTrue(path.is_file(), path)
            interface = ""
            for line in path.read_text(encoding="utf-8-sig").splitlines():
                if line.startswith("## Interface:"):
                    interface = line.split(":", 1)[1]
                    break
            declared = {value.strip() for value in interface.split(",") if value.strip()}
            self.assertNotIn("120107", declared, path)
            self.assertIn(
                "120105", declared,
                f"{path.relative_to(ADDONS).as_posix()}: ## Interface must declare "
                f"120105 (WoW 12.1.5); got {sorted(declared)}")

    def test_wow_ui_source_confirms_removed_globals(self):
        # Optional cross-check: only meaningful when the 12.1.5 UI source dump is
        # checked out next to the addons (developer machine, not the addons CI).
        version_file = WOW_UI_SOURCE / "version.txt"
        if not version_file.is_file():
            self.skipTest("wow-ui-source checkout is not available")
        version = version_file.read_text(encoding="utf-8-sig").strip()
        if not version.startswith("12.1.5"):
            self.skipTest(f"wow-ui-source is {version}, not 12.1.5")
        tokens = (
            b"TalkingHeadFrame_PlayCurrent",
            b"UIDropDownMenu_StartCounting",
            b"ChatFrame_OnHyperlinkEnter",
            b"_ERRORMESSAGE",
        )
        controls = {
            b"TalkingHeadFrameMixin:PlayCurrent",
            b'EventRegistry:TriggerEvent("ChatFrame.OnHyperlinkEnter"',
            b"GetInventorySlotInfo = C_PaperDollInfo.GetInventorySlotInfo",
        }
        seen_controls = set()
        offenders = []
        lua_files = sorted(WOW_UI_SOURCE.rglob("*.lua"))
        self.assertTrue(lua_files, "wow-ui-source contains no Lua files")
        for path in lua_files:
            data = path.read_bytes()
            for token in tokens:
                if token in data:
                    offenders.append(f"{path.name}: {token.decode()}")
            for control in controls:
                if control in data:
                    seen_controls.add(control)
        self.assertEqual(
            offenders, [],
            "wow-ui-source " + version + " unexpectedly still exposes removed globals: "
            + "; ".join(offenders))
        missing = controls - seen_controls
        self.assertEqual(
            missing, set(),
            "wow-ui-source check did not find its positive controls "
            f"({', '.join(sorted(item.decode() for item in missing))}); the source "
            "dump may be incomplete, so the removal assertion is not trustworthy")


if __name__ == "__main__":
    unittest.main()
