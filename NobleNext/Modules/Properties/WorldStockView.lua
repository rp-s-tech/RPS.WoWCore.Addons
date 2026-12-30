local _, ns = ...
local P = ns.Properties

local hookedEntries = setmetatable({}, { __mode = "k" })
local notices = setmetatable({}, { __mode = "k" })
local stockView

local function Secret(value)
    return issecretvalue and issecretvalue(value)
end

local function Readable(value)
    return not Secret(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value))
end

local function IsDecorPanel(panel)
    return HouseEditorFrame and HouseEditorFrame.StoragePanel == panel
        and not panel.customCatalogData and not panel:IsInLayoutMode()
end

local function IsStorage(panel)
    return IsDecorPanel(panel) and panel.storageTabID and panel:GetTab() == panel.storageTabID
end

-- Blizzard's OnCatalogEntryUpdated checks the total for the whole model.
-- Spending the last copy of one colour via a command keeps its tile alive
-- with that total. Re-run the existing filtered search once after the delta.
local pendingHomeSearch
local function OwnedStorage(panel)
    if not panel or not panel:IsVisible() or not IsStorage(panel) then return end
    local owned = C_Housing.IsInsideOwnedHouse()
    if not Secret(owned) and owned then return panel.catalogSearcher end
end

local function HomeStockChanged(_, id)
    if pendingHomeSearch or not Readable(id) or Secret(id.entryType)
        or id.entryType ~= Enum.HousingCatalogEntryType.Decor
        or Secret(id.recordID) or Secret(id.variantIdentifier) then return end
    local panel = HouseEditorFrame and HouseEditorFrame.StoragePanel
    local search = OwnedStorage(panel)
    if not search then return end
    local ok, variant = pcall(C_HousingCatalog.GetCatalogEntryVariantInfo, id)
    if not ok or Secret(variant) then return end
    if variant and (not Readable(variant) or Secret(variant.numStored) or variant.numStored ~= 0) then return end
    if not panel.OptionsContainer:TryGetElementAndFrame(id) then return end
    pendingHomeSearch = search
    C_Timer.After(0, function()
        pendingHomeSearch = nil
        if OwnedStorage(panel) == search then search:RunSearch() end
    end)
end

if EventRegistry and EventRegistry.RegisterFrameEventAndCallback then
    EventRegistry:RegisterFrameEventAndCallback("HOUSING_STORAGE_ENTRY_UPDATED", HomeStockChanged, P)
end

local function DyeLabel(color, name)
    if Secret(name) or type(name) ~= "string" or name == "" then
        local lookup = C_DyeColor and C_DyeColor.GetDyeColorInfo
        local ok, info = pcall(lookup, color)
        name = ok and Readable(info) and info.name
    end
    if Secret(name) or type(name) ~= "string" or name == "" then return tostring(color) end
    return ("%s (%d)"):format(name, color)
end

-- Catalog variants and live selections both provide dye slots in display
-- order. Only the shader channel identifies a color in the server snapshot.
local function ReadDyes(info, labels)
    if not Readable(info) or not Readable(info.dyeSlots) then return end
    local dyes = {}
    for _, slot in ipairs(info.dyeSlots) do
        if not Readable(slot) then return end
        local channel, color = slot.channel, slot.dyeColorID
        if Secret(channel) or Secret(color) or (channel ~= 0 and channel ~= 1 and channel ~= 2)
            or dyes[channel] ~= nil then return end
        if color ~= nil and (type(color) ~= "number" or color < 0 or color > 4294967295 or color % 1 ~= 0) then return end
        dyes[channel] = color or 0
        if labels and color and color > 0 then labels[channel] = DyeLabel(color, slot.dyeColorName) end
    end
    return ("%d,%d,%d"):format(dyes[0] or 0, dyes[1] or 0, dyes[2] or 0)
end

local plain = "0,0,0"

