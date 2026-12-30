-- Public shell, shared runtime and GUI adapters. Staff tools are optional packages.
local _, private = ...
local Lib = LibStub and LibStub("NobleNextLib-1.0", true)
if not Lib or (Lib.API_LEVEL or 0) < 5 then
    error("NobleNext requires NobleNextLib 0.3.182 (API_LEVEL >= 5).")
end
local ns = Lib.Runtime
setmetatable(private, {__index=ns, __newindex=ns})
_G.NobleNextAPI = ns
ns.ADDON_NAME = "NobleNext"
ns.ADDON_PREFIX = "NobleNext"

local NNL = Lib

if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    C_ChatInfo.RegisterAddonMessagePrefix(ns.ADDON_PREFIX)
end

-- ---------------------------------------------------------------------------
-- Debug helpers
-- ---------------------------------------------------------------------------
local function SafeCall(label, func, ...)
    local ok, result = pcall(func, ...)
    if not ok then
        print("|cffff0000[NobleNext ERROR]|r " .. label .. ": " .. tostring(result))
    end
    return ok, result
end

ns.GO_ADD_PATTERN = ">>%s*Add%s+Game%s+Object%s+'?%d+'?%s*%(([^%)]+)%)%s*%(GUID:%s*(%d+)%)"

local function OnGoSpawned(guid, name, entry)
    guid = ns.Util.SpawnId(guid)
    if not guid then return end
    entry = tonumber(entry)
    name = name or "?"
    ns.LastSpawnedGoGuid = guid
    ns.LastSpawnedGoName = name
    ns.LastSpawnedGoEntry = entry
    local mover = _G.NobleNextGobMover
    local accepted = not (mover and mover.SetTarget) or mover.SetTarget(guid, name, nil, entry) ~= false
    if accepted and ns.SelectionContext and ns.SelectionContext.SetGo then
        ns.SelectionContext.SetGo(guid, entry, name)
    end
    -- Единый fan-out для undo/прочих подписчиков (см. Core/Events.lua).
    if ns.Emit then
        ns.Emit("GO_SPAWNED", { guid = guid, name = name, entry = entry })
    end
end

-- Единственный парсер CHAT_MSG_SYSTEM для .gob add (GUID).
local gobSpawnFrame = CreateFrame("Frame")
gobSpawnFrame:RegisterEvent("CHAT_MSG_SYSTEM")
gobSpawnFrame:SetScript("OnEvent", function(_, _, msg)
    if not msg then return end
    local name, guid = msg:match(ns.GO_ADD_PATTERN)
    if guid then
        local entry = msg:match(">>%s*Add%s+Game%s+Object%s+'?(%d+)'?")
        OnGoSpawned(guid, name, entry)
    end
end)

-- ---------------------------------------------------------------------------
-- Theme / print (backed by NobleNextLib)
-- ---------------------------------------------------------------------------
ns.COLORS = NNL.Theme.COLORS

function ns.Color(name, text)
    return NNL.Theme.Color(name, text)
end

function ns.Print(msg)
    print(ns.Color("gold", "[" .. ns.ADDON_NAME .. "] ") .. msg)
end

function ns.PrintDebug(msg)
    if NobleNextDB and NobleNextDB.debug then
        print(ns.Color("gray", "[" .. ns.ADDON_NAME .. "|debug] ") .. msg)
    end
end

function ns.PrintError(msg)
    print(ns.Color("error", "[" .. ns.ADDON_NAME .. "] ") .. msg)
end

-- ---------------------------------------------------------------------------
-- CreateNG* adapters (compat shims -> NobleNextLib)
-- ---------------------------------------------------------------------------
function ns.CreateNGSection(parent, titleText, width, height)
    return NNL.Widgets.CreateSectionLegacy(parent, titleText, width, height)
end

function ns.CreateNGButton(parent, text, width, height, options)
    local config = {}
    for key, value in pairs(options or {}) do config[key] = value end
    config.text, config.width, config.height = text, width, height
    return NNL.Widgets.CreateButton(parent, config)
end

function ns.CreateNGLabel(parent, text, outline)
    return NNL.Widgets.CreateLabel(parent, { text = text, outline = outline })
end

function ns.CreateNGEditBox(parent, name, width, height, options)
    return NNL.Widgets.CreateEditBoxLegacy(parent, name, width, height, options)
end

function ns.CreateNGTab(parent, text, index, onClick)
    return NNL.Tabs.Create(parent, text, index, function(btn)
        if onClick then onClick(btn) end
    end)
end

function ns.SetNGTabSelected(btn, selected)
    return NNL.Tabs.SetSelected(btn, selected)
end

function ns.CreateMiniWindow(options)
    if NNL.Window and NNL.Window.CreateMini then
        return NNL.Window.CreateMini(options)
    end
    return nil
end

ns.Layout = NNL.Layout
ns.Confirm = NNL.Confirm
ns.NNL = NNL

-- ---------------------------------------------------------------------------
-- Saved variables / UI layout schema
-- ---------------------------------------------------------------------------
local LAYOUT_VERSION = 3
local SIDEBAR_W = 194
local DEFAULT_W, DEFAULT_H = 960, 620
local MIN_W, MIN_H = 820, 500 -- post-migration: enlarge + shrink (wider sidebar)
local MAX_W, MAX_H = 1400, 900
local ALLOW_SHRINK = true

local function DefaultWindow()
    return {
        width = DEFAULT_W,
        height = DEFAULT_H,
        point = "CENTER",
        relativePoint = "CENTER",
        x = 0,
        y = 0,
    }
end

