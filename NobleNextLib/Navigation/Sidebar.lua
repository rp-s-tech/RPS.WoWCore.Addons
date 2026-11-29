local Lib = LibStub("NobleNextLib-1.0")
local Theme = Lib.Theme
local Navigation = Lib.Navigation
local SafeString = Lib.Runtime.Util.SafeString

local ROW_HEIGHT = 40
local ROW_GAP = 8

-- Row feedback mirrors button feedback: warmer fill, lit gold rim and a faint
-- top glow so an unselected entry clearly responds before it is clicked.
local ROW_REST_FILL = {0.12, 0.098, 0.082, 0.93}
local ROW_REST_BORDER = {0.34, 0.26, 0.17, 0.85}
local ROW_HOVER_FILL = {0.22, 0.175, 0.120, 0.72}
local ROW_HOVER_BORDER = {1, 0.85, 0.46, 1}
local ROW_PRESSED_FILL = {0.17, 0.135, 0.095, 0.92}
local ROW_PRESSED_BORDER = {0.92, 0.76, 0.40, 1}
local ROW_SELECTED_FILL = {0.28, 0.210, 0.115, 0.85}
local ROW_SELECTED_BORDER = {0.88, 0.71, 0.31, 1}
local ROW_SELECTED_HOVER_FILL = {0.35, 0.275, 0.155, 0.95}
local ROW_SELECTED_HOVER_BORDER = {1, 0.86, 0.48, 1}
local ROW_SELECTED_PRESSED_FILL = {0.24, 0.18, 0.10, 0.92}
local ROW_GLOW = {1, 0.93, 0.72, 0.28}

local function PaletteColor(key, fallback)
    local palette = Theme.Palette
    return (palette and palette[key]) or fallback
end

local function PaintRow(btn, hover, pressed)
    if not btn or not btn.SetBackdropColor then return end
    local selected = btn._nnSelected
    hover, pressed = hover and true or false, pressed and true or false
    local fill, border
    if selected then
        if pressed then
            fill, border = ROW_SELECTED_PRESSED_FILL, ROW_PRESSED_BORDER
        elseif hover then
            fill, border = ROW_SELECTED_HOVER_FILL, ROW_SELECTED_HOVER_BORDER
        else
            fill = PaletteColor("rowSelectedBg", ROW_SELECTED_FILL)
            border = PaletteColor("borderAccent", ROW_SELECTED_BORDER)
        end
    elseif pressed then
        fill, border = ROW_PRESSED_FILL, ROW_PRESSED_BORDER
    elseif hover then
        fill = PaletteColor("rowHoverBg", ROW_HOVER_FILL)
        border = ROW_HOVER_BORDER
    else
        fill = PaletteColor("panelBg", ROW_REST_FILL)
        border = PaletteColor("borderDefault", ROW_REST_BORDER)
    end
    btn:SetBackdropColor(fill[1], fill[2], fill[3], fill[4] or 1)
    btn:SetBackdropBorderColor(border[1], border[2], border[3], border[4] or 1)
    local indicator = btn.Indicator
    if indicator then
        local show = selected or (hover and not pressed)
        if indicator.SetShown then indicator:SetShown(show)
        elseif show then indicator:Show() else indicator:Hide() end
        if indicator.SetAlpha then
            indicator:SetAlpha(selected and 1 or ((hover and not pressed) and 0.6 or 1))
        end
    end
    local glow = btn.HoverGlow
    if glow and not btn.SetHighlightTexture then
        if hover and not pressed then glow:Show() else glow:Hide() end
    end
    local fs = btn.GetFontString and btn:GetFontString()
    if fs and fs.SetTextColor then
        if pressed then fs:SetTextColor(0.88, 0.78, 0.58)
        elseif hover then fs:SetTextColor(1, 0.96, 0.84)
        elseif selected then fs:SetTextColor(1, 0.9, 0.7)
        else fs:SetTextColor(0.76, 0.69, 0.58) end
    end
