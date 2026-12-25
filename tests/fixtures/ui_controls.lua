local root, case = ...
local lib = {Theme = {}, Widgets = {}, Tabs = {}, StateView = {}, Runtime = {Util = {}}}
LibStub = function() return lib end
Enum = { ScriptBindingType = { Extrinsic = 1, Postcall = 2 } }
unpack = unpack or table.unpack
local methods = {}
local function frame()
    return setmetatable({enabled = true, scripts = {}, hooks = {}}, {__index = methods})
end
CreateFrame = frame
methods.CreateTexture = frame
methods.CreateFontString = frame
for _, name in ipairs({"SetSize", "SetHeight", "SetWidth", "SetBackdrop", "SetPoint", "SetWordWrap", "SetJustifyH", "SetJustifyV",
        "SetFontObject", "SetPushedTextOffset", "SetAutoFocus", "SetAltArrowKeyMode",
        "SetTextInsets", "SetTexture", "Show", "Hide"}) do
    methods[name] = function() end
end
function methods:SetFontString(label) self.fontString = label end
function methods:SetTextColor(...) self.color = {...} end
function methods:GetFontString() return self.fontString end
function methods:SetScript(event, fn)
    self.scripts[event] = fn
    local hooks = self.hooks[event] or {}
    for i = #hooks, 1, -1 do
        if hooks[i].binding == Enum.ScriptBindingType.Extrinsic then table.remove(hooks, i) end
    end
end
function methods:GetScript(event) return self.scripts[event] end
function methods:HookScript(event, fn, binding)
    self.hooks[event] = self.hooks[event] or {}
    table.insert(self.hooks[event], {callback = fn, binding = binding or Enum.ScriptBindingType.Extrinsic})
end
function methods:Fire(event, ...)
    if self.scripts[event] then self.scripts[event](self, ...) end
    for _, hook in ipairs(self.hooks[event] or {}) do hook.callback(self, ...) end
end
function methods:SetAlpha(value) self.alpha = value end
function methods:IsMouseMotionFocus() return self.hovered end
function methods:IsEnabled() return self.enabled end
function methods:SetEnabled(value)
    self.enabled = value
    self:Fire(value and "OnEnable" or "OnDisable")
end
function methods:Enable() self:SetEnabled(true) end
function methods:Disable() self:SetEnabled(false) end
function methods:SetText(value) self.text = value; self:Fire("OnTextChanged", false) end
function methods:GetText() return self.text end
function methods:SetBackdropColor(...) self.fill = {...} end
function methods:SetBackdropBorderColor(...) self.border = {...} end

for _, path in ipairs({"Core/Util", "Theme/Tokens", "Theme/Backdrop", "Widgets/Button",
                       "Widgets/EditBox", "Widgets/StateView", "Navigation/Tabs"}) do
    dofile(root .. "/NobleNextLib/" .. path .. ".lua")
end

if case == "buttons" then
    local expected = {["Удалить наряд"]="danger", ["УДАЛИТЬ"]="danger", ["покинуть"]="danger",
        ["Сохранить надетое"]="primary", ["Каталог MogIt"]="primary", ["Обновить"]="secondary"}
    for text, variant in pairs(expected) do
        local button = lib.Widgets.CreateButton(frame(), {text=text})
        assert(button.fill[1] == lib.Theme.BUTTON[variant].fill[1], text)
    end
    local clicks = 0
    local button = lib.Widgets.CreateButton(frame(), {text="Удалить", variant="subtle",
        onClick=function() clicks = clicks + 1 end})
    button:SetActiveState(true)
    assert(button.fill[1] == lib.Theme.BUTTON.primary.fill[1])
    assert(button:GetFontString().color[2] == lib.Theme.Palette.textGold[2])
    button:SetActiveState(false)
    assert(button.fill[1] == lib.Theme.BUTTON.subtle.fill[1])
    assert(button:GetFontString().color[2] == lib.Theme.Palette.textPrimary[2])
    button:Fire("OnClick")
    assert(clicks == 1)
    local tab = frame()
    tab:SetFontString(frame())
    lib.Tabs.SetSelected(tab, true)
    assert(tab.fill[1] == lib.Theme.Palette.rowSelectedBg[1])
    assert(tab:GetFontString().color[2] == lib.Theme.Palette.textPrimary[2])
    lib.Tabs.SetSelected(tab, false)
    assert(tab.fill[1] == lib.Theme.Palette.panelBg[1])
    assert(tab:GetFontString().color[2] == lib.Theme.Palette.textSecondary[2])
