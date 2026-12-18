"""Appearance window: command builders, server ranges, sync payload, one shared
3D preview with a source select, clean slider captions and the popout mini pair.

The Lua harness is intentionally Warcraft-free: every client API the module can
touch is a small deterministic stub so the exact chat commands, the state
hydration, the single PlayerModel and the popout re-parenting can be asserted
without the game client.

The static guard at the bottom exists because WoW 12.1.5 runs Lua 5.1, whose
compiler refuses a function with more than 60 upvalues: a file with a hundred
top-level `local`s silently failed to compile and `ns.RegisterModule` never ran.
"""
import re
import unittest

import lua_runtime as runtime


# Lua 5.1: the compiler caps a function at 60 upvalues. Keep a wide margin so a
# future edit fails in review instead of vanishing from the game client.
LUA51_UPVALUE_LIMIT = 60
LUA51_UPVALUE_BUDGET = 50
TOP_LEVEL_LOCAL_BUDGET = 25


def lua_top_level_locals(source):
    """Names declared by `local ...` at column zero (the chunk's own locals)."""
    names = []
    for line in source.splitlines():
        if not line.startswith("local "):
            continue
        head = line[len("local "):].split("=", 1)[0]
        for part in head.split(","):
            part = part.strip()
            if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", part):
                names.append(part)
            elif part.startswith("function "):
                names.append(part.split()[1])
    return names


def _lua_code_only(line):
    """Drop comments and string literals so keywords are counted as code."""
    line = re.sub(r"--.*$", "", line)
    line = re.sub(r'"(\\.|[^"\\])*"', '""', line)
    return re.sub(r"'(\\.|[^'\\])*'", "''", line)


def lua_function_blocks(source):
    """Bodies of top-level `name = function(...)` / `function name(...)` blocks.

    Balance is tracked over `function`/`if`/`for`/`while` starts and `end`
    ends; the module never uses repeat/do blocks, so a block closes at zero.
    """
    lines = [_lua_code_only(line) for line in source.splitlines()]
    starts = [index for index, line in enumerate(lines)
              if re.match(r"^[A-Za-z_][\w.]*\s*=\s*function\b", line)
              or re.match(r"^function\s+[A-Za-z_][\w.:]*\s*\(", line)]
    blocks = []
    for start in starts:
        body, balance, index = [], 0, start
        while index < len(lines):
            body.append(lines[index])
            balance += len(re.findall(r"\bfunction\b", lines[index]))
            balance += len(re.findall(r"\bif\b", lines[index]))
            balance += len(re.findall(r"\bfor\b", lines[index]))
            balance += len(re.findall(r"\bwhile\b", lines[index]))
            balance -= len(re.findall(r"\bend\b", lines[index]))
            if balance <= 0:
                break
            index += 1
        blocks.append((lines[start].strip(), "\n".join(body)))
    return blocks


