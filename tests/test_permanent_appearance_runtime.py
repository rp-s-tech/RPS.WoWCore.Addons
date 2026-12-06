"""Server Lua appearance commands and login with deferred database callbacks."""

import lua_runtime as runtime


class PermanentAppearanceRuntime(runtime.LuaRuntimeCase):
    def run_case(self, script, slots=False):
        module = runtime.ROOT / "NobleNextLua/Modules/PermanentAppearance/NNPermanentAppearanceInit.lua"
        slot_api = r'''
local catalog, slotChanges = nil, {}
function WorldDBQueryAsync(sql, callback)
    assert(sql:find("rps_appearance_effect", 1, true))
    catalog = callback
end
function IsRpsAppearanceVisualKit(id) return id == 43917 or id == 276838 end
function GetRpsActiveAppearanceSlot() return 2 end
function GetPlayersInWorld() return online and { player } or {} end
function ApplyRpsAppearanceSlot(...)
    if online then slotChanges[#slotChanges + 1] = { ... } end
end
local function loadCatalog()
    local data = { {2, "Вспышка", 276838}, {1, "Дым", 43917}, {3, "Ошибка", 404} }
    local index = 1
    catalog({
        GetUInt32 = function(_, col) return data[index][col + 1] end,
        GetString = function(_, col) return data[index][col + 1] end,
        NextRow = function() index = index + 1 return index <= #data end,
    })
end
local function slotsRow(...)
    local values = { ... }
    return {
        GetDouble = function(_, col) return values[col + 1] end,
        GetUInt32 = function(_, col) return values[col + 1] end,
    }
end
''' if slots else ''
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

''' + slot_api + r'''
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

    def test_slot_commands_validate_catalogue_and_save_only_the_selected_column(self):
        self.run_case(r'''
online = false
loadCatalog()
online = true
command("effects")
assert(#messages == 3 and messages[2]:find("1. Дым", 1, true) and messages[3]:find("2. Вспышка", 1, true))
for _, bad in ipairs({"slot 0 morph 123", "slot 4 morph 123", "slot 1 morph 456", "slot 1 effect 3",
    "slot 1 size 1.31", "slot 1 size 0.1", "slot 1 effect 1 Аллен"}) do command(bad) end
assert(#writes == 0)
command("sslot 1 size 10")
command("slot 2 effect 1")
command("slot 3 morph 0")
assert(#writes == 1 and #slotChanges == 0 and writes[1][1]:find("SSize1", 1, true))
writes[1][2](true)
assert(#writes == 2 and slotChanges[1][2] == 1 and slotChanges[1][4] == 10)
assert(writes[2][1]:find("SEffect2", 1, true) and not writes[2][1]:find("SMorph", 1, true))
writes[2][2](true)
assert(slotChanges[2][2] == 2 and slotChanges[2][5] == 43917)
writes[3][2](false)
assert(#slotChanges == 2)
command("slot 3 morph 0")
writes[4][2](true)
assert(slotChanges[3][2] == 3 and slotChanges[3][3] == 0 and slotChanges[3][4] == nil)
''', slots=True)

    def test_login_waits_for_catalogue_and_loads_three_independent_slots(self):
        self.run_case(r'''
events[3](3, player)
assert(#reads == 1 and #slotChanges == 0)
loadCatalog()
assert(#reads == 1)
reads[1][2](row(0.75, 123))
assert(#changes == 1 and #reads == 2)
local result = slotsRow(123, 1.2, 1, 0, 0, 0, 123, 0.8, 2)
reads[2][2](result)
assert(#slotChanges == 3 and slotChanges[1][4] == 1.2 and slotChanges[1][5] == 43917)
assert(slotChanges[2][3] == 0 and slotChanges[3][4] == 0.8 and slotChanges[3][5] == 276838)
command("slots")
reads[3][2](result)
assert(#messages == 3 and messages[2]:find("(активен)", 1, true) and messages[3]:find("Вспышка", 1, true))
''', slots=True)
