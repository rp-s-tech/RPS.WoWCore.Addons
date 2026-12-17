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
local unlinked
local generation, queued, rebuilding = 0, false, false
local itemRequestLimit = 24
local requestedItems, pendingItems = {}, 0
local cards = setmetatable({}, {__mode="k"})
local renderCard, detach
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
    text = tostring(text or "")
    return (text:gsub("[A-Z]", function(c)
        return string.char(c:byte() + 32)
    end):gsub("\208[\144-\175]", function(letter)
        local byte = letter:byte(2)
        return byte < 160 and string.char(208, byte+32) or string.char(209, byte-32)
    end):gsub("Ё", "ё"))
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
                            row = {visual=visual.visualID, ids={}, items={}, names={}}
                            byVisual[visual.visualID] = row
                            rows[#rows+1] = row
                        end
                        row.ids[#row.ids+1] = id
                        row.items[#row.items+1] = info.itemID
                        row.names[#row.names+1] = type(info.name) == "string" and info.name ~= "" and info.name or nil
                    end
                end
            end
        end
    end
    table.sort(rows, function(a,b) return a.visual < b.visual end)
    for _, row in ipairs(rows) do
        local sources = {}
        for index = 1, #row.ids do sources[index] = {row.ids[index], row.items[index], row.names[index]} end
        table.sort(sources, function(a,b) return a[1] < b[1] end)
        for index = 1, #sources do
            row.ids[index], row.items[index], row.names[index] = sources[index][1], sources[index][2], sources[index][3]
        end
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
    local numericQuery = query:match("^%d+$") ~= nil
    for _, rawRow in ipairs(raw) do
        local row
        for index = 1, #rawRow.ids do
            local itemID = rawRow.items[index]
            local matched = numericQuery and tostring(itemID):find(query, 1, true) ~= nil
            if not matched then
                local name = rawRow.names and rawRow.names[index] or nameFor(itemID)
                matched = name ~= nil and lowerName(name):find(query, 1, true) ~= nil
            end
            if matched then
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

local function choose(source)
    if not isActive() then return end
    local info = remember(source)
    if info then active.callback(info.itemID, info.itemModID) end
end

-- The integrated catalogue has exactly one fitting room: the NobleNext Transmog
-- window that HOSTS the card models (Wardrobe.lua passes its real mini/shell
-- window as options.owner; the hidden main shell is never used while the module
-- lives in its mini window). Preview actions fill that window's draft instead of
-- spawning separate MogIt "Примерочная 1/2" windows next to it.
local function revealDestination()
    local owner = active and active.options and active.options.owner
    if not (owner and owner.Show and owner.IsShown) then return end
    if not owner:IsShown() then
        -- Only a hidden Transmog window is opened for the preview. An already
        -- visible window is left completely alone (no Show/Raise): the user is
        -- clicking inside MogIt, so the catalogue must stay the active window on
        -- top instead of jumping the Transmog window over it.
        owner:Show()
        if owner.Raise then owner:Raise() end
    end
end

local function schedulePendingRepaint(delay)
    local token = generation
    later(function()
        if token ~= generation or not isActive() then return end
        local pendingModels = {}
        for _, frame in ipairs(mog.models) do
            local record = cards[frame]
            if record and record.pending and record.generation == generation and frame.model then
                frame.model._nnDressSignature = nil
                frame.model._nnDressResult = nil
                pendingModels[frame.model] = true
            end
        end
        if next(pendingModels) then Bridge:Refresh(true, pendingModels) end
    end, delay or 0.55)
end

local function ordinarySlot(info)
    if not (info and C_Item and C_Item.GetItemInfoInstant) then return end
    local _, _, _, inventory = C_Item.GetItemInfoInstant(info.itemID)
    return inventorySlots[inventory]
end

local function previewSource(source)
    if isActive() then
        revealDestination()
        choose(source)
        return
    end
    local info = remember(source)
    if not info then return end
    local slot = ordinarySlot(info)
    if slot and ns.PreviewDisplayItem and ns.PreviewDisplayItem(slot, info.itemID, info.itemModID) then
        return
    end
    if mog and mog.AddToPreview then
        local link = mog.GetItemLinkFromSource and mog:GetItemLinkFromSource(source) or "item:"..info.itemID
        mog:AddToPreview(link)
    end
end

local function ordinarySource(frame)
    if not (mog and mog.active and (mog.active.base or mog.active==module and unlinked)
        and frame.type == "catalogue" and frame.data) then return end
    local data = frame.data
    -- Native Item_OnClick cycles the items but leaves data.sourceID at value[1].
    return type(data.value) == "table" and data.value[data.cycle or 1] or nil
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
    local title = (type(info.name) == "string" and info.name ~= "" and info.name) or itemName(info) or ("#"..info.itemID)
    GameTooltip:SetText(title)
    GameTooltip:AddLine(info.itemID .. ":" .. info.itemModID, 0.95, 0.90, 0.80)
    GameTooltip:AddLine("ЛКМ - следующий вариант. Alt + ЛКМ, Ctrl + ЛКМ или ПКМ - примерить в NobleNext.", 0.8, 0.75, 0.65, true)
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
    strip.search = Widgets.CreateEditBox(strip, {width=200,height=22,clearable=true})
    strip.search:SetPoint("TOPLEFT", 10, -58)
    strip.searchHint = strip.search:CreateFontString(nil,"OVERLAY","GameFontDisableSmall")
    strip.searchHint:SetPoint("LEFT",6,0);strip.searchHint:SetText("Поиск по названию или ID...")
    strip.search:HookScript("OnEditFocusGained",function() strip.searchHint:Hide() end)
    strip.search:HookScript("OnEditFocusLost",function() strip.searchHint:SetShown(strip.search:GetText()=="") end)
    Widgets.SetTooltip(strip.search, "Поиск по названию или ID предмета. Нажмите Enter или «Найти».")
    local function applySearch(immediate)
        if not active or active.settingSearch then return end
        active.search = strip.search:GetText() or ""
        active.metadataQueue = {}; active.queuedItems = {}; active.nextMetadata = 1
        schedule(true, immediate and 0 or 0.45)
        schedulePendingRepaint(immediate and 0.55 or 1.0)
    end
    strip.search:SetScript("OnTextChanged", function(self)
        strip.searchHint:SetShown(self:GetText()=="" and (not self.HasFocus or not self:HasFocus()))
        if active and not active.settingSearch then
            if self:GetText() == "" then applySearch(true) else applySearch(false) end
        end
    end)
    if strip.search.SetScript then
        strip.search:SetScript("OnEnterPressed", function(self)
            if self.ClearFocus then self:ClearFocus() end
            applySearch(true)
        end)
    end
    strip.searchBtn = Widgets.CreateButton(strip, {text="Найти",width=66,height=22,variant="secondary",onClick=function()
        if strip.search.ClearFocus then strip.search:ClearFocus() end
        applySearch(true)
    end})
    strip.searchBtn:SetPoint("LEFT", strip.search, "RIGHT", 4, 0)
    strip.category = Widgets.CreateDropdown(strip, {width=156,defaultText="Все слоты одежды",menu=function(_,root)
        if not active then return end
        local function add(key,label)
            root:CreateRadio(label,function() return active and active.clothingFilter==key end,function()
                if active then
                    active.clothingFilter=key;active.metadataQueue={};active.queuedItems={};active.nextMetadata=1
                    schedule(true)
                    schedulePendingRepaint(0.55)
                end
            end)
        end
        add("all","Все слоты одежды")
        for _, key in ipairs(clothing) do add(key,labels[key]) end
    end})
    strip.category:SetPoint("LEFT", strip.searchBtn, "RIGHT", 8, 0)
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
    -- The catalogue borrowed the Transmog window's strata while it was open.
    if previous.strata and mog.frame.SetFrameStrata then mog.frame:SetFrameStrata(previous.strata) end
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
        Help={"ЛКМ - следующий вариант", "Alt + ЛКМ, Ctrl + ЛКМ или ПКМ - примерить в NobleNext"},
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

-- 12.1.7 can restrict the strata of a frame. Never store or forward a secret.
local function readableStrata(frame)
    if not frame.GetFrameStrata then return nil end
    local ok, value = pcall(frame.GetFrameStrata, frame)
    if ok and not (issecretvalue and issecretvalue(value)) and type(value) == "string" then
        return value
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
    generation=generation+1;queued=false
    active={slot=slot,callback=callback,draw=drawCard,options=options or {},revision=0,selected={},search="",
        clothingFilter="all",
        metadataQueue={},queuedItems={},nextMetadata=1,
        module=previousModule,point=point,moved=previous and previous.moved,
        strata=previous and previous.strata,
        label=previous and previous.label or previousUnlinked and previousUnlinked.label or mog.frame.path and mog.frame.path:GetText()}
    if not module.strip then createStrip() end
    module.strip.label:SetText("Подбор для ячейки: " .. (active.options.label or slot))
    module.strip.apply:SetEnabled(type(active.options.apply)=="function")
    active.settingSearch=true
    module.strip.search:SetText("")
    active.settingSearch=nil
    module.strip.category:SetShown(labels[slot]~=nil);module.strip.category:GenerateMenu()
    local owner = active.options.owner
    -- NobleNextLib owns the 3D Z-buffer discipline: Activate3DHost(mog.frame)
    -- raises the catalogue (and its DressUpModel cards) to ACTIVE_STRATA
    -- ("DIALOG") and demotes every other registered 3D host - the Transmog
    -- window this catalogue belongs to included - back to Window.STRATA
    -- ("HIGH"). Copying the owner's strata here would overwrite that "DIALOG";
    -- with a CharacterFrame-style owner it would even downgrade the catalogue
    -- to "MEDIUM", and two model frames sharing one strata share one depth
    -- buffer and clip. The 0.60s readiness pass below then repaints the first
    -- page from above.
    local windowLib = Lib.Window
    local activate3DHost = windowLib and type(windowLib.Activate3DHost) == "function" and windowLib.Activate3DHost
    if owner or activate3DHost then
        -- Remember the native strata for detach(): Activate3DHost changed it.
        active.strata = active.strata or readableStrata(mog.frame)
    end
    if activate3DHost then
        if mog.frame.SetToplevel then mog.frame:SetToplevel(true) end
    elseif owner then
        -- Fallback without a 3D-host registry (older NobleNextLib and tests):
        -- share the host strata and stay top-level so whichever window is
        -- clicked comes to the front and the catalogue opens above its parent.
        local strata = readableStrata(owner)
        if strata and active.strata and mog.frame.SetFrameStrata then
            mog.frame:SetFrameStrata(strata)
        end
        if mog.frame.SetToplevel then mog.frame:SetToplevel(true) end
    elseif active.strata then
        if mog.frame.SetFrameStrata then mog.frame:SetFrameStrata(active.strata) end
        active.strata=nil
    end
    if not active.moved and owner and owner.GetRight and UIParent and UIParent.GetWidth and mog.frame.GetEffectiveScale then
        local unit = UIParent:GetEffectiveScale()
        local right = owner:GetRight() * owner:GetEffectiveScale() / unit
        local needed = mog.frame:GetWidth() * mog.frame:GetEffectiveScale() / unit
        if UIParent:GetWidth() - right >= needed + 12 then
            mog.frame:ClearAllPoints();mog.frame:SetPoint("TOPLEFT", owner, "TOPRIGHT", 6, -96)
        end
    end
    mog.frame:Show();module.strip:Show()
    if activate3DHost then
        -- Activate AFTER Show: the registered host is raised to "DIALOG" (and
        -- every other 3D window demoted to "HIGH") only once it is visible, so
        -- the catalogue reliably opens above the window it was launched from.
        activate3DHost(mog.frame)
    elseif owner and mog.frame.Raise then
        mog.frame:Raise()
    end
    mog:SetModule(module,"NobleNext - "..(active.options.label or slot))
    layoutStrip()
    local token=generation
    -- Exactly one bounded readiness pass per catalogue generation. A card may
    -- cache a nil projection on the very first frame (model geometry or item data
    -- still streaming) and plain Refresh(true) never retries it because the
    -- projection key already matches: the first page used to keep showing stale
    -- "itemID:modID ..." cards until the user scrolled to page 2. This pass runs
    -- at 0.60s on purpose: Wardrobe.lua retries item-directed projections at
    -- 0.40s, so the previous 0.15s pass cleared frame.model._nnDressSignature
    -- *before* that retry finished. That recreated the projection state and
    -- cancelled the single authorized retryData pass (its projections[target] ==
    -- state identity check failed), leaving the first page pending forever.
    -- 0.60s lands after retryData and after the 0.4-0.6s 3D geometry stream.
    -- The pass clears only the models of cards that are still pending, never
    -- reschedules itself, and skips cards from an older generation.
    schedulePendingRepaint(0.6)
    return true
end

function Bridge:UpdateOwner(newOwner)
    if not (active and newOwner) then return end
    active.options.owner = newOwner
    if Lib.Window and Lib.Window.Register3DHost then
        Lib.Window.Register3DHost(newOwner)
    end
end

function Bridge:Refresh(pendingOnly, models)
    if not isActive() then return end
    if not pendingOnly then active.revision=active.revision+1 end
    for _, frame in ipairs(mog.models) do
        local record=cards[frame]
        if models and models[frame.model] and record and record.pending then record.projection=nil end
        if record and (not frame.IsVisible or frame:IsVisible()) and (not pendingOnly or record.pending) then renderCard(frame) end
    end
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
