-- Public quick navigation. Opening a menu never executes a game command.
local ns = LibStub("NobleNextLib-1.0").Runtime
local actions, contextMenu = {}, nil
local fallbackIcon = "Interface\\Icons\\INV_Misc_QuestionMark"
-- Only player-facing actions are visible by default. DM/GM quick actions stay
-- hidden until the user selects them (Settings -> Modification -> NobleNext or
-- Edit Mode); the server enforces actual permissions.
local defaultVisible = {
    ["module:transmog"]=true, ["module:aurasemotes"]=true,
    character=true, profile=true, barbershop=true,
    collection=true, worldsettings=true,
    -- Appearance lives in the module registry but gets its own bar entry so it
    -- sits next to the other player tools instead of the sidebar order.
    appearance=true,
}

local function finiteNumber(value, fallback)
    value = tonumber(value)
    if not value or value ~= value or value == math.huge or value == -math.huge then return fallback end
    return value
end

-- Fixed player command through a personal whisper: the server sees an ordinary
-- command from this character and still enforces its own permissions.
local function sendSelfCommand(command)
    if type(SendChatMessage) ~= "function" then
        return false, "Отправка сообщений недоступна в этой версии клиента."
    end
    local name = UnitName("player")
    if (issecretvalue and issecretvalue(name)) or type(name) ~= "string" or name == "" then
        return false, "Не удалось определить имя персонажа."
    end
    SendChatMessage(command, "WHISPER", nil, name)
end

-- The collection browser registers its own slash command. Prefer it when the
-- addon is loaded so the client opens the real window instead of sending text.
local function collectionCommand()
    local slash = SlashCmdList
    return type(slash) == "table" and type(slash["NNCOLLECTION"]) == "function" or false
end

function ns.CloseQuickContextMenu()
    if contextMenu and Menu and Menu.GetManager then
        Menu.GetManager():CloseMenu(contextMenu)
    end
    contextMenu = nil
end

-- Extensions call this through their owner/minimum-level wrapper.
function ns.RegisterQuickAction(spec, minimum, owner)
    if type(spec) ~= "table" or type(spec.id) ~= "string" or spec.id == ""
        or spec.id:find("^module:") or type(spec.title) ~= "string"
        or type(spec.onClick) ~= "function"
        or (spec.isAvailable ~= nil and type(spec.isAvailable) ~= "function")
        or (spec.isActive ~= nil and type(spec.isActive) ~= "function") then
        ns.PrintError("Быстрое действие: нужны уникальный id, название и обработчик.")
        return false
    end
    local action = {
        id=spec.id, title=spec.title, icon=spec.icon or fallbackIcon,
        order=finiteNumber(spec.order, 500), owner=owner or "NobleNext",
        requiredLevel=math.max(0, finiteNumber(minimum, 0), finiteNumber(spec.requiredLevel, 0)),
        onClick=spec.onClick, isAvailable=spec.isAvailable,
        -- Optional module claim: the registry then lists this action instead of
        -- the automatic module:<id> entry, so one section never appears twice.
        moduleId=type(spec.moduleId) == "string" and spec.moduleId or nil,
        -- Optional state predicate for world tools (for example the world
        -- settings aura); the flyout evaluates it on rebuild and on UNIT_AURA.
        isActive=spec.isActive, staff=spec.staff == true,
        allowInCombat=spec.allowInCombat == true,
    }
    local previous = actions[action.id]
    if previous then
        for key, value in pairs(action) do
            if previous[key] ~= value then
                ns.PrintError("Быстрое действие уже зарегистрировано: " .. action.id)
                return false
            end
        end
        for key, value in pairs(previous) do
            if action[key] ~= value then
                ns.PrintError("Быстрое действие уже зарегистрировано: " .. action.id)
                return false
            end
        end
        return true
    end
    actions[action.id] = action
    if ns.Emit then ns.Emit("QUICK_ACTIONS_CHANGED") end
    return true
end

