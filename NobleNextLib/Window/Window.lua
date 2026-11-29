local Lib = LibStub("NobleNextLib-1.0")
local Theme = Lib.Theme
local Layout = Lib.Layout
local Resize = Lib.Resize
local Window = Lib.Window
local LOGO = "Interface\\AddOns\\NobleNext\\Assets\\LogoMip"
local responsiveWindows = setmetatable({}, {__mode="k"})

-- The Settings panel owns both window scales and presents them as 85%..150%
-- steppers sliders. Clamp here as well so stale SavedVariables (the old
-- 0.75..1.25 / 0.70..1.15 ranges) or extensions cannot request a scale the
-- panel cannot display, while 150% still reaches the frames.
local SCALE_MIN, SCALE_MAX = 0.85, 1.50

function Window.ClampScale(value, fallback)
    value = tonumber(value) or fallback
    if value ~= value then value = fallback end
    return math.max(SCALE_MIN, math.min(SCALE_MAX, value))
end

local function ScreenScale(frame)
    if frame.GetEffectiveScale and UIParent.GetEffectiveScale then
        return frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    end
    return frame.GetScale and frame:GetScale() or 1
end

-- GetLeft/GetTop use the frame's units, not UIParent's units.
local function AnchorTopLeft(frame, left, top)
    if not left or not top or not UIParent.GetLeft or not UIParent.GetTop then return end
    local scale = ScreenScale(frame)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT",
        left - (UIParent:GetLeft() or 0) / scale,
        top - (UIParent:GetTop() or 0) / scale)
end

function Window.GetPreferences()
    return Window.preferencesProvider and Window.preferencesProvider() or {}
end

function Window.GetDensity()
    local mode = Window.GetPreferences().densityMode or "auto"
    if mode ~= "auto" then return mode end
    local w, h = UIParent:GetWidth(), UIParent:GetHeight()
    if h < 768 or w < 1100 then return "compact" end
    return w >= 2200 and "spacious" or "standard"
end

function Window.ApplyResponsiveScale(frame, options, fitOnly)
    options = options or responsiveWindows[frame] or {}
    if not frame.SetScale or not UIParent then return end
    if frame._nnFitting then return end
    frame._nnFitting = true
    local prefs = Window.GetPreferences()
    if options.main and not fitOnly and not prefs.windowUserSized and frame.SetWidth then
        local mode = Window.GetDensity()
        frame:SetWidth(mode == "spacious" and 1060 or mode == "compact" and 900 or 960)
    end
    local w, h = frame:GetWidth(), frame:GetHeight()
    local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
    if w > 0 and h > 0 and sw > 24 and sh > 24 then
        local requested
        if options.mapper then
            requested = Window.ClampScale(prefs.miniWindowScale, 0.85)
        else
            requested = Window.ClampScale(prefs.mainWindowScale, 1)
        end
        local margin = Window.GetDensity() == "compact" and 0.92 or 1
        local scale = math.min(requested, (sw - 24) * margin / w, (sh - 24) * margin / h)
        local owner = options.owner
        local docked = owner and owner.dock and not owner.userMoved
        local oldScale = ScreenScale(frame)
        local left = frame.GetLeft and frame:GetLeft()
        local top = frame.GetTop and frame:GetTop()
        frame:SetScale(scale)
        if not docked and oldScale ~= ScreenScale(frame) and left and top then
            local ratio = oldScale / ScreenScale(frame)
            AnchorTopLeft(frame, left * ratio, top * ratio)
        end
        frame:SetClampedToScreen(true)
        if docked then
            owner:DockTo(owner.dock.anchor, owner.dock.side, owner.dock.x, owner.dock.y)
        elseif frame.GetLeft and frame.GetRight and frame.GetTop and frame.GetBottom then
            local left, right, top, bottom = frame:GetLeft(), frame:GetRight(), frame:GetTop(), frame:GetBottom()
            if left and right and top and bottom and
                (left * scale < 12 or right * scale > sw - 12 or bottom * scale < 12 or top * scale > sh - 12) then
                frame:ClearAllPoints()
                frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
            end
        end
    end
    if options.scaleButton then
        options.scaleButton:SetText(math.floor(Window.ClampScale(prefs.miniWindowScale, 0.85)*100+0.5).."%")
    end
    frame._nnFitting = nil
