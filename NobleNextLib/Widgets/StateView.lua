local Lib = LibStub("NobleNextLib-1.0")
local Theme = Lib.Theme
local StateView = Lib.StateView

local LEVEL_COLORS = {
    idle = { 0.70, 0.70, 0.70 },
    loading = { 0.85, 0.85, 0.55 },
    empty = { 0.68, 0.71, 0.75 },
    success = { 0.40, 0.85, 0.45 },
    warning = { 1.00, 0.70, 0.25 },
    error = { 1.00, 0.40, 0.35 },
    info = { 0.55, 0.75, 0.95 },
}

function StateView.Create(parent, options)
    options = options or {}
    local frame = CreateFrame("Frame", options.name, parent)
    local expanded = options.title or options.icon
    frame:SetSize(options.width or 200, options.height or (expanded and 144 or 40))
    local text = frame:CreateFontString(nil, "OVERLAY", Theme.FONT.highlightSmall)
    if expanded then
        local icon = frame:CreateTexture(nil, "ARTWORK")
        icon:SetTexture(options.icon or "Interface\\Icons\\INV_Misc_Map02")
        icon:SetSize(48, 48)
        icon:SetAlpha(0.35)
        icon:SetPoint("BOTTOM", frame, "CENTER", 0, 9)
        frame.Icon = icon
        local title = frame:CreateFontString(nil, "OVERLAY", Theme.FONT.title)
        title:SetPoint("TOPLEFT", frame, "LEFT", 8, 3)
        title:SetPoint("TOPRIGHT", frame, "RIGHT", -8, 3)
        title:SetJustifyH("CENTER")
        local gold = Theme.COLORS.goldRaw
        title:SetTextColor(gold.r, gold.g, gold.b)
        title:SetText(options.title or "")
        frame.Title = title
        text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -5)
        text:SetPoint("TOPRIGHT", title, "BOTTOMRIGHT", 0, -5)
        text:SetJustifyH("CENTER")
        if options.onAction and options.actionText then
            local action = Lib.Widgets.CreateButton(frame, {
                text = options.actionText, width = options.actionWidth or 130, onClick = options.onAction,
            })
            action:SetPoint("TOP", text, "BOTTOM", 0, -7)
            frame.Action = action
        end
    else
        text:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, -4)
        text:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -4, 4)
        text:SetJustifyH(options.justifyH or "LEFT")
        text:SetJustifyV(options.justifyV or "MIDDLE")
    end
    frame.Text = text

    function frame:SetState(level, message, title)
        self.level = level or "idle"
        local color = LEVEL_COLORS[self.level] or LEVEL_COLORS.idle
        self.Text:SetTextColor(color[1], color[2], color[3], 1)
        self.Text:SetText(message or "")
        if self.Title then self.Title:SetText(title or options.title or "") end
        self:Show()
    end

    function frame:Clear()
        self:SetState("idle", "", "")
        if expanded then self:Hide() end
    end

    frame:SetState(options.level or (expanded and "empty" or "idle"), options.text)
    return frame
end

Lib.Widgets.CreateStateView = StateView.Create