PRELUDE = r'''
ROOT = "__ROOT__"

local frames = {}
local miniWindows = {}
local writes, printed, errors = {}, {}, {}
local shown, registered, slash = nil, nil, nil
local combat, noSecure, aioReturn = false, false, true
local aioSends, aioHandlers = {}, {}
local secret = {}

-- Minimal frame API. Unknown methods stay nil on purpose so the module can
-- detect a real secure template (SetAttribute) instead of a plain button.
local methods = {}
for _, name in ipairs({
    "SetSize", "SetWidth", "SetHeight", "SetTextColor", "SetJustifyH", "SetJustifyV",
    "SetWordWrap", "SetTextInsets",
    "SetBackdrop", "SetBackdropColor", "SetBackdropBorderColor", "SetHighlightTexture",
    "SetNormalTexture", "SetPushedTexture", "SetAlpha", "SetFrameLevel", "SetFrameStrata",
    "SetClampedToScreen", "SetClampRectInsets", "RegisterForDrag", "SetDragImage",
    "SetMovable", "SetResizable", "SetMinResize", "SetMaxResize", "StartMoving",
    "StopMovingOrSizing", "SetScrollChild", "UpdateScrollChildRect", "SetVerticalScroll",
    "GetVerticalScroll", "GetVerticalScrollRange", "SetObeyStepOnDrag", "SetClipsChildren",
    "EnableMouse", "EnableMouseWheel", "SetMaxLetters", "SetAutoFocus", "SetNumeric",
    "SetMaxBytes", "ClearFocus", "RegisterForClicks", "RegisterEvent",
}) do
    methods[name] = function() end
end

local function newFrame(kind, template, parent)
    local f = {kind = kind, template = template, parent = parent, scripts = {}, hooks = {},
        shown = true, enabled = true, text = "", active = false, points = {}}
    function f:SetSize(width, height) self.width, self.height = width, height end
    function f:SetWidth(width) self.width = width end
    function f:SetHeight(height) self.height = height end
    function f:GetWidth() return self.width or 100 end
    function f:GetHeight() return self.height or 20 end
    function f:SetPoint(point, relativeTo, relativePoint, x, y)
        self.points[#self.points + 1] = {point = point, relativeTo = relativeTo,
            relativePoint = relativePoint, x = x, y = y}
    end
    function f:ClearAllPoints() self.points = {}; self.allPointsTo = nil end
    function f:SetAllPoints(relativeTo) self.allPointsTo = relativeTo end
    function f:SetParent(parentFrame) self.parent = parentFrame end
    function f:GetParent() return self.parent end
    function f:SetScript(event, callback) self.scripts[event] = callback end
    function f:GetScript(event) return self.scripts[event] end
    function f:HookScript(event, callback)
        self.hooks[event] = self.hooks[event] or {}
        self.hooks[event][#self.hooks[event] + 1] = callback
    end
    function f:Fire(event, ...)
        if self.scripts[event] then self.scripts[event](self, ...) end
        for _, callback in ipairs(self.hooks[event] or {}) do callback(self, ...) end
    end
    function f:Show()
        self.shown = true
        if self.scripts.OnShow then self.scripts.OnShow(self) end
    end
    function f:Hide() self.shown = false end
    function f:SetShown(value) if value then self:Show() else self:Hide() end end
    function f:IsShown() return self.shown end
    function f:SetText(value) self.text = value end
    function f:GetText() return self.text end
    function f:SetEnabled(value) self.enabled = value end
    function f:Enable() self.enabled = true end
    function f:Disable() self.enabled = false end
    function f:IsEnabled() return self.enabled end
    function f:SetActiveState(value) self.active = value == true end
    function f:CreateFontString() return newFrame("FontString", nil, self) end
    function f:CreateTexture() return newFrame("Texture", nil, self) end
    frames[#frames + 1] = f
    return setmetatable(f, {__index = methods})
end

local function sliderFrame(parent)
    local f = newFrame("Slider", nil, parent)
    function f:Init(value, minimum, maximum, steps, formatters)
        self.value, self.min, self.max, self.steps, self.formatters = value, minimum, maximum, steps, formatters
        self.initCount = (self.initCount or 0) + 1
    end
    function f:RegisterCallback(event, callback)
        self.callback, self.callbackEvent = callback, event
    end
    function f:SetMinMaxValues(minimum, maximum) self.min, self.max = minimum, maximum end
    function f:SetValueStep(step) self.step = step end
    function f:SetValue(value) self.value = value end
    function f:GetValue() return self.value end
    function f:FireValue(value)
        self.value = value
        if self.callback then self.callback(self, value) end
        if self.scripts.OnValueChanged then self.scripts.OnValueChanged(self, value) end
    end
    return f
end

local function modelFrame(parent)
    local f = newFrame("PlayerModel", nil, parent)
    function f:ClearModel() self.unit, self.displayId, self.native = nil, nil, nil end
    function f:SetUnit(unit, blend, native)
        if self.rejectUnit then return false end
        self.unit, self.blend, self.native = unit, blend, native
        self.displayId = nil
        return true
    end
    function f:SetDisplayInfo(displayInfo)
        if self.rejectDisplay then error("model unavailable") end
        self.unit, self.displayId = nil, displayInfo
    end
    function f:SetRotation(rotation) self.rotation = rotation end
    function f:GetEffectiveScale() return 1 end
    return f
end

-- Second mini-window family used by the appearance preview in popout mode.
local function miniWindow(options)
    local mini = {options = options, shown = false}
    mini.frame = newFrame("MiniFrame", nil, nil)
    mini.frame.name = options.name
    mini.content = newFrame("MiniBody", nil, mini.frame)
    function mini:GetContent() return self.content end
    function mini:Show() self.shown = true; self.frame.shown = true end
    function mini:Hide() self.shown = false; self.frame.shown = false end
    function mini:IsShown() return self.shown end
    miniWindows[#miniWindows + 1] = mini
    return mini
end

CreateFrame = function(kind, name, parent, template)
    template = tostring(template or "")
    if kind == "PlayerModel" then return modelFrame(parent) end
    if kind == "Slider" then return sliderFrame(parent) end
    if template:find("MinimalSliderWithSteppersTemplate", 1, true) then return sliderFrame(parent) end
    if kind == "DropdownButton" then
        local dropdown = newFrame("Dropdown", nil, parent)
        function dropdown:SetDefaultText(text) self.defaultText = text end
        function dropdown:GenerateMenu() self.menuGenerated = (self.menuGenerated or 0) + 1 end
        return dropdown
    end
    if template:find("SecureActionButtonTemplate", 1, true) and not combat and not noSecure then
        local button = newFrame("Button", template, parent)
        function button:SetAttribute(key, value)
            self.attributes = self.attributes or {}
            self.attributes[key] = value
        end
        function button:GetAttribute(key)
            return self.attributes and self.attributes[key]
        end
        return button
    end
    return newFrame(kind, template, parent)
end

UIParent = newFrame("UIParent")
SlashCmdList = {}
UnitName = function(unit) assert(unit == "player"); return "Тестер" end
SendChatMessage = function(text, channel, language, target)
    writes[#writes + 1] = {text = text, channel = channel, target = target}
end
InCombatLockdown = function() return combat end
issecretvalue = function(value) return value == secret end
MinimalSliderWithSteppersMixin = {
    Label = {Left = 1, Right = 2, Min = 3, Max = 4},
    Event = {OnValueChanged = "OnValueChanged"},
}
AIO = {
    Handle = function() return true end,
    AddHandlers = function(name, handlers)
        aioHandlers[name] = handlers
        return handlers
    end,
}

local widgets = {}
function widgets.CreateButton(_, options)
    local button = newFrame("Button")
    button.text = options.text
    button.options = options
    if options.onClick then button.scripts.OnClick = options.onClick end
    return button
end
function widgets.CreateLabel(parent, options)
    local label = newFrame("FontString", nil, parent)
    label:SetText(options.text or "")
    return label
end
function widgets.CreateEditBox(parent, options)
    local box = newFrame("EditBox", nil, parent)
    box.text = options.text or ""
    return box
end
function widgets.CreateSection(parent, options)
    local section = newFrame("Section", nil, parent)
    section.title, section.height = options.title, options.height
    return section
end
function widgets.CreateDropdown(parent, options)
    local dropdown = newFrame("Dropdown", nil, parent)
    dropdown.options = options
    function dropdown:SetDefaultText(text) self.defaultText = text end
    function dropdown:GenerateMenu() self.menuGenerated = (self.menuGenerated or 0) + 1 end
    return dropdown
end
function widgets.SetTooltip() end

local ns = {
    modules = {},
    NNL = {
        Widgets = widgets,
        Window = {CreateMini = miniWindow},
        Scroll = {CreateFrame = function() return newFrame("ScrollFrame") end},
        Events = {RegisterSlash = function(key, handler, aliases)
            slash = {key = key, handler = handler, aliases = aliases}
            return true
        end},
    },
    Print = function(text) printed[#printed + 1] = text end,
    PrintError = function(text) errors[#errors + 1] = text end,
    RegisterModule = function(spec) registered = spec; return spec end,
    RegisterSlashCommand = function() error("the events registrar must win over the runtime alias") end,
    ShowModule = function(id) shown = id; return true end,
    AIOHandle = function(handler, method, ...)
        aioSends[#aioSends + 1] = {handler = handler, method = method}
        return aioReturn
    end,
}

assert(loadfile("__MODULE__"))("NobleNext", ns)
local A = assert(ns.Appearance, "Appearance must be exported for tests")
local state = A.GetState()

-- Registration contract (all scenarios).
assert(registered and registered.id == "appearance")
assert(registered.title == "Облики")
assert(registered.icon == "Interface\\Icons\\Spell_Nature_Polymorph")
assert(registered.order == 15 and (registered.requiredLevel or 0) == 0)
assert(registered.group == "player" and registered.groupOrder == 5 and registered.groupLabel == "Игрок")
assert(type(registered.init) == "function" and registered.create == registered.init)
assert(slash and slash.key == "NNMORPH" and type(slash.handler) == "function")
local aliases = {}
for _, alias in ipairs(slash.aliases or {}) do aliases[alias] = true end
assert(aliases.nnmorph and aliases.nnappear, "both slash aliases must be registered")
'''

