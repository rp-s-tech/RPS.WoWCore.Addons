"""GM presentation callbacks against the current command/AIO contracts."""
import unittest
import lua_runtime as runtime


class GmUxRuntime(runtime.LuaRuntimeCase):
    def test_blueprint_snapshot_requires_complete_matching_reply(self):
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\n" + r"""
local lib = { Runtime = { Util = {} } }
LibStub = function() return lib end
assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/Util.lua"))()
local ns = {Util=lib.Runtime.Util, PrintError=error}
assert(loadfile(ROOT.."/Addons/NobleNextGM/GM/GobGroup/Packets.lua"))("NobleNextGM", ns)
local packets, received, incomplete = ns.GobGroupPackets, {}, {}
local send = packets.HandleMessage
packets.On("blueprint_info", function(info) received[#received+1] = info end)
packets.On("blueprint_incomplete", function(key) incomplete[#incomplete+1] = key end)

-- A legacy reply has neither an explicit model size nor format flags.
send("BLUEPRINT_INFO|1-42|42|1|Old|1|0|1|0|0|")
send("BLUEPRINT_INFO_MEMBER|1|5|0|1|4711")
assert(not packets.State.blueprintInfo and #received == 0)
send("BLUEPRINT_INFO_END|1-42")
local old = assert(received[1])
assert(old.format == 1 and not old.hierarchyEnabled and old.entries[1].size == nil)

local header = "BLUEPRINT_INFO|1-43|43|1|Camp\\|West|3|1|0|0|1|"
send(header)
send("BLUEPRINT_INFO_MEMBER|2|5|0|1|0|-1")
send("BLUEPRINT_INFO_END|1-43|2|1")
assert(incomplete[1] == "1-43" and packets.State.blueprintInfo == old)
send("BLUEPRINT_INFO|1-44|44|1|Other|1|0|1|1|0|")
send("BLUEPRINT_INFO_MEMBER|7|9|0|1|4711|3")
send("BLUEPRINT_INFO_END|1-43|2|1")
assert(#received == 1 and packets.State.blueprintInfo == old)

-- A repeated row can disguise a lost row without changing the count.
for _, bad in ipairs({
    "BLUEPRINT_INFO_MEMBER|7|9|1|0|4712|1",
    "BLUEPRINT_INFO_MEMBER|8|9|1|1|4712|1",
}) do
    send("BLUEPRINT_INFO|1-44|44|1|Other|2|0|1|1|0|")
    send("BLUEPRINT_INFO_MEMBER|7|9|0|1|4711|3")
    send(bad)
    send("BLUEPRINT_INFO_END|1-44|2|1")
    assert(#received == 1 and packets.State.blueprintInfo == old)
end

-- The virtual center does not count towards the three physical objects.
send(header)
send("BLUEPRINT_INFO_PART|5|base|Main|42")
send("BLUEPRINT_INFO_MEMBER|2|5|0|1|0|-1")
send("BLUEPRINT_INFO_MEMBER|3|5|1|0|4711|0.5")
send("BLUEPRINT_INFO_MEMBER|4|5|2|0|4711|2")
send("BLUEPRINT_INFO_MEMBER|5|5|3|0|4712|-1")
assert(packets.State.blueprintInfo == old)
send("BLUEPRINT_INFO_END|1-43|2|1")
local info = assert(received[2])
assert(info == packets.State.blueprintInfo and info.name == "Camp|West" and info.key == "1-43")
assert(info.format == 2 and info.hierarchyEnabled and info.isPublic and not info.canMutate)
assert(info.members == 3 and info.virtualRoot and #info.entries == 4 and info.entries[1].isRoot)
assert(info.entries[2].size == 0.5 and info.entries[3].size == 2 and info.entries[4].size == -1)
send("BLUEPRINT_INFO_MEMBER|6|5|4|0|4712|1")
send("BLUEPRINT_INFO_END|1-43|2|1")
assert(#info.entries == 4 and #received == 2)
""")

    def test_gm_editor_inputs_dropdowns_and_command_routing(self):
        fixture = runtime.ROOT / "Addons/tests/fixtures/gm_ux.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nassert(loadfile([["
                     + fixture.as_posix() + "]]))()")


if __name__ == "__main__":
    unittest.main()
