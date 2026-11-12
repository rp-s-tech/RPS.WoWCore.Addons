local Lib = LibStub("NobleNextLib-1.0")
local Theme = Lib.Theme

local PRESETS = {
    window = {
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 64, edgeSize = 20,
        insets = { left = 5, right = 5, top = 5, bottom = 5 },
        color = { 0.07, 0.08, 0.10, 0.96 },
        border = { 0.72, 0.60, 0.32, 0.98 },
    },
    miniWindow = {
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 64, edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
        color = { 0.07, 0.08, 0.11, 0.96 },
        border = { 0.78, 0.64, 0.28, 0.96 },
    },
    header = {
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 10,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
        color = { 0.12, 0.10, 0.07, 0.95 },
        border = { 0.68, 0.54, 0.22, 0.85 },
    },
    surface = {
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 10,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
        color = { 0.08, 0.09, 0.11, 0.94 },
        border = { 0.28, 0.25, 0.20, 0.85 },
    },
    section = {
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 8,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
        color = { 0.11, 0.12, 0.15, 0.90 },
        border = { 0.28, 0.25, 0.20, 0.85 },
    },
    card = {
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 8,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
        color = { 0.11, 0.12, 0.15, 0.90 },
        border = { 0.28, 0.25, 0.20, 0.85 },
    },
    input = {
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = false, tileSize = 0, edgeSize = 8,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
        color = { 0.05, 0.06, 0.08, 0.95 },
        border = { 0.45, 0.48, 0.55, 0.85 },
    },
    row = {
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 8, edgeSize = 8,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
        color = { 0.07, 0.08, 0.10, 0.84 },
        border = { 0.24, 0.24, 0.28, 0.55 },
    },
    rowSelected = {
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 8, edgeSize = 8,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
        color = { 0.22, 0.18, 0.08, 0.94 },
        border = { 0.95, 0.78, 0.22, 0.95 },
    },
    tab = {
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 8, edgeSize = 8,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
        color = { 0.08, 0.09, 0.12, 0.88 },
        border = { 0.28, 0.30, 0.36, 0.65 },
    },
    tabSelected = {
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 8, edgeSize = 8,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
        color = { 0.22, 0.19, 0.12, 0.90 },
        border = { 0.85, 0.71, 0.35, 1 },
    },
}

local palette = Theme.Palette
if palette then
    local backgrounds = {window="windowBg", miniWindow="windowBg", header="headerBg",
        surface="panelBg", section="panelBg", card="cardBg", input="inputBg",
        row="rowOddBg", rowSelected="rowSelectedBg", tab="panelBg", tabSelected="rowSelectedBg"}
    for preset, key in pairs(backgrounds) do
        PRESETS[preset].color = palette[key]
        PRESETS[preset].border = palette[preset == "window" and "borderOuter" or "borderDefault"]
    end
    PRESETS.tabSelected.border = palette.borderAccent
end

function Theme.SetSolid(texture, r, g, b, a)
    if texture.SetColorTexture then
        texture:SetColorTexture(r, g, b, a)
    elseif texture.SetTexture and texture.SetVertexColor then
        texture:SetTexture("Interface\\Buttons\\WHITE8X8")
        texture:SetVertexColor(r, g, b, a)
    end
end

