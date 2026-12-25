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
local browseSlots = {"head","shoulders","back","chest","shirt","tabard","wrists","hands","waist","legs","feet","mainhand","offhand"}
local originLabels = {all="Все предметы", server="Серверные", standard="Стандартные", unknown="Без подтверждения"}
local slotNames = {head="Голова", shoulders="Плечи", lshoulder="Левое плечо", back="Спина",
    chest="Грудь", shirt="Рубашка", tabard="Накидка", wrists="Запястья", hands="Кисти рук",
    waist="Пояс", legs="Ноги", feet="Ступни", mainhand="Правая рука", offhand="Левая рука"}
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
local renderCard, detach, onEnter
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
    if info.itemID >= 1850000 and info.itemID < 1858205 then
        if source == info.itemID and info.itemModID == 0 then return end
        local index = info.visualID and source - 500000 - info.visualID * 5
        if index and index >= 0 and index < 5 and info.itemID == 1850000 + math.floor(info.visualID / 128) * 5 + index
            and info.itemModID == 1 + info.visualID % 128 then return end
    end
    return info
end

-- Site ranges include republished legacy sources. Never classify by item ID alone.
local function originOf(id, info)
    local customItem = info.itemID >= 900000 and info.itemID <= 999999
    local customSource = id >= 400000 and id <= 409999 or id >= 310000 and id <= 319999
    if not customItem and not customSource then return "standard" end
    if not (customItem and customSource and info.visualID and info.visualID > 0)
        or info.sourceID and info.sourceID ~= id then return "unknown" end
    local api = C_TransmogCollection
    if api.GetSourceItemID then
        return api.GetSourceItemID(id) == info.itemID and "server" or "unknown"
    end
    for _, other in ipairs(api.GetAllAppearanceSources and api.GetAllAppearanceSources(info.visualID) or {}) do
        if other == id then return "server" end
    end
    if api.GetItemInfo then
        local visual, base = api.GetItemInfo(info.itemID)
        if visual == info.visualID and base == id then return "server" end
    end
    return "unknown"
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
            local top = active.resetPage or not mog.list or #mog.list == 0
            active.resetPage = nil
            local ok, err = pcall(function() mog:BuildList(top) end)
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
    if key == "all" then
        for _, slot in ipairs(browseSlots) do
            for _, category in ipairs(categories(slot)) do
                if not seen[category.id] then
                    result[#result+1], seen[category.id] = category, true
                end
            end
        end
        return result
    end
    local function add(slot)
        local location = TransmogUtil.GetTransmogLocation(slots[slot]:upper(), Enum.TransmogType.Appearance, slot == "lshoulder")
        local category = location and location:GetArmorCategoryID()
        if category and not seen[category] then
            seen[category] = true
            result[#result+1] = {id=category, location=location, slot=slot}
        end
    end
    if key == "mainhand" or key == "offhand" then
        local range = Enum.TransmogCollectionTypeMeta
        if not (range and C_TransmogCollection.GetCategoryInfo) then return result end
        for id=range.MinValue,range.MaxValue do
            local _, weapon, _, main, off, ranged = C_TransmogCollection.GetCategoryInfo(id)
            if weapon and (key == "mainhand" and (main or ranged) or key == "offhand" and off) then result[#result+1] = {id=id} end
        end
    elseif active.browse then add(key)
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

-- Keep all per-source fields together when sorting a shared appearance.
local function addSource(scan, id, visual, info)
    if not id or scan.seen[id] then return end
    info = info or sourceInfo(id)
    if not info or not visual or visual <= 0 or info.visualID and info.visualID ~= visual then
        scan.missing = scan.missing + 1
        return
    end
    scan.seen[id] = true
    local row = scan.byVisual[visual]
    if not row then
        row = {visual=visual}
        scan.byVisual[visual] = row
        scan.rows[#scan.rows+1] = row
    end
    row[#row+1] = {id=id, item=info.itemID, variant=info.itemModID, origin=originOf(id, info), category=info.categoryID,
        name=type(info.name)=="string" and info.name~="" and info.name or nil}
end

local function scanCategory(scan, category)
    local api = C_TransmogCollection
    local visuals = api.GetCategoryAppearances(category.id, category.location)
    if not visuals then scan.incomplete = true end
    for _, visual in ipairs(visuals or {}) do
        if not visual.isHideVisual and visual.canDisplayOnPlayer ~= false then
            -- GetAllAppearanceSources is independent of the current class. Only
            -- expand each appearance once, even when many classes share it.
            local expanded = scan.expanded and scan.expanded[category.id]
            if scan.expanded and not expanded then
                expanded = {}
                scan.expanded[category.id] = expanded
            end
            if expanded and not expanded[visual.visualID] and api.GetAllAppearanceSources then
                for _, id in ipairs(api.GetAllAppearanceSources(visual.visualID) or {}) do
                    local info = sourceInfo(id)
                    if info and info.categoryID == category.id then
                        addSource(scan, id, visual.visualID, info)
                        expanded[visual.visualID] = true
                    end
                end
            end
            if not expanded or not expanded[visual.visualID] then
                local sources = api.GetAppearanceSources(visual.visualID, category.id, category.location)
                if not sources or #sources == 0 then scan.missing = scan.missing + 1 end
                for _, source in ipairs(sources or {}) do addSource(scan, source.sourceID, visual.visualID) end
            end
        end
    end
end

-- Retail publishes category results on the next frame, just like
-- MogIt:LoadTransmogCategory. Release our filters on every exit, including
-- a cancelled scan. Do not replace a different selection made in the meantime.
local releaseFilters
local function startClass(classID)
    if releaseFilters then releaseFilters() end
    local api = C_TransmogCollection
    local saved = api.GetClassFilter()
    local collected, uncollected = api.GetCollectedShown(), api.GetUncollectedShown()
    local races = not api.GetAllRacesShown or api.GetAllRacesShown()
    local factions = not api.GetAllFactionsShown or api.GetAllFactionsShown()
    local function restore()
        if releaseFilters ~= restore then return end
        releaseFilters = nil
        if api.GetClassFilter() == classID then api.SetClassFilter(saved) end
        if not collected then api.SetCollectedShown(false) end
        if not uncollected then api.SetUncollectedShown(false) end
        if not races then api.SetAllRacesShown(false) end
        if not factions then api.SetAllFactionsShown(false) end
    end
    releaseFilters = restore
    local ok, err = pcall(function()
        api.SetClassFilter(classID)
        if not collected then api.SetCollectedShown(true) end
        if not uncollected then api.SetUncollectedShown(true) end
        if not races then api.SetAllRacesShown(true) end
        if not factions then api.SetAllFactionsShown(true) end
    end)
    if not ok then restore(); error(err, 0) end
    return restore
end

local function finishScan(scan)
    table.sort(scan.rows, function(a,b) return a.visual < b.visual end)
    for _, row in ipairs(scan.rows) do table.sort(row, function(a,b) return a.id < b.id end) end
    scan.loading, scan.expanded = nil, nil
    if scan.complete then scan.byVisual, scan.seen = nil, nil end
end

local function scanCatalog(key, categoryList)
    local scan = {rows={}, byVisual={}, seen={}, missing=0,
        complete=key == "reserved" or not C_TransmogCollection.GetSourceItemID}
    rawCache[key] = scan
    local classes = {}
    if key ~= "reserved" and active.browse and active.slot ~= "all" and C_TransmogCollection.GetClassFilter then
        for _, mod in ipairs(mog.moduleList) do
            if mod.base and mod.classID then classes[#classes+1] = mod.classID end
        end
    end
    if #classes > 0 then
        scan.expanded = {}
    elseif key ~= "reserved" and active.slot ~= "all" then
        for _, category in ipairs(categoryList) do scanCategory(scan, category) end
        finishScan(scan)
        return scan
    end
    -- All slots are only needed in standalone mode. Spread work over frames,
    -- and let refresh/close invalidate pending work without touching filters.
    local index = 1
    scan.loading = true
    local restore
    local function step()
        if rawCache[key] ~= scan or not isActive() or #classes > 0 and active.cacheKey ~= key then
            if restore then restore() end
            if rawCache[key] == scan then rawCache[key] = nil end
            return
        end
        if key == "reserved" then
            for offset=index-1,index+998 do
                local id = offset < 10000 and 400000+offset or 310000+offset-10000
                local item = C_TransmogCollection.GetSourceItemID(id)
                if item and item >= 900000 and item <= 999999 then
                    local info = sourceInfo(id)
                    addSource(scan, id, info and info.visualID, info)
                end
            end
            index = index + 1000
            scan.loading = index <= 20000
        elseif #classes > 0 then
            if restore then
                local ok, err = pcall(function()
                    for _, category in ipairs(categoryList) do scanCategory(scan, category) end
                end)
                restore()
                if not ok then rawCache[key] = nil; error(err, 0) end
                index = index + 1
            end
            scan.loading = index <= #classes
            if scan.loading then restore = startClass(classes[index]) end
        else
            scanCategory(scan, categoryList[index])
            index = index + 1
            scan.loading = index <= #categoryList
        end
        if scan.loading then later(step) else
            finishScan(scan)
            if active.cacheKey == key or key == "reserved" then schedule(true) end
        end
    end
    if key == "reserved" or #categoryList > 0 then later(step) else finishScan(scan) end
    return scan
end

local fields = {item="item", itemid="item", source="id", sourceid="id", variant="variant",
    mod="variant", itemmodid="variant", visual="visual", visualid="visual", appearance="visual", appearanceid="visual"}

local function matcher(query)
    if query == "" then return function() return true end end
    local item, mod = query:match("^(%d+):(%d+)$")
    if item then
        item, mod = tonumber(item), tonumber(mod)
        return function(entry) return entry.item == item and entry.variant == mod end
    end
    local prefix, number = query:match("^([a-z]+)%s*[:=]%s*(%d+)$")
    local field = fields[prefix]
    if field then
        number = tonumber(number)
        return function(entry, visual) return (field=="visual" and visual or entry[field]) == number end
    end
    if query:match("^%d+$") then
        return function(entry) return tostring(entry.item):find(query,1,true) end
    end
    if query:match("^%d+:") or fields[query:match("^([a-z]+)%s*[:=]")] then return function() return false end end
    return function(entry)
        local name = entry.name or nameFor(entry.item)
        return name and lowerName(name):find(query,1,true)
    end
end

-- Class modules keep their native text filter. Only explicit ID queries use
-- the same parser as the standalone and wardrobe catalogues.
local function idFilter(query)
    query = lowerName(query):match("^%s*(.-)%s*$")
    if not query:match("^%d") and not fields[query:match("^([a-z]+)%s*[:=]")] then return end
    if query:match("^%d") and not query:match("^%d+:?%d*$") then return end
    local matches = matcher(query)
    return function(id)
        local info = sourceInfo(id)
        return info and matches({id=id,item=info.itemID,variant=info.itemModID}, info.visualID)
    end
end

local function filterCatalog(raw, query)
    local rows, matches = {}, matcher(query)
    for _, group in ipairs(raw) do
        local row
        for _, entry in ipairs(group) do
            if (active.origin == "all" or active.origin == entry.origin) and matches(entry, group.visual) then
                row = row or {visual=group.visual, itemIDs={}, variants={}}
                row[#row+1] = entry.id
                row.itemIDs[entry.id], row.variants[entry.id] = entry.item, entry.variant
            end
        end
        if row then rows[#rows+1] = row end
    end
    return rows
end

function Bridge:ClearCatalogCache()
    if releaseFilters then releaseFilters() end
    for key in pairs(rawCache) do rawCache[key] = nil end
end

local function ordinarySlot(info)
    if not (info and C_Item and C_Item.GetItemInfoInstant) then return end
    local _, _, _, inventory = C_Item.GetItemInfoInstant(info.itemID or info.item)
    return inventorySlots[inventory]
end

-- Class and collection filters can omit valid hotfix sources. Merge them
-- once per slot, retaining the native slot restriction and source identity.
local function mergeServerSources(scan, server, categoryList)
    local allowed, slotsAllowed = {}, {}
    for _, category in ipairs(categoryList) do
        allowed[category.id] = true
        if category.slot then slotsAllowed[category.slot] = true end
    end
    local changed = false
    for _, group in ipairs(server.rows) do
        for _, entry in ipairs(group) do
            if entry.origin == "server" and not scan.seen[entry.id] and
                (active.slot == "all" or allowed[entry.category] or slotsAllowed[ordinarySlot(entry)]) then
                local row = scan.byVisual[group.visual]
                if not row then
                    row = {visual=group.visual}
                    scan.byVisual[group.visual] = row
                    scan.rows[#scan.rows+1] = row
                end
                row[#row+1] = entry
                changed = true
            end
        end
    end
    scan.complete, scan.byVisual, scan.seen = true, nil, nil
    if changed then finishScan(scan) end
end

local function buildList()
    if not active then return unlinked and unlinked.rows or {} end
    local reserved = active.slot == "all" and active.origin == "server" and C_TransmogCollection.GetSourceItemID
    local categoryList = reserved and {} or categories(active.slot)
    local key = reserved and "reserved" or catalogKey(active.slot, categoryList)
    active.cacheKey = key
    local scan = rawCache[key] or scanCatalog(key, categoryList)
    local server
    if not scan.complete then
        server = rawCache.reserved or scanCatalog("reserved", {})
        if not scan.loading and not server.loading then mergeServerSources(scan, server, categoryList) end
    end
    local query = lowerName(active.search):match("^%s*(.-)%s*$")
    local rows = scan.loading and {} or filterCatalog(scan.rows, query)
    local status = "Обликов " .. #rows
    if scan.loading or server and server.loading then status = "Загрузка каталога..."
    elseif #rows == 0 then
        local id = query:match("^sourceid%s*[:=]%s*(%d+)$") or query:match("^source%s*[:=]%s*(%d+)$")
        if id and (tonumber(id) > 4294967295 or not sourceInfo(tonumber(id))) then status = "Источник недоступен"
        elseif scan.incomplete then status = "Нет данных категории"
        elseif scan.missing > 0 then status = "Нет источников для " .. scan.missing .. " обликов"
        elseif query == "" and active.origin=="server" then status = "Нет подтверждённых предметов"
        else status = "Нет совпадений" end
    elseif scan.missing > 0 then status = status .. "  /  Пропущено " .. scan.missing end
    module.strip.status:SetText(status)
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

local function alignPreview()
    local host = _G.NobleNextPopout_transmog
    local grid = mog.frame
    if not (host and host:IsVisible() and grid:GetRight()) then return end
    local point, _, _, x, y = host:GetPoint(1)
    if point ~= "CENTER" or (x or 0) ~= 0 or (y or 0) ~= 0 then return end
    local scale = grid:GetEffectiveScale() / host:GetEffectiveScale()
    local width = UIParent:GetWidth() * UIParent:GetEffectiveScale() / host:GetEffectiveScale()
    local right = grid:GetRight() * scale + 10
    local left = grid:GetLeft() * scale - 10 - host:GetWidth()
    local offset = right + host:GetWidth() <= width and right or left >= 0 and left
    if offset then
        host:ClearAllPoints()
        host:SetPoint("LEFT", UIParent, "LEFT", offset, 0)
    end
end

local function previewSource(source, target, frame)
    local info = remember(source)
    if not info then return end
    if isActive() and not active.browse then
        revealDestination()
        if target and active.options.retarget then
            if not active.options.retarget(target) then return end
            active.targetSlot = target
            module.strip.label:SetText("Подбор для ячейки: " .. slotNames[target])
            active.revision = active.revision + 1
        end
        choose(source)
        return
    end
    local slot = target or ordinarySlot(info)
    if target and not ns.PreviewDisplayItem and ns.PopoutModule then ns.PopoutModule("transmog") end
    local function drawn()
        alignPreview()
        if not frame or not cards[frame] or frame.data.previewSource ~= source then return end
        local record = cards[frame]
        record.mode = mog.db.profile.gridDress
        record.target, record.ordinarySource = target and {source=source, slot=target} or nil, nil
        renderCard(frame)
    end
    if frame then frame.data.previewSource = source end
    if slot and ns.PreviewDisplayItem and ns.PreviewDisplayItem(slot, info.itemID, info.itemModID, drawn) then
        return
    end
    if target then
        if ns.Print then ns.Print("Выбранная ячейка недоступна для примерки.") end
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

local function cardSource(frame)
    if isActive() then return frame.data.sourceID end
    return ordinarySource(frame)
end

local function wear(source, slot, frame)
    local info = remember(source)
    if not info or not ns.WearDisplayItem then return end
    local bound = isActive() and not active.browse
    local destination = slot or bound and (active.targetSlot or active.slot) or ordinarySlot(info)
    if not destination then return end
    local token, owner = generation, mog.active
    local function confirmed(value)
        if not frame or token ~= generation or mog.active ~= owner or cardSource(frame) ~= source
            or not frame:IsVisible() then return end
        if value and value ~= info.itemID .. ":" .. info.itemModID then return end
        if bound then
            if active.options.retarget and active.options.retarget(destination) then
                active.targetSlot = destination
                module.strip.label:SetText("Подбор для ячейки: " .. slotNames[destination])
                Bridge:Refresh()
            end
        else
            local record = cards[frame]
            record.mode = mog.db.profile.gridDress
            record.target = {source=source, slot=destination, worn=not value}
            record.ordinarySource = nil
            renderCard(frame)
        end
    end
    ns.WearDisplayItem(destination, info.itemID, info.itemModID, slot and confirmed or nil)
end

local function cardAction(frame, button, click, preview)
    local source = cardSource(frame)
    local info = sourceInfo(source)
    if not info then return end
    if click ~= "RightButton" then
        if preview then previewSource(source, nil, frame) else wear(source) end
        return
    end
    if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
    local token, owner = generation, mog.active
    MenuUtil.CreateContextMenu(button, function(_, root)
        root:CreateTitle((preview and "Примерить " or "Надеть ") .. info.itemID .. ":" .. info.itemModID)
        local function add(key)
            root:CreateButton(slotNames[key], function()
                if token ~= generation or mog.active ~= owner or cardSource(frame) ~= source
                    or not frame:IsVisible() then return end
                local live = sourceInfo(source)
                if not live or live.itemID ~= info.itemID or live.itemModID ~= info.itemModID then return end
                if preview then previewSource(source, key, frame) else wear(source, key, frame) end
            end)
        end
        for _, key in ipairs(clothing) do add(key) end
        root:CreateDivider()
        for _, key in ipairs(browseSlots) do
            if not labels[key] then add(key) end
            if key=="shoulders" then add("lshoulder") end
        end
    end)
end

local function bindCard(frame)
    if cards[frame] then return cards[frame] end
    local overlay = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    overlay:SetAllPoints(frame)
    if overlay.SetFrameLevel and frame.GetFrameLevel then overlay:SetFrameLevel(frame:GetFrameLevel()+3) end
    overlay:SetBackdrop({edgeFile="Interface\\Tooltips\\UI-Tooltip-Border",edgeSize=8})
    local record = {overlay=overlay, frame=frame}
    cards[frame] = record
    record.wear = Widgets.CreateButton(overlay, {text="Надеть", width=64, height=20, variant="primary",onClick=function(button, click)
        cardAction(frame, button, click, false)
    end})
    record.preview = Widgets.CreateButton(overlay, {text="В примерочную", width=102, height=20,onClick=function(button, click)
        cardAction(frame, button, click, true)
    end})
    for _, button in ipairs({record.wear,record.preview}) do
        if button.RegisterForClicks then button:RegisterForClicks("LeftButtonUp","RightButtonUp") end
        Widgets.SetTooltip(button, function()
            local info = sourceInfo(cardSource(frame))
            local slot = isActive() and not active.browse and (active.targetSlot or active.slot) or ordinarySlot(info)
            local action = button == record.wear and "Надеть" or "Примерить"
            return action .. " / " .. (slotNames[slot] or "Основной слот"), "ЛКМ - " .. action .. ". ПКМ - выбрать ячейку."
        end)
    end
    record.label = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    record.label:SetPoint("BOTTOMLEFT", 4, 5);record.label:SetPoint("BOTTOMRIGHT", -4, 5);record.label:SetWordWrap(false)
    record.count = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    record.count:SetPoint("BOTTOMRIGHT", -5, 19)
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
    if not info then
        if ns.ClearDisplayProjection then ns.ClearDisplayProjection(frame.model) end
        record.overlay:Hide()
        return
    end
    record.overlay:Show()
    record.preview:Show()
    record.preview:SetEnabled(bound or type(mog.AddToPreview)=="function")
    record.wear:SetEnabled(bound and not active.browse or ordinarySlot(info) ~= nil)
    local sources = bound and frame.data.sources or frame.data.value
    record.count:SetText(#sources > 1 and (frame.data.cycle or 1) .. "/" .. #sources or "")
    local selected = bound and active.options.isDraft and active.options.isDraft(info.itemID, info.itemModID) or false
    if record.target and (record.target.source ~= source or bound and not active.browse
        or record.mode ~= mog.db.profile.gridDress) then record.target = nil end
    record.badge:SetText(record.target and slotNames[record.target.slot] or "В черновике")
    record.badge:SetShown(selected or record.target ~= nil)
    local palette = Lib.Theme.Palette
    if palette then record.overlay:SetBackdropBorderColor(unpack(selected and palette.borderAccent or palette.borderDefault)) end
    local model = frame.model
    local ready = (not model.IsVisible or model:IsVisible()) and (not model.IsGeoReady or model:IsGeoReady())
    local status
    if ready then
        if bound and not active.browse then
            local key=generation..":"..active.revision..":"..source
            if not record.projection or record.projection.key~=key then
                record.projection={key=key,status=active.draw(model,source)}
            end
            status=record.projection.status
        elseif record.target and record.target.worn and ns.ShowWornDisplay then
            status = ns.ShowWornDisplay(model)
        elseif record.target and ns.DrawDisplayCandidate then
            status = ns.DrawDisplayCandidate(model, record.target.slot, source)
        else
            local mode = mog.db.profile.gridDress
            local hem = mode == "equipped" and ns.EquippedRobeSource and ns.EquippedRobeSource() or nil
            if record.ordinarySource ~= source or record.mode ~= mode or record.hem ~= hem then
                if ns.ClearDisplayProjection then ns.ClearDisplayProjection(model) end
                record.mode, record.hem = mode, hem
                -- TryOn may itself emit OnModelLoaded on the following frame.
                -- A ready callback must not continuously reapply that same source.
                record.ordinarySource = source
                model._nnDressSignature = nil
                if hem then
                    record.tryStatus = ns.DrawEquippedCandidate(model, source, ordinarySlot(info), hem)
                else
                    local result = model.TryOn and model:TryOn(source)
                    local reason = Enum.ItemTryOnReason
                    record.tryStatus = result == nil or not reason or result == reason.Success
                    if reason and result ~= nil and result == reason.DataPending then record.tryStatus = nil end
                end
            end
            status = record.tryStatus
        end
    end
    local wasPending = record.pending
    record.pending = not ready or status == nil
    record.problem = not ready and "Геометрия модели ещё загружается."
        or status == nil and "Ожидаются данные предмета. Обновите каталог после загрузки."
        or status == false and "Клиент отклонил примерку. Проверьте родной слот и источник внешности." or nil
    if (not bound or active.browse) and record.pending then
        -- ApplyDress can temporarily invalidate geometry. Retry once for this
        -- exact card, including a page reached after an asynchronous scan.
        local key = generation .. ":" .. (bound and active.revision or 0) .. ":" .. source
        if record.retryKey ~= key then
            record.retryKey = key
            later(function()
                if record.retryKey ~= key or not record.pending or not frame:IsShown() then return end
                if bound then
                    if not isActive() or record.generation ~= generation or frame.data.sourceID ~= source then return end
                elseif isActive() or ordinarySource(frame) ~= source then return end
                record.ordinarySource = nil
                renderCard(frame)
            end, 0.6)
        end
    elseif not record.pending then record.retryKey = nil end
    record.label:SetText(info.itemID .. ":" .. info.itemModID .. (status == false and " (!)" or record.pending and " ..." or ""))
    if wasPending and not record.pending and GameTooltip and GameTooltip:IsOwned(frame) then
        if bound then onEnter(module, frame)
        elseif frame.OnEnter then frame:OnEnter() end
    end
end

local function selectSource(frame, index)
    local data = frame.data
    data.cycle, data.sourceID = index, data.sources[index]
    data.item = data.items[index]
    local context=active or unlinked
    context.selected[data.group] = data.sourceID
    local record = bindCard(frame)
    record.generation, record.source = generation, data.sourceID
    if (not active or active.browse) and (record.dressedSource ~= data.sourceID
        or record.mode ~= mog.db.profile.gridDress) then
        record.dressedSource, record.ordinarySource, record.retryKey = data.sourceID, nil, nil
        if frame.ApplyDress then frame:ApplyDress() end
    end
    renderCard(frame)
    if active and GameTooltip and GameTooltip:IsOwned(frame) then onEnter(module, frame) end
end

local function frameUpdate(_, frame, value)
    local context=active or unlinked
    if not context or mog.active~=module then return end
    local data = frame.data
    data.group=value.visual or table.concat(value,",")
    data.items, data.sources, data.sourceID, data.item = {}, {}, nil, nil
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
        if IsAltKeyDown and IsAltKeyDown() then previewSource(frame.data.sourceID)
        elseif IsControlKeyDown and IsControlKeyDown() then previewSource(frame.data.sourceID)
        elseif IsShiftKeyDown and IsShiftKeyDown() and HandleModifiedItemClick then HandleModifiedItemClick(frame.data.item)
        else selectSource(frame, frame.data.cycle % #frame.data.sources + 1) end
    elseif button == "RightButton" then previewSource(frame.data.sourceID) end
end

local function appendDetails(frame, source)
    local info = sourceInfo(source)
    if not info then return end
    local origin = originOf(source, info)
    GameTooltip:AddLine(info.itemID .. ":" .. info.itemModID, 0.95, 0.90, 0.80)
    GameTooltip:AddLine("SourceID " .. source .. "   /   AppearanceID " .. (info.visualID or "-"), 0.8, 0.85, 1)
    local cycle = frame.data.cycle or 1
    local count = #(frame.data.sources or frame.data.value or {})
    GameTooltip:AddLine(originLabels[origin] .. " / Вариант " .. cycle .. " из " .. count, 0.85, 0.8, 0.55)
    local record = cards[frame]
    if record and record.problem then GameTooltip:AddLine(record.problem, 1, 0.65, 0.3, true) end
    if frame.model._nnHem and frame.model._nnHem:IsShown() then
        GameTooltip:AddLine("Ноги: примерный вид подола.", 1, 0.8, 0.4, true)
    end
    if origin ~= "standard" or record and record.problem then
        GameTooltip:AddLine("Если нет модели или текстур, проверьте файлы клиента по ID внешности.", 0.65, 0.68, 0.72, true)
    end
    GameTooltip:AddLine("ПКМ по кнопкам надевания и примерки - выбрать слот.", 0.8, 0.75, 0.65, true)
end

onEnter = function(_, frame)
    if not GameTooltip then return end
    local source = frame.data and (isActive() and frame.data.sourceID or ordinarySource(frame))
    local info = sourceInfo(source)
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    if not info then
        GameTooltip:SetText("Источник недоступен. Обновите каталог.")
        GameTooltip:Show()
        return
    end
    local title = (type(info.name) == "string" and info.name ~= "" and info.name) or itemName(info) or ("#"..info.itemID)
    GameTooltip:SetText(title)
    appendDetails(frame, source)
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
    strip.label:SetPoint("TOPLEFT", 10, -8);strip.label:SetPoint("TOPRIGHT", -210, -8);strip.label:SetJustifyH("LEFT");strip.label:SetWordWrap(false)
    strip.apply = Widgets.CreateButton(strip, {text="Применить черновик",width=150,height=22,variant="primary",onClick=function()
        if isActive() and active.options.apply then active.options.apply() end
    end})
    strip.apply:SetPoint("TOPLEFT", 10, -30)
    strip.detach = Widgets.CreateButton(strip, {text="Сбросить привязку",width=142,height=22,variant="subtle",onClick=function() detach(true,true) end})
    strip.detach:SetPoint("LEFT", strip.apply, "RIGHT", 6, 0)
    strip.search = Widgets.CreateEditBox(strip, {width=184,height=22,clearable=true})
    strip.search:SetPoint("TOPLEFT", 10, -58)
    strip.searchHint = strip.search:CreateFontString(nil,"OVERLAY","GameFontDisableSmall")
    strip.searchHint:SetPoint("LEFT",6,0);strip.searchHint:SetText("Название, ID или ID:вариант")
    strip.search:HookScript("OnEditFocusGained",function() strip.searchHint:Hide() end)
    strip.search:HookScript("OnEditFocusLost",function() strip.searchHint:SetShown(strip.search:GetText()=="") end)
    Widgets.SetTooltip(strip.search, "Поиск по названию и ID", "900123 или 900123:4\nitem:900123   source:400012\nappearance:200123   variant:4\nEnter запускает поиск.")
    local function applySearch(immediate)
        if not active or active.settingSearch then return end
        active.resetPage = true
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
    strip.origin = Widgets.CreateDropdown(strip, {width=144,defaultText="Все предметы",menu=function(_,root)
        if not active then return end
        for _, key in ipairs({"all","server","standard","unknown"}) do
            root:CreateRadio(originLabels[key],function() return active and active.origin==key end,function()
                if not active then return end
                active.origin=key
                applySearch(true)
            end)
        end
    end})
    strip.origin:SetPoint("TOPRIGHT", -8, -29)
    strip.category = Widgets.CreateDropdown(strip, {width=156,defaultText="Все слоты",menu=function(_,root)
        if not active then return end
        local field = active.browse and "slot" or "clothingFilter"
        local function add(key,label)
            root:CreateRadio(label,function() return active and active[field]==key end,function()
                if not active then return end
                active[field]=key
                applySearch(true)
            end)
        end
        add("all",active.browse and "Все слоты" or "Вся одежда")
        for _, key in ipairs(active.browse and browseSlots or clothing) do
            add(key,slotNames[key])
        end
    end})
    strip.category:SetPoint("LEFT", strip.search, "RIGHT", 6, 0)
    strip.refresh = Widgets.CreateButton(strip, {text="Обновить",width=94,height=22,onClick=function()
        if not isActive() then return end
        Bridge:ClearCatalogCache()
        if mog.ClearSourceLinks then mog:ClearSourceLinks() end
        for id, state in pairs(requestedItems) do if state ~= true then requestedItems[id] = nil end end
        for _, record in pairs(cards) do record.ordinarySource=nil;record.dressedSource=nil end
        active.revision = active.revision + 1
        applySearch(true)
    end})
    strip.refresh:SetPoint("TOPRIGHT", -10, -58)
    Widgets.SetTooltip(strip.refresh, "Обновить каталог", "Заново прочитать источники из коллекции клиента. Поиск и фильтры сохранятся.")
    strip.status = strip:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    strip.status:SetPoint("TOPRIGHT", -10, -9)
    strip.status:SetWidth(200)
    strip.status:SetJustifyH("RIGHT")
    strip.status:SetWordWrap(false)
    strip.help = strip:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    strip.help:SetPoint("TOPLEFT", 10, -35)
    strip.help:SetText("ПКМ по кнопке - выбрать слот")
    strip.order = Widgets.CreateButton(strip, {text="Порядок ID",width=112,height=22,onClick=function()
        if not isActive() or not mog.GetSort or not mog:GetSort("itemDesc") then return end
        mog:SortList(mog.sorting.active=="itemDesc" and "itemAsc" or "itemDesc")
    end})
    strip.order:SetPoint("RIGHT",strip.origin,"LEFT",-8,0)
    Widgets.SetTooltip(strip.order, "Сортировка по ID предмета", "Нажмите для смены направления. Другие варианты доступны в меню каталога.")
    module.strip = strip
end

detach = function(restore, keepCards)
    if releaseFilters then releaseFilters() end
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
    for frame, record in pairs(cards) do
        if ns.ClearDisplayProjection then ns.ClearDisplayProjection(frame.model) end
        record.dressedSource, record.target = nil, nil
        record.overlay:Hide()
    end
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

local function slotDropdown(self, tier)
    local info = UIDropDownMenu_CreateInfo()
    info.text, info.value = "По слотам", self
    info.notCheckable, info.hasArrow, info.keepShownOnClick = true, true, true
    UIDropDownMenu_AddButton(info,tier)
end

local function serverDropdown(_, tier)
    if tier == 2 then
        for _, slot in ipairs(browseSlots) do
            local info = UIDropDownMenu_CreateInfo()
            info.text, info.notCheckable = slotNames[slot], true
            info.func = function()
                CloseDropDownMenus()
                Bridge:Open(slot, nil, nil, {browse=true, bySlot=true})
            end
            UIDropDownMenu_AddButton(info,tier)
        end
        return
    end
    if tier ~= 1 then return end
    local info = UIDropDownMenu_CreateInfo()
    info.text, info.notCheckable = "Предметы сервера", true
    info.func = function()
        CloseDropDownMenus()
        Bridge:Open("all", nil, nil, {browse=true})
    end
    UIDropDownMenu_AddButton(info,tier)
end

-- A delayed PLAYER_EQUIPMENT_CHANGED pass otherwise calls Dress/TryOn
-- after the projection and silently puts the robe back on the chest.
local function redressCard(frame)
    local record = cards[frame]
    if not record or not cardSource(frame) then return false end
    if not frame:IsVisible() then return true end
    local bound = isActive() and not active.browse
    record.ordinarySource, record.projection = nil, nil
    frame.model._nnDressSignature = nil
    if not bound and not record.target and frame.ApplyDress then frame:ApplyDress() end
    renderCard(frame)
    return true
end

local function install(candidate)
    if mog == candidate and module then return end
    mog = candidate
    module = mog:RegisterModule("NobleNext", mog.moduleVersion, {
        label="NobleNext",Dropdown=serverDropdown,SlotDropdown=slotDropdown,AppendDetails=appendDetails,IDFilter=idFilter,BuildList=buildList,FrameUpdate=frameUpdate,OnClick=onClick,OnEnter=onEnter,
        RedressCard=redressCard,
        Unlist=function() detach(false);unlinked=nil end,filters={},sorting={},sorts={},
        Help={"ЛКМ - следующий вариант", "Alt + ЛКМ, Ctrl + ЛКМ или ПКМ - примерить в NobleNext"},
    })
    mog.frame:HookScript("OnHide", function() detach(true) end)
    mog.frame:HookScript("OnMouseDown", function() if active then active.moved=true end end)
    if hooksecurefunc then
        if mog.SortList and mog.GetSort then
            hooksecurefunc(mog,"SortList",function()
                if not isActive() or not module.strip or not mog.sorting then return end
                local order = mog.sorting.active
                module.strip.order:SetText(order=="itemAsc" and "ID по возр." or order=="itemDesc" and "ID по убыв." or "Порядок ID")
            end)
        end
        if mog.UpdateGUI then hooksecurefunc(mog,"UpdateGUI",function() if isActive() then layoutStrip(true);schedule(false) end end) end
        hooksecurefunc(mog,"ModelUpdate",function(_,frame)
            if not isActive() and mog.active~=module and ordinarySource(frame) then
                local record = bindCard(frame)
                record.ordinarySource = nil
                if record.target then frame.model._nnDressSignature = nil end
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
    local browse = options and options.browse and (slot=="all" or slots[slot] ~= nil)
    if not available or not browse and (not slots[slot] or type(callback)~="function" or type(drawCard)~="function") then return false end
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
        clothingFilter="all",browse=browse,origin=browse and not options.bySlot and "server" or "all",
        metadataQueue={},queuedItems={},nextMetadata=1,
        module=previousModule,point=point,moved=previous and previous.moved,
        strata=previous and previous.strata,
        label=previous and previous.label or previousUnlinked and previousUnlinked.label or mog.frame.path and mog.frame.path:GetText()}
    if mog.GetSort and mog:GetSort("itemDesc") then
        module.sorting = {"display","itemDesc","itemAsc"}
        module.sorts = {display=true,itemDesc=true,itemAsc=true}
        if browse and options.bySlot and mog.sorting.active ~= "itemAsc" then mog.sorting.active = "itemDesc" end
    end
    if not module.strip then createStrip() end
    module.strip.apply:SetShown(not browse)
    module.strip.detach:SetShown(not browse)
    module.strip.help:SetShown(browse)
    module.strip.order:SetShown(browse and mog.GetSort and mog:GetSort("itemDesc") ~= nil or false)
    module.strip.origin:GenerateMenu()
    module.strip.label:SetText(browse and (options.bySlot and "Каталог по слотам" or "Каталог предметов") or "Подбор для ячейки: " .. (active.options.label or slot))
    module.strip.apply:SetEnabled(type(active.options.apply)=="function")
    active.settingSearch=true
    module.strip.search:SetText("")
    active.settingSearch=nil
    module.strip.category:SetShown(browse or labels[slot]~=nil);module.strip.category:GenerateMenu()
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
    mog:SetModule(module,browse and "NobleNext" or "NobleNext - "..(active.options.label or slot))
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
    if not (active and not active.browse and newOwner) then return end
    active.options.owner = newOwner
    if Lib.Window and Lib.Window.Register3DHost then
        Lib.Window.Register3DHost(newOwner)
    end
end

function Bridge:Refresh(pendingOnly, models)
    local bound = isActive()
    if not bound and not (mog and mog.active and mog.active.base) then return end
    if bound and not pendingOnly then active.revision = active.revision + 1 end
    for _, frame in ipairs(mog.models) do
        local record = cards[frame]
        if not bound and record and not record.target then record = nil end
        if models and models[frame.model] and record and record.pending then record.projection=nil;record.ordinarySource=nil end
        if record and (not frame.IsVisible or frame:IsVisible()) and (not pendingOnly or record.pending) then renderCard(frame) end
    end
end

function Bridge:Close(onlyBound)
    if onlyBound and (not active or active.browse) then return end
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