local function ValidateWindow(win)
    if type(win) ~= "table" then return DefaultWindow() end
    local points = {
        CENTER = true, TOP = true, BOTTOM = true, LEFT = true, RIGHT = true,
        TOPLEFT = true, TOPRIGHT = true, BOTTOMLEFT = true, BOTTOMRIGHT = true,
    }
    local w = tonumber(win.width)
    local h = tonumber(win.height)
    local x = tonumber(win.x) or 0
    local y = tonumber(win.y) or 0
    if not w or not h or w ~= w or h ~= h then
        return DefaultWindow()
    end
    local point = points[win.point] and win.point or "CENTER"
    local rel = points[win.relativePoint] and win.relativePoint or point
    w = math.max(MIN_W, math.min(MAX_W, w))
    h = math.max(MIN_H, math.min(MAX_H, h))
    return {
        width = w,
        height = h,
        point = point,
        relativePoint = rel,
        x = x,
        y = y,
    }
end

local function EnsureDB()
    NobleNextDB = NobleNextDB or {}
    NobleNextCharDB = NobleNextCharDB or {}
    NobleNextDB.ui = NobleNextDB.ui or {}
    if NobleNextDB.ui.layoutVersion ~= LAYOUT_VERSION then
        NobleNextDB.ui.layoutVersion = LAYOUT_VERSION
        if not NobleNextDB.ui.window then
            NobleNextDB.ui.window = DefaultWindow()
        end
    end
    NobleNextDB.ui.window = ValidateWindow(NobleNextDB.ui.window)
    return NobleNextDB
end

local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("ADDON_LOADED")
initFrame:RegisterEvent("PLAYER_LOGIN")
initFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == "NobleNext" then
        EnsureDB()
    elseif event == "PLAYER_LOGIN" then
        EnsureDB()
    end
end)

function ns.ResetLayout()
    EnsureDB()
    NobleNextDB.ui.windowUserSized = false
    NobleNextDB.ui.window = DefaultWindow()
    if ns._shell and ns._shell.frame then
        local win = NobleNextDB.ui.window
        ns._shell.frame:ClearAllPoints()
        ns._shell.frame:SetSize(win.width, win.height)
        ns._shell.frame:SetPoint(win.point, UIParent, win.relativePoint, win.x, win.y)
    end
    if NNL.Window.RefreshResponsive then NNL.Window.RefreshResponsive() end
    ns.Print("Размер окна сброшен (/nn resetlayout).")
end

-- SetAllowShrink is exposed before BuildShell assigns the window; the forward
-- declaration keeps its shrink limits pointed at the local shell, not a global.
local shell

function ns.SetAllowShrink(enabled)
    ALLOW_SHRINK = enabled and true or false
    if enabled then
        MIN_W, MIN_H = 820, 500
        DEFAULT_W, DEFAULT_H = 960, 620
    else
        MIN_W, MIN_H = 960, 620
        DEFAULT_W, DEFAULT_H = 960, 620
    end
    if shell and shell.SetResizeLimits then
        shell:SetResizeLimits(MIN_W, MIN_H, MAX_W, MAX_H, ALLOW_SHRINK)
    end
end

-- ---------------------------------------------------------------------------
-- Module registry (stable id + legacy title keys)
-- ---------------------------------------------------------------------------
ns.modules = {} -- keyed by stable id
ns.modulesByTitle = {} -- legacy title -> id

local MODULE_DEFAULTS = {
    ["RP Фазы"] = { id = "phase", order = 100, group = "world", groupOrder = 10, groupLabel = "Мир", icon = "Interface/AddOns/NobleNext/Assets/Icons/Map", slash = "/nnphases" },
    ["POI"] = { title = "Точки интереса", id = "poi", order = 110, group = "world", groupOrder = 10, groupLabel = "Мир", icon = "Interface/AddOns/NobleNext/Assets/Icons/MapPin", slash = "/nnpoi" },
    ["Tele"] = { title = "Телепорты", id = "tele", order = 120, group = "world", groupOrder = 10, groupLabel = "Мир", icon = "Interface/AddOns/NobleNext/Assets/Icons/Portal", slash = "/nntele" },
    ["Gob Mover"] = { title = "Объекты", id = "gobmover", order = 200, group = "objects", groupOrder = 20, groupLabel = "Объекты", icon = "Interface/AddOns/NobleNext/Assets/Icons/Tools", slash = "/nngobmover" },
    ["GobGroup"] = { title = "Группы объектов", id = "gobgroup", order = 210, group = "objects", groupOrder = 20, groupLabel = "Объекты", icon = "Interface/AddOns/NobleNext/Assets/Icons/ObjectGroup", slash = "/nngobgroup" },
    ["Custom NPC"] = { title = "Шаблоны NPC", id = "customnpc", order = 220, group = "objects", groupOrder = 20, groupLabel = "Объекты", icon = "Interface/AddOns/NobleNext/Assets/Icons/Mannequin", slash = "/nncustomnpc" },
    ["NPC"] = { title = "Существа", id = "npc", order = 300, group = "creatures", groupOrder = 30, groupLabel = "Существа", icon = "Interface/AddOns/NobleNext/Assets/Icons/NPC", slash = "/nnnpc" },
    ["Армия"] = { id = "army", order = 310, group = "creatures", groupOrder = 30, groupLabel = "Существа", icon = "Interface/AddOns/NobleNext/Assets/Icons/Army", slash = "/nnarmy" },
    ["Спутник"] = { id = "pet", order = 320, group = "creatures", groupOrder = 30, groupLabel = "Существа", icon = "Interface/AddOns/NobleNext/Assets/Icons/Whistle", slash = "/nnpet" },
    ["Вейпоинты"] = { title = "Маршруты", id = "waypoints", order = 330, group = "creatures", groupOrder = 30, groupLabel = "Существа", icon = "Interface/AddOns/NobleNext/Assets/Icons/Route", slash = "/nnwaypoints" },
    ["Точки маршрута"] = { id = "Точки_маршрута", order = 335, group = "creatures", groupOrder = 30, groupLabel = "Существа", icon = "Interface/AddOns/NobleNext/Assets/Icons/Route" },
    ["Мастер"] = { id = "master", order = 400, group = "director", groupOrder = 40, groupLabel = "Режиссёр", icon = "Interface/AddOns/NobleNext/Assets/Icons/Rulebook", slash = "/nnmaster" },
    ["Команды"] = { id = "commands", order = 410, group = "director", groupOrder = 40, groupLabel = "Режиссёр", icon = "Interface/AddOns/NobleNext/Assets/Icons/Info", slash = "/nn commands" },
    -- Player-facing modules sort first (groupOrder 5 < Мир/Объекты/Существа/Режиссёр).
    ["Трансмог"] = { id = "transmog", order = 10, group = "player", groupOrder = 5, groupLabel = "Игрок", icon = "Interface/AddOns/NobleNext/Assets/Icons/Equipment", slash = "/nn transmog" },
    ["Ауры и эмоции"] = { id = "aurasemotes", order = 20, group = "player", groupOrder = 5, groupLabel = "Игрок", icon = "Interface/AddOns/NobleNext/Assets/Icons/Crystal", slash = "/nnaura" },
    -- Ids keep the values derived from the title before these entries existed.
    ["Бой 3d6"] = { id = "Бой_3d6", order = 510, group = "combat", groupOrder = 45, groupLabel = "Боёвка и RP", icon = "Interface/AddOns/NobleNext/Assets/Icons/BattleDice" },
    ["Предметы RP"] = { id = "Предметы_rp", order = 520, group = "combat", groupOrder = 45, groupLabel = "Боёвка и RP", icon = "Interface/AddOns/NobleNext/Assets/Icons/Treasure" },
}

