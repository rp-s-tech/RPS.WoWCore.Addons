local Lib = LibStub("NobleNextLib-1.0")
local ns, Window, Widgets = Lib.Runtime, Lib.Window, Lib.Widgets
local panel, category, fallback
local modes = {{"auto", "Авто (по экрану)"}, {"compact", "Компактный (малый экран)"},
    {"standard", "Стандартный"}, {"spacious", "Просторный (широкий экран)"}}

-- Fixed design width keeps both checkbox columns readable on every Settings
-- canvas; horizontal overflow is clipped by the scroll frame instead of the
-- panel pushing controls outside the window.
local CONTENT_WIDTH = 520
local COLUMN_WIDTH = 250
local CHECK_ROW = 26
local INTERFACE_HEIGHT = 360

-- Both window scales share one range: 85%..150% in 5% steps. 0.05 == 1/20, so
-- quantizing through SCALE_QUANTUM keeps SavedVariables values byte-exact.
local SCALE_MIN, SCALE_MAX = 0.85, 1.50
local SCALE_MIN_PERCENT, SCALE_MAX_PERCENT = 85, 150
local SCALE_STEP_PERCENT = 5
local SCALE_STEPS = math.floor((SCALE_MAX_PERCENT - SCALE_MIN_PERCENT) / SCALE_STEP_PERCENT + 0.5)
local SCALE_QUANTUM = 20

local function Preferences()
    NobleNextDB = NobleNextDB or {}
    NobleNextDB.ui = NobleNextDB.ui or {}
    local ui = NobleNextDB.ui
    local valid = false
    for _, mode in ipairs(modes) do if ui.densityMode == mode[1] then valid = true end end
    if not valid then ui.densityMode = "auto" end
    for _, setting in ipairs({{"mainWindowScale", 1}, {"miniWindowScale", 0.85}}) do
        local value = tonumber(ui[setting[1]]) or setting[2]
        if value ~= value then value = setting[2] end
        ui[setting[1]] = math.max(SCALE_MIN, math.min(SCALE_MAX,
            math.floor(value*SCALE_QUANTUM + 0.5)/SCALE_QUANTUM))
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
    if category then return end
    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
        local ok, registered = pcall(Settings.RegisterCanvasLayoutCategory, panel, "NobleNext")
        if ok and registered then
            local added = pcall(Settings.RegisterAddOnCategory, registered)
            if added then category = registered end
        end
    end
end

local function Display(value)
    if ns.Util and ns.Util.SafeString then return ns.Util.SafeString(value, "") end
    return type(value) == "string" and value or ""
end

local function Percent(fraction) return math.floor(fraction*100 + 0.5) end
local function PercentText(percent) return ("%d%%"):format(math.floor(percent + 0.5)) end

-- Width/height helpers keep the panel usable with older widget stubs that only
-- expose SetSize.
local function SetWidth(frame, width)
    if frame.SetWidth then frame:SetWidth(width) else frame:SetSize(width, 1) end
end

-- Every settings caption and hint is left-justified: centred labels floated
-- away from the control they describe, especially once they wrapped.
local function Label(parent, options)
    local label = Widgets.CreateLabel(parent, options)
    if label.SetJustifyH then label:SetJustifyH("LEFT") end
    return label
end

-- Retail ships MinimalSliderWithSteppersTemplate. The Lua 5.2 harness and older
-- clients do not, so resolve the mixin defensively and fall back to a plain
-- Slider (or EditBox) instead of failing to build the panel.
local function SteppersMixin()
    local mixin = _G.MinimalSliderWithSteppersMixin
    if type(mixin) ~= "table" or type(mixin.Label) ~= "table" or type(mixin.Event) ~= "table" then
        return nil
    end
    return mixin
end