function P.WorldDecorDyeText(info, expected)
    local labels = {}
    local key = ReadDyes(info, labels)
    if not key or key == plain or (expected and expected ~= key) then return end
    return ("Красители (0 / 1 / 2) - %s / %s / %s"):format(labels[0] or "0", labels[1] or "0", labels[2] or "0")
end

local function DyeKey(id)
    if Secret(id.variantIdentifier) or type(id.variantIdentifier) ~= "number" then return end
    if id.variantIdentifier == 0 then return plain end
    local ok, info = pcall(C_HousingCatalog.GetCatalogEntryVariantInfo, id)
    local key = ok and ReadDyes(info)
    if key and key ~= plain then return key end
end

local function HasStoredDyes(counts)
    for key, count in pairs(counts) do
        if key ~= plain and count > 0 then return true end
    end
    return false
end

-- The storage search can still be running or filtered when the workshop
-- opens the editor. Resolve only the plot's alias and use the native stack ID.
function P.WorldStockVariant(stock, entry, colors)
    local count, client, dyes = P.WorldStockStack(stock, entry, colors)
    local panel = HouseEditorFrame and HouseEditorFrame.StoragePanel
    if not count or stock ~= P.GetWorldStock() then return end
    if not panel or not panel:IsVisible() or not IsStorage(panel) then
        return nil, "Откройте вкладку склада в редакторе."
    end
    local kind = Enum.HousingCatalogEntryType.Decor
    local variants = C_HousingCatalog.GetAllVariantInfosForEntry({ entryType = kind, recordID = client })
    if not Readable(variants) then return end
    local found
    for _, variant in ipairs(variants) do
        local key = ReadDyes(variant)
        if not key then return end
        if key == dyes then
            local id = variant.entryVariantID
            if found or not Readable(id) or Secret(id.entryType) or id.entryType ~= kind
                or Secret(id.recordID) or id.recordID ~= client or Secret(id.variantIdentifier)
                or type(id.variantIdentifier) ~= "number" or (id.variantIdentifier == 0) ~= (dyes == plain)
                or Secret(variant.numStored) or variant.numStored ~= count then return end
            found = id
        end
    end
    if not found then return end
    local info = C_HousingCatalog.GetCatalogEntryInfo(found)
    if not Readable(info) or Secret(info.isAllowedOutdoors) then return end
    if info.isAllowedOutdoors ~= true then return nil, "Эту модель нельзя поставить на участке." end
    return found
end