local function ResolveModuleId(nameOrId)
    if not nameOrId then return nil end
    if ns.modules[nameOrId] then return nameOrId end
    return ns.modulesByTitle[nameOrId]
end

--- RegisterModule(title, init, tooltip) - legacy
--- RegisterModule({ id, title, init, ... }) - new
function ns.RegisterModule(nameOrSpec, initFunc, tooltip, requiredLevel, owner)
    local spec
    if type(nameOrSpec) == "table" then
        spec = nameOrSpec
    else
        local defaults = MODULE_DEFAULTS[nameOrSpec] or {}
        spec = {
            id = defaults.id or tostring(nameOrSpec):gsub("%s+", "_"):lower(),
            title = defaults.title or nameOrSpec,
            init = initFunc,
            tooltip = tooltip or nameOrSpec,
            order = defaults.order or 500,
            group = defaults.group or "other",
            groupOrder = defaults.groupOrder or 90,
            groupLabel = defaults.groupLabel,
            icon = defaults.icon,
            slash = defaults.slash,
        }
    end

    local id = spec.id
    if not id or not spec.init then
        ns.PrintError("RegisterModule: нужен id и init")
        return
    end

    local module = {
        id = id,
        title = spec.title or id,
        init = spec.init,
        tooltip = spec.tooltip or spec.title or id,
        order = spec.order or 500,
        group = spec.group or "other",
        groupOrder = spec.groupOrder or 90,
        groupLabel = spec.groupLabel,
        icon = spec.icon,
        slash = spec.slash,
        OnContentSizeChanged = spec.OnContentSizeChanged,
        open = spec.open,
        requiredLevel = math.max(tonumber(requiredLevel) or 0, tonumber(spec.requiredLevel) or 0),
        owner = owner or "NobleNext",
    }
    local previous = ns.modules[id]
    if previous then
        for key, value in pairs(module) do
            if previous[key] ~= value then
                ns.PrintError("RegisterModule: модуль уже зарегистрирован владельцем " .. previous.owner .. ": " .. id)
                return nil
            end
        end
        for key, value in pairs(previous) do
            if key ~= "frame" and module[key] ~= value then
                ns.PrintError("RegisterModule: изменение существующего модуля запрещено: " .. id)
                return nil
            end
        end
        return previous
    end
    if ns.modulesByTitle[module.title] and ns.modulesByTitle[module.title] ~= id then
        ns.PrintError("RegisterModule: заголовок уже используется: " .. module.title)
        return nil
    end
    ns.modules[id] = module
    ns.modulesByTitle[spec.title or id] = id
    -- Keep legacy module/slash callers working after presentation labels change.
    if type(nameOrSpec) == "string" then ns.modulesByTitle[nameOrSpec] = id end

    if ns._sidebar and not (ns.Extensions and ns.Extensions.IsLoading and ns.Extensions.IsLoading()) then
        ns._RebuildSidebar()
    end
    if ns.Emit and not (ns.Extensions and ns.Extensions.IsLoading and ns.Extensions.IsLoading()) then
        ns.Emit("QUICK_ACTIONS_CHANGED")
    end
    return module
end

-- ---------------------------------------------------------------------------
-- Module visibility (default-hidden staff/DM/GM functionality)
-- ---------------------------------------------------------------------------
local function VisibilityMap(create)
    local db = type(NobleNextDB) == "table" and NobleNextDB or nil
    local ui = db and type(db.ui) == "table" and db.ui or nil
    if create and not db then
        NobleNextDB = {}
        db = NobleNextDB
    end
    if create and not ui then
        db.ui = {}
        ui = db.ui
    end
    if not ui then return nil end
    if create and type(ui.modulesVisible) ~= "table" then ui.modulesVisible = {} end
    return type(ui.modulesVisible) == "table" and ui.modulesVisible or nil
end

function ns.IsStaffModule(mod)
    if type(mod) == "string" then
        local id = ResolveModuleId(mod)
        mod = id and ns.modules[id] or nil
    end
    return mod ~= nil and (tonumber(mod.requiredLevel) or 0) >= 1
end

