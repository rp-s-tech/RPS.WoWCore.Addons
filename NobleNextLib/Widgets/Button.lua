local Lib = LibStub("NobleNextLib-1.0")
local Theme = Lib.Theme
local Widgets = Lib.Widgets
local SafeString = Lib.Runtime.Util.SafeString

local function TooltipEnter(frame)
    if not GameTooltip then return end
    if frame._nnTooltipHooked and not frame._disabledReason and frame:GetScript("OnEnter") ~= frame._nnTooltipScript then return end
    local title, body = frame._nnTooltipTitle, frame._nnTooltipBody
    if frame._disabledReason then title, body = frame._disabledReason, nil
    elseif type(title) == "function" then title, body = title(frame) end
    title = SafeString(title)
    if title == "" then return end
    GameTooltip:SetOwner(frame, frame._nnTooltipAnchor or "ANCHOR_RIGHT")
    GameTooltip:SetText(title, 0.94, 0.78, 0.38)
    if issecretvalue and issecretvalue(body) then body = nil end
    if type(body) == "table" then
        for _, line in ipairs(body) do
            if type(line) == "table" and not (issecretvalue and issecretvalue(line)) then
                GameTooltip:AddLine(SafeString(line[1]), line[2] or 0.95, line[3] or 0.90, line[4] or 0.80, true)
            else GameTooltip:AddLine(SafeString(line), 0.95, 0.90, 0.80, true) end
        end
    else
        body = SafeString(body)
        if body ~= "" then GameTooltip:AddLine(body, 0.95, 0.90, 0.80, true) end
    end
    GameTooltip:Show()
end

local function TooltipLeave(frame)
    if GameTooltip and (not GameTooltip.IsOwned or GameTooltip:IsOwned(frame)) then GameTooltip:Hide() end
end

function Widgets.SetTooltip(frame, title, body, anchor)
    frame._nnTooltipTitle, frame._nnTooltipBody, frame._nnTooltipAnchor = title, body, anchor
    if frame._nnTooltipBound then return end
    frame._nnTooltipBound = true
    local original = frame.GetScript and frame:GetScript("OnEnter")
    if original and frame.HookScript then
        frame._nnTooltipHooked, frame._nnTooltipScript = true, original
        frame:HookScript("OnEnter", TooltipEnter)
        frame:HookScript("OnLeave", TooltipLeave)
    else
        frame:SetScript("OnEnter", TooltipEnter)
        frame:SetScript("OnLeave", TooltipLeave)
    end
end

local actions = {
    ["удалить"] = "danger", ["покинуть"] = "danger", ["архивировать"] = "danger", x = "danger",
    ["применить"] = "primary", ["сохранить"] = "primary", ["создать"] = "primary",
    ["войти"] = "primary", ["отправить"] = "primary", ["выдать"] = "primary", ["запустить"] = "primary",
}

-- string.lower honours the C runtime locale, whose Windows tables fold the 0xD0/0xD1 UTF-8
-- lead bytes. Fold ASCII by hand and normalize the uppercase Russian letters as raw UTF-8 bytes.
local function LowerLabel(text)
    return (text:gsub("[A-Z]", function(letter) return string.char(letter:byte() + 32) end)
        :gsub("\208[\144-\175]", function(letter)
            local byte = letter:byte(2)
            if byte < 160 then return string.char(208, byte + 32) end
            return string.char(209, byte - 32)
        end):gsub("Ё", "ё"))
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

