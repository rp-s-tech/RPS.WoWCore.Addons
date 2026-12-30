"""GM pilot commands and explicit Blizzard editor activation, without a game client."""
import unittest

import lua_runtime as runtime


class HomeRuntime(runtime.LuaRuntimeCase):
    def run_home(self, checks, *, player_only=False):
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nlocal playerOnly=" + str(player_only).lower() + r"""
local commands, output, slash, activations = {}, {}, nil, 0
local lib = { Runtime = { Access = { Allows = function() return true end } } }
LibStub = function() return lib end
assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/CommandDefinitions.lua"))()
local gm = lib.Runtime.CommandDefinitions.ForOwner("NobleNextGM", 2)
local ns = {
    CommandDefinitions = gm,
    RegisterSlashCommand = function(key, fn, alias)
        assert(key == "NNHOME" and alias == "nnhome" and not slash)
        slash = fn
    end,
    Print = function(text) output[#output+1] = text end,
    RunGmCommand = function(text) commands[#commands+1] = text return true end,
}
ns.PrintError = ns.Print
if playerOnly then ns.CommandDefinitions = nil end
local map, owned, ready, availability, initial = 2783, true, true, 0, 0
local active = 0
local events, onEvent, timeout = {}, nil, nil
CreateFrame = function()
    return {
        SetScript = function(_, name, callback) assert(name == "OnEvent"); onEvent = callback end,
        RegisterEvent = function(_, event) events[event] = true end,
        RegisterUnitEvent = function(_, event, unit) assert(unit == "player"); events[event] = true end,
        UnregisterAllEvents = function() events = {} end,
    }
end
C_Timer = { After = function(seconds, cb) assert(seconds == 10); timeout = cb end }
local function fire(event, ...)
    assert(events[event])
    onEvent(nil, event, ...)
end
GetInstanceInfo = function() return "", "", 0, "", 0, 0, false, map end
Enum = { HouseEditorMode = { BasicDecor = 1, ExpertDecor = 2, Layout = 3 }, HousingResult = { Success = 0 } }
C_Housing = {
    IsInsideHouse = function() return true end,
    IsInsideOwnedHouse = function() return owned end,
    GetCurrentHouseInfo = function() return {houseGUID = "House-42"} end,
}
C_HousingDecor = { GetMaxPlacementBudget = function() return 150 end }
C_HouseEditor = {
    IsHouseEditorStatusAvailable = function() return ready end,
    GetActiveHouseEditorMode = function() return active end,
    GetHouseEditorAvailability = function() return 0 end,
    GetHouseEditorModeAvailability = function(mode) assert(mode == 1) return availability end,
    ActivateHouseEditorMode = function(mode)
        assert(mode == 1)
        activations = activations + 1
        return initial
    end,
}
local result, request, cancelled = nil, 0, 0
local P = {
    On = function(event, callback)
        assert(event == "Result")
        result = callback
    end,
    Send = function(op, fields, channel)
        assert(op == "visit" and (channel == "editor" or channel == nil))
        request = request + 1
        return "request-" .. request
    end,
    Cancel = function(channel)
        assert(channel == "editor")
        cancelled = cancelled + 1
    end,
    DisplayText = function(text) return text end,
}
local function reply(changes)
    local data = {requestId="request-"..request, channel="editor", op="visit", ok="1", preview="0",
        visitId="412", propertyId="48", mapId=tostring(map), houseGuid="House-42", canEdit="1"}
    for k,v in pairs(changes or {}) do data[k]=v end
    result(data)
end
ns.Properties = P
local receiveQuota, receiveGuest
ns.Util = { IsSelfSender = function(sender) return sender == "Tester" end }
ns.RegisterAddonPrefix = function(key, callback, options)
    -- AddonMessages replaces a keyed handler when this fixture reloads Editor.lua.
    if key=="NN_HGEDIT" then
        assert(options.key=="guest-editor")
        receiveGuest = callback
    else
        assert(key == "NN_WPLOT" and options.key == "world-plot")
        receiveQuota = callback
    end
end
assert(loadfile(ROOT.."/Addons/NobleNext/Modules/Properties/Editor.lua"))("NobleNext",ns)
local dir = ROOT.."/Addons/NobleNextGM/"
if not playerOnly then
    for file in io.lines(dir.."NobleNextGM.toc") do
        file = file:gsub("\r$", "")
        if file == "CommandDefinitions/Home.lua" or file == "GM/Home/Init.lua" then
            assert(loadfile(dir..file))("NobleNextGM",ns)
        end
    end
end
assert(slash and activations == 0 and #commands == 0 and #output == 0)
""" + checks)

    def test_registered_gm_commands_and_invalid_arguments(self):
        self.run_home(r"""
slash("")
assert(table.concat(output):find("/nnhome"))
assert(table.concat(output):find(".rps home setentry reset", 1, true))
assert(gm.Format("rps home setentry", {}) == ".rps home setentry")
assert(gm.Format("rps home setentry", {"reset"}) == ".rps home setentry reset")
for _, bad in ipairs({"enter", "enter 0", "enter 1e5", "enter 4 5", "create 64", "create 7",
        "unwmo all", "unwmo 0", "unwmo 1 2",
        "create 2 0", "create 1 5001 extra", "list x", "leave\n.go xyz", "editor x"}) do
    slash(bad)
end
assert(#commands == 0 and activations == 0)
for index, action in ipairs({"create 1", "create 2 5001", "list", "enter 42", "info", "leave", "unwmo", "unwmo 42"}) do
    slash(action)
    assert(commands[index] == ".rps home " .. action)
    local def = gm.Find("rps home " .. action:match("^%S+"))
    assert(def.requiredLevel == 2 and def.owner == "NobleNextGM")
end
assert(gm.Find("rps home create").destructive == "db")
assert(gm.Find("rps home unwmo").destructive == "db")
assert(#commands == 8 and activations == 0)
""")

    def test_home_collection_commands_reach_the_server_with_or_without_gm(self):
        for player_only in (True, False):
            with self.subTest(player_only=player_only):
                self.run_home(r"""
slash("")
local help = table.concat(output, " ")
for _,verb in ipairs({"stock","items","place","return","allowmove","denymove","moves","move"}) do
    local syntax = "/nnhome "..verb.." "
    assert(help:find(syntax,1,true),verb)
    local first = #output+1
    slash("help "..verb)
    local topic = table.concat(output," ",first)
    assert(topic:find(syntax,1,true),verb)
    if verb=="allowmove" then assert(topic:find("60",1,true) and topic:find("10080",1,true)) end
end
assert(#commands==0)
local id = "18446744073709551615"
for _,house in ipairs({2783,5001}) do
    map=house
    for _,action in ipairs({"stock","stock 2","items","items 4294967295","place "..id,"return "..id}) do
        local before = #commands
        slash(action)
        assert(#commands==before+1 and commands[#commands]==".rps home "..action,action)
    end
end
assert(activations==0 and request==0)
""", player_only=player_only)

    def test_home_collection_commands_validate_arguments_and_current_ownership(self):
        self.run_home(r"""
for _,bad in ipairs({"stock 1 2","items 2 3","place","return","place 4 5","return 4 5",
        "stock 4294967296","items 4294967296","place 1\n.worldsettings","stock\n2"}) do
    slash(bad)
end
for _,bad in ipairs({"0","01","-1","1.5","1e3","18446744073709551616"}) do
    slash("stock "..bad)
    slash("items "..bad)
    slash("place "..bad)
    slash("return "..bad)
end
assert(#commands==0)
local function blocked()
    for _,action in ipairs({"stock","items","place 42","return 42"}) do
        slash(action)
        assert(#commands==0,action)
    end
end
owned=false; blocked(); owned=true
map=6063; blocked(); map=5001
InCombatLockdown=function() return true end
blocked()
InCombatLockdown=nil
C_Housing.IsInsideHouse=function() return false end
blocked()
C_Housing.IsInsideHouse=function() return true end
C_Housing.GetCurrentHouseInfo=function() return {} end
blocked()
assert(activations==0 and request==0)
""")

    def test_home_move_owner_and_guest_commands_preserve_ids_and_minutes(self):
        self.run_home(r"""
local item, guest = "18446744073709551615", "9007199254740993"
local allow, deny = "allowmove "..item.." "..guest, "denymove "..item.." "..guest
local move = "move "..item
local function send(action)
    local i = #commands+1
    slash(action)
    assert(#commands==i and commands[i]==".rps home "..action,action)
end
for _,house in ipairs({2783,5001}) do
    map,owned=house,true
    send(allow) -- Omission leaves the default duration to the server.
    send(allow.." 1")
    send(allow.." 10080")
    send(deny)
    send("moves")
    local before = #commands
    slash(move)
    owned=false
    slash(allow)
    slash(deny)
    slash("return "..item)
    assert(#commands==before)
    send("moves 4294967295")
    send(move)
end
assert(activations==0 and request==0)
""", player_only=True)

    def test_home_move_rejects_bad_arguments_and_unknown_or_unsafe_context(self):
        self.run_home(r"""
for _,bad in ipairs({"allowmove","allowmove 42","allowmove 42 13 10081","allowmove 42 13 3 4",
        "denymove 42","denymove 42 13 60","moves 4294967296","moves 1 2","allowmove 42 13\n.gm on"}) do
    slash(bad)
end
for _,bad in ipairs({"0","01","-1","1.5","1e3","18446744073709551616"}) do
    slash("allowmove "..bad.." 13")
    slash("allowmove 42 "..bad)
    slash("allowmove 42 13 "..bad)
    slash("denymove 42 "..bad)
    slash("moves "..bad)
    owned=false; slash("move "..bad); owned=true
end
owned=false
slash("move")
slash("move 42 13")
owned=nil
slash("moves")
slash("move 42")
slash("allowmove 42 13")
local function blocked()
    owned=true
    slash("allowmove 42 13")
    slash("denymove 42 13")
    owned=false
    slash("moves")
    slash("move 42")
    assert(#commands==0)
end
assert(#commands==0)
map=6063; blocked(); map=2783
InCombatLockdown=function() return true end
blocked()
InCombatLockdown=nil
C_Housing.GetCurrentHouseInfo=function() return {} end
blocked()
""")

    def test_help_topics_only_request_information(self):
        self.run_home(r"""
for _, topic in ipairs({"help", "create", "list", "enter", "leave", "info", "setentry", "unwmo",
         "routes", "bind", "unbind", "draft", "open", "close", "offer", "flat", "starter", "grant"}) do
    local count = #commands
    slash("help " .. topic)
    assert(#commands == count + 1 and commands[count+1] == ".rps home help " .. topic, topic)
end
local count = #commands
slash("help grant 81 50 event")
slash("help unknown")
slash("help enter\n.worldsettings")
assert(#commands == count and activations == 0)
""")

    def run_plot(self, checks):
        self.run_home(r"""
local plot, aura, inHouse, instance, neighborhood, combat, closed = nil, {}, false, false, true, false, 0
map = 0
ns.RegisterSlashCommand = function(key, fn, alias)
    assert(key == "NNPLOT" and alias == "nnplot" and not plot)
    plot = fn
end
local worldObjects
ns.RegisterModule = function(definition) assert(definition.id == "worldobjects"); worldObjects = definition end
C_UnitAuras = {GetPlayerAuraBySpellID = function(id) assert(id == 1500020); return aura end}
local instanceType = "none"
IsInInstance = function() return instance, instanceType end
InCombatLockdown = function() return combat end
C_Housing.IsInsideHouse = function() return inHouse end
C_Housing.IsInsideOwnedHouse = function() return false end
C_Housing.IsOnNeighborhoodMap = function() return neighborhood end
C_Housing.IsInsideOwnedHouseOrPlot = function() return owned end
C_Housing.IsInsidePlot = function() return true end
C_HouseEditor.LeaveHouseEditor = function()
    closed = closed + 1
    active = 0
    if events.HOUSE_EDITOR_MODE_CHANGED then fire("HOUSE_EDITOR_MODE_CHANGED", 0) end
end
local clickPlotLink, plotFilter
ChatFrameUtil = {
    AddMessageEventFilter = function(event, callback)
        assert(event=="CHAT_MSG_SYSTEM" and not plotFilter)
        plotFilter=callback
    end,
}
EventRegistry = {
    RegisterCallback = function(_, event, callback, owner)
        assert(event=="SetItemRef" and not clickPlotLink)
        clickPlotLink=function(payload, button)
            callback(owner, "addon:NobleNext:gdecor:"..payload, "[Несовпадающая подпись]", button or "LeftButton")
        end
    end,
}
assert(loadfile(ROOT.."/Addons/NobleNext/Core/ActionColors.lua"))("NobleNext", ns)
assert(loadfile(ROOT.."/Addons/NobleNext/Modules/WorldObjects/Init.lua"))("NobleNext", ns)
assert(plot and plotFilter and clickPlotLink and activations == 0)
""" + checks)

    def test_world_decor_command_catalog(self):
        self.run_home(r"""
assert(loadfile(dir.."CommandDefinitions/GObject.lua"))("NobleNextGM", ns)
local edit=assert(gm.Find("gdecor edit"))
local near=assert(gm.Find("gdecor near"))
local transfer=assert(gm.Find("gdecor transfer"))
assert(near.destructive==false and transfer.destructive=="db" and transfer.requiredLevel==2)
assert(edit.destructive==false and edit.requiredLevel==gm.Find("worldsettings").requiredLevel)
assert(gm.Format(edit,{})==".gdecor edit")
assert(edit.description:find("Обновить",1,true))
assert(not gm.Find("worldsettings").description:find("после загрузки",1,true))
assert(gm.Format(near,{})==".gdecor near")
assert(gm.Format(near,{"100"})==".gdecor near 100")
assert(not gm.Validate(transfer, {decorId="42"}))
assert(not gm.Validate(transfer, {decorId="42",recipientGuid="81",confirmation="yes"}))
assert(gm.Format(transfer, {"42","81"})==".gdecor transfer 42 81")
local large="9007199254740993"
assert(gm.Format(transfer,{large,"81","confirm"})==".gdecor transfer "..large.." 81 confirm")
assert(#commands==0)
""")

    def test_world_panel_waits_for_confirmed_activation(self):
        self.run_plot(r"""
local buttons, shellVisible = {}, true
local function ignored() end
local function widget()
    return {
        SetPoint=ignored, SetJustifyH=ignored, SetText=ignored, SetAllPoints=ignored,
        Hide=ignored, ClearAllPoints=ignored, RegisterEvent=ignored,
        SetScript=function(self,name,fn) self[name]=fn end,
        SetEnabled=function(self,value) self.enabled=value end,
        IsVisible=function() return true end,
    }
end
lib.Widgets={CreateSection=widget, CreateLabel=widget, CreateButton=function(_,opts)
    local button=widget()
    button.click=opts.onClick
    buttons[opts.text]=button
    return button
end}
ns._shell={IsShown=function() return shellVisible end, Hide=function() shellVisible=false end}
local makeFrame=CreateFrame
CreateFrame=widget
aura=nil
local frame=worldObjects.init({})
CreateFrame=makeFrame
local button=assert(buttons["Редактор декора"])
assert(button.enabled==false)
aura={}
frame:OnEvent("UNIT_AURA","player")
assert(button.enabled and activations==0)
button.click()
assert(activations==1 and shellVisible)
fire("HOUSE_EDITOR_MODE_CHANGED",1)
assert(not shellVisible and #commands==0)
""")

    def test_world_plot_checks_native_ownership_and_mode(self):
        self.run_plot(r"""
plot("status")
assert(table.concat(output):find("Свой дом или участок - да", 1, true))
plot("help")
plot("editor extra")
for _,housing in ipairs({2640,2735,2736,2783,5001}) do map=housing; plot("") end
map=0
inHouse=true; plot(""); inHouse=false
instance=true; plot(""); instance=false
map=2736; plot(""); map=0
combat=true; plot(""); combat=false
aura=nil; plot(""); aura={}
owned=false; plot(""); owned=true
ready=false; plot(""); ready=true
availability=50; plot(""); availability=0
assert(activations == 0 and not next(events))
plot("editor")
plot("")
assert(activations == 1 and request == 0)
fire("HOUSE_EDITOR_MODE_CHANGE_FAILURE", 50)
assert(not next(events) and output[#output]:find("50"))
plot("")
timeout()
assert(not next(events) and output[#output]:find("/nnplot status"))
assert(#commands == 0 and request == 0)
""")

    def test_world_plot_opens_in_place_without_requesting_transfer(self):
        self.run_plot(r"""
neighborhood=false
owned=false
C_Housing.IsInsidePlot=function() return false end
plot("status"); plot("off"); plot("help")
plot(""); plot("editor")
assert(activations==0 and #commands==0 and not next(events))
local text=table.concat(output)
assert(text:find(".gdecor edit",1,true) and not text:find("после загрузки",1,true))
assert(not text:find("переход",1,true))
-- A neighborhood flag is diagnostic. Ownership and the native mode are authoritative.
owned=true
C_Housing.IsInsidePlot=function() return true end
for i,continent in ipairs({0, 1, 530}) do
    map=continent
    instance=i>1
    instanceType=instance and "neighborhood" or "none"
    neighborhood=instance
    plot("status")
    assert(activations==i-1)
    plot("")
    assert(activations==i and #commands==0)
    fire("HOUSE_EDITOR_MODE_CHANGED",1)
    plot("off")
    assert(closed==i and not next(events) and #commands==0)
end
for _,housing in ipairs({2640,2735,2736,2783,5001}) do map=housing; plot("") end
map=0; instanceType="party"; plot("")
assert(activations==3 and #commands==0)
""")

    def test_world_plot_quota_overlays_only_its_storage_and_restores_native_text(self):
        self.run_plot(r"""
map, instance, instanceType = 6063, true, "neighborhood"
local all, market, layout, cycle = true, false, false, {}
local label = {text="29 / 5000", GetText=function(self) return self.text end,
    SetText=function(self, text) self.text=text end,
    HookScript=function(self,event,callback) self[event]=callback end}
local panel = {OptionsContainer={CategoryTotal=label},
    Categories={IsAllCategoryFocused=function() return all end},
    IsInLayoutMode=function() return layout end, IsInMarketTab=function() return market end,
    UpdateCategoryTotal=function() label:SetText(all and "30 / 5000" or "12") end}
HouseEditorFrame={StoragePanel=panel}
hooksecurefunc=function(obj, key, callback)
    assert(obj==panel and key=="UpdateCategoryTotal")
    local original=obj[key]
    obj[key]=function(self) original(self); callback(self) end
end
local after=C_Timer.After
C_Timer.After=function(delay, fn)
    if delay==10 then after(delay,fn) else cycle[#cycle+1]=fn end
end
local function flush()
    local todo=cycle
    cycle={}
    for _,fn in ipairs(todo) do fn() end
end
local function receive(data, sender, channel)
    receiveQuota("NN_WPLOT",data,channel or "WHISPER",sender or "Tester")
end
receive("1|3|0|6063|2|500")
flush()
assert(label.text=="29 / 5000")
plot("")
fire("HOUSE_EDITOR_MODE_CHANGED",1)
flush()
assert(label.text=="Карта 2 / 500")
local lines, owner = {}, nil
GameTooltip = {
    SetOwner=function(_, target) assert(target==label); owner=target end,
    IsOwned=function(_, target) return owner==target end,
    Hide=function() owner=nil end,
    SetText=function(_, text) lines={text} end,
    AddLine=function(_, text) lines[#lines+1]=text end,
    Show=function() end,
}
local function tooltip()
    lines={}
    label:OnEnter()
    return table.concat(lines, " ")
end
receive("5|3|personal|37|0")
flush()
assert(label.text=="Карта 2 / 500" and tooltip():find("Свободно 37",1,true))
receive("5|3|personal|36|0")
flush()
assert(table.concat(lines," "):find("Свободно 36",1,true))
receive("5|3|service|0|0")
flush()
assert(table.concat(lines," "):find("Служебная библиотека ГМ",1,true))
assert(not table.concat(lines," "):find("Декор всех персонажей аккаунта",1,true))
receive("5|3|denied|0|0")
flush()
assert(label.text=="29 / 5000" and not owner and tooltip()=="")
receive("5|3|personal|36|0")
flush()
assert(label.text=="Карта 2 / 500" and tooltip():find("Свободно 36",1,true))
receive("1|4|1|6062|9|500")
receive("1|3|0|6063|9|500","Other")
receive("1|3|0|6063|9|500","Tester","GUILD")
receive("1|3|0|6063|-1|500")
receive("1|3|0|6063|9|500|extra")
local hidden={}
issecretvalue=function(value) return rawequal(value,hidden) end
receive(hidden)
flush()
assert(label.text=="Карта 2 / 500")
receive("1|3|0|6063|3|500")
receive("1|3|0|6063|4|500")
assert(#cycle==1)
flush()
assert(label.text=="Карта 4 / 500")
plot("status")
assert(table.concat(output):find("4 / 500",1,true))
all=false; panel:UpdateCategoryTotal(); flush(); assert(label.text=="12" and not owner and tooltip()=="")
all=true; market=true; panel:UpdateCategoryTotal(); flush(); assert(label.text=="30 / 5000")
market=false; layout=true; panel:UpdateCategoryTotal(); flush(); assert(label.text=="30 / 5000")
layout=false; panel:UpdateCategoryTotal(); flush(); assert(label.text=="Карта 4 / 500")
receive("1|0|0|0|0|0"); flush(); assert(label.text=="30 / 5000" and tooltip()=="")
receive("1|4|0|6063|0|500"); flush(); assert(label.text=="Карта 0 / 500")
receive("1|4|0|6063|1|500")
plot("off"); flush()
assert(label.text=="30 / 5000" and closed==1)
map, inHouse=2783,true
panel:UpdateCategoryTotal(); flush(); assert(label.text=="30 / 5000")
assert(#commands==0)
""")

    def run_plot_group(self, checks):
        self.run_plot(r"""
map, instance, instanceType = 6063, true, "neighborhood"
local function receive(data, sender, channel)
    receiveQuota("NN_WPLOT",data,channel or "WHISPER",sender or "Tester")
end
local function open()
    plot("")
    active = 1
    fire("HOUSE_EDITOR_MODE_CHANGED", active)
end
local function expect(action, command)
    local sent = #commands
    plot(action)
    if command then
        assert(#commands == sent+1 and commands[#commands] == ".gdecor "..command,
            action.." sent "..tostring(commands[#commands]))
    else
        assert(#commands == sent, "unexpected command for "..action)
    end
end
local count = "1|9|0|6063|3|500"
local enabled = "2|9|0|6063|1"
""" + checks)

    def test_plot_stock_requires_current_session_and_valid_self_whisper(self):
        self.run_plot_group(r"""
local function status()
    local first = #output+1
    plot("status")
    return table.concat(output, " ", first)
end
local serial = "18446744073709551614"
local prefix = "5|"..serial.."|"
local stock = prefix.."personal|37|0"
receive(stock)
receive("1|"..serial.."|0|6063|3|500")
assert(not status():find("Свободно 37",1,true))
receive(stock)
local text = status()
assert(text:find("Личный склад Battle.net",1,true) and text:find("Свободно 37",1,true))
assert(text:find("Предметы аккаунта на карте 0 - 3 / 500",1,true))
local hidden = {}
issecretvalue = function(value) return rawequal(value,hidden) end
receive(hidden)
receive(prefix.."denied|0|0","Other")
receive(prefix.."denied|0|0","Tester","GUILD")
assert(status():find("Свободно 37",1,true))
for _,bad in ipairs({"5|18446744073709551613|denied|0|0","5|18446744073709551615|denied|0|0",
        prefix.."unknown|1|0",prefix.."personal|-1|0",prefix.."personal|3.5|0",
        prefix.."personal|02|0",prefix.."personal|4294967296|0",
        prefix.."personal|2|2",prefix.."personal|2|1|extra"}) do
    receive(bad)
    assert(status():find("Свободно 37",1,true),bad)
end
receive("1|"..serial.."|0|6063|4|500")
assert(status():find("Свободно 37",1,true))
map=1
receive(prefix.."denied|0|0")
assert(not status():find("Свободно 37",1,true))
receive("1|"..serial.."|1|6062|4|500")
assert(not status():find("Свободно 37",1,true))
receive(stock)
assert(status():find("Свободно 37",1,true))
map=6062
assert(status():find("Свободно 37",1,true))
receive("1|18446744073709551615|1|6062|4|500")
receive(stock)
assert(not status():find("Свободно 37",1,true))
assert(activations==0 and #commands==0)
""")

    def test_plot_stock_denial_prevents_activation_and_service_has_its_own_label(self):
        self.run_plot_group(r"""
receive(count)
receive("5|9|denied|0|0")
plot("")
assert(activations==0 and not next(events) and output[#output]:find("Склад недоступен",1,true))
plot("status")
assert(not table.concat(output," "):find("3 / 500",1,true))
receive("1|0|0|0|0|0")
receive(count)
local first = #output+1
plot("status")
assert(not table.concat(output," ",first):find("Склад недоступен",1,true))
receive("5|9|service|0|0")
open()
assert(activations==1)
local text = table.concat(output," ",first)
assert(text:find("Служебная библиотека ГМ",1,true))
assert(not text:find("Личный склад",1,true) and not text:find("Свободных экземпляров нет",1,true))
first = #output+1
plot("help")
assert(not table.concat(output," ",first):find("/nnplot stock",1,true))
assert(#commands==0 and request==0)
""")

    def test_plot_stock_denied_during_activation_cancels_only_our_request(self):
        self.run_plot_group(r"""
receive(count)
local opened = 0
for _,event in ipairs({"HOUSE_EDITOR_MODE_CHANGED","HOUSE_EDITOR_MODE_CHANGE_FAILURE"}) do
    receive("5|9|personal|1|0")
    P.OpenWorldEditor(function() opened=opened+1 end)
    receive("5|9|denied|0|0")
    assert(output[#output]:find("Склад недоступен",1,true) and output[#output]:find(".gm off",1,true))
    fire(event, event=="HOUSE_EDITOR_MODE_CHANGED" and 1 or 52)
    assert(not next(events) and closed==1 and opened==0)
end
assert(activations==2 and #commands==0)
""")

    def test_plot_stock_late_update_and_failure_show_current_server_balance(self):
        self.run_plot_group(r"""
HousingResultToErrorText={[53]="Слишком далеко"}
receive(count)
open()
receive("5|9|personal|2|1")
local first = #output+1
plot("help")
assert(table.concat(output," ",first):find("Дождитесь подтверждения сервера",1,true))
first = #output+1
fire("HOUSING_DECOR_PLACE_FAILURE",53)
local text = table.concat(output," ",first)
assert(text:find("Слишком далеко (53)",1,true) and text:find("Дождитесь подтверждения сервера",1,true))
receive("5|9|personal|0|0")
first = #output+1
plot("status")
text = table.concat(output," ",first)
assert(text:find("Слишком далеко (53)",1,true) and text:find("Свободных экземпляров нет",1,true))
assert(not text:find("Дождитесь подтверждения сервера",1,true))
receive("5|9|service|0|0")
first = #output+1
plot("status")
text = table.concat(output," ",first)
assert(text:find("Служебная библиотека ГМ",1,true) and not text:find("Слишком далеко",1,true))
assert(text:find("Служебные размещения на карте 0 - 3 / 500",1,true) and not text:find("Предметы аккаунта",1,true))
assert(activations==1 and #commands==0 and request==0)
""")

    def test_plot_permanent_go_service_can_cancel_but_not_start_during_editing(self):
        self.run_plot_group(r"""
local service = "5|9|service|0|0"
local edit = "editgo 18446744073709551615"
local function check(allowed)
    expect(edit, allowed and edit)
    expect("endgo", allowed and "endgo")
end
local function help(allowed)
    local first = #output+1
    plot("help")
    local text = table.concat(output," ",first)
    assert((text:find("/nnplot editgo",1,true)~=nil)==allowed)
    assert((text:find("/nnplot endgo",1,true)~=nil)==allowed)
end
receive(count)
check(false)
receive("5|9|personal|1|0")
help(false)
check(false)
receive(service)
help(true)
for _,bad in ipairs({"editgo","editgo 0","editgo 01","editgo -1","editgo 1e5","editgo 4.5",
        "editgo 18446744073709551616","editgo 1 2","editgo 1\n.worldsettings","endgo 42"}) do
    expect(bad)
end
check(true)
receive("5|9|service|0|1")
check(false)
receive(service)
combat=true; check(false); combat=false
owned=false; check(false); owned=true
plot("")
expect(edit)
expect("endgo","endgo")
active=1
fire("HOUSE_EDITOR_MODE_CHANGED",active)
expect(edit)
expect("endgo","endgo")
assert(closed==0 and active==1)
plot("off")
check(true)
receive("5|9|denied|0|0")
help(false)
check(false)
receive("1|10|0|6063|3|500")
receive(service)
check(false)
assert(activations==1 and closed==1 and request==0)
""")

    def test_plot_add_duplicate_and_convert_require_idle_current_plot(self):
        self.run_plot_group(r"""
local function check(mode)
    for _,action in ipairs({"add 123","duplicate 42 17","convert 42 go 7","convert 42 decor 8","fromgo 50004903"}) do
        expect(action,mode and action)
    end
    expect("add 123 99",mode=="personal" and "add 123 99")
end
receive(count)
check(false)
receive("5|9|denied|0|0")
check(false)
for _,mode in ipairs({"personal","service"}) do
    local shelf="5|9|"..mode.."|2|"
    receive(shelf.."1")
    check(false)
    receive(shelf.."0")
    check(mode)
    combat=true; check(false); combat=false
    owned=false; check(false); owned=true
    aura=nil; check(false); aura={}
    map=1; check(false); map=6063
    active=2; check(false); active=0
    plot("")
    check(false)
    active=1
    fire("HOUSE_EDITOR_MODE_CHANGED",active)
    check(false)
    plot("off")
    check(mode)
    expect("near 15","near 15")
end
receive("1|10|0|6063|3|500")
receive("5|9|personal|2|0")
check(false)
assert(activations==2 and closed==2 and request==0)
""")

    def test_plot_exchange_groups_is_explicit_and_needs_enabled_idle_plot(self):
        self.run_plot_group(r"""
receive(count)
local guid, id = "18446744073709551615", "140737488355327"
local function check(allowed)
    for _,action in ipairs({"convert "..id.." go "..guid.." group", "convert 42 decor 8 group",
            "fromgo "..guid.." group"}) do
        expect(action, allowed and action)
    end
end
receive("5|9|personal|2|0")
check(false)
receive(enabled)
for _,mode in ipairs({"personal","service"}) do
    local shelf="5|9|"..mode.."|2|"
    receive(shelf.."0")
    check(true)
    expect("FROMGO  50004903   GROUP", "fromgo 50004903 group")
    combat=true; check(false); combat=false
    active=2; check(false); active=0
    for _,bad in ipairs({"convert 1 go 8group","convert 42 decor 0 group","convert 42 go 8 group group",
            "fromgo 50004903 group extra","fromgo 18446744073709551616 group","fromgo 0 group",
            "fromgo 1 group\n.gdecor add 1","editgo 1 group","duplicate 1 1 group","return 1 2 group"}) do
        expect(bad)
    end
    receive(shelf.."1")
    check(false)
end
receive("5|9|denied|0|0")
check(false)
receive("5|9|service|0|0")
receive("2|9|0|6063|0")
check(false)
expect("fromgo 50004903","fromgo 50004903")
""")

    def test_plot_blueprint_links_open_only_the_requested_form_and_never_confirm(self):
        self.run_plot_group(r"""
receive(count)
receive(enabled)
receive("5|9|personal|4|0")
local opened = {}
ns.Properties.OpenGroupTools = function(kind,id,revision,key)
    opened[#opened+1] = {kind,id,revision,key}
end
local sent=#commands
clickPlotLink("layout:27")
assert(#opened==0)
receive("7|9|1")
for pass=1,2 do
    if pass==2 then
        assert(loadfile(ROOT.."/Addons/NobleNextGM/GM/ChatActions/Registry.lua"))("NobleNextGM",ns)
    end
    opened={}
    clickPlotLink("layout:27","RightButton")
    clickPlotLink("layout:27:77")
    clickPlotLink("gotools:41:77")
    clickPlotLink("confirm:77")
    assert(#opened==0)
    clickPlotLink("layout:27")
    clickPlotLink("tools:42:9007199254740993")
    clickPlotLink("gotools:18446744073709551615")
    assert(#opened==3 and opened[1][4]=="D27" and opened[1][2]==nil)
    assert(opened[2][1]=="decor" and opened[2][2]=="42" and opened[2][3]=="9007199254740993")
    assert(opened[3][1]=="go" and opened[3][2]=="18446744073709551615")
end
receive("7|9|0")
clickPlotLink("layout:27")
assert(#opened==3 and #commands==sent)
""")

    def test_service_store_requires_current_revision_and_confirmation(self):
        self.run_plot_group(r"""
receive(count)
receive(enabled)
local popup
StaticPopupDialogs={}
function StaticPopup_Show(key,text,_,token)
    assert(key=="NOBLENEXT_PLOT_ACTION" and not popup)
    assert(text:find("без возврата",1,true))
    popup={dialog=StaticPopupDialogs[key],token=token,text=text}
end
local sent=#commands
receive("5|9|personal|1|0")
clickPlotLink("store:42:1")
assert(not popup)
receive("5|9|service|0|0")
clickPlotLink("store:42")
clickPlotLink("store:42:0")
clickPlotLink("store:42:1","RightButton")
assert(not popup)
clickPlotLink("store:42:1")
assert(popup and #commands==sent)
receive("5|9|personal|1|0")
popup.dialog.OnAccept(nil,popup.token)
assert(#commands==sent)
popup=nil
receive("5|9|service|0|0")
ns.Properties.WorldDecorCommand("store 42 9007199254740993")
assert(popup and #commands==sent)
popup.dialog.OnAccept(nil,popup.token)
popup.dialog.OnAccept(nil,popup.token)
assert(#commands==sent+1 and commands[#commands]==".gdecor store 42 9007199254740993")
""")

    def test_plot_group_links_confirm_whole_group_and_recheck_after_click(self):
        self.run_plot_group(r"""
receive(count)
receive(enabled)
receive("5|9|service|0|0")
local popup
StaticPopupDialogs={}
function StaticPopup_Show(key,text,_,token)
    assert(key=="NOBLENEXT_PLOT_ACTION" and not popup)
    assert(text:find("всю группу",1,true) and not text:find("Несовпадающая подпись",1,true))
    popup={dialog=StaticPopupDialogs[key],token=token,text=text}
end
local function pending(payload)
    local sent=#commands
    clickPlotLink(payload,"RightButton")
    assert(not popup)
    clickPlotLink(payload)
    assert(popup and #commands==sent,payload)
    local req=popup
    popup=nil
    return req
end
local function confirm(payload,command)
    local req=pending(payload)
    assert(req.text:find(".gdecor "..command,1,true))
    if not command:find(" go ",1,true) then assert(req.text:find("удал",1,true)) end
    local sent=#commands
    req.dialog.OnAccept(nil,req.token)
    req.dialog.OnAccept(nil,req.token)
    assert(#commands==sent+1 and commands[#commands]==".gdecor "..command)
end
for pass=1,2 do
    if pass==2 then
        assert(loadfile(ROOT.."/Addons/NobleNextGM/GM/ChatActions/Registry.lua"))("NobleNextGM",ns)
    end
    confirm("convertgogroup:42:9007199254740993","convert 42 go 9007199254740993 group")
    confirm("convertdecorgroup:42:8","convert 42 decor 8 group")
    confirm("fromgogroup:18446744073709551615","fromgo 18446744073709551615 group")
    for _,bad in ipairs({"convertgogroup:42","convertdecorgroup:1:0","fromgogroup:1:2",
            "fromgogroup:0","fromgogroup:1|h","fromgogroup:18446744073709551616","addgroup:23"}) do
        clickPlotLink(bad)
        assert(not popup,bad)
    end
end
local req=pending("fromgogroup:42")
receive("5|9|personal|1|0")
req.dialog.OnAccept(nil,req.token)
req=pending("convertgogroup:42:7")
receive("2|9|0|6063|0")
req.dialog.OnAccept(nil,req.token)
receive(enabled)
assert(ns.Properties.WorldDecorCommand("fromgo 42 group",true))
assert(popup and popup.text:find(".gdecor fromgo 42 group",1,true))
popup.dialog.OnCancel(nil,popup.token)
popup.dialog.OnAccept(nil,popup.token)
assert(#commands==6 and request==0 and activations==0)
""")

    def test_plot_fromgo_rejects_bad_spawn_ids_and_keeps_uint64_as_text(self):
        self.run_plot_group(r"""
receive(count)
for _,mode in ipairs({"service","personal"}) do
    receive("5|9|"..mode.."|0|0")
    for _,bad in ipairs({"","0","01","-1","1.5","1e3","18446744073709551616",
            "50004903 9","50004903\n.gdecor add 6","50004903|h"}) do
        expect("fromgo "..bad)
    end
    expect("FROMGO  18446744073709551615", "fromgo 18446744073709551615")
end
assert(#commands==2 and request==0 and activations==0)
""")

    def test_plot_add_and_duplicate_preserve_exact_ids_and_reject_bad_arguments(self):
        self.run_plot_group(r"""
receive(count)
receive("5|9|personal|2|0")
local entry,id,large="4294967295","140737488355327","18446744073709551615"
expect("add "..entry,"add "..entry)
expect("add "..entry.." "..large,"add "..entry.." "..large)
expect("duplicate "..id.." "..large,"duplicate "..id.." "..large)
for _,bad in ipairs({"add","add 4294967296","add 1 2 3","add 1 2\n.gdecor add 1",
        "duplicate","duplicate 42","duplicate 42 1 2","duplicate 140737488355328 1",
        "duplicate 42 1\n.gdecor duplicate 42 1"}) do
    expect(bad)
end
for _,bad in ipairs({"0","01","-1","1.5","1e3","18446744073709551616"}) do
    expect("add "..bad)
    expect("add 1 "..bad)
    expect("duplicate "..bad.." 1")
    expect("duplicate 1 "..bad)
end
assert(#commands==3 and request==0 and activations==0)
""")

    def test_plot_help_topics_explain_actions_locally_without_running_them(self):
        self.run_plot_group(r"""
receive(count)
receive("5|9|personal|0|0")
local function help(topic)
    local first=#output+1
    plot("help "..topic)
    return table.concat(output," ",first)
end
local all=help("")
for _,topic in ipairs({"add","duplicate","convert","fromgo","return","bring"}) do
    local syntax="/nnplot "..topic.." "
    assert(all:find(syntax,1,true),topic)
    local text=help(topic)
    assert(text:find(syntax,1,true) and text~=all,topic)
end
assert(help("convert"):find("цвет",1,true))
assert(help("convert"):find("GUID",1,true))
assert(help("convert"):find(".gobject add",1,true))
assert(help("convert"):find("convert 42 go 7 group",1,true) and help("convert"):find("3012",1,true))
assert(help("fromgo"):find("fromgo 50004903 group",1,true) and help("fromgo"):find("3017",1,true))
assert(help("fromgo"):find(".gobject delete",1,true))
assert(help("fromgo"):find(".gobject target",1,true))
assert(help("fromgo"):find(".gm off",1,true) and help("fromgo"):find(".gm on",1,true))
assert(not all:find("без постоянного спавна",1,true))
assert(help("duplicate"):find("ревизи",1,true))
for _,topic in ipairs({"unknown","duplicate 42 17","add 123","add\n.gdecor add 123"}) do
    help(topic)
end
assert(#commands==0 and activations==0 and request==0)
""")

    def test_plot_return_and_bring_require_current_idle_personal_plot(self):
        self.run_plot_group(r"""
local personal = "5|9|personal|0|0"
local function check(allowed)
    for _,action in ipairs({"return 42 9","bring 42 10"}) do
        expect(action, allowed and action)
    end
end
receive(count)
check(false)
receive(personal)
check(true)
for _,mode in ipairs({"personal|1|1","service|0|0","denied|0|0"}) do
    receive("5|9|"..mode)
    check(false)
    if mode=="service|0|0" then assert(output[#output]:find(".gm off",1,true)) end
end
receive(personal)
combat=true; check(false); combat=false
owned=false; check(false); owned=true
aura=nil; check(false); aura={}
map=1; check(false); map=6063
active=2; check(false); active=0
plot("")
check(false)
active=1
fire("HOUSE_EDITOR_MODE_CHANGED",active)
check(false)
plot("off")
check(true)
expect("near","near")
expect("near 100","near 100")
expect("near 101")
receive("1|10|0|6063|3|500")
receive(personal)
check(false)
expect("near 10")
receive("5|10|personal|1|0")
check(true)
receive("1|0|0|0|0|0")
check(false)
assert(activations==1 and closed==1 and request==0)
""")

    def test_plot_collection_help_and_exact_placement_and_revision_bounds(self):
        self.run_plot_group(r"""
local function help(mode)
    local first = #output+1
    plot("help")
    local text = table.concat(output," ",first)
    for _,verb in ipairs({"convert","add","duplicate","fromgo","return","bring"}) do
        local shared=verb=="convert" or verb=="fromgo" or verb=="add" or verb=="duplicate"
        local available=mode=="personal" or (mode=="service" and shared)
        assert((text:find("/nnplot "..verb.." ",1,true)~=nil)==available,verb)
    end
    if mode=="personal" then
        for _,hint in ipairs({"/nnplot info","/nnplot near","/nnplot off","цвет",
                "convert <ID> <go|decor> <ревизия>","return <ID> <ревизия>","bring <ID> <ревизия>"}) do
            assert(text:find(hint,1,true),hint)
        end
    end
end
receive(count)
help(nil)
receive("5|9|service|0|0")
help("service")
receive("5|9|denied|0|0")
help("denied")
receive("5|9|personal|1|0")
help("personal")
for _,bad in ipairs({"convert","convert 42 go","convert 42 9 go","convert 42 npc 9",
        "convert 140737488355328 go 1","return 140737488355328 1","bring 140737488355328 1",
        "convert 42 go 9 extra","convert 42 9","bring 42","return 42 1 2","bring 42 1\n.worldsettings"}) do
    expect(bad)
end
for _,bad in ipairs({"0","01","-1","1.5","1e3","18446744073709551616"}) do
    expect("convert "..bad.." go 7")
    expect("convert 42 decor "..bad)
    expect("bring "..bad.." 7")
    expect("return 42 "..bad)
end
local id, rev = "140737488355327", "18446744073709551615"
local first = #output+1
expect("convert "..id.." go "..rev, "convert "..id.." go "..rev)
assert(table.concat(output," ",first):find("цвет",1,true))
expect("return "..id.." "..rev, "return "..id.." "..rev)
expect("bring "..id.." "..rev, "bring "..id.." "..rev)
assert(#commands==3 and request==0 and activations==0)
""")

    def test_plot_help_and_inspection_do_not_need_an_active_editor(self):
        self.run_plot_group(r"""
aura, owned, ready = nil, false, false
plot("help")
local help = table.concat(output, "\n")
for _, text in ipairs({"/nnplot target", "/nnplot info <ID>", "/nnplot stock [entry] [страница]",
        "/nnplot stock 0 2", "/nnplot support", "/collection", "ПКМ", "Переместить",
        ".gdecor", "/nnplot off"}) do
    assert(help:find(text, 1, true), text)
end
assert(#commands == 0)
expect("  TARGET  ", "target")
expect("info 42", "info 42")
expect("match 536082", "match 536082")
expect("info 18446744073709551615", "info 18446744073709551615")
expect("stock", "stock")
expect("stock 0", "stock 0")
expect("stock 0   2", "stock 0 2")
expect("stock 27973 1", "stock 27973 1")
expect("stock 4294967295", "stock 4294967295")
assert(activations == 0 and closed == 0 and request == 0 and not next(events))
""")

    def test_plot_inspection_rejects_bad_arguments_and_secret_input(self):
        self.run_plot_group(r"""
for _, bad in ipairs({"target 1", "target\n.gdecor edit", "info", "info 0", "info -1",
        "info 18446744073709551616", "info 1e5", "info 42 17", "stock -1", "stock 1.5",
        "match 0", "match", "match 42 17", "match 4294967296",
        "stock 4294967296", "stock 1 0", "stock 0 4294967296", "stock 1 2 3",
        "stock 0\n.gdecor store 1", "stock 0|Hitem:42|h", "move 42", "store 42"}) do
    expect(bad)
end
local hidden = setmetatable({}, {__index=function() error("secret argument") end})
issecretvalue = function(value) return rawequal(value, hidden) end
local before = #output
plot(hidden)
assert(#output == before and #commands == 0 and activations == 0)
""")

    def test_plot_group_capability_belongs_to_one_plot_session(self):
        self.run_plot_group(r"""
expect("near")
receive(enabled)
receive(count)
open()
expect("near", "near")
expect("near 100", "near 100")
expect("group 42")
receive(enabled, "Other")
receive(enabled, "Tester", "GUILD")
for _, bad in ipairs({"2|8|0|6063|1", "2|10|0|6063|1", "2|9|1|6063|1",
        "2|9|0|6062|1", "2|9|0|6063|2", enabled.."|extra"}) do receive(bad) end
expect("attach 42 17")
expect("detach 42")
receive(enabled)
expect("group 42", "group 42")
receive("1|9|0|6063|4|500")
expect("attach 42 17", "attach 42 17")
receive("2|9|0|6063|0")
expect("detach 42")
receive(enabled)
expect("detach 42", "detach 42")
receive("1|10|0|6063|4|500")
receive(enabled)
expect("group 42")
receive("2|10|0|6063|1")
expect("group 42", "group 42")
receive("1|0|0|0|0|0")
receive("2|10|0|6063|1")
expect("group 42")
""")

    def test_plot_group_arguments_and_context_are_rechecked_before_send(self):
        self.run_plot_group(r"""
receive(count)
receive(enabled)
expect("group 42")
open()
local max = "140737488355327"
expect("attach "..max.." 1", "attach "..max.." 1")
for _, bad in ipairs({"near 0", "near 101", "near 1e1", "group 0", "group -1",
        "group 1 2", "detach 140737488355328", "detach 1.5", "attach 1", "attach 2 0",
        "attach 2 2", "attach 1 2 3", "attach 2 3\n.go xyz", "detach42", "attach1 2"}) do expect(bad) end
combat=true; expect("attach 1 2"); combat=false
owned=false; expect("detach 1"); owned=true
map=1; expect("group 1"); map=6063
expect("group 1", "group 1")
plot("off")
expect("attach 1 2")
assert(request == 0 and not next(events))
""")

    def test_plot_selection_never_adds_controls_or_modifier_hints(self):
        self.run_plot_group(r"""
local selected = {decorGUID="Housing-1-1-4711-6FFF00000000002A", decorID=4711}
C_HousingDecor.GetSelectedDecorInfo = function() return selected end
GetModifiedClick = function(key) if key == "HOUSINGINVERTINCLUDECHILDREN" then return "SHIFT" end end
local function noControl() error("Unexpected grouping panel or button") end
ns.NNL = {Widgets={CreateSection=noControl, CreateButton=noControl}}
HouseEditorFrame, HousingControlsFrame = {}, {}
local after = C_Timer.After
C_Timer.After = function(delay, fn) if delay == 0 then fn() else after(delay, fn) end end
-- Exercise both orders of the mode change and capability response.
for _, capabilityFirst in ipairs({true, false}) do
    receive(count)
    open()
    local start = #output
    if capabilityFirst then receive(enabled) end
    fire("HOUSING_BASIC_MODE_SELECTED_TARGET_CHANGED", true, 1, false)
    active = Enum.HouseEditorMode.ExpertDecor
    fire("HOUSE_EDITOR_MODE_CHANGED", active)
    if not capabilityFirst then receive(enabled) end
    fire("HOUSING_EXPERT_MODE_SELECTED_TARGET_CHANGED", true, 1)
    fire("HOUSING_EXPERT_MODE_PLACEMENT_FLAGS_UPDATED", 1, 0)
    assert(#output == start, "Unexpected grouping hint on selection or mode change")
    assert(#commands == 0)
    plot("off")
    receive("1|0|0|0|0|0")
end
""")

    def test_plot_group_commands_use_selected_placement_and_forget_old_support(self):
        self.run_plot_group(r"""
local selected
local parent = "Housing-1-1-4711-6FFF00000000002A"
local child = "Housing-1-1-4711-6FFF01000000002A"
local basic = "HOUSING_BASIC_MODE_SELECTED_TARGET_CHANGED"
local expert = "HOUSING_EXPERT_MODE_SELECTED_TARGET_CHANGED"
C_HousingDecor.GetSelectedDecorInfo = function() return selected end
local function choose(guid, preview)
    selected = {decorGUID=guid, decorID=4711}
    fire(basic, true, 1, preview or false)
end
receive(count)
open()
choose(parent)
expect("group")
receive(enabled)
local firstMessage = #output + 1
expect("help")
expect("support")
local help = table.concat(output, " ", firstMessage)
assert(not help:find("«Опора»", 1, true) and not help:find("«Привязать»", 1, true),
    "Help or support selection still directs players to removed buttons")
expect("attach") -- Attaching an object to itself is invalid.
active = Enum.HouseEditorMode.ExpertDecor
fire("HOUSE_EDITOR_MODE_CHANGED", active)
selected = {decorGUID=child, decorID=4711}
fire(expert, true, 1)
local start = #output
expect("status")
assert(table.concat(output, " ", start+1):find("1099511627818", 1, true))
expect("group", "group "..child)
expect("attach", "attach "..child.." "..parent)
expect("detach", "detach "..child)
active = Enum.HouseEditorMode.BasicDecor
fire("HOUSE_EDITOR_MODE_CHANGED", active)
choose(child, true)
expect("detach")
choose("Housing-1-1-4711-6FFE00000000002A")
expect("group")
local hidden = setmetatable({}, {__tostring=function() error("secret GUID") end})
issecretvalue = function(value) return rawequal(value,hidden) end
choose(hidden)
expect("attach")
choose(child)
fire(basic, false, 0, false)
expect("group")
choose(child)
receive("1|10|0|6063|3|500")
receive("2|10|0|6063|1")
expect("attach")
choose(parent)
expect("support")
choose(child)
expect("attach", "attach "..child.." "..parent)
fire("HOUSING_DECOR_REMOVED", parent)
expect("attach")
fire("HOUSE_EDITOR_MODE_CHANGED", 3)
expect("detach")
plot("off")
expect("group")
""")

    def test_world_plot_direct_ownership_and_native_neighborhood_signal(self):
        self.run_plot(r"""
owned=false
neighborhood=true
instance, instanceType=true, "neighborhood"
C_Housing.IsInsideOwnedPlot=function() return true end
C_Housing.GetCurrentHouseInfo=function()
    return {houseGUID="House-42", plotID=46, neighborhoodGUID="N-46"}
end
C_Housing.GetCurrentNeighborhoodGUID=function() return "N-current" end
plot("status")
local status=table.concat(output)
assert(status:find("neighborhood") and status:find("House-42",1,true) and status:find("N-46",1,true))
assert(status:find("Текущий район - N-current",1,true))
assert(status:find("ID участка - 46",1,true) and status:find("Свой участок - да",1,true))
assert(status:find("Свой дом или участок - нет",1,true))
for _,housing in ipairs({2640,2735,2736,2783,5001}) do map=housing; plot("") end
map=0; instanceType="party"; plot(""); instanceType="neighborhood"
ready=false; plot(""); ready=true
availability=50; plot(""); availability=0
assert(activations==0 and not next(events))
plot("")
assert(activations==1)
fire("HOUSE_EDITOR_MODE_CHANGED",1)
assert(events.UNIT_AURA)
plot("off")
assert(closed==1 and not next(events))
map=1
plot("")
assert(activations==2 and #commands==0)
fire("HOUSE_EDITOR_MODE_CHANGED",1)
plot("off")
assert(closed==2 and not next(events))
instance, instanceType=false, "none"
owned=true
C_Housing.IsInsideOwnedPlot=function() return false end
plot("")
assert(activations==3 and #commands==0)
""")

    def test_world_plot_status_does_not_authorize_cached_or_secret_house(self):
        self.run_plot(r"""
owned=false
C_Housing.IsInsidePlot=function() return false end
C_Housing.IsInsideOwnedPlot=function() return false end
C_Housing.GetCurrentHouseInfo=function() return {houseGUID="House-42", plotID=0} end
plot("status")
plot("")
local status=table.concat(output)
assert(status:find("ID участка - 0",1,true) and status:find("House-42",1,true))
assert(status:find("не видит границы",1,true) and not status:find("заново включите",1,true))
local hidden=setmetatable({}, {__tostring=function() error("secret read") end})
issecretvalue=function(value) return rawequal(value,hidden) end
C_Housing.GetCurrentHouseInfo=function() return {houseGUID=hidden, plotID=hidden, neighborhoodGUID=hidden} end
C_Housing.GetCurrentNeighborhoodGUID=function() return hidden end
C_Housing.IsInsidePlot=function() return true end
C_Housing.IsInsideOwnedPlot=function() return hidden end
plot("status")
plot("")
assert(output[#output]:find("не подтвердил владение",1,true))
assert(activations==0 and not next(events) and #commands==0)
""")

    def test_world_plot_placement_status_is_quiet_and_session_local(self):
        self.run_plot(r"""
local selected={decorID=4711,isAllowedOutdoors=false}
C_HousingBasicMode={GetSelectedDecorInfo=function() return selected end}
Enum.HousingBasicModeTargetType={Decor=1,House=2}
Enum.HousingExpertModeTargetType={Decor=1,House=2}
HousingResultToErrorText={[53]="Слишком далеко"}
UnitPosition=function(unit) assert(unit=="player"); return -8201.025, 38.125, 61.75, 0 end
plot("")
fire("HOUSE_EDITOR_MODE_CHANGED",1)
local start=#output
fire("HOUSING_BASIC_MODE_SELECTED_TARGET_CHANGED",true,1,false)
fire("HOUSING_BASIC_MODE_PLACEMENT_FLAGS_UPDATED",1,5)
assert(#output==start)
plot("status")
local status=table.concat(output," ",start+1)
assert(status:find("4711") and status:find("Снаружи - нет",1,true))
assert(status:find("Флаги - 5",1,true) and status:find("далеко") and status:find("границ"))
assert(status:find("38.12",1,true))
selected=nil
fire("HOUSING_BASIC_MODE_SELECTED_TARGET_CHANGED",false,0)
start=#output
fire("HOUSING_DECOR_PLACE_FAILURE",53)
assert(#output==start)
plot("status")
status=table.concat(output," ",start+1)
assert(status:find("4711") and status:find("Слишком далеко (53)",1,true) and status:find("Флаги - 5",1,true))
local hidden=setmetatable({}, {__tostring=function() error("secret read") end})
issecretvalue=function(value) return rawequal(value,hidden) end
UnitPosition=function() return hidden, hidden, hidden, 0 end
selected={decorID=hidden,isAllowedOutdoors=hidden}
fire("HOUSING_EXPERT_MODE_SELECTED_TARGET_CHANGED",true,1)
fire("HOUSING_EXPERT_MODE_PLACEMENT_FLAGS_UPDATED",1,hidden)
fire("HOUSING_DECOR_PLACE_FAILURE",hidden)
plot("status")
selected={decorID=4712,isAllowedOutdoors=true}
UnitPosition=function() error("restricted") end
start=#output
fire("HOUSING_EXPERT_MODE_PLACEMENT_FLAGS_UPDATED",1,0)
fire("HOUSING_DECOR_PLACE_SUCCESS","Decor-42",1,true,false)
assert(#output==start)
plot("status")
status=table.concat(output," ",start+1)
assert(status:find("4712") and status:find("Снаружи - да",1,true))
assert(status:find("успешно") and not status:find("4711") and not status:find("Слишком далеко"))
plot("off")
selected=nil
plot("")
fire("HOUSE_EDITOR_MODE_CHANGED",1)
start=#output
plot("status")
status=table.concat(output," ",start+1)
assert(not status:find("успешно") and not status:find("4712") and #commands==0)
""")

    def test_world_plot_exit_and_late_native_reply(self):
        self.run_plot(r"""
plot("")
aura=nil
fire("UNIT_AURA", "player")
fire("HOUSE_EDITOR_MODE_CHANGED", 1)
assert(closed == 1 and not next(events))
aura={}
plot("")
plot("off")
fire("HOUSE_EDITOR_MODE_CHANGED", 1)
assert(closed == 2 and not next(events))
C_HouseEditor.ActivateHouseEditorMode = function(mode)
    active = mode
    fire("HOUSE_EDITOR_MODE_CHANGED", mode)
    return 0
end
plot("")
assert(active == 1 and events.UNIT_AURA)
plot("off")
assert(closed == 3 and not next(events) and aura)
plot("")
fire("UNIT_AURA", "target")
assert(active == 1)
aura=nil
fire("UNIT_AURA", "player")
assert(closed == 4 and not next(events))
aura={}
plot("")
fire("HOUSE_PLOT_EXITED")
assert(closed == 5 and not next(events))
plot("")
fire("PLAYER_LEAVING_WORLD")
map=2783; inHouse=true
plot("off")
assert(closed == 5 and not next(events) and request == 0)
""")

    def test_market_commands_and_confirmation(self):
        self.run_home(r"""
slash("help")
assert(#commands == 1 and commands[1] == ".rps home help")
local spawn = "18446744073709551614"
for action, args in pairs({
    routes = {0, 2}, bind = {"7", "go", spawn, 31, 0}, unbind = {"7", "npc", spawn},
    draft = {"7", "Золотая чайка"}, open = {"7"}, close = {"7", "confirm"},
    offer = {"7", 15, 1, 8, 14, 28, 7}, flat = {"7", 15}, starter = {"7"}
}) do
    local path = "rps home " .. action
    local def = assert(gm.Find(path))
    assert(def.requiredLevel == 2 and def.owner == "NobleNextGM" and not def.console)
    assert(gm.Validate(path, args) and gm.Format(path, args) == "." .. path .. " " .. table.concat(args, " "))
    assert(action == "routes" and not def.destructive or action ~= "routes" and def.destructive == "db")
end
assert(gm.Validate("rps home close", {"7"}))
assert(not gm.Validate("rps home close", {unitId="7", confirmation="yes"}))
assert(gm.Find("rps home close").args[2].choices[1] == "confirm")
assert(not gm.Validate("rps home bind", {"7", "player", spawn, 31}))
assert(not gm.Validate("rps home offer", {"7", 15, 1}))
assert(gm.Validate("rps home offer", {"7", 15, 1, 0}))
assert(not gm.Validate("rps home flat", {"7"}))
assert(not gm.Validate("rps home starter", {}))
local grant = assert(gm.Find("rps home grant"))
assert(grant.requiredLevel == 3 and not grant.executable and grant.destructive == "db")
assert(gm.Format(grant, {spawn, 1, "event-2026_12"}) == ".rps home grant " .. spawn .. " 1 event-2026_12")
""")

    def test_explicit_decor_request_and_client_diagnostics(self):
        self.run_home(r"""
slash("status")
local status = table.concat(output)
assert(status:find("2783") and status:find("House-42", 1, true) and status:find("150"))
assert(activations == 0)
slash("editor")
assert(activations == 1)
fire("HOUSE_EDITOR_MODE_CHANGED", 1)
assert(output[#output]:find("подтвердил") and next(events) == nil)
map = 5001
initial = 52
slash("editor")
assert(activations == 2 and output[#output]:find("52"))
active = 1
slash("editor")
assert(activations == 2 and #commands == 0)
""")

    def test_pending_failure_transfer_and_timeout(self):
        self.run_home(r"""
map = 5001
slash("editor")
slash("editor")
assert(activations == 1)
local firstTimeout = timeout
fire("HOUSE_EDITOR_MODE_CHANGE_FAILURE", 52)
assert(output[#output]:find("52") and next(events) == nil)
slash("editor")
firstTimeout()
fire("PLAYER_LEAVING_WORLD")
assert(next(events) == nil)
slash("editor")
timeout()
assert(output[#output]:find("10") and next(events) == nil)
""")

    def test_no_activation_for_unavailable_or_unconfirmed_context(self):
        self.run_home(r"""
map = 1
slash("editor")
map = 5001
owned = false
slash("editor")
owned, ready = true, false
slash("editor")
ready, availability = true, 28
slash("editor")
assert(output[#output]:find("28"))
availability = 0
HousingFramesUtil = { IsHouseEditorModeAvailable = function() return false end }
slash("editor")
HousingFramesUtil = nil
issecretvalue = function(value) return value == "secret" end
owned = "secret"
slash("editor")
owned = true
C_Housing.IsInsideHouse = function() error("temporarily unavailable") end
slash("editor")
C_Housing, C_HouseEditor, C_HousingDecor = nil, nil, nil
GetInstanceInfo = nil
slash("status")
slash("editor")
assert(activations == 0 and #commands == 0)
""")

    def run_guest_editor(self, checks, *, player_only=True):
        self.run_home(r"""
owned=false
local lastMode, retries = nil, {}
local after = C_Timer.After
C_Timer.After=function(delay,cb)
    if delay==0.1 then retries[#retries+1]=cb
    elseif delay==0 then cb()
    else after(delay,cb) end
end
C_HouseEditor.GetHouseEditorModeAvailability=function(mode)
    assert(mode==1 or mode==2)
    return availability
end
C_HouseEditor.ActivateHouseEditorMode=function(mode)
    lastMode=mode
    activations=activations+1
    return initial
end
local seen = 0
local function sentId()
    seen=seen+1
    assert(#commands==seen,"expected one guest editor request")
    local id = assert(commands[seen]:match("^%.rps home edit ([1-9]%d*)$"))
    assert(tonumber(id)<=4294967295 and request==0)
    return id
end
local function answer(body,sender,channel,target)
    receiveGuest("NN_HGEDIT",body,channel or "WHISPER",sender or "Tester",target)
end
local function allow(id)
    return "1|"..id.."|1|"..map.."|House-42"
end
""" + checks, player_only=player_only)

    def test_guest_editor_requires_a_live_guest_and_valid_mode_before_request(self):
        self.run_home(r"""
slash("help edit")
local help = table.concat(output, " ")
assert(help:find("/nnhome edit",1,true) and help:find("basic",1,true) and help:find("expert",1,true))
slash("edit")
owned=false
for _,bad in ipairs({"edit layout","edit basic expert","edit 2","edit expert\n.gm on"}) do slash(bad) end
P.OpenGuestEditor("layout")
map=6063; slash("edit"); map=5001
owned=nil; slash("edit"); owned=false
InCombatLockdown=function() return true end
slash("edit expert")
InCombatLockdown=nil
C_Housing.IsInsideHouse=function() return false end
slash("edit")
C_Housing.IsInsideHouse=function() return true end
result({op="visit",ok="1",preview="1",canEdit="0",houseGuid="House-42"})
slash("edit")
result({op="visit",ok="1",preview="0",canEdit="0",houseGuid="House-42"})
C_Housing.GetCurrentHouseInfo=function() return {} end
slash("edit")
assert(#commands==0 and request==0 and activations==0 and not next(events))
""", player_only=True)

    def test_guest_editor_waits_for_matching_self_whisper_then_native_mode(self):
        for player_only in (True, False):
            with self.subTest(player_only=player_only):
                self.run_guest_editor(r"""
local previous
for i,action in ipairs({"edit","edit expert","edit basic"}) do
    map = i==2 and 5001 or 2783
    slash(action)
    local id = sentId()
    assert(id~=previous and #commands==i and activations==i-1)
    slash("edit")
    assert(#commands==i)
    local packet, staleTimer = allow(id), timeout
    if previous then answer(allow(previous)) end
    answer(packet,"Other")
    answer(packet,"Tester","GUILD")
    answer(packet,"Tester","WHISPER","Other")
    answer(packet.."|extra")
    answer("1|"..id.."|2|"..map.."|House-42")
    local hidden = {}
    issecretvalue=function(value) return rawequal(value,hidden) end
    answer(hidden)
    answer(packet,"Tester","WHISPER",hidden)
    assert(activations==i-1)
    answer(packet,"Tester","WHISPER","Tester")
    local expected = i==2 and Enum.HouseEditorMode.ExpertDecor or Enum.HouseEditorMode.BasicDecor
    assert(activations==i and lastMode==expected)
    answer(packet)
    staleTimer()
    fire("HOUSE_EDITOR_MODE_CHANGED",3)
    assert(events.HOUSE_EDITOR_MODE_CHANGED and activations==i)
    fire("HOUSE_EDITOR_MODE_CHANGED",expected)
    assert(not next(events) and request==0)
    previous=id
end
""", player_only=player_only)

    def test_guest_editor_visitor_uses_explicit_modes_and_rechecks_role_on_confirmation(self):
        self.run_guest_editor(r"""
Enum.HouseEditorPlayerType={None=0,Owner=1,Visitor=2}
local role, defaultCalls, opened = Enum.HouseEditorPlayerType.None, 0, 0
C_HouseEditor.GetHouseEditorPlayerType=function() return role end
C_HouseEditor.EnterHouseEditor=function()
    defaultCalls=defaultCalls+1
    error("Explicit mode must not open the default editor")
end
local function open(mode)
    P.OpenGuestEditor(mode,function() opened=opened+1 end)
    role=Enum.HouseEditorPlayerType.Visitor
    answer(allow(sentId()))
end
for target,mode in ipairs({"basic","expert"}) do
    open(mode)
    assert(activations==target and lastMode==target and defaultCalls==0)
    fire("HOUSE_EDITOR_MODE_CHANGED",target)
    assert(opened==target and not next(events))
end
open("expert")
assert(activations==3 and lastMode==2)
role=Enum.HouseEditorPlayerType.Owner -- The native ownership flag can update later.
fire("HOUSE_EDITOR_MODE_CHANGED",2)
assert(opened==2 and not next(events),"role changed before confirmation")
role=Enum.HouseEditorPlayerType.Visitor
P.OpenGuestEditor("basic",function() opened=opened+1 end)
role, owned=Enum.HouseEditorPlayerType.Owner, true
answer(allow(sentId()))
assert(opened==2 and activations==3 and defaultCalls==0 and not next(events))
""")

    def test_guest_editor_rejects_none_and_owner_even_with_server_permission(self):
        self.run_guest_editor(r"""
local types = {None=0,Owner=1,Visitor=2}
Enum.HouseEditorPlayerType=types
local role, opened = types.None, 0
C_HouseEditor.GetHouseEditorPlayerType=function() return role end
for _,invalid in ipairs({types.None,types.Owner}) do
    local before = activations
    role=invalid
    P.OpenGuestEditor("basic",function() opened=opened+1 end)
    answer(allow(sentId()))
    for i=1,10 do
        if #retries==0 then break end
        table.remove(retries,1)()
    end
    assert(activations==before and opened==0 and #retries==0 and not next(events))
    role=types.Visitor
    P.OpenGuestEditor("expert",function() opened=opened+1 end)
    answer(allow(sentId()))
    assert(activations==before+1 and lastMode==2)
    role=invalid
    fire("HOUSE_EDITOR_MODE_CHANGED",2)
    assert(opened==0 and not next(events),"lost visitor role before native confirmation")
end
""")

    def test_guest_editor_denial_timeout_and_world_change_ignore_late_replies(self):
        self.run_guest_editor(r"""
for _,abandon in ipairs({
    function(id) answer("1|"..id.."|0|0|0") end,
    function() timeout() end,
    function() P.CancelEditor() end,
    function() fire("PLAYER_LEAVING_WORLD") end,
}) do
    slash("edit")
    local id = sentId()
    abandon(id)
    answer(allow(id))
    assert(not next(events) and activations==0)
end
slash("edit expert")
answer(allow(sentId()))
assert(activations==1 and lastMode==2)
fire("HOUSE_EDITOR_MODE_CHANGE_FAILURE",52)
assert(not next(events) and output[#output]:find("52",1,true))
slash("edit")
answer(allow(sentId()))
timeout()
assert(not next(events) and activations==2 and request==0)
""")

    def test_guest_expert_selects_translate_only_after_confirmation(self):
        self.run_guest_editor(r"""
Enum.HousingPrecisionSubmode = { Translate=0, Rotate=1, Scale=2 }
Enum.HousingExpertSubmodeRestriction = { None=0 }
local submode, limit, changed = 1, 0, 0
C_HousingExpertMode = {
    GetPrecisionSubmode=function() return submode end,
    GetPrecisionSubmodeRestriction=function(mode) assert(mode==0) return limit end,
    SetPrecisionSubmode=function(mode) assert(mode==0) submode=mode changed=changed+1 end,
}
slash("edit expert")
answer(allow(sentId()))
assert(changed==0)
fire("HOUSE_EDITOR_MODE_CHANGED",2)
assert(changed==1 and submode==0)
submode, limit = 2, 1
slash("edit expert")
answer(allow(sentId()))
fire("HOUSE_EDITOR_MODE_CHANGED",2)
assert(changed==1 and submode==2)
limit=0
slash("edit basic")
answer(allow(sentId()))
fire("HOUSE_EDITOR_MODE_CHANGED",1)
assert(changed==1 and submode==2)
""")

    def test_guest_editor_pins_opaque_handle_and_server_house_separately(self):
        self.run_guest_editor(r"""
local handle = "Opaque-1"
C_Housing.GetCurrentHouseInfo = function() return {houseGUID=handle} end
local data = {canEdit="0",canMove="1",preview="0",houseGuid="Housing-3-7-28-63",
    mapId="2783",propertyId="48",visitId="412"}
local function reply(id,guid)
    answer("1|"..id.."|1|2783|"..(guid or data.houseGuid))
end
P.OpenGuestEditor("expert",nil,data)
local id=sentId()
reply(id,"Housing-3-7-28-62")
assert(activations==0)
reply(id)
assert(activations==1 and lastMode==2)
fire("HOUSE_EDITOR_MODE_CHANGED",2)
slash("edit")
id=sentId()
reply(id,"Opaque-1")
reply(id,"Housing-4-7-28-63")
assert(activations==1)
handle="Opaque-2"
reply(id)
assert(activations==1 and not next(events))
slash("edit")
reply(sentId())
assert(activations==2 and lastMode==1)
fire("HOUSE_EDITOR_MODE_CHANGED",1)
result({op="visit",ok="1",preview="1",canEdit="0",houseGuid=data.houseGuid})
slash("edit")
assert(#commands==3)
""")

    def test_guest_editor_rechecks_house_role_and_snapshot_before_activation(self):
        self.run_guest_editor(r"""
local data = {canEdit="0",canMove="1",preview="0",houseGuid="House-42",mapId="2783",propertyId="48",visitId="412"}
for _,bad in ipairs({{preview="1"},{canMove="0"},{canEdit="1"},{houseGuid="House-41"},{mapId="5001"}}) do
    local snapshot={}
    for k,v in pairs(data) do snapshot[k]=v end
    for k,v in pairs(bad) do snapshot[k]=v end
    P.OpenGuestEditor("basic",nil,snapshot)
end
assert(#commands==0)
local opened = 0
local function open()
    P.OpenGuestEditor("expert",function() opened=opened+1 end,data)
    return sentId()
end
for _,changed in ipairs({{visitId="413"},{propertyId="49"},{canMove="0"},{op="leave"}}) do
    local id = open()
    local update = {op="visit",ok="1"}
    for k,v in pairs(data) do update[k]=v end
    for k,v in pairs(changed) do update[k]=v end
    result(update)
    answer(allow(id))
    assert(not next(events) and activations==0)
end
answer("1|"..open().."|1|5001|House-42")
P.CancelEditor()
answer("1|"..open().."|1|2783|House-41")
P.CancelEditor()
local id = open()
owned=true
answer(allow(id))
P.CancelEditor()
owned=false
local player = "Player-1-42"
UnitGUID=function() return player end
id=open()
player="Player-1-43"
answer(allow(id))
assert(not next(events) and activations==0)
id=open()
result({op="visit",ok="1",preview="1",canEdit="0",houseGuid="House-42"})
answer(allow(id))
P.CancelEditor()
result({op="visit",ok="1",preview="0",canEdit="0",houseGuid="House-42"})
assert(activations==0 and opened==0)
answer(allow(open()))
assert(activations==1 and lastMode==2 and opened==0)
C_Housing.GetCurrentHouseInfo=function() return {houseGUID="House-43"} end
fire("HOUSE_EDITOR_MODE_CHANGED",2)
assert(not next(events) and opened==0)
""")

    def test_guest_editor_temporary_unavailability_and_revoked_permission(self):
        self.run_guest_editor(r"""
local opened = 0
local function open()
    P.OpenGuestEditor("basic",function() opened=opened+1 end)
    local id = sentId()
    answer(allow(id))
    return id
end
ready=false
local id = open()
assert(activations==0 and #retries==1)
answer("1|"..id.."|0|0|0")
ready=true
table.remove(retries,1)()
assert(activations==0 and not next(events))
availability=52
open()
for i=1,11 do
    if #retries==0 then break end
    table.remove(retries,1)()
end
assert(activations==0 and #retries==0 and not next(events))
availability=0
ready=false
id=open()
ready=true
table.remove(retries,1)()
assert(activations==1 and opened==0)
answer("1|"..id.."|0|0|0")
onEvent(nil,"HOUSE_EDITOR_MODE_CHANGED",1)
assert(opened==0 and not next(events))
open()
fire("HOUSE_EDITOR_MODE_CHANGED",1)
assert(opened==1 and activations==2 and request==0)
""")

    def test_visit_requires_server_ownership_live_map_and_matching_guids(self):
        self.run_home(r"""
local snapshot = {visitId="412", propertyId="48"}
for _,bad in ipairs({{canEdit="0"}, {preview="1"}, {ok="0"}, {visitId=""}, {propertyId="0"},
        {visitId="413"}, {propertyId="47"}, {mapId="5001"}, {houseGuid="House-41"}}) do
    P.OpenEditor("decor", nil, snapshot)
    reply(bad)
    assert(next(events) == nil and activations == 0)
end
local done = false
P.OpenEditor("decor", function() done=true end, snapshot)
reply({requestId="request-1"})
assert(activations == 0)
local staleTimeout = timeout
reply()
staleTimeout()
assert(activations == 1 and not done)
fire("HOUSE_EDITOR_MODE_CHANGED", 3)
assert(not done)
C_Housing.GetCurrentHouseInfo = function() return {houseGUID="House-43"} end
fire("HOUSE_EDITOR_MODE_CHANGED", 1)
assert(not done and next(events) == nil)
""")

    def test_editor_layout_and_fixed_wmo(self):
        self.run_home(r"""
map = 5001
P.OpenEditor("layout")
assert(request == 0 and activations == 0)
P.OpenEditor("decor")
reply()
fire("HOUSE_EDITOR_MODE_CHANGED", 1)
assert(activations == 1)
map = 2783
local done = false
C_HouseEditor.GetHouseEditorModeAvailability = function(mode) assert(mode==3) return 0 end
C_HouseEditor.ActivateHouseEditorMode = function(mode)
    assert(mode==3)
    fire("HOUSE_EDITOR_MODE_CHANGED", 3)
    return 0
end
P.OpenEditor("layout", function() done=true end)
reply()
assert(done and next(events) == nil)
""")

    def test_editor_cancels_stale_callbacks_after_world_change_or_timeout(self):
        self.run_home(r"""
P.OpenEditor()
fire("PLAYER_LEAVING_WORLD")
reply()
assert(cancelled == 1 and activations == 0)
P.OpenEditor()
timeout()
reply()
assert(cancelled == 2 and activations == 0)
P.OpenEditor()
P.CancelEditor()
reply()
assert(cancelled == 3 and activations == 0)
P.OpenEditor()
reply()
assert(activations == 1 and request == 4)
fire("HOUSE_EDITOR_MODE_CHANGE_FAILURE", 52)
reply()
assert(activations == 1 and request == 5 and next(events) == nil)
""")

    def run_home_visit(self, checks, *, before_editor=""):
        self.run_home(r"""
local receiver, sent, timers, onClose = nil, {}, {}, 0
AIO = {
    AddHandlers = function(channel, methods)
        assert(channel == "NN_Properties")
        receiver = methods.Result
    end,
    Handle = function(channel, method, packet)
        assert(channel == "NN_Properties" and method == "Request" and packet.op == "visit")
        sent[#sent+1] = packet
    end,
}
C_Timer.After = function(delay, cb)
    if delay == 0 then cb() else timers[#timers + 1] = cb end
end
ns.RPSClient = {RequestId = function() return tostring(#sent+1) end}
ns.RegisterSlashCommand = function(key, callback)
    if key=="NNHOME" then slash=callback end
end
ns.RegisterQuickAction = function() end
local dir = ROOT.."/Addons/NobleNext/Modules/Properties/"
assert(loadfile(dir.."State.lua"))("NobleNext", ns)
""" + before_editor + r"""
assert(loadfile(dir.."Editor.lua"))("NobleNext", ns)
P = ns.Properties
P.Render = function() end
local function visit(house,preview,canEdit)
    local id = assert(P.Send("visit"))
    receiver(nil,{op="visit",requestId=id,ok="1",houseGuid=house,preview=preview,canEdit=canEdit})
end
""" + checks)

    def test_home_move_requires_guest_and_blocks_preview_until_visit_changes(self):
        self.run_home_visit(r"""
local function blocked()
    local before = #commands
    for _,action in ipairs({"allowmove 42 13","denymove 42 13","move 42","moves"}) do slash(action) end
    assert(#commands==before)
end
visit("House-42","0","0")
blocked() -- No edit rights plus native ownership does not imply a guest.
owned=false
visit("House-42","1","0")
blocked()
P.Close()
blocked()
visit("House-42","0","0")
slash("moves 2")
slash("move 42")
slash("allowmove 42 13")
slash("denymove 42 13")
assert(#commands==2 and commands[1]==".rps home moves 2" and commands[2]==".rps home move 42")
visit("House-41","1","0")
slash("move 42")
assert(#commands==3)
visit("House-42","1","0")
blocked()
fire("PLAYER_LEAVING_WORLD")
callbacks.PLAYER_LEAVING_WORLD()
slash("moves")
assert(#commands==4 and commands[4]==".rps home moves")
""", before_editor=r"""
local callbacks = {}
EventRegistry = {
    RegisterFrameEventAndCallback=function(_,event,fn,owner)
        callbacks[event] = function(...) fn(owner,...) end
    end,
}
""")

    def test_home_collection_matches_read_only_visit_to_current_house(self):
        self.run_home_visit(r"""
visit("House-42","1","1")
slash("place 42")
visit("House-42","0","0")
slash("return 42")
assert(#commands==0)
visit("House-41","1","0")
slash("stock")
assert(commands[1]==".rps home stock")
visit("House-42","0","1")
slash("place 42")
assert(#commands==2 and commands[2]==".rps home place 42")
""")

    def test_editor_and_aio_visit_channel(self):
        self.run_home_visit(r"""
P.Render = function() error("Visit check must not replace the player window") end
local function success(index)
    receiver(nil, {op="visit",requestId=sent[index].requestId, ok="1", canEdit="1",
        mapId="5001", propertyId="48", visitId="412", preview="0", houseGuid="House-42"})
end
map = 5001
local hidden, relayout = false, false
HouseEditorFrame = {ModeBar = {
    LayoutModeButton={IsShown=function() return true end, Hide=function() hidden=true end},
    Layout=function() relayout=true end,
}}
P.OpenEditor()
P.Close()
success(1)
assert(activations == 0)
P.OpenEditor("decor", function() onClose=onClose+1; P.Close() end, {visitId="412", propertyId="48"})
success(1)
assert(activations == 0)
success(2)
assert(activations == 1 and not hidden and onClose == 0)
fire("HOUSE_EDITOR_MODE_CHANGED", 1)
assert(onClose == 1 and hidden and relayout)
for _,cb in ipairs(timers) do cb() end
assert(#sent == 2 and next(events) == nil)
""")


if __name__ == "__main__":
    unittest.main()
