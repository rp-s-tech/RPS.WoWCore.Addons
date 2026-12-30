-- A non-interactive cursor label. The native Housing editor already owns
-- its own hover tooltip. Never replace that tooltip or another addon's.
local _, ns = ...
local marker, badge, label, shown

local function create()
    marker = CreateFrame("Frame", nil, UIParent)
    marker:SetFrameStrata("TOOLTIP")
    marker:EnableMouse(false)
    marker:SetSize(42, 42)
    badge = CreateFrame("Frame", nil, marker)
    badge:EnableMouse(false)
    badge:SetClampedToScreen(true)
    badge:SetPoint("TOPLEFT", marker, "CENTER", 18, -18)
    -- This hit marker is also visible with hardware cursors and on WMO
    -- surfaces where the client may omit the inspection outline.
    local glow = marker:CreateTexture(nil, "BACKGROUND")
    glow:SetTexture("Interface\\Buttons\\IconBorder-GlowRing")
    glow:SetBlendMode("ADD")
    glow:SetVertexColor(1, .77, .23, .95)
    glow:SetAllPoints()
    local border = badge:CreateTexture(nil, "BACKGROUND")
    border:SetAllPoints()
    border:SetColorTexture(.83, .62, .23, .95)
    local fill = badge:CreateTexture(nil, "BORDER")
    fill:SetPoint("TOPLEFT", 1, -1)
    fill:SetPoint("BOTTOMRIGHT", -1, 1)
    fill:SetColorTexture(.055, .043, .033, .98)
    local icon = badge:CreateTexture(nil, "ARTWORK")
    icon:SetSize(18, 18)
    icon:SetPoint("LEFT", 5, 0)
    icon:SetTexture("Interface\\WorldMap\\GEAR_64GREY")
    icon:SetVertexColor(1, .84, .44)
    label = badge:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", 29, 0)
end

function ns.ShowWorldHover(id, editing)
    if not id then
        if shown then marker:Hide() end
        shown = nil
        return
    end
    if not badge then create() end
    if shown ~= id then
        shown = id
        local spawn = id:match("^go:(%d+)$")
        label:SetText("ПКМ   |cffffffff" .. (spawn and "GO " .. spawn or "Декор " .. id) .. "|r")
        badge:SetSize(label:GetStringWidth() + 40, 28)
        marker:Show()
    end
    badge:SetShown(not editing)
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    marker:ClearAllPoints()
    marker:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / scale, y / scale)
end
