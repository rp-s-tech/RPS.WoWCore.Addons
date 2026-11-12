local Lib = LibStub("NobleNextLib-1.0")
local ns, Window, Widgets = Lib.Runtime, Lib.Window, Lib.Widgets
local panel, category, fallback, legacyRegistered
local modes = {{"auto", "Авто (по экрану)"}, {"compact", "Компактный (малый экран)"},
    {"standard", "Стандартный"}, {"spacious", "Просторный (широкий экран)"}}

local function Preferences()
    NobleNextDB = NobleNextDB or {}
    NobleNextDB.ui = NobleNextDB.ui or {}
    local ui = NobleNextDB.ui
    local valid = false
    for _, mode in ipairs(modes) do if ui.densityMode == mode[1] then valid = true end end
    if not valid then ui.densityMode = "auto" end
    for _, setting in ipairs({{"mainWindowScale", 0.75, 1.25, 1}, {"miniWindowScale", 0.70, 1.15, 0.85}}) do
        local value = tonumber(ui[setting[1]]) or setting[4]
        if value ~= value then value = setting[4] end
        ui[setting[1]] = math.max(setting[2], math.min(setting[3], math.floor(value*20+0.5)/20))
    end
    if ui.mapperMiniCompact == nil then ui.mapperMiniCompact = true end
    if ui.windowUserSized == nil then
        ui.windowUserSized = ui.window ~= nil and (ui.window.width ~= 960 or ui.window.height ~= 620)
    end
    return ui
end
Window.preferencesProvider = Preferences

local function Apply()
    Window.RefreshResponsive()
    if ns.Emit then ns.Emit("UI_LAYOUT_CHANGED") end
end

Window.setMiniScale = function(value)
    Preferences().miniWindowScale = value
    Preferences()
    Apply()
    if panel and panel.refresh then panel.refresh() end
end

local function RegisterPanel()
    if category or legacyRegistered then return end
    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
        local ok, registered = pcall(Settings.RegisterCanvasLayoutCategory, panel, "NobleNext")
        if ok and registered then
            local added = pcall(Settings.RegisterAddOnCategory, registered)
            if added then category = registered end
        end
    elseif InterfaceOptions_AddCategory then
        legacyRegistered = pcall(InterfaceOptions_AddCategory, panel)
    end
end

local function EnsurePanel()
    if panel then return panel end
    panel = CreateFrame("Frame", "NobleNextInterfaceSettings", UIParent)
    panel.name = "NobleNext"
    panel:Hide()
    local title = Widgets.CreateLabel(panel, {text="Интерфейс NobleNext", outline=true})
    title:SetPoint("TOPLEFT", 20, -20)
    local densityLabel = Widgets.CreateLabel(panel, {text="Размер интерфейса"})
    densityLabel:SetPoint("TOPLEFT", 20, -54)
    local dropdown = Widgets.CreateDropdown(panel, {width=320, menu=function(_, root)
        for _, mode in ipairs(modes) do
            root:CreateRadio(mode[2], function(value) return Preferences().densityMode == value end,
                function(value) Preferences().densityMode = value; Apply(); panel.refresh() end, mode[1])
        end
    end})
    dropdown:SetPoint("TOPLEFT", 20, -76)
    local fields, labels = {}, {}
    local function ScaleField(key, text, low, high, y)
        local label = Widgets.CreateLabel(panel, {text=text})
        label:SetPoint("TOPLEFT", 20, y)
        label:SetWordWrap(true)
        labels[key] = label
        local box = Widgets.CreateEditBox(panel, {width=110, numericStep=5, min=low, max=high,
            onStep=function(_, value) Preferences()[key] = value/100; Apply() end})
        box:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -20, y+4)
        box:SetScript("OnEnterPressed", function(self)
            local value = tonumber(self:GetText())
            if value then Preferences()[key] = math.max(low, math.min(high, math.floor(value/5+0.5)*5))/100 end
            self:ClearFocus(); Apply(); panel.refresh()
        end)
        fields[key] = box
    end
    ScaleField("mainWindowScale", "Масштаб главного окна (%)", 75, 125, -126)
    ScaleField("miniWindowScale", "Масштаб мини-окон маппера (%)", 70, 115, -172)
    local compact = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    compact:SetSize(26, 26)
    compact:SetPoint("TOPLEFT", 20, -214)
    local text = Widgets.CreateLabel(compact, {text="Компактные мини-окна маппера"})
    text:SetPoint("LEFT", compact, "RIGHT", 4, 0)
    compact:SetScript("OnClick", function(self)
        Preferences().mapperMiniCompact = self:GetChecked() == true
        Apply()
    end)
    local reset = Widgets.CreateButton(panel, {text="Сбросить положение окон", width=260, height=26})
    reset:SetPoint("TOPLEFT", 20, -264)
    reset:SetScript("OnClick", function()
        Preferences().windowUserSized = false
        if ns.ResetLayout then ns.ResetLayout() end
        Window.RefreshResponsive(true)
        if ns.Emit then ns.Emit("UI_LAYOUT_CHANGED", true) end
    end)
    local hint = Widgets.CreateLabel(panel, {text="Масштаб автоматически ограничивается размером экрана. Изменения сохраняются сразу."})
    hint:SetPoint("TOPLEFT", 20, -314)
    hint:SetPoint("RIGHT", panel, "RIGHT", -20, 0)
    hint:SetWordWrap(true)
    panel.refresh = function()
        local ui = Preferences()
        dropdown:GenerateMenu()
        for key, box in pairs(fields) do box:SetText(tostring(math.floor(ui[key]*100+0.5))) end
        compact:SetChecked(ui.mapperMiniCompact)
    end
    local function FitLabels()
        if panel.GetWidth then
            for _, label in pairs(labels) do label:SetWidth(math.max(140, panel:GetWidth() - 170)) end
        end
    end
    panel:SetScript("OnSizeChanged", FitLabels)
    panel:SetScript("OnShow", function() FitLabels(); panel.refresh() end)
    RegisterPanel()
    return panel
end

function ns.OpenUISettings()
    local content = EnsurePanel()
    if not category then
        if not Settings and C_AddOns and C_AddOns.LoadAddOn then pcall(C_AddOns.LoadAddOn, "Blizzard_Settings") end
        RegisterPanel()
    end
    if category and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(category:GetID())
    elseif InterfaceOptionsFrame_OpenToCategory then
        InterfaceOptionsFrame_OpenToCategory(content)
    else
        if not fallback then
            fallback = Window.Create({name="NobleNextSettingsWindow", title="Настройки интерфейса", width=570, height=420})
            content:SetParent(fallback:GetContent())
            content:ClearAllPoints()
            content:SetAllPoints(fallback:GetContent())
        end
        content:Show(); fallback:Show()
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function()
    EnsurePanel()
    events:UnregisterEvent("PLAYER_LOGIN")
end)
if IsLoggedIn and IsLoggedIn() then EnsurePanel() end