local function CreateSteppersSlider(parent, valuePercent, onValue)
    local mixin = SteppersMixin()
    if not mixin or not CreateFrame then return nil end
    local ok, slider = pcall(CreateFrame, "Frame", nil, parent, "MinimalSliderWithSteppersTemplate")
    if not ok or type(slider) ~= "table" or type(slider.Init) ~= "function"
        or type(slider.RegisterCallback) ~= "function" or not slider.RightText then
        return nil
    end
    local labels = mixin.Label
    local formatters = {}
    if labels.Right ~= nil then
        formatters[labels.Right] = function(value) return PercentText(value) end
    end
    local lowLabel = labels.Min or labels.Left
    if lowLabel ~= nil then formatters[lowLabel] = function() return PercentText(SCALE_MIN_PERCENT) end end
    if labels.Max ~= nil then formatters[labels.Max] = function() return PercentText(SCALE_MAX_PERCENT) end end
    slider:Init(valuePercent, SCALE_MIN_PERCENT, SCALE_MAX_PERCENT, SCALE_STEPS, formatters)
    slider:RegisterCallback(mixin.Event.OnValueChanged, function(_, value)
        onValue(math.floor((tonumber(value) or valuePercent) + 0.5))
    end)
    return slider
end

local function CreatePlainSlider(parent)
    if not CreateFrame then return nil end
    local ok, slider = pcall(CreateFrame, "Slider", nil, parent)
    if not ok or type(slider) ~= "table" or type(slider.SetMinMaxValues) ~= "function"
        or type(slider.SetValueStep) ~= "function" or type(slider.SetValue) ~= "function"
        or type(slider.SetScript) ~= "function" then
        return nil
    end
    slider:SetMinMaxValues(SCALE_MIN_PERCENT, SCALE_MAX_PERCENT)
    slider:SetValueStep(SCALE_STEP_PERCENT)
    if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
    return slider
end

local function ClampPercent(value)
    value = tonumber(value) or SCALE_MIN_PERCENT
    if value ~= value then value = SCALE_MIN_PERCENT end
    value = math.floor(value / SCALE_STEP_PERCENT + 0.5) * SCALE_STEP_PERCENT
    return math.max(SCALE_MIN_PERCENT, math.min(SCALE_MAX_PERCENT, value))
end

local function ModuleGroupOf(entry)
    local level = tonumber(entry.requiredLevel) or 0
    if level >= 2 then return 3 end
    if level >= 1 then return 2 end
    return 1
end

local function QuickActionTitle(action)
    local title = Display(action.title)
    if title == "" then title = Display(action.id) end
    if (tonumber(action.requiredLevel) or 0) >= 2 then return title .. " [ГМ]" end
    if (tonumber(action.requiredLevel) or 0) >= 1 then return title .. " [ДМ]" end
    return title
end

