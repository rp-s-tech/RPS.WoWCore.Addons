"""Execute the unified runtime/UI library without loading the NobleNext shell."""
import json
import unittest

import lua_runtime as runtime


ADDONS = runtime.ROOT / "Addons"


def toc_files(name):
    folder = ADDONS / name
    return [folder / line.strip().replace("\\", "/")
            for line in (folder / (name + ".toc")).read_text(encoding="utf-8-sig").splitlines()
            if line.strip() and not line.lstrip().startswith("#")]


STUBS = r'''
frames, timers, sent, registered = {}, {}, {}, {}
SlashCmdList = {}
strmatch = string.match
GetTime = function() return 123 end
UnitName = function() return "Tester" end
UnitFullName = function() return "Tester", "Realm" end
C_ChatInfo = {
    RegisterAddonMessagePrefix = function(prefix) registered[prefix] = true end,
    SendAddonMessage = function(prefix, message, channel, target)
        sent[#sent+1] = { prefix, message, channel, target }
        return 0
    end,
}
C_Timer = {
    After = function(delay, callback) timers[#timers+1] = {delay, callback} end,
    NewTicker = function() return { Cancel = function() end } end,
}
function DrainImmediate()
    for round = 1, 100 do
        local todo, remaining = {}, {}
        for _, timer in ipairs(timers) do
            if timer[1] == 0 then todo[#todo+1] = timer else remaining[#remaining+1] = timer end
        end
        timers = remaining
        if #todo == 0 then return end
        for _, timer in ipairs(todo) do timer[2]() end
    end
    error("unbounded immediate timer loop")
end
function Fire(event, ...)
    for _, frame in ipairs(frames) do
        if frame.events[event] and frame.scripts.OnEvent then frame.scripts.OnEvent(frame, event, ...) end
    end
end
CreateFrame = function(kind, name, parent, template)
    assert(kind == "Frame" and not name and not parent and not template,
        "library bootstrap must not construct presentation")
    local frame = { events = {}, scripts = {} }
    function frame:RegisterEvent(event) self.events[event] = true end
    function frame:SetScript(event, handler) self.scripts[event] = handler end
    frames[#frames+1] = frame
    return frame
end
privateLib = {}
'''


class LibrarySourceContract(unittest.TestCase):
    def test_toc_ownership_versions_and_dependencies(self):
        lib = (ADDONS / "NobleNextLib/NobleNextLib.toc").read_text()
        self.assertIn("## Version: 0.3.182", lib)
        self.assertIn("## Author: Role Play Systems & Noblegarden", lib)
        self.assertNotIn("## Dependencies:", lib)
        self.assertFalse((ADDONS / "NobleNextGUI").exists())
        paths = toc_files("NobleNextLib")
        names = [path.relative_to(ADDONS / "NobleNextLib").as_posix() for path in paths]
        self.assertLess(names.index("Core/Library.lua"), names.index("Core/Events.lua"))
        self.assertLess(names.index("Core/Library.lua"), names.index("Core/Util.lua"))
        self.assertLess(names.index("Core/Util.lua"), names.index("Core/Events.lua"))
        self.assertLess(names.index("Core/AddonMessages.lua"), names.index("Core/Access.lua"))
        self.assertLess(names.index("Core/Access.lua"), names.index("Core/CommandDefinitions.lua"))
        self.assertLess(names.index("Core/CommandDefinitions.lua"), names.index("Core/Extensions.lua"))
        self.assertLess(names.index("Core/Access.lua"), names.index("Theme/Tokens.lua"))
        self.assertLess(names.index("Theme/Backdrop.lua"), names.index("Widgets/Button.lua"))
        self.assertLess(names.index("Widgets/EditBox.lua"), names.index("Widgets/Dropdown.lua"))
        self.assertLess(names.index("Scroll/List.lua"), names.index("Scroll/VirtualList.lua"))
        self.assertLess(names.index("Window/Resize.lua"), names.index("Window/Window.lua"))
        for path in paths:
            self.assertTrue(path.is_file(), str(path))
            self.assertTrue(path.resolve().is_relative_to((ADDONS / "NobleNextLib").resolve()))
            self.assertNotIn("NobleNextGUI", path.read_text(encoding="utf-8-sig"))
        visual = ("Theme", "Widgets", "Layout", "Navigation", "Scroll", "Window", "Templates")
        for folder in visual:
            self.assertTrue(any((ADDONS / "NobleNextLib" / folder).glob("**/*.*")))
        for name in ("Events", "Scheduler", "AddonMessages", "CommandQueue", "SelectionContext", "Phases", "VirtualList"):
            self.assertFalse((ADDONS / "NobleNext/Core" / (name + ".lua")).exists())