elseif case == "hover" then
    local tooltip = {}
    GameTooltip = {
        SetText = function(_, text) tooltip[#tooltip+1] = text end,
        SetOwner=function() end, Show=function() end, Hide=function() end,
        AddLine=function(_, text) table.insert(tooltip, text) end,
    }
    local button = lib.Widgets.CreateButton(frame(), {text="Обновить", tooltip="Подсказка"})
    button.hovered = true
    button:Fire("OnEnter")
    assert(tooltip[1] == "Подсказка" and button.fill[1] == lib.Theme.BUTTON.secondary.hover[1] and button.fill[2] == lib.Theme.BUTTON.secondary.hover[2] and button.fill[3] == lib.Theme.BUTTON.secondary.hover[3])
    button:SetEnabledEx(false, "Нет доступа")
    button:Fire("OnEnter")
    assert(tooltip[2] == "Нет доступа" and button.alpha < 1 and button.alpha > 0.6)
    local inactiveFill, inactiveText = button.fill, button:GetFontString().color
    assert(inactiveText[1] < lib.Theme.Palette.textPrimary[1])
    button:SetEnabledEx(true)
    assert(button.fill[1] == lib.Theme.BUTTON.secondary.hover[1] and button.alpha == 1)
    button.hovered = false
    button:Fire("OnLeave")
    assert(button.fill[1] == lib.Theme.BUTTON.secondary.fill[1])
    local custom = function() table.insert(tooltip, "Свой текст") end
    button:SetScript("OnEnter", custom)
    button:SetEnabledEx(false, "Повторите позже")
    button:SetEnabledEx(true)
    assert(button:GetScript("OnEnter") == custom and button.fill[1] == lib.Theme.BUTTON.secondary.fill[1])
    button.hovered = true
    button:Fire("OnEnter")
    assert(tooltip[3] == "Свой текст" and button.fill[1] == lib.Theme.BUTTON.secondary.hover[1])
    local danger = lib.Widgets.CreateButton(frame(), {text="Удалить"})
    danger:SetActiveState(true)
    assert(danger.fill[1] == lib.Theme.BUTTON.danger.fill[1])
    danger:Disable()
    danger:Fire("OnEnter")
    for channel = 1, 3 do
        assert(danger.fill[channel] == inactiveFill[channel])
        assert(danger:GetFontString().color[channel] == inactiveText[channel])
    end
    danger:Enable()
    danger:Fire("OnEnter")
    assert(danger.fill[1] == lib.Theme.BUTTON.danger.hover[1] and danger.fill[2] == lib.Theme.BUTTON.danger.hover[2] and danger.fill[3] == lib.Theme.BUTTON.danger.hover[3])
elseif case == "steps" then
    local changes, steps = 0, {}
    local box = lib.Widgets.CreateEditBox(frame(), {text="-1", numericStep=1, min=-2, max=0, clearable=true,
        onStep=function(field, value)
            assert(field:GetText() == tostring(value))
            table.insert(steps, value)
        end})
    box:SetScript("OnTextChanged", function() changes = changes + 1 end)
    box.DecrementButton:Fire("OnClick")
    box.DecrementButton:Fire("OnClick")
    assert(box:GetText() == "-2" and changes == 1 and #steps == 1)
    box:SetEnabled(false)
    assert(not box.IncrementButton:IsEnabled() and not box.DecrementButton:IsEnabled())
    box.IncrementButton:Fire("OnClick")
    assert(changes == 1 and #steps == 1)
    box:SetEnabled(true)
    for _ = 1, 3 do box.IncrementButton:Fire("OnClick") end
    assert(box:GetText() == "0" and changes == 3 and table.concat(steps, ",") == "-2,-1,0")
    box.ClearButton:Fire("OnClick")
    assert(box:GetText() == "" and changes == 4 and #steps == 3)
elseif case == "state" then
    local state = lib.StateView.Create(frame(), {title="Наряды", text="Нет комплектов"})
    assert(state.Icon and state.Title.text == "Наряды" and state.Text.text == "Нет комплектов")
    state:SetState("error", "Попробуйте ещё раз", "Ошибка")
    assert(state.Title.text == "Ошибка" and state.Text.text == "Попробуйте ещё раз")
    local compact = lib.StateView.Create(frame(), {text="Загрузка"})
    assert(not compact.Icon and not compact.Title and compact.Text.text == "Загрузка")
else
    error(case)
end