end

function Window.RefreshResponsive(resetPositions)
    for frame, options in pairs(responsiveWindows) do
        if resetPositions then
            frame:ClearAllPoints()
            frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
            if options.owner then options.owner.userMoved = false end
        end
        Window.ApplyResponsiveScale(frame, options)
    end
    -- All neighbours must have their final scale before choosing the docking side.
    for _, options in pairs(responsiveWindows) do
        local owner = options.owner
        if owner and owner.dock and not owner.userMoved then
            local dock = owner.dock
            owner:DockTo(dock.anchor, dock.side, dock.x, dock.y)
        end
    end
end

local function TrackResponsive(frame, options)
    responsiveWindows[frame] = options
    if frame.RegisterEvent and frame.HookScript then
        frame:RegisterEvent("DISPLAY_SIZE_CHANGED")
        frame:RegisterEvent("UI_SCALE_CHANGED")
        frame:HookScript("OnEvent", function(_, event)
            if event == "DISPLAY_SIZE_CHANGED" or event == "UI_SCALE_CHANGED" then Window.ApplyResponsiveScale(frame) end
        end)
        frame:HookScript("OnShow", function() Window.ApplyResponsiveScale(frame) end)
        frame:HookScript("OnSizeChanged", function() Window.ApplyResponsiveScale(frame, nil, true) end)
    end
end

