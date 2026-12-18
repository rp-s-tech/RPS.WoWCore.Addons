-- Облики: постоянный рост, основной морф и три слотовых облика персонажа.
-- Клиент только собирает и отправляет проверенные серверные команды:
--   на себя - .rps pperm scale|morph|slot, .rps pperm slots|effects;
--   на цель/имя - .rps sscale|smorph|sslot.
-- Состояние окна приходит по AIO-каналу NN_Appearance: клиент просит
-- RequestState, сервер отвечает SyncState. Права на правку чужих персонажей
-- проверяет сервер, а не клиент.
--
-- ВАЖНО: WoW 12.1.5 работает на Lua 5.1, где функция не может захватить больше
-- 60 upvalues. Именно из-за этого раздел «Облики» раньше молча не грузился:
-- файл объявлял больше сотни top-level `local`, и `BuildUi` не компилировался.
-- Поэтому здесь минимум top-level `local`: настройки в CFG, хелперы в H,
-- состояние в state, виджеты в Ui, функции в F. Любая функция захватывает не
-- более семи внешних имён, так что лимит Lua 5.1 недостижим.
-- ---------------------------------------------------------------------------
local _, ns = ...

local CFG = {
    moduleId = "appearance",
    aioHandler = "NN_Appearance",
    slotCount = 3,
    -- Заклинания переключения слотов 1-3 (RpsAppearance.h).
    slotSpells = { 1500030, 1500031, 1500032 },
    -- Пределы сервера (NobleNextLua/Modules/PermanentAppearance):
    -- рост 0.80..1.05, слоты 0.5..1.3, ГМ 0.1..10, шаг ползунка 0.05.
    playerScale = { min = 0.80, max = 1.05, step = 0.05 },
    slotScale = { min = 0.5, max = 1.3, step = 0.05 },
    staffScale = { min = 0.1, max = 10.0, step = 0.05 },
    displayIdMax = 4294967295,
    modeSelf = "self",
    modeTarget = "target",
    -- Геометрия прокручиваемого содержимого.
    contentWidth = 620,
    contentMinWidth = 380,
    topRow1Y = 2,
    topRow2Y = 34,
    mainY = 62,
    mainHeight = 250,
    slotGap = 10,
    slotHeight = 344,
    sectionX = 2,
    -- Правая колонка превью в стиле окна Трансмога (Wardrobe.lua).
    previewWidth = 236,
    previewMargin = 12,
    previewGap = 10,
    previewTop = 6,
    -- Второе мини-окно превью в popout-режиме.
    previewMiniName = "NobleNextPopout_appearance_preview",
    previewMiniTitle = "Превью облика",
    previewMiniWidth = 244,
    previewMiniHeight = 360,
    footerHeight = 24,
    leftScrollInset = 26,
    colors = {
        gold = { 0.94, 0.82, 0.48 },
        muted = { 0.62, 0.60, 0.55 },
        normal = { 0.86, 0.82, 0.74 },
    },
    -- Источники единственного 3D-превью: основной облик и три слота.
    previewSources = {
        { value = "main", label = "Основной облик" },
        { value = "slot1", label = "Слот 1" },
        { value = "slot2", label = "Слот 2" },
        { value = "slot3", label = "Слот 3" },
    },
}

-- Секции идут сверху вниз: строка действий, имя персонажа, основной облик,
-- слоты, затем общий нижний статус-бар.
CFG.slotY = CFG.mainY + CFG.mainHeight + CFG.slotGap
CFG.contentHeight = CFG.slotY + CFG.slotHeight + 16

local state = {
    mode = "self",
    selectedSlot = 1,
    -- Что показывает единственное 3D-превью: "main" или "slot1".."slot3".
    previewSource = "main",
    popout = false,
    synced = false,
    enabled = false,
    slotsSupported = false,
    isStaff = false,
    permScale = 1,
    permMorph = 0,
    unavailableMorphs = {},
    activeSlot = 0,
    slots = {
        { morph = 0, size = 0, effect = 0 },
        { morph = 0, size = 0, effect = 0 },
        { morph = 0, size = 0, effect = 0 },
    },
    effects = {},
}

local Ui = { morphDrafts = { self = {}, target = {} } }

-- F собирает функции модуля: так они не занимают top-level `local`, но при
-- этом остаются публичными через ns.Appearance.
local F = {}

-- ---------------------------------------------------------------------------
-- H: shared helpers (library access, parsing, widgets, preview plumbing).
-- ---------------------------------------------------------------------------
local H = {}

function H.Lib()
    local lib = ns and ns.NNL
    if lib then return lib end
    if LibStub then
        local ok, value = pcall(LibStub, "NobleNextLib-1.0", true)
        if ok and value then return value end
    end
    return {}
end

function H.Print(message)
    if type(ns.Print) == "function" then
        ns.Print(message)
    else
        print("[NobleNext] " .. tostring(message))
    end
end

function H.PrintError(message)
    if type(ns.PrintError) == "function" then
        ns.PrintError(message)
    else
        print("[NobleNext] " .. tostring(message))
    end
end

-- Presentation text must never touch a secret value: the client raises on any
-- comparison/tostring of one, so a secret reads as an empty string here.
function H.Text(value)
    if issecretvalue and issecretvalue(value) then return "" end
    if type(value) == "string" then return value end
    if type(value) == "number" then return tostring(value) end
    return ""
end

-- ---------------------------------------------------------------------------
-- Value parsing (the server accepts only plain numbers)
-- ---------------------------------------------------------------------------
function H.ParseInteger(value)
    if issecretvalue and issecretvalue(value) then return nil end
    local number
    if type(value) == "number" then
        number = value
    else
        local text = H.Text(value):gsub("%s+", "")
        if text == "" or not text:match("^%d+$") then return nil end
        number = tonumber(text)
    end
    if type(number) ~= "number" or number ~= number then return nil end
    number = math.floor(number)
    if number < 0 then return nil end
    return number
end

function H.ParseDisplayId(value)
    local number = H.ParseInteger(value)
    if not number or number > CFG.displayIdMax then return nil end
    return number
end

-- Поле ввода роста: запятая как десятичный разделитель тоже допускается.
function H.ParseScaleText(value)
    if issecretvalue and issecretvalue(value) then return nil end
    local text = H.Text(value):gsub("%s+", ""):gsub(",", ".")
    if text == "" then return nil end
    local number = tonumber(text)
    if type(number) ~= "number" or number ~= number then return nil end
    return number
end

-- Одно слово без пробелов: сервер ждёт имя персонажа отдельным аргументом.
function H.NormalizeTargetName(value)
    local name = H.Text(value):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then return "" end
    if #name > 64 then return nil end
    if name:find("%s") or name:find("%c") then return nil end
    return name
end

function H.SlotLimits(mode)
    return mode == CFG.modeTarget and CFG.staffScale or CFG.slotScale
end

function H.ScaleLimits(mode)
    if mode == CFG.modeTarget then return CFG.staffScale end
    return CFG.playerScale
end

-- Квантование по шагу сервера. clamp=false оставляет строгую проверку
-- диапазона (команды), clamp=true подтягивает ввод поля к ближайшему шагу.
function H.NormalizeScale(value, limits, clamp)
    local number = tonumber(value)
    if not number or number ~= number then return nil end
    if not limits then return nil end
    if not clamp and (number < limits.min or number > limits.max) then return nil end
    if number < limits.min then number = limits.min end
    if number > limits.max then number = limits.max end
    local steps = math.floor((number - limits.min) / limits.step + 0.5)
    local quantized = limits.min + steps * limits.step
    if quantized < limits.min then quantized = limits.min end
    if quantized > limits.max then quantized = limits.max end
    return quantized
end

function H.FormatScale(value)
    local text = ("%.2f"):format(tonumber(value) or 0)
    text = text:gsub("0+$", ""):gsub("%.$", "")
    if text == "" or text == "-" then return "0" end
    return text
end

-- Понятная подпись диапазона над ползунком: значение + границы режима.
-- Формат: "Текущее: 0.80 (мин 0.8 - макс 1.05)".
function H.FormatRangeLabel(value, limits)
    local current = tonumber(value) or limits.min
    return ("Текущее: %.2f (мин %s - макс %s)"):format(current,
        H.FormatScale(limits.min), H.FormatScale(limits.max))
end

-- ---------------------------------------------------------------------------
-- Widget adapter layer (library widgets with plain-frame fallbacks)
-- ---------------------------------------------------------------------------
function H.Widgets()
    return H.Lib().Widgets or {}
end

function H.Theme()
    local lib = H.Lib()
    return lib and lib.Theme or nil
end

function H.ApplyTheme(frame, preset)
    local theme = H.Theme()
    if not frame or not theme or type(theme.Apply) ~= "function" then return false end
    local ok = pcall(theme.Apply, frame, preset)
    return ok
end

function H.MarkStatus(label, level)
    local theme = H.Theme()
    if not label or not theme or type(theme.MarkStatus) ~= "function" then return end
    pcall(theme.MarkStatus, label, level or "info")
end

function H.CreateButton(parent, text, width, height, onClick, tooltip)
    local widgets = H.Widgets()
    if type(widgets.CreateButton) == "function" then
        local ok, button = pcall(widgets.CreateButton, parent, {
            text = text,
            width = width,
            height = height,
            variant = "secondary",
            onClick = onClick,
            tooltip = tooltip,
        })
        if ok and button then return button end
    end
    if type(CreateFrame) ~= "function" then return nil end
    local ok, button = pcall(CreateFrame, "Button", nil, parent, "UIPanelButtonTemplate")
    if not ok or type(button) ~= "table" then return nil end
    if button.SetSize then button:SetSize(width, height) end
    if button.SetText then button:SetText(text) end
    if onClick and button.SetScript then button:SetScript("OnClick", onClick) end
    if tooltip and type(widgets.SetTooltip) == "function" then
        pcall(widgets.SetTooltip, button, tooltip)
    end
    return button
end

function H.CreateLabel(parent, text, color)
    local widgets = H.Widgets()
    local label
    if type(widgets.CreateLabel) == "function" then
        local ok, created = pcall(widgets.CreateLabel, parent, { text = text })
        if ok then label = created end
    end
    if not label and parent and type(parent.CreateFontString) == "function" then
        local created = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if created then
            label = created
            if created.SetText then created:SetText(text) end
        end
    end
    if label then
        if label.SetJustifyH then label:SetJustifyH("LEFT") end
        if color and label.SetTextColor then
            label:SetTextColor(color[1], color[2], color[3])
        end
    end
    return label
end

function H.CreateEditBox(parent, width, height, numeric)
    local widgets = H.Widgets()
    if type(widgets.CreateEditBox) == "function" then
        local ok, box = pcall(widgets.CreateEditBox, parent, {
            width = width,
            height = height,
            numeric = numeric,
            clearable = false,
        })
        if ok and box then return box end
    end
    if type(CreateFrame) ~= "function" then return nil end
    local ok, box = pcall(CreateFrame, "EditBox", nil, parent, "BackdropTemplate")
    if not ok or type(box) ~= "table" then return nil end
    if box.SetSize then box:SetSize(width, height) end
    if box.SetAutoFocus then box:SetAutoFocus(false) end
    if numeric and box.SetNumeric then box:SetNumeric(true) end
    if box.SetScript then box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end) end
    return box
end