function ns.IsModuleVisible(nameOrId)
    local id = ResolveModuleId(nameOrId) or nameOrId
    local mod = type(id) == "string" and ns.modules[id] or nil
    if not mod then return false end
    local map = VisibilityMap(false)
    local value = map and map[id]
    if type(value) == "boolean" then return value end
    return not ns.IsStaffModule(mod)
end

function ns.SetModuleVisible(nameOrId, visible)
    if type(visible) ~= "boolean" then return false end
    local id = ResolveModuleId(nameOrId) or nameOrId
    local mod = type(id) == "string" and ns.modules[id] or nil
    if not mod then return false end
    local map = VisibilityMap(true)
    if not map then return false end
    local changed = ns.IsModuleVisible(id) ~= visible
    map[id] = visible
    if changed then
        if ns.ApplyAccessVisibility then ns.ApplyAccessVisibility() end
        if ns.Emit then
            ns.Emit("MODULES_VISIBILITY_CHANGED", id, visible)
            ns.Emit("QUICK_ACTIONS_CHANGED")
        end
        if ns.LauncherEditMode and ns.LauncherEditMode.NotifyChanged then
            ns.LauncherEditMode:NotifyChanged()
        end
    end
    return true
end

function ns.SetAllStaffModulesVisible(visible)
    visible = visible and true or false
    local map = VisibilityMap(true)
    if not map then return false end
    local changed = false
    for id, mod in pairs(ns.modules) do
        if ns.IsStaffModule(mod) and ns.IsModuleVisible(id) ~= visible then
            map[id] = visible
            changed = true
        end
    end
    if changed then
        if ns.ApplyAccessVisibility then ns.ApplyAccessVisibility() end
        if ns.Emit then
            ns.Emit("MODULES_VISIBILITY_CHANGED")
            ns.Emit("QUICK_ACTIONS_CHANGED")
        end
        if ns.LauncherEditMode and ns.LauncherEditMode.NotifyChanged then
            ns.LauncherEditMode:NotifyChanged()
        end
    end
    return true
end

function ns.GetConfigurableModules()
    local result = {}
    for id, mod in pairs(ns.modules) do
        result[#result+1] = {
            id = id,
            title = mod.title,
            groupLabel = mod.groupLabel,
            requiredLevel = tonumber(mod.requiredLevel) or 0,
            isStaff = ns.IsStaffModule(mod),
            visible = ns.IsModuleVisible(id),
            order = tonumber(mod.order) or 500,
        }
    end
    table.sort(result, function(a, b)
        if a.isStaff ~= b.isStaff then return not a.isStaff end
        if a.requiredLevel ~= b.requiredLevel then return a.requiredLevel < b.requiredLevel end
        if a.order ~= b.order then return a.order < b.order end
        return tostring(a.id) < tostring(b.id)
    end)
    return result
end

-- ---------------------------------------------------------------------------
-- Shell (NobleNextLib Window + Navigation sidebar)
-- ---------------------------------------------------------------------------
-- shell is forward-declared above ns.SetAllowShrink.
local sidebar
local contentFrame
local currentModuleId
local menuHint
local popoutWindows = {}

-- «Облики» держат единственное 3D-превью в отдельном втором мини-окне.
-- Оболочка сообщает модулю о popout/dock/закрытии, чтобы колонка превью
-- переезжала между правым краем раздела и вторым мини-окном.
local function SetAppearancePopout(id, isPopout, pop)
    if id ~= "appearance" then return end
    local appearance = ns.Appearance
    if not appearance or type(appearance.SetPopoutMode) ~= "function" then return end
    SafeCall("SetPopoutMode appearance", appearance.SetPopoutMode, isPopout == true, pop)
end

local function DockModuleInternal(id)
    SetAppearancePopout(id, false)
    local mod = id and ns.modules[id]
    local pop = id and popoutWindows[id]
    if pop then
        pop:Hide()
    end
    if mod and mod.frame and contentFrame then
        if mod.frame.SetParent then
            mod.frame:SetParent(contentFrame)
        end
        mod.frame:ClearAllPoints()
        mod.frame:SetAllPoints(contentFrame)
    end
end

function ns.DockModule(nameOrId)
    local id = ResolveModuleId(nameOrId) or nameOrId
    if not id then return false end
    if id == "gobmover" and NobleNextDB and NobleNextDB.ui then
        NobleNextDB.ui.gobFloating = false
    end
    if id == "gobmover" and _G.NobleNextGobMover and _G.NobleNextGobMover.CloseMiniSuite then
        _G.NobleNextGobMover.CloseMiniSuite()
    end
    -- Возврат в общее окно: второе мини-окно превью прячется.
    SetAppearancePopout(id, false)
    DockModuleInternal(id)
    return ns.ShowModule(id)
end

