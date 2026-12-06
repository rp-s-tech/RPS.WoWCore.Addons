"""Server Lua appearance commands and login with deferred database callbacks."""

import lua_runtime as runtime


class PermanentAppearanceRuntime(runtime.LuaRuntimeCase):
    def run_case(self, script):
        module = runtime.ROOT / "NobleNextLua/Modules/PermanentAppearance/NNPermanentAppearanceInit.lua"
        self.run_lua(r'''
NN_BOOTSTRAP_ACTIVE = true
package.loaded.NobleNext = { RegisterModule = function() end }
function GetStateMapId() return -1 end
function IsRpsPermanentAppearanceEnabled() return true end
function IsRpsMorphDisplay(id) return id == 123 end
function GetGUIDLow(guid) return guid end

local events, messages, writes, reads, changes = {}, {}, {}, {}, {}
local character = "9007199254740993"
local online = true
local player = {
    GetGUID = function() return character end,
    SendBroadcastMessage = function(_, message) messages[#messages + 1] = message end,
}
function GetPlayerByGUID(guid) return online and guid == character and player or nil end
function RegisterPlayerEvent(event, handler) events[event] = handler end
function RpsCommitAsync(pool, sql, callback)
    assert(pool == "characters" and #sql == 1)
    writes[#writes + 1] = { sql[1], callback }
end
function CharDBQueryAsync(sql, callback) reads[#reads + 1] = { sql, callback } end
function ApplyRpsPermanentAppearance(guid, scale, morph)
    if online then changes[#changes + 1] = { guid, scale, morph } end
end

local module = assert(loadfile([[''' + module.as_posix() + r''']]))()
local function command(input) module.OnCoreCommand(player, input, character, "Аллен") end
local function row(scale, morph)
    return {
        GetDouble = function(_, column) assert(column == 0) return scale end,
        GetUInt32 = function(_, column) assert(column == 1) return morph end,
    }
end
''' + script)

    def test_command_ranges_valid_display_and_exact_guid(self):
        self.run_case(r'''
for _, input in ipairs({"scale 0.49", "scale 1.31", "scale 1 Аллен", "scale 0/0", "scale nan",
    "sscale 0.09", "sscale 10.1", "morph -1", "morph 123.0", "morph 124", "smorph 4294967296"}) do
    command(input)
end
assert(#writes == 0 and #messages == 11)
for index, input in ipairs({"scale .5", "scale 1.3", "sscale 0.1", "sscale 10", "morph 123", "smorph 0"}) do
    command(input)
    assert(#writes == index and #changes == index - 1)
    assert(writes[index][1]:find(character, 1, true))
    writes[index][2](true)
end
assert(changes[1][2] == 0.5 and changes[4][2] == 10)
assert(changes[5][2] == nil and changes[5][3] == 123)
assert(changes[6][2] == nil and changes[6][3] == 0)
''')

    def test_offline_write_login_and_concurrent_write_are_ordered(self):
        self.run_case(r'''
online = false
command("smorph 123")
online = true
events[3](3, player)
command("scale 1")
assert(#writes == 1 and #reads == 0 and #changes == 0)
assert(not writes[1][1]:find("perm_scale", 1, true))
writes[1][2](true)
assert(#reads == 1 and #writes == 1 and changes[1][3] == 123)
reads[1][2](row(0.75, 123))
assert(#writes == 2 and changes[2][2] == 0.75 and changes[2][3] == 123)
assert(not writes[2][1]:find("perm_morph", 1, true))
writes[2][2](true)
assert(changes[3][2] == 1 and changes[3][3] == nil)
''')

    def test_failure_leaves_appearance_and_next_command_can_save(self):
        self.run_case(r'''
command("scale 1.2")
command("morph 123")
writes[1][2](false)
assert(#changes == 0 and #writes == 2 and #messages == 1)
writes[2][2](true)
assert(#changes == 1 and changes[1][2] == nil and changes[1][3] == 123)
events[3](3, player)
reads[1][2](nil)
assert(#changes == 1)
events[3](3, player)
reads[2][2](row(1, 0))
assert(#changes == 1)
''')