-- Панель/секция: сначала штатный адаптер оболочки, затем виджет библиотеки.
function H.CreateSection(parent, title, width, height)
    if type(ns.CreateNGSection) == "function" then
        local ok, section = pcall(ns.CreateNGSection, parent, title, width, height)
        if ok and section then return section end
    end
    local widgets = H.Widgets()
    if type(widgets.CreateSection) == "function" then
        local ok, section = pcall(widgets.CreateSection, parent,
            { title = title, width = width, height = height })
        if ok and section then return section end
    end
    if type(CreateFrame) ~= "function" then return nil end
    local ok, section = pcall(CreateFrame, "Frame", nil, parent, "BackdropTemplate")
    if not ok or type(section) ~= "table" then return nil end
    if width and height and section.SetSize then section:SetSize(width, height)
    elseif height and section.SetHeight then section:SetHeight(height)
    elseif width and section.SetWidth then section:SetWidth(width) end
    if title and section.CreateFontString then
        local heading = section:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        if heading then
            heading:SetPoint("TOPLEFT", section, "TOPLEFT", 12, -8)
            heading:SetText(title)
            section.Title = heading
        end
    end
    return section
end

function H.CreateDropdown(parent, width, defaultText, menu)
    local widgets = H.Widgets()
    if type(widgets.CreateDropdown) == "function" then
        local ok, dropdown = pcall(widgets.CreateDropdown, parent, {
            width = width,
            defaultText = defaultText,
            menu = menu,
        })
        if ok and dropdown then return dropdown end
    end
    return nil
end

function H.SetButtonActive(button, active)
    if button and type(button.SetActiveState) == "function" then
        button:SetActiveState(active == true)
    end
end

function H.SetSliderValue(slider, value)
    if not slider or type(slider.SetValue) ~= "function" then return end
    pcall(slider.SetValue, slider, value)
end

-- Минимальный ползунок с шагерами (MinimalSliderWithSteppersTemplate) есть в
-- retail-клиенте; в старых сборках и тестовом Lua он может отсутствовать,
-- поэтому есть резерв на обычный Slider.
function H.CreateSteppersSlider(parent, limits, value, onChange)
    local mixin = _G.MinimalSliderWithSteppersMixin
    if type(mixin) ~= "table" or type(mixin.Label) ~= "table"
        or type(mixin.Event) ~= "table" or type(CreateFrame) ~= "function" then
        return nil
    end
    local ok, slider = pcall(CreateFrame, "Frame", nil, parent, "MinimalSliderWithSteppersTemplate")
    if not ok or type(slider) ~= "table" or type(slider.Init) ~= "function"
        or type(slider.RegisterCallback) ~= "function" then
        return nil
    end
    local steps = math.floor((limits.max - limits.min) / limits.step + 0.5)
    -- Пустые labels: шаблон Blizzard сам рисует Right/Min/Max прямо у стрелок
    -- ">" и получаются наложения и обрезанные числа. Подписи рисуем сами.
    slider:Init(value, limits.min, limits.max, steps, {})
    slider:RegisterCallback(mixin.Event.OnValueChanged, function(_, current)
        onChange(H.NormalizeScale(current, limits, true) or limits.min)
    end)
    slider.nnKind = "steppers"
    slider.nnLimits = limits
    slider.nnSteps = steps
    slider.nnMin = limits.min
    slider.nnMax = limits.max
    return slider
end

function H.CreatePlainSlider(parent, limits, value, onChange)
    if type(CreateFrame) ~= "function" then return nil end
    local ok, slider = pcall(CreateFrame, "Slider", nil, parent)
    if not ok or type(slider) ~= "table" or type(slider.SetMinMaxValues) ~= "function"
        or type(slider.SetValueStep) ~= "function" or type(slider.SetScript) ~= "function" then
        return nil
    end
    slider:SetMinMaxValues(limits.min, limits.max)
    slider:SetValueStep(limits.step)
    if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
    if slider.SetValue then slider:SetValue(value) end
    slider:SetScript("OnValueChanged", function(_, current)
        if Ui.syncing then return end
        onChange(H.NormalizeScale(current, limits, true) or limits.min)
    end)
    slider.nnKind = "slider"
    slider.nnLimits = limits
    slider.nnStep = limits.step
    slider.nnMin = limits.min
    slider.nnMax = limits.max
    return slider
end

function H.CreateScaleSlider(parent, limits, value, onChange)
    local slider = H.CreateSteppersSlider(parent, limits, value, onChange)
    if slider then return slider end
    return H.CreatePlainSlider(parent, limits, value, onChange)
end

-- Два ползунка на одну строку: игрок и ГМ. Показывается только нужный,
-- поэтому смена режима не требует переинициализации диапазона.
function H.CreateScaleSliderPair(parent, onChange, limitsFor)
    local pair = {}
    for _, mode in ipairs({ CFG.modeSelf, CFG.modeTarget }) do
        local limits = limitsFor(mode)
        pair[mode] = H.CreateScaleSlider(parent, limits, 1, function(value)
            onChange(mode, value)
        end)
    end
    return pair
end

-- Ползунок занимает всю ширину строки секции: собственные подписи диапазона
-- стоят над ним, поэтому встроенный RightText больше не нужен.
function H.AnchorSliderPair(pair, section, y)
    if type(pair) ~= "table" then return end
    for _, slider in pairs(pair) do
        if slider and slider.SetPoint then
            if slider.ClearAllPoints then slider:ClearAllPoints() end
            slider:SetPoint("TOPLEFT", section, "TOPLEFT", 12, y)
            slider:SetPoint("TOPRIGHT", section, "TOPRIGHT", -12, y)
            if slider.nnKind == "slider" and slider.SetHeight then
                slider:SetHeight(18)
            end
        end
    end
end

function H.ShowSliderPair(pair, mode)
    if type(pair) ~= "table" then return end
    for key, slider in pairs(pair) do
        if slider then
            if key == mode then
                if slider.Show then slider:Show() end
            else
                if slider.Hide then slider:Hide() end
            end
        end
    end
end

function H.SyncScaleSliders(pair, value)
    if type(pair) ~= "table" then return end
    Ui.syncing = true
    for mode, slider in pairs(pair) do
        if slider then
            local limits = pair == Ui.SlotSizeSliders and H.SlotLimits(mode) or H.ScaleLimits(mode)
            local clamped = H.NormalizeScale(value, limits, true)
            if clamped then H.SetSliderValue(slider, clamped) end
        end
    end
    Ui.syncing = false
end

-- ---------------------------------------------------------------------------
-- Field values / captions
-- ---------------------------------------------------------------------------
-- SyncState содержит настройки владельца, даже в режиме правки цели.
function H.SavedSlot(slot)
    if state.mode == CFG.modeSelf then return state.slots[slot] end
end

function H.EditorMorph(slot)
    local draft = Ui.morphDrafts[state.mode][slot or "main"]
    if draft ~= nil then return draft end
    if state.mode == CFG.modeTarget then return 0 end
    return slot and state.slots[slot].morph or state.permMorph
end

function H.ScaleBoxValue()
    local limits = H.ScaleLimits(state.mode)
    local typed = H.NormalizeScale(H.ParseScaleText(Ui.ScaleBox and Ui.ScaleBox.GetText
        and Ui.ScaleBox:GetText()), limits, true)
    if typed then return typed end
    if state.mode == CFG.modeTarget then return 1 end
    return H.NormalizeScale(state.permScale, limits, true) or limits.min
end

function H.SlotBoxValue()
    local limits = H.SlotLimits(state.mode)
    local raw = H.ParseScaleText(Ui.SlotSizeBox and Ui.SlotSizeBox.GetText
        and Ui.SlotSizeBox:GetText())
    if raw and raw > 0 then
        local typed = H.NormalizeScale(raw, limits, true)
        if typed then return typed end
    end
    local data = H.SavedSlot(state.selectedSlot)
    local size = data and tonumber(data.size) or 0
    if size and size > 0 then return size end
    return H.ScaleBoxValue()
end

function H.UpdateScaleRange()
    if Ui.ScaleRangeLabel and Ui.ScaleRangeLabel.SetText then
        Ui.ScaleRangeLabel:SetText(H.FormatRangeLabel(H.ScaleBoxValue(), H.ScaleLimits(state.mode)))
    end
end

function H.UpdateSlotRange()
    if Ui.SlotRangeLabel and Ui.SlotRangeLabel.SetText then
        Ui.SlotRangeLabel:SetText(H.FormatRangeLabel(H.SlotBoxValue(), H.SlotLimits(state.mode)))
    end
end

