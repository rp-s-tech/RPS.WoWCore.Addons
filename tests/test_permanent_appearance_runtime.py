"""Server Lua appearance commands and login with deferred database callbacks."""

import lua_runtime as runtime


class PermanentAppearanceRuntime(runtime.LuaRuntimeCase):
    def run_case(self, script, slots=False, aio=False, before_load=''):
        module = runtime.ROOT / "NobleNextLua/Modules/PermanentAppearance/NNPermanentAppearanceInit.lua"
        aio_api = r'''
local handlers, states = {}, {}
local codec = require("smallfolk")
package.loaded.NobleNext.AIO = {
    AddHandlers = function(channel, callbacks)
        assert(channel == "NN_Appearance")
        handlers = callbacks
        return callbacks
    end,
    Handle = function(target, channel, method, state)
        assert(target == player and channel == "NN_Appearance" and method == "SyncState")
        states[#states + 1] = codec.loads(codec.dumps(state))
    end,
}
''' if aio else ''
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
function IsRpsMorphDisplay(id) return id == 123 or id == 247 end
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

''' + slot_api + aio_api + before_load + r'''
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
for _, input in ipairs({"scale 0.799", "scale 1.051", "scale 1 Аллен", "scale 0/0", "scale nan",
    "sscale 0.09", "sscale 10.1", "morph -1", "morph 123.0", "morph 124", "smorph 4294967296"}) do
    command(input)