--- Create a generic resizable window with optional sidebar slot.
--- options:
---   name, title, width, height, sidebarWidth, strata, resizable,
---   minWidth, minHeight, maxWidth, maxHeight, allowShrink,
---   onSizeChanged, onResizeStop
function Window.Create(options)
    options = options or {}
    local width = options.width or 820
    local height = options.height or 540
    local sidebarWidth = options.sidebarWidth
    local pad = Theme.PAD.shell
    local gap = Theme.PAD.gap

    local frame = CreateFrame("Frame", options.name, UIParent, "BackdropTemplate")
    frame:SetSize(width, height)
    frame:SetPoint("CENTER", 0, 0)
    frame:SetFrameStrata(options.strata or "HIGH")
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    -- Named frames participate in Blizzard layout cache; SavedVariables own position.
    if frame.SetDontSavePosition then
        frame:SetDontSavePosition(true)
    end
    if frame.SetUserPlaced then
        frame:SetUserPlaced(false)
    end
    frame:Hide()
    Theme.Apply(frame, "window")
    if Theme.DecorateWindow then
        Theme.DecorateWindow(frame, { headerHeight = 32, inset = 6 })
    end

    -- ESC closes via Blizzard CloseSpecialWindows when frame has a global name.
    if options.name and options.closeOnEscape ~= false then
        local already
        for i = 1, #UISpecialFrames do
            if UISpecialFrames[i] == options.name then
                already = true
                break
            end
        end
        if not already then
            tinsert(UISpecialFrames, options.name)
        end
    end

    local titleFS = frame:CreateFontString(nil, "OVERLAY", Theme.FONT.title)
    titleFS:SetText(options.title or "")
    local g = Theme.COLORS.goldRaw
    titleFS:SetTextColor(g.r, g.g, g.b)
    titleFS:SetPoint("TOP", frame, "TOP", 0, Theme.PAD.titleY)
    local titleGlow = frame:CreateTexture(nil, "BACKGROUND")
    titleGlow:SetSize(240, 24)
    titleGlow:SetPoint("CENTER", titleFS, "CENTER", 0, 0)
    if Theme.SetSolid then Theme.SetSolid(titleGlow, 0.85, 0.65, 0.25, 0.12) end
    if titleGlow.SetGradient and CreateColor then
        titleGlow:SetColorTexture(1, 1, 1)
        titleGlow:SetGradient("VERTICAL", CreateColor(0.85, 0.65, 0.25, 0), CreateColor(0.85, 0.65, 0.25, 0.16))
    end

    local logo = frame:CreateTexture(nil, "ARTWORK")
    logo:SetTexture(options.icon or LOGO)
    logo:SetSize(22, 22)
    logo:SetPoint("RIGHT", titleFS, "LEFT", -6, 0)

    local closeBtn = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    closeBtn:SetSize(24, 24)
    closeBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -6)
    closeBtn:SetScript("OnClick", function() frame:Hide() end)

    -- Drag: prefer PanelDragBar when available, else whole frame.
    -- Callers may set frame._onDragStop via Window / shell after Create.
    local function FireDragStop()
        if type(frame._onDragStop) == "function" then
            frame._onDragStop(frame)
        end
    end

    if Lib.HasPanelDragBar() then
        local drag = CreateFrame("Frame", nil, frame, "PanelDragBarTemplate")
        drag:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -8)
        drag:SetPoint("TOPRIGHT", frame, "TOPRIGHT", options.onSettings and -184 or -140, -8)
        drag:SetHeight(24)
        if PanelDragBarMixin and PanelDragBarMixin.Init then
            PanelDragBarMixin.Init(drag, frame)
        end
        if drag.SetOnDragStopCallback then
            drag:SetOnDragStopCallback(function()
                FireDragStop()
                return true -- continue StopMovingOrSizing
            end)
        else
            drag:HookScript("OnDragStop", FireDragStop)
        end
        frame.DragBar = drag
    else
        if frame.RegisterForDrag then frame:RegisterForDrag("LeftButton") end
        frame:SetScript("OnDragStart", frame.StartMoving)
        frame:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            FireDragStop()
        end)
    end

    local sidebar, content
    if sidebarWidth and sidebarWidth > 0 then
        sidebar = CreateFrame("Frame", nil, frame, "BackdropTemplate")
        sidebar:SetWidth(sidebarWidth)
        sidebar:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, -42)
        sidebar:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", pad, pad)
        Theme.Apply(sidebar, "surface")

        content = CreateFrame("Frame", nil, frame, "BackdropTemplate")
        content:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", gap, 0)
        content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -pad, pad)
        Theme.Apply(content, "surface")
    else
        content = CreateFrame("Frame", nil, frame, "BackdropTemplate")
        content:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, -42)
        content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -pad, pad)
        Theme.Apply(content, "surface")
    end

    if options.resizable ~= false then
        Resize.Attach(frame, {
            minWidth = options.minWidth,
            minHeight = options.minHeight,
            maxWidth = options.maxWidth,
            maxHeight = options.maxHeight,
            defaultWidth = width,
            defaultHeight = height,
            allowShrink = options.allowShrink,
            onSizeChanged = options.onSizeChanged,
            onResizeStop = options.onResizeStop,
        })
    end

    local minimizeBtn = Lib.Widgets.CreateButton(frame, { text = "-", width = 24, height = 20, variant = "secondary" })
    minimizeBtn:SetPoint("RIGHT", closeBtn, "LEFT", -2, 0)

    local popoutBtn
    if type(options.onPopout) == "function" then
        popoutBtn = Lib.Widgets.CreateButton(frame, {
            text = options.popoutText or "Мини-окно", width = 88, height = 20, variant = "secondary",
        })
        popoutBtn:SetPoint("RIGHT", minimizeBtn, "LEFT", -4, 0)
        popoutBtn:SetScript("OnClick", function()
            options.onPopout()
        end)
        if popoutBtn.SetScript then
            popoutBtn:HookScript("OnEnter", function(self)
                if not GameTooltip or not GameTooltip.SetOwner then return end
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
                GameTooltip:AddLine("Открыть раздел в компактном окне", 1, 0.82, 0)
                GameTooltip:AddLine("Удобно для маппинга и ведения сцен без большого окна.", 0.85, 0.85, 0.85, true)
                GameTooltip:Show()
            end)
            popoutBtn:HookScript("OnLeave", function()
                if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
            end)
        end
    end

    local shell = {
        frame = frame,
        titleFS = titleFS,
        closeBtn = closeBtn,
        minimizeBtn = minimizeBtn,
        popoutBtn = popoutBtn,
        sidebar = sidebar,
        content = content,
        minimized = false,
        expandedHeight = height,
    }
    TrackResponsive(frame, {main=options.name == "NobleNextFrame", owner=shell})
    if type(options.onSettings) == "function" then
        local settings = Lib.Widgets.CreateButton(frame, {text="...", width=24, height=20, onClick=options.onSettings})
        settings:SetPoint("RIGHT", popoutBtn or minimizeBtn, "LEFT", -4, 0)
        if Lib.Widgets.SetActionIcon then Lib.Widgets.SetActionIcon(settings, "Settings", {size=22, title="Настройки интерфейса"}) end
        shell.settingsBtn = settings
    end

    function shell:SetMinimized(minimized)
        minimized = minimized and true or false
        if self.minimized == minimized then return end
        local top = frame.GetTop and frame:GetTop()
        local left = frame.GetLeft and frame:GetLeft()
        if minimized then
            self.expandedHeight = frame:GetHeight() or height
            self.minimized = true
            if sidebar then sidebar:Hide() end
            if content then content:Hide() end
            if frame._nnResizeGrip then frame._nnResizeGrip:Hide() end
            frame:SetHeight(38)
            minimizeBtn:SetText("+")
        else
            self.minimized = false
            frame:SetHeight(self.expandedHeight or height)
            if sidebar then sidebar:Show() end
            if content then content:Show() end
            if frame._nnResizeGrip then frame._nnResizeGrip:Show() end
            minimizeBtn:SetText("-")
        end
        if left and top and UIParent and UIParent.GetLeft and UIParent.GetTop then
            local pLeft = UIParent:GetLeft() or 0
            local pTop = UIParent:GetTop() or 0
            frame:ClearAllPoints()
            frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", left - pLeft, top - pTop)
        end
    end

    function shell:IsMinimized()
        return self.minimized == true
    end

    minimizeBtn:SetScript("OnClick", function()
        shell:SetMinimized(not shell:IsMinimized())
    end)

    function shell:SetTitle(text)
        titleFS:SetText(text or "")
    end

    function shell:GetContent()
        return content
    end

    function shell:GetSidebar()
        return sidebar
    end

    function shell:Show()
        frame:Show()
    end

    function shell:Hide()
        frame:Hide()
    end

    function shell:SetShown(shown)
        frame:SetShown(shown and true or false)
    end

    function shell:IsShown()
        return frame:IsShown()
    end

    function shell:SetResizeLimits(minWidth, minHeight, maxWidth, maxHeight, allowShrink)
        Resize.UpdateLimits(frame, {
            minWidth = minWidth,
            minHeight = minHeight,
            maxWidth = maxWidth,
            maxHeight = maxHeight,
            allowShrink = allowShrink,
            defaultWidth = options.defaultWidth or width,
            defaultHeight = options.defaultHeight or height,
        })
    end

    return shell