-- ---------------------------------------------------------------------------
-- Status / hint sentences
-- ---------------------------------------------------------------------------
function H.StatusText()
    if state.mode == CFG.modeTarget then
        return "Показаны введённые значения. Сохранённые настройки цели не загружаются."
    end
    if not state.synced then
        return "Состояние не получено. Нажмите «Обновить»."
    end
    local parts = {}
    if state.enabled then
        parts[#parts + 1] = "Постоянная внешность включена."
    else
        parts[#parts + 1] = "Сервер отключил постоянную внешность."
    end
    if not state.slotsSupported then
        parts[#parts + 1] = "Слотовые облики недоступны."
    end
    if state.isStaff then
        parts[#parts + 1] = "Доступен режим «На цель (ГМ)»."
    end
    return table.concat(parts, " ")
end

function H.SlotHintText()
    if not state.synced then
        return "Настройки слотов не получены. Для превью введите DisplayID."
    end
    if not state.slotsSupported then
        return "Слотовые облики недоступны на сервере."
    end
    if state.mode == CFG.modeTarget then
        return "Настройки сохраняются для цели. Заклинание меняет ваш облик."
    end
    local morph = state.slots[state.selectedSlot].morph
    if state.unavailableMorphs[morph] then
        return "Сохранённый DisplayID " .. morph .. " недоступен. Выберите другую модель."
    end
    if state.activeSlot == state.selectedSlot then
        return "Повторное применение снимает облик. Форма друида временно скрывает его."
    end
    if morph == 0 then
        return "Слот " .. state.selectedSlot .. " пуст. Укажите DisplayID и нажмите «Сохранить»."
    end
    return "Включите облик кнопкой или заклинанием из книги."
end

function H.TargetNameFromUi()
    if state.mode ~= CFG.modeTarget then return nil, nil end
    local box = Ui.NameBox
    local raw = ""
    if box and type(box.GetText) == "function" then raw = box:GetText() or "" end
    if issecretvalue and issecretvalue(raw) then
        return nil, "Имя персонажа скрыто клиентом."
    end
    local name = H.NormalizeTargetName(raw)
    if name == nil then
        return nil, "Имя персонажа: одно слово без пробелов."
    end
    return name, nil
end

-- ---------------------------------------------------------------------------
-- AIO sync (NN_Appearance)
-- ---------------------------------------------------------------------------
function H.AIO()
    local aio = _G.AIO
    if type(aio) == "table" then return aio end
    return nil
end

function H.BindHandlers()
    if Ui.handlersBound then return true end
    local aio = H.AIO()
    if not aio then return false end
    if type(aio.AddHandlers) == "function" then
        local ok, handlers = pcall(aio.AddHandlers, CFG.aioHandler, {})
        if ok and type(handlers) == "table" then
            handlers.SyncState = function(_, payload) F.SyncState(payload) end
            Ui.handlersBound = true
            return true
        end
        return false
    end
    if type(aio.RegisterEvent) == "function" then
        local ok = pcall(aio.RegisterEvent, CFG.aioHandler, function(_, key, payload)
            if key == "SyncState" then F.SyncState(payload) end
        end)
        if ok then
            Ui.handlersBound = true
            return true
        end
    end
    return false
end

-- Запрос состояния окна. Возвращает true, если сообщение ушло через AIO.
function H.RequestState()
    if H.BindHandlers() and type(ns.AIOHandle) == "function" then
        local ok, result = pcall(ns.AIOHandle, CFG.aioHandler, "RequestState")
        if ok and result ~= false then return true end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Command builders (exported for tests)
-- ---------------------------------------------------------------------------
-- spec = {
--   mode = "self" | "target",
--   kind = "scale" | "morph" | "slot" | "slots" | "effects",
--   slot = 1..3, property = "morph" | "size" | "effect",
--   value = число или строка, name = имя персонажа для ГМ-режима,
-- }
function F.BuildCommand(spec)
    if type(spec) ~= "table" then return nil end
    local mode = spec.mode == CFG.modeTarget and CFG.modeTarget or CFG.modeSelf
    local staff = mode == CFG.modeTarget
    local name, suffix = "", ""
    if staff and spec.name ~= nil then
        name = H.NormalizeTargetName(spec.name)
        if name == nil then return nil end
        if name ~= "" then suffix = " " .. name end
    end

    local kind = spec.kind
    if kind == "scale" then
        local value = H.NormalizeScale(spec.value, H.ScaleLimits(mode), false)
        if not value then return nil end
        if staff then return ".rps sscale " .. H.FormatScale(value) .. suffix end
        return ".rps pperm scale " .. H.FormatScale(value)
    elseif kind == "morph" then
        local id = H.ParseDisplayId(spec.value)
        if not id then return nil end
        if staff then return ".rps smorph " .. tostring(id) .. suffix end
        return ".rps pperm morph " .. tostring(id)
    elseif kind == "slot" then
        local slot = tonumber(spec.slot)
        if not slot or slot ~= math.floor(slot) or slot < 1 or slot > CFG.slotCount then
            return nil
        end
        local property = spec.property
        local raw
        if property == "size" then
            -- 0 возвращает обычный масштаб (сервер разрешает наследование).
            local number = tonumber(spec.value)
            if number == 0 then
                raw = "0"
            else
                local value = H.NormalizeScale(number, H.SlotLimits(mode), false)
                if not value then return nil end
                raw = H.FormatScale(value)
            end
        elseif property == "morph" or property == "effect" then
            local value = H.ParseInteger(spec.value)
            if not value then return nil end
            if property == "morph" and value > CFG.displayIdMax then return nil end
            raw = tostring(value)
        else
            return nil
        end
        if staff then
            return ".rps sslot " .. tostring(slot) .. " " .. property .. " " .. raw .. suffix
        end
        return ".rps pperm slot " .. tostring(slot) .. " " .. property .. " " .. raw
    elseif kind == "slots" then
        if staff then return nil end
        return ".rps pperm slots"
    elseif kind == "effects" then
        if staff then return nil end
        return ".rps pperm effects"
    end
    return nil
end

function F.BuildScaleCommand(mode, value, name)
    return F.BuildCommand({ mode = mode, kind = "scale", value = value, name = name })
end

function F.BuildMorphCommand(mode, value, name)
    return F.BuildCommand({ mode = mode, kind = "morph", value = value, name = name })
end

function F.BuildSlotCommand(mode, slot, property, value, name)
    return F.BuildCommand({ mode = mode, kind = "slot", slot = slot, property = property,
        value = value, name = name })
end

-- Личный whisper самому себе: сервер видит обычную команду от игрока.
function F.SendCommand(command)
    if type(command) ~= "string" or command == "" then return false end
    if type(SendChatMessage) ~= "function" then
        H.PrintError("Отправка сообщений недоступна в этой версии клиента.")
        return false
    end
    local target
    if type(UnitName) == "function" then
        local ok, value = pcall(UnitName, "player")
        if ok then target = value end
    end
    -- Проверка идёт до любой конкатенации: секретное имя нельзя ни сравнивать,
    -- ни превращать в строку.
    if issecretvalue and issecretvalue(target) then
        H.PrintError("Имя персонажа скрыто клиентом: команда не отправлена.")
        return false
    end
    if type(target) ~= "string" or target == "" then
        H.PrintError("Не удалось определить имя персонажа для whisper.")
        return false
    end
    SendChatMessage(command, "WHISPER", nil, target)
    state.lastCommand = command
    return true
end

function F.Submit(spec)
    local command = F.BuildCommand(spec)
    if not command then
        H.PrintError("Значение вне допустимого диапазона: команда не отправлена.")
        return false
    end
    if not F.SendCommand(command) then return false end
    H.Print("Команда: " .. command .. ".")
    return command
end

-- ---------------------------------------------------------------------------
-- State hydration
-- ---------------------------------------------------------------------------
function H.NormalizeSlot(raw)
    local slot = { morph = 0, size = 0, effect = 0 }
    if type(raw) ~= "table" then return slot end
    slot.morph = H.ParseDisplayId(raw.morph) or 0
    local size = tonumber(raw.size)
    if size and size == size and size > 0 then
        slot.size = H.NormalizeScale(size, CFG.staffScale, true) or 0
    end
    slot.effect = H.ParseInteger(raw.effect) or 0
    return slot
end

function H.NormalizeEffects(raw)
    local list, seen = {}, {}
    if type(raw) ~= "table" then return list end
    for _, entry in ipairs(raw) do
        if type(entry) == "table" then
            local id = H.ParseInteger(entry.id)
            local name = H.Text(entry.name)
            if id and id > 0 and name ~= "" and not seen[id] then
                seen[id] = true
                list[#list + 1] = { id = id, name = name }
            end
        end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

function F.SyncState(payload)
    if type(payload) ~= "table" then return false end
    state.enabled = payload.enabled == true
    state.slotsSupported = payload.slotsSupported == true
    state.isStaff = payload.isStaff == true

    local scale = tonumber(payload.permScale)
    if scale and scale == scale and scale > 0 then
        state.permScale = H.NormalizeScale(scale, CFG.staffScale, true) or 1
    else
        state.permScale = 1
    end
    state.permMorph = H.ParseDisplayId(payload.permMorph) or 0
    state.unavailableMorphs = type(payload.unavailableMorphs) == "table" and payload.unavailableMorphs or {}

    local active = tonumber(payload.activeSlot)
    if active and active == math.floor(active) and active >= 1 and active <= CFG.slotCount then
        state.activeSlot = active
    else
        state.activeSlot = 0
    end

    state.slots = {}
    for slot = 1, CFG.slotCount do
        local source = type(payload.slots) == "table" and payload.slots[slot] or nil
        state.slots[slot] = H.NormalizeSlot(source)
    end
    state.effects = H.NormalizeEffects(payload.effects)
    state.synced = true

    -- Поздний ответ не меняет чужую цель и не стирает новый ввод в превью.
    for key, id in pairs(Ui.morphDrafts.self) do
        local saved = key == "main" and state.permMorph or state.slots[key].morph
        if saved == id then Ui.morphDrafts.self[key] = nil end
    end
    if state.mode == CFG.modeTarget then
        F.UpdateSlotTabs()
        F.UpdateEffectDropdown()
    else
        F.ApplyState()
    end
    return true
end

-- ---------------------------------------------------------------------------
-- 3D preview: a single PlayerModel for the whole window with switchable source
-- ---------------------------------------------------------------------------
function H.PreviewSourceSlot(source)
    if type(source) ~= "string" then return nil end
    local slot = tonumber(source:match("^slot(%d+)$"))
    if not slot or slot ~= math.floor(slot) or slot < 1 or slot > CFG.slotCount then
        return nil
    end
    return slot
end

function H.NormalizePreviewSource(source)
    if source == "main" then return "main" end
    local slot = H.PreviewSourceSlot(source)
    if slot then return "slot" .. slot end
    return nil
end

function H.PreviewSourceLabel(source)
    local slot = H.PreviewSourceSlot(source)
    if slot then return "Слот " .. slot end
    return "Основа"
end

function H.PreviewSourceItemLabel(source)
    local value = H.NormalizePreviewSource(source) or "main"
    for _, item in ipairs(CFG.previewSources) do
        if item.value == value then return item.label end
    end
    return CFG.previewSources[1].label
end

function H.MainMorphValue()
    local id = H.ParseDisplayId(Ui.MorphBox and Ui.MorphBox.GetText and Ui.MorphBox:GetText())
    if id ~= nil then return id end
    return H.EditorMorph()
end

function H.SlotMorphValue(slot)
    if slot == (state.selectedSlot or 1) then
        local id = H.ParseDisplayId(Ui.SlotMorphBox and Ui.SlotMorphBox.GetText
            and Ui.SlotMorphBox:GetText())
        if id ~= nil then return id end
    end
    return H.EditorMorph(slot)
end

-- Ввод для превью хранится отдельно от сохранённых настроек, в том числе без AIO.
function H.PreviewMorph(slot, id, submitted)
    if state.mode == CFG.modeSelf and state.synced then
        local saved = slot and state.slots[slot].morph or state.permMorph
        if submitted or id == saved then id = nil end
    end
    Ui.morphDrafts[state.mode][slot or "main"] = id
    return F.SetPreviewSource(slot and "slot" .. slot or "main")
end

-- Размер слота: 0 в поле - наследовать основной рост, как это делает сервер.
function H.SlotPreviewScale(slot)
    if slot == (state.selectedSlot or 1) then
        local box = Ui.SlotSizeBox
        if box and type(box.GetText) == "function" then
            local raw = H.ParseScaleText(box:GetText())
            if raw == 0 then return H.ScaleBoxValue() end
            if raw then
                local typed = H.NormalizeScale(raw, H.SlotLimits(state.mode), true)
                if typed then return typed end
            end
        end
    end
    local data = H.SavedSlot(slot)
    local size = data and tonumber(data.size) or 0
    if size and size > 0 then return size end
    return H.ScaleBoxValue()
end

function H.PreviewValues()
    local source = H.NormalizePreviewSource(state.previewSource) or "main"
    local slot = H.PreviewSourceSlot(source)
    if slot then
        local id = H.SlotMorphValue(slot)
        if id == 0 then id = H.MainMorphValue() end
        return id, H.SlotPreviewScale(slot)
    end
    return H.MainMorphValue(), H.ScaleBoxValue()
end

function H.UpdatePreviewCaption(morph, scale, problem)
    local source = H.NormalizePreviewSource(state.previewSource) or "main"
    if Ui.PreviewCaption and Ui.PreviewCaption.SetText then
        Ui.PreviewCaption:SetText("Превью: " .. H.PreviewSourceLabel(source))
    end
    if Ui.PreviewDetail and Ui.PreviewDetail.SetText then
        local label = morph == 0 and "Родной облик" or "DisplayID " .. morph
        Ui.PreviewDetail:SetText(problem or (label .. " - рост " .. H.FormatScale(scale)))
    end
    if Ui.PreviewSourceSelect then
        local itemLabel = H.PreviewSourceItemLabel(source)
        if Ui.PreviewSourceSelect.SetDefaultText then
            pcall(Ui.PreviewSourceSelect.SetDefaultText, Ui.PreviewSourceSelect, itemLabel)
        end
        if Ui.PreviewSourceSelect.GenerateMenu then
            pcall(Ui.PreviewSourceSelect.GenerateMenu, Ui.PreviewSourceSelect)
        end
        if Ui.PreviewSourceSelect.OverrideText then
            pcall(Ui.PreviewSourceSelect.OverrideText, Ui.PreviewSourceSelect, itemLabel)
        end
    end
end

-- Живой масштаб: чем крупнее рост, тем дальше камера модели.
function H.ApplyModelScale(model, scale)
    if not model then return end
    local value = tonumber(scale)
    if not value or value <= 0 then value = 1 end
    local clamped = math.max(0.45, math.min(2.2, value))
    if type(model.SetCamDistanceScale) == "function" then
        pcall(model.SetCamDistanceScale, model, 1 / clamped)
    end
end

function H.PreviewUnit()
    if state.mode == CFG.modeSelf then return "player" end
    local name = H.TargetNameFromUi()
    if not name or not UnitIsPlayer then return nil end
    local player = UnitIsPlayer("target")
    if (issecretvalue and issecretvalue(player)) or not player then return nil end
    if name ~= "" then
        local target = H.Text(UnitName("target"))
        local lower = strlower or string.lower
        if lower(name) ~= lower(target) then return nil end
    end
    return "target"
end

function H.RenderPreview(model, displayId, scale)
    if not model then return false end
    local id = H.ParseDisplayId(displayId) or 0
    if Ui.PreviewDisplayId ~= id and model.ClearModel then model:ClearModel() end
    model:Show()
    local ok, result
    if id > 0 then
        ok, result = pcall(model.SetDisplayInfo, model, id)
    else
        local resolved, unit = pcall(H.PreviewUnit)
        -- useNativeForm: без слотового морфа, полиморфа или формы друида.
        if resolved and unit then ok, result = pcall(model.SetUnit, model, unit, false, true) end
    end
    if not ok or (issecretvalue and issecretvalue(result)) or result == false then
        model:Hide()
        return false
    end
    H.ApplyModelScale(model, scale)
    return true, id
end

function H.BuildPreviewSourceMenu(_, root)
    if type(root) ~= "table" or type(root.CreateRadio) ~= "function" then return end
    for _, item in ipairs(CFG.previewSources) do
        local value = item.value
        root:CreateRadio(item.label, function()
            return (H.NormalizePreviewSource(state.previewSource) or "main") == value
        end, function()
            F.SetPreviewSource(value)
        end)
    end
end

-- Вращение модели мышью: зажатая левая кнопка тянет модель за курсором.
function H.InstallModelRotation(model)
    if not model or type(model.SetScript) ~= "function" then return end
    if model.SetRotation then pcall(model.SetRotation, model, -0.25) end
    model:SetScript("OnMouseDown", function(self, button)
        if button ~= "LeftButton" or type(GetCursorPosition) ~= "function" then return end
        self.nnDragging = true
        self.nnCursorX = GetCursorPosition()
    end)
    model:SetScript("OnMouseUp", function(self)
        self.nnDragging = false
    end)
    model:SetScript("OnUpdate", function(self, elapsed)
        if not self.nnDragging or type(GetCursorPosition) ~= "function" then return end
        local x = GetCursorPosition()
        if not x then return end
        local scale = 1
        if type(self.GetEffectiveScale) == "function" then
            scale = self:GetEffectiveScale() or 1
        end
        local delta = (x - (self.nnCursorX or x)) / scale
        self.nnCursorX = x
        if delta ~= 0 then
            self.nnRotation = (self.nnRotation or -0.25) + delta * 0.01
            if self.SetRotation then pcall(self.SetRotation, self, self.nnRotation) end
        end
    end)
end

-- ---------------------------------------------------------------------------
-- Right column: premium preview pane in the Transmog window style.
-- ---------------------------------------------------------------------------
function H.CreatePreviewPane(parent)
    local pane = H.CreateSection(parent, nil, CFG.previewWidth, 280)
    if not pane then return nil end
    if pane.SetWidth then pane:SetWidth(CFG.previewWidth) end
    H.ApplyTheme(pane, "card")

    -- Атлас окна Трансмога: та же подложка под 3D-моделью.
    local backdrop = pane.CreateTexture and pane:CreateTexture(nil, "BACKGROUND", nil, 1) or nil
    if backdrop then
        backdrop:SetPoint("TOPLEFT", pane, "TOPLEFT", 4, -8)
        backdrop:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -4, 96)
        if type(backdrop.SetAtlas) == "function" then
            pcall(backdrop.SetAtlas, backdrop, "transmog-locationbg")
        end
        Ui.PreviewBackdrop = backdrop
    end

    -- Единственный PlayerModel на всё окно: слоты показываются им же.
    local model = CreateFrame("PlayerModel", nil, pane)
    if model then
        model:SetPoint("TOPLEFT", pane, "TOPLEFT", 8, -10)
        model:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -8, 100)
        if model.EnableMouse then model:EnableMouse(true) end
        H.InstallModelRotation(model)
        Ui.Model = model
    end

    Ui.PreviewCaption = H.CreateLabel(pane, "Превью: Основа", CFG.colors.gold)
    if Ui.PreviewCaption then
        Ui.PreviewCaption:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", 8, 76)
        Ui.PreviewCaption:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -8, 76)
    end
    Ui.PreviewDetail = H.CreateLabel(pane, "", CFG.colors.muted)
    if Ui.PreviewDetail then
        Ui.PreviewDetail:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", 8, 58)
        Ui.PreviewDetail:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -8, 58)
    end
    Ui.PreviewSourceLabel = H.CreateLabel(pane, "Показать в превью:", CFG.colors.normal)
    if Ui.PreviewSourceLabel then
        Ui.PreviewSourceLabel:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", 8, 38)
        Ui.PreviewSourceLabel:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -8, 38)
    end
    Ui.PreviewSourceSelect = H.CreateDropdown(pane, CFG.previewWidth - 16,
        H.PreviewSourceItemLabel(state.previewSource), H.BuildPreviewSourceMenu)
    if Ui.PreviewSourceSelect then
        Ui.PreviewSourceSelect:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", 8, 8)
        Ui.PreviewSourceSelect:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -8, 8)
    end
    return pane
