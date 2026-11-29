local _, ns = ...
local Lib = ns.NNL or LibStub("NobleNextLib-1.0")
local Widgets = Lib.Widgets
local Bridge = {}
ns.MogItBridge = Bridge

local slots = {
    head="HeadSlot", shoulders="ShoulderSlot", lshoulder="ShoulderSlot", back="BackSlot",
    chest="ChestSlot", shirt="ShirtSlot", tabard="TabardSlot", wrists="WristSlot", hands="HandsSlot",
    waist="WaistSlot", legs="LegsSlot", feet="FeetSlot", mainhand="MainHandSlot", offhand="SecondaryHandSlot",
}
local clothing = {"chest", "shirt", "waist", "legs", "tabard"}
local labels = {chest="Торс", shirt="Рубашка", waist="Пояс", legs="Ноги", tabard="Накидка"}
local inventorySlots = {
    INVTYPE_HEAD="head", INVTYPE_SHOULDER="shoulders", INVTYPE_CLOAK="back", INVTYPE_CHEST="chest", INVTYPE_ROBE="chest",
    INVTYPE_BODY="shirt", INVTYPE_TABARD="tabard", INVTYPE_WRIST="wrists", INVTYPE_HAND="hands", INVTYPE_WAIST="waist",
    INVTYPE_LEGS="legs", INVTYPE_FEET="feet", INVTYPE_WEAPON="mainhand", INVTYPE_2HWEAPON="mainhand",
    INVTYPE_WEAPONMAINHAND="mainhand", INVTYPE_RANGED="mainhand", INVTYPE_RANGEDRIGHT="mainhand",
    INVTYPE_THROWN="mainhand", INVTYPE_SHIELD="offhand", INVTYPE_WEAPONOFFHAND="offhand", INVTYPE_HOLDABLE="offhand",
}
local mog, module, active, eventFrame
-- 12.1.5 moved the slot metadata lookup into C_PaperDollInfo.
local inventorySlot = (C_PaperDollInfo and C_PaperDollInfo.GetInventorySlotInfo) or GetInventorySlotInfo
local unlinked
local generation, queued, rebuilding = 0, false, false
local itemRequestLimit = 24
local requestedItems, pendingItems = {}, 0
local cards = setmetatable({}, {__mode="k"})
local fittings = setmetatable({}, {__mode="k"})
local projected = setmetatable({}, {__mode="k"})
local restoring = false
local renderCard, renderFitting, detach
local fittingModels = setmetatable({}, {__mode="k"})
local fittingCache = setmetatable({}, {__mode="k"})
local stripLayout
-- Raw appearance/source scans are expensive (thousands of C++ calls plus synchronous
-- TRANSMOG_COLLECTION_* updates), so they are cached per slot/category combination.
-- Only the cheap name filter runs on subsequent builds or search keystrokes.
local rawCache = {}

local function sourceInfo(source)
    local api = C_TransmogCollection
    local info = source and api and api.GetSourceInfo and api.GetSourceInfo(source)
    if not (info and info.itemID and info.itemModID) then return end
    -- Preview-only carriers are internal projection data, not selectable clothes.
    if info.itemID >= 1850000 and info.itemID < 1857815 then
        if source == info.itemID and info.itemModID == 0 then return end
        local index = info.visualID and source - 500000 - info.visualID * 5
        if index and index >= 0 and index < 5 and info.itemID == 1850000 + math.floor(info.visualID / 128) * 5 + index
            and info.itemModID == 1 + info.visualID % 128 then return end
    end
    return info
end

local function remember(source)
    local info = sourceInfo(source)
    if not info then return end
    NobleNextCharDB = NobleNextCharDB or {}
    NobleNextCharDB.mogitSources = NobleNextCharDB.mogitSources or {}
    NobleNextCharDB.mogitSources[info.itemID .. ":" .. info.itemModID] = source
    return info
end

function Bridge:GetSourceID(item, variant)
    item, variant = tonumber(item), tonumber(variant)
    if not item or not variant then return end
    local saved = NobleNextCharDB and NobleNextCharDB.mogitSources
    local source = saved and saved[item .. ":" .. variant]
    local info = sourceInfo(source)
    if info and info.itemID == item and info.itemModID == variant then return source end
    local legacy = _G.MogIt and _G.MogIt.db and _G.MogIt.db.profile and _G.MogIt.db.profile.nobleNextSources
    source = legacy and legacy[item .. ":" .. variant]
    info = sourceInfo(source)
    if info and info.itemID == item and info.itemModID == variant then return source end
    if not (C_TransmogCollection and C_TransmogCollection.GetItemInfo) then return end
    local _, base = C_TransmogCollection.GetItemInfo(item)
    info = sourceInfo(base)
    if info and info.itemID == item and info.itemModID == variant then return base end