function ns.PopoutModule(nameOrId)
    local id = ResolveModuleId(nameOrId) or currentModuleId
    local module = id and ns.modules[id]
    if not module then
        ns.PrintError("Модуль для мини-окна не выбран.")
        return false
    end

    if id == "gobmover" and _G.NobleNextGobMover and _G.NobleNextGobMover.OpenMiniSuite then
        if shell and shell:IsShown() then
            shell:Hide()
        end
        _G.NobleNextGobMover.OpenMiniSuite()
        return true
    end

    if not NNL.Window or not NNL.Window.CreateMini then
        return false
    end

    local pop = popoutWindows[id]
    if not pop then
        pop = NNL.Window.CreateMini({
            name = "NobleNextPopout_" .. tostring(id),
            title = module.title or id,
            icon = module.icon,
            width = 640,
            height = 480,
            strata = "HIGH",
            closeOnEscape = false,
            headerButtonText = "В окно",
            headerButtonWidth = 58,
            headerButtonTooltip = "Вернуть этот раздел в общее окно NobleNext",
            onHeaderButton = function()
                ns.DockModule(id)
            end,
            onClose = function()
                -- Закрытие главного мини-окна уводит и окно превью.
                SetAppearancePopout(id, false)
                if contentFrame and module.frame then
                    if module.frame.SetParent then
                        module.frame:SetParent(contentFrame)
                    end
                    module.frame:ClearAllPoints()
                    module.frame:SetAllPoints(contentFrame)
                    module.frame:Hide()
                end
            end,
        })
        -- Любое скрытие главного мини-окна (кнопка, Dock, смена доступа)
        -- возвращает окно превью «Обликов» обратно в раздел.
        if id == "appearance" and pop.frame and pop.frame.HookScript then
            pop.frame:HookScript("OnHide", function()
                SetAppearancePopout(id, false)
            end)
        end
        popoutWindows[id] = pop
    end

    local host = pop:GetContent()
    if not module.frame then
        SafeCall("Init module " .. id, function()
            module.frame = module.init(host)
        end)
    end
    if module.frame then
        if module.frame.SetParent then
            module.frame:SetParent(host)
        end
        module.frame:ClearAllPoints()
        module.frame:SetAllPoints(host)
        module.frame:Show()
    end

    if shell and currentModuleId == id then
        shell:Hide()
    end
    pop:Show()
    -- Мини-окно: раздел занимает всю ширину, превью уезжает во второе окно.
    SetAppearancePopout(id, true, pop)
    local w, h = host:GetWidth(), host:GetHeight()
    local bp = NNL.Layout.GetBreakpoint(w)
    if module.OnContentSizeChanged then
        SafeCall("OnContentSizeChanged " .. id, module.OnContentSizeChanged, module, w, h, bp)
    elseif module.frame and module.frame.OnContentSizeChanged then
        SafeCall("frame.OnContentSizeChanged " .. id, module.frame.OnContentSizeChanged, module.frame, w, h, bp)
    end
    return true, pop
end

local function PersistWindow()
    if not shell or not shell.frame then return end
    EnsureDB()
    local f = shell.frame
    local anchor, relative, relativeAnchor, offsetX, offsetY = f:GetPoint(1)
    if relative == nil or relative == UIParent then
        NobleNextDB.ui.window = ValidateWindow({width=f:GetWidth(), height=f:GetHeight(),
            point=anchor, relativePoint=relativeAnchor, x=offsetX, y=offsetY})
        return
    end
    -- Normalize to TOPLEFT/UIParent so clamp/drag never restore a bad relativeTo.
    local left = f:GetLeft()
    local top = f:GetTop()
    local parent = UIParent
    if left and top and parent then
        local pLeft, pTop = parent:GetLeft() or 0, parent:GetTop() or 0
        local x = left - pLeft
        local y = top - pTop
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
        NobleNextDB.ui.window = ValidateWindow({
            width = f:GetWidth(),
            height = f:GetHeight(),
            point = "TOPLEFT",
            relativePoint = "TOPLEFT",
            x = x,
            y = y,
        })
        return
    end
    local point, _, relativePoint, x, y = f:GetPoint(1)
    NobleNextDB.ui.window = ValidateWindow({
        width = f:GetWidth(),
        height = f:GetHeight(),
        point = point or "CENTER",
        relativePoint = relativePoint or "CENTER",
        x = x or 0,
        y = y or 0,
    })
end

local function NotifyContentResize()
    if not contentFrame then return end
    local w, h = contentFrame:GetWidth(), contentFrame:GetHeight()
    local bp = NNL.Layout.GetBreakpoint(w)
    for id, mod in pairs(ns.modules) do
        if mod.frame and mod.frame:IsShown() then
            if mod.OnContentSizeChanged then
                SafeCall("OnContentSizeChanged " .. id, mod.OnContentSizeChanged, mod, w, h, bp)
            elseif mod.frame.OnContentSizeChanged then
                SafeCall("frame.OnContentSizeChanged " .. id, mod.frame.OnContentSizeChanged, mod.frame, w, h, bp)
            end
        end
    end
end

local function BuildShell()
    EnsureDB()
    local win = NobleNextDB.ui.window

    shell = NNL.Window.Create({
        name = "NobleNextFrame",
        title = "NobleNext",
        width = win.width,
        height = win.height,
        sidebarWidth = SIDEBAR_W,
        strata = "HIGH",
        closeOnEscape = true,
        resizable = true,
        allowShrink = ALLOW_SHRINK,
        minWidth = MIN_W,
        minHeight = MIN_H,
        maxWidth = MAX_W,
        maxHeight = MAX_H,
        defaultWidth = DEFAULT_W,
        defaultHeight = DEFAULT_H,
        onSizeChanged = function()
            NotifyContentResize()
        end,
        onResizeStop = function()
            NobleNextDB.ui.windowUserSized = true
            PersistWindow()
            NotifyContentResize()
        end,
        popoutText = "Мини-окно",
        onSettings = function() if ns.OpenUISettings then ns.OpenUISettings() end end,
        onPopout = function()
            if currentModuleId then
                ns.PopoutModule(currentModuleId)
            elseif _G.NobleNextGobMover and _G.NobleNextGobMover.OpenMiniSuite then
                shell:Hide()
                _G.NobleNextGobMover.OpenMiniSuite()
            end
        end,
    })

    shell.frame:ClearAllPoints()
    shell.frame:SetPoint(win.point, UIParent, win.relativePoint, win.x, win.y)
    -- PanelDragBar does not fire frame OnDragStop; Window.lua calls frame._onDragStop.
    shell.frame._onDragStop = PersistWindow
    shell.frame:HookScript("OnHide", PersistWindow)

    contentFrame = shell:GetContent()
    menuHint = contentFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    menuHint:SetPoint("TOPLEFT", contentFrame, "TOPLEFT", 20, -24)
    menuHint:SetPoint("TOPRIGHT", contentFrame, "TOPRIGHT", -20, -24)
    menuHint:SetJustifyH("LEFT")
    menuHint:SetText("Выберите раздел в меню слева.")
    ns._shell = shell
    ns._contentFrame = contentFrame

    sidebar = NNL.Navigation.CreateSidebar(shell:GetSidebar(), {
        width = SIDEBAR_W,
        onSelect = function(id)
            ns.ShowModule(id)
        end,
        onSecondarySelect = function(id)
            ns.PopoutModule(id)
        end,
    })
    NNL.Layout.Fill(sidebar, shell:GetSidebar(), { left = 0, right = 0, top = 0, bottom = 0 })
    ns._sidebar = sidebar