local function EnsurePanel()
    if panel then return panel end
    panel = CreateFrame("Frame", "NobleNextInterfaceSettings", UIParent)
    panel.name = "NobleNext"
    panel:Hide()

    -- Everything below lives inside a scroll frame so the panel never grows
    -- past the Settings window; the content height is recomputed on refresh.
    local scroll
    if Lib.Scroll and Lib.Scroll.CreateFrame then
        scroll = Lib.Scroll.CreateFrame(panel, "NobleNextInterfaceScroll")
    else
        scroll = CreateFrame("ScrollFrame", "NobleNextInterfaceScroll", panel, "UIPanelScrollFrameTemplate")
    end
    scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 10, -10)
    scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -30, 10)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(CONTENT_WIDTH, 1)
    if scroll.SetScrollChild then scroll:SetScrollChild(content) end
    panel.scroll, panel.content = scroll, content

    local title = Label(content, {text="Интерфейс NobleNext", outline=true})
    title:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -4)

    -- -----------------------------------------------------------------------
    -- Interface settings
    -- -----------------------------------------------------------------------
    local interface = CreateFrame("Frame", nil, content)
    interface:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -34)
    interface:SetSize(CONTENT_WIDTH, INTERFACE_HEIGHT)

    local interfaceTitle = Label(interface, {text="Интерфейс и окна", outline=true})
    interfaceTitle:SetPoint("TOPLEFT", interface, "TOPLEFT", 4, -4)

    local densityLabel = Label(interface, {text="Размер интерфейса"})
    densityLabel:SetPoint("TOPLEFT", interface, "TOPLEFT", 12, -32)

    local dropdown = Widgets.CreateDropdown(interface, {width=280, menu=function(_, root)
        for _, mode in ipairs(modes) do
            root:CreateRadio(mode[2], function(value) return Preferences().densityMode == value end,
                function(value) Preferences().densityMode = value; Apply(); panel.refresh() end, mode[1])
        end
    end})
    dropdown:SetPoint("TOPLEFT", interface, "TOPLEFT", 12, -54)

    -- Window scales are 5%-step sliders: the caption names the setting, the
    -- slider's Right label mirrors the live percentage and Min/Max show 85/150.
    local scaleControls = {}
    local syncingScale = false
    local function ScaleRow(key, text, y)
        local caption = Label(interface, {text=text})
        caption:SetPoint("TOPLEFT", interface, "TOPLEFT", 12, y)
        if caption.SetWordWrap then caption:SetWordWrap(false) end
        SetWidth(caption, CONTENT_WIDTH - 170)

        local function Commit(value)
            if syncingScale then return end
            Preferences()[key] = ClampPercent(value) / 100
            Apply()
        end
        local current = Percent(Preferences()[key] or SCALE_MIN)
        local control = {}
        local slider = CreateSteppersSlider(interface, current, Commit)
        if slider then
            slider:SetPoint("TOPLEFT", interface, "TOPLEFT", 12, y - 26)
            slider:SetPoint("TOPRIGHT", interface, "TOPRIGHT", -16, y - 26)
            if slider.RightText then
                slider.RightText:ClearAllPoints()
                slider.RightText:SetPoint("TOPRIGHT", interface, "TOPRIGHT", -16, y)
            end
            control.set = function(percent)
                if slider.SetValue then slider:SetValue(percent) end
            end
        else
            local plain = CreatePlainSlider(interface)
            if plain then
                plain:SetValue(current)
                plain:SetScript("OnValueChanged", function(_, value)
                    local percent = ClampPercent(value)
                    if control.valueLabel and control.valueLabel.SetText then
                        control.valueLabel:SetText(PercentText(percent))
                    end
                    Commit(percent)
                end)
                plain:SetPoint("TOPLEFT", interface, "TOPLEFT", 12, y - 26)
                plain:SetPoint("TOPRIGHT", interface, "TOPRIGHT", -16, y - 26)
                if plain.SetHeight then plain:SetHeight(18) end
                local valueLabel = Label(interface, {text=PercentText(current)})
                valueLabel:SetPoint("TOPRIGHT", interface, "TOPRIGHT", -16, y)
                control.valueLabel = valueLabel
                control.set = function(percent)
                    if valueLabel.SetText then valueLabel:SetText(PercentText(percent)) end
                    plain:SetValue(percent)
                end
            else
                local box = Widgets.CreateEditBox(interface, {width=100, numericStep=SCALE_STEP_PERCENT,
                    min=SCALE_MIN_PERCENT, max=SCALE_MAX_PERCENT,
                    onStep=function(_, value) Commit(value) end})
                box:SetPoint("TOPRIGHT", interface, "TOPRIGHT", -16, y + 4)
                box:SetScript("OnEnterPressed", function(self)
                    local value = tonumber(self:GetText())
                    if value then Commit(value) end
                    if self.ClearFocus then self:ClearFocus() end
                    if panel and panel.refresh then panel.refresh() end
                end)
                control.set = function(percent)
                    if box.SetText then box:SetText(tostring(percent)) end
                end
            end
        end
        control.update = function(value)
            syncingScale = true
            if control.set then control.set(ClampPercent(value)) end
            syncingScale = false
        end
        scaleControls[key] = control
    end
    ScaleRow("mainWindowScale", "Масштаб главного окна", -100)
    ScaleRow("miniWindowScale", "Масштаб мини-окон маппера", -172)

    local compact = CreateFrame("CheckButton", nil, interface, "UICheckButtonTemplate")
    compact:SetSize(26, 26)
    compact:SetPoint("TOPLEFT", interface, "TOPLEFT", 12, -244)
    local compactText = Label(compact, {text="Компактные мини-окна маппера"})
    compactText:SetPoint("LEFT", compact, "RIGHT", 4, 0)
    compact:SetScript("OnClick", function(self)
        Preferences().mapperMiniCompact = self:GetChecked() == true
        Apply()
    end)

    local reset = Widgets.CreateButton(interface, {text="Сбросить положение окон", width=260, height=26})
    reset:SetPoint("TOPLEFT", interface, "TOPLEFT", 12, -280)
    reset:SetScript("OnClick", function()
        Preferences().windowUserSized = false
        if ns.ResetLayout then ns.ResetLayout() end
        Window.RefreshResponsive(true)
        if ns.Emit then ns.Emit("UI_LAYOUT_CHANGED", true) end
    end)

    local interfaceHint = Label(interface,
        {text="Масштаб окон: от 85% до 150% с шагом 5%. Значение автоматически ограничивается размером экрана, изменения сохраняются сразу."})
    interfaceHint:SetPoint("TOPLEFT", interface, "TOPLEFT", 12, -318)
    SetWidth(interfaceHint, CONTENT_WIDTH - 24)
    interfaceHint:SetWordWrap(true)

    -- -----------------------------------------------------------------------
    -- Chat typing bubbles
    -- -----------------------------------------------------------------------
    local typing = CreateFrame("Frame", nil, content)
    typing:SetPoint("TOPLEFT", interface, "BOTTOMLEFT", 0, -18)
    typing:SetSize(CONTENT_WIDTH, 1)

    local typingTitle = Label(typing, {text="Облачка набора текста (чат)", outline=true})
    typingTitle:SetPoint("TOPLEFT", typing, "TOPLEFT", 4, -2)
    local typingHint = Label(typing,
        {text="Отображает облачко над головой, пока вы пишете. По умолчанию включены все каналы — можно отключить все или настроить поштучно."})
    typingHint:SetPoint("TOPLEFT", typing, "TOPLEFT", 12, -28)
    SetWidth(typingHint, CONTENT_WIDTH - 24)
    typingHint:SetWordWrap(true)

    local typingEnableAll = Widgets.CreateButton(typing, {text="Включить все", width=160, height=24})
    typingEnableAll:SetPoint("TOPLEFT", typing, "TOPLEFT", 12, -62)
    local typingDisableAll = Widgets.CreateButton(typing, {text="Отключить все", width=160, height=24})
    typingDisableAll:SetPoint("TOPLEFT", typing, "TOPLEFT", 180, -62)

    -- -----------------------------------------------------------------------
    -- Sections and GM/DM functionality
    -- -----------------------------------------------------------------------
    local modules = CreateFrame("Frame", nil, content)
    modules:SetPoint("TOPLEFT", typing, "BOTTOMLEFT", 0, -18)
    modules:SetSize(CONTENT_WIDTH, 1)

    local modulesTitle = Label(modules, {text="Разделы и ГМ-функционал", outline=true})
    modulesTitle:SetPoint("TOPLEFT", modules, "TOPLEFT", 4, -2)
    local modulesHint = Label(modules,
        {text="Весь ГМ/ДМ-функционал скрыт по умолчанию. Отметьте нужные разделы — права проверяются сервером."})
    modulesHint:SetPoint("TOPLEFT", modules, "TOPLEFT", 12, -28)
    SetWidth(modulesHint, CONTENT_WIDTH - 24)
    modulesHint:SetWordWrap(true)

    local showAll = Widgets.CreateButton(modules, {text="Показать весь ГМ-функционал", width=240, height=24})
    showAll:SetPoint("TOPLEFT", modules, "TOPLEFT", 12, -56)
    local hideAll = Widgets.CreateButton(modules, {text="Скрыть весь ГМ-функционал", width=240, height=24})
    hideAll:SetPoint("TOPLEFT", modules, "TOPLEFT", 260, -56)

    -- -----------------------------------------------------------------------
    -- Quick actions (minimap icon)
    -- -----------------------------------------------------------------------
    local quick = CreateFrame("Frame", nil, content)
    quick:SetSize(CONTENT_WIDTH, 1)

    local quickTitle = Label(quick, {text="Быстрые действия (иконка у миникарты)", outline=true})
    quickTitle:SetPoint("TOPLEFT", quick, "TOPLEFT", 4, -2)
    local quickHint = Label(quick,
        {text="Отметьте действия для клика по иконке. Пометки [ДМ] и [ГМ] — служебные, по умолчанию скрыты."})
    quickHint:SetPoint("TOPLEFT", quick, "TOPLEFT", 12, -28)
    SetWidth(quickHint, CONTENT_WIDTH - 24)
    quickHint:SetWordWrap(true)

    local moduleGroupNames = {"Игровые разделы", "Мастер (ДМ)", "Инструменты мира (ГМ)"}
    local moduleGroupHeaders = {}
    local typingChecks = {}
    local moduleChecks = {}
    local quickChecks = {}
    local refreshing = false

    local function EnsureCheck(pool, index, parent)
        local entry = pool[index]
        if not entry then
            local check = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
            check:SetSize(22, 22)
            local label = Label(check, {text=""})
            label:SetPoint("LEFT", check, "RIGHT", 2, 0)
            SetWidth(label, COLUMN_WIDTH - 42)
            if label.SetWordWrap then label:SetWordWrap(false) end
            check.NNLabel = label
            entry = {check = check, label = label}
            check._nnEntry = entry
            check:SetScript("OnClick", function(self)
                local holder = self._nnEntry
                if holder and holder.onChanged then holder.onChanged(holder, self:GetChecked() == true) end
            end)
            pool[index] = entry
        end
        return entry
    end

    local function EnsureGroupHeader(index)
        local header = moduleGroupHeaders[index]
        if not header then
            header = Label(modules, {text=""})
            moduleGroupHeaders[index] = header
        end
        return header
    end

    local function RefreshModuleChecks()
        local entries = ns.GetConfigurableModules and ns.GetConfigurableModules() or {}
        local groups = {{}, {}, {}}
        for _, entry in ipairs(entries) do
            local group = ModuleGroupOf(entry)
            groups[group][#groups[group]+1] = entry
        end
        local used, y = 0, -84
        for group = 1, 3 do
            local items = groups[group]
            if #items > 0 then
                local header = EnsureGroupHeader(group)
                header:SetText(moduleGroupNames[group])
                header:ClearAllPoints()
                header:SetPoint("TOPLEFT", modules, "TOPLEFT", 12, y)
                header:Show()
                y = y - 20
                for index, item in ipairs(items) do
                    used = used + 1
                    local holder = EnsureCheck(moduleChecks, used, modules)
                    local column = (index - 1) % 2
                    local row = math.floor((index - 1) / 2)
                    holder.data = item
                    holder.onChanged = function(holder, checked)
                        if holder.data and ns.SetModuleVisible then ns.SetModuleVisible(holder.data.id, checked) end
                        panel.refresh()
                    end
                    holder.label:SetText(Display(item.title))
                    holder.check:SetChecked(item.visible == true)
                    holder.check:ClearAllPoints()
                    holder.check:SetPoint("TOPLEFT", modules, "TOPLEFT",
                        12 + column * COLUMN_WIDTH, y - row * CHECK_ROW)
                    holder.check:Show()
                end
                y = y - math.ceil(#items / 2) * CHECK_ROW
            end
        end
        for index = used + 1, #moduleChecks do moduleChecks[index].check:Hide() end
        for group = 1, 3 do
            if #groups[group] == 0 and moduleGroupHeaders[group] then moduleGroupHeaders[group]:Hide() end
        end
        local height = -y + 10
        modules:SetSize(CONTENT_WIDTH, height)
        return height
    end

    local function RefreshQuickChecks()
        local entries = ns.GetAvailableQuickActions and ns.GetAvailableQuickActions() or {}
        local y = -84
        for index, action in ipairs(entries) do
            local holder = EnsureCheck(quickChecks, index, quick)
            local column = (index - 1) % 2
            local row = math.floor((index - 1) / 2)
            holder.data = action
            holder.onChanged = function(holder, checked)
                if holder.data and ns.SetQuickActionVisible then ns.SetQuickActionVisible(holder.data.id, checked) end
                panel.refresh()
            end
            holder.label:SetText(QuickActionTitle(action))
            holder.check:SetChecked(action.visible == true)
            holder.check:ClearAllPoints()
            holder.check:SetPoint("TOPLEFT", quick, "TOPLEFT",
                12 + column * COLUMN_WIDTH, y - row * CHECK_ROW)
            holder.check:Show()
        end
        for index = #entries + 1, #quickChecks do quickChecks[index].check:Hide() end
        local height = -y + math.ceil(#entries / 2) * CHECK_ROW + 10
        quick:SetSize(CONTENT_WIDTH, height)
        return height
    end

    local function RefreshTypingChecks()
        local entries = ns.ChatTyping and ns.ChatTyping.GetConfigurableModes and ns.ChatTyping.GetConfigurableModes() or {}
        local y = -94
        for index, item in ipairs(entries) do
            local holder = EnsureCheck(typingChecks, index, typing)
            local column = (index - 1) % 2
            local row = math.floor((index - 1) / 2)
            holder.data = item
            holder.onChanged = function(h, checked)
                if h.data and ns.ChatTyping and ns.ChatTyping.SetModeEnabled then
                    ns.ChatTyping.SetModeEnabled(h.data.id, checked)
                end
                panel.refresh()
            end
            holder.label:SetText(item.label or item.id)
            holder.check:SetChecked(item.enabled == true)
            holder.check:ClearAllPoints()
            holder.check:SetPoint("TOPLEFT", typing, "TOPLEFT",
                12 + column * COLUMN_WIDTH, y - row * CHECK_ROW)
            holder.check:Show()
        end
        for index = #entries + 1, #typingChecks do typingChecks[index].check:Hide() end
        local height = -y + math.ceil(#entries / 2) * CHECK_ROW + 10
        typing:SetSize(CONTENT_WIDTH, height)
        return height
    end

    local function RefreshAll()
        if refreshing then return end
        refreshing = true
        local ui = Preferences()
        dropdown:GenerateMenu()
        for key, control in pairs(scaleControls) do control.update(Percent(ui[key])) end
        compact:SetChecked(ui.mapperMiniCompact)
        local typingHeight = RefreshTypingChecks()
        modules:ClearAllPoints()
        modules:SetPoint("TOPLEFT", typing, "BOTTOMLEFT", 0, -18)
        local modulesHeight = RefreshModuleChecks()
        local quickHeight = RefreshQuickChecks()
        quick:ClearAllPoints()
        quick:SetPoint("TOPLEFT", modules, "BOTTOMLEFT", 0, -18)
        content:SetSize(CONTENT_WIDTH, 34 + INTERFACE_HEIGHT + 18 + typingHeight + 18 + modulesHeight + 18 + quickHeight + 24)
        refreshing = false
    end

    typingEnableAll:SetScript("OnClick", function()
        if ns.ChatTyping and ns.ChatTyping.SetAllModesEnabled then ns.ChatTyping.SetAllModesEnabled(true) end
        RefreshAll()
    end)
    typingDisableAll:SetScript("OnClick", function()
        if ns.ChatTyping and ns.ChatTyping.SetAllModesEnabled then ns.ChatTyping.SetAllModesEnabled(false) end
        RefreshAll()
    end)

    showAll:SetScript("OnClick", function()
        if ns.SetAllStaffModulesVisible then ns.SetAllStaffModulesVisible(true) end
        RefreshAll()
    end)
    hideAll:SetScript("OnClick", function()
        if ns.SetAllStaffModulesVisible then ns.SetAllStaffModulesVisible(false) end
        RefreshAll()
    end)

    panel.refresh = RefreshAll
    panel:SetScript("OnShow", function() RefreshAll() end)

    if ns.Subscribe then
        ns.Subscribe("CHAT_TYPING_CHANGED", "NobleNextSettingsChatTyping", function()
            if panel then RefreshAll() end
        end)
        ns.Subscribe("MODULES_VISIBILITY_CHANGED", "NobleNextSettingsModules", function()
            if panel then RefreshAll() end
        end)
        ns.Subscribe("QUICK_ACTIONS_CHANGED", "NobleNextSettingsActions", function()
            if panel then RefreshAll() end
        end)
    end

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
    else
        if not fallback then
            fallback = Window.Create({name="NobleNextSettingsWindow", title="Настройки интерфейса", width=620, height=560})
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