local function resolve(id)
    if type(id) ~= "string" then return nil end
    local moduleId = id:match("^module:(.+)$")
    if moduleId then
        local module = ns.modules and ns.modules[moduleId]
        if not module then return nil end
        return {
            id=id, title=moduleId == "transmog" and "Трансмогрификация" or module.title,
            icon=module.icon or fallbackIcon,
            order=moduleId == "transmog" and 10 or module.order or 500, requiredLevel=module.requiredLevel or 0,
            allowInCombat=true, onClick=function()
                -- Embedded modules open straight into their compact mini-window:
                -- the full shell/sidebar is reserved for the explicit launcher
                -- action. External modules own their real window and always use
                -- the full-show path. A missing popout API (or a refused popout)
                -- degrades to the full window instead of failing the click.
                if not module.open and type(ns.PopoutModule) == "function"
                    and ns.PopoutModule(moduleId) ~= false then
                    return true
                end
                return ns.ShowModule(moduleId)
            end,
        }
    end
    return actions[id]
end

local function available(action)
    if not action then return false end
    if action.isAvailable then
        local ok, result = pcall(action.isAvailable)
        return ok and result == true
    end
    return true
end

local function actionModuleId(id)
    return type(id) == "string" and id:match("^module:(.+)$") or nil
end

-- Staff/DM quick actions enter the native menu only after an explicit choice
-- (their own checkbox) or when the corresponding module section is visible.
local function menuVisible(action)
    if not action or not available(action) then return false end
    if (action.requiredLevel or 0) <= 0 then return true end
    if action.visible == true then return true end
    local moduleId = actionModuleId(action.id)
    return moduleId ~= nil and ns.IsModuleVisible and ns.IsModuleVisible(moduleId) == true
end

local function combatReason(action)
    if not action.allowInCombat and InCombatLockdown and InCombatLockdown() then
        return "Действие доступно после выхода из боя."
    end
end

-- Reads must not initialize SavedVariables while addon files are loading.
local function savedSelection()
    local db = type(NobleNextDB) == "table" and NobleNextDB
    local ui = db and type(db.ui) == "table" and db.ui
    local selection = ui and type(ui.quickActions) == "table" and ui.quickActions
    return selection and type(selection.visible) == "table" and selection.visible
end

function ns.IsQuickActionVisible(id)
    if not resolve(id) then return false end
    local selection = savedSelection()
    if selection and type(selection[id]) == "boolean" then return selection[id] end
    return defaultVisible[id] == true
end

function ns.RefreshQuickActionPresentation()
    if ns.Emit then ns.Emit("QUICK_ACTIONS_CHANGED") end
end

function ns.SetQuickActionVisible(id, visible)
    if type(visible) ~= "boolean" or not available(resolve(id)) then return false end
    if type(NobleNextDB) ~= "table" then return false end
    if ns.IsQuickActionVisible(id) == visible then return true end
    NobleNextDB.ui = type(NobleNextDB.ui) == "table" and NobleNextDB.ui or {}
    local ui = NobleNextDB.ui
    ui.quickActions = type(ui.quickActions) == "table" and ui.quickActions or {}
    ui.quickActions.version = 1
    ui.quickActions.visible = type(ui.quickActions.visible) == "table" and ui.quickActions.visible or {}
    ui.quickActions.visible[id] = visible
    if ns.LauncherEditMode then ns.LauncherEditMode:NotifyChanged() end
    ns.RefreshQuickActionPresentation()
    return true
end

-- Settings and the full native menu use this list, independent of flyout selection.
function ns.GetAvailableQuickActions()
    local result = {}
    local function append(action)
        if available(action) then
            local reason = combatReason(action)
            local active = false
            if type(action.isActive) == "function" then
                local ok, value = pcall(action.isActive)
                active = ok and value == true
            end
            result[#result+1] = {id=action.id, title=action.title, icon=action.icon,
                requiredLevel=action.requiredLevel, order=action.order,
                enabled=reason == nil, disabledReason=reason,
                staff=action.staff == true, isActive=action.isActive, active=active,
                visible=ns.IsQuickActionVisible(action.id)}
        end
    end
    for _, action in pairs(actions) do append(action) end
    -- A module claimed by an explicit action (moduleId) is not listed again as
    -- module:<id>; the explicit action owns its order and click behaviour.
    local claimed = {}
    for _, action in pairs(actions) do
        if type(action.moduleId) == "string" then claimed[action.moduleId] = true end
    end
    for id in pairs(ns.modules or {}) do
        if not claimed[id] then append(resolve("module:" .. id)) end
    end
    table.sort(result, function(a, b)
        if a.requiredLevel ~= b.requiredLevel then return a.requiredLevel < b.requiredLevel end
        if a.order ~= b.order then return a.order < b.order end
        return a.id < b.id
    end)
    return result