end

-- Второе мини-окно превью создаётся один раз и только прячется при возврате.
function H.EnsurePreviewMini()
    if Ui.PreviewMini then return Ui.PreviewMini end
    local lib = H.Lib()
    local window = lib and lib.Window
    if type(window) ~= "table" or type(window.CreateMini) ~= "function" then return nil end
    local ok, mini = pcall(window.CreateMini, {
        name = CFG.previewMiniName,
        title = CFG.previewMiniTitle,
        width = CFG.previewMiniWidth,
        height = CFG.previewMiniHeight,
        strata = "HIGH",
        closeOnEscape = false,
        onClose = function()
            -- Закрытие окна превью возвращает колонку в правую часть раздела.
            F.SetPopoutMode(false)
        end,
    })
    if not ok or type(mini) ~= "table" then return nil end
    Ui.PreviewMini = mini
    return mini
end

-- Заклинание закреплено за выбранной вкладкой, даже если активен другой слот.
function H.CreateSlotSwitchButton(parent)
    local inCombat = type(InCombatLockdown) == "function" and InCombatLockdown()
    local button
    if not inCombat and type(CreateFrame) == "function" then
        local ok, frame = pcall(CreateFrame, "Button", nil, parent,
            "SecureActionButtonTemplate,BackdropTemplate")
        if ok and type(frame) == "table" and type(frame.SetAttribute) == "function" then
            button = frame
            button.nnSecure = true
            if button.SetSize then button:SetSize(168, 26) end
            if button.RegisterForClicks then button:RegisterForClicks("AnyUp") end
            button:SetAttribute("useOnKeyDown", false)
            local label = nil
            if type(button.CreateFontString) == "function" then
                label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            end
            if label then
                label:SetPoint("CENTER", button, "CENTER", 0, 0)
                button.nnLabel = label
            end
            if button.SetBackdrop and button.SetBackdropBorderColor then
                button:SetBackdrop({
                    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                    edgeSize = 10,
                    insets = { left = 1, right = 1, top = 1, bottom = 1 },
                })
                button:SetBackdropColor(0.12, 0.10, 0.08, 1)
                button:SetBackdropBorderColor(0.55, 0.45, 0.25, 1)
            end
        end
    end
    if not button and not Ui.SlotSwitch then
        button = H.CreateButton(parent, "Переключить слот", 168, 26, nil,
            "Переключение слота заклинанием из книги заклинаний")
        if button then
            button.nnSecure = false
            button.nnRetryAfterCombat = inCombat
        end
    end
    if not button then return end
    if button.nnLabel == nil then button.nnLabel = button end
    if not button.nnSecure and button.SetScript then
        button:SetScript("OnClick", function()
            local spell = CFG.slotSpells[state.selectedSlot] or CFG.slotSpells[1]
            H.Print(("Заклинание переключения облика %d есть в книге заклинаний: "):format(spell)
                .. "перетащите его на панель.")
        end)
    end
    if Ui.SlotSwitch then Ui.SlotSwitch:Hide() end
    Ui.SlotSwitch = button
    Ui.SlotSwitchLabel = button.nnLabel
    local anchor = Ui.SlotTabs[CFG.slotCount]
    if anchor then
        button:SetPoint("LEFT", anchor, "RIGHT", 14, 0)
    else
        button:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, -32)
    end
end

-- ---------------------------------------------------------------------------
-- Apply state -> widgets
-- ---------------------------------------------------------------------------
function F.ApplyState()
    if not Ui.Frame then return end
    if Ui.Status and Ui.Status.SetText then
        Ui.Status:SetText(H.StatusText())
        H.MarkStatus(Ui.Status, state.synced and "info" or "warn")
    end

    local limits = H.ScaleLimits(state.mode)
    local displayScale = state.mode == CFG.modeTarget and 1 or H.NormalizeScale(state.permScale, limits, true)
    if Ui.ScaleBox and Ui.ScaleBox.SetText and not Ui.ScaleEditing then
        Ui.ScaleBox:SetText(H.FormatScale(displayScale))
    end
    H.SyncScaleSliders(Ui.ScaleSliders, displayScale)
    if Ui.MorphBox and Ui.MorphBox.SetText then
        Ui.MorphBox:SetText(tostring(H.EditorMorph()))
    end

    F.UpdateSlotTabs()
    F.FillSlotFields()
    F.UpdateSlotSpell()
    F.UpdateEffectDropdown()
    H.UpdateScaleRange()
    H.UpdateSlotRange()
    F.RefreshPreview()

    if Ui.MainHint and Ui.MainHint.SetText then
        if not state.synced then
            Ui.MainHint:SetText("Настройки не получены. DisplayID 0 показывает родной облик персонажа.")
        elseif state.enabled then
            Ui.MainHint:SetText("При входе рост вне 0.80-1.05 сбрасывается до 1.00, даже после изменения ГМ.")
        else
            Ui.MainHint:SetText("Сервер отключил постоянную внешность: команды могут быть отклонены.")
        end
    end
end