end

local function CreateSidebarButton(parent, item)
    local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
    btn:SetSize((parent:GetWidth() or 140) - 12, ROW_HEIGHT)
    btn:EnableMouse(true)
    btn:RegisterForClicks("LeftButtonUp")
    Theme.Apply(btn, "tab")

    local icon = btn:CreateTexture(nil, "ARTWORK")
    local fallback = "Interface\\Icons\\INV_Misc_Map02"
    if icon:SetTexture(item.icon or fallback) == false then icon:SetTexture(fallback) end
    if icon.SetTexCoord then icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
    icon:SetSize(22, 22)
    icon:SetPoint("LEFT", btn, "LEFT", 10, 0)
    btn.Icon = icon
    for _, side in ipairs({"TOP", "BOTTOM", "LEFT", "RIGHT"}) do
        local rim = btn:CreateTexture(nil, "OVERLAY")
        if side == "TOP" or side == "BOTTOM" then
            rim:SetPoint(side.."LEFT", icon, side.."LEFT", -1, side == "TOP" and 1 or -1)
            rim:SetPoint(side.."RIGHT", icon, side.."RIGHT", 1, side == "TOP" and 1 or -1)
            rim:SetHeight(1)
        else
            rim:SetPoint("TOP"..side, icon, "TOP"..side, side == "LEFT" and -1 or 1, 1)
            rim:SetPoint("BOTTOM"..side, icon, "BOTTOM"..side, side == "LEFT" and -1 or 1, -1)
            rim:SetWidth(1)
        end
        if Theme.SetSolid then Theme.SetSolid(rim, 0.48, 0.38, 0.24, 0.90) end
    end

    local indicator = btn:CreateTexture(nil, "ARTWORK")
    indicator:SetPoint("TOPLEFT", btn, "TOPLEFT", 2, -2)
    indicator:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 2, 2)
    indicator:SetWidth(3)
    if Theme.SetSolid then Theme.SetSolid(indicator, 0.95, 0.78, 0.32, 1) end
    indicator:Hide()
    btn.Indicator = indicator

    local hoverGlow = btn:CreateTexture(nil, "HIGHLIGHT")
    if hoverGlow.SetPoint then
        hoverGlow:SetPoint("TOPLEFT", btn, "TOPLEFT", 1, -1)
        hoverGlow:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1, 1)
    end
    if Theme.SetSolid then
        Theme.SetSolid(hoverGlow, 1, 0.90, 0.62, 0.10)
    elseif hoverGlow.SetColorTexture then
        hoverGlow:SetColorTexture(1, 0.90, 0.62, 0.10)
    end
    if hoverGlow.SetBlendMode then hoverGlow:SetBlendMode("ADD") end
    if btn.SetHighlightTexture then btn:SetHighlightTexture(hoverGlow, "ADD") end
    btn.HoverGlow = hoverGlow
    btn._nnHovered, btn._nnPressed, btn._nnSelected = false, false, false

    -- BackdropTemplate Button has no default FontString; create one explicitly.
    local fs = btn:CreateFontString(nil, "OVERLAY", Theme.FONT.normal)
    btn:SetFontString(fs)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(false)
    fs:ClearAllPoints()
    fs:SetPoint("LEFT", btn, "LEFT", 38, 0)
    fs:SetPoint("RIGHT", btn, "RIGHT", -4, 0)
    btn:SetText(SafeString(item.title, SafeString(item.label, SafeString(item.id, "?"))))

    btn.itemId = item.id
    btn.item = item
    return btn
end

local function ApplySelected(btn, selected)
    btn._nnSelected = selected and true or false
    btn.Indicator:SetShown(btn._nnSelected)
    if selected then
        Theme.Apply(btn, "tabSelected")
        local fs = btn:GetFontString()
        if fs then fs:SetTextColor(1, 0.9, 0.7) end
    else
        Theme.Apply(btn, "tab")
        local fs = btn:GetFontString()
        if fs then fs:SetTextColor(0.76, 0.69, 0.58) end
    end
    -- A selection change may land under the cursor; keep the hover feedback.
    if btn._nnHovered or btn._nnPressed then PaintRow(btn, btn._nnHovered, btn._nnPressed) end