function Theme.Apply(frame, presetName)
    if not frame or not frame.SetBackdrop then
        return frame
    end
    local preset = PRESETS[presetName or "surface"] or PRESETS.surface
    frame:SetBackdrop({
        bgFile = preset.bgFile,
        edgeFile = preset.edgeFile,
        tile = preset.tile,
        tileSize = preset.tileSize,
        edgeSize = preset.edgeSize,
        insets = preset.insets,
    })
    frame:SetBackdropColor(unpack(preset.color))
    frame:SetBackdropBorderColor(unpack(preset.border))
    local lit = presetName == "section" or presetName == "card"
    if lit and not frame._nnTopLight and frame.CreateTexture then
        local line = frame:CreateTexture(nil, "BORDER")
        line:SetPoint("TOPLEFT", frame, "TOPLEFT", 3, -3)
        line:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -3, -3)
        line:SetHeight(1)
        Theme.SetSolid(line, 1, 0.9, 0.6, 0.08)
        frame._nnTopLight = line
    end
    if frame._nnTopLight and frame._nnTopLight.SetShown then frame._nnTopLight:SetShown(lit) end
    local ornamented = lit or presetName == "window" or presetName == "miniWindow"
    if ornamented and not frame._nnInnerBevel and frame.CreateTexture then
        local lines = {}
        for _, side in ipairs({"TOP", "BOTTOM", "LEFT", "RIGHT"}) do
            local line = frame:CreateTexture(nil, "BORDER")
            if side == "TOP" or side == "BOTTOM" then
                local y = side == "TOP" and -4 or 4
                line:SetPoint(side.."LEFT", frame, side.."LEFT", 4, y)
                line:SetPoint(side.."RIGHT", frame, side.."RIGHT", -4, y)
                line:SetHeight(1)
            else
                local x = side == "LEFT" and 4 or -4
                line:SetPoint("TOP"..side, frame, "TOP"..side, x, -4)
                line:SetPoint("BOTTOM"..side, frame, "BOTTOM"..side, x, 4)
                line:SetWidth(1)
            end
            Theme.SetSolid(line, 0.55, 0.43, 0.24, 0.22)
            lines[#lines+1] = line
        end
        for _, corner in ipairs({"TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT"}) do
            local x = corner:find("LEFT") and 4 or -4
            local y = corner:find("TOP") and -4 or 4
            for _, horizontal in ipairs({true, false}) do
                local line = frame:CreateTexture(nil, "BORDER")
                line:SetPoint(corner, frame, corner, x, y)
                line:SetSize(horizontal and 6 or 1, horizontal and 1 or 6)
                Theme.SetSolid(line, 0.72, 0.56, 0.28, 0.65)
                lines[#lines+1] = line
            end
        end
        frame._nnInnerBevel = lines
    end
    for _, line in ipairs(frame._nnInnerBevel or {}) do
        if line.SetShown then line:SetShown(ornamented) end
    end
    return frame
end

--- Apply SharedUIPanelTemplates / Epsilon-style header & inner-shadow chrome when supported by client.
function Theme.DecorateWindow(frame, options)
    if not frame or not frame.CreateTexture then
        return
    end
    options = options or {}
    local headerH = options.headerHeight or 30
    local inset = options.inset or 4

    local titleBg = frame.CreateTexture and frame:CreateTexture(nil, "BACKGROUND")
    if titleBg then
        if titleBg.SetPoint then
            titleBg:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -inset)
            titleBg:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -inset, -inset)
        end
        if titleBg.SetHeight then titleBg:SetHeight(headerH) end
        if titleBg.SetColorTexture then
            titleBg:SetColorTexture(0.16, 0.14, 0.12, 0.94)
            if titleBg.SetGradient and CreateColor then
                titleBg:SetColorTexture(1, 1, 1)
                titleBg:SetGradient("VERTICAL", CreateColor(0.08, 0.065, 0.055, 0.95), CreateColor(0.23, 0.17, 0.10, 0.95))
            end
        end
        frame.TitleBg = titleBg
    end

    local streak = frame.CreateTexture and frame:CreateTexture(nil, "BORDER")
    if streak then
        if streak.SetAtlas then
            pcall(streak.SetAtlas, streak, "_GM_BehaviorMessage_Top_InnerShadow", false)
        end
        if streak.SetPoint then
            streak:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -(inset + headerH))
            streak:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -inset, -(inset + headerH))
        end
        if streak.SetHeight then streak:SetHeight(14) end
        if streak.SetAlpha then streak:SetAlpha(0.45) end
        frame.TopTileStreaks = streak
    end

    local headerLine = frame.CreateTexture and frame:CreateTexture(nil, "ARTWORK")
    if headerLine then
        if headerLine.SetPoint then
            headerLine:SetPoint("TOPLEFT", frame, "TOPLEFT", inset + 2, -(inset + headerH))
            headerLine:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -(inset + 2), -(inset + headerH))
        end
        if headerLine.SetHeight then headerLine:SetHeight(1) end
        if headerLine.SetColorTexture then
            headerLine:SetColorTexture(0.85, 0.68, 0.24, 0.55)
        end
        frame.HeaderDivider = headerLine
    end
end

Theme.ApplyBackdrop = Theme.Apply

function Theme.MarkStatus(label, level)
    if not label or not label.GetParent then return end
    local mark = label._nnStatusMark
    if not mark then
        mark = label:GetParent():CreateTexture(nil, "OVERLAY")
        mark:SetSize(5, 5)
        mark:SetPoint("RIGHT", label, "LEFT", -5, 0)
        if mark.SetRotation then mark:SetRotation(math.pi / 4) end
        label._nnStatusMark = mark
    end
    local colors = {success={0.45, 0.75, 0.38}, warning={0.94, 0.72, 0.25},
        error={0.78, 0.24, 0.20}, info={0.70, 0.56, 0.34}}
    local color = colors[level] or colors.info
    Theme.SetSolid(mark, color[1], color[2], color[3], 1)
end