-- ---------------------------------------------------------------------------
-- Window
-- ---------------------------------------------------------------------------
function F.BuildUi(parent)
    if type(CreateFrame) ~= "function" or not parent then return nil end
    local frame = CreateFrame("Frame", nil, parent)
    if not frame then return nil end
    frame:SetAllPoints(parent)
    frame:Hide()
    Ui.Frame = frame
    local lib = H.Lib()

    -- Прокручиваемое содержимое: секции фиксированной высоты, ширина тянется
    -- за окном (полнооконный раздел и мини-окно).
    local scroll
    if lib.Scroll and type(lib.Scroll.CreateFrame) == "function" then
        local ok, created = pcall(lib.Scroll.CreateFrame, frame)
        if ok and created then scroll = created end
    end
    if not scroll then
        scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
    end
    if not scroll then return nil end
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(CFG.contentWidth, CFG.contentHeight)
    if scroll.SetScrollChild then scroll:SetScrollChild(content) end
    Ui.Scroll, Ui.Content = scroll, content
    if scroll.HookScript then
        scroll:HookScript("OnSizeChanged", function(self, width)
            width = width or (self.GetWidth and self:GetWidth()) or 0
            if width and width > 120 then
                content:SetWidth(math.max(CFG.contentMinWidth, width - 4))
            end
        end)
    end

    -- -----------------------------------------------------------------------
    -- Нижний статус-бар в стиле окна Трансмога (Wardrobe.lua:273-285).
    -- -----------------------------------------------------------------------
    local footer = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    if footer then
        footer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 8, 3)
        footer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 3)
        footer:SetHeight(CFG.footerHeight)
        H.ApplyTheme(footer, "input")
        local status = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if status then
            status:SetPoint("LEFT", footer, "LEFT", 18, 0)
            status:SetPoint("RIGHT", footer, "RIGHT", -8, 0)
            status:SetJustifyH("LEFT")
            status:SetText(H.StatusText())
            Ui.Status = status
        end
        Ui.Footer = footer
    end

    -- -----------------------------------------------------------------------
    -- One shared 3D preview column: a single PlayerModel for the whole window.
    -- In the popout it is reparented into the second mini-window.
    -- -----------------------------------------------------------------------
    Ui.PreviewPane = H.CreatePreviewPane(frame)

    -- -----------------------------------------------------------------------
    -- Top panel: refresh + mode switch + optional offline character name
    -- -----------------------------------------------------------------------
    local top = CreateFrame("Frame", nil, content)
    top:SetPoint("TOPLEFT", content, "TOPLEFT", CFG.sectionX, -CFG.topRow1Y)
    top:SetPoint("TOPRIGHT", content, "TOPRIGHT", -CFG.sectionX, -CFG.topRow1Y)
    top:SetHeight(26)
    Ui.Top = top

    Ui.RefreshButton = H.CreateButton(top, "Обновить", 100, 24, function()
        F.Refresh()
    end, "Запросить состояние обликов у сервера (NN_Appearance)")
    if Ui.RefreshButton then Ui.RefreshButton:SetPoint("TOPLEFT", top, "TOPLEFT", 0, 0) end

    Ui.SelfMode = H.CreateButton(top, "На себя", 96, 24, function()
        F.SetMode(CFG.modeSelf)
    end, "Рост, морф и слоты своего персонажа (.rps pperm)")
    if Ui.SelfMode then
        if Ui.RefreshButton then
            Ui.SelfMode:SetPoint("LEFT", Ui.RefreshButton, "RIGHT", 6, 0)
        else
            Ui.SelfMode:SetPoint("TOPLEFT", top, "TOPLEFT", 0, 0)
        end
    end

    Ui.TargetMode = H.CreateButton(top, "На цель (ГМ)", 130, 24, function()
        F.SetMode(CFG.modeTarget)
    end, "Рост, морф и слоты цели или указанного персонажа (.rps sscale, smorph, sslot)")
    if Ui.TargetMode then
        local anchor = Ui.SelfMode or Ui.RefreshButton or top
        Ui.TargetMode:SetPoint("LEFT", anchor, "RIGHT", 6, 0)
    end

    Ui.ModeHint = H.CreateLabel(top, "Режим: на себя", CFG.colors.muted)
    if Ui.ModeHint then
        local anchor = Ui.TargetMode or Ui.SelfMode or top
        Ui.ModeHint:SetPoint("LEFT", anchor, "RIGHT", 12, 0)
        Ui.ModeHint:SetPoint("RIGHT", top, "RIGHT", 0, 0)
    end

    -- Строка 2: необязательное имя персонажа для правки офлайн.
    local nameRow = CreateFrame("Frame", nil, content)
    nameRow:SetPoint("TOPLEFT", content, "TOPLEFT", CFG.sectionX + 2, -CFG.topRow2Y)
    nameRow:SetPoint("TOPRIGHT", content, "TOPRIGHT", -CFG.sectionX - 2, -CFG.topRow2Y)
    nameRow:SetHeight(22)
    Ui.NameRow = nameRow

    Ui.NameLabel = H.CreateLabel(nameRow, "Имя персонажа (необязательно):", CFG.colors.muted)
    if Ui.NameLabel then Ui.NameLabel:SetPoint("LEFT", nameRow, "LEFT", 0, 0) end
    Ui.NameBox = H.CreateEditBox(nameRow, 160, 22, false)
    if Ui.NameBox then
        if Ui.NameLabel then
            Ui.NameBox:SetPoint("LEFT", Ui.NameLabel, "RIGHT", 6, 0)
        else
            Ui.NameBox:SetPoint("LEFT", nameRow, "LEFT", 0, 0)
        end
        if Ui.NameBox.SetMaxLetters then Ui.NameBox:SetMaxLetters(64) end
        if Ui.NameBox.HookScript then
            Ui.NameBox:HookScript("OnTextChanged", function()
                if state.mode == CFG.modeTarget then F.RefreshPreview() end
            end)
        end
        if type(H.Widgets().SetTooltip) == "function" then
            pcall(H.Widgets().SetTooltip, Ui.NameBox, "Имя персонажа для правки офлайн",
                "Пустое поле - правка текущей цели.")
        end
    end
    Ui.NameHint = H.CreateLabel(nameRow, "Пусто - текущая цель", CFG.colors.muted)
    if Ui.NameHint then
        local anchor = Ui.NameBox or nameRow
        Ui.NameHint:SetPoint("LEFT", anchor, "RIGHT", 10, 0)
    end

    -- -----------------------------------------------------------------------
    -- Section: main appearance and scale
    -- -----------------------------------------------------------------------
    local main = H.CreateSection(content, "Основной облик и рост", nil, CFG.mainHeight)
    if not main then return frame end
    main:SetPoint("TOPLEFT", content, "TOPLEFT", CFG.sectionX, -CFG.mainY)
    main:SetPoint("TOPRIGHT", content, "TOPRIGHT", -CFG.sectionX, -CFG.mainY)
    Ui.MainSection = main

    local scaleLabel = H.CreateLabel(main, "Рост персонажа", CFG.colors.normal)
    if scaleLabel then scaleLabel:SetPoint("TOPLEFT", main, "TOPLEFT", 12, -32) end
    Ui.ScaleRangeLabel = H.CreateLabel(main, H.FormatRangeLabel(state.permScale or 1,
        H.ScaleLimits(state.mode)), CFG.colors.muted)
    if Ui.ScaleRangeLabel then
        Ui.ScaleRangeLabel:SetPoint("TOPRIGHT", main, "TOPRIGHT", -12, -32)
    end

    local function OnScaleSlider(mode, value)
        if Ui.syncing then return end
        local limits = H.ScaleLimits(mode)
        local clamped = H.NormalizeScale(value, limits, true) or limits.min
        if Ui.ScaleBox and Ui.ScaleBox.SetText then
            Ui.ScaleBox:SetText(H.FormatScale(clamped))
        end
        H.SyncScaleSliders(Ui.ScaleSliders, clamped)
        H.UpdateScaleRange()
        -- Правка основного роста показывает в превью основной облик.
        F.SetPreviewSource("main")
    end
    Ui.ScaleSliders = H.CreateScaleSliderPair(main, OnScaleSlider, H.ScaleLimits)
    H.AnchorSliderPair(Ui.ScaleSliders, main, -50)

    Ui.ScaleBox = H.CreateEditBox(main, 96, 22, false)
    if Ui.ScaleBox then
        Ui.ScaleBox:SetPoint("TOPLEFT", main, "TOPLEFT", 12, -84)
        Ui.ScaleBox:SetScript("OnEnterPressed", function(self)
            if Ui._ApplyScale then Ui._ApplyScale() end
            if self.ClearFocus then self:ClearFocus() end
        end)
        if Ui.ScaleBox.HookScript then
            Ui.ScaleBox:HookScript("OnTextChanged", function(self, user)
                if Ui.syncing or user == false then return end
                local v = H.NormalizeScale(H.ParseScaleText(self:GetText()),
                    H.ScaleLimits(state.mode), true)
                if v then
                    H.SyncScaleSliders(Ui.ScaleSliders, v)
                    H.UpdateScaleRange()
                    F.SetPreviewSource("main")
                end
            end)
        end
    end

    Ui.ScaleApply = H.CreateButton(main, "Применить", 110, 24, function()
        if Ui._ApplyScale then Ui._ApplyScale() end
    end, "Отправить рост персонажа на сервер")
    if Ui.ScaleApply then Ui.ScaleApply:SetPoint("TOPLEFT", main, "TOPLEFT", 116, -83) end

    Ui.ScaleReset = H.CreateButton(main, "Сброс (1.0)", 118, 24, function()
        if Ui._ScaleReset then Ui._ScaleReset() end
    end, "Вернуть обычный рост (1.0)")
    if Ui.ScaleReset then Ui.ScaleReset:SetPoint("TOPLEFT", main, "TOPLEFT", 234, -83) end

    local morphLabel = H.CreateLabel(main, "Основной морф (DisplayID)", CFG.colors.normal)
    if morphLabel then morphLabel:SetPoint("TOPLEFT", main, "TOPLEFT", 12, -120) end

    Ui.MorphBox = H.CreateEditBox(main, 110, 22, true)
    if Ui.MorphBox then
        Ui.MorphBox:SetPoint("TOPLEFT", main, "TOPLEFT", 12, -140)
        Ui.MorphBox:SetScript("OnEnterPressed", function(self)
            if Ui._ApplyMorph then Ui._ApplyMorph() end
            if self.ClearFocus then self:ClearFocus() end
        end)
        if Ui.MorphBox.HookScript then
            Ui.MorphBox:HookScript("OnTextChanged", function(self, user)
                if Ui.syncing or user == false then return end
                local id = H.ParseDisplayId(self:GetText())
                -- Ввод DisplayID в основном блоке показывает основной облик.
                if id ~= nil then H.PreviewMorph(nil, id) end
            end)
        end
    end

    Ui.MorphApply = H.CreateButton(main, "Применить", 96, 24, function()
        if Ui._ApplyMorph then Ui._ApplyMorph() end
    end, "Применить постоянный морф (.rps pperm morph / .rps smorph)")
    if Ui.MorphApply then Ui.MorphApply:SetPoint("TOPLEFT", main, "TOPLEFT", 130, -139) end

    Ui.MorphClear = H.CreateButton(main, "Снять (0)", 108, 24, function()
        if Ui._MorphClear then Ui._MorphClear() end
    end, "Снять постоянный морф")
    if Ui.MorphClear then Ui.MorphClear:SetPoint("TOPLEFT", main, "TOPLEFT", 234, -139) end

    Ui.MorphPreview = H.CreateButton(main, "Превью", 96, 24, function()
        if Ui._MorphPreview then Ui._MorphPreview() end
    end, "Показать DisplayID в 3D-окне")
    if Ui.MorphPreview then Ui.MorphPreview:SetPoint("TOPLEFT", main, "TOPLEFT", 348, -139) end

    Ui.MainHint = H.CreateLabel(main, "", CFG.colors.muted)
    if Ui.MainHint then
        Ui.MainHint:SetPoint("TOPLEFT", main, "TOPLEFT", 12, -176)
        Ui.MainHint:SetPoint("TOPRIGHT", main, "TOPRIGHT", -12, -176)
        if Ui.MainHint.SetWordWrap then Ui.MainHint:SetWordWrap(true) end
        if Ui.MainHint.SetHeight then Ui.MainHint:SetHeight(36) end
    end
    local mainNote = H.CreateLabel(main, "Превью не сохраняется: это только просмотр модели.",
        CFG.colors.muted)
    if mainNote then
        mainNote:SetPoint("TOPLEFT", main, "TOPLEFT", 12, -216)
        mainNote:SetPoint("TOPRIGHT", main, "TOPRIGHT", -12, -216)
        if mainNote.SetWordWrap then mainNote:SetWordWrap(true) end
        if mainNote.SetHeight then mainNote:SetHeight(24) end
    end

    -- -----------------------------------------------------------------------
    -- Section: slot appearances 1-3
    -- -----------------------------------------------------------------------
    local slots = H.CreateSection(content, "Слотовые облики (1-3)", nil, CFG.slotHeight)
    if not slots then return frame end
    slots:SetPoint("TOPLEFT", content, "TOPLEFT", CFG.sectionX, -CFG.slotY)
    slots:SetPoint("TOPRIGHT", content, "TOPRIGHT", -CFG.sectionX, -CFG.slotY)
    Ui.SlotSection = slots

    local tabWidth, tabHeight, tabGap = 112, 26, 6
    Ui.SlotTabs = {}
    for slot = 1, CFG.slotCount do
        local anchor = (slot == 1) and slots or (Ui.SlotTabs[slot - 1] or slots)
        local button = H.CreateButton(slots, "Слот " .. slot, tabWidth, tabHeight, function()
            F.SelectSlot(slot)
        end, "Показать и настроить облик слота " .. slot)
        if button then
            if slot == 1 then
                button:SetPoint("TOPLEFT", slots, "TOPLEFT", 12, -32)
            else
                button:SetPoint("LEFT", anchor, "RIGHT", tabGap, 0)
            end
            Ui.SlotTabs[slot] = button
        end
    end

    H.CreateSlotSwitchButton(slots)

    -- Второго PlayerModel нет: тот же Ui.Model показывает выбранный слот.
    Ui.SlotHint = H.CreateLabel(slots, H.SlotHintText(), CFG.colors.muted)
    if Ui.SlotHint then
        Ui.SlotHint:SetPoint("TOPLEFT", slots, "TOPLEFT", 12, -66)
        Ui.SlotHint:SetPoint("TOPRIGHT", slots, "TOPRIGHT", -12, -66)
    end

    local slotMorphLabel = H.CreateLabel(slots, "Модель слота (DisplayID)", CFG.colors.normal)
    if slotMorphLabel then slotMorphLabel:SetPoint("TOPLEFT", slots, "TOPLEFT", 12, -90) end

    Ui.SlotMorphBox = H.CreateEditBox(slots, 110, 22, true)
    if Ui.SlotMorphBox then
        Ui.SlotMorphBox:SetPoint("TOPLEFT", slots, "TOPLEFT", 12, -110)
        Ui.SlotMorphBox:SetScript("OnEnterPressed", function(self)
            if Ui._SlotMorphSave then Ui._SlotMorphSave() end
            if self.ClearFocus then self:ClearFocus() end
        end)
        if Ui.SlotMorphBox.HookScript then
            Ui.SlotMorphBox:HookScript("OnTextChanged", function(self, user)
                if Ui.syncing or user == false then return end
                local id = H.ParseDisplayId(self:GetText())
                -- Ввод DisplayID слота показывает в превью этот слот.
                if id ~= nil then H.PreviewMorph(state.selectedSlot, id) end
            end)
        end
    end

    Ui.SlotMorphSave = H.CreateButton(slots, "Сохранить", 104, 24, function()
        if Ui._SlotMorphSave then Ui._SlotMorphSave() end
    end, "Сохранить модель слота и обновить превью")
    if Ui.SlotMorphSave then Ui.SlotMorphSave:SetPoint("TOPLEFT", slots, "TOPLEFT", 130, -109) end

    Ui.SlotMorphReset = H.CreateButton(slots, "Сброс (0)", 108, 24, function()
        if Ui._SlotMorphReset then Ui._SlotMorphReset() end
    end, "Снять модель слота")
    if Ui.SlotMorphReset then Ui.SlotMorphReset:SetPoint("TOPLEFT", slots, "TOPLEFT", 240, -109) end

    Ui.SlotMorphPreview = H.CreateButton(slots, "Превью", 96, 24, function()
        local id = H.ParseDisplayId(Ui.SlotMorphBox and Ui.SlotMorphBox.GetText
            and Ui.SlotMorphBox:GetText())
        if id ~= nil then H.PreviewMorph(state.selectedSlot, id) end
    end, "Показать модель слота в 3D-превью")
    if Ui.SlotMorphPreview then Ui.SlotMorphPreview:SetPoint("TOPLEFT", slots, "TOPLEFT", 354, -109) end

    local slotSizeLabel = H.CreateLabel(slots, "Размер слота", CFG.colors.normal)
    if slotSizeLabel then slotSizeLabel:SetPoint("TOPLEFT", slots, "TOPLEFT", 12, -146) end
    Ui.SlotRangeLabel = H.CreateLabel(slots, H.FormatRangeLabel(state.permScale or 1,
        H.SlotLimits(state.mode)), CFG.colors.muted)
    if Ui.SlotRangeLabel then
        Ui.SlotRangeLabel:SetPoint("TOPRIGHT", slots, "TOPRIGHT", -12, -146)
    end

    local function OnSlotSizeSlider(mode, value)
        if Ui.syncing then return end
        local limits = H.SlotLimits(mode)
        local clamped = H.NormalizeScale(value, limits, true) or limits.min
        if Ui.SlotSizeBox and Ui.SlotSizeBox.SetText then
            Ui.SlotSizeBox:SetText(H.FormatScale(clamped))
        end
        H.SyncScaleSliders(Ui.SlotSizeSliders, clamped)
        H.UpdateSlotRange()
        -- Правка размера слота показывает в превью этот слот.
        F.SetPreviewSource("slot" .. (state.selectedSlot or 1))
    end
    Ui.SlotSizeSliders = H.CreateScaleSliderPair(slots, OnSlotSizeSlider, H.SlotLimits)
    H.AnchorSliderPair(Ui.SlotSizeSliders, slots, -164)

    Ui.SlotSizeBox = H.CreateEditBox(slots, 96, 22, false)
    if Ui.SlotSizeBox then
        Ui.SlotSizeBox:SetPoint("TOPLEFT", slots, "TOPLEFT", 12, -194)
        Ui.SlotSizeBox:SetScript("OnEnterPressed", function(self)
            if Ui._SlotSizeSave then Ui._SlotSizeSave() end
            if self.ClearFocus then self:ClearFocus() end
        end)
        if Ui.SlotSizeBox.HookScript then
            Ui.SlotSizeBox:HookScript("OnTextChanged", function(self, user)
                if Ui.syncing or user == false then return end
                local v = H.NormalizeScale(H.ParseScaleText(self:GetText()),
                    H.SlotLimits(state.mode), true)
                if v then
                    H.SyncScaleSliders(Ui.SlotSizeSliders, v)
                    H.UpdateSlotRange()
                    F.SetPreviewSource("slot" .. (state.selectedSlot or 1))
                end
            end)
        end
    end

    Ui.SlotSizeSave = H.CreateButton(slots, "Сохранить", 110, 24, function()
        if Ui._SlotSizeSave then Ui._SlotSizeSave() end
    end, "Сохранить размер слота")
    if Ui.SlotSizeSave then Ui.SlotSizeSave:SetPoint("TOPLEFT", slots, "TOPLEFT", 116, -193) end

    Ui.SlotSizeReset = H.CreateButton(slots, "Обычный (0)", 118, 24, function()
        if Ui._SlotSizeReset then Ui._SlotSizeReset() end
    end, "Вернуть обычный размер слота (0)")
    if Ui.SlotSizeReset then Ui.SlotSizeReset:SetPoint("TOPLEFT", slots, "TOPLEFT", 234, -193) end

    local effectLabel = H.CreateLabel(slots, "Эффект превращения", CFG.colors.normal)
    if effectLabel then effectLabel:SetPoint("TOPLEFT", slots, "TOPLEFT", 12, -228) end

    local function BuildEffectMenu(_, root)
        if type(root) ~= "table" or type(root.CreateRadio) ~= "function" then return end
        local function current()
            local box = Ui.EffectBox
            if not box or type(box.GetText) ~= "function" then return 0 end
            return H.ParseInteger(box:GetText()) or 0
        end
        local function choose(id)
            if Ui.EffectBox and Ui.EffectBox.SetText then Ui.EffectBox:SetText(tostring(id)) end
            F.UpdateEffectDropdown()
        end
        root:CreateRadio("0 - Без эффекта", function() return current() == 0 end,
            function() choose(0) end)
        for _, effect in ipairs(state.effects) do
            local id = effect.id
            root:CreateRadio(tostring(id) .. " - " .. effect.name, function() return current() == id end,
                function() choose(id) end)
        end
    end

    Ui.EffectDropdown = H.CreateDropdown(slots, 244, "0 - Без эффекта", BuildEffectMenu)
    if Ui.EffectDropdown then
        Ui.EffectDropdown:SetPoint("TOPLEFT", slots, "TOPLEFT", 12, -248)
    end

    local effectIdLabel = H.CreateLabel(slots, "ID", CFG.colors.muted)
    if effectIdLabel then effectIdLabel:SetPoint("TOPLEFT", slots, "TOPLEFT", 264, -252) end
    Ui.EffectBox = H.CreateEditBox(slots, 78, 22, true)
    if Ui.EffectBox then
        Ui.EffectBox:SetPoint("TOPLEFT", slots, "TOPLEFT", 286, -248)
        Ui.EffectBox:SetScript("OnEnterPressed", function(self)
            if Ui._SlotEffectSave then Ui._SlotEffectSave() end
            if self.ClearFocus then self:ClearFocus() end
        end)
    end
    Ui.SlotEffectSave = H.CreateButton(slots, "Сохранить", 104, 24, function()
        if Ui._SlotEffectSave then Ui._SlotEffectSave() end
    end, "Сохранить эффект превращения слота")
    if Ui.SlotEffectSave then Ui.SlotEffectSave:SetPoint("TOPLEFT", slots, "TOPLEFT", 372, -247) end

    Ui.EffectsList = H.CreateButton(slots, "Список в чат", 150, 24, function()
        if Ui._EffectsList then Ui._EffectsList() end
    end, "Показать список эффектов в чате (.rps pperm effects)")
    if Ui.EffectsList then Ui.EffectsList:SetPoint("TOPLEFT", slots, "TOPLEFT", 12, -280) end

    local slotNote = H.CreateLabel(slots,
        "Слот переключается заклинанием из книги; настройки слотов применяет сервер.",
        CFG.colors.muted)
    if slotNote then
        slotNote:SetPoint("TOPLEFT", slots, "TOPLEFT", 12, -312)
        slotNote:SetPoint("TOPRIGHT", slots, "TOPRIGHT", -12, -312)
        if slotNote.SetWordWrap then slotNote:SetWordWrap(true) end
        if slotNote.SetHeight then slotNote:SetHeight(24) end
    end

    -- -----------------------------------------------------------------------
    -- Handlers (declare after controls so closures only need Ui fields)
    -- -----------------------------------------------------------------------
    local function SubmitFromUi(spec)
        spec.mode = state.mode
        if state.mode == CFG.modeTarget then
            local name, problem = H.TargetNameFromUi()
            if problem then
                H.PrintError(problem)
                return false
            end
            spec.name = name
        end
        return F.Submit(spec)
    end

    Ui._ApplyScale = function()
        local limits = H.ScaleLimits(state.mode)
        local value = H.NormalizeScale(H.ParseScaleText(Ui.ScaleBox and Ui.ScaleBox.GetText
            and Ui.ScaleBox:GetText()), limits, true)
        if not value then
            H.PrintError("Укажите число от " .. H.FormatScale(limits.min) .. " до "
                .. H.FormatScale(limits.max) .. ".")
            return false
        end
        if Ui.ScaleBox and Ui.ScaleBox.SetText then Ui.ScaleBox:SetText(H.FormatScale(value)) end
        H.SyncScaleSliders(Ui.ScaleSliders, value)
        H.UpdateScaleRange()
        local command = SubmitFromUi({ kind = "scale", value = value })
        if command then F.SetPreviewSource("main") end
        return command
    end

    Ui._ScaleReset = function()
        local limits = H.ScaleLimits(state.mode)
        if Ui.ScaleBox and Ui.ScaleBox.SetText then Ui.ScaleBox:SetText("1") end
        H.SyncScaleSliders(Ui.ScaleSliders, 1)
        H.UpdateScaleRange()
        local command = SubmitFromUi({ kind = "scale", value = 1 })
        if command then F.SetPreviewSource("main") end
        return command
    end

    Ui._ApplyMorph = function()
        local id = H.ParseDisplayId(Ui.MorphBox and Ui.MorphBox.GetText
            and Ui.MorphBox:GetText())
        if not id then
            H.PrintError("DisplayID: целое число от 0 до 4294967295.")
            return false
        end
        local command = SubmitFromUi({ kind = "morph", value = id })
        if command then H.PreviewMorph(nil, id, true) end
        return command
    end

    Ui._MorphClear = function()
        local command = SubmitFromUi({ kind = "morph", value = 0 })
        if command then
            if Ui.MorphBox and Ui.MorphBox.SetText then Ui.MorphBox:SetText("0") end
            H.PreviewMorph(nil, 0, true)
        end
        return command
    end

    Ui._MorphPreview = function()
        local id = H.ParseDisplayId(Ui.MorphBox and Ui.MorphBox.GetText
            and Ui.MorphBox:GetText())
        if id == nil then
            H.PrintError("DisplayID: целое число от 0 до 4294967295.")
            return false
        end
        return H.PreviewMorph(nil, id)
    end

    Ui._SlotMorphSave = function()
        local id = H.ParseDisplayId(Ui.SlotMorphBox and Ui.SlotMorphBox.GetText
            and Ui.SlotMorphBox:GetText())
        if not id then
            H.PrintError("DisplayID: целое число от 0 до 4294967295.")
            return false
        end
        local command = SubmitFromUi({ kind = "slot", slot = state.selectedSlot,
            property = "morph", value = id })
        if command then H.PreviewMorph(state.selectedSlot, id, true) end
        return command
    end

    Ui._SlotMorphReset = function()
        local command = SubmitFromUi({ kind = "slot", slot = state.selectedSlot,
            property = "morph", value = 0 })
        if command then
            if Ui.SlotMorphBox and Ui.SlotMorphBox.SetText then Ui.SlotMorphBox:SetText("0") end
            H.PreviewMorph(state.selectedSlot, 0, true)
        end
        return command
    end

    Ui._SlotSizeSave = function()
        local limits = H.SlotLimits(state.mode)
        local raw = H.ParseScaleText(Ui.SlotSizeBox and Ui.SlotSizeBox.GetText
            and Ui.SlotSizeBox:GetText())
        local value
        if raw == 0 then
            value = 0
        else
            value = H.NormalizeScale(raw, limits, true)
        end
        if value == nil then
            H.PrintError("Размер от " .. H.FormatScale(limits.min) .. " до "
                .. H.FormatScale(limits.max) .. " или 0 для обычного.")
            return false
        end
        if Ui.SlotSizeBox and Ui.SlotSizeBox.SetText then
            Ui.SlotSizeBox:SetText(value == 0 and "0" or H.FormatScale(value))
        end
        H.SyncScaleSliders(Ui.SlotSizeSliders, value == 0 and limits.min or value)
        H.UpdateSlotRange()
        local command = SubmitFromUi({ kind = "slot", slot = state.selectedSlot,
            property = "size", value = value })
        if command then F.SetPreviewSource("slot" .. (state.selectedSlot or 1)) end
        return command
    end

    Ui._SlotSizeReset = function()
        local limits = H.SlotLimits(state.mode)
        local command = SubmitFromUi({ kind = "slot", slot = state.selectedSlot,
            property = "size", value = 0 })
        if command then
            if Ui.SlotSizeBox and Ui.SlotSizeBox.SetText then Ui.SlotSizeBox:SetText("0") end
            H.SyncScaleSliders(Ui.SlotSizeSliders, limits.min)
            H.UpdateSlotRange()
            F.SetPreviewSource("slot" .. (state.selectedSlot or 1))
        end
        return command
    end

    Ui._SlotEffectSave = function()
        local id = H.ParseInteger(Ui.EffectBox and Ui.EffectBox.GetText
            and Ui.EffectBox:GetText())
        if not id then
            H.PrintError("Эффект: целое число из списка (.rps pperm effects) или 0.")
            return false
        end
        return SubmitFromUi({ kind = "slot", slot = state.selectedSlot,
            property = "effect", value = id })
    end

    Ui._EffectsList = function()
        return F.SendCommand(".rps pperm effects")
    end

    -- -----------------------------------------------------------------------
    -- Wire-up
    -- -----------------------------------------------------------------------
    F.ApplyMode(state.mode)
    F.UpdateSlotTabs()
    F.FillSlotFields()
    F.UpdateEffectDropdown()
    F.UpdateSlotSpell()
    H.UpdateScaleRange()
    H.UpdateSlotRange()
    F.SetDockedLayout()
    F.RefreshPreview()

    if frame.RegisterEvent then
        frame:RegisterEvent("PLAYER_REGEN_ENABLED")
        frame:RegisterEvent("PLAYER_TARGET_CHANGED")
        if frame.RegisterUnitEvent then
            frame:RegisterUnitEvent("UNIT_MODEL_CHANGED", "player", "target")
            frame:RegisterUnitEvent("UNIT_AURA", "player")
        else
            frame:RegisterEvent("UNIT_AURA")
        end
    end
    if frame.SetScript then
        frame:SetScript("OnEvent", function(self, event, unit)
            if event == "PLAYER_REGEN_ENABLED" then
                if Ui.SlotSwitch and Ui.SlotSwitch.nnRetryAfterCombat then
                    Ui.SlotSwitch.nnRetryAfterCombat = false
                    H.CreateSlotSwitchButton(Ui.SlotSection)
                    F.UpdateSlotTabs()
                end
                F.UpdateSlotSpell()
            elseif event == "PLAYER_TARGET_CHANGED" or event == "UNIT_MODEL_CHANGED" then
                if event == "PLAYER_TARGET_CHANGED" then unit = "target" end
                if (issecretvalue and issecretvalue(unit)) or (Ui.PreviewDisplayId or 0) > 0 then return end
                local expected = state.mode == CFG.modeTarget and "target" or "player"
                if unit == expected and (not self.IsVisible or self:IsVisible()) then F.RefreshPreview() end
                return
            elseif event ~= "UNIT_AURA" or (issecretvalue and issecretvalue(unit)) or unit ~= "player" then
                return
            end
            if not self.IsVisible or self:IsVisible() then H.RefreshActiveSlot() end
        end)
        frame:SetScript("OnShow", function()
            H.BindHandlers()
            F.ApplyState()
            if not state.synced then H.RequestState() else H.RefreshActiveSlot() end
        end)
    end

    return frame