SCENARIOS = {
    "commands": r'''
-- Every server command shape, including the staff variants with a name.
local cases = {
    {{kind = "scale", mode = "self", value = 0.85}, ".rps pperm scale 0.85"},
    {{kind = "scale", mode = "self", value = 1}, ".rps pperm scale 1"},
    {{kind = "scale", mode = "self", value = 1.05}, ".rps pperm scale 1.05"},
    {{kind = "scale", mode = "self", value = 0.87}, ".rps pperm scale 0.85"},
    {{kind = "scale", mode = "target", value = 2.5, name = "Аллен"}, ".rps sscale 2.5 Аллен"},
    {{kind = "scale", mode = "target", value = 10, name = ""}, ".rps sscale 10"},
    {{kind = "morph", mode = "self", value = 123}, ".rps pperm morph 123"},
    {{kind = "morph", mode = "target", value = 0, name = "Аллен"}, ".rps smorph 0 Аллен"},
    {{kind = "slot", mode = "self", slot = 1, property = "morph", value = 777},
        ".rps pperm slot 1 morph 777"},
    {{kind = "slot", mode = "self", slot = 2, property = "size", value = 0.9},
        ".rps pperm slot 2 size 0.9"},
    {{kind = "slot", mode = "self", slot = 3, property = "effect", value = 0},
        ".rps pperm slot 3 effect 0"},
    {{kind = "slot", mode = "self", slot = 1, property = "size", value = 0},
        ".rps pperm slot 1 size 0"},
    {{kind = "slot", mode = "target", slot = 1, property = "morph", value = 42, name = "Аллен"},
        ".rps sslot 1 morph 42 Аллен"},
    {{kind = "slot", mode = "target", slot = 2, property = "size", value = 3.5, name = "Аллен"},
        ".rps sslot 2 size 3.5 Аллен"},
    {{kind = "slot", mode = "target", slot = 3, property = "effect", value = 2, name = "Аллен"},
        ".rps sslot 3 effect 2 Аллен"},
    {{kind = "slots"}, ".rps pperm slots"},
    {{kind = "effects"}, ".rps pperm effects"},
}
for index, case in ipairs(cases) do
    local got = A.BuildCommand(case[1])
    assert(got == case[2], "case " .. index .. ": want " .. case[2] .. ", got " .. tostring(got))
end
assert(A.BuildScaleCommand("self", 0.8) == ".rps pperm scale 0.8")
assert(A.BuildMorphCommand("target", 9, "Аллен") == ".rps smorph 9 Аллен")
assert(A.BuildSlotCommand("self", 1, "effect", 1) == ".rps pperm slot 1 effect 1")

-- Strict ranges: out-of-range input is refused, not silently clamped.
for _, spec in ipairs({
    {kind = "scale", mode = "self", value = 0.4},
    {kind = "scale", mode = "self", value = 0},
    {kind = "scale", mode = "self", value = 1.31},
    {kind = "scale", mode = "self", value = "abc"},
    {kind = "scale", mode = "target", value = 0.09},
    {kind = "scale", mode = "target", value = 10.01},
    {kind = "morph", mode = "self", value = -1},
    {kind = "morph", mode = "self", value = 4294967296},
    {kind = "morph", mode = "self", value = "12.5"},
    {kind = "slot", mode = "self", slot = 0, property = "morph", value = 1},
    {kind = "slot", mode = "self", slot = 4, property = "morph", value = 1},
    {kind = "slot", mode = "self", slot = 1, property = "bad", value = 1},
    {kind = "slot", mode = "target", slot = 1, property = "morph", value = 1, name = "Аллен Ли"},
    {kind = "slots", mode = "target"},
}) do
    assert(A.BuildCommand(spec) == nil, "invalid spec must not build a command")
end

-- Server ranges exposed for the sliders (player and staff).
local player = A.ScaleLimits("self")
assert(player.min == 0.8 and player.max == 1.05 and player.step == 0.05)
local staff = A.ScaleLimits("target")
assert(staff.min == 0.1 and staff.max == 10 and staff.step == 0.05)
assert(A.FormatScale(1) == "1" and A.FormatScale(0.5) == "0.5" and A.FormatScale(0.85) == "0.85")
assert(math.abs(A.ClampScale(99, "self") - 1.05) < 1e-9)
assert(math.abs(A.ClampScale(0, "target") - 0.1) < 1e-9)
''',

    "target": r'''
-- Optional character name: trimmed, single word, ignored in self mode.
assert(A.BuildCommand({kind = "scale", mode = "target", value = 1, name = "  Аллен  "})
    == ".rps sscale 1 Аллен")
assert(A.BuildCommand({kind = "scale", mode = "target", value = 1, name = "Аллен Ли"}) == nil)
assert(A.BuildCommand({kind = "morph", mode = "target", value = 5, name = "Аллен Ли"}) == nil)
assert(A.BuildCommand({kind = "scale", mode = "self", value = 1, name = "любое имя"})
    == ".rps pperm scale 1")
assert(A.BuildCommand({kind = "morph", mode = "self", value = 5, name = "любое имя"})
    == ".rps pperm morph 5")
-- Payload without isStaff still hydrates; names never appear in self commands.
assert(A.SyncState({enabled = true, slotsSupported = true, isStaff = true}))
assert(state.isStaff == true)
assert(A.BuildCommand({kind = "scale", mode = "self", value = 1}) == ".rps pperm scale 1")
''',

    "sync": r'''
-- Invalid payloads are ignored and never mark the window as synced.
assert(A.SyncState(nil) == false)
assert(A.SyncState("bad") == false)
assert(state.synced == false)

local ok = A.SyncState({
    enabled = true,
    slotsSupported = true,
    permScale = 0.85,
    permMorph = 123,
    activeSlot = 2,
    slots = {
        [1] = {morph = 11, size = 0.9, effect = 1},
        [2] = {morph = 0, size = 0, effect = 0},
        [3] = {morph = 33, size = 2.5, effect = 5},
    },
    effects = {
        {id = 2, name = "Дым"},
        {id = 1, name = "Вспышка"},
        {id = "bad", name = "Мусор"},
        {id = 3, name = ""},
    },
    isStaff = true,
})
assert(ok == true and state.synced == true)
assert(state.enabled == true and state.slotsSupported == true and state.isStaff == true)
assert(math.abs(state.permScale - 0.85) < 1e-9 and state.permMorph == 123 and state.activeSlot == 2)
assert(state.slots[1].morph == 11 and math.abs(state.slots[1].size - 0.9) < 1e-9
    and state.slots[1].effect == 1)
assert(state.slots[2].morph == 0 and state.slots[2].size == 0 and state.slots[2].effect == 0)
assert(math.abs(state.slots[3].size - 2.5) < 1e-9 and state.slots[3].effect == 5)
assert(#state.effects == 2 and state.effects[1].id == 1 and state.effects[1].name == "Вспышка"
    and state.effects[2].id == 2 and state.effects[2].name == "Дым")

-- Sparse payload falls back to defaults instead of keeping stale values.
assert(A.SyncState({enabled = false}))
assert(state.enabled == false and state.slotsSupported == false and state.isStaff == false)
assert(state.permScale == 1 and state.permMorph == 0 and state.activeSlot == 0)
assert(state.slots[1].morph == 0 and state.slots[1].size == 0 and state.slots[1].effect == 0)
assert(#state.effects == 0)

-- Wide server values are clamped to the widest (staff) range; 0 means unset.
assert(A.SyncState({permScale = 99, permMorph = 4294967295, activeSlot = 4}))
assert(math.abs(state.permScale - 10) < 1e-9 and state.permMorph == 4294967295)
assert(state.activeSlot == 0)
assert(A.SyncState({permScale = 0}))
assert(state.permScale == 1)
assert(A.SyncState({activeSlot = 3, slots = {[3] = {size = -2, effect = -1}}}))
assert(state.activeSlot == 3 and state.slots[3].size == 0 and state.slots[3].effect == 0)
''',

    "secret": r'''
-- Secret player names and secret fields must never reach a whisper.
UnitName = function() return secret end
assert(A.SendCommand(".rps pperm scale 1") == false and #writes == 0)
assert(A.Submit({kind = "scale", mode = "self", value = 1}) == false and #writes == 0)
assert(A.BuildCommand({kind = "scale", mode = "self", value = secret}) == nil)
assert(A.BuildCommand({kind = "morph", mode = "self", value = secret}) == nil)
assert(A.BuildCommand({kind = "slot", mode = "self", slot = 1, property = "effect", value = secret}) == nil)

local parent = newFrame("Parent")
registered.init(parent)
local ui = A.GetUi()
A.SetMode("target")
ui.NameBox.GetText = function() return secret end
local before = #writes
ui.ScaleApply.scripts.OnClick(ui.ScaleApply)
assert(#writes == before and errors[#errors] == "Имя персонажа скрыто клиентом.",
    "a secret name field must refuse the command")

-- Ordinary names still work after the secret field is gone.
ui.NameBox.GetText = function() return "Тестер" end
UnitName = function(unit) assert(unit == "player"); return "Тестер" end
ui.ScaleBox:SetText("1.2")
ui.ScaleApply.scripts.OnClick(ui.ScaleApply)
assert(#writes == before + 1 and writes[#writes].text == ".rps sscale 1.2 Тестер")
assert(writes[#writes].channel == "WHISPER" and writes[#writes].target == "Тестер")
''',

    "ui": r'''
local parent = newFrame("Parent")
local frame = registered.init(parent)
assert(frame and frame == A.GetUi().Frame, "module init must return the built frame")
local ui = A.GetUi()
ui.Frame:Show()

-- Requirement 1: exactly one PlayerModel for the whole window.
local models = {}
for _, created in ipairs(frames) do
    if created.kind == "PlayerModel" then models[#models + 1] = created end
end
assert(#models == 1, "the window must render exactly one 3D model")
assert(models[1] == ui.Model)
assert(ui.SlotModel == nil and ui.SlotPreview == nil and ui.Preview == nil,
    "the second slot preview model must be gone")
assert(type(ui.PreviewPane) == "table")
assert(ui.Model.parent == ui.PreviewPane,
    "the single model lives inside the shared right preview pane")
assert(ui.PreviewPane.width == 236, "the preview pane is 236px wide like the Transmog window")
assert(type(ui.PreviewSourceSelect) == "table" and type(ui.PreviewSourceLabel) == "table")
assert(ui.PreviewSourceLabel.text == "Показать в превью:")
assert(ui.PreviewCaption.text == "Превью: Основа")
assert(state.previewSource == "main")

-- Requirement 2: the shared status bar is a thin 24px footer at the very
-- bottom (Wardrobe.lua style) and owns the status label.
assert(type(ui.Footer) == "table" and ui.Footer.height == 24,
    "the status bar is a 24px footer")
assert(ui.Status.parent == ui.Footer, "the status label lives in the footer")
assert(ui.Status.text:find("Состояние не получено", 1, true))

-- Two sliders per row: player and staff ranges, only the active mode visible.
local selfSlider, targetSlider = ui.ScaleSliders.self, ui.ScaleSliders.target
assert(selfSlider and targetSlider)
assert(selfSlider.nnKind == "steppers" and selfSlider.initCount == 1)
assert(math.abs(selfSlider.min - 0.8) < 1e-9 and math.abs(selfSlider.max - 1.05) < 1e-9
    and selfSlider.steps == 5, "player slider must cover 0.8..1.05 in 0.05 steps")
assert(math.abs(targetSlider.min - 0.1) < 1e-9 and math.abs(targetSlider.max - 10) < 1e-9
    and targetSlider.steps == 198, "staff slider must cover 0.1..10 in 0.05 steps")
assert(selfSlider.shown and not targetSlider.shown)
assert(ui.SlotSizeSliders.self and ui.SlotSizeSliders.target)
assert(ui.SlotSizeSliders.self.shown and not ui.SlotSizeSliders.target.shown)
assert(ui.SlotSizeSliders.self.steps == 16 and ui.SlotSizeSliders.target.steps == 198)
assert(state.mode == "self" and ui.SelfMode.active == true and ui.TargetMode.active == false)

-- Requirement 3: Blizzard label formatters are off; our own captions replace them.
assert(type(selfSlider.formatters) == "table" and next(selfSlider.formatters) == nil,
    "Right/Min/Max label formatters must not be passed to slider:Init")
assert(type(targetSlider.formatters) == "table" and next(targetSlider.formatters) == nil)
assert(selfSlider.formatters[MinimalSliderWithSteppersMixin.Label.Right] == nil
    and selfSlider.formatters[MinimalSliderWithSteppersMixin.Label.Min] == nil
    and selfSlider.formatters[MinimalSliderWithSteppersMixin.Label.Max] == nil,
    "the template must not draw Right/Min/Max numbers over the '>' steppers")
assert(ui.SlotSizeSliders.self.formatters[MinimalSliderWithSteppersMixin.Label.Right] == nil
    and ui.SlotSizeSliders.self.formatters[MinimalSliderWithSteppersMixin.Label.Min] == nil
    and ui.SlotSizeSliders.self.formatters[MinimalSliderWithSteppersMixin.Label.Max] == nil)
assert(ui.ScaleRangeLabel.text:find("мин 0.8", 1, true),
    "the range caption shows the player minimum")
assert(ui.ScaleRangeLabel.text:find("макс 1.05", 1, true),
    "the range caption shows the player maximum")
assert(ui.ScaleRangeLabel.text:find("Текущее: 1.00", 1, true))
assert(ui.SlotRangeLabel.text:find("мин 0.5", 1, true)
    and ui.SlotRangeLabel.text:find("макс 1.3", 1, true))

-- The caption follows a live slider drag and the single model rescales.
selfSlider:FireValue(0.8)
assert(ui.ScaleRangeLabel.text:find("Текущее: 0.80", 1, true))
assert(ui.ScaleBox.text == "0.8" and ui.PreviewCaption.text == "Превью: Основа")
assert(ui.PreviewDetail.text:find("рост 0.8", 1, true))
ui.ScaleBox:SetText("1")

-- Two sliders per row: player and staff ranges, only the active mode visible.
local selfSlider, targetSlider = ui.ScaleSliders.self, ui.ScaleSliders.target
assert(selfSlider and targetSlider)
assert(selfSlider.nnKind == "steppers" and selfSlider.initCount == 1)
assert(math.abs(selfSlider.min - 0.8) < 1e-9 and math.abs(selfSlider.max - 1.05) < 1e-9
    and selfSlider.steps == 5, "player slider must cover 0.8..1.05 in 0.05 steps")
assert(math.abs(targetSlider.min - 0.1) < 1e-9 and math.abs(targetSlider.max - 10) < 1e-9
    and targetSlider.steps == 198, "staff slider must cover 0.1..10 in 0.05 steps")
assert(selfSlider.shown and not targetSlider.shown)
assert(ui.SlotSizeSliders.self and ui.SlotSizeSliders.target)
assert(ui.SlotSizeSliders.self.shown and not ui.SlotSizeSliders.target.shown)
assert(ui.SlotSizeSliders.self.steps == 16 and ui.SlotSizeSliders.target.steps == 198)
assert(state.mode == "self" and ui.SelfMode.active == true and ui.TargetMode.active == false)

-- Mode switch moves visibility, enables the name field and keeps range.
A.SetMode("target")
assert(state.mode == "target")
assert(targetSlider.shown and not selfSlider.shown)
assert(ui.TargetMode.active == true and ui.SelfMode.active == false)
assert(ui.NameBox.enabled ~= false, "the offline name field is editable in staff mode")
-- Requirement 3: the GM range caption follows the mode switch.
assert(ui.ScaleRangeLabel.text:find("мин 0.1", 1, true),
    "the range caption shows the staff minimum")
assert(ui.ScaleRangeLabel.text:find("макс 10", 1, true),
    "the range caption shows the staff maximum")
assert(ui.SlotRangeLabel.text:find("мин 0.1", 1, true)
    and ui.SlotRangeLabel.text:find("макс 10", 1, true))
A.SetMode("self")
assert(selfSlider.shown and not targetSlider.shown)
assert(ui.NameBox.enabled == false, "the name field is disabled in self mode")

-- Scale: edit box and apply/reset buttons.
ui.ScaleBox:SetText("0.90")
ui.ScaleApply.scripts.OnClick(ui.ScaleApply)
assert(#writes == 1 and writes[1].text == ".rps pperm scale 0.9")
assert(writes[1].channel == "WHISPER" and writes[1].target == "Тестер")
assert(ui.ScaleBox.text == "0.9", "the field shows the quantized value")
ui.ScaleReset.scripts.OnClick(ui.ScaleReset)
assert(#writes == 2 and writes[2].text == ".rps pperm scale 1")

-- Out-of-range edit input is clamped by the UI before the command is built.
ui.ScaleBox:SetText("5")
ui.ScaleApply.scripts.OnClick(ui.ScaleApply)
assert(#writes == 3 and writes[3].text == ".rps pperm scale 1.05")

-- Morph field, preview and clear: editing the main block drives the shared model.
ui.MorphBox:SetText("123")
ui.MorphApply.scripts.OnClick(ui.MorphApply)
assert(#writes == 4 and writes[4].text == ".rps pperm morph 123")
assert(ui.Model.displayId == 123 and ui.PreviewDisplayId == 123)
assert(state.previewSource == "main", "saving the main morph selects the main source")
assert(ui.PreviewCaption.text == "Превью: Основа")
assert(ui.PreviewDetail.text:find("DisplayID 123", 1, true))
ui.MorphPreview.scripts.OnClick(ui.MorphPreview)
assert(#writes == 4)
ui.MorphBox:SetText("456")
ui.MorphPreview.scripts.OnClick(ui.MorphPreview)
assert(#writes == 4 and ui.Model.displayId == 456, "preview must not send a command")
assert(state.previewSource == "main")
ui.MorphClear.scripts.OnClick(ui.MorphClear)
assert(#writes == 5 and writes[5].text == ".rps pperm morph 0")
assert(ui.Model.displayId == nil and ui.Model.unit == "player")

-- Target mode sends the staff command with the typed name.
A.SetMode("target")
ui.NameBox:SetText("Аллен")
ui.ScaleBox:SetText("2.5")
ui.ScaleApply.scripts.OnClick(ui.ScaleApply)
assert(#writes == 6 and writes[6].text == ".rps sscale 2.5 Аллен")
ui.NameBox:SetText("Аллен Ли")
local beforeInvalid = #writes
ui.ScaleApply.scripts.OnClick(ui.ScaleApply)
assert(#writes == beforeInvalid and errors[#errors] == "Имя персонажа: одно слово без пробелов.")
ui.NameBox:SetText("")
ui.ScaleApply.scripts.OnClick(ui.ScaleApply)
assert(writes[#writes].text == ".rps sscale 2.5", "an empty name targets the current target")
A.SetMode("self")

-- Slots: server state marks the active tab and fills the selected slot.
assert(A.SyncState({
    enabled = true,
    slotsSupported = true,
    permScale = 1,
    permMorph = 0,
    activeSlot = 2,
    slots = {
        [1] = {morph = 0, size = 0, effect = 0},
        [2] = {morph = 700, size = 0.8, effect = 2},
        [3] = {morph = 0, size = 0, effect = 0},
    },
    effects = {{id = 1, name = "Дым"}, {id = 2, name = "Вспышка"}},
    isStaff = true,
}))
assert(ui.Status.text:find("включена", 1, true))
assert(ui.Status.text:find("ГМ", 1, true))
assert(ui.SlotTabs[2].text:find("(активен)", 1, true))
assert(ui.SlotTabs[1].text == "Слот 1")
ui.SlotTabs[2].scripts.OnClick(ui.SlotTabs[2])
assert(state.selectedSlot == 2 and ui.SlotTabs[2].active == true and ui.SlotTabs[1].active == false)
assert(ui.SlotMorphBox.text == "700")
assert(ui.SlotSizeBox.text == "0.8")
assert(ui.EffectBox.text == "2")
assert(ui.SlotSwitch.nnSecure == true, "outside combat the switch button is secure")
assert(ui.SlotSwitch:GetAttribute("type") == "spell")
assert(ui.SlotSwitch:GetAttribute("spell") == "1500031")
assert(ui.SlotSwitch:GetAttribute("useOnKeyDown") == false)
assert(ui.SlotSwitchLabel.text == "Снять слот 2")

-- Switching a slot tab drives the single shared preview to that slot.
assert(state.previewSource == "slot2")
assert(ui.PreviewCaption.text == "Превью: Слот 2")
assert(ui.Model.displayId == 700 and ui.PreviewDisplayId == 700)
assert(ui.PreviewDetail.text:find("DisplayID 700", 1, true))
assert(ui.PreviewDetail.text:find("рост 0.8", 1, true))
assert(ui.SlotRangeLabel.text:find("Текущее: 0.80", 1, true))

-- Requirement 1: the select under the preview has the four sources and
-- switches them without touching the edited slot fields.
local previewRadios = {}
local function previewRoot()
    return {CreateRadio = function(_, label, selected, action)
        previewRadios[#previewRadios + 1] = {label = label, selected = selected, action = action}
        return {}
    end}
end
assert(type(ui.PreviewSourceSelect.options.menu) == "function")
ui.PreviewSourceSelect.options.menu(ui.PreviewSourceSelect, previewRoot())
assert(#previewRadios == 4, "main plus three slot sources")
assert(previewRadios[1].label == "Основной облик")
assert(previewRadios[2].label == "Слот 1")
assert(previewRadios[3].label == "Слот 2")
assert(previewRadios[4].label == "Слот 3")
assert(previewRadios[1].selected() == false and previewRadios[3].selected() == true)

previewRadios[1].action()
assert(state.previewSource == "main" and ui.PreviewCaption.text == "Превью: Основа")
assert(state.selectedSlot == 2 and ui.SlotMorphBox.text == "700",
    "the preview select must not change the edited slot")
assert(ui.Model.unit == "player" and ui.Model.displayId == nil and ui.PreviewDisplayId == 0)

previewRadios[2].action()
assert(state.previewSource == "slot1" and ui.PreviewCaption.text == "Превью: Слот 1")
assert(ui.Model.unit == "player" and ui.Model.displayId == nil)

previewRadios[4].action()
assert(state.previewSource == "slot3" and ui.PreviewCaption.text == "Превью: Слот 3")

previewRadios[3].action()
assert(state.previewSource == "slot2" and ui.Model.displayId == 700)

-- Slot save/reset re-points the same single preview at the edited slot.
ui.SlotMorphBox:SetText("456")
ui.SlotMorphSave.scripts.OnClick(ui.SlotMorphSave)
assert(writes[#writes].text == ".rps pperm slot 2 morph 456")
assert(state.previewSource == "slot2")
assert(ui.Model.displayId == 456 and ui.PreviewDisplayId == 456)
assert(ui.PreviewDetail.text:find("DisplayID 456", 1, true))
ui.SlotMorphReset.scripts.OnClick(ui.SlotMorphReset)
assert(writes[#writes].text == ".rps pperm slot 2 morph 0")
assert(ui.Model.displayId == nil and ui.Model.unit == "player" and ui.PreviewDisplayId == 0)

-- Slot size save/reset updates the same preview scale.
ui.SlotSizeBox:SetText("0.75")
ui.SlotSizeSave.scripts.OnClick(ui.SlotSizeSave)
assert(writes[#writes].text == ".rps pperm slot 2 size 0.75")
assert(state.previewSource == "slot2")
assert(ui.PreviewDetail.text:find("рост 0.75", 1, true))
assert(ui.SlotRangeLabel.text:find("Текущее: 0.75", 1, true))
ui.SlotSizeReset.scripts.OnClick(ui.SlotSizeReset)
assert(writes[#writes].text == ".rps pperm slot 2 size 0")
assert(ui.SlotSizeBox.text == "0")

-- Effect dropdown lists the server catalogue plus "no effect".
local radios = {}
local function rootNode()
    return {CreateRadio = function(_, label, selected, action)
        radios[#radios + 1] = {label = label, selected = selected, action = action}
        return {}
    end}
end
assert(type(ui.EffectDropdown.options.menu) == "function")
ui.EffectDropdown.options.menu(ui.EffectDropdown, rootNode())
assert(#radios == 3, "zero entry plus two server effects")
assert(radios[1].label == "0 - Без эффекта" and radios[1].selected() == false)
assert(radios[2].label == "1 - Дым" and radios[2].selected() == false)
radios[2].action()
assert(ui.EffectBox.text == "1")
assert(ui.EffectDropdown.defaultText == "1 - Дым")
ui.SlotEffectSave.scripts.OnClick(ui.SlotEffectSave)
assert(writes[#writes].text == ".rps pperm slot 2 effect 1")
ui.EffectsList.scripts.OnClick(ui.EffectsList)
assert(writes[#writes].text == ".rps pperm effects")

-- Secure slot switch follows the selected slot outside combat only.
assert(A.SelectSlot(3) and ui.SlotSwitch:GetAttribute("spell") == "1500032")
assert(ui.SlotHint.text:find("Слот 3 пуст", 1, true))
assert(ui.SlotTabs[3].active and not ui.SlotTabs[2].active)
assert(ui.SlotSwitchLabel.text == "Включить слот 3")
combat = true
assert(not A.SelectSlot(1) and state.selectedSlot == 3)
assert(ui.SlotSwitchLabel.text == "Включить слот 3")
assert(ui.SlotSwitch:GetAttribute("spell") == "1500032",
    "protected attributes cannot change during combat")
combat = false
assert(A.SelectSlot(1))
assert(ui.SlotSwitch:GetAttribute("spell") == "1500030")
combat = true
ui.SlotTabs[3].scripts.OnClick(ui.SlotTabs[3])
assert(state.selectedSlot == 1 and ui.SlotSwitchLabel.text == "Включить слот 1")
assert(ui.SlotSwitch:GetAttribute("spell") == "1500030")
combat = false
ui.Frame:Fire("OnEvent", "PLAYER_REGEN_ENABLED")

-- A saved third model can be toggled from the book or bar. Observe the actual
-- player aura without a full refresh, even with an unsaved change in the box.
assert(A.SyncState({enabled = true, slotsSupported = true, activeSlot = 2,
    slots = {[2] = {morph = 700}, [3] = {morph = 213}}}))
assert(A.SelectSlot(3) and ui.SlotMorphBox.text == "213")
assert(ui.SlotSwitch:GetAttribute("spell") == "1500032")
ui.SlotMorphBox:SetText("999")
local marker = 1500032
C_UnitAuras = {GetPlayerAuraBySpellID = function(id)
    if marker == secret then return secret end
    if marker == "restricted" then error("restricted aura") end
    if id == marker then return {} end
end}
ui.Frame:Fire("OnEvent", "UNIT_AURA", "target")
assert(state.activeSlot == 2)
ui.Frame:Fire("OnEvent", "UNIT_AURA", "player")
assert(state.activeSlot == 3 and ui.SlotSwitchLabel.text == "Снять слот 3")
assert(ui.SlotTabs[3].text:find("(активен)", 1, true))
assert(ui.SlotTabs[2].text == "Слот 2" and ui.SlotMorphBox.text == "999")
marker = secret
ui.Frame:Fire("OnEvent", "UNIT_AURA", "player")
assert(state.activeSlot == 3)
marker = "restricted"
ui.Frame:Fire("OnEvent", "UNIT_AURA", "player")
assert(state.activeSlot == 3)
marker = nil
ui.Frame:Fire("OnEvent", "UNIT_AURA", "player")
assert(state.activeSlot == 0 and ui.SlotSwitchLabel.text == "Включить слот 3")
assert(ui.SlotMorphBox.text == "999" and ui.SlotTabs[3].text == "Слот 3")

-- AIO channel: Refresh asks the server, SyncState hydrates the open window.
assert(aioHandlers["NN_Appearance"] and type(aioHandlers["NN_Appearance"].SyncState) == "function")
assert(#aioSends == 1 and aioSends[1].handler == "NN_Appearance"
    and aioSends[1].method == "RequestState", "opening an unsynced window requests state")
local before = #writes
ui.RefreshButton.scripts.OnClick(ui.RefreshButton)
assert(#aioSends == 2 and aioSends[2].method == "RequestState" and #writes == before)
aioHandlers["NN_Appearance"].SyncState(nil, {enabled = false, slotsSupported = false})
assert(state.enabled == false and state.slotsSupported == false)
assert(ui.Status.text:find("отключил", 1, true))
assert(ui.Status.text:find("Слотовые облики недоступны", 1, true))
assert(ui.SlotHint.text:find("недоступны", 1, true))

-- Slash opens the section.
slash.handler()
assert(shown == "appearance")
''',

    "native_preview": r'''
-- The live character is a rabbit in slot 1. The base preview is the native
-- player, regardless of the live appearance or the availability of AIO.
local transport = AIO
AIO = nil
registered.init(newFrame("Parent"))
local ui = A.GetUi()
ui.Frame:Show()
local model = ui.Model
assert(model.unit == "player" and model.native == true and model.blend == false)
assert(not ui.SlotHint.text:find("недоступны на сервере", 1, true))
assert(A.SelectSlot(1))
ui.SlotMorphBox:SetText("247")
ui.SlotMorphBox:Fire("OnTextChanged", true)
assert(model.displayId == 247)
assert(A.SelectSlot(2) and model.unit == "player" and model.native)
assert(A.SelectSlot(1) and model.displayId == 247)
assert(A.SetPreviewSource("main") and model.unit == "player" and model.native)
assert(A.SetPopoutMode(true, {}) and model.native)
ui.MorphBox:SetText("555")
ui.MorphBox:Fire("OnTextChanged", true)
assert(model.displayId == 555)
assert(A.SelectSlot(3) and model.displayId == 555)
assert(A.SetPreviewSource("main"))

-- A late snapshot supplies the remaining slots without replacing the draft.
AIO = transport
assert(A.RequestState())
local saved = {enabled = true, slotsSupported = true, permMorph = 123, activeSlot = 1,
    slots = {{morph = 247}, {morph = 777}, {morph = 0}}}
aioHandlers.NN_Appearance.SyncState(nil, saved)
assert(ui.MorphBox.text == "555" and model.displayId == 555 and A.GetState().permMorph == 123)
assert(A.SetPreviewSource("slot2") and model.displayId == 777)
assert(A.SetPreviewSource("main") and model.displayId == 555)
assert(A.Refresh())
aioHandlers.NN_Appearance.SyncState(nil, saved)
assert(model.displayId == 123)
assert(A.SelectSlot(3) and model.displayId == 123)
assert(A.SelectSlot(2) and model.displayId == 777)
assert(#writes == 0)
ui.SlotMorphReset.scripts.OnClick()
assert(model.displayId == 123)
ui.MorphClear.scripts.OnClick()
assert(model.unit == "player" and model.native and ui.PreviewDisplayId == 0)
assert(#writes == 2 and A.GetState().activeSlot == 1)
''',

    "preview_target": r'''
local target = "Аллен"
UnitIsPlayer = function(unit) return unit == "player" or target ~= nil end
UnitName = function(unit) if unit == "target" then return target end return "Тест" end
registered.init(newFrame("Parent"))
local ui = A.GetUi()
ui.Frame:Show()
local model = ui.Model
assert(A.SyncState({enabled = true, permMorph = 123, slots = {{morph = 247}}}))
assert(A.SetMode("target") and model.unit == "target" and model.native)
assert(A.SelectSlot(1) and model.unit == "target" and model.native)
ui.NameBox:SetText("Аллен")
ui.NameBox:Fire("OnTextChanged", true)
assert(model.unit == "target" and model.native)
target = "Другой"
ui.Frame:Fire("OnEvent", "PLAYER_TARGET_CHANGED")
assert(not model:IsShown() and ui.PreviewDisplayId == nil)
target = secret
ui.Frame:Fire("OnEvent", "PLAYER_TARGET_CHANGED")
assert(not model:IsShown())
target = "Аллен"
ui.Frame:Fire("OnEvent", "PLAYER_TARGET_CHANGED")
assert(model:IsShown() and model.unit == "target" and model.native)
model.rejectUnit = true
assert(not A.RefreshPreview() and not model:IsShown())
model.rejectUnit = false
ui.SlotMorphBox:SetText("888")
ui.SlotMorphBox:Fire("OnTextChanged", true)
assert(model:IsShown() and model.displayId == 888)
assert(A.SyncState({enabled = true, permMorph = 234, slots = {{morph = 345, size = 1.3}}}))
assert(model.displayId == 888 and ui.SlotMorphBox.text == "888")
assert(A.SetMode("self") and model.displayId == 345)
assert(ui.SlotSizeBox.text == "1.3" and ui.PreviewScale == 1.3, "use the slot's own scale limits")
assert(A.SetPreviewSource("main") and model.displayId == 234)
model.rejectDisplay = true
assert(not A.RefreshPreview() and not model:IsShown() and ui.PreviewDisplayId == nil)
assert(ui.PreviewDetail.text:find("недоступен", 1, true))
assert(#writes == 0)
''',

    "unavailable": r'''
registered.init(newFrame("Parent"))
local ui = A.GetUi()
local payload = {enabled = true, slotsSupported = true, permMorph = 404, activeSlot = 2,
    slots = {[2] = {morph = 123}, [3] = {morph = 405, size = 0.9}},
    unavailableMorphs = {[404] = true, [405] = true}}
assert(A.SyncState(payload))
assert(ui.MorphBox.text == "404" and ui.PreviewDisplayId == 0 and ui.Model.unit == "player")
assert(ui.PreviewDetail.text:find("недоступ", 1, true))
assert(A.SelectSlot(3) and ui.SlotMorphBox.text == "405" and ui.PreviewDisplayId == 0)
assert(ui.SlotHint.text:find("недоступ", 1, true) and ui.PreviewDetail.text:find("405", 1, true))
assert(ui.SlotSwitch:GetAttribute("spell") == "1500032" and A.GetState().activeSlot == 2)
ui.SlotMorphBox:SetText("247")
assert(A.RefreshPreview() and ui.PreviewDisplayId == 247)
assert(A.SelectSlot(2) and ui.PreviewDisplayId == 123)
assert(A.SetPreviewSource("slot3") and ui.PreviewDisplayId == 0)
payload.unavailableMorphs = nil
assert(A.SyncState(payload) and ui.PreviewDisplayId == 405)
assert(A.SetPreviewSource("main") and ui.PreviewDisplayId == 404 and #writes == 0)
''',

    "popout": r'''
local parent = newFrame("Parent")
registered.init(parent)
local ui = A.GetUi()
ui.Frame:Show()

-- Dock mode: the preview column is pinned to the right of the section.
local paneLeft = ui.PreviewPane.points[1]
assert(paneLeft.point == "TOPLEFT" and paneLeft.relativeTo == ui.Frame)
assert(paneLeft.x == -(236 + 12))
local scrollRight = ui.Scroll.points[2]
assert(scrollRight.point == "BOTTOMRIGHT" and scrollRight.x == -(236 + 12 + 10))

-- Requirement 2: entering popout moves the single preview into a second mini.
local popout = {frame = newFrame("PopoutFrame")}
assert(A.SetPopoutMode(true, popout) == true)
assert(#miniWindows == 1, "exactly one preview mini-window is created")
local mini = miniWindows[1]
assert(mini.options.name == "NobleNextPopout_appearance_preview")
assert(mini.options.title == "Превью облика")
assert(mini.options.width == 244 and mini.options.height == 360)
assert(mini.options.strata == "HIGH" and mini.options.closeOnEscape == false)
assert(mini:IsShown(), "the preview mini-window is shown in popout mode")

-- The pane is re-parented into the second mini-window and fills it.
assert(ui.PreviewPane.parent == mini:GetContent())
assert(ui.PreviewPane.allPointsTo == mini:GetContent())
assert(ui.Model.parent == ui.PreviewPane)

-- The second mini-window is anchored to the right edge of the first.
local anchor = mini.frame.points[1]
assert(anchor.point == "TOPLEFT" and anchor.relativeTo == popout.frame
    and anchor.relativePoint == "TOPRIGHT")
assert(anchor.x == 6 and anchor.y == 0, "TOPLEFT -> TOPRIGHT + 6px")

-- The first mini holds only the scroll: it stretches to -26px.
local fullScroll = ui.Scroll.points[2]
assert(fullScroll.point == "BOTTOMRIGHT" and fullScroll.x == -26)

-- Repeating the popout switch reuses the same window and keeps one model.
assert(A.SetPopoutMode(true, popout) == true and #miniWindows == 1)
local modelCount = 0
for _, created in ipairs(frames) do
    if created.kind == "PlayerModel" then modelCount = modelCount + 1 end
end
assert(modelCount == 1, "the model travels between windows, it is never duplicated")

-- Requirement 2: back to the main window returns the pane and hides the mini.
assert(A.SetPopoutMode(false) == true)
assert(not mini:IsShown(), "returning to the dock hides the preview mini-window")
assert(ui.PreviewPane.parent == ui.Frame)
assert(ui.PreviewPane.allPointsTo == nil)
local backLeft = ui.PreviewPane.points[1]
assert(backLeft.point == "TOPLEFT" and backLeft.relativeTo == ui.Frame)
assert(backLeft.x == -(236 + 12))
local backScroll = ui.Scroll.points[2]
assert(backScroll.point == "BOTTOMRIGHT" and backScroll.x == -(236 + 12 + 10))

-- Init after a popout session builds the docked column again.
registered.init(parent)
assert(ui.PreviewPane.parent == ui.Frame and not mini:IsShown())
''',

    "fallback": r'''
-- No secure template / combat at build time: plain button with a hint.
noSecure = true
combat = true
AIO = nil
local parent = newFrame("Parent")
registered.init(parent)
local ui = A.GetUi()
ui.Frame:Show()
assert(ui.SlotSwitch.nnSecure == false)
local beforePrinted = #printed
ui.SlotSwitch.scripts.OnClick(ui.SlotSwitch)
assert(#printed == beforePrinted + 1)
assert(printed[#printed]:find("книге заклинаний", 1, true),
    "the fallback button explains where the slot spell lives")
-- Without AIO the refresh button falls back to the chat list command.
local beforeWrites = #writes
ui.RefreshButton.scripts.OnClick(ui.RefreshButton)
assert(#writes == beforeWrites + 1 and writes[#writes].text == ".rps pperm slots")
assert(ui.Status.text:find("AIO недоступен", 1, true))
combat = false
local fallback = ui.SlotSwitch
noSecure = false
assert(A.SelectSlot(3))
ui.Frame:Fire("OnEvent", "PLAYER_REGEN_ENABLED")
assert(not fallback:IsShown() and ui.SlotSwitch.nnSecure)
assert(ui.SlotSwitch:GetAttribute("spell") == "1500032")
assert(#writes == beforeWrites + 1, "leaving combat must not resend anything")
''',
}


