-- Fixture for Access/Extensions open-access behaviour and module visibility.
local writes, registeredPrefixes, timers, tickers, frames = {}, {}, {}, 0, {}
local subscribers, slashes, errors, printed = {}, {}, {}, {}

local function node(kind, name, parent, template)
    local f = {kind=kind, name=name, parent=parent, template=template, scripts={}, shown=true, width=0, height=0}
    function f:RegisterEvent(event) self.events = self.events or {}; self.events[event] = true end
    function f:UnregisterEvent(event) if self.events then self.events[event] = nil end end
    function f:SetScript(event, fn) self.scripts[event] = fn end
    function f:GetScript(event) return self.scripts[event] end
    function f:HookScript(event, fn)
        local previous = self.scripts[event]
        self.scripts[event] = function(...) if previous then previous(...) end; fn(...) end
    end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:SetShown(value) self.shown = value == true end
    function f:SetSize(w, h) self.width, self.height = w, h end
    function f:SetWidth(w) self.width = w end
    function f:SetHeight(h) self.height = h end
    function f:GetWidth() return self.width ~= 0 and self.width or 800 end
    function f:GetHeight() return self.height ~= 0 and self.height or 500 end
    function f:SetPoint(...) self.point = {...} end
    function f:ClearAllPoints() self.point = nil end
    function f:GetPoint() return table.unpack and table.unpack(self.point or {"CENTER", UIParent, "CENTER", 0, 0})
        or unpack(self.point or {"CENTER", UIParent, "CENTER", 0, 0}) end
    function f:GetLeft() return 0 end
    function f:GetTop() return 500 end
    function f:GetEffectiveScale() return 1 end
    function f:SetAllPoints() end
    function f:CreateFontString() return node("FontString") end
    function f:SetJustifyH() end
    function f:SetText(text) self.text = text end
    function f:SetChecked(value) self.checked = value == true end
    function f:GetChecked() return self.checked end
    function f:SetAlpha() end
    for _, method in ipairs({"SetParent","SetScale","SetFrameStrata","SetFrameLevel","SetMovable",
        "SetClampedToScreen","SetDontSavePosition","RegisterForDrag","SetBackdrop","SetBackdropColor",
        "SetBackdropBorderColor","EnableMouse","SetWordWrap"}) do
        f[method] = function() end
    end
    frames[#frames+1] = f
    return f
end

local ns = {
    Emit = function(event, ...)
        for _, fn in pairs(subscribers[event] or {}) do fn(...) end
    end,
    Subscribe = function(event, key, fn)
        subscribers[event] = subscribers[event] or {}
        subscribers[event][key] = fn
    end,
    RegisterAddonPrefix = function(prefix, fn, opts)
        registeredPrefixes[#registeredPrefixes+1] = {prefix=prefix, fn=fn, opts=opts}
        return true
    end,
    RegisterSlashCommand = function(key, fn)
        slashes[key] = fn
        return true
    end,
}
local lib = {Runtime=ns, API_LEVEL=5, VERSION="0.3.182"}
LibStub = function(name) if name == "NobleNextLib-1.0" then return lib end end
GetTime = function() return 0 end
UnitName = function() return "Tester" end
UnitFullName = function() return "Tester", "Realm" end
C_ChatInfo = {
    RegisterAddonMessagePrefix = function(prefix) registeredPrefixes[#registeredPrefixes+1] = {prefix=prefix} end,
    SendAddonMessage = function(prefix, message, channel, target)
        writes[#writes+1] = {prefix, message, channel, target}
    end,
}
C_Timer = {
    After = function(delay, fn) timers[#timers+1] = {delay, fn} end,
    NewTicker = function() tickers = tickers + 1; return {Cancel=function() end} end,
}
SlashCmdList = {}
UIParent = node("UIParent")
CreateFrame = function(kind, name, parent, template) return node(kind, name, parent, template) end
print = function(text) printed[#printed+1] = text end

local function drainTimers()
    for _ = 1, 20 do
        local todo, rest = {}, {}
        for _, item in ipairs(timers) do
            if item[1] == 0 then todo[#todo+1] = item else rest[#rest+1] = item end
        end
        timers = rest
        if #todo == 0 then return end
        for _, item in ipairs(todo) do item[2]() end
    end
    error("unbounded immediate timer loop")
end

assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/Access.lua"))()
local A = ns.Access

if SCENARIO == "open" then
    assert(A.GetLevel() == 2)
    local state = A.GetStatus()
    local expected = {level=2, source="open", expiresIn=0, reason="open", state="open", checking=false, transport=nil}
    local count = 0
    for key, value in pairs(expected) do assert(state[key] == value, "status:"..key); count = count + 1 end
    for _ in pairs(state) do count = count - 1 end
    assert(count == 0, "GetStatus must expose exactly the documented fields")
    for _, required in ipairs({0, 1, 2, 3, 99}) do assert(A.Allows(required), "required="..required) end
    assert(A.Allows("2"), "numeric strings stay accepted")
    for _, invalid in ipairs({nil, -1, 1.5, "abc", math.huge}) do assert(not A.Allows(invalid)) end
    assert(A.Request() == false and A.Reset() == false and A.Tick() == false)
    assert(A.Receive("NN_ACCESS", "HELLO|nonce", "WHISPER", "Tester") == false)
    assert(A.ReceiveAccount("TrinityCore", "iABCDaccount", "WHISPER", "Tester") == false)
    assert(#writes == 0 and tickers == 0, "no role discovery traffic or polling ticker")
    for _, entry in ipairs(registeredPrefixes) do
        assert(entry.prefix ~= "NN_ACCESS" and entry.prefix ~= "TrinityCore", "Access must not register the old transport")
    end
    local before = ns.Access
    assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/Access.lua"))()
    assert(ns.Access == before, "duplicate loading is passive")

elseif SCENARIO == "extensions" then
    local loads, sent, catalog, modules, actions, enqueued, visibility = {}, {}, {}, {}, {}, {}, 0
    ns.CommandDefinitions = {ForOwner=function(owner, minimum)
        catalog[owner] = catalog[owner] or {owner=owner, minimum=minimum}
        return catalog[owner]
    end}
    ns.PrintError = function(text) errors[#errors+1] = text end
    ns.SendGmWhisper = function(command) sent[#sent+1] = command; return true end
    ns.RunGmCommand = ns.SendGmWhisper
    ns.AIOHandle = function() sent[#sent+1] = "aio"; return true end
    ns.ShowModule = function(id) sent[#sent+1] = "show:"..id; return true end
    ns.EnqueueCommand = function(command, opts) enqueued[#enqueued+1] = {command=command, opts=opts}; return true end
    ns.RegisterModule = function(spec, init, tooltip, required, owner)
        modules[#modules+1] = {spec=spec, required=required, owner=owner}
        return {id=spec.id}
    end
    ns.RegisterQuickAction = function(spec, minimum, owner)
        actions[#actions+1] = {spec=spec, minimum=minimum, owner=owner}
        return true
    end
    ns.GetAIO = function() return {Handle=function() return true end} end
    ns.ApplyAccessVisibility = function() visibility = visibility + 1 end
    C_AddOns = {LoadAddOn=function(name) loads[#loads+1] = name; return true end}
    _G.NobleNextAPI = ns
    assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/Extensions.lua"))()
    assert(#loads == 0, "extension services stay passive until the shell attaches")
    ns.Extensions.AttachShell()
    assert(#loads == 2 and loads[1] == "NobleNextDM" and loads[2] == "NobleNextGM",
        "DM and GM load immediately without access confirmation")
    local status = ns.Extensions.GetStatus()
    assert(status[1].state == "loaded" and status[2].state == "loaded")
    assert(status[1].allowed and status[2].allowed and status[1].minimum == 1 and status[2].minimum == 2)
    assert(visibility == 1, "loading refreshes module visibility")
    ns.Extensions.AttachShell()
    assert(#loads == 2, "shell attachment is idempotent")
    assert(subscribers.ACCESS_STATUS_CHANGED == nil and subscribers.ACCESS_CONFIRMED == nil,
        "no access-confirmation spam subscribers")
    local dm, gm = {}, {}
    ns.InitializeExtension(dm, "NobleNextDM", 1)
    ns.InitializeExtension(gm, "NobleNextGM", 2)
    assert(not pcall(ns.InitializeExtension, {}, "NobleNextDM", 1), "one namespace per extension")
    assert(dm.CommandDefinitions == catalog.NobleNextDM and gm.CommandDefinitions == catalog.NobleNextGM)
    assert(dm.RunGmCommand("gps") and sent[#sent] == "gps", "DM handler is not denied by the client")
    assert(gm.RunGmCommand("gps") and sent[#sent] == "gps")
    assert(gm.ShowModule("master") and sent[#sent] == "show:master")
    assert(gm.AIOHandle("handler", "method"))
    gm.RegisterModule("Tool", function() end)
    assert(modules[1].required == 2 and modules[1].owner == "NobleNextGM", "module minimum/owner metadata is kept")
    dm.RegisterQuickAction({id="world", title="World", onClick=function() end})
    gm.RegisterQuickAction({id="gmworld", title="GM world", onClick=function() end})
    assert(actions[1].minimum == 1 and actions[1].owner == "NobleNextDM")
    assert(actions[2].minimum == 2 and actions[2].owner == "NobleNextGM")
    gm.EnqueueCommand("gps", {requiredLevel=1})
    dm.EnqueueCommand("phase", {requiredLevel=5})
    assert(enqueued[1].opts.requiredLevel == 2 and enqueued[2].opts.requiredLevel == 5,
        "command minimum metadata is preserved")
    local handler = function() return gm.RunGmCommand("gps") end
    gm.RegisterSlashCommand("GM", handler)
    assert(slashes.GM and #registeredPrefixes >= 0)
    slashes.GM()
    assert(sent[#sent] == "gps", "extension slash handler executes for an ordinary character")
    for _, message in ipairs(errors) do
        assert(not message:find("GM-уровень", 1, true) and not message:find("не подтверждён", 1, true), message)
    end

elseif SCENARIO == "retry" then
    local attempts, failDM = 0, true
    ns.PrintError = function(text) errors[#errors+1] = text end
    C_AddOns = {LoadAddOn=function(name)
        attempts = attempts + 1
        if name == "NobleNextDM" and failDM then return false, "disabled" end
        return true
    end}
    _G.NobleNextAPI = ns
    assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/Extensions.lua"))()
    ns.Extensions.AttachShell()
    assert(attempts >= 1, "initial attach attempts to load")
    local status = ns.Extensions.GetStatus()
    if ns.Extensions.GetStatus()[1].state ~= "loaded" then
        assert(status[1].state == "load_failed" and status[1].reason == "disabled")
        assert(status[2].reason == "dependency: NobleNextDM")
    end
    failDM = false
    local retry = frames[#frames]
    assert(retry and retry.scripts.OnEvent, "extension loader registers a retry frame")
    retry.scripts.OnEvent(retry, "PLAYER_REGEN_ENABLED")
    assert(ns.Extensions.GetStatus()[1].state == "loaded" and ns.Extensions.GetStatus()[2].state == "loaded",
        "combat-end retry loads previously failing packages")
    local before = attempts
    ns.Extensions.LoadAllowed()
    assert(attempts == before, "loaded packages are never reloaded")

elseif SCENARIO == "shell" then
    lib.Theme = {COLORS={}, Color=function(_, text) return text end}
    lib.Layout = {Fill=function() end, GetBreakpoint=function() return "wide" end}
    lib.Confirm = {}
    lib.Widgets = {}
    lib.Window = {
        Create = function()
            local frame, content, side = node("ShellFrame"), node("Content"), node("Sidebar")
            return {
                frame = frame,
                GetContent = function() return content end,
                GetSidebar = function() return side end,
                Show = function() frame:Show() end,
                Hide = function() frame:Hide() end,
                IsShown = function() return frame:IsShown() end,
            }
        end,
    }
    lib.Navigation = {
        CreateSidebar = function()
            local side = {items={}, selected=nil}
            function side:SetItems(items) self.items = items end
            function side:Select(id) self.selected = id end
            return side
        end,
    }
    C_ChatInfo.RegisterAddonMessagePrefix = function() end
    C_AddOns = {LoadAddOn=function() return true end}
    assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/Extensions.lua"))()
    local private = {}
    assert(loadfile(ROOT.."/Addons/NobleNext/NobleNext_Core.lua"))("NobleNext", private)
    assert(_G.NobleNextAPI == ns and private.Access == A)
    ns.Extensions.AttachShell()
    local function reg(id, required, order)
        return ns.RegisterModule({id=id, title=id, requiredLevel=required, order=order,
            init=function() return node("Module"..id) end})
    end
    reg("game", 0, 500); reg("gameworld", 0, 100); reg("dm", 1, 50); reg("gm", 2, 60)
    assert(ns.IsStaffModule("dm") and ns.IsStaffModule("gm") and not ns.IsStaffModule("game"))
    assert(ns.IsStaffModule(ns.modules.gm))
    drainTimers()
    local sidebar = ns._sidebar
    assert(sidebar, "shell timer must build the sidebar")
    ns._shell:Hide()
    local function sidebarIds()
        local result = {}
        for _, item in ipairs(sidebar.items or {}) do result[#result+1] = item.id end
        table.sort(result)
        return table.concat(result, ",")
    end
    assert(sidebarIds() == "game,gameworld", "staff modules are hidden by default")
    assert(ns.IsModuleVisible("game") and not ns.IsModuleVisible("dm") and not ns.IsModuleVisible("gm"))
    assert(not ns.IsModuleVisible("missing"))

    local events = {}
    ns.Subscribe("MODULES_VISIBILITY_CHANGED", "capture", function(id, visible)
        events[#events+1] = {id, visible}
    end)
    ns.Subscribe("QUICK_ACTIONS_CHANGED", "captureQuick", function() events[#events+1] = "quick" end)
    assert(ns.SetModuleVisible("dm", true))
    assert(NobleNextDB.ui.modulesVisible.dm == true and ns.IsModuleVisible("dm"))
    assert(sidebarIds() == "dm,game,gameworld")
    assert(events[1] and events[1][1] == "dm" and events[1][2] == true)
    local sawQuick = false
    for _, event in ipairs(events) do if event == "quick" then sawQuick = true end end
    assert(sawQuick, "visibility change refreshes quick actions")
    assert(ns.SetModuleVisible("dm", "true") == false and ns.SetModuleVisible("missing", true) == false)
    assert(ns.SetModuleVisible("dm", false) and not ns.IsModuleVisible("dm"))

    assert(ns.SetAllStaffModulesVisible(true))
    assert(ns.IsModuleVisible("dm") and ns.IsModuleVisible("gm"))
    local config = ns.GetConfigurableModules()
    assert(#config == 4)
    assert(config[1].id == "gameworld" and config[2].id == "game", "game sections sort first")
    assert(config[1].isStaff == false and config[3].isStaff == true and config[4].isStaff == true)
    assert(config[3].requiredLevel == 1 and config[4].requiredLevel == 2)
    assert(config[3].visible == true and config[4].visible == true)
    assert(ns.SetAllStaffModulesVisible(false))
    assert(not ns.IsModuleVisible("dm") and not ns.IsModuleVisible("gm"))

    -- ToggleMainFrame restores the last/first *visible* module only.
    NobleNextDB.ui.lastModuleId = "gm"
    assert(not ns._shell:IsShown())
    ns.ToggleMainFrame()
    assert(ns._shell:IsShown() and ns.modules.gameworld.frame:IsShown())
    assert(not ns.modules.gm.frame or not ns.modules.gm.frame:IsShown())
    ns.ToggleMainFrame()
    assert(not ns._shell:IsShown())

    ns.GetConfigurableModules()
    ns.SetModuleVisible("game", false)
    ns.SetModuleVisible("gameworld", false)
    ns.SetAllStaffModulesVisible(true)
    NobleNextDB.ui.lastModuleId = "game"
    ns.ToggleMainFrame()
    assert(ns._shell:IsShown() and ns.modules.dm.frame:IsShown(), "first visible staff section is used")

    -- Hiding the open section closes it and its popout.
    assert(ns.SetModuleVisible("dm", false))
    assert(not ns.modules.dm.frame:IsShown())
    assert(not ns._shell:IsShown())

    -- GM whisper has no client role gate and protects a secret player name.
    local whispers = {}
    SendChatMessage = function(text, channel, language, target)
        whispers[#whispers+1] = {text=text, channel=channel, target=target}
    end
    local oldChat, oldEnum = C_ChatInfo, Enum
    local requests = {}
    Enum = { SendAddonMessageResult = { Success = 0 } }
    C_ChatInfo = { SendAddonMessage = function(prefix, payload, kind, recipient)
        assert(prefix == "TrinityCore" and kind == "WHISPER" and recipient == "Tester")
        requests[#requests+1] = payload
        return 0
    end }
    assert(ns.SendGmWhisper(".poi sync"))
    assert(ns.SendGmWhisper(".gobject group capabilities"))
    assert(requests[1] == "iNPOIpoi sync" and requests[2] == "iNGCPgobject group capabilities")
    C_ChatInfo.SendAddonMessage = function() return 1 end
    assert(not ns.SendGmWhisper(".poi sync"))
    C_ChatInfo = nil
    assert(not ns.SendGmWhisper(".gobject group capabilities"))
    assert(#whispers == 0, "internal requests must never fall back to player chat")
    C_ChatInfo, Enum = oldChat, oldEnum
    assert(ns.SendGmWhisper("gps"))
    assert(#whispers == 1 and whispers[1].text == ".gps" and whispers[1].channel == "WHISPER"
        and whispers[1].target == "Tester")
    local secret = {}
    UnitName = function() return secret end
    issecretvalue = function(value) return value == secret end
    assert(not ns.SendGmWhisper("gps") and #whispers == 1, "secret player name cannot be whispered")
    issecretvalue = nil
    UnitName = function() return "Tester" end

    local output = {}
    ns.Print = function(text) output[#output+1] = text end
    ns.PrintError = function(text) output[#output+1] = "ERR:"..text end
    local slash = slashes.NOBLENEXT
    assert(slash, "slash command registered")
    slash("help")
    local help = table.concat(output, "\n")
    assert(help:find("ДМ: /nnmaster", 1, true) and help:find("ГМ: /nngobmover", 1, true))
    assert(help:find("скрыты по умолчанию", 1, true))
    assert(not help:find("подтверждён", 1, true), "help must not advertise role confirmation")
    output = {}
    slash("status")
    local status = table.concat(output, "\n")
    assert(status:find("доступ: open", 1, true))
    assert(status:find("NobleNextDM", 1, true) and status:find("NobleNextGM", 1, true))
    local browsed
    ns.ShowCommandsBrowser = function(rest) browsed = rest; return true end
    output = {}
    slash("commands list")
    assert(browsed == "list" and #output == 0, "command browser no longer requires a client role")
    _G.AIO = {Handle=function(handler, method) return handler .. ":" .. method end}
    assert(ns.AIOHandle("h", "m"))

    -- Settings page: scroll content, module checkboxes and bulk buttons.
    lib.Widgets = {
        CreateLabel=function(_, options) local n=node("Label"); n.text=options and options.text; return n end,
        CreateButton=function(_, options) local n=node("Button"); n.text=options and options.text; return n end,
        CreateEditBox=function(_, options) local n=node("EditBox"); n.options=options or {}; return n end,
        CreateDropdown=function(_, options)
            local n=node("Dropdown"); n.options=options or {}
            n.GenerateMenu=function() end
            return n
        end,
    }
    lib.Window.RefreshResponsive=function() end
    ToggleCharacter=function() end
    SendChatMessage=function() end
    assert(loadfile(ROOT.."/Addons/NobleNext/Core/QuickActions.lua"))()
    local registeredPanel, openedCategory
    Settings={RegisterCanvasLayoutCategory=function(panel, name)
            assert(name=="NobleNext"); registeredPanel=panel
            return {GetID=function() return 73 end}
        end,
        RegisterAddOnCategory=function() end,
        OpenToCategory=function(id) openedCategory=id end}
    assert(loadfile(ROOT.."/Addons/NobleNext/Core/SettingsPanel.lua"))()
    local settingsEvents=frames[#frames]
    assert(settingsEvents.scripts.OnEvent, "settings panel registers a login event")
    settingsEvents.scripts.OnEvent(settingsEvents, "PLAYER_LOGIN")
    assert(registeredPanel and registeredPanel.kind=="Frame", "settings category is registered")
    registeredPanel.scripts.OnShow()
    local function findCheck(title)
        for _, f in ipairs(frames) do
            if f.kind=="CheckButton" and f.NNLabel and f.NNLabel.text==title then return f end
        end
    end
    local function findButton(text)
        for _, f in ipairs(frames) do
            if f.kind=="Button" and f.text==text then return f end
        end
    end
    local gmCheck, dmCheck = findCheck("gm"), findCheck("dm")
    assert(gmCheck and dmCheck, "settings list module checkboxes")
    assert(gmCheck:GetChecked()==true and dmCheck:GetChecked()==false)
    dmCheck:SetChecked(true)
    dmCheck.scripts.OnClick(dmCheck)
    assert(ns.IsModuleVisible("dm"), "module checkbox toggles saved visibility")
    local hideAll, showAll = findButton("Скрыть весь ГМ-функционал"), findButton("Показать весь ГМ-функционал")
    assert(hideAll and showAll)
    hideAll.scripts.OnClick(hideAll)
    assert(not ns.IsModuleVisible("dm") and not ns.IsModuleVisible("gm"))
    assert(findCheck("dm"):GetChecked()==false)
    showAll.scripts.OnClick(showAll)
    assert(ns.IsModuleVisible("dm") and ns.IsModuleVisible("gm"))
    assert(registeredPanel.scroll and registeredPanel.content, "settings content is scrollable")
    local quickCheck = findCheck("Характеристики")
    local staffQuick = findCheck("dm [ДМ]")
    assert(quickCheck and quickCheck:GetChecked() == true, "quick action block lists game actions")
    assert(staffQuick and staffQuick:GetChecked() == false, "staff quick actions start hidden with a DM marker")
    quickCheck:SetChecked(false)
    quickCheck.scripts.OnClick(quickCheck)
    assert(NobleNextDB.ui.quickActions and NobleNextDB.ui.quickActions.visible.character == false,
        "quick action checkbox writes SavedVariables")
    ns.OpenUISettings()
    assert(openedCategory==73, "OpenUISettings opens the registered category")

elseif SCENARIO == "old_library" then
    lib.API_LEVEL = 3
    local ok, err = pcall(assert(loadfile(ROOT.."/Addons/NobleNext/NobleNext_Core.lua")), "NobleNext", {})
    assert(not ok and tostring(err):find("API_LEVEL >= 5", 1, true))
    assert(not NobleNextAPI, "incompatible split library must not partially initialize the shell")

else
    error("unknown scenario: "..tostring(SCENARIO))
end
