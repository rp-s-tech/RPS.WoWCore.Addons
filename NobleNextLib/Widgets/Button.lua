local Lib = LibStub("NobleNextLib-1.0")
local Theme = Lib.Theme
local Widgets = Lib.Widgets
local SafeString = Lib.Runtime.Util.SafeString

local actions = {
    ["удалить"] = "danger", ["покинуть"] = "danger", ["архивировать"] = "danger", x = "danger",
    ["применить"] = "primary", ["сохранить"] = "primary", ["создать"] = "primary",
    ["войти"] = "primary", ["отправить"] = "primary", ["выдать"] = "primary", ["запустить"] = "primary",
}

-- Lua's string.lower folds ASCII only. Normalize the UTF-8 uppercase Russian letters as well.
local function LowerLabel(text)
    return text:lower():gsub("\208[\144-\175]", function(letter)
        local byte = letter:byte(2)
        if byte < 160 then return string.char(208, byte + 32) end
        return string.char(209, byte - 32)
    end):gsub("Ё", "ё")
end

local function ButtonVariant(text, options)
    local style = options.variant or options.style
    if style == "ghost" then return "subtle" end
    if style == "active" then return "primary" end
    if Theme.BUTTON and Theme.BUTTON[style] then return style end
    local label = LowerLabel(text)
    if label == "каталог mogit" then return "primary" end
    return actions[label:match("^%s*([^%s]+)") or ""] or "secondary"
end