end

-- ---------------------------------------------------------------------------
-- Mode / slot selection / preview source (public for tests and quick wiring)
-- ---------------------------------------------------------------------------
function F.SetMode(mode)
    local previous = state.mode
    state.mode = mode == CFG.modeTarget and CFG.modeTarget or CFG.modeSelf
    if previous ~= state.mode then F.ApplyState() end
    F.ApplyMode(state.mode)
    return state.mode
end

function F.SelectSlot(slot)
    slot = tonumber(slot)
    if not slot or slot ~= math.floor(slot) or slot < 1 or slot > CFG.slotCount then
        return false
    end
    if slot ~= state.selectedSlot and Ui.SlotSwitch and Ui.SlotSwitch.nnSecure
        and type(InCombatLockdown) == "function" and InCombatLockdown() then
        H.Print("В бою вкладка облика заблокирована. Используйте заклинание из книги или с панели.")
        return false
    end
    state.selectedSlot = slot
    F.FillSlotFields()
    F.UpdateSlotTabs()
    F.UpdateSlotSpell()
    -- Выбор вкладки слота переключает единственное превью на этот слот.
    F.SetPreviewSource("slot" .. slot)
    return true
end

function F.Refresh()
    if state.mode == CFG.modeTarget then return F.RefreshPreview() end
    if H.RequestState() then
        Ui.morphDrafts.self = {}
        if Ui.Status and Ui.Status.SetText then
            Ui.Status:SetText("Запрос состояния отправлен...")
        end
        return true
    end
    -- Без AIO состояние известно только из чата: сервер печатает список слотов.
    if Ui.Status and Ui.Status.SetText then
        Ui.Status:SetText("AIO недоступен: список обликов отправлен в чат.")
    end
    return F.SendCommand(".rps pperm slots")
