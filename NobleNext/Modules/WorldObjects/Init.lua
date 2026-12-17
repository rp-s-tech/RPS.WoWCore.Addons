-- Объекты мира: коллекция объектов и режим настройки мира.
-- Раздел доступен всем игрокам (requiredLevel = 0) и не требует прав ГМ/ДМ.
-- Сервер сам проверяет права на телепорт, записки и перемещение объектов.
local _, ns = ...

local WORLD_SETTINGS_AURA = 1500020
local SECTION_GAP = 12
local STATUS_ON = "Режим настройки: включён"
local STATUS_OFF = "Режим настройки: выключен"

local Ui = {}

local function Lib()
    local lib = ns and ns.NNL
    if lib then return lib end
    if LibStub then
        local ok, value = pcall(LibStub, "NobleNextLib-1.0", true)
        if ok and value then return value end
    end
    return {}
end

local function PrintError(message)
    if type(ns.PrintError) == "function" then
        ns.PrintError(message)
    else
        print("[NobleNext] " .. tostring(message))
    end
end

-- Режим настройки мира включён, пока на персонаже висит аура 1500020.
-- Любая ошибка клиентского API считается состоянием «выключено»: раздел
-- остаётся рабочим на старых клиентах и в тестовых стабах.
local function WorldSettingsActive()
    if not (C_UnitAuras and type(C_UnitAuras.GetPlayerAuraBySpellID) == "function") then
        return false
    end
    local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, WORLD_SETTINGS_AURA)
    return ok and not (issecretvalue and issecretvalue(aura)) and aura ~= nil
end

-- Карточки не дублируют игровую логику: они идут через тот же реестр быстрых
-- действий, который на клике перепроверяет доступность и бой.
local function RunQuickAction(id)
    if type(ns.RunQuickAction) == "function" then return ns.RunQuickAction(id) end
    if type(ns.ExecuteQuickAction) == "function" then return ns.ExecuteQuickAction(id) end
    PrintError("Быстрые действия недоступны. Откройте главное окно командой /nn.")
    return false
end

local function RefreshStatus()
    if not Ui.Status then return end
    local active = WorldSettingsActive()
    Ui.Status:SetText(active and STATUS_ON or STATUS_OFF)
    if Ui.Status.SetTextColor then
        if active then
            Ui.Status:SetTextColor(0.94, 0.82, 0.48)
        else
            Ui.Status:SetTextColor(0.62, 0.60, 0.55)
        end
    end
end

local function CreateSection(parent, title, height, offsetY)
    local Widgets = Lib().Widgets or {}
    local section
    if type(Widgets.CreateSection) == "function" then
        section = Widgets.CreateSection(parent, { title = title, height = height })
    else
        section = CreateFrame("Frame", nil, parent, "BackdropTemplate")
        section:SetHeight(height)
        local heading = section:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        heading:SetPoint("TOPLEFT", section, "TOPLEFT", 12, -8)
        heading:SetText(title)
        section.Title = heading
    end
    section:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -offsetY)
    section:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -offsetY)
    return section
end

local function CreateText(parent, text, top)
    local Widgets = Lib().Widgets or {}
    local label
    if type(Widgets.CreateLabel) == "function" then
        label = Widgets.CreateLabel(parent, { text = text })
    else
        label = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetText(text)
    end
    label:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, -top)
    label:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -12, -top)
    label:SetJustifyH("LEFT")
    if label.SetWordWrap then label:SetWordWrap(true) end
    return label
end

local function CreateActionButton(parent, text, width, tooltip, onClick)
    local Widgets = Lib().Widgets or {}
    if type(Widgets.CreateButton) == "function" then
        return Widgets.CreateButton(parent, {
            text = text,
            width = width,
            height = 26,
            variant = "secondary",
            tooltip = tooltip,
            onClick = onClick,
        })
    end
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 26)
    if button.SetText then button:SetText(text) end
    button:SetScript("OnClick", onClick)
    return button
end

local function Build(parent)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetAllPoints(parent)
    frame:Hide()
    Ui.Frame = frame

    local collection = CreateSection(frame, "Коллекция объектов", 116, 0)
    CreateText(collection, "Каталог всех объектов мира: поиск, избранное и быстрый переход к нужной записи.", 34)
    local open = CreateActionButton(collection, "Открыть коллекцию", 200,
        "Открыть коллекцию объектов", function() RunQuickAction("collection") end)
    open:SetPoint("BOTTOMLEFT", collection, "BOTTOMLEFT", 12, 12)
    Ui.Open = open

    local world = CreateSection(frame, "Настройка объектов мира", 150, 116 + SECTION_GAP)
    CreateText(world, "Телепорт к объектам, записки и перемещение своих объектов. Режим включается аурой настройки мира.", 34)
    Ui.Status = CreateText(world, "", 88)
    local toggle = CreateActionButton(world, "Переключить режим (.worldsettings)", 260,
        "Отправить команду переключения режима настройки мира",
        function() RunQuickAction("worldsettings") end)
    toggle:SetPoint("BOTTOMLEFT", world, "BOTTOMLEFT", 12, 12)
    Ui.Toggle = toggle

    -- Аура может появиться или исчезнуть, пока раздел открыт; OnShow обновляет
    -- статус после переключения раздела, потому что скрытые фреймы не получают
    -- события UNIT_AURA.
    frame:RegisterEvent("UNIT_AURA")
    frame:SetScript("OnEvent", function(_, event, unit)
        if event == "UNIT_AURA" and (unit == "player" or unit == nil) then RefreshStatus() end
    end)
    frame:SetScript("OnShow", RefreshStatus)
    RefreshStatus()
    return frame
end

local function InitWorldObjectsModule(parent)
    if not Ui.Frame then Build(parent) end
    if Ui.Frame then
        Ui.Frame:ClearAllPoints()
        Ui.Frame:SetAllPoints(parent)
    end
    RefreshStatus()
    return Ui.Frame
end

ns.RegisterModule({
    id = "worldobjects",
    title = "Объекты мира",
    tooltip = "Коллекция объектов и настройка мира",
    order = 25,
    group = "player",
    groupOrder = 5,
    groupLabel = "Игрок",
    icon = "Interface\\Icons\\INV_Box_01",
    requiredLevel = 0,
    init = InitWorldObjectsModule,
})