end

function ns._RebuildSidebar()
    if not sidebar then return end
    local items = {}
    for _, mod in pairs(ns.modules) do
        if ns.IsModuleVisible(mod.id) then
            table.insert(items, {
                id = mod.id,
                title = mod.title,
                tooltip = mod.tooltip,
                icon = mod.icon,
                slash = mod.slash,
                order = mod.order,
                group = mod.group,
                groupOrder = mod.groupOrder,
                groupLabel = mod.groupLabel,
            })
        end
    end
    table.sort(items, function(a, b)
        if a.groupOrder ~= b.groupOrder then return a.groupOrder < b.groupOrder end
        if a.order ~= b.order then return a.order < b.order end
        return tostring(a.id) < tostring(b.id)
    end)
    sidebar:SetItems(items)
    if menuHint and #items > 0 then
        menuHint:SetText("Выберите раздел в меню слева.")
    end
    if currentModuleId then
        sidebar:Select(currentModuleId, true)
    end
end

function ns.GetContentFrame()
    return contentFrame
end

function ns.ShowModule(name)
    local id = ResolveModuleId(name)
    local module = id and ns.modules[id]
    if not module then
        ns.PrintError("Модуль не найден: " .. tostring(name))
        return
    end

    -- An external module owns its real window and selection.
    if module.open then
        local ok, result = SafeCall("Open module " .. id, module.open)
        if ok and result ~= false then
            if shell then shell:Hide() end
            return true
        end
        return false
    end

    if id == "gobmover" and NobleNextDB and NobleNextDB.ui and NobleNextDB.ui.gobFloating
        and _G.NobleNextGobMover and _G.NobleNextGobMover.OpenMiniSuite
        and not (shell and shell:IsShown()) then
        _G.NobleNextGobMover.OpenMiniSuite()
        return true
    end

    if not shell then
        SafeCall("BuildShell", BuildShell)
        ns._RebuildSidebar()
    end
    if not shell or not contentFrame then
        ns.PrintError("Не удалось создать окно NobleNext.")
        return
    end

    if popoutWindows[id] and popoutWindows[id]:IsShown() then
        DockModuleInternal(id)
    end

    if not module.frame then
        SafeCall("Init module " .. id, function()
            module.frame = module.init(contentFrame)
            if module.frame then
                module.frame:ClearAllPoints()
                module.frame:SetAllPoints(contentFrame)
            end
        end)
    elseif module.frame then
        if module.frame.SetParent then
            module.frame:SetParent(contentFrame)
        end
        module.frame:ClearAllPoints()
        module.frame:SetAllPoints(contentFrame)
    end

    for modId, mod in pairs(ns.modules) do
        if mod.frame then
            mod.frame:SetShown(modId == id)
        end
    end

    currentModuleId = id
    if menuHint then menuHint:Hide() end
    EnsureDB()
    NobleNextDB.ui.lastModuleId = id
    if sidebar then
        sidebar:Select(id, true)
    end
    shell:Show()
    NotifyContentResize()
end

function ns.ToggleMainFrame()
    if ns.ApplyAccessVisibility then ns.ApplyAccessVisibility() end
    if not shell then
        SafeCall("BuildShell", BuildShell)
        ns._RebuildSidebar()
    end
    if not shell then
        ns.PrintError("Не удалось создать окно NobleNext.")
        return
    end
    if shell:IsShown() then
        shell:Hide()
        return
    end
    if not currentModuleId then
        EnsureDB()
        local last = NobleNextDB.ui.lastModuleId
        -- The launcher restores only embedded pages. Opening an external window
        -- is a separate, explicit action; external modules must not hijack /nn/minimap.
        if last and ns.modules[last] and not ns.modules[last].open
            and ns.IsModuleVisible(last) then
            ns.ShowModule(last)
            return
        end
        local first
        for id, mod in pairs(ns.modules) do
            if not mod.open and ns.IsModuleVisible(id)
                and (not first or (mod.order or 500) < (ns.modules[first].order or 500)) then
                first = id
            end
        end
        if first then
            ns.ShowModule(first)
            return
        end
        if menuHint then
            menuHint:SetText("Нет видимых разделов. Включите их в настройках NobleNext: Настройки -> Модификация -> NobleNext.")
            menuHint:Show()
        end
    end
    shell:Show()
end

function ns.ApplyAccessVisibility()
    for id, mod in pairs(ns.modules) do
        if not ns.IsModuleVisible(id) then
            if mod.frame then mod.frame:Hide() end
            if popoutWindows[id] then popoutWindows[id]:Hide() end
            if id == "gobmover" and _G.NobleNextGobMover and _G.NobleNextGobMover.CloseMiniSuite then
                _G.NobleNextGobMover.CloseMiniSuite()
            end
            if currentModuleId == id then
                currentModuleId=nil
                if shell then shell:Hide() end
            end
        end
    end
    ns._RebuildSidebar()
end

-- Kept as an alias for callers that prefer the module-oriented name.
ns.ApplyModuleVisibility = ns.ApplyAccessVisibility