end

function ns.GetVisibleQuickActions()
    local result = {}
    for _, action in ipairs(ns.GetAvailableQuickActions()) do
        if action.visible then result[#result+1] = action end
    end
    return result
end

function ns.ExecuteQuickAction(id)
    local action = resolve(id)
    local reason
    if not available(action) then
        reason = "Действие недоступно: проверьте загрузку нужного аддона."
    else
        reason = combatReason(action)
    end
    if reason then ns.PrintError(reason); return false, reason end
    local ok, result, detail = pcall(action.onClick)
    if not ok or result == false then
        reason = ok and ns.Util.SafeString(detail, "Действие не выполнено.")
            or "Не удалось открыть действие. Проверьте состояние аддона."
        if reason == "" then reason = "Действие не выполнено." end
        ns.PrintError(reason)
        return false, reason
    end
    return true
end

-- Shared entry point for module cards and embedded surfaces. The registry
-- rechecks availability, combat and access on every call.
function ns.RunQuickAction(id)
    return ns.ExecuteQuickAction(id)
end

local function trpReady()
    local api = TRP3_API
    return type(api) == "table" and type(api.register) == "table"
        and type(api.register.openPageByUnitID) == "function"
        and type(api.navigation) == "table" and type(api.navigation.openMainFrame) == "function"
        and type(api.globals) == "table" and type(api.globals.player_id) == "string"
end

ns.RegisterQuickAction({id="character", title="Характеристики", order=20, allowInCombat=true,
    icon="Interface\\Icons\\Ability_Warrior_OffensiveStance",
    isAvailable=function() return type(ToggleCharacter) == "function" end,
    onClick=function() ToggleCharacter("PaperDollFrame") end})
ns.RegisterQuickAction({id="profile", title="Описание персонажа", order=30, allowInCombat=true,
    icon="Interface\\Icons\\INV_Misc_Book_09", isAvailable=trpReady,
    onClick=function()
        TRP3_API.register.openPageByUnitID(TRP3_API.globals.player_id)
        TRP3_API.navigation.openMainFrame()
    end})
ns.RegisterQuickAction({id="barbershop", title="Парикмахерская", order=40,
    icon="Interface\\Icons\\INV_Misc_Comb_02",
    isAvailable=function() return type(SendChatMessage) == "function" and type(UnitName) == "function" end,
    onClick=function() return sendSelfCommand(".barbershop") end})

-- Player object tools. Both route fixed commands and stay usable outside combat;
-- permissions for the actual object actions remain server-side.
ns.RegisterQuickAction({id="collection", title="Коллекция объектов", order=45,
    icon="Interface\\Icons\\INV_Box_01", allowInCombat=false, staff=false,
    isAvailable=function()
        return collectionCommand()
            or (type(SendChatMessage) == "function" and type(UnitName) == "function")
    end,
    onClick=function()
        local api = _G.NobleNextCollection
        if api and api.UsesServerStorage and api.UsesServerStorage() and ns.OpenWorldWorkshop then
            return ns.OpenWorldWorkshop()
        end
        if collectionCommand() then
            SlashCmdList["NNCOLLECTION"]()
            return
        end
        return sendSelfCommand(".collection")
    end})
ns.RegisterQuickAction({id="worldsettings", title="Настройка мира", order=46,
    icon="Interface\\Icons\\Trade_Engineering", allowInCombat=false, staff=false,
    isAvailable=function() return type(SendChatMessage) == "function" and type(UnitName) == "function" end,
    isActive=function()
        -- The world settings mode is the active 1500020 player aura. Missing or
        -- throwing aura APIs (and test stubs) mean "off", never a broken action.
        if not (C_UnitAuras and type(C_UnitAuras.GetPlayerAuraBySpellID) == "function") then
            return false
        end
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, 1500020)
        return ok and not (issecretvalue and issecretvalue(aura)) and aura ~= nil
    end,
    onClick=function() return sendSelfCommand(".worldsettings") end})