class AppearanceUiRuntime(runtime.LuaRuntimeCase):
    def run_case(self, scenario):
        module = runtime.ROOT / "Addons/NobleNext/Modules/Appearance/Init.lua"
        script = (PRELUDE.replace("__ROOT__", runtime.ROOT.as_posix())
                  .replace("__MODULE__", module.as_posix()))
        self.run_lua(script + SCENARIOS[scenario])

    def test_command_builders_cover_every_server_form(self):
        self.run_case("commands")

    def test_target_name_is_optional_and_single_word(self):
        self.run_case("target")

    def test_sync_state_hydrates_and_clamps_server_payload(self):
        self.run_case("sync")

    def test_secret_names_and_fields_never_reach_a_whisper(self):
        self.run_case("secret")

    def test_window_single_preview_clean_sliders_and_source_select(self):
        self.run_case("ui")

    def test_unavailable_models_are_preserved_but_not_previewed(self):
        self.run_case("unavailable")

    def test_native_morph_previews_and_slot_drafts_without_aio(self):
        self.run_case("native_preview")

    def test_target_preview_never_inherits_player_morph_or_stale_model(self):
        self.run_case("preview_target")

    def test_popout_moves_the_single_preview_into_a_second_mini_window(self):
        self.run_case("popout")

    def test_core_shell_notifies_the_module_on_popout_dock_and_close(self):
        core = (runtime.ROOT / "Addons/NobleNext/NobleNext_Core.lua").read_text(encoding="utf-8")
        helper = core.index("local function SetAppearancePopout")
        dock = core.index("function ns.DockModule(")
        popout = core.index("function ns.PopoutModule(")
        persist = core.index("local function PersistWindow")
        self.assertLess(helper, dock, "the helper must exist before the shell uses it")
        self.assertIn('appearance.SetPopoutMode', core)
        self.assertIn('type(appearance.SetPopoutMode) ~= "function"',
                      core, "the hook must be optional for older modules")
        self.assertIn("SetAppearancePopout(id, false)",
                      core[dock:popout], "DockModule must return the preview to the section")
        self.assertIn("SetAppearancePopout(id, true, pop)",
                      core[popout:persist], "PopoutModule must move the preview out")
        self.assertIn("SetAppearancePopout(id, false)",
                      core[popout:persist], "onClose must bring the preview back")
        self.assertIn('HookScript("OnHide"', core[popout:persist],
                      "hiding the main mini-window must restore the preview first")

    def test_missing_secure_template_and_aio_fall_back_to_hints(self):
        self.run_case("fallback")

    def test_module_fits_the_lua51_local_and_upvalue_limits(self):
        """Static guard for the bug that silently removed the whole section.

        WoW 12.1.5 compiles addon code with Lua 5.1, where one function may
        hold at most 60 upvalues. A function's upvalues are the chunk locals it
        captures, so a small top-level footprint bounds every function at once.
        """
        module = runtime.ROOT / "Addons/NobleNext/Modules/Appearance/Init.lua"
        source = module.read_text(encoding="utf-8")
        names = lua_top_level_locals(source)
        declared = set(names)

        self.assertLessEqual(
            len(names), TOP_LEVEL_LOCAL_BUDGET,
            "Init.lua declares %d top-level locals (%s); keep the budget of %d so every "
            "function stays far below the Lua 5.1 upvalue limit"
            % (len(names), ", ".join(names), TOP_LEVEL_LOCAL_BUDGET))
        self.assertLessEqual(
            len(names), LUA51_UPVALUE_BUDGET,
            "the top-level locals alone would exceed the safe Lua 5.1 upvalue budget")

        blocks = lua_function_blocks(source)
        self.assertGreater(len(blocks), 20, "the static scan must find the module functions")
        for label, body in blocks:
            captured = sorted(set(re.findall(r"\b[A-Za-z_][A-Za-z0-9_]*\b", body)) & declared)
            self.assertLessEqual(
                len(captured), LUA51_UPVALUE_BUDGET,
                "%s captures %d top-level names (%s); Lua 5.1 allows at most %d upvalues"
                % (label, len(captured), ", ".join(captured), LUA51_UPVALUE_LIMIT))

        # The historical failure was inside the window builder: keep it explicit.
        builder = [body for label, body in blocks if label.startswith("function F.BuildUi")]
        self.assertEqual(len(builder), 1, "BuildUi must stay a single top-level function")
        self.assertLess(len(builder[0].splitlines()), len(source.splitlines()),
                        "the BuildUi block must close before the end of the file")


if __name__ == "__main__":
    unittest.main()
