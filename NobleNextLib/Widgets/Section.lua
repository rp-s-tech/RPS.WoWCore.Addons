local Lib = LibStub("NobleNextLib-1.0")
local Theme = Lib.Theme
local Widgets = Lib.Widgets

function Widgets.CreateSection(parent, options)
    options = options or {}
    local titleText = options.title or options.titleText
    local width = options.width
    local height = options.height

    local c = CreateFrame("Frame", options.name, parent, "BackdropTemplate")
    if width and height then
        c:SetSize(width, height)
    elseif width then
        c:SetWidth(width)
    elseif height then
        c:SetHeight(height)
    end
    Theme.Apply(c, "section")

    if titleText then
        local header = c:CreateTexture(nil, "BORDER")
        header:SetPoint("TOPLEFT", c, "TOPLEFT", 4, -4)
        header:SetPoint("TOPRIGHT", c, "TOPRIGHT", -4, -4)
        header:SetHeight(options.divider == false and 16 or 21)
        if Theme.SetSolid then Theme.SetSolid(header, 0.35, 0.29, 0.18, 0.16) end
        local lbl = c:CreateFontString(nil, "OVERLAY", Theme.FONT.normal)
        lbl:SetText(titleText)
        local g = Theme.COLORS.goldRaw
        lbl:SetTextColor(g.r, g.g, g.b)
        lbl:SetPoint("TOPLEFT", c, "TOPLEFT", 12, -8)
        lbl:SetPoint("TOPRIGHT", c, "TOPRIGHT", -12, -8)
        lbl:SetJustifyH("LEFT")
        c.Title = lbl
        if options.divider ~= false then
            local divider = c:CreateTexture(nil, "ARTWORK")
            divider:SetHeight(1)
            divider:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -26)
            divider:SetPoint("TOPRIGHT", c, "TOPRIGHT", -10, -26)
            if Theme.SetSolid then Theme.SetSolid(divider, 1, 0.82, 0, 0.18) end
            if divider.SetGradient and CreateColor then
                divider:SetColorTexture(1, 1, 1)
                divider:SetGradient("HORIZONTAL", CreateColor(0.85, 0.70, 0.35, 0.65), CreateColor(0.85, 0.70, 0.35, 0))
            end
            c.Divider = divider
        end
    end

    return c
end

function Widgets.CreateSectionLegacy(parent, titleText, width, height)
    return Widgets.CreateSection(parent, {
        title = titleText,
        width = width,
        height = height,
        -- Legacy panels position their first row as high as y=-22. Do not
        -- draw a divider through those controls without migrating the layout.
        divider = false,
    })
end

function Widgets.CreateTargetBanner(parent, options)
    options = options or {}
    local banner = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    banner:SetHeight(options.height or 78)
    if Theme.Apply then Theme.Apply(banner, options.style or "card") end
    local padding = options.padding or 10
    local left = padding
    if options.icon then
        local icon = banner:CreateTexture(nil, "ARTWORK")
        icon:SetSize(options.iconSize or 38, options.iconSize or 38)
        icon:SetTexture(options.icon)
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        icon:SetPoint("LEFT", banner, "LEFT", padding, 0)
        banner.Icon, left = icon, padding + (options.iconSize or 38) + 10
    end
    local title = banner:CreateFontString(nil, "OVERLAY", options.font or "GameFontHighlight")
    title:SetPoint("TOPLEFT", banner, "TOPLEFT", left, -(options.titleY or 6))
    title:SetPoint("TOPRIGHT", banner, "TOPRIGHT", -(options.rightInset or padding), -(options.titleY or 6))
    title:SetJustifyH("LEFT")
    if title.SetWordWrap then title:SetWordWrap(false) end
    banner.Title = title
    if options.subtitle ~= false then
        local subtitle = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
        subtitle:SetPoint("TOPRIGHT", title, "BOTTOMRIGHT", 0, -3)
        subtitle:SetJustifyH("LEFT")
        if subtitle.SetWordWrap then subtitle:SetWordWrap(false) end
        banner.Subtitle = subtitle
    end
    return banner
end
