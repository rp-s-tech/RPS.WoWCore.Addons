local Lib = LibStub("NobleNextLib-1.0")
local ns = Lib.Runtime
local LAUNCHER_SIZE = 36
local BASE_SIZE, PAD, EDGE = 44, 8, 8
local COLUMN_GAP, ANCHOR_GAP, LABEL_MAX = 24, 14, 204
local MIN_ROW_WIDTH, MAX_COLUMNS = 204, 3

-- The logo already includes a high-resolution ring and transparent corners.
-- Render it whole; the legacy minimap border becomes pixelated at larger scales.
function ns.CreateLauncherIcon(parent, texture, isLogo, size)
    size = size or LAUNCHER_SIZE
    local scale = size / LAUNCHER_SIZE
    if isLogo then
        local icon = parent:CreateTexture(nil, "ARTWORK")
        icon:SetSize(28 * scale, 28 * scale)
        icon:SetPoint("CENTER")
        -- Prepared at 128px with antialiased edges and explicit 8-bit alpha.
        -- A distinct path also avoids reusing the legacy BLP texture cache.
        icon:SetTexture("Interface\\AddOns\\NobleNext\\Assets\\LogoLauncher.tga", "CLAMP", "CLAMP", "LINEAR")
        icon:SetSnapToPixelGrid(false)
        icon:SetTexelSnappingBias(0)
        return icon
    end
    local background = parent:CreateTexture(nil, "BACKGROUND")
    background:SetTexture(136467)
    background:SetSize(28 * scale, 28 * scale)
    background:SetPoint("CENTER")
    local icon = parent:CreateTexture(nil, "ARTWORK")
    local iconSize = 25 * scale
    icon:SetSize(iconSize, iconSize)
    icon:SetPoint("CENTER")
    icon:SetTexture(texture)
    local mask = parent:CreateMaskTexture()
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(icon)
    icon:AddMaskTexture(mask)
    local border = parent:CreateTexture(nil, "OVERLAY")
    border:SetTexture(136430)
    border:SetSize(50 * size / 31, 50 * size / 31)
    border:SetPoint("TOPLEFT")
    return icon
end

local function isInside(focus, frame)
    while focus do
        if focus == frame then return true end
        focus = focus.GetParent and focus:GetParent()
    end
    return false
end

local function paintRow(row, hovered)
    local r, g, b = 0.12, 0.098, 0.082
    if hovered then r, g, b = 0.28, 0.21, 0.115 end
    if CreateColor and row.Background.SetGradient then
        row.Background:SetColorTexture(1, 1, 1, 0.92)
        row.Background:SetGradient("VERTICAL", CreateColor(r + 0.03, g + 0.03, b + 0.03, 0.92), CreateColor(r, g, b, 0.96))
    else
        row.Background:SetColorTexture(r, g, b, 0.92)
    end
end

-- World tools can expose a live state predicate (for example the world
-- settings aura). Missing APIs, stubs and throwing predicates all mean "off":
-- a state check must never break the bar.
local function actionActive(action)
    if type(action) ~= "table" or type(action.isActive) ~= "function" then return false end
    local ok, result = pcall(action.isActive)
    return ok and result == true
end