-- Hover/active accents stay recognisably warm: gold for ordinary actions and a
-- lighter ember tint for destructive ones, so the border "ignites" immediately.
local BUTTON_ACCENTS = {
    primary = {1, 0.86, 0.48, 1},
    danger = {1, 0.64, 0.46, 1},
    secondary = {1, 0.84, 0.45, 1},
    subtle = {0.98, 0.80, 0.42, 1},
}
local HOVER_TEXT = {1, 0.97, 0.88, 1}
local ACTIVE_TEXT = {1, 0.88, 0.58, 1}
local PRESSED_TEXT = {0.96, 0.88, 0.70, 1}
local BASE_TEXT = {0.95, 0.90, 0.80, 1}
local DISABLED_FILL = {0.15, 0.14, 0.13, 1}
local DISABLED_BORDER = {0.37, 0.34, 0.29, 1}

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
        if top then btn._nnTopBevel = bevel end
    end

    -- Full-button native highlight texture so hover always lights up cleanly,
    -- even if a caller later replaces OnEnter with SetScript.
    local hoverGlow = btn:CreateTexture(nil, "HIGHLIGHT")
    if hoverGlow.SetPoint then
        hoverGlow:SetPoint("TOPLEFT", btn, "TOPLEFT", 1, -1)
        hoverGlow:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1, 1)
    end
    if Theme.SetSolid then
        Theme.SetSolid(hoverGlow, 1, 0.90, 0.62, 0.07)
    elseif hoverGlow.SetColorTexture then
        hoverGlow:SetColorTexture(1, 0.90, 0.62, 0.07)
    end
    if hoverGlow.SetBlendMode then hoverGlow:SetBlendMode("ADD") end
    if btn.SetHighlightTexture then btn:SetHighlightTexture(hoverGlow, "ADD") end
    btn._nnHighlight = hoverGlow
    btn._nnPressed = false

    local actionColor
    local function Paint(hover, pressed)
        if not Theme.BUTTON or not btn.SetBackdropColor then return end
        local enabled = not btn.IsEnabled or btn:IsEnabled()
        local active = btn._nnActive and variant ~= "danger"
        local variantName = active and "primary" or variant
        local palette = Theme.BUTTON[variantName] or Theme.BUTTON.secondary
        if hover == nil and btn.IsMouseMotionFocus then hover = btn:IsMouseMotionFocus() end
        hover = hover and enabled
        if pressed == nil then pressed = btn._nnPressed end
        pressed = pressed and hover
        local accent = BUTTON_ACCENTS[variantName]
            or (Theme.Palette and Theme.Palette.borderAccent) or palette.border
        if not enabled then
            btn:SetBackdropColor(unpack(DISABLED_FILL))
            btn:SetBackdropBorderColor(unpack(DISABLED_BORDER))
        elseif pressed then
            -- Recessed fill: darker than hover but still warmer than the resting fill.
            local source = palette.hover
            btn:SetBackdropColor(source[1] * 0.76, source[2] * 0.72, source[3] * 0.70,
                math.min(1, (source[4] or 1) + 0.04))
            btn:SetBackdropBorderColor(accent[1] * 0.86, accent[2] * 0.82, accent[3] * 0.78, 1)
        elseif hover then
            btn:SetBackdropColor(unpack(palette.hover))
            btn:SetBackdropBorderColor(accent[1], accent[2], accent[3], 1)
        else
            btn:SetBackdropColor(unpack(palette.fill))
            if active then
                btn:SetBackdropBorderColor(unpack(Theme.Palette and Theme.Palette.borderAccent or palette.border))
            else
                btn:SetBackdropBorderColor(unpack(palette.border))
            end
        end
        if btn._nnHighlight and not btn.SetHighlightTexture then
            if hover and not pressed then btn._nnHighlight:Show() else btn._nnHighlight:Hide() end
        end
        if btn._nnTopBevel and Theme.SetSolid then
            if hover and not pressed then
                Theme.SetSolid(btn._nnTopBevel, 1, 0.92, 0.66, 0.46)
            else
                Theme.SetSolid(btn._nnTopBevel, 1, 0.88, 0.60, 0.18)
            end
        end
        local label = btn.GetFontString and btn:GetFontString()
        if label and label.SetTextColor then
            local color
            if not enabled then color = (Theme.Palette and Theme.Palette.textMuted) or BASE_TEXT
            elseif actionColor then color = actionColor
            elseif pressed then color = PRESSED_TEXT
            elseif hover then color = HOVER_TEXT
            elseif active then color = (Theme.Palette and Theme.Palette.textGold) or ACTIVE_TEXT
            else color = (Theme.Palette and Theme.Palette.textPrimary) or BASE_TEXT end
            label:SetTextColor(color[1], color[2], color[3], color[4] or 1)
        end
    end
    -- Keep the semantic color through hover and selection. Disabled controls
    -- still use the theme's muted text, and nil restores the normal palette.
    function btn:SetActionColor(r, g, b)
        actionColor = r and {r, g, b} or nil
        Paint()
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
        Widgets.SetTooltip(btn, options.tooltip, options.tooltipLines)
    end

    if btn.HookScript then
        -- Keep skin updates independent of tooltip scripts assigned later with SetScript.
        local postcall = Enum and Enum.ScriptBindingType and Enum.ScriptBindingType.Postcall
        btn:HookScript("OnEnter", function(self)
            self._nnHovered = true
            Paint(true)
        end, postcall)
        btn:HookScript("OnLeave", function(self)
            self._nnHovered, self._nnPressed = false, false
            Paint(false)
        end, postcall)
        -- Pressed state visibly recesses the button, then returns to hover on release.
        btn:HookScript("OnMouseDown", function(self, mouseButton)
            if mouseButton and mouseButton ~= "LeftButton" then return end
            if self.IsEnabled and not self:IsEnabled() then return end
            self._nnPressed = true
            Paint(true, true)
        end, postcall)
        btn:HookScript("OnMouseUp", function(self)
            self._nnPressed = false
            Paint(self._nnHovered and true or false, false)
        end, postcall)
        btn:HookScript("OnHide", function(self)
            self._nnHovered, self._nnPressed = false, false
            Paint(false)
        end, postcall)
        btn:HookScript("OnDisable", function(self)
            self._nnHovered, self._nnPressed = false, false
            self:SetAlpha(0.80)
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
