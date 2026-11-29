"""Open access, extension auto-loading and default-hidden module visibility."""
import json
import unittest
import lua_runtime as runtime


class AddonAccessRuntime(unittest.TestCase):
    setUpClass = classmethod(runtime.LuaRuntimeCase.setUpClass.__func__)
    run_lua = runtime.LuaRuntimeCase.run_lua

    def check(self, scenario):
        fixture = runtime.ROOT / "Addons/tests/fixtures/addon_access.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nSCENARIO='" + scenario
                     + "'\nassert(loadfile([[" + fixture.as_posix() + "]]))()")

    def test_access_is_open_without_network_discovery(self):
        self.check("open")

    def test_extensions_load_immediately_and_keep_required_level_metadata(self):
        self.check("extensions")

    def test_failed_extension_load_is_retried_without_access_events(self):
        self.check("retry")

    def test_shell_visibility_filters_sidebar_toggle_and_settings_panel(self):
        self.check("shell")

    def test_shell_rejects_old_split_library_api(self):
        self.check("old_library")

    def test_every_active_bundle_lua_file_compiles(self):
        scripts = []
        for name in ("NobleNextLib", "NobleNext", "NobleNextDM", "NobleNextGM"):
            package = runtime.ROOT / "Addons" / name
            for entry in (package / (name + ".toc")).read_text(encoding="utf-8-sig").splitlines():
                entry = entry.strip()
                if entry and not entry.startswith("#") and entry.lower().endswith(".lua"):
                    scripts.append(package / entry.replace("\\", "/"))
        self.assertTrue(scripts)
        self.run_lua("\n".join("assert(loadfile(" + json.dumps(path.as_posix()) + "))" for path in scripts))

    def test_server_consumes_discovery_without_forwarding_or_privilege_grant(self):
        source = (runtime.ROOT / "RPS.WoWCore/src/server/game/Handlers/ChatHandler.cpp").read_text(encoding="utf-8")
        if "NobleNextAccess::Prefix" not in source:
            self.skipTest("Current core omits optional NN_ACCESS bridge; the client no longer requests it")
        start = source.index("if (prefix == NobleNextAccess::Prefix)\n")
        body = source[start:source.index("// Registered phase/housing", start)]
        self.assertIn("receiver == sender", body)
        self.assertIn("unsigned(GetSecurity())", body)
        self.assertIn("NobleNextAccess::ParseHello(text)", body)
        self.assertIn("break;", body)
        self.assertNotIn("SetSecurity", body)
        self.assertNotIn("HasPermission", body)
        self.assertIn("type != CHAT_MSG_WHISPER || isLogged", source)


if __name__ == "__main__":
    unittest.main()