end

--- Create a fixed-width scrollable sidebar.
--- options: { width=180, onSelect=fn(id, item), items=? }
function Navigation.CreateSidebar(parent, options)
    options = options or {}
    local width = options.width or Theme.PAD.sidebarWidth or 180

    local root = CreateFrame("Frame", options.name, parent, "BackdropTemplate")
    root:SetWidth(width)
    Theme.Apply(root, "surface")

    local scroll = Lib.Scroll.CreateFrame(root)
    scroll:SetPoint("TOPLEFT", root, "TOPLEFT", 4, -6)
    scroll:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -20, 10)

    local child = CreateFrame("Frame", nil, scroll)
    child:SetWidth(math.max(1, width - 24))
    child:SetHeight(1)
    scroll:SetScrollChild(child)

    root.Scroll = scroll
    root.Child = child
    root.buttons = {}
    root.headers = {}
    root.items = {}
    root.selectedId = nil
    root.onSelect = options.onSelect
    root.onSecondarySelect = options.onSecondarySelect

    local function Relayout()
        for _, hdr in ipairs(root.headers) do
            hdr:Hide()
            hdr.rule:Hide()
        end
        local headerIdx = 0
        local y = -4
        local lastGroup
        for _, btn in ipairs(root.buttons) do
            local item = btn.item
            if item.group and item.group ~= lastGroup and item.groupLabel then
                headerIdx = headerIdx + 1
                local hdr = root.headers[headerIdx]
                if not hdr then
                    hdr = child:CreateFontString(nil, "OVERLAY", Theme.FONT.normal)
                    if hdr.SetJustifyH then hdr:SetJustifyH("LEFT") end
                    if hdr.SetTextColor then hdr:SetTextColor(0.75, 0.65, 0.45) end
                    local rule = child:CreateTexture(nil, "ARTWORK")
                    rule:SetPoint("LEFT", hdr, "RIGHT", 8, 0)
                    rule:SetPoint("RIGHT", child, "RIGHT", -8, 0)
                    rule:SetHeight(1)
                    if Theme.SetSolid then Theme.SetSolid(rule, 0.52, 0.43, 0.29, 0.50) end
                    hdr.rule = rule
                    root.headers[headerIdx] = hdr
                end
                hdr:ClearAllPoints()
                hdr:SetPoint("TOPLEFT", child, "TOPLEFT", 8, y - 2)
                hdr:SetText(SafeString(item.groupLabel))
                hdr:Show()
                hdr.rule:Show()
                y = y - 18
                lastGroup = item.group
            end
            btn:ClearAllPoints()
            btn:SetPoint("TOPLEFT", child, "TOPLEFT", 4, y)
            btn:SetWidth(math.max(1, child:GetWidth() - 8))
            y = y - (ROW_HEIGHT + ROW_GAP)
        end
        child:SetHeight(math.max(1, -y - ROW_GAP + 12))
    end

    local function UpdateSelection()
        for _, btn in ipairs(root.buttons) do
            ApplySelected(btn, btn.itemId == root.selectedId)
        end
    end

    local function ScrollButtonIntoView(btn)
        if not btn then
            return
        end
        local point, _, _, _, yOfs = btn:GetPoint(1)
        if not point or yOfs == nil then
            return
        end
        local top = -yOfs
        local cur = scroll:GetVerticalScroll() or 0
        local viewH = scroll:GetHeight() or 0
        if viewH <= 0 then
            return
        end
        if top < cur then
            scroll:SetVerticalScroll(math.max(0, top - 8))
        elseif top + ROW_HEIGHT > cur + viewH then
            scroll:SetVerticalScroll(math.max(0, top + ROW_HEIGHT - viewH + 8))
        end
    end

    function root:SetItems(items)
        for _, btn in ipairs(self.buttons) do
            btn:Hide()
            btn:SetParent(nil)
        end
        wipe(self.buttons)
        self.items = items or {}

        for _, item in ipairs(self.items) do
            local btn = CreateSidebarButton(child, item)
            -- Use the same native bar controller over a button as over its bar.
            btn:EnableMouseWheel(true)
            btn:SetScript("OnMouseWheel", function(_, delta)
                Lib.Scroll.HandleMouseWheel(scroll, delta)
            end)
            btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            btn:SetScript("OnClick", function(selfBtn, mouseButton)
                if mouseButton == "RightButton" and root.onSecondarySelect then
                    root.onSecondarySelect(selfBtn.itemId, item)
                    return
                end
                root:Select(selfBtn.itemId)
            end)
            btn:SetScript("OnEnter", function(selfBtn)
                GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
                GameTooltip:AddLine(SafeString(item.title, SafeString(item.id)), 1, 0.82, 0)
                local tooltip, slash = SafeString(item.tooltip), SafeString(item.slash)
                if tooltip ~= "" then
                    GameTooltip:AddLine(tooltip, 0.8, 0.8, 0.8, true)
                end
                if slash ~= "" then
                    GameTooltip:AddLine(slash, 0.55, 0.75, 0.95)
                end
                GameTooltip:Show()
                if not selfBtn.IsEnabled or selfBtn:IsEnabled() then
                    selfBtn._nnHovered = true
                    PaintRow(selfBtn, true, false)
                end
            end)
            btn:SetScript("OnLeave", function(selfBtn)
                GameTooltip:Hide()
                selfBtn._nnHovered, selfBtn._nnPressed = false, false
                PaintRow(selfBtn, false, false)
            end)
            btn:SetScript("OnMouseDown", function(selfBtn, mouseButton)
                if mouseButton ~= "LeftButton" then return end
                if selfBtn.IsEnabled and not selfBtn:IsEnabled() then return end
                selfBtn._nnPressed = true
                PaintRow(selfBtn, true, true)
            end)
            btn:SetScript("OnMouseUp", function(selfBtn)
                selfBtn._nnPressed = false
                PaintRow(selfBtn, selfBtn._nnHovered and true or false, false)
            end)
            btn:SetScript("OnHide", function(selfBtn)
                selfBtn._nnHovered, selfBtn._nnPressed = false, false
                PaintRow(selfBtn, false, false)
            end)
            table.insert(self.buttons, btn)
        end
        Relayout()
        UpdateSelection()
    end

    function root:Select(id, silent)
        self.selectedId = id
        UpdateSelection()

        local selectedBtn
        for _, btn in ipairs(self.buttons) do
            if btn.itemId == id then
                selectedBtn = btn
                break
            end
        end
        -- Scroll is best-effort and must never block module switch.
        pcall(ScrollButtonIntoView, selectedBtn)

        if not silent and self.onSelect then
            local item
            for _, it in ipairs(self.items) do
                if it.id == id then
                    item = it
                    break
                end
            end
            self.onSelect(id, item)
        end
    end

    function root:AddOrUpdateItem(item)
        local found
        for i, it in ipairs(self.items) do
            if it.id == item.id then
                self.items[i] = item
                found = true
                break
            end
        end
        if not found then
            table.insert(self.items, item)
        end
        table.sort(self.items, function(a, b)
            local ga = a.groupOrder or 50
            local gb = b.groupOrder or 50
            if ga ~= gb then return ga < gb end
            local oa = a.order or 500
            local ob = b.order or 500
            if oa ~= ob then return oa < ob end
            return tostring(a.id) < tostring(b.id)
        end)
        self:SetItems(self.items)
    end

    if options.items then
        root:SetItems(options.items)
    end
    root:HookScript("OnSizeChanged", function(_, w)
        child:SetWidth(math.max(1, w - 24))
        Relayout()
    end)

    return root
end
