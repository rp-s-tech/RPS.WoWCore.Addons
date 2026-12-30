local _, ns = ...
local P = ns.Properties

local cards = setmetatable({}, { __mode = "k" })
local observed = setmetatable({}, { __mode = "k" })
local activePanel
local QUESTION_MARK = 134400

local function Secret(value)
    return issecretvalue and issecretvalue(value)
end

local function Readable(value)
    return not Secret(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value))
end

-- RoleplayWorldModels.cpp maps standard and custom displays to consecutive
-- client aliases. Persistent model keys (FileBase + FileDataID) never appear here.
local function ModelID(frame)
    local id = frame.entryVariantID
    if not Readable(id) or Secret(id.entryType) or id.entryType ~= Enum.HousingCatalogEntryType.Decor
        or Secret(id.recordID) or type(id.recordID) ~= "number" then return end
    if id.recordID > 65536 and id.recordID < 365536 and id.recordID % 1 == 0 then return id.recordID end
end

local function MissingModel(frame, panel)
    if panel ~= activePanel or not HouseEditorFrame or HouseEditorFrame.StoragePanel ~= panel
        or Secret(panel.customCatalogData) or panel.customCatalogData
        or Secret(frame.bundleItemInfo) or frame.bundleItemInfo then return end
    local tab, layout = panel:GetTab(), panel:IsInLayoutMode()
    if Secret(layout) or layout or Secret(tab) or Secret(panel.storageTabID) or not tab or tab ~= panel.storageTabID then return end
    local id, info = ModelID(frame), frame.entryInfo
    if not id or not Readable(info) or Secret(info.recordID) or info.recordID ~= id
        or Secret(info.entryType) or info.entryType ~= Enum.HousingCatalogEntryType.Decor
        or Secret(info.asset) or info.asset or Secret(info.iconAtlas) or info.iconAtlas
        or Secret(info.iconTexture) or (info.iconTexture and info.iconTexture ~= QUESTION_MARK) then return end

    -- Check the rendered card too. Another thumbnail may have been assigned
    -- since UpdateVisuals chose the native 70575 question mark.
    local scene, icon = frame.ModelScene, frame.Icon
    if not Readable(scene) or not Readable(icon) or not icon.GetTextureFileID then return end
    local modelShown, iconShown, file = scene:IsShown(), icon:IsShown(), icon:GetTextureFileID()
    if Secret(modelShown) or modelShown or Secret(iconShown) or not iconShown or Secret(file) or file ~= QUESTION_MARK then return end
    local path = info.name
    if Secret(path) or type(path) ~= "string" or #path > 200 or path:find("[^ -~]") or path:find("[|;]") then return end
    local stem, ext = path:match("([^/\\]+)%.(%w+)$")
    if ext == "wmo" or ext == "m2" then return stem, ext:upper() end
end

-- Match the filename, not the environment folder containing the object.
local categories = {
    { "Дверь", "doors", "door", "gate" },
    { "Окно", "windows", "window" },
    { "Стена", "walls-and-columns", "wall", "pillar", "column" },
    { "Мост", "structural", "bridge" },
    { "Таверна", "large-structures", "tavern", "innhouse" },
    { "Конюшня", "large-structures", "stable" },
    { "Башня", "large-structures", "tower" },
    { "Дом", "rooms", "house", "cottage", "hut" },
    { "Свет", "lighting", "lantern", "lamp", "torch", "candle", "chandelier" },
    { "Зелень", "plants", "tree", "plant", "bush", "flower", "grass" },
    { "Сиденье", "seating", "chair", "bench", "stool", "throne", "sofa" },
    { "Стол", "tables-and-desks", "table", "desk" },
    { "Кровать", "beds", "bed" },
    { "Хранение", "storage", "chest", "crate", "barrel", "cabinet" },
    { "Еда", "food-and-drink", "food", "bread", "fruit", "drink" },
}

local function Category(stem, kind)
    local key = stem:lower():gsub("outdoor", "")
    for _, row in ipairs(categories) do
        for i = 3, #row do
            if key:find(row[i], 1, true) then return row[1], row[2] end
        end
    end
    if kind == "WMO" then return "Строение", "large-structures" end
    return "Предмет", "accents"
end

local function ShortName(stem)
    local text = stem:gsub("^%d+%a+_", ""):gsub("[_%- ]+", " "):gsub("(%a)(%d)", "%1 %2")
    -- Preserve the variant suffix when adjacent results share a long prefix.
    if #text > 12 then text = text:match("(%S+ %S+)$") or text end
    if #text > 12 then text = "..." .. text:sub(-9) end
    return text
end

local function SetShown(card, shown)
    if card.shown == shown then return end
    card.shown = shown
    card.back:SetShown(shown)
    card.icon:SetShown(shown)
    card.kind:SetShown(shown)
    card.label:SetShown(shown)
    card.variant:SetShown(shown)
end

-- The native 97x97 button owns the bottom row (dyes, quantity and price).
-- Its tooltip already uses the full path from entryInfo.name.
local function CreateRegions(frame, card)
    card.back = frame:CreateTexture(nil, "ARTWORK", nil, 1)
    card.back:SetAllPoints(frame.Icon)
    card.back:SetColorTexture(0.09, 0.075, 0.065, 1)
    card.icon = frame:CreateTexture(nil, "ARTWORK", nil, 2)
    card.icon:SetSize(32, 32)
    card.icon:SetPoint("TOPLEFT", 13, -8)
    card.kind = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    card.kind:SetPoint("TOP", 18, -18)
    card.label = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    card.label:SetPoint("TOP", 0, -42)
    card.label:SetWidth(81)
    card.label:SetWordWrap(false)
    -- In 70575 a non-wrapping FontString drops text after a line break.
    card.variant = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    card.variant:SetPoint("TOP", 0, -57)
    card.variant:SetWidth(85)
    card.variant:SetWordWrap(false)

    -- A thumbnail can arrive after UpdateVisuals, without a new ScrollBox init.
    local function HidePreview() SetShown(card, false) end
    hooksecurefunc(frame.Icon, "SetTexture", function(_, file)
        if Secret(file) or file ~= QUESTION_MARK then HidePreview() end
    end)
    hooksecurefunc(frame.Icon, "SetAtlas", HidePreview)
    frame.ModelScene:HookScript("OnShow", HidePreview)
