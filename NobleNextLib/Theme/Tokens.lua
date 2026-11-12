local Lib = LibStub("NobleNextLib-1.0")
local Theme = Lib.Theme

Theme.Palette = {
    windowBg = {0.08, 0.065, 0.055, 0.96}, panelBg = {0.12, 0.098, 0.082, 0.93},
    cardBg = {0.14, 0.115, 0.095, 0.92}, headerBg = {0.18, 0.140, 0.105, 0.88},
    inputBg = {0.05, 0.042, 0.036, 0.96},
    rowEvenBg = {0.13, 0.105, 0.088, 0.55}, rowOddBg = {0.09, 0.075, 0.062, 0.40},
    rowSelectedBg = {0.28, 0.210, 0.115, 0.85}, rowHoverBg = {0.22, 0.175, 0.120, 0.65},
    borderOuter = {0.38, 0.29, 0.18, 0.95}, borderDefault = {0.34, 0.26, 0.17, 0.85},
    borderInner = {0.55, 0.43, 0.24, 0.22}, borderAccent = {0.88, 0.71, 0.31, 1},
    textPrimary = {0.95, 0.90, 0.80, 1}, textSecondary = {0.76, 0.69, 0.58, 1},
    textMuted = {0.65, 0.58, 0.49, 1}, textGold = {0.94, 0.78, 0.38, 1},
}

Theme.COLORS = {
    primary = "|cff00ccff",
    success = "|cff629404",
    warning = "|cffff9900",
    error = "|cffff0000",
    info = "|cff8bad4c",
    white = "|cffffffff",
    gray = "|cffbbbbbb",
    gold = "|cffd9b559",
    goldRaw = { r = 0.94, g = 0.78, b = 0.38 },
    dark = { r = 0.08, g = 0.065, b = 0.055, a = 0.96 },
    panel = { r = 0.12, g = 0.098, b = 0.082, a = 0.90 },
    surface = { r = 0.08, g = 0.065, b = 0.055, a = 0.92 },
    active = { r = 0.24, g = 0.19, b = 0.08, a = 0.96 },
    border = { r = 0.62, g = 0.50, b = 0.24, a = 0.92 },
    borderMuted = { r = 0.34, g = 0.26, b = 0.17, a = 0.85 },
    textMuted = { r = 0.76, g = 0.69, b = 0.58, a = 1 },
}

Theme.BUTTON = {
    primary = { fill = { 0.48, 0.32, 0.10, 0.96 }, hover = { 0.62, 0.43, 0.14, 1 }, border = { 0.88, 0.70, 0.28, 1 } },
    secondary = { fill = { 0.21, 0.17, 0.13, 0.95 }, hover = { 0.29, 0.23, 0.17, 1 }, border = { 0.46, 0.37, 0.25, 0.92 } },
    danger = { fill = { 0.44, 0.13, 0.11, 0.95 }, hover = { 0.58, 0.18, 0.15, 1 }, border = { 0.78, 0.28, 0.24, 0.95 } },
    subtle = { fill = { 0.15, 0.12, 0.09, 0.88 }, hover = { 0.24, 0.19, 0.14, 0.95 }, border = { 0.35, 0.28, 0.19, 0.80 } },
}

Theme.FONT = {
    title = "GameFontNormalLarge",
    normal = "GameFontNormal",
    highlight = "GameFontHighlight",
    small = "GameFontNormalSmall",
    highlightSmall = "GameFontHighlightSmall",
}

Theme.PAD = {
    shell = 12,
    gap = 10,
    titleY = -16,
    sidebarWidth = 180,
    contentInset = 8,
}

function Theme.Color(name, text)
    return (Theme.COLORS[name] or "") .. tostring(text or "") .. "|r"
end
