local Lib = LibStub("NobleNextLib-1.0")
local Theme = Lib.Theme
local Widgets = Lib.Widgets

function Widgets.CreateEditBox(parent, options)
    options = options or {}
    local width = options.width or 80
    local height = options.height or 22
    local globalName = options.name
    local box = CreateFrame("EditBox", globalName, parent, "BackdropTemplate")
    box:SetSize(width, height)
    box:SetAutoFocus(false)
    box:SetAltArrowKeyMode(false)
    box:SetFontObject(Theme.FONT.highlight)
    Theme.Apply(box, "input")
    if box.SetTextColor and Theme.Palette then box:SetTextColor(unpack(Theme.Palette.textPrimary)) end
    for _, top in ipairs({true, false}) do
        local line = box:CreateTexture(nil, "BORDER")
        local side, y = top and "TOP" or "BOTTOM", top and -2 or 2
        line:SetPoint(side.."LEFT", box, side.."LEFT", 3, y)
        line:SetPoint(side.."RIGHT", box, side.."RIGHT", -3, y)
        line:SetHeight(1)
        if Theme.SetSolid then
            if top then Theme.SetSolid(line, 0.15, 0.12, 0.09, 1)
            else Theme.SetSolid(line, 0.42, 0.33, 0.22, 0.75) end
        end
    end
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    if options.text then
        box:SetText(options.text)
    end
    if options.numeric then
        box:SetNumeric(true)
    end
    if box.HookScript then
        box:HookScript("OnEditFocusGained", function(self)
            self:SetBackdropColor(0.09, 0.075, 0.055, 1)
            self:SetBackdropBorderColor(0.88, 0.71, 0.31, 1)
        end)
        box:HookScript("OnEditFocusLost", function(self) Theme.Apply(self, "input") end)
    end

    local right = 5
    local function AddControl(label, click)
        local button = Widgets.CreateButton(box, {
            text = label, width = 18, height = math.min(18, height - 2), variant = "subtle", onClick = click,
        })
        button:SetPoint("RIGHT", box, "RIGHT", -right, 0)
        right = right + 19
        if box.HookScript then
            box:HookScript("OnDisable", function() button:Disable() end)
            box:HookScript("OnEnable", function() button:Enable() end)
        end
        return button
    end
    if options.clearable then
        box.ClearButton = AddControl("x", function()
            if box:IsEnabled() then box:SetText("") end
        end)
    end
    local step = tonumber(options.numericStep)
    if step and step > 0 then
        local function ChangeValue(delta)
            if not box:IsEnabled() then return end
            local current = box:GetText() or ""
            local old = tonumber(current)
            if not old and current ~= "" then return end
            local value = (old or 0) + delta
            if options.min then value = math.max(value, options.min) end
            if options.max then value = math.min(value, options.max) end
            if value == old then return end
            box:SetText(tostring(value))
            if options.onStep then options.onStep(box, value) end
        end
        box.IncrementButton = AddControl("+", function() ChangeValue(step) end)
        box.DecrementButton = AddControl("-", function() ChangeValue(-step) end)
    end
    if box.SetTextInsets then box:SetTextInsets(6, right, 0, 0) end
    return box
end

function Widgets.CreateEditBoxLegacy(parent, name, width, height, options)
    local globalName = nil
    if name then
        -- Keep legacy global naming for old call sites that rely on it.
        globalName = (parent:GetName() or "NobleNext") .. "_Edit_" .. tostring(name):gsub("[^%w_]", "_")
    end
    local config = {}
    for key, value in pairs(options or {}) do config[key] = value end
    config.name, config.width, config.height = globalName, width, height
    return Widgets.CreateEditBox(parent, config)
end