end

function F.RefreshPreview()
    local morph, scale = H.PreviewValues()
    local unavailable = state.unavailableMorphs[morph] == true
    local ok, shown = H.RenderPreview(Ui.Model, unavailable and 0 or morph, scale)
    Ui.PreviewDisplayId = shown
    Ui.PreviewScale = ok and scale or nil
    local problem
    if unavailable or (not ok and morph > 0) then
        problem = "DisplayID " .. morph .. " недоступен"
    elseif not ok then
        problem = state.mode == CFG.modeTarget and "Выберите персонажа в цель" or "Модель недоступна"
    end
    H.UpdatePreviewCaption(morph, scale, problem)
    return ok
end

-- Переключить источник (селект под превью или действие в блоке): читаемые
-- поля и выбранный слот при этом не меняются.
function F.SetPreviewSource(source)
    local normalized = H.NormalizePreviewSource(source)
    if not normalized then return false end
    state.previewSource = normalized
    F.RefreshPreview()
    return true
end

-- Dock-режим: слева прокрутка, справа закреплённая колонка с одним превью.
function F.SetDockedLayout()
    local frame = Ui.Frame
    if not frame then return end
    if Ui.PreviewMini and type(Ui.PreviewMini.Hide) == "function" then
        Ui.PreviewMini:Hide()
    end
    local scroll = Ui.Scroll
    if scroll then
        if scroll.ClearAllPoints then scroll:ClearAllPoints() end
        scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
        scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT",
            -(CFG.previewWidth + CFG.previewMargin + CFG.previewGap), CFG.footerHeight + 4)
    end
    local pane = Ui.PreviewPane
    if pane then
        if pane.SetParent then pane:SetParent(frame) end
        if pane.ClearAllPoints then pane:ClearAllPoints() end
        pane:SetPoint("TOPLEFT", frame, "TOPRIGHT",
            -(CFG.previewWidth + CFG.previewMargin), -CFG.previewTop)
        pane:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -CFG.previewMargin,
            CFG.footerHeight + 6)
        if pane.Show then pane:Show() end
    end
end