class AddonLibrariesRuntime(unittest.TestCase):
    setUpClass = classmethod(runtime.LuaRuntimeCase.setUpClass.__func__)
    run_lua = runtime.LuaRuntimeCase.run_lua

    def load(self, name):
        return "\n".join("assert(loadfile(" + json.dumps(p.as_posix()) + "))(" + json.dumps(name)
                         + ", privateLib)" for p in toc_files(name) if p.suffix == ".lua")

    def test_lib_services_have_one_runtime_and_no_separate_gui_or_shell(self):
        self.run_lua(STUBS + self.load("NobleNextLib") + r'''
local lib = LibStub("NobleNextLib-1.0")
local ns = lib.Runtime
assert(lib.API_LEVEL == 5 and lib.VERSION == "0.3.182")
assert(LibStub.minors["NobleNextLib-1.0"] == 11)
assert(type(ns.InitializeExtension)=="function" and type(ns.Extensions.GetPackages)=="function")
assert(type(ns.CommandDefinitions.ForOwner)=="function" and ns.CommandDefinitions.Count()==0)
assert(_G.NobleNextLib == lib and ns ~= privateLib)
assert(not NobleNextAPI and not NobleNextGUI and not NobleNextDB and not NobleNextCharDB)
assert(lib.Theme and lib.Window and lib.Widgets and ns.VirtualList == lib.VirtualList)
assert(LibStub("NobleNextGUI-1.0", true) == nil)
assert(not ns.Print and not ns.PrintError)
assert(type(ns.Phases.GetCurrent) == "function" and type(ns.Access.Allows) == "function")
local phaseMessages = 0
local originalPhaseHandler = ns.Phases.HandlePacket
ns.Phases.HandlePacket = function() phaseMessages=phaseMessages+1 end
Fire("CHAT_MSG_ADDON", "NN_RPPHASE", "ignored", "WHISPER", "Stranger")
Fire("CHAT_MSG_ADDON", "NN_RPPHASE", "received", "WHISPER", "Tester")
assert(phaseMessages == 1, "phase transport must work without optional panels")
ns.Phases.HandlePacket = originalPhaseHandler

local observed = 0
local cancel = ns.Subscribe("example", "same", function(n) observed = observed+n end)
ns.Emit("example", 2)
cancel(); ns.Emit("example", 3)
assert(observed == 2)
ns.Subscribe("errors", "no_printer", function() error("isolated failure") end)
ns.Emit("errors")
local slash = function() end
assert(ns.RegisterSlashCommand("LIBTEST", slash, {"/library", "library"}))
assert(SlashCmdList.LIBTEST == slash and SLASH_LIBTEST1 == "/library")

local messages = 0
ns.RegisterAddonPrefix("LIB_TEST", function() messages=messages+1 end, {key="same"})
ns.RegisterAddonPrefix("LIB_TEST", function() messages=messages+10 end, {key="same"})
Fire("CHAT_MSG_ADDON", "LIB_TEST", "hello", "WHISPER", "Tester")
assert(messages == 10)

local rows, done = {}, 0
ns.Scheduler.RunBatched({4,5,6}, 1, function(v) rows[#rows+1]=v end, function() done=done+1 end)
assert(#rows == 1 and done == 0)
DrainImmediate()
assert(#rows == 3 and rows[3] == 6 and done == 1)

local selected
ns.Subscribe("SELECTION_GO_CHANGED", "consumer", function(row) selected=row end)
assert(ns.SelectionContext.SetGo(12, 34, "selected"))
assert(selected.guid == 12 and ns.SelectionContext.GetGo().entry == 34)
ns.SelectionContext.RememberNearNpc({guid=8,entry=9})
assert(#ns.SelectionContext.GetNearNpcs() == 1)
assert(not NobleNextCharDB, "Lib must not create shell settings")
ns.SelectionContext.ClearGo()
assert(not selected and not ns.SelectionContext.GetGo())
NobleNextCharDB = {SelectionGo={guid=77,entry=88,name="saved"}}
Fire("PLAYER_LOGIN")
assert(ns.SelectionContext.GetGo().guid == 77)
ns.SelectionContext.SetGo(78)
assert(NobleNextCharDB.SelectionGo.guid == 78)
''')

    def test_command_queue_without_shell_fails_cleanly_then_uses_injected_sender(self):
        self.run_lua(STUBS + self.load("NobleNextLib") + r'''
local ns = NobleNextLib.Runtime
local level = 2
ns.Access.Allows = function(required) return level >= required end
local first
ns.EnqueueCommand("test", {onResult=function(ok,payload) first={ok,payload.reason} end})
assert(first[1] == false and first[2] == "send_failed")
assert(ns.CommandQueue.GetPendingCount() == 0)
DrainImmediate()
local command, result
ns.SendGmWhisper = function(text) command=text; return true end
ns.EnqueueCommand("test2", {expectPrefix="LIB_REPLY", onResult=function(ok,payload) result={ok,payload} end})
assert(command == "test2" and ns.CommandQueue.GetPendingCount() == 1)
Fire("CHAT_MSG_ADDON", "LIB_REPLY", "untrusted", "WHISPER", "Stranger")
assert(not result)
Fire("CHAT_MSG_ADDON", "LIB_REPLY", "accepted", "WHISPER", "Tester")
assert(result[1] == true and result[2].message == "accepted")
assert(ns.CommandQueue.GetPendingCount() == 0)
DrainImmediate()

local commands, revoked = {}, nil
ns.SendGmWhisper = function(text) commands[#commands+1]=text; return true end
ns.EnqueueCommand("active", {expectPrefix="LIB_REPLY",requiredLevel=2})
local queuedOpts = {requiredLevel=2,onResult=function(ok,payload) revoked={ok,payload.reason} end}
ns.EnqueueCommand("must_not_send", queuedOpts)
queuedOpts.requiredLevel = 1 -- A reused options table cannot weaken the queued action.
level = 1
Fire("CHAT_MSG_ADDON", "LIB_REPLY", "accepted", "WHISPER", "Tester")
DrainImmediate()
assert(#commands == 1 and commands[1] == "active")
assert(revoked[1] == false and revoked[2] == "access_denied")

local before = #sent
level = 0
local phaseDenied
ns.Phases.GetCurrent(function(ok,payload) phaseDenied={ok,payload.reason} end)
assert(#sent == before, "phase API cannot bypass role expiry")
assert(phaseDenied[1] == false and phaseDenied[2] == "dm_access_required")
''')

    def test_presentation_and_legacy_api_share_one_library(self):
        self.run_lua(STUBS + self.load("NobleNextLib") + r'''
local lib=LibStub("NobleNextLib-1.0")
assert(lib.API_LEVEL == 5 and lib.VERSION == "0.3.182")
assert(not NobleNextGUI and not NobleNextAPI and not NobleNextDB and not NobleNextCharDB)
assert(LibStub("NobleNextGUI-1.0",true) == nil)
for _, name in ipairs({"Theme","Widgets","Layout","Tabs","Navigation","Scroll","Window","Resize","StateView","Confirm"}) do
    assert(type(lib[name]) == "table", name)
end
assert(lib.VirtualList == lib.Runtime.VirtualList)
assert(type(lib.VirtualList.Create) == "function")
assert(type(lib.Window.Create) == "function" and type(lib.Widgets.CreateButton) == "function")
assert(type(lib.Widgets.CreateDropdown) == "function" and type(lib.Runtime.Util.SafeString) == "function")
assert(lib.Theme.Color("gold","hello"):find("hello",1,true))
assert(not lib.HasScrollBox())
CreateScrollBoxListLinearView=function() end; ScrollUtil={}; CreateDataProvider=function() end
assert(lib.HasScrollBox())
''')


if __name__ == "__main__":
    unittest.main()