end

function Bridge:IsAvailable()
    local candidate = _G.MogIt
    if type(candidate) ~= "table" then return false, "Для выбора из каталога включите MogIt." end
    if candidate.moduleVersion ~= 3 then return false, "Эта версия API MogIt пока не поддерживается интеграцией." end
    for _, key in ipairs({"RegisterModule", "SetModule", "BuildList", "UpdateScroll", "GetModule", "CreateModelFrame"}) do
        if type(candidate[key]) ~= "function" then return false, "MogIt ещё не завершил загрузку." end
    end
    local registered = candidate:GetModule("NobleNext")
    if registered and (candidate ~= mog or registered ~= module) then
        return false, "Имя модуля NobleNext в MogIt уже занято другим дополнением."
    end
    if not (candidate.frame and candidate.models and C_TransmogCollection and C_TransmogCollection.GetCategoryAppearances
        and C_TransmogCollection.GetAppearanceSources and C_TransmogCollection.GetSourceInfo
        and TransmogUtil and TransmogUtil.GetTransmogLocation and Enum and Enum.TransmogType) then
        return false, "Каталог MogIt недоступен в этом клиенте."
    end
    return true
end

local function isActive()
    return active and mog and mog.active == module
end

local function later(callback, delay)
    if C_Timer and C_Timer.After then C_Timer.After(delay or 0, callback) else callback() end
end

local function schedule(rebuild, delay)
    if not isActive() or rebuilding then return end
    active.rebuild = active.rebuild or rebuild
    if queued then return end
    queued = true
    local token = generation
    later(function()
        if token ~= generation then
            -- A stale timer must always release the queue. Forgetting this after a
            -- catalogue reopen used to leave schedule() stuck forever.
            queued = false
            return
        end
        queued = false
        if not isActive() then return end
        local needsList = active.rebuild
        active.rebuild = false
        if needsList then
            -- In 12.1.5 the collection APIs synchronously emit TRANSMOG_* updates
            -- while building. Without this guard each synchronous event re-arms a
            -- fresh full rebuild for the next frame: 1 scan/frame => ~9 FPS.
            rebuilding = true
            local ok, err = pcall(function() mog:BuildList() end)
            rebuilding = false
            if not ok then error(err, 0) end
        else
            Bridge:Refresh(true)
        end
    end, delay)
end

local function requestName(item)
    if requestedItems[item] or pendingItems>=itemRequestLimit or not (C_Item and C_Item.RequestLoadItemDataByID) then return end
    requestedItems[item]=true
    pendingItems=pendingItems+1
    C_Item.RequestLoadItemDataByID(item)
end

local function pumpMetadata()
    if not isActive() or not active.search:match("%S") then return end
    while pendingItems<itemRequestLimit and active.nextMetadata<=#active.metadataQueue do
        local item=active.metadataQueue[active.nextMetadata]
        active.nextMetadata=active.nextMetadata+1
        requestName(item)
    end
end