-- Popout: основное мини-окно содержит только прокрутку и нижний статус-бар;
-- единственный PlayerModel переезжает во второе мини-окно, привязанное справа.
function F.SetPopoutMode(isPopout, popoutWindow)
    if not Ui.Frame then return false end
    local wantPopout = isPopout == true
    state.popout = wantPopout

    if not wantPopout then
        F.SetDockedLayout()
        F.RefreshPreview()
        return true
    end

    local mini = H.EnsurePreviewMini()
    local pane = Ui.PreviewPane
    if not mini or not pane then
        -- Библиотека мини-окон недоступна: остаётся обычная правая колонка.
        F.SetDockedLayout()
        F.RefreshPreview()
        return false
    end

    local miniFrame = mini.frame
    local host = type(mini.GetContent) == "function" and mini:GetContent() or nil
    if pane.SetParent and host then pane:SetParent(host) end
    if pane.ClearAllPoints then pane:ClearAllPoints() end
    if host and pane.SetAllPoints then
        pane:SetAllPoints(host)
    elseif miniFrame then
        pane:SetPoint("TOPLEFT", miniFrame, "TOPLEFT", 5, -31)
        pane:SetPoint("BOTTOMRIGHT", miniFrame, "BOTTOMRIGHT", -5, 5)
    end
    if pane.Show then pane:Show() end

    -- В мини-окне прокрутка занимает всю ширину: превью живёт отдельно.
    local scroll = Ui.Scroll
    if scroll then
        if scroll.ClearAllPoints then scroll:ClearAllPoints() end
        scroll:SetPoint("TOPLEFT", Ui.Frame, "TOPLEFT", 0, 0)
        scroll:SetPoint("BOTTOMRIGHT", Ui.Frame, "BOTTOMRIGHT", -CFG.leftScrollInset,
            CFG.footerHeight + 4)
    end

    local ownerFrame = popoutWindow and (popoutWindow.frame or popoutWindow) or nil
    if miniFrame and ownerFrame then
        if miniFrame.ClearAllPoints then miniFrame:ClearAllPoints() end
        miniFrame:SetPoint("TOPLEFT", ownerFrame, "TOPRIGHT", 6, 0)
    end
    if type(mini.Show) == "function" then mini:Show() end
    F.RefreshPreview()
    return true
end

-- ---------------------------------------------------------------------------
-- Slot tabs / fields / effect list / secure spell binding
-- ---------------------------------------------------------------------------
function F.ApplyMode(mode)
    local selfMode = mode ~= CFG.modeTarget
    local limits = H.ScaleLimits(mode)
    H.SetButtonActive(Ui.SelfMode, selfMode)
    H.SetButtonActive(Ui.TargetMode, not selfMode)
    H.ShowSliderPair(Ui.ScaleSliders, mode)
    H.ShowSliderPair(Ui.SlotSizeSliders, mode)
    if Ui.NameBox then
        if selfMode then
            Ui.NameBox:Disable()
        else
            Ui.NameBox:Enable()
        end
    end
    if Ui.ModeHint and Ui.ModeHint.SetText then
        Ui.ModeHint:SetText(selfMode and "Режим: на себя" or "Режим: на цель или имя")
    end
    local current = H.NormalizeScale(H.ParseScaleText(Ui.ScaleBox and Ui.ScaleBox.GetText
        and Ui.ScaleBox:GetText()), limits, true) or limits.min
    if Ui.ScaleBox and Ui.ScaleBox.SetText then Ui.ScaleBox:SetText(H.FormatScale(current)) end
    H.SyncScaleSliders(Ui.ScaleSliders, current)
    if Ui.SlotSizeBox and type(Ui.SlotSizeBox.GetText) == "function" then
        local rawSize = H.ParseScaleText(Ui.SlotSizeBox:GetText())
        if rawSize and rawSize > 0 then
            local size = H.NormalizeScale(rawSize, H.SlotLimits(mode), true)
            if size then
                if Ui.SlotSizeBox.SetText then Ui.SlotSizeBox:SetText(H.FormatScale(size)) end
                H.SyncScaleSliders(Ui.SlotSizeSliders, size)
            end
        end
    end
    -- Границы режима меняются: подписи диапазона обновляются сразу.
    H.UpdateScaleRange()
    H.UpdateSlotRange()
    F.RefreshPreview()
    F.UpdateSlotTabs()
    F.UpdateSlotSpell()
end

-- Книга, панель и снятие ауры меняют тот же слот. Не перезаписываем поля
-- редактирования и не запрашиваем БД при каждом обновлении аур.
function H.RefreshActiveSlot()
    if not state.slotsSupported or not C_UnitAuras or type(C_UnitAuras.GetPlayerAuraBySpellID) ~= "function" then return end
    local active = 0
    for slot, spell in ipairs(CFG.slotSpells) do
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spell)
        if not ok or (issecretvalue and issecretvalue(aura)) then return end
        if aura then
            active = slot
            break
        end
    end
    if active ~= state.activeSlot then
        state.activeSlot = active
        F.UpdateSlotTabs()
    end
end

function F.UpdateSlotTabs()
    for slot = 1, CFG.slotCount do
        local button = Ui.SlotTabs and Ui.SlotTabs[slot]
        if button then
            local label = "Слот " .. slot
            if state.activeSlot == slot then label = label .. " (активен)" end
            if button.SetText then button:SetText(label) end
            H.SetButtonActive(button, state.selectedSlot == slot)
        end
    end
    if Ui.SlotHint and Ui.SlotHint.SetText then Ui.SlotHint:SetText(H.SlotHintText()) end
    if Ui.SlotSwitchLabel and Ui.SlotSwitchLabel.SetText then
        local action = state.activeSlot == state.selectedSlot and "Снять слот " or "Включить слот "
        if not Ui.SlotSwitch.nnSecure then action = "Где найти слот " end
        Ui.SlotSwitchLabel:SetText(action .. state.selectedSlot)
    end
end

function F.FillSlotFields()
    local slot = state.selectedSlot or 1
    local data = H.SavedSlot(slot) or {}
    local sizeValue = data.size or 0
    local sliderScale = sizeValue > 0 and sizeValue or H.ScaleBoxValue()
    Ui.syncing = true
    if Ui.SlotMorphBox and Ui.SlotMorphBox.SetText then
        Ui.SlotMorphBox:SetText(tostring(H.EditorMorph(slot)))
    end
    if Ui.EffectBox and Ui.EffectBox.SetText then
        Ui.EffectBox:SetText(tostring(data.effect or 0))
    end
    if Ui.SlotSizeBox and Ui.SlotSizeBox.SetText then
        Ui.SlotSizeBox:SetText(sizeValue > 0 and H.FormatScale(sizeValue) or "0")
    end
    Ui.syncing = false
    H.SyncScaleSliders(Ui.SlotSizeSliders, sliderScale)
    -- Единственное превью перерисовывается, если показывает этот слот.
    if H.NormalizePreviewSource(state.previewSource) == "slot" .. slot then
        F.RefreshPreview()
    end
    H.UpdateSlotRange()
    F.UpdateEffectDropdown()
end

function F.UpdateEffectDropdown()
    local dropdown = Ui.EffectDropdown
    if not dropdown then return end
    local id = 0
    if Ui.EffectBox and type(Ui.EffectBox.GetText) == "function" then
        id = H.ParseInteger(Ui.EffectBox:GetText()) or 0
    end
    local label = "0 - Без эффекта"
    for _, effect in ipairs(state.effects) do
        if effect.id == id then
            label = tostring(effect.id) .. " - " .. effect.name
            break
        end
    end
    if id > 0 and label == "0 - Без эффекта" then
        label = tostring(id) .. " - не в списке"
    end
    if dropdown.SetDefaultText then dropdown:SetDefaultText(label) end
    if dropdown.GenerateMenu then pcall(dropdown.GenerateMenu, dropdown) end
end

function F.UpdateSlotSpell()
    local button = Ui.SlotSwitch
    if not button or not button.nnSecure then return end
    if type(InCombatLockdown) == "function" and InCombatLockdown() then return end
    local spell = CFG.slotSpells[state.selectedSlot] or CFG.slotSpells[1]
    if button.SetAttribute then
        button:SetAttribute("type", "spell")
        button:SetAttribute("spell", tostring(spell))
    end
end

-- ---------------------------------------------------------------------------
-- Slash commands (/nnmorph, /nnappear)
-- ---------------------------------------------------------------------------
function F.OpenModule()
    if type(ns.ShowModule) ~= "function" then
        H.PrintError("Раздел «Облики» недоступен.")
        return false
    end
    local ok, result = pcall(ns.ShowModule, CFG.moduleId)
    if not ok or result == false then
        H.PrintError("Не удалось открыть раздел «Облики».")
        return false
    end
    return true
end

function F.RegisterSlash(key, handler, aliases)
    local libEvents = H.Lib().Events
    local runtimeEvents = ns and ns.Events
    if libEvents and type(libEvents.RegisterSlash) == "function" then
        local ok = pcall(libEvents.RegisterSlash, key, handler, aliases)
        if ok then return true end
    end
    if runtimeEvents and type(runtimeEvents.RegisterSlash) == "function" then
        local ok = pcall(runtimeEvents.RegisterSlash, key, handler, aliases)
        if ok then return true end
    end
    if type(ns.RegisterSlashCommand) == "function" then
        local ok, result = pcall(ns.RegisterSlashCommand, key, handler, aliases)
        if ok and result ~= false then return true end
    end
    if type(SlashCmdList) == "table" then
        _G["SLASH_" .. key .. "1"] = "/nnmorph"
        _G["SLASH_" .. key .. "2"] = "/nnappear"
        SlashCmdList[key] = handler
        return true
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Module registration and exports
-- ---------------------------------------------------------------------------
function F.InitModule(parent)
    if not Ui.Frame then
        F.BuildUi(parent)
    end
    if Ui.Frame then
        Ui.Frame:ClearAllPoints()
        Ui.Frame:SetAllPoints(parent)
    end
    F.SetDockedLayout()
    H.BindHandlers()
    F.ApplyState()
    F.UpdateSlotSpell()
    return Ui.Frame
end

ns.Appearance = {
    BuildCommand = F.BuildCommand,
    BuildScaleCommand = F.BuildScaleCommand,
    BuildMorphCommand = F.BuildMorphCommand,
    BuildSlotCommand = F.BuildSlotCommand,
    ScaleLimits = H.ScaleLimits,
    NormalizeScale = H.NormalizeScale,
    ClampScale = function(value, mode) return H.NormalizeScale(value, H.ScaleLimits(mode), true) end,
    FormatScale = H.FormatScale,
    ParseDisplayId = H.ParseDisplayId,
    ParseInteger = H.ParseInteger,
    SyncState = F.SyncState,
    GetState = function() return state end,
    GetUi = function() return Ui end,
    RequestState = H.RequestState,
    Refresh = F.Refresh,
    SendCommand = F.SendCommand,
    Submit = F.Submit,
    SetMode = F.SetMode,
    SelectSlot = F.SelectSlot,
    SetPreviewSource = F.SetPreviewSource,
    RefreshPreview = F.RefreshPreview,
    -- Вызывается оболочкой NobleNext при popout/dock/onClose мини-окна.
    SetPopoutMode = F.SetPopoutMode,
    Open = F.OpenModule,
    AIO_HANDLER = CFG.aioHandler,
}

ns.RegisterModule({
    id = CFG.moduleId,
    title = "Облики",
    tooltip = "Постоянный рост, основной морф и слотовые облики",
    -- Player-facing section: нет клиентского гейта, права проверяет сервер.
    order = 15,
    requiredLevel = 0,
    group = "player",
    groupOrder = 5,
    groupLabel = "Игрок",
    icon = "Interface\\Icons\\Spell_Nature_Polymorph",
    init = F.InitModule,
    -- Совместимый алиас: новые реестры могут звать построитель `create`.
    create = F.InitModule,
})

F.RegisterSlash("NNMORPH", function() F.OpenModule() end, { "nnmorph", "nnappear" })