local function Filter(stock, searcher)
    local entries, quantities, total = {}, {}, 0
    if stock.loading then
        return entries, quantities, total, "Загрузка личного склада...\nЕсли загрузка затянулась, введите .gdecor edit"
    end
    if searcher:IsSearchInProgress() then
        return entries, quantities, total, "Поиск декора..."
    end
    if stock.total == 0 then
        return entries, quantities, total, "На личном складе нет свободного декора."
    end

    -- Keep native sort, category, text filters and the exact placement ID.
    -- Never construct an offer from a server count alone.
    local seen, waiting = {}, false
    for _, id in ipairs(searcher:GetCatalogSearchResults()) do
        if Readable(id) and not Secret(id.entryType) and id.entryType == Enum.HousingCatalogEntryType.Decor
            and not Secret(id.recordID) then
            local counts = stock.counts[id.recordID]
            local key = counts and DyeKey(id)
            local count = key and counts[key]
            if counts and not key and not waiting then
                waiting = HasStoredDyes(counts)
            elseif count and count > 0 and not (seen[id.recordID] and seen[id.recordID][key]) then
                seen[id.recordID] = seen[id.recordID] or {}
                seen[id.recordID][key] = true
                local placed = stock.placed and stock.placed[id.recordID]
                quantities[id] = { stored = count, placed = placed and placed[key] or 0, dyes = key }
                total = total + count
                entries[#entries + 1] = id
            end
        end
    end
    if total == 0 and waiting then
        return entries, quantities, total, "Ожидаем данные об окраске декора...\nПроверить склад - /nnplot stock"
    end
    return entries, quantities, total, total == 0 and "Подходящего декора на складе нет." or nil
end

-- The ScrollBox reuses buttons for other results and for the market. Only
-- IDs assigned by our current provider qualify, never a cached frame count.
local function Quantity(frame)
    if stockView and stockView.quantities and IsStorage(stockView.panel) then
        return stockView.quantities[frame.entryVariantID]
    end
end

local function CatalogEntry(frame)
    if not stockView or not stockView.catalog then return end
    local panel, id = stockView.panel, frame.entryVariantID
    if IsDecorPanel(panel) and panel:IsInMarketTab() and not Secret(id) and id
        and not Secret(id.entryType) and id.entryType == Enum.HousingCatalogEntryType.Decor
        and not Secret(id.recordID) then
        return id.recordID
    end
end

local function SumVariants(variants)
    local total = 0
    if variants then
        for _, count in pairs(variants) do total = total + count end
    end
    return total
end

-- The catalog searches base models only. Its ownership line includes all
-- dyes, even variants with no free copy left on the storage tab.
local function CatalogQuantity(frame)
    local entry = CatalogEntry(frame)
    if not entry then return end
    local stock = P.GetWorldStock()
    if not stock or stock.loading then return stock end
    return { stored = SumVariants(stock.counts[entry]), placed = SumVariants(stock.placed and stock.placed[entry]) }
end

local function PaintQuantity(frame)
    local quantity = Quantity(frame)
    if not quantity then return end
    frame.InfoText:SetText(quantity.stored)
    frame.InfoText:Show()
    if frame.InfoIcon then frame.InfoIcon:Hide() end
end

local function PaintTooltip(frame, tooltip)
    if not stockView or hookedEntries[frame] ~= stockView.panel then return end
    local quantity, info = Quantity(frame) or CatalogQuantity(frame), frame.entryInfo
    if not quantity or not Readable(info) then return end
    if Secret(info.totalNumStored) or Secret(info.remainingRedeemable) or Secret(info.totalNumPlaced) then return end
    if quantity.dyes and quantity.dyes ~= plain then
        local dyes = P.WorldDecorDyeText(frame.variantInfo, quantity.dyes)
        if dyes then tooltip:AddLine(dyes, 1, 1, 1, true) end
    end
    local stored = info.totalNumStored + info.remainingRedeemable
    local native = HOUSING_DECOR_OWNED_COUNT_FORMAT:format(stored + info.totalNumPlaced, info.totalNumPlaced, stored)
    local text = quantity.loading and "Загрузка личного склада..."
        or HOUSING_DECOR_OWNED_COUNT_FORMAT:format(quantity.stored + quantity.placed, quantity.placed, quantity.stored)
    for i = 1, tooltip:NumLines() do
        local line = tooltip:GetLeftLine(i)
        local current = line and line:GetText()
        if not Secret(current) and current == native then
            line:SetText(text)
            return
        end
    end
    tooltip:AddLine(text)
end

local function InitEntry(panel, frame)
    if not stockView or stockView.panel ~= panel or not (Quantity(frame) or CatalogEntry(frame)) then return end
    if stockView.catalog and GameTooltip and GameTooltip:IsOwned(frame) then GameTooltip:Hide() end
    if not hookedEntries[frame] then
        hookedEntries[frame] = panel
        hooksecurefunc(frame, "UpdateVisuals", PaintQuantity)
        hooksecurefunc(frame, "AddTooltipLines", PaintTooltip)
        if stockView.quantities and GameTooltip and GameTooltip:IsOwned(frame) then
            PaintTooltip(frame, GameTooltip)
            GameTooltip:Show()
        end
    end
    PaintQuantity(frame)
end

local function ReleaseEntry(panel, frame)
    if stockView and stockView.panel == panel and (IsStorage(panel) or hookedEntries[frame] == panel)
        and GameTooltip and GameTooltip:IsOwned(frame) then GameTooltip:Hide() end
end

local function CategoryTotal(panel)
    if stockView and stockView.quantities and stockView.panel == panel
        and IsStorage(panel) and not panel.Categories:IsAllCategoryFocused() then
        local label = panel.OptionsContainer.CategoryTotal
        label:SetText(stockView.total)
        if GameTooltip and GameTooltip:IsOwned(label) then
            GameTooltip:SetOwner(label, "ANCHOR_RIGHT")
            GameTooltip:SetText("На личном складе доступно " .. stockView.total .. " из этой категории.")
            GameTooltip:Show()
        end
    end
end

local function ClearView()
    if not stockView then return end
    local panel, storage = stockView.panel, stockView.quantities
    local owner = GameTooltip and GameTooltip:GetOwner()
    if owner == panel.OptionsContainer.CategoryTotal or hookedEntries[owner] == panel then
        GameTooltip:Hide()
    end
    stockView = nil
    notices[panel]:Hide()
    if storage and IsStorage(panel) then
        if panel:IsShown() then
            panel:UpdateCatalogData()
        else
            -- Blizzard skips UpdateCatalogData while placing. Discard the
            -- private provider only on exit, never on a temporary panel hide.
            panel.OptionsContainer:SetCatalogData({}, true)
        end
    end
end

local function Refresh(panel)
    if not HouseEditorFrame or panel ~= HouseEditorFrame.StoragePanel then return end
    local stock = IsDecorPanel(panel) and P.GetWorldStock()
    if not stock then return ClearView() end
    if panel:IsInMarketTab() then
        if stockView and stockView.catalog == stock then return end
        ClearView()
        stockView = { panel = panel, catalog = stock }
        -- The server can switch a GM to personal stock while the catalog is
        -- already open. Keep Blizzard's provider, prices and preview intact.
        panel.OptionsContainer.ScrollBox:ForEachFrame(function(frame) InitEntry(panel, frame) end)
        return
    end
    if not IsStorage(panel) then return ClearView() end
    if stockView and stockView.catalog then ClearView() end
    if not panel:IsShown() then return end
    local entries, quantities, total, message = Filter(stock, panel.catalogSearcher)
    stockView = { panel = panel, quantities = quantities, total = total }
    panel.OptionsContainer:SetCatalogData(entries, true)
    local label = notices[panel]
    if message then
        label:SetText(message)
        label:Show()
    else
        label:Hide()
    end
    CategoryTotal(panel)
end

local function Observe(panel)
    local container = panel.OptionsContainer
    local label = container:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", container, "LEFT", 12, 0)
    label:SetPoint("RIGHT", container, "RIGHT", -12, 0)
    label:Hide()
    notices[panel] = label
    ScrollUtil.AddInitializedFrameCallback(container.ScrollBox, InitEntry, panel)
    ScrollUtil.AddReleasedFrameCallback(container.ScrollBox, ReleaseEntry, panel)
    hooksecurefunc(panel, "UpdateCatalogData", Refresh)
    hooksecurefunc(panel, "OnTabChanged", Refresh)
    hooksecurefunc(panel, "UpdateCategoryTotal", CategoryTotal)
    container.CategoryTotal:HookScript("OnEnter", function() CategoryTotal(panel) end)
    panel:HookScript("OnShow", Refresh)
end

function P.RefreshWorldStockView()
    local panel = HouseEditorFrame and HouseEditorFrame.StoragePanel
    if stockView and panel ~= stockView.panel then ClearView() end
    if not panel or not panel.catalogSearcher or not P.GetWorldStock then return end
    if not notices[panel] then
        if not P.GetWorldStock() then return end
        Observe(panel)
    end
    Refresh(panel)
end
