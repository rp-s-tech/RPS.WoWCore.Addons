"""Changed API boundaries for the 12.1.5 client, without a running WoW session."""
import unittest
import lua_runtime as runtime


class RetailCompatRuntime(runtime.LuaRuntimeCase):
    def test_chomp_local_profile_whispers(self):
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\n" + """
            local path = ROOT .. "/Addons/NobleNextCompat/"
            local frame = {
                RegisterEvent = function() end, UnregisterEvent = function() end,
                SetScript = function(self, _, f) self.login = f end,
            }
            CreateFrame = function() return frame end
            GetRealmName = function() return "NG-Dev" end
            local function send(_, _, _, target, ...) return target, ... end
            local chomp = { SendAddonMessage = send, SendAddonMessageLogged = send }
            LibStub = { GetLibrary = function() return chomp end }
            dofile(path .. "Init.lua")
            dofile(path .. "Patches/Chomp.lua")
            frame:login()
            local target, queue = chomp.SendAddonMessage("TRP3.3", "", "WHISPER", "Allen-NGDev", "queue")
            assert(target == "Allen" and queue == "queue")
            assert(chomp.SendAddonMessageLogged("MSP2", "", "WHISPER", "Test-NGDev") == "Test")
            assert(chomp.SendAddonMessage("RPB1", "", "WHISPER", "Test-Other") == "Test-Other")
            assert(chomp.SendAddonMessage("TRP3.3", "", "CHANNEL", 1) == 1)
            assert(chomp.SendAddonMessage("OTHER", "", "WHISPER", "Test-NGDev") == "Test-NGDev")
        """)

    def check(self, scenario):
        fixture = runtime.ROOT / "Addons/tests/fixtures/retail_compat.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nSCENARIO='" + scenario
                     + "'\nassert(loadfile([[" + fixture.as_posix() + "]]))()")

    def test_aio_receives_server_prefix_and_rejects_other_messages(self):
        self.check("aio")

    def test_aio_handles_lockdown_secret_names_enum_results_and_bounded_retries(self):
        self.check("aio_hardening")

    def test_noblenext_identity_secret_guards(self):
        self.check("secrets")

    def test_mogit_category_uses_primary_slot_and_handles_missing_sources(self):
        self.check("mogit")

    def test_mogit_compat_addon_applies_all_runtime_patches(self):
        # Pristine upstream MogIt v4.1.7 + NobleNextCompat/Init.lua +
        # Patches/MogIt.lua on a 12.1.5-shaped surface: every runtime patch
        # (dropdown shims, GetItemLinkFromSource, HasItem,
        # AddTransmogCategoryCollection, Set_OnClick, createOptions,
        # LibItemInfo-1.0) is exercised.
        self.check("compat")

    def test_mogit_compat_addon_preserves_existing_client_apis(self):
        self.check("compat_preserve_counting")

    def test_mogit_compat_addon_is_silent_without_mogit(self):
        self.check("compat_absent")


if __name__ == "__main__":
    unittest.main()