function Widgets.CreateButton(parent, options)
    options = options or {}
    local text = SafeString(options.text, SafeString(options[1]))
    local width = options.width or options[2] or 100
    local height = options.height or options[3] or 22
    local variant = ButtonVariant(text, options)

    local btn = CreateFrame("Button", options.name, parent, "BackdropTemplate")
    btn:SetSize(width, height)
    Theme.Apply(btn, "tab")
    local fs = btn:CreateFontString(nil, "OVERLAY", Theme.FONT.highlight)
    btn:SetFontString(fs)
    fs:SetWordWrap(false)
    fs:SetPoint("LEFT", btn, "LEFT", 2, 0)
    fs:SetPoint("RIGHT", btn, "RIGHT", -2, 0)
    fs:SetJustifyH("CENTER")
    btn:SetText(text)
    if fs.SetTextColor and Theme.Palette then fs:SetTextColor(unpack(Theme.Palette.textPrimary)) end
    if btn.SetPushedTextOffset then btn:SetPushedTextOffset(1, -1) end

    local shade = btn:CreateTexture(nil, "ARTWORK")
    shade:SetPoint("TOPLEFT", btn, "TOPLEFT", 3, -3)
    shade:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -3, 3)
    if shade.SetGradient and CreateColor then
        shade:SetColorTexture(1, 1, 1)
        shade:SetGradient("VERTICAL", CreateColor(0, 0, 0, 0.16), CreateColor(1, 0.95, 0.82, 0.09))
    end
    for _, top in ipairs({true, false}) do
        local bevel = btn:CreateTexture(nil, "BORDER")
        local edge, y = top and "TOP" or "BOTTOM", top and -2 or 2
        bevel:SetPoint(edge.."LEFT", btn, edge.."LEFT", 2, y)
        bevel:SetPoint(edge.."RIGHT", btn, edge.."RIGHT", -2, y)
        bevel:SetHeight(1)
        if Theme.SetSolid then
            Theme.SetSolid(bevel, top and 1 or 0, top and 0.88 or 0, top and 0.60 or 0, top and 0.18 or 0.45)
        end
    end

    local function Paint(hover)
        if not Theme.BUTTON or not btn.SetBackdropColor then return end
        local palette = Theme.BUTTON[btn._nnActive and "primary" or variant]
        if hover == nil and btn.IsMouseMotionFocus then hover = btn:IsMouseMotionFocus() end
        hover = hover and btn:IsEnabled()
        btn:SetBackdropColor(unpack(hover and palette.hover or palette.fill))
        if hover or btn._nnActive then
            btn:SetBackdropBorderColor(unpack(Theme.Palette and Theme.Palette.borderAccent or palette.border))
        else
            btn:SetBackdropBorderColor(unpack(palette.border))
        end
    end
    Paint(false)
    if not options.variant and not options.style and hooksecurefunc then
        hooksecurefunc(btn, "SetText", function(_, label)
            variant = ButtonVariant(SafeString(label), options)
            Paint()
        end)
    end
    if options.onClick then
        btn:SetScript("OnClick", options.onClick)
    end
    if SafeString(options.tooltip) ~= "" then
        btn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(SafeString(options.tooltip), 1, 0.82, 0)
            if options.tooltipLines then
                for _, line in ipairs(options.tooltipLines) do
                    GameTooltip:AddLine(SafeString(line), 0.8, 0.8, 0.8, true)
                end
            end
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)
    end

    if btn.HookScript then
        -- Keep skin updates independent of tooltip scripts assigned later with SetScript.
        local postcall = Enum and Enum.ScriptBindingType and Enum.ScriptBindingType.Postcall
        btn:HookScript("OnEnter", function() Paint(true) end, postcall)
        btn:HookScript("OnLeave", function() Paint(false) end, postcall)
        btn:HookScript("OnDisable", function(self)
            self:SetAlpha(0.45)
            Paint(false)
        end, postcall)
        btn:HookScript("OnEnable", function(self)
            self:SetAlpha(1)
            Paint()
        end, postcall)
    end

    function btn:SetEnabledEx(enabled, reason)
        reason = SafeString(reason)
        self:SetEnabled(enabled and true or false)
        if not enabled and reason ~= "" then
            if not self._disabledReason then
                self._nnOrigOnEnter = self:GetScript("OnEnter")
                self._nnOrigOnLeave = self:GetScript("OnLeave")
                if self.GetMotionScriptsWhileDisabled then
                    self._nnOriginalMotion = self:GetMotionScriptsWhileDisabled()
                end
            end
            self._disabledReason = reason
            if self.SetMotionScriptsWhileDisabled then self:SetMotionScriptsWhileDisabled(true) end
            self:SetScript("OnEnter", function(self2)
                GameTooltip:SetOwner(self2, "ANCHOR_RIGHT")
                GameTooltip:AddLine(reason, 1, 0.4, 0.3, true)
                GameTooltip:Show()
            end)
            self:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)
        elseif self._disabledReason then
            self._disabledReason = nil
            if self._nnOriginalMotion ~= nil then self:SetMotionScriptsWhileDisabled(self._nnOriginalMotion) end
            self:SetScript("OnEnter", self._nnOrigOnEnter)
            self:SetScript("OnLeave", self._nnOrigOnLeave)
            self._nnOrigOnEnter, self._nnOrigOnLeave, self._nnOriginalMotion = nil, nil, nil
        end
    end

    function btn:SetActiveState(active)
        self._nnActive = active and true or false
        Paint()
    end

    if options.isActive ~= nil then btn:SetActiveState(options.isActive) end

    return btn
end

function Widgets.CreateIconButton(parent, options)
    options = options or {}
    local name = options.name
    local width = options.width or 36
    local height = options.height or 36
    local btn = CreateFrame("Button", name, parent)
    btn:SetSize(width, height)
    if options.icon then
        local tex = btn:CreateTexture(nil, "ARTWORK")
        tex:SetAllPoints()
        tex:SetTexture(options.icon)
        btn.Icon = tex
    end
    if options.onClick then
        btn:SetScript("OnClick", options.onClick)
    end
    return btn
end

function Widgets.CreateLabel(parent, options)
    options = options or {}
    local text = SafeString(options.text, SafeString(options[1]))
    local outline = options.outline or options[2]
    local fontObject = outline and Theme.FONT.normal or Theme.FONT.highlight
    local label = parent:CreateFontString(nil, "OVERLAY", fontObject)
    if outline then
        local g = Theme.COLORS.goldRaw
        label:SetTextColor(g.r, g.g, g.b)
    elseif Theme.Palette then
        label:SetTextColor(unpack(Theme.Palette.textPrimary))
    end
    label:SetText(text)
    return label
end
