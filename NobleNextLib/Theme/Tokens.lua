local Lib = LibStub("NobleNextLib-1.0")
local Theme = Lib.Theme

Theme.Palette = {
    windowBg = {0.08, 0.065, 0.055, 0.96}, panelBg = {0.12, 0.098, 0.082, 0.93},
    cardBg = {0.14, 0.115, 0.095, 0.92}, headerBg = {0.18, 0.140, 0.105, 0.88},
    inputBg = {0.05, 0.042, 0.036, 0.96},
    rowEvenBg = {0.13, 0.105, 0.088, 0.55}, rowOddBg = {0.09, 0.075, 0.062, 0.40},
    rowSelectedBg = {0.32, 0.235, 0.105, 0.96}, rowHoverBg = {0.22, 0.175, 0.120, 0.78},
    borderOuter = {0.38, 0.29, 0.18, 0.95}, borderDefault = {0.34, 0.26, 0.17, 0.85},
    borderInner = {0.55, 0.43, 0.24, 0.22}, borderAccent = {0.88, 0.71, 0.31, 1},
    textPrimary = {0.98, 0.94, 0.84, 1}, textSecondary = {0.86, 0.80, 0.69, 1},
    textMuted = {0.76, 0.71, 0.63, 1}, textGold = {1, 0.83, 0.46, 1},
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
    goldRaw = { r = 1, g = 0.83, b = 0.46 },
    dark = { r = 0.08, g = 0.065, b = 0.055, a = 0.96 },
    panel = { r = 0.12, g = 0.098, b = 0.082, a = 0.90 },
    surface = { r = 0.08, g = 0.065, b = 0.055, a = 0.92 },
    active = { r = 0.24, g = 0.19, b = 0.08, a = 0.96 },
    border = { r = 0.62, g = 0.50, b = 0.24, a = 0.92 },
    borderMuted = { r = 0.34, g = 0.26, b = 0.17, a = 0.85 },
    textMuted = { r = 0.82, g = 0.76, b = 0.67, a = 1 },
}

Theme.BUTTON = {
    primary = { fill = { 0.42, 0.27, 0.07, 0.98 }, hover = { 0.50, 0.33, 0.09, 1 }, border = { 0.95, 0.73, 0.30, 1 } },
    secondary = { fill = { 0.21, 0.17, 0.13, 0.95 }, hover = { 0.29, 0.23, 0.17, 1 }, border = { 0.46, 0.37, 0.25, 0.92 } },
    danger = { fill = { 0.46, 0.11, 0.09, 0.98 }, hover = { 0.57, 0.16, 0.13, 1 }, border = { 0.93, 0.39, 0.31, 1 } },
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