local function nameFor(itemID)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)
    if not name and active and not requestedItems[itemID] then
        if pendingItems<itemRequestLimit then requestName(itemID)
        elseif not active.queuedItems[itemID] then
            active.queuedItems[itemID]=true
            active.metadataQueue[#active.metadataQueue+1]=itemID
        end
    end
    return name
end

local function itemName(info)
    return nameFor(info.itemID)
end

local function categories(key)
    local result, seen = {}, {}
    local function add(slot)
        local location = TransmogUtil.GetTransmogLocation(slots[slot]:upper(), Enum.TransmogType.Appearance, slot == "lshoulder")
        local category = location and location:GetArmorCategoryID()
        if category and not seen[category] then
            seen[category] = true
            result[#result+1] = {id=category, location=location}
        end
    end
    if key == "mainhand" or key == "offhand" then
        local range = Enum.TransmogCollectionTypeMeta
        if not (range and C_TransmogCollection.GetCategoryInfo) then return result end
        for id=range.MinValue,range.MaxValue do
            local _, weapon, _, main, off, ranged = C_TransmogCollection.GetCategoryInfo(id)
            if weapon and (key == "mainhand" and (main or ranged) or key == "offhand" and off) then result[#result+1] = {id=id} end
        end
    elseif labels[key] and active.clothingFilter == "all" then
        for _, slot in ipairs(clothing) do add(slot) end
    else add(labels[key] and active.clothingFilter or key) end
    return result
end

local function lowerName(text)
    return text:lower():gsub("\208[\144-\175]", function(letter)
        local byte = letter:byte(2)
        return byte < 160 and string.char(208, byte+32) or string.char(209, byte-32)
    end):gsub("Ё", "ё")
end

local function catalogKey(slot, categoryList)
    local parts = {slot}
    for _, category in ipairs(categoryList) do parts[#parts+1] = category.id end
    return table.concat(parts, ":")
end

-- The only place that touches the heavy C++ collection API. Runs once per
-- slot/category combination and returns already sorted rows of
-- {visual=visualID, ids={sourceID...}, items={itemID...}}.
local function scanCatalog(categoryList)
    local rows, byVisual, seen = {}, {}, {}
    for _, category in ipairs(categoryList) do
        for _, visual in ipairs(C_TransmogCollection.GetCategoryAppearances(category.id, category.location) or {}) do
            -- Upstream MogIt only lists appearances displayable on the player. Mocks
            -- may omit the flag entirely, so only an explicit false is skipped.
            if not visual.isHideVisual and visual.canDisplayOnPlayer ~= false then
                for _, source in ipairs(C_TransmogCollection.GetAppearanceSources(visual.visualID, category.id, category.location) or {}) do
                    local id = source.sourceID
                    local info = sourceInfo(id)
                    if info and not seen[id] then
                        seen[id] = true
                        local row = byVisual[visual.visualID]
                        if not row then
                            row = {visual=visual.visualID, ids={}, items={}}
                            byVisual[visual.visualID] = row
                            rows[#rows+1] = row
                        end
                        row.ids[#row.ids+1] = id
                        row.items[#row.items+1] = info.itemID
                    end
                end
            end
        end
    end
    table.sort(rows, function(a,b) return a.visual < b.visual end)
    for _, row in ipairs(rows) do
        local sources = {}
        for index = 1, #row.ids do sources[index] = {row.ids[index], row.items[index]} end
        table.sort(sources, function(a,b) return a[1] < b[1] end)
        for index = 1, #sources do row.ids[index], row.items[index] = sources[index][1], sources[index][2] end
    end
    return rows
end

-- Cheap filter over the cached scan; no GetCategoryAppearances/GetAppearanceSources/
-- GetSourceInfo calls happen here. Empty searches only copy the raw rows.
local function filterCatalog(raw, query)
    local rows = {}
    if query == "" then
        for _, rawRow in ipairs(raw) do
            local row = {visual=rawRow.visual}
            for index = 1, #rawRow.ids do row[#row+1] = rawRow.ids[index] end
            rows[#rows+1] = row
        end
        return rows
    end
    for _, rawRow in ipairs(raw) do
        local row
        for index = 1, #rawRow.ids do
            local name = nameFor(rawRow.items[index])
            if name and lowerName(name):find(query, 1, true) then
                row = row or {visual=rawRow.visual}
                row[#row+1] = rawRow.ids[index]
            end
        end
        if row then rows[#rows+1] = row end
    end
    return rows
end

function Bridge:ClearCatalogCache()
    for key in pairs(rawCache) do rawCache[key] = nil end
end

local function buildList()
    if not active then return unlinked and unlinked.rows or {} end
    local categoryList = categories(active.slot)
    local cacheKey = catalogKey(active.slot, categoryList)
    local raw = rawCache[cacheKey]
    if not raw then
        raw = scanCatalog(categoryList)
        rawCache[cacheKey] = raw
    end
    local rows = filterCatalog(raw, lowerName(active.search):match("^%s*(.-)%s*$"))
    if module.strip then module.strip.status:SetText(#rows == 0 and "Нет обликов по выбранным условиям. Данные могут ещё загружаться." or "") end
    return rows
end

local function clearFitting(preview)
    local pick = fittings[preview]
    if not pick then return end
    fittings[preview] = nil
    local button = preview.slots and preview.slots[pick.nativeSlot]
    if button and button.icon then
        local _, empty = inventorySlot(pick.nativeSlot)
        button.icon:SetTexture(button.item and C_Item.GetItemIconByID(button.item) or empty)
    end
end

local function restoreFitting(preview)
    clearFitting(preview)
    projected[preview] = nil
    local frame = preview and preview.model
    if frame and frame.model then fittingCache[frame.model] = nil end
    if frame and frame.model and frame.Undress and mog and mog.DressFromPreview then
        restoring = true
        local ok, err = pcall(function()
            frame:Undress()
            frame.model._nnDressSignature = nil
            mog.DressFromPreview(frame, preview)
        end)
        restoring = false
        if not ok then error(err) end
    end
end

renderFitting = function(preview, force)
    if restoring or not isActive() or not (preview and preview == mog.activePreview and preview:IsVisible()) then return end
    if preview.SetFrameStrata and (not preview.GetFrameStrata or preview:GetFrameStrata() ~= "HIGH") then
        preview:SetFrameStrata("HIGH")
    end
    local model = preview.model and preview.model.model
    if not model then return end
    local firstAttach = not fittingModels[model]
    if firstAttach then
        fittingModels[model] = true
        -- Ensure newly created MogIt preview DressUpModels initialize their player
        -- unit/skin cleanly before Undress/SetItemTransmogInfo (prevents black skin in 12.1.5).
        if model.SetUnit then pcall(model.SetUnit, model, "player") end
        Widgets.BindModelReady(model, function() fittingCache[model]=nil;model._nnDressSignature=nil;renderFitting(preview) end)
    end
    local ready = (not model.IsVisible or model:IsVisible()) and (not model.IsGeoReady or model:IsGeoReady())
    if not ready then
        model._nnPendingProjection = true
        return nil
    end
    local overrides = {}
    for key, native in pairs(slots) do
        if key ~= "lshoulder" then
            local button = preview.slots and preview.slots[native]
            if button and button.item and mog.GetSourceFromItem then overrides[key] = mog:GetSourceFromItem(button.item) end
        end
    end
    local pick = fittings[preview]
    if pick and pick.generation == generation then overrides[pick.slot] = pick.source end
    if force then model._nnDressSignature = nil;fittingCache[model]=nil end
    local parts={generation,active.revision}
    local keys={};for key in pairs(overrides) do keys[#keys+1]=key end;table.sort(keys)
    for _,key in ipairs(keys) do parts[#parts+1]=key..":"..overrides[key] end
    local signature=table.concat(parts,";")
    local cached=fittingCache[model]
    if cached and cached.signature==signature then return cached.status end
    projected[preview] = true
    local status=active.draw(model, nil, overrides)
    fittingCache[model]={signature=signature,status=status}
    return status
end

local function previewSource(source)
    local info = remember(source)
    if not info then return end
    if not isActive() then
        if mog and mog.AddToPreview then
            local link=mog.GetItemLinkFromSource and mog:GetItemLinkFromSource(source) or "item:"..info.itemID
            mog:AddToPreview(link)
        end
        return
    end
    if not (mog.GetPreview and mog.view) then return end
    local preview = mog:GetPreview()
    if not preview then return end
    clearFitting(preview)
    local native = slots[active.slot]
    fittings[preview] = {slot=active.slot, nativeSlot=native, source=source, generation=generation}
    local button = preview.slots and preview.slots[native]
    if button and button.icon then button.icon:SetTexture(C_Item.GetItemIconByID(info.itemID)) end
    if ShowUIPanel then ShowUIPanel(mog.view) end
    -- Render MogIt preview frames on a higher strata than the catalogue so their
    -- 3D DressUpModels do not share a depth buffer and clip through each other.
    if preview.SetFrameStrata then preview:SetFrameStrata("HIGH") end
    if preview.Show then preview:Show() end
    if mog.ActivatePreview then mog:ActivatePreview(preview) end
    if renderFitting(preview) == nil then
        local token = generation
        local function retryFitting()
            if token == generation and isActive() then renderFitting(preview) end
        end
        later(retryFitting, 0.05)
        later(retryFitting, 0.25)
    end
end

local function choose(source)
    if not isActive() then return end
    local info = remember(source)
    if info then active.callback(info.itemID, info.itemModID) end
end

local function ordinarySource(frame)
    if not (mog and mog.active and (mog.active.base or mog.active==module and unlinked)
        and frame.type == "catalogue" and frame.data) then return end
    local data = frame.data
    -- Native Item_OnClick cycles the items but leaves data.sourceID at value[1].
    return type(data.value) == "table" and data.value[data.cycle or 1] or nil
end

local function ordinarySlot(info)
    if not (info and C_Item and C_Item.GetItemInfoInstant) then return end
    local _, _, _, inventory = C_Item.GetItemInfoInstant(info.itemID)
    return inventorySlots[inventory]
end

local function wear(source, slot)
    local info = remember(source)
    if info and ns.WearDisplayItem then
        slot = isActive() and active.slot or slot or ordinarySlot(info)
        if slot then ns.WearDisplayItem(slot, info.itemID, info.itemModID) end
    end
end

local function bindCard(frame)
    if cards[frame] then return cards[frame] end
    local overlay = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    overlay:SetAllPoints(frame)
    if overlay.SetFrameLevel and frame.GetFrameLevel then overlay:SetFrameLevel(frame:GetFrameLevel()+3) end
    overlay:SetBackdrop({edgeFile="Interface\\Tooltips\\UI-Tooltip-Border",edgeSize=8})
    local record = {overlay=overlay, frame=frame}
    cards[frame] = record
    record.wear = Widgets.CreateButton(overlay, {text="Надеть", width=64, height=20, variant="primary",onClick=function()
        wear(isActive() and frame.data.sourceID or ordinarySource(frame))
    end})
    record.preview = Widgets.CreateButton(overlay, {text="В примерочную", width=102, height=20,onClick=function()
        previewSource(isActive() and frame.data.sourceID or ordinarySource(frame))
    end})
    record.label = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    record.label:SetPoint("BOTTOMLEFT", 4, 5);record.label:SetPoint("BOTTOMRIGHT", -4, 5);record.label:SetWordWrap(false)
    record.badge = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    record.badge:SetPoint("TOPRIGHT", -5, -52);record.badge:SetText("В черновике")
    local function layout()
        record.wear:ClearAllPoints();record.wear:SetPoint("TOPLEFT", 4, -4)
        record.preview:ClearAllPoints()
        if frame:GetWidth() >= 180 then record.preview:SetPoint("LEFT", record.wear, "RIGHT", 4, 0)
        else record.preview:SetPoint("TOPLEFT", 4, -28) end
    end
    frame:HookScript("OnSizeChanged", layout)
    frame:HookScript("OnShow", function() renderCard(frame) end)
    Widgets.BindModelReady(frame.model, function()
        record.projection=nil;record.ordinarySource=nil
        renderCard(frame)
    end)
    layout()
    return record
end

renderCard = function(frame)
    local record = cards[frame]
    if not record then return end
    local bound = isActive()
    local source = bound and record.generation == generation and frame.data.sourceID or not bound and ordinarySource(frame)
    local info = sourceInfo(source)
    if not info then record.overlay:Hide();return end
    record.overlay:Show()
    record.preview:Show()
    record.preview:SetEnabled(bound or type(mog.AddToPreview)=="function")
    record.wear:SetEnabled(bound or ordinarySlot(info) ~= nil)
    local selected = bound and active.options.isDraft and active.options.isDraft(info.itemID, info.itemModID) or false
    record.badge:SetShown(selected)
    local palette = Lib.Theme.Palette
    if palette then record.overlay:SetBackdropBorderColor(unpack(selected and palette.borderAccent or palette.borderDefault)) end
    local model = frame.model
    local ready = (not model.IsVisible or model:IsVisible()) and (not model.IsGeoReady or model:IsGeoReady())
    local status
    if ready then
        if bound then
            local key=generation..":"..active.revision..":"..source
            if not record.projection or record.projection.key~=key then
                record.projection={key=key,status=active.draw(model,source)}
            end
            status=record.projection.status
        else
            if record.ordinarySource ~= source then
                -- TryOn may itself emit OnModelLoaded on the following frame.
                -- A ready callback must not continuously reapply that same source.
                record.ordinarySource = source
                model._nnDressSignature = nil
                if model.TryOn then model:TryOn(source) end
            end
            status = true
        end
    end
    record.pending = not ready or status == nil
    record.label:SetText(info.itemID .. ":" .. info.itemModID .. (status == false and " (!)" or record.pending and " ..." or ""))
end

local function selectSource(frame, index)
    local data = frame.data
    data.cycle, data.sourceID = index, data.sources[index]
    data.item = data.items[index]
    local context=active or unlinked
    context.selected[data.group] = data.sourceID
    local record = bindCard(frame)
    record.generation, record.source = generation, data.sourceID
    if not active then
        if record.ordinarySource~=data.sourceID and frame.ApplyDress then frame:ApplyDress() end
    end
    renderCard(frame)
end

local function frameUpdate(_, frame, value)
    local context=active or unlinked
    if not context or mog.active~=module then return end
    local data = frame.data
    data.group=value.visual or table.concat(value,",")
    data.items, data.sources = {}, {}
    for _, source in ipairs(value) do
        local info = sourceInfo(source)
        if info then
            data.sources[#data.sources+1] = source
            data.items[#data.items+1] = mog.GetItemLinkFromSource and mog:GetItemLinkFromSource(source) or "item:" .. info.itemID
        end
    end
    if #data.sources == 0 then if cards[frame] then cards[frame].overlay:Hide() end;return end
    local index=1
    for i,source in ipairs(data.sources) do if source==context.selected[data.group] then index=i;break end end
    selectSource(frame, index)
end

local function onClick(_, frame, button)
    if not isActive() then
        if unlinked and mog.Item_OnClick then mog.Item_OnClick(frame,button,frame.data) end
        return
    end
    if not isActive() or not frame.data.sourceID then return end
    if button == "LeftButton" then
        if IsAltKeyDown and IsAltKeyDown() then choose(frame.data.sourceID)
        elseif IsControlKeyDown and IsControlKeyDown() then previewSource(frame.data.sourceID)
        elseif IsShiftKeyDown and IsShiftKeyDown() and HandleModifiedItemClick then HandleModifiedItemClick(frame.data.item)
        else selectSource(frame, frame.data.cycle % #frame.data.sources + 1) end
    elseif button == "RightButton" then previewSource(frame.data.sourceID) end
end

local function onEnter(_, frame)
    local info = frame.data and sourceInfo(isActive() and frame.data.sourceID or ordinarySource(frame))
    if not info or not GameTooltip then return end
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    GameTooltip:SetText(itemName(info) or ("#"..info.itemID))
    GameTooltip:AddLine(info.itemID .. ":" .. info.itemModID, 0.95, 0.90, 0.80)
    GameTooltip:AddLine("Alt + ЛКМ - примерить в NobleNext. ПКМ - в примерочную MogIt.", 0.8, 0.75, 0.65, true)
    GameTooltip:Show()
end

local function restoreStripLayout()
    if not stripLayout then return end
    local inset=mog.frame.Inset
    inset:ClearAllPoints()
    for _,point in ipairs(stripLayout.points) do inset:SetPoint(unpack(point)) end
    for frame,height in pairs(stripLayout.heights) do frame:SetHeight(height) end
    stripLayout=nil
end

local function layoutStrip(nativeUpdate)
    if not (isActive() and module.strip and mog.frame.Inset) then return end
    local inset=mog.frame.Inset
    if not stripLayout then
        stripLayout={points={},heights=setmetatable({}, {__mode="k"})}
        local count=inset.GetNumPoints and inset:GetNumPoints() or 1
        for i=1,count do stripLayout.points[#stripLayout.points+1]={inset:GetPoint(i)} end
    end
    inset:ClearAllPoints()
    for _,point in ipairs(stripLayout.points) do
        local shifted={unpack(point)}
        if shifted[1]:find("TOP",1,true) then shifted[5]=(shifted[5] or 0)-92 end
        inset:SetPoint(unpack(shifted))
    end
    local _,nativeHeight=mog:GetModelSize()
    local rows=mog.db and mog.db.profile and mog.db.profile.rows or 1
    for _,frame in ipairs(mog.models) do
        if nativeUpdate or not stripLayout.heights[frame] then
            stripLayout.heights[frame]=nativeUpdate and nativeHeight or frame:GetHeight()
        end
        frame:SetHeight(math.max(60,stripLayout.heights[frame]-92/rows))
    end
end

local function createStrip()
    local strip = CreateFrame("Frame", nil, mog.frame, "BackdropTemplate")
    Lib.Theme.Apply(strip, "card")
    strip:SetClampedToScreen(true)
    strip:SetPoint("TOPLEFT", mog.frame, "TOPLEFT", 10, -62)
    strip:SetPoint("TOPRIGHT", mog.frame, "TOPRIGHT", -28, -62)
    strip:SetHeight(92)
    strip.label = strip:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    strip.label:SetPoint("TOPLEFT", 10, -8);strip.label:SetPoint("TOPRIGHT", -10, -8);strip.label:SetJustifyH("LEFT");strip.label:SetWordWrap(false)
    strip.apply = Widgets.CreateButton(strip, {text="Применить черновик",width=150,height=22,variant="primary",onClick=function()
        if isActive() and active.options.apply then active.options.apply() end
    end})
    strip.apply:SetPoint("TOPLEFT", 10, -30)
    strip.detach = Widgets.CreateButton(strip, {text="Сбросить привязку",width=142,height=22,variant="subtle",onClick=function() detach(true,true) end})
    strip.detach:SetPoint("LEFT", strip.apply, "RIGHT", 6, 0)
    strip.search = Widgets.CreateEditBox(strip, {width=160,height=22,clearable=true})
    strip.search:SetPoint("TOPLEFT", 10, -58)
    strip.searchHint = strip.search:CreateFontString(nil,"OVERLAY","GameFontDisableSmall")
    strip.searchHint:SetPoint("LEFT",6,0);strip.searchHint:SetText("Поиск по слоту...")
    strip.search:HookScript("OnEditFocusGained",function() strip.searchHint:Hide() end)
    strip.search:HookScript("OnEditFocusLost",function() strip.searchHint:SetShown(strip.search:GetText()=="") end)
    Widgets.SetTooltip(strip.search, "Поиск по слоту...")
    strip.search:SetScript("OnTextChanged", function(self)
        strip.searchHint:SetShown(self:GetText()=="" and (not self.HasFocus or not self:HasFocus()))
        if active and not active.settingSearch then
            active.search=self:GetText();active.metadataQueue={};active.queuedItems={};active.nextMetadata=1
            -- Soft debounce: typing must not trigger a catalogue rebuild per keystroke.
            schedule(true, 0.15)
        end
    end)
    strip.category = Widgets.CreateDropdown(strip, {width=156,defaultText="Все слоты одежды",menu=function(_,root)
        if not active then return end
        local function add(key,label)
            root:CreateRadio(label,function() return active and active.clothingFilter==key end,function()
                if active then
                    active.clothingFilter=key;active.metadataQueue={};active.queuedItems={};active.nextMetadata=1
                    schedule(true)
                end
            end)
        end
        add("all","Все слоты одежды")
        for _, key in ipairs(clothing) do add(key,labels[key]) end
    end})
    strip.category:SetPoint("LEFT", strip.search, "RIGHT", 8, 0)
    strip.status = strip:CreateFontString(nil,"OVERLAY","GameFontDisableSmall")
    strip.status:SetPoint("LEFT", strip.category,"RIGHT",8,0);strip.status:SetPoint("RIGHT",strip,"RIGHT",-8,0);strip.status:SetWordWrap(true)
    module.strip = strip
end

detach = function(restore, keepCards)
    if not active then
        local previous=unlinked
        unlinked=nil
        if restore and previous and mog.active==module then mog:SetModule(previous.module,previous.label or "MogIt") end
        return
    end
    local previous = active
    local rows=mog.list
    active=nil;generation=generation+1;queued=false
    if module.strip then module.strip:Hide() end
    restoreStripLayout()
    for _, record in pairs(cards) do record.overlay:Hide() end
    for preview in pairs(projected) do restoreFitting(preview) end
    for preview in pairs(fittings) do clearFitting(preview) end
    if restore and mog.active == module then mog:SetModule(previous.module, previous.label or "MogIt") end
    if keepCards and (#mog.list==0 or not mog.active) then
        unlinked={rows=rows,selected=previous.selected,module=previous.module,label=previous.label}
        for _,record in pairs(cards) do record.ordinarySource=nil end
        mog:SetModule(module,"MogIt")
    end
    if restore then
        for _,frame in ipairs(mog.models) do
            if ordinarySource(frame) then bindCard(frame);renderCard(frame) end
        end
    end
    if restore and previous.point and not previous.moved then
        mog.frame:ClearAllPoints();mog.frame:SetPoint(unpack(previous.point))
    end
end

local function install(candidate)
    if mog == candidate and module then return end
    mog = candidate
    module = mog:RegisterModule("NobleNext", mog.moduleVersion, {
        label="NobleNext",BuildList=buildList,FrameUpdate=frameUpdate,OnClick=onClick,OnEnter=onEnter,
        Unlist=function() detach(false);unlinked=nil end,filters={},sorting={},sorts={},
        Help={"Alt + ЛКМ - примерить в NobleNext", "ЛКМ - следующий вариант", "ПКМ - в примерочную MogIt"},
    })
    mog.frame:HookScript("OnHide", function() detach(true) end)
    mog.frame:HookScript("OnMouseDown", function() if active then active.moved=true end end)
    if hooksecurefunc then
        if mog.UpdateGUI then hooksecurefunc(mog,"UpdateGUI",function() if isActive() then layoutStrip(true);schedule(false) end end) end
        hooksecurefunc(mog,"ModelUpdate",function(_,frame)
            if not isActive() and mog.active~=module and ordinarySource(frame) then
                local record = bindCard(frame)
                record.ordinarySource = nil
                renderCard(frame)
            end
        end)
        if mog.Item_OnClick then hooksecurefunc(mog,"Item_OnClick",function(frame)
            if not isActive() and ordinarySource(frame) then
                if unlinked and mog.active==module then unlinked.selected[frame.data.group]=ordinarySource(frame) end
                bindCard(frame);renderCard(frame)
            end
        end) end
        if mog.ActivatePreview then hooksecurefunc(mog,"ActivatePreview",function(_,preview) renderFitting(preview,true) end) end
        if mog.DressFromPreview then hooksecurefunc(mog,"DressFromPreview",function(_,preview) renderFitting(preview,true) end) end
        if mog.view and mog.view.AddItem then hooksecurefunc(mog.view,"AddItem",function(item,preview,forceSlot)
            local pick = fittings[preview]
            if pick then
                local _, _, _, inventory = C_Item.GetItemInfoInstant(item)
                local key = inventorySlots[inventory]
                if pick.nativeSlot == (forceSlot or key and slots[key]) then clearFitting(preview) end
            end
            renderFitting(preview,true)
        end) end
        if mog.view and mog.view.DelItem then hooksecurefunc(mog.view,"DelItem",function(slot,preview)
            local pick=fittings[preview];if pick and pick.nativeSlot==slot then clearFitting(preview) end
            renderFitting(preview,true)
        end) end
    end
    -- Deliberately NOT registered: TRANSMOG_COLLECTION_UPDATED,
    -- TRANSMOG_COLLECTION_ITEM_UPDATE, TRANSMOG_COLLECTION_SOURCE_ADDED and
    -- TRANSMOG_SEARCH_UPDATED. The catalogue build does not depend on isCollected,
    -- and in 12.1.5 buildList() itself synchronously emits those events, so
    -- subscribing to them causes an endless one-full-rebuild-per-frame loop (~9 FPS
    -- and tens of MB of garbage). Standard MogIt does not rebuild on them either.
    for _, event in ipairs({"ITEM_DATA_LOAD_RESULT","GET_ITEM_INFO_RECEIVED"}) do
        pcall(eventFrame.RegisterEvent,eventFrame,event)
    end
end

function Bridge:Open(slot,callback,drawCard,options)
    local available = self:IsAvailable()
    if not available or not slots[slot] or type(callback)~="function" or type(drawCard)~="function" then return false end
    install(_G.MogIt)
    -- Every catalogue session starts from a fresh scan (items/collection state may
    -- have changed since the previous session); within the session the raw scan is
    -- reused by repeated builds and search keystrokes. Bridge:ClearCatalogCache()
    -- exposes the same reset explicitly.
    self:ClearCatalogCache()
    local previous = active
    local previousUnlinked=unlinked
    local previousModule
    if previous then previousModule=previous.module
    elseif previousUnlinked then previousModule=previousUnlinked.module
    else previousModule=mog.active end
    unlinked=nil
    local point = previous and previous.point or (mog.frame.GetPoint and {mog.frame:GetPoint()})
    for preview in pairs(projected) do restoreFitting(preview) end
    for preview in pairs(fittings) do clearFitting(preview) end
    generation=generation+1;queued=false
    active={slot=slot,callback=callback,draw=drawCard,options=options or {},revision=0,selected={},search="",
        clothingFilter="all",
        metadataQueue={},queuedItems={},nextMetadata=1,
        module=previousModule,point=point,moved=previous and previous.moved,
        label=previous and previous.label or previousUnlinked and previousUnlinked.label or mog.frame.path and mog.frame.path:GetText()}
    if not module.strip then createStrip() end
    module.strip.label:SetText("Подбор для ячейки: " .. (active.options.label or slot))
    module.strip.apply:SetEnabled(type(active.options.apply)=="function")
    active.settingSearch=true
    module.strip.search:SetText("")
    active.settingSearch=nil
    module.strip.category:SetShown(labels[slot]~=nil);module.strip.category:GenerateMenu()
    local owner = active.options.owner
    if not active.moved and owner and owner.GetRight and UIParent and UIParent.GetWidth and mog.frame.GetEffectiveScale then
        local unit = UIParent:GetEffectiveScale()
        local right = owner:GetRight() * owner:GetEffectiveScale() / unit
        local needed = mog.frame:GetWidth() * mog.frame:GetEffectiveScale() / unit
        if UIParent:GetWidth() - right >= needed + 12 then
            mog.frame:ClearAllPoints();mog.frame:SetPoint("TOPLEFT", owner, "TOPRIGHT", 6, -96)
        end
    end
    mog.frame:Show();module.strip:Show()
    mog:SetModule(module,"NobleNext - "..(active.options.label or slot))
    layoutStrip()
    renderFitting(mog.activePreview,true)
    local token=generation
    local function refreshPending()
        if token==generation and isActive() then Bridge:Refresh(true) end
    end
    later(refreshPending,0.05)
    later(refreshPending,0.25)
    return true
end

function Bridge:Refresh(pendingOnly, models)
    if not isActive() then return end
    if not pendingOnly then active.revision=active.revision+1 end
    for _, frame in ipairs(mog.models) do
        local record=cards[frame]
        if models and models[frame.model] and record and record.pending then record.projection=nil end
        if record and (not frame.IsVisible or frame:IsVisible()) and (not pendingOnly or record.pending) then renderCard(frame) end
    end
    local preview = mog.activePreview
    local model = preview and preview.model and preview.model.model
    if models and models[model] then fittingCache[model]=nil end
    if not pendingOnly or model and model._nnPendingProjection then renderFitting(preview) end
end

function Bridge:Close()
    detach(true)
end

-- A listener is sufficient at startup; catalogue/strip controls are created on demand.
eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:SetScript("OnEvent", function(_,event,item,success)
    if event == "ADDON_LOADED" or event == "PLAYER_LOGIN" then
        -- A new character/session must not reuse another character's catalog scan.
        if event == "PLAYER_LOGIN" then Bridge:ClearCatalogCache() end
        if Bridge:IsAvailable() then install(_G.MogIt) end
        return
    end
    if event=="ITEM_DATA_LOAD_RESULT" or event=="GET_ITEM_INFO_RECEIVED" then
        if requestedItems[item] ~= true then return end
        requestedItems[item]=success == false and "failed" or "loaded"
        pendingItems = pendingItems - 1
        pumpMetadata()
        if success~=false and isActive() and active.search:match("%S") then schedule(true, 0.25) end
        return
    end
end)