end

--- Create a compact Epsilon-style floating mini-window with minimize/dock support.
--- options:
---   name, title, icon, width, height, strata, closeOnEscape,
---   headerButtonText, headerButtonTooltip, onHeaderButton, onClose, onShow
function Window.CreateMini(options)
    options = options or {}
    local width = options.width or 300
    local height = options.height or 380
    local bodyTop, bodyBottom = 31, 5

    local frame = CreateFrame("Frame", options.name, UIParent, "BackdropTemplate")
    frame:SetSize(width, height)
    frame:SetPoint(options.point or "CENTER", UIParent, options.relativePoint or "CENTER", options.x or 0, options.y or 0)
    if frame.SetFrameStrata then frame:SetFrameStrata(options.strata or "HIGH") end
    if frame.SetToplevel then frame:SetToplevel(true) end
    if frame.EnableMouse then frame:EnableMouse(true) end
    if frame.SetMovable then frame:SetMovable(true) end
    if frame.SetClampedToScreen then frame:SetClampedToScreen(true) end
    if frame.SetDontSavePosition then frame:SetDontSavePosition(true) end
    if frame.SetUserPlaced then frame:SetUserPlaced(false) end
    frame:Hide()

    Theme.Apply(frame, "miniWindow")
    if Theme.DecorateWindow then
        Theme.DecorateWindow(frame, { headerHeight = 26, inset = 3 })
    end

    if options.name and options.closeOnEscape then
        local already
        for i = 1, #UISpecialFrames do
            if UISpecialFrames[i] == options.name then
                already = true
                break
            end
        end
        if not already then
            tinsert(UISpecialFrames, options.name)
        end
    end

    local iconTex
    if frame.CreateTexture then
        iconTex = frame:CreateTexture(nil, "ARTWORK")
        if iconTex.SetSize then iconTex:SetSize(20, 20) end
        if iconTex.SetPoint then iconTex:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -7) end
        if iconTex.SetTexture then iconTex:SetTexture(options.icon or LOGO) end
        if iconTex.SetTexCoord then iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
    end

    local titleFS = frame:CreateFontString(nil, "OVERLAY", Theme.FONT.normal)
    titleFS:SetText(options.title or "")
    local g = Theme.COLORS.goldRaw
    titleFS:SetTextColor(g.r, g.g, g.b)
    titleFS:SetJustifyH("LEFT")
    if titleFS.SetWordWrap then titleFS:SetWordWrap(false) end
    titleFS:SetPoint("TOPLEFT", frame, "TOPLEFT", 33, -10)

    local closeBtn = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    closeBtn:SetSize(22, 22)
    closeBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -3, -3)

    local minimizeBtn = Lib.Widgets.CreateButton(frame, { text = "-", width = 20, height = 20, variant = "secondary" })
    minimizeBtn:SetPoint("RIGHT", closeBtn, "LEFT", -2, 0)

    local headerBtn
    if options.headerButtonText and type(options.onHeaderButton) == "function" then
        headerBtn = Lib.Widgets.CreateButton(frame, {
            text = options.headerButtonText, width = options.headerButtonWidth or 62, height = 20, variant = "secondary",
        })
        headerBtn:SetPoint("RIGHT", minimizeBtn, "LEFT", -3, 0)
        headerBtn:SetScript("OnClick", options.onHeaderButton)
        if options.headerButtonTooltip and headerBtn.HookScript then
            headerBtn:HookScript("OnEnter", function(self)
                if not GameTooltip or not GameTooltip.SetOwner then return end
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:AddLine(options.headerButtonTooltip, 1, 0.82, 0, true)
                GameTooltip:Show()
            end)
            headerBtn:HookScript("OnLeave", function()
                if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
            end)
        end
        titleFS:SetPoint("RIGHT", headerBtn, "LEFT", -4, 0)
    else
        titleFS:SetPoint("RIGHT", minimizeBtn, "LEFT", -4, 0)
    end

    local body = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    body:SetPoint("TOPLEFT", frame, "TOPLEFT", 5, -bodyTop)
    body:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -5, bodyBottom)
    Theme.Apply(body, "surface")

    local mini = {
        frame = frame,
        body = body,
        titleFS = titleFS,
        iconTex = iconTex,
        closeBtn = closeBtn,
        minimizeBtn = minimizeBtn,
        headerBtn = headerBtn,
        minimized = false,
        expandedHeight = height,
        userMoved = false,
    }
    local responsive = {mapper=options.mapper == true, owner=mini}
    TrackResponsive(frame, responsive)
    if options.mapper then
        local scaleButton = Lib.Widgets.CreateButton(frame, {text="85%", width=36, height=18})
        scaleButton:SetPoint("RIGHT", headerBtn or minimizeBtn, "LEFT", -3, 0)
        titleFS:SetPoint("RIGHT", scaleButton, "LEFT", -4, 0)
        scaleButton:SetScript("OnClick", function()
            if Window.setMiniScale then
                local value = Window.ClampScale(Window.GetPreferences().miniWindowScale, 0.85)
                Window.setMiniScale(value == SCALE_MIN and 1 or SCALE_MIN)
            end
        end)
        responsive.scaleButton = scaleButton
    end

    local function FireDragStop()
        mini.userMoved = true
        mini.dock = nil
        local top = frame.GetTop and frame:GetTop()
        local left = frame.GetLeft and frame:GetLeft()
        AnchorTopLeft(frame, left, top)
        if type(options.onDragStop) == "function" then
            options.onDragStop(mini)
        end
    end

    if frame.RegisterForDrag then frame:RegisterForDrag("LeftButton") end
    frame:SetScript("OnMouseDown", function(self)
        if self.Raise then self:Raise() end
    end)
    frame:SetScript("OnDragStart", function(self)
        if self.Raise then self:Raise() end
        if self.StartMoving then self:StartMoving() end
    end)
    frame:SetScript("OnDragStop", function(self)
        if self.StopMovingOrSizing then self:StopMovingOrSizing() end
        FireDragStop()
    end)

    closeBtn:SetScript("OnClick", function()
        frame:Hide()
        if type(options.onClose) == "function" then
            options.onClose(mini)
        end
    end)

    if type(options.onShow) == "function" then
        frame:HookScript("OnShow", function()
            options.onShow(mini)
        end)
    end

    function mini:SetMinimized(minimized)
        minimized = minimized and true or false
        if self.minimized == minimized then return end
        local top = frame.GetTop and frame:GetTop()
        local left = frame.GetLeft and frame:GetLeft()
        local oldScale = ScreenScale(frame)
        if minimized then
            self.expandedHeight = frame:GetHeight() or height
            self.minimized = true
            body:Hide()
            frame:SetHeight(30)
            minimizeBtn:SetText("+")
        else
            self.minimized = false
            frame:SetHeight(self.expandedHeight or height)
            body:Show()
            minimizeBtn:SetText("-")
        end
        if self.dock and not self.userMoved then
            self:DockTo(self.dock.anchor, self.dock.side, self.dock.x, self.dock.y)
        else
            local ratio = oldScale / ScreenScale(frame)
            AnchorTopLeft(frame, left and left * ratio, top and top * ratio)
        end
    end

    function mini:IsMinimized()
        return self.minimized == true
    end

    -- Fit flowing tool palettes without reopening a minimized window.
    function mini:SetContentHeight(contentHeight)
        self.expandedHeight = math.max(64, contentHeight + bodyTop + bodyBottom)
        if not self.minimized and frame:GetHeight() ~= self.expandedHeight then
            frame:SetHeight(self.expandedHeight)
        end
    end

    minimizeBtn:SetScript("OnClick", function()
        mini:SetMinimized(not mini:IsMinimized())
    end)

    function mini:SetTitle(text)
        titleFS:SetText(text or "")
    end

    function mini:GetContent()
        return body
    end

    function mini:Show()
        frame:Show()
        if frame.Raise then frame:Raise() end
    end

    function mini:Hide()
        frame:Hide()
    end

    function mini:SetShown(shown)
        if shown then self:Show() else self:Hide() end
    end

    function mini:IsShown()
        return frame:IsShown()
    end

    function mini:Toggle()
        if self:IsShown() then
            self:Hide()
            return false
        end
        self:Show()
        return true
    end

    function mini:DockTo(anchorFrame, side, offsetX, offsetY)
        if self.userMoved or not anchorFrame then return end
        local target = anchorFrame.frame or anchorFrame
        side = side or "RIGHT"
        offsetX = offsetX or 6
        offsetY = offsetY or 0
        self.dock = {anchor=anchorFrame, side=side, x=offsetX, y=offsetY}
        frame:ClearAllPoints()
        if side == "LEFT" then
            frame:SetPoint("TOPRIGHT", target, "TOPLEFT", -math.abs(offsetX), offsetY)
        elseif side == "BOTTOM" then
            frame:SetPoint("TOPLEFT", target, "BOTTOMLEFT", offsetX, -math.abs(offsetY ~= 0 and offsetY or 6))
        else
            local right = target.GetRight and target:GetRight()
            local screenW = UIParent and UIParent.GetWidth and UIParent:GetWidth()
            local currentWidth = frame:GetWidth()
            if right and screenW and (right * ScreenScale(target) +
                (currentWidth + math.abs(offsetX)) * ScreenScale(frame) > screenW) then
                frame:SetPoint("TOPRIGHT", target, "TOPLEFT", -math.abs(offsetX), offsetY)
            else
                frame:SetPoint("TOPLEFT", target, "TOPRIGHT", math.abs(offsetX), offsetY)
            end
        end
    end

    return mini
end