end

local function Clear(frame)
    local card = cards[frame]
    if not card or not card.shown then return end
    SetShown(card, false)
    if GameTooltip and GameTooltip:IsOwned(frame) then GameTooltip:Hide() end
end

local function Paint(frame)
    local card = cards[frame]
    local stem, kind = MissingModel(frame, card.panel)
    if not stem then return Clear(frame) end
    if not card.back then CreateRegions(frame, card) end
    local category, atlas = Category(stem, kind)
    card.icon:SetAtlas("category-icons_" .. atlas .. "_active")
    card.kind:SetText(kind)
    card.label:SetText(category)
    card.variant:SetText(ShortName(stem))
    SetShown(card, true)
end

local function InitEntry(owner, frame)
    if owner.panel ~= activePanel or not ModelID(frame) then return Clear(frame) end
    if not cards[frame] then
        cards[frame] = { panel = owner.panel }
        hooksecurefunc(frame, "UpdateVisuals", Paint)
        hooksecurefunc(frame, "ClearEntryData", Clear)
    end
    Paint(frame)
end

local function Suggestion(panel)
    if panel ~= activePanel or not panel or not P.EmptyWorldModelMatch then return end
    local id, query = P.EmptyWorldModelMatch(panel)
    if not id or id <= 65536 or id >= 365536 or not C_HousingCatalog then return end
    local decor = Enum.HousingCatalogEntryType.Decor
    local ok, info = pcall(C_HousingCatalog.GetCatalogEntryInfoByRecordID, decor, id)
    if not ok or not Readable(info) or Secret(info.recordID) or info.recordID ~= id
        or Secret(info.entryType) or info.entryType ~= decor or Secret(info.name) then return end
    local name = info.name
    if type(name) ~= "string" or #name > 200 or not name:lower():find(query, 1, true) then return end
    local stem, ext = name:lower():match("([^/\\]+)%.(%w+)$")
    if (ext ~= "m2" and ext ~= "wmo") or stem:find("[^a-z0-9_%-]") then return end
    local prefix = stem:sub(1, 24)
    if #prefix >= 3 and prefix ~= query then return prefix end
end

function P.HideWorldModelHint(panel)
    local owner = observed[panel]
    if owner and owner.hint then owner.hint:Hide() end
end

function P.RefreshWorldModelHint(panel)
    local owner = observed[panel]
    if not owner then return end
    local prefix = Suggestion(panel)
    if not prefix then return P.HideWorldModelHint(panel) end
    if not owner.hint then
        local hint = CreateFrame("Button", nil, panel.OptionsContainer, "UIPanelButtonTemplate")
        hint:SetSize(316, 28)
        hint:SetPoint("CENTER")
        local title = hint:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("BOTTOM", hint, "TOP", 0, 10)
        title:SetText("Сервер нашёл модель. Попробуйте начало имени.")
        hint:SetScript("OnClick", function(self)
            self:Hide()
            if Suggestion(panel) ~= self.prefix then return end
            -- HousingCatalogSearchBoxMixin only updates the search while focused.
            panel.SearchBox:SetFocus()
            panel.SearchBox:SetText(self.prefix)
        end)
        owner.hint = hint
    end
    owner.hint.prefix = prefix
    owner.hint:SetText("Искать " .. prefix)
    owner.hint:Show()
end

local function Refresh(panel)
    if panel ~= activePanel then return end
    P.RefreshWorldModelHint(panel)
    panel.OptionsContainer.ScrollBox:ForEachFrame(function(frame) InitEntry(observed[panel], frame) end)
end

function P.RefreshWorldModelPreview(mode)
    local panel = HouseEditorFrame and HouseEditorFrame.StoragePanel
    local scroll = panel and panel.OptionsContainer and panel.OptionsContainer.ScrollBox
    local modes = Enum.HouseEditorMode
    if not scroll or not mode or (mode ~= modes.BasicDecor and mode ~= modes.ExpertDecor)
        or select(2, P.WorldStockHint()) ~= "service" then panel = nil end
    if activePanel and activePanel ~= panel then
        P.HideWorldModelHint(activePanel)
        for frame in pairs(cards) do Clear(frame) end
    end
    activePanel = panel
    if not panel then return end
    if not observed[panel] then
        -- WorldStockView already registers the panel itself as callback owner.
        local owner = { panel = panel }
        observed[panel] = owner
        ScrollUtil.AddInitializedFrameCallback(scroll, InitEntry, owner)
        ScrollUtil.AddReleasedFrameCallback(scroll, function(_, frame) Clear(frame) end, owner)
        hooksecurefunc(panel, "OnTabChanged", Refresh)
        hooksecurefunc(panel, "SetCustomCatalogData", Refresh)
        if panel.UpdateCatalogData then hooksecurefunc(panel, "UpdateCatalogData", P.RefreshWorldModelHint) end
        panel:HookScript("OnShow", Refresh)
    end
    Refresh(panel)
end