-- Appearance is an embedded module, but it gets its own bar entry next to the
-- other player tools: the explicit action claims module:appearance so the
-- sidebar entry is not listed a second time. The click opens the compact
-- mini-window, exactly like a module quick action; a missing popout API (or a
-- refused popout) degrades to the full window instead of failing the click.
ns.RegisterQuickAction({id="appearance", title="Облики", order=44,
    icon="Interface\\Icons\\Spell_Nature_Polymorph", allowInCombat=true, staff=false,
    moduleId="appearance",
    isAvailable=function()
        return type(ns.modules) == "table" and ns.modules.appearance ~= nil
    end,
    onClick=function()
        if type(ns.PopoutModule) == "function" and ns.PopoutModule("appearance") ~= false then
            return true
        end
        return ns.ShowModule("appearance")
    end})

function ns.OpenQuickContextMenu(anchor)
    local launcher = ns.MinimapLauncher
    if not MenuUtil or not MenuUtil.CreateContextMenu then
        ns.PrintError("Быстрое меню недоступно. Откройте главное окно командой /nn.")
        return false
    end
    if launcher then launcher:CloseFlyout() end
    ns.CloseQuickContextMenu()
    contextMenu = MenuUtil.CreateContextMenu(anchor, function(_, root)
        -- Native menu frames are pooled. Never keep a released proxy that could
        -- later refer to another addon's menu; submenu releases share this hook.
        root:AddMenuReleasedCallback(function(menu)
            if contextMenu == menu then contextMenu = nil end
        end)
        root:CreateTitle("Меню")
        local section = 0
        for _, action in ipairs(ns.GetAvailableQuickActions()) do
            if menuVisible(action) then
                local group = action.requiredLevel >= 2 and 2 or action.requiredLevel >= 1 and 1 or 0
                if group ~= section then
                    root:CreateDivider()
                    root:CreateTitle(group == 1 and "Мастер (ДМ)"
                        or group == 2 and "Инструменты мира (ГМ)" or "Быстрые действия")
                    section = group
                end
                local id = action.id
                local item = root:CreateButton(action.title, function() ns.ExecuteQuickAction(id) end)
                item:SetEnabled(action.enabled)
                if action.disabledReason then
                    local reason = action.disabledReason
                    item:SetTooltip(function(tooltip) tooltip:AddLine(reason) end)
                end
            end
        end
        root:CreateDivider()
        if ns.OpenUISettings then
            root:CreateButton("Настройки NobleNext (разделы и ГМ)", function() ns.OpenUISettings() end)
        end
        if launcher then
            root:CreateButton("Настройки быстрых действий", function() launcher:OpenSettings() end)
        end
    end)
    return true
end

function NobleNext_OnAddonCompartmentClick(_, buttonName)
    if buttonName == "LeftButton" then
        if ns.MinimapLauncher then ns.MinimapLauncher:ToggleFlyout()
        else ns.OpenQuickContextMenu(AddonCompartmentFrame or UIParent) end
    elseif IsShiftKeyDown and IsShiftKeyDown() then
        ns.OpenQuickContextMenu(AddonCompartmentFrame or UIParent)
    else
        ns.ToggleMainFrame()
    end
end

function NobleNext_OnAddonCompartmentEnter(_, menuButton)
    GameTooltip:SetOwner(menuButton, "ANCHOR_LEFT")
    GameTooltip:AddLine("NobleNext")
    GameTooltip:AddLine("ЛКМ - быстрые действия", 0.8, 0.8, 0.8)
    GameTooltip:AddLine("ПКМ - главное окно", 0.8, 0.8, 0.8)
    GameTooltip:AddLine("Shift+ПКМ - все действия и настройки", 0.8, 0.8, 0.8)
    GameTooltip:Show()
end

function NobleNext_OnAddonCompartmentLeave() GameTooltip:Hide() end

if ns.Subscribe then
    ns.Subscribe("ACCESS_CHANGED", "NobleNextQuickContext", ns.CloseQuickContextMenu)
    ns.Subscribe("QUICK_ACTIONS_CHANGED", "NobleNextQuickContextRefresh", ns.CloseQuickContextMenu)
    ns.Subscribe("MODULES_VISIBILITY_CHANGED", "NobleNextQuickContextModules", ns.CloseQuickContextMenu)
end