-- Build shell/menu after modules register (same tick end).
C_Timer.After(0, function()
    SafeCall("BuildShell", BuildShell)
    SafeCall("RebuildSidebar", ns._RebuildSidebar)
end)

-- ---------------------------------------------------------------------------
-- AIO Bridge
-- ---------------------------------------------------------------------------
function ns.GetAIO()
    return _G.AIO
end

function ns.IsAIOReady()
    local AIO = ns.GetAIO()
    return AIO and AIO.Handle
end

function ns.AIOHandle(handlerName, methodName, ...)
    if type(handlerName) ~= "string" or handlerName == "" then
        ns.PrintError("AIOHandle: пустое имя handler.")
        return false
    end
    if type(methodName) ~= "string" or methodName == "" then
        ns.PrintError("AIOHandle: пустое имя method.")
        return false
    end
    local AIO = ns.GetAIO()
    if not AIO or not AIO.Handle then
        ns.PrintError("AIO не загружен. Убедитесь, что аддон AIO_Client установлен и включен.")
        return false
    end
    ns.PrintDebug(string.format("AIO -> %s.%s", handlerName, methodName))
    -- AIO.Handle returns (msg, sendOk, reason): sendOk is false when the message
    -- could not leave the client (lockdown, secret name, C_ChatInfo failure).
    local ok, msgOrErr, sendOk, reason = pcall(AIO.Handle, handlerName, methodName, ...)
    if not ok then
        ns.PrintError(string.format("AIO %s.%s: %s", handlerName, methodName, tostring(msgOrErr)))
        return false
    end
    if sendOk == false then
        ns.PrintError(string.format("AIO %s.%s: сообщение не отправлено (%s)",
            handlerName, methodName, tostring(reason or msgOrErr or "unknown")))
        return false
    end
    return true
end

-- Client-side byte budget for one chat message, including the command prefix.
local CHAT_CHUNK_BYTES = 255
ns.CHAT_CHUNK_BYTES = CHAT_CHUNK_BYTES

-- The legacy global is optional. A denied send may already have reached the
-- client, so never retry it through another API or replace Blizzard globals.
local function SendWhisperPart(send, ...)
    local ok, result = pcall(send, ...)
    return ok and not (issecretvalue and issecretvalue(result)) and result ~= false
end

-- Long speech commands are split client-side so every part keeps its command
-- prefix; ChatThrottleLib (shipped with UnlimitedChatMessage) paces them out
-- when present. Without it the parts are sent directly with a small delay.
local function SendSpeechChunks(chunks, target, send)
    local throttle = _G.ChatThrottleLib
    if throttle and type(throttle.SendChatMessage) == "function" then
        for _, chunk in ipairs(chunks) do
            if not SendWhisperPart(throttle.SendChatMessage, throttle, "ALERT", "NobleNext", chunk, "WHISPER", nil, target) then
                return false
            end
        end
        return true
    end
    if not SendWhisperPart(send, chunks[1], "WHISPER", nil, target) then return false end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        for i = 2, #chunks do
            C_Timer.After(0.15 * (i - 1), function()
                SendWhisperPart(send, chunks[i], "WHISPER", nil, target)
            end)
        end
        return true
    end
    for i = 2, #chunks do
        if not SendWhisperPart(send, chunks[i], "WHISPER", nil, target) then return false end
    end
    return true
end

local persistenceRoutes = {
    { "^npc%s+set%s+phase%s+", "npc-phase " },
    { "^npc%s+set%s+phasegroup%s+", "npc-phasegroup " },
    { "^gobject%s+set%s+phase%s+", "go-phase " },
    { "^wp%s+add%s+", "wp-add " },
}

local function normalizeGmCommand(cmd)
    if (issecretvalue and issecretvalue(cmd)) or cmd == nil then return nil end
    cmd = tostring(cmd):match("^%s*(.-)%s*$")
    if cmd == "" then return nil end
    cmd = cmd:gsub("^[%./]+", "")
    if cmd == "" then return nil end
    -- Use the isolated server extension for operations with explicit persistence.
    for _, route in ipairs(persistenceRoutes) do
        local _, last = cmd:lower():find(route[1])
        if last then return ".rps persist " .. route[2] .. cmd:sub(last + 1) end
    end
    if cmd:lower():match("^wp%s+add$") then return ".rps persist wp-add" end
    local key = cmd:match("^[Cc][Nn][Pp][Cc]%s+[Ss][Pp][Aa][Ww][Nn]%s+(%S+)$")
    if key and key:lower() ~= "temp" then return ".rps persist cnpc-spawn " .. key end
    return "." .. cmd
end