-- A gold border ring marks the active state without changing the icon artwork
-- or the row's existing hover/highlight textures. BackdropTemplate and the
-- tooltip border ship with the client, so the marker cannot silently vanish.
local function ensureActiveRing(row)
    if row.ActiveRing then return row.ActiveRing end
    local ring = CreateFrame("Frame", nil, row, "BackdropTemplate")
    ring:SetPoint("TOPLEFT", row.Circle, "TOPLEFT", -3, 3)
    ring:SetPoint("BOTTOMRIGHT", row.Circle, "BOTTOMRIGHT", 3, -3)
    ring:SetBackdrop({
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 10,
        insets = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    ring:SetBackdropBorderColor(1, 0.82, 0.28, 0.95)
    ring:Hide()
    row.ActiveRing = ring
    return ring
end

local function paintActive(row, active)
    if not row then return end
    row.active = active and true or false
    local ring = ensureActiveRing(row)
    if row.active then ring:Show() else ring:Hide() end
    if row.Label then
        if row.active then
            row.Label:SetTextColor(1, 0.86, 0.45)
        elseif row.action and row.action.enabled == false then
            row.Label:SetTextColor(0.5, 0.5, 0.5)
        else
            row.Label:SetTextColor(1, 1, 1)
        end
    end
end

function ns.CreateQuickFlyoutBar(anchor)
    local bar = CreateFrame("Frame", "NobleNextQuickFlyout", UIParent)
    bar:SetFrameStrata("DIALOG")
    bar:SetClampedToScreen(true)
    bar:SetClampRectInsets(-EDGE, EDGE, EDGE, -EDGE)
    bar:EnableMouse(true)
    bar:Hide()
    bar.rows = {}
    tinsert(UISpecialFrames, "NobleNextQuickFlyout")

    local scroll = Lib.Scroll.CreateFrame(bar)
    local content = CreateFrame("Frame", nil, scroll)
    scroll:SetScrollChild(content)
    bar.Scroll, bar.Content = scroll, content
    bar.overflow = false
    -- This owner knows the final grid extent. Native Update otherwise restores
    -- visibility from a stale range while the scroll child's anchors settle.
    -- The native bar explicitly supports owner-managed visibility in this mode.
    if scroll.ScrollBar and scroll.ScrollBar.SetHideIfUnscrollable then
        scroll.ScrollBar:SetHideIfUnscrollable(false)
    end
    local function updateScrollVisibility()
        if scroll.ScrollBar then scroll.ScrollBar:SetShown(bar.overflow) end
    end
    scroll:HookScript("OnScrollRangeChanged", updateScrollVisibility)
    scroll:HookScript("OnSizeChanged", updateScrollVisibility)
    local function onMouseWheel(_, delta)
        if bar.overflow then Lib.Scroll.HandleMouseWheel(scroll, delta) end
    end
    scroll:SetScript("OnMouseWheel", onMouseWheel)
    updateScrollVisibility()
    local measure = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    measure:Hide()

    local animation = bar:CreateAnimationGroup()
    animation:SetToFinalAlpha(true)
    local fade = animation:CreateAnimation("Alpha")
    fade:SetFromAlpha(0)
    fade:SetToAlpha(1)
    fade:SetDuration(0.12)
    bar:SetScript("OnHide", function()
        animation:Stop()
        bar:SetAlpha(1)
        GameTooltip:Hide()
    end)
    bar:RegisterEvent("GLOBAL_MOUSE_DOWN")
    bar:SetScript("OnEvent", function()
        if not bar:IsShown() or ns.MinimapLauncher:IsEditMode() then return end
        for _, focus in ipairs(GetMouseFoci()) do
            if isInside(focus, bar) or isInside(focus, anchor) then return end
        end
        bar:Hide()
    end)

    local function acquire(index)
        if bar.rows[index] then return bar.rows[index] end
        local row = CreateFrame("Button", nil, content)
        row:SetHeight(BASE_SIZE)
        row:RegisterForClicks("LeftButtonUp")
        row:SetMotionScriptsWhileDisabled(true)
        row:EnableMouseWheel(true)
        row:SetScript("OnMouseWheel", onMouseWheel)
        row.Circle = CreateFrame("Frame", nil, row)
        row.Circle:SetSize(BASE_SIZE, BASE_SIZE)
        row.Icon = ns.CreateLauncherIcon(row.Circle, "Interface\\Icons\\INV_Misc_QuestionMark", false, BASE_SIZE)
        row.Label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
        row.Label:SetWordWrap(false)
        row.Label:SetShadowColor(0, 0, 0, 1)
        row.Label:SetShadowOffset(1, -1)
        row.Background = row:CreateTexture(nil, "BACKGROUND")
        paintRow(row, false)
        row.Background:SetHeight(24)
        row.Top = row:CreateTexture(nil, "BORDER")
        row.Bottom = row:CreateTexture(nil, "BORDER")
        for _, line in ipairs({row.Top, row.Bottom}) do
            line:SetColorTexture(0.55, 0.45, 0.25, 0.70)
            line:SetHeight(1)
        end
        row.Top:SetPoint("TOPLEFT", row.Background)
        row.Top:SetPoint("TOPRIGHT", row.Background)
        row.Bottom:SetPoint("BOTTOMLEFT", row.Background)
        row.Bottom:SetPoint("BOTTOMRIGHT", row.Background)
        row.Separator = row:CreateTexture(nil, "BORDER")
        row.Separator:SetColorTexture(0.85, 0.71, 0.35, 0.65)
        row.Separator:SetHeight(1)
        row.Separator:Hide()
        row:SetScript("OnEnter", function(self)
            paintRow(self, true)
            self.Circle:SetScale((self.iconScale or 1) * 1.08)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText(self.action.title)
            if self.action.disabledReason then GameTooltip:AddLine(self.action.disabledReason, 0.8, 0.8, 0.8, true) end
            if self.active then GameTooltip:AddLine("Режим активен", 0.94, 0.82, 0.48, true) end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function(self)
            paintRow(self, false)
            self.Circle:SetScale(self.iconScale or 1)
            GameTooltip:Hide()
        end)
        row:SetScript("OnClick", function(self)
            if ns.MinimapLauncher:IsEditMode() then ns.MinimapLauncher:OpenSettings(); return end
            local id = self.action.id
            -- The registry rechecks current access and availability on click.
            if ns.ExecuteQuickAction(id) then bar:Hide() end
        end)
        bar.rows[index] = row
        return row
    end

    local function showEditSelection(editing)
        if not editing then
            if bar.EditSelection then bar.EditSelection:Hide() end
            return
        end
        if not bar.EditSelection then
            local selection = CreateFrame("Frame", nil, bar, "EditModeSystemSelectionTemplate")
            bar.EditSelection = selection
            selection:SetAllPoints(bar)
            selection:SetFrameLevel(1010)
            selection:SetSystem({GetSystemName=function() return "NobleNext — быстрые действия" end})
            selection:SetScript("OnMouseDown", function(_, button)
                if button == "LeftButton" and ns.MinimapLauncher:OpenSettings() then selection:ShowSelected() end
            end)
            selection:SetScript("OnDragStart", function() end)
            selection:SetScript("OnDragStop", function() end)
            selection:EnableMouseWheel(true)
            selection:SetScript("OnMouseWheel", onMouseWheel)
        end
        bar.EditSelection:ShowHighlighted()
    end

    function bar:Rebuild()
        local launcher = ns.MinimapLauncher
        local size = launcher.db.actionSize
        local step = size + launcher.db.actionGap
        if scroll.SetPanExtent then scroll:SetPanExtent(step) end
        self:SetFrameStrata(launcher:IsEditMode() and "MEDIUM" or "DIALOG")
        self:SetFrameLevel(launcher:IsEditMode() and 1001 or 1)
        showEditSelection(launcher:IsEditMode())
        local actions = ns.GetVisibleQuickActions()
        for _, row in ipairs(self.rows) do row:Hide() end
        if #actions == 0 then self:Hide(); return false, "empty" end
        local scale = anchor:GetEffectiveScale() / UIParent:GetEffectiveScale()
        local cx, cy = anchor:GetCenter()
        if not cx or not cy then return false end
        cx, cy = cx * scale, cy * scale
        local halfH = anchor:GetHeight() * scale / 2
        local screenW, screenH = UIParent:GetWidth(), UIParent:GetHeight()
        local inwardLeft = cx >= screenW / 2
        local sideSpace = math.min(screenW - EDGE * 2,
            inwardLeft and (cx + size / 2 - EDGE) or (screenW - cx + size / 2 - EDGE))
        local above, below = screenH - cy - halfH - ANCHOR_GAP - EDGE, cy - halfH - ANCHOR_GAP - EDGE
        local allHeight = (#actions - 1) * step + size + PAD * 2
        local up = allHeight > below and above > below
        local availableH = math.min(screenH - EDGE * 2, math.max(size + PAD * 2, up and above or below))
        local rowWidth = MIN_ROW_WIDTH
        for _, action in ipairs(actions) do
            measure:SetText(action.title)
            rowWidth = math.max(rowWidth, math.min(LABEL_MAX, measure:GetStringWidth()) + size + 16)
        end
        local maxRows = math.max(1, math.floor((availableH - PAD * 2 - size) / step) + 1)
        local columns = 1
        for candidate = 1, math.min(MAX_COLUMNS, #actions) do
            local needsScroll = math.ceil(#actions / candidate) > maxRows
            local neededWidth = candidate * MIN_ROW_WIDTH + (candidate - 1) * COLUMN_GAP
                + PAD * 2 + (needsScroll and 22 or 0)
            if neededWidth > sideSpace then break end
            columns = candidate
            if not needsScroll then break end
        end
        local rowsPerColumn = math.ceil(#actions / columns)
        local contentH = (rowsPerColumn - 1) * step + size
        local viewH = math.min(contentH, availableH - PAD * 2)
        local overflow = contentH > viewH + 0.5
        local scrollbarW = overflow and 22 or 0
        rowWidth = math.min(rowWidth, (sideSpace - PAD * 2 - scrollbarW - (columns - 1) * COLUMN_GAP) / columns)
        rowWidth = math.max(size + 12, rowWidth)
        local contentW = columns * rowWidth + (columns - 1) * COLUMN_GAP
        local width, height = contentW + PAD * 2 + scrollbarW, viewH + PAD * 2
        local x = inwardLeft and (cx + size / 2 + PAD + scrollbarW - width) or (cx - size / 2 - PAD)
        local y = up and (cy + halfH + ANCHOR_GAP) or (cy - halfH - ANCHOR_GAP - height)
        x = math.max(EDGE, math.min(screenW - width - EDGE, x))
        y = math.max(EDGE, math.min(screenH - height - EDGE, y))
        self:ClearAllPoints()
        self:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, y)
        self.overflow = overflow
        self:SetSize(width, height)
        scroll:ClearAllPoints()
        scroll:SetPoint("TOPLEFT", self, "TOPLEFT", PAD, -PAD)
        scroll:SetSize(contentW, viewH)
        content:SetSize(contentW, contentH)
        for i, action in ipairs(actions) do
            local row = acquire(i)
            row.action = action
            local col, index = math.floor((i - 1) / rowsPerColumn), (i - 1) % rowsPerColumn
            local colX = inwardLeft and (columns - 1 - col) or col
            local indexY = up and (rowsPerColumn - 1 - index) or index
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", content, "TOPLEFT", colX * (rowWidth + COLUMN_GAP), -indexY * step)
            row:SetSize(rowWidth, size)
            row.iconScale = size / BASE_SIZE
            row.Circle:SetScale(row.iconScale)
            paintRow(row, false)
            row.Separator:ClearAllPoints()
            row.Separator:SetPoint(up and "BOTTOMLEFT" or "TOPLEFT", row, up and "BOTTOMLEFT" or "TOPLEFT", 0, 0)
            row.Separator:SetPoint(up and "BOTTOMRIGHT" or "TOPRIGHT", row, up and "BOTTOMRIGHT" or "TOPRIGHT", 0, 0)
            local previous = actions[i - 1]
            row.Separator:SetShown(previous ~= nil and (previous.requiredLevel or 0) == 0 and (action.requiredLevel or 0) > 0)
            row.Background:SetHeight(math.floor(size * 24 / BASE_SIZE + 0.5))
            row.Circle:ClearAllPoints()
            row.Circle:SetPoint(inwardLeft and "RIGHT" or "LEFT")
            row.Label:ClearAllPoints()
            row.Background:ClearAllPoints()
            row.Label:SetWidth(math.max(1, math.min(LABEL_MAX, rowWidth - size - 16)))
            if inwardLeft then
                row.Label:SetPoint("RIGHT", row.Circle, "LEFT", -8, 0)
                row.Background:SetPoint("LEFT", row, "LEFT")
                row.Background:SetPoint("RIGHT", row.Circle, "CENTER")
            else
                row.Label:SetPoint("LEFT", row.Circle, "RIGHT", 8, 0)
                row.Background:SetPoint("LEFT", row.Circle, "CENTER")
                row.Background:SetPoint("RIGHT", row, "RIGHT")
            end
            row.Label:SetJustifyH(inwardLeft and "RIGHT" or "LEFT")
            row.Label:SetText(action.title)
            row.Icon:SetTexture(action.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            row.Icon:SetTexCoord(0, 1, 0, 1)
            row.Icon:SetSize(25 * BASE_SIZE / LAUNCHER_SIZE, 25 * BASE_SIZE / LAUNCHER_SIZE)
            local enabled = action.enabled ~= false
            row:SetEnabled(enabled)
            row.Icon:SetDesaturated(not enabled)
            if enabled then row.Label:SetTextColor(1, 1, 1) else row.Label:SetTextColor(0.5, 0.5, 0.5) end
            paintActive(row, actionActive(action))
            row:Show()
        end
        scroll:UpdateScrollChildRect()
        scroll:SetVerticalScroll(up and math.max(0, contentH - viewH) or 0)
        updateScrollVisibility()
        self.columns, self.growsUp, self.inwardLeft = columns, up, inwardLeft
        return true
    end
    function bar:Open()
        local ready, reason = self:Rebuild()
        if not ready then
            if reason == "empty" then
                GameTooltip:SetOwner(anchor, "ANCHOR_LEFT")
                GameTooltip:SetText("Быстрые действия не выбраны.")
                GameTooltip:AddLine("Shift + ПКМ — меню и настройки.", 0.85, 0.85, 0.85, true)
                GameTooltip:Show()
            end
            return false
        end
        self:Show()
        -- Refresh once visible too: a hidden scroll frame can still report its
        -- previous native range during the first layout pass.
        scroll:UpdateScrollChildRect()
        scroll:SetVerticalScroll(self.growsUp and math.max(0, content:GetHeight() - scroll:GetHeight()) or 0)
        updateScrollVisibility()
        animation:Stop()
        self:SetAlpha(1)
        animation:Play()
        return true
    end
    -- The aura layer (world settings mode) changes while the bar is open; the
    -- rows keep the action snapshot, so its predicate is re-evaluated in place.
    function bar:UpdateActiveStates()
        if not self:IsShown() then return end
        for _, row in ipairs(self.rows) do
            if row.action and row:IsShown() then paintActive(row, actionActive(row.action)) end
        end
    end
    local auraWatcher = CreateFrame("Frame", nil, bar)
    auraWatcher:RegisterEvent("UNIT_AURA")
    auraWatcher:SetScript("OnEvent", function(_, event, unit)
        if event == "UNIT_AURA" and (unit == "player" or unit == nil) then
            bar:UpdateActiveStates()
        end
    end)
    if ns.Subscribe then
        local function refresh()
            if ns.MinimapLauncher:IsEditMode() then ns.MinimapLauncher:RefreshPreview() else bar:Hide() end
        end
        ns.Subscribe("ACCESS_CHANGED", "NobleNextQuickFlyout", refresh)
        ns.Subscribe("QUICK_ACTIONS_CHANGED", "NobleNextQuickFlyout", refresh)
    end
    return bar
end