end
assert(#writes == 0 and #messages == 11)
for index, input in ipairs({"scale .8", "scale 1.05", "sscale 0.1", "sscale 10", "morph 123", "smorph 0"}) do
    command(input)
    assert(#writes == index and #changes == index - 1)
    assert(writes[index][1]:find(character, 1, true))
    writes[index][2](true)
end
assert(changes[1][2] == 0.8 and changes[2][2] == 1.05 and changes[4][2] == 10)
assert(changes[5][2] == nil and changes[5][3] == 123)
assert(changes[6][2] == nil and changes[6][3] == 0)
''')

    def test_partial_slot_api_keeps_base_appearance_available(self):
        for missing in ('GetRpsActiveAppearanceSlot', 'IsRpsAppearanceVisualKit', 'WorldDBQueryAsync'):
            with self.subTest(missing=missing):
                self.run_case(r'''
assert(catalog == nil)
command("slots")
assert(#reads == 0 and #writes == 0 and #messages == 1)
events[3](3, player)
reads[1][2](row(1, 123))
assert(changes[1][3] == 123)
''', slots=True, before_load=missing + ' = nil')

    def test_login_scale_boundaries_and_reset_preserve_morph(self):
        self.run_case(r'''
for i, scale in ipairs({0.8, 1.05, 0.79, 1.06, 10}) do
    events[3](3, player)
    reads[i][2](row(scale, 123))
    assert(changes[i][2] == (i <= 2 and scale or 1) and changes[i][3] == 123)
    assert(#writes == math.max(0, i - 2))
    if i > 2 then
        local sql, finish = writes[i - 2][1], writes[i - 2][2]
        assert(sql:find("SET perm_scale = 1 WHERE guid = " .. character, 1, true))
        assert(not sql:find("perm_morph", 1, true))
        finish(i ~= 3)
    end
end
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
reads[1][2](row(0.85, 123))
assert(#writes == 2 and changes[2][2] == 0.85 and changes[2][3] == 123)
assert(not writes[2][1]:find("perm_morph", 1, true))
writes[2][2](true)
assert(changes[3][2] == 1 and changes[3][3] == nil)
''')

    def test_failure_leaves_appearance_and_next_command_can_save(self):
        self.run_case(r'''
command("scale 1.05")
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
command("slot 3 morph 123")
assert(#slotChanges == 3 and writes[5][1]:find("SMorph3 = 123", 1, true))
writes[5][2](true)
assert(slotChanges[4][2] == 3 and slotChanges[4][3] == 123 and slotChanges[4][4] == nil)
''', slots=True)

    def test_login_waits_for_catalogue_and_loads_three_independent_slots(self):
        self.run_case(r'''
events[3](3, player)
assert(#reads == 1 and #slotChanges == 0)
loadCatalog()
assert(#reads == 1)
reads[1][2](row(0.85, 123))
assert(#changes == 1 and #reads == 2)
local result = slotsRow(247, 1.2, 1, 0, 0, 0, 123, 0.8, 2)
reads[2][2](result)
assert(#slotChanges == 3 and slotChanges[1][4] == 1.2 and slotChanges[1][5] == 43917)
assert(slotChanges[2][3] == 0 and slotChanges[3][3] == 123 and slotChanges[3][4] == 0.8 and slotChanges[3][5] == 276838)
command("slots")
reads[3][2](result)
assert(#messages == 3 and messages[2]:find("(активен)", 1, true) and messages[3]:find("Вспышка", 1, true))
''', slots=True)

    def test_missing_state_row_keeps_editor_and_releases_queue_for_retry(self):
        self.run_case(r'''
online = false
loadCatalog()
online = true
handlers.RequestState(player)
handlers.RequestState(player)
assert(#reads == 1 and reads[1][1]:find("LEFT JOIN", 1, true))
reads[1][2](nil)
assert(#states == 0 and #messages == 1 and messages[1]:find("Не удалось", 1, true))
assert(#reads == 2 and #writes == 0)
reads[2][2](slotsRow(1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
assert(#states == 1 and states[1].enabled and states[1].slotsSupported)
assert(states[1].permScale == 1 and states[1].permMorph == 0 and states[1].slots[3].morph == 0)
assert(#messages == 1)
''', slots=True, aio=True)

    def test_unavailable_models_are_not_applied_or_persistently_cleared(self):
        self.run_case(r'''
events[3](3, player)
loadCatalog()
reads[1][2](row(0.85, 404))
assert(#changes == 1 and changes[1][2] == 0.85 and changes[1][3] == nil)
local slots = slotsRow(247, 1.2, 1, 123, 0, 0, 4294967295, 0.8, 2)
reads[2][2](slots)
assert(#slotChanges == 3 and slotChanges[1][3] == 247 and slotChanges[2][3] == 123)
assert(slotChanges[3][3] == 0 and slotChanges[3][4] == 0.8 and slotChanges[3][5] == 276838)
command("slots")
reads[3][2](slots)
assert(messages[#messages]:find("4294967295", 1, true) and messages[#messages]:find("недоступ", 1, true))
assert(#writes == 0)
''', slots=True)

    def test_editor_reports_unavailable_ids_without_losing_the_stored_settings(self):
        self.run_case(r'''
online = false
loadCatalog()
online = true
local saved = slotsRow(1.05, 404, 247, 0, 0, 123, 1.1, 1, 405, 0.8, 2)
handlers.RequestState(player)
reads[1][2](saved)
local state = states[1]
assert(state.permScale == 1.05 and state.permMorph == 404)
assert(state.activeSlot == 2 and state.slots[1].morph == 247 and state.slots[2].morph == 123)
assert(state.slots[3].morph == 405 and state.slots[3].size == 0.8 and state.slots[3].effect == 2)
assert(state.unavailableMorphs[404] and state.unavailableMorphs[405])
assert(not state.unavailableMorphs[247] and not state.unavailableMorphs[123])
IsRpsMorphDisplay = function() return true end
handlers.RequestState(player)
reads[2][2](saved)
assert(#states == 2 and not states[2].unavailableMorphs and #writes == 0 and #slotChanges == 0)
''', slots=True, aio=True)

    def test_missing_or_failed_checker_defers_to_native_load_but_rejects_new_ids(self):
        self.run_case(r'''
IsRpsMorphDisplay = nil
events[3](3, player)
loadCatalog()
reads[1][2](row(1, 123))
assert(changes[1][3] == 123)
local saved = slotsRow(247, 0, 0, 0, 0, 0, 123, 0.8, 2)
reads[2][2](saved)
assert(slotChanges[1][3] == 247 and slotChanges[3][3] == 123)
command("smorph 123")
IsRpsMorphDisplay = function() error("checker unavailable") end
command("slot 3 morph 123")
assert(#writes == 0)
command("slots")
reads[3][2](saved)
assert(messages[#messages]:find("123", 1, true) and messages[#messages]:find("не проверена", 1, true))
command("slot 3 morph 0")
command("morph 0")
writes[1][2](true)
writes[2][2](true)
assert(slotChanges[4][3] == 0 and changes[2][3] == 0)
''', slots=True)
