"""Exercise shared registration identity and reentrant queue cancellation in Lua."""
import json
import unittest

import lua_runtime as runtime


LIB = runtime.ROOT / "Addons/NobleNextLib"
STUBS = r'''
SlashCmdList = {}
strmatch = string.match
UnitName = function() return "Tester" end
UnitFullName = function() return "Tester", "Realm" end
C_ChatInfo = { RegisterAddonMessagePrefix = function() end }
CreateFrame = function()
    return { RegisterEvent = function() end, SetScript = function() end }
end
local timers = {}
C_Timer = { After = function(delay, callback) timers[#timers+1] = {delay, callback} end }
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
'''


class RuntimeRegistrations(unittest.TestCase):
    setUpClass = classmethod(runtime.LuaRuntimeCase.setUpClass.__func__)
    run_lua = runtime.LuaRuntimeCase.run_lua

    def run_runtime(self, script):
        files = ("LibStub/LibStub.lua", "Core/Library.lua", "Core/Events.lua",
                 "Core/AddonMessages.lua", "Core/CommandQueue.lua")
        load = "\n".join("assert(loadfile(" + json.dumps((LIB / name).as_posix()) + "))()"
                         for name in files)
        self.run_lua(STUBS + load + r'''
local ns = LibStub("NobleNextLib-1.0").Runtime
ns.PrintError = function(message) error(message, 0) end
local level = 2
ns.Access = { Allows = function(required) return level >= required end }
local sent = {}
ns.SendGmWhisper = function(command) sent[#sent+1] = command; return true end
''' + script)

    def test_event_disposer_only_removes_its_registration(self):
        self.run_runtime(r'''
local calls = 0
local handler = function() calls = calls+1 end
local old = ns.Subscribe("event", "consumer", function() calls = calls+100 end)
local same = ns.Subscribe("event", "consumer", handler)
local current = ns.Subscribe("event", "consumer", handler)
old(); same(); old()
ns.Emit("event")
assert(calls == 1, "stale handles must not remove a keyed replacement")
current(); current(); ns.Emit("event")
assert(calls == 1)
ns.Subscribe("event", "consumer", handler)
ns.Unsubscribe("event", "consumer"); ns.Emit("event")
assert(calls == 1, "explicit Unsubscribe still removes the current registration")
''')

    def test_event_snapshot_skips_removed_and_replaced_handlers(self):
        self.run_runtime(r'''
-- Either pairs order is valid: the first callback removes its peer.
local calls, off = 0, {}
off.a = ns.Subscribe("removed", "a", function() calls=calls+1; off.b() end)
off.b = ns.Subscribe("removed", "b", function() calls=calls+1; off.a() end)
ns.Emit("removed")
assert(calls == 1, "removed snapshot entries must not run")

local oldCalls, newCalls = 0, 0
local fresh = function() newCalls=newCalls+1 end
local function replacePeer(own, peer)
    oldCalls=oldCalls+1
    ns.Unsubscribe("replaced", own)
    ns.Subscribe("replaced", peer, fresh)
end
ns.Subscribe("replaced", "a", function() replacePeer("a", "b") end)
ns.Subscribe("replaced", "b", function() replacePeer("b", "a") end)
ns.Emit("replaced")
assert(oldCalls == 1 and newCalls == 0, "new subscriptions wait until the next event")
ns.Emit("replaced")
assert(oldCalls == 1 and newCalls == 1)
''')

    def test_prefix_disposers_and_duplicate_handlers(self):
        self.run_runtime(r'''
local calls = 0
local handler = function() calls=calls+1 end
local old = ns.RegisterAddonPrefix("KEYED", function() calls=calls+100 end, {key="owner"})
local same = ns.RegisterAddonPrefix("KEYED", handler, {key="owner"})
local current = ns.RegisterAddonPrefix("KEYED", handler, {key="owner"})
old(); same(); ns.AddonMessages.Dispatch("KEYED")
assert(calls == 1)
current(); current()
assert(not ns.AddonMessages.HasHandlers("KEYED"))

old = ns.RegisterAddonPrefix("REPLACE", handler, {replace=true})
current = ns.RegisterAddonPrefix("REPLACE", handler, {replace=true})
old(); ns.AddonMessages.Dispatch("REPLACE")
assert(calls == 2, "replace-all creates a new generation even for the same function")
current()

old = ns.RegisterAddonPrefix("APPEND", handler)
local duplicate = ns.RegisterAddonPrefix("APPEND", handler)
ns.AddonMessages.Dispatch("APPEND")
assert(calls == 3, "same unkeyed function must not run twice")
old()
current = ns.RegisterAddonPrefix("APPEND", handler)
duplicate(); ns.AddonMessages.Dispatch("APPEND")
assert(calls == 4, "duplicate old handle must not remove a later registration")
current()
assert(not ns.AddonMessages.HasHandlers("APPEND"))
''')

    def test_prefix_snapshot_skips_removed_or_replaced_entries(self):
        self.run_runtime(r'''
local oldCalls, freshCalls, offSecond = 0, 0, nil
ns.RegisterAddonPrefix("REMOVE", function() offSecond() end)
offSecond = ns.RegisterAddonPrefix("REMOVE", function() oldCalls=oldCalls+1 end)
ns.AddonMessages.Dispatch("REMOVE")
assert(oldCalls == 0)

local changed = false
ns.RegisterAddonPrefix("KEYED", function()
    if not changed then
        changed = true
        ns.RegisterAddonPrefix("KEYED", function() freshCalls=freshCalls+1 end, {key="second"})
    end
end, {key="first"})
ns.RegisterAddonPrefix("KEYED", function() oldCalls=oldCalls+1 end, {key="second"})
ns.AddonMessages.Dispatch("KEYED")
assert(oldCalls == 0 and freshCalls == 0)
ns.AddonMessages.Dispatch("KEYED")
assert(oldCalls == 0 and freshCalls == 1)

ns.RegisterAddonPrefix("ALL", function()
    ns.RegisterAddonPrefix("ALL", function() freshCalls=freshCalls+1 end, {replace=true})
end)
ns.RegisterAddonPrefix("ALL", function() oldCalls=oldCalls+1 end)
ns.AddonMessages.Dispatch("ALL")
assert(oldCalls == 0 and freshCalls == 1)
ns.AddonMessages.Dispatch("ALL")
assert(oldCalls == 0 and freshCalls == 2)
''')

    def test_clear_detaches_old_pending_before_reentrant_enqueue(self):
        self.run_runtime(r'''
local cancelled = {}
local function onCancel(ok, payload)
    assert(not ok and payload.reason == "cancel")
    cancelled[#cancelled+1] = payload.command
    assert(#sent == 1, "no command may pump inside a cancellation notification")
    if payload.command == "active" then ns.EnqueueCommand("fresh") end
    ns.CommandQueue._Pump()
    assert(#sent == 1)
end
ns.EnqueueCommand("active", {expectPrefix="ACK", onResult=onCancel})
ns.EnqueueCommand("old1", {onResult=onCancel})
ns.EnqueueCommand("old2", {onResult=onCancel})
ns.ClearCommandQueue()
assert(#cancelled == 3 and cancelled[1] == "active" and cancelled[2] == "old1" and cancelled[3] == "old2")
assert(#sent == 1 and ns.CommandQueue.GetPendingCount() == 1)
assert(not ns.AddonMessages.HasHandlers("ACK"))
ns.AddonMessages.Dispatch("ACK", "late", "WHISPER", "Tester")
DrainImmediate()
assert(#sent == 2 and sent[1] == "active" and sent[2] == "fresh")
assert(ns.CommandQueue.GetPendingCount() == 0 and #cancelled == 3)
''')

    def test_tagged_clear_preserves_survivors_before_fresh_work(self):
        self.run_runtime(r'''
local cancelled = 0
local function onCancel(ok, payload)
    assert(not ok and payload.reason == "cancel")
    cancelled=cancelled+1
    if payload.command == "active" then ns.EnqueueCommand("fresh", {tag="keep"}) end
    assert(#sent == 1)
end
ns.EnqueueCommand("active", {tag="drop", expectPrefix="ACK", onResult=onCancel})
ns.EnqueueCommand("keep1", {tag="keep"})
ns.EnqueueCommand("old1", {tag="drop", onResult=onCancel})
ns.EnqueueCommand("keep2", {tag="keep"})
ns.ClearCommandQueue("drop")
assert(cancelled == 2 and #sent == 1 and ns.CommandQueue.GetPendingCount() == 3)
DrainImmediate()
assert(#sent == 4 and sent[2] == "keep1" and sent[3] == "keep2" and sent[4] == "fresh")
''')

    def test_tagged_clear_leaves_unselected_active_handler_and_timer(self):
        self.run_runtime(r'''
local completed, cancelled = 0, 0
ns.EnqueueCommand("active", {tag="keep", expectPrefix="ACK", onResult=function(ok)
    assert(ok); completed=completed+1
end})
ns.EnqueueCommand("old", {tag="drop", onResult=function(ok, payload)
    assert(not ok and payload.reason == "cancel"); cancelled=cancelled+1
    ns.EnqueueCommand("fresh", {tag="keep"})
end})
ns.ClearCommandQueue("drop")
DrainImmediate()
assert(#sent == 1 and cancelled == 1 and completed == 0 and ns.CommandQueue.GetPendingCount() == 2)
assert(ns.AddonMessages.HasHandlers("ACK"))
ns.AddonMessages.Dispatch("ACK", "done", "WHISPER", "Tester")
DrainImmediate()
assert(#sent == 2 and sent[2] == "fresh" and completed == 1)
''')

    def test_nested_clear_never_revisits_detached_cancellation_set(self):
        self.run_runtime(r'''
local counts = {}
local function onCancel(ok, payload)
    assert(not ok and payload.reason == "cancel")
    counts[payload.command] = (counts[payload.command] or 0)+1
    assert(#sent == 1)
    if payload.command == "active" then
        ns.EnqueueCommand("fresh1", {onResult=onCancel})
        ns.ClearCommandQueue()
        ns.EnqueueCommand("fresh2")
    end
end
ns.EnqueueCommand("active", {expectPrefix="ACK", onResult=onCancel})
ns.EnqueueCommand("old1", {onResult=onCancel})
ns.EnqueueCommand("old2", {onResult=onCancel})
ns.ClearCommandQueue()
assert(counts.active == 1 and counts.old1 == 1 and counts.old2 == 1 and counts.fresh1 == 1)
assert(#sent == 1 and ns.CommandQueue.GetPendingCount() == 1)
DrainImmediate()
assert(#sent == 2 and sent[2] == "fresh2")
''')

    def test_fresh_work_still_requires_live_access_after_cancellation(self):
        self.run_runtime(r'''
local freshResult, cancelled = nil, 0
ns.EnqueueCommand("active", {expectPrefix="ACK", requiredLevel=2, onResult=function(ok, payload)
    assert(not ok and payload.reason == "cancel")
    ns.EnqueueCommand("freshGM", {requiredLevel=2, onResult=function(ok2, payload2)
        freshResult={ok2,payload2.reason}
    end})
end})
ns.EnqueueCommand("old", {onResult=function(ok, payload)
    assert(not ok and payload.reason == "cancel"); cancelled=cancelled+1
end})
ns.ClearCommandQueue()
level=1
DrainImmediate()
assert(#sent == 1 and cancelled == 1)
assert(freshResult[1] == false and freshResult[2] == "access_denied")
assert(ns.CommandQueue.GetPendingCount() == 0)
''')


if __name__ == "__main__":
    unittest.main()