function ns.SendGmWhisper(cmd)
    local text = normalizeGmCommand(cmd)
    if not text then return false end
    -- Only these read-only requests have structured replies. An RBAC denial
    -- must never turn a background query into a normal chat whisper.
    if text == ".poi sync" or text == ".gobject group capabilities" or text == ".gdecor filter" then
        local name = UnitName and UnitName("player")
        if (issecretvalue and issecretvalue(name)) or type(name) ~= "string" or name == ""
            or not C_ChatInfo or not C_ChatInfo.SendAddonMessage then return false end
        local echo = text == ".poi sync" and "NPOI" or text == ".gdecor filter" and "NWPK" or "NGCP"
        local ok, result = pcall(C_ChatInfo.SendAddonMessage, "TrinityCore", "i" .. echo .. text:sub(2), "WHISPER", name)
        local codes = Enum and Enum.SendAddonMessageResult
        return ok and not (issecretvalue and issecretvalue(result)) and result ~= false
            and (not codes or type(result) ~= "number" or result == codes.Success)
    end
    local send = C_ChatInfo and C_ChatInfo.SendChatMessage
    if type(send) ~= "function" then send = SendChatMessage end
    if type(send) ~= "function" or type(UnitName) ~= "function" then
        ns.PrintError("SendChatMessage недоступен.")
        return false
    end
    local target = UnitName("player")
    if issecretvalue and issecretvalue(target) then target = nil end
    if type(target) ~= "string" or target == "" then
        ns.PrintError("Не удалось определить имя персонажа для whisper.")
        return false
    end
    ns.PrintDebug("GM whisper -> " .. text)
    local util = ns.Util
    if (#text > ns.CHAT_CHUNK_BYTES or text:find("\n", 1, true)) and util
        and type(util.ExtractSpeechPrefix) == "function"
        and type(util.SplitPrefixedMessage) == "function" then
        local prefix, body = util.ExtractSpeechPrefix(text)
        if prefix then
            local chunks = util.SplitPrefixedMessage(prefix, body, ns.CHAT_CHUNK_BYTES)
            if type(chunks) == "table" and #chunks > 1 then
                return SendSpeechChunks(chunks, target, send)
            end
        end
    end
    return SendWhisperPart(send, text, "WHISPER", nil, target)
end

function ns.RunGmCommand(cmd)
    return ns.SendGmWhisper(cmd)
end

-- ---------------------------------------------------------------------------
-- Slash command
-- ---------------------------------------------------------------------------
function ns.PrintStatus()
    local access=ns.Access and ns.Access.GetStatus() or {}
    local visible, total = 0, 0
    for id in pairs(ns.modules or {}) do
        total = total + 1
        if ns.IsModuleVisible(id) then visible = visible + 1 end
    end
    ns.Print("Комплект "..tostring(NNL.VERSION).."; доступ: "..tostring(access.state or "open")
        ..". Права проверяет сервер; видимых разделов: "..visible.." из "..total..".")
    for _,package in ipairs(ns.Extensions and ns.Extensions.GetStatus() or {}) do
        ns.Print(package.name..": "..package.state..(package.reason and (" ("..package.reason..")") or ""))
    end
    ns.Print("Разделы и ГМ-функционал: /nn settings. Расширения: /nn status retry.")
    local launcher = ns.MinimapLauncher
    local button = launcher and launcher.button
    ns.Print("Иконка: " .. (not button and "не создана" or (button:IsShown() and "показана" or "скрыта"))
        .. "; восстановление: /nn minimap reset.")
end

local function NobleNextSlashHandler(msg)
    msg = msg or ""
    local cmd, rest = msg:match("^%s*(%S*)%s*(.-)%s*$")
    cmd = (cmd or ""):lower()
    rest = rest or ""
    if cmd == "" or cmd == "menu" then
        ns.ToggleMainFrame()
    elseif cmd == "minimap" then
        local launcher = ns.MinimapLauncher
        if not launcher then ns.PrintError("Иконка ещё не загружена."); return end
        local action = rest:lower()
        if action == "reset" then
            if launcher:ResetPosition() then
                ns.Print("Иконка показана; положение сброшено под миникарту.")
            else
                ns.PrintError("Не удалось восстановить иконку. Завершите бой и повторите /nn minimap reset.")
            end
        elseif action == "lock" then launcher:SetEditMode(false)
        elseif action == "edit" then launcher:OpenSettings()
        else ns.Print("Иконка: /nn minimap reset, /nn minimap lock, /nn minimap edit.") end
    elseif cmd == "scale" or cmd == "settings" then
        if ns.OpenUISettings then ns.OpenUISettings() end
    elseif cmd == "status" then
        if rest:lower()=="retry" and ns.Extensions then
            ns.Extensions.LoadAllowed()
        end
        ns.PrintStatus()
    elseif cmd == "commands" or cmd == "cmds" then
        if ns.ShowCommandsBrowser then
            ns.ShowCommandsBrowser(rest)
        else
            ns.PrintError("Браузер команд не загружен (GM/Commands/Browser.lua).")
        end
    elseif cmd == "debug" then
        EnsureDB()
        NobleNextDB.debug = not NobleNextDB.debug
        ns.Print("debug mode: " .. (NobleNextDB.debug and "ON" or "OFF"))
    elseif cmd == "transmog" then
        ns.ShowModule("transmog")
    elseif cmd == "gobgroup" then
        ns.ShowModule("gobgroup")
    elseif cmd == "resetlayout" then
        ns.ResetLayout()
    elseif cmd == "help" then
        ns.Print("Команды: /nn, /nn status, /nn settings, /nn resetlayout, /nn transmog.")
        ns.Print("Иконка: /nn minimap reset | lock | edit. ЛКМ - быстрые действия. ПКМ - главное окно. Shift+ПКМ - все действия и настройки.")
        ns.Print("ДМ: /nnmaster, /nnarmy, /nnpet, /nnphases, /nn commands")
        ns.Print("ГМ: /nngobmover, /nngobgroup, /nnnpc, /nnpoi, /nntele, /nnwaypoints")
        ns.Print("Служебные разделы скрыты по умолчанию: Настройки -> Модификация -> NobleNext.")
        ns.Print("Отладка AIO: /nn debug")
    end
end

local function RegisterSlashCommands()
    if ns.RegisterSlashCommand then
        ns.RegisterSlashCommand("NOBLENEXT", NobleNextSlashHandler, { "nn", "noblenext" })
    elseif RegisterNewSlashCommand then
        RegisterNewSlashCommand(NobleNextSlashHandler, "nn", "noblenext")
    else
        SLASH_NOBLENEXT1 = "/nn"
        SLASH_NOBLENEXT2 = "/noblenext"
        SlashCmdList["NOBLENEXT"] = NobleNextSlashHandler
    end
end

C_Timer.After(0, RegisterSlashCommands)

ns.Print("Core loaded (NobleNextLib " .. tostring(NNL.VERSION) .. "). /nn для меню.")
