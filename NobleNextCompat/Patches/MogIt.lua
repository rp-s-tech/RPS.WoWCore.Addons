-- NobleNextCompat/Patches/MogIt.lua
--
-- Runtime 12.1.5 compatibility patches for the pristine upstream MogIt v4.1.7
-- sources shipped in Addons/MogIt. MogIt itself is never edited: every fix in
-- this file wraps or replaces a global/function in place, is idempotent and is
-- recorded in _G.NobleNextCompat.Applied.
--
-- Loading order: NobleNextCompat declares ``## OptionalDeps: MogIt`` so all
-- MogIt files (and their embedded LibStub libraries) have already executed when
-- this file runs. When MogIt is not installed this file returns immediately
-- without creating frames, printing errors or touching any global.

local compat = _G.NobleNextCompat
if type(compat) ~= "table" then
    compat = {}
    _G.NobleNextCompat = compat
    compat.Applied = {}
    compat.Failed = {}
end
compat.Applied = type(compat.Applied) == "table" and compat.Applied or {}
compat.Failed = type(compat.Failed) == "table" and compat.Failed or {}

local mog = _G.MogIt
if type(mog) ~= "table" then
    -- MogIt is not installed/loaded: this is a supported configuration.
    return
end

local function apply(name, patch)
    if type(compat.Apply) == "function" then
        return compat:Apply(name, patch)
    end
    -- Fallback when Init.lua was somehow not loaded: keep the same contract.
    if compat.Applied[name] then return "already-applied" end
    local ok, result = pcall(patch)
    if not ok then
        compat.Failed[name] = tostring(result)
        return "failed"
    end
    if result == false or result == nil then
        compat.Failed[name] = compat.Failed[name] or "prerequisite unavailable"
        return "skipped"
    end
    compat.Applied[name] = true
    compat.Failed[name] = nil
    return "applied"
end

--------------------------------------------------------------------------------
-- 1) UIDropDownMenu_StartCounting / UIDropDownMenu_StopCounting
--
-- Both globals were removed in 12.1.5. MogIt's vendored Libra/Dropdown.lua calls
-- them unguarded from the dropdown scroll-arrow scripts, so the scroll buttons
-- would throw a Lua error ("attempt to call a nil value"). Provide no-op shims
-- only when the client does not expose the real implementation.
--------------------------------------------------------------------------------
apply("UIDropDownMenu_Counting", function()
    if _G.UIDropDownMenu_StartCounting == nil then
        _G.UIDropDownMenu_StartCounting = function() end
    end
    if _G.UIDropDownMenu_StopCounting == nil then
        _G.UIDropDownMenu_StopCounting = function() end
    end
    return true
end)

--------------------------------------------------------------------------------
-- 2) mog:GetItemLinkFromSource(source)
--
-- C_TransmogCollection.GetAppearanceSourceInfo(source) can return nil for
-- sources that are not in the local cache (custom server items, cold data).
-- Upstream indexes the result unconditionally. Reimplementation keeps the
-- upstream cache semantics but is nil-safe.
--------------------------------------------------------------------------------
apply("GetItemLinkFromSource", function()
    if type(mog.GetItemLinkFromSource) ~= "function" then return false end
    local sourceItemLink = {}
    mog.GetItemLinkFromSource = function(self, source)
        local link = sourceItemLink[source]
        if link then
            return link
        end
        local collection = _G.C_TransmogCollection
        local info = collection and collection.GetAppearanceSourceInfo
            and collection.GetAppearanceSourceInfo(source)
        link = info and info.itemLink
        sourceItemLink[source] = link
        return link
    end
    return true
end)

--------------------------------------------------------------------------------
-- 3) mog:HasItem(sourceID, includeAlternate)
--
-- Two 12.1.5 hazards: alternate sources may have no source info yet, and the
-- upstream subclass-only comparison can match an item of a different class.
-- The reimplementation skips nil alternate sources and requires both the item
-- class and subclass to match, mirroring what the upstream code intends.
--------------------------------------------------------------------------------
apply("HasItem", function()
    if type(mog.HasItem) ~= "function" then return false end
    mog.HasItem = function(self, sourceID, includeAlternate)
        if not sourceID then return end
        local collection = _G.C_TransmogCollection
        if not collection then return end
        local sourceInfo = collection.GetSourceInfo and collection.GetSourceInfo(sourceID)
        if not sourceInfo then return end
        local found = sourceInfo.isCollected and true or false
        if includeAlternate and collection.GetAllAppearanceSources then
            local item = _G.C_Item
            local getInstant = item and item.GetItemInfoInstant
            if not getInstant then
                return found
            end
            local _, _, _, _, _, itemClassID, itemSubclassID = getInstant(sourceInfo.itemID or 0)
            local sources = collection.GetAllAppearanceSources(sourceInfo.visualID) or {}
            for _, alternateSourceID in ipairs(sources) do
                local alternateInfo = collection.GetSourceInfo
                    and collection.GetSourceInfo(alternateSourceID)
                if alternateInfo then
                    local _, _, _, _, _, alternateClassID, alternateSubclassID =
                        getInstant(alternateInfo.itemID or 0)
                    if alternateClassID == itemClassID
                        and alternateSubclassID == itemSubclassID
                        and alternateInfo.isCollected then
                        found = true
                        break
                    end
                end
            end
        end
        return found
    end
    return true
end)

--------------------------------------------------------------------------------
-- 4) mog:AddTransmogCategoryCollection(categoryType, categoryModule)
--
-- Upstream assumes GetSlotFromCategoryID() always resolves, that
-- GetCategoryAppearances()/GetAppearanceSources() never return nil, and it
-- appends into categoryModule.list (so rebuilding duplicates entries). The
-- reimplementation guards the slot lookup, tolerates empty collections and
-- rebuilds the list atomically without duplicates.
--------------------------------------------------------------------------------
apply("AddTransmogCategoryCollection", function()
    if type(mog.AddTransmogCategoryCollection) ~= "function" then return false end
    mog.AddTransmogCategoryCollection = function(self, categoryType, categoryModule)
        if type(categoryModule) ~= "table" then return end
        local collection = _G.C_TransmogCollection
        local wardrobe = _G.CollectionWardrobeUtil
        local transmogUtil = _G.TransmogUtil
        local transmogType = _G.Enum and _G.Enum.TransmogType
            and _G.Enum.TransmogType.Appearance

        local slot = wardrobe and wardrobe.GetSlotFromCategoryID
            and wardrobe.GetSlotFromCategoryID(categoryType)
        local transmogLocation
        if slot and transmogUtil and transmogUtil.GetTransmogLocation
            and transmogType ~= nil then
            transmogLocation = transmogUtil.GetTransmogLocation(slot, transmogType, false)
        end

        local appearances = {}
        if collection and collection.GetCategoryAppearances then
            local ok, result = pcall(collection.GetCategoryAppearances, categoryType,
                transmogLocation)
            if ok and type(result) == "table" then
                appearances = result
            end
        end

        local owner = type(self) == "table" and self or mog
        local addData = owner.AddData
        local list, seen = {}, {}
        for _, appearance in ipairs(appearances) do
            if not appearance.isHideVisual and appearance.canDisplayOnPlayer then
                local sources = collection and collection.GetAppearanceSources
                    and collection.GetAppearanceSources(appearance.visualID, categoryType,
                        transmogLocation) or {}
                for _, source in ipairs(sources) do
                    local id = source.sourceID
                    if id and not seen[id] then
                        seen[id] = true
                        list[#list + 1] = id
                        if type(addData) == "function" then
                            addData(owner, "item", id, "display", appearance.visualID)
                            addData(owner, "item", id, "source", source.sourceType)
                        end
                    end
                end
            end
        end
        categoryModule.list = list
    end
    return true
end)

--------------------------------------------------------------------------------
-- 5) mog.Set_OnClick (Shift + LeftButton)
--
-- 12.1.5 deprecates the ChatEdit_InsertLink global in favour of
-- ChatFrameUtil.InsertLink. Only the Shift+LeftButton branch is intercepted;
-- every other branch (Control preview, RightButton menu/URL, ...) is delegated
-- to the pristine upstream handler unchanged.
--------------------------------------------------------------------------------
apply("Set_OnClick", function()
    if type(mog.Set_OnClick) ~= "function" then return false end
    local originalSetOnClick = mog.Set_OnClick
    mog.Set_OnClick = function(self, button, data, isSaved)
        local isShiftDown = _G.IsShiftKeyDown and _G.IsShiftKeyDown()
        if button == "LeftButton" and isShiftDown then
            local link = data and data.items and mog:SetToLink(data.items)
            local insertLink = (_G.ChatFrameUtil and _G.ChatFrameUtil.InsertLink)
                or _G.ChatEdit_InsertLink
            if insertLink and link then
                insertLink(link)
            end
            return
        end
        return originalSetOnClick(self, button, data, isSaved)
    end
    return true
end)

--------------------------------------------------------------------------------
-- 6) mog.createOptions
--
-- Upstream registers a spare, empty root "MogIt" canvas category and later
-- AceConfigDialog:AddToBlizOptions() registers the real one, which leaves two
-- root categories behind on 12.1.5. Wrap createOptions for the duration of the
-- call and drop only that spare registration: a plain (non-AceGUI) frame under
-- the name "MogIt". Legitimate registrations coming from
-- AceConfigDialog:AddToBlizOptions() carry the AceGUI BlizOptionsGroup frame
-- (frame.obj) and pass through untouched.
--
-- The real root category ID is remembered as mog.optionsCategory and fed into
-- mog.settingsCategoryID (GUI.lua opens the options through Settings API).
--------------------------------------------------------------------------------
apply("createOptions", function()
    if type(mog.createOptions) ~= "function" then return false end
    local originalCreateOptions = mog.createOptions

    local function isAceGUIFrame(frame)
        return type(frame) == "table" and frame.obj ~= nil
    end

    local function categoryID(category)
        if type(category) == "table" then
            return category.ID
        end
        return category
    end

    mog.createOptions = function(self, ...)
        local target = type(self) == "table" and self or mog
        local settings = _G.Settings
        local originalRegister = settings and settings.RegisterCanvasLayoutCategory
        local filtering = type(originalRegister) == "function"
        local rootCategoryID

        if filtering then
            settings.RegisterCanvasLayoutCategory = function(frame, name, ...)
                if name == "MogIt" and not isAceGUIFrame(frame) then
                    -- Spare empty root category added by upstream createOptions.
                    return nil
                end
                local category, layout = originalRegister(frame, name, ...)
                if name == "MogIt" and not rootCategoryID then
                    rootCategoryID = categoryID(category)
                end
                return category, layout
            end
        end

        local ok, err = pcall(originalCreateOptions, target, ...)

        if filtering then
            settings.RegisterCanvasLayoutCategory = originalRegister
        end
        if rootCategoryID then
            target.optionsCategory = target.optionsCategory or rootCategoryID
            target.settingsCategoryID = target.settingsCategoryID or rootCategoryID
        end
        if not ok then
            error(err, 0)
        end
        return ...
    end
    return true
end)

--------------------------------------------------------------------------------
-- 7) LibItemInfo-1.0 cache misses
--
-- 12.1.5 no longer resolves uncached/server-custom item IDs through
-- GET_ITEM_INFO_RECEIVED alone. Wrap the library's cache __index so a nil
-- result explicitly asks the client to load the item data (pcall: a failed
-- request must keep the library nil-safe). The library's own version bump is
-- untouched: only the metatable function is wrapped.
--
-- A miss may be observed many times per frame (MogIt probes the same item for
-- the list, tooltip and preview), so each numeric itemID is requested at most
-- once: the latch is set *before* pcall so even a rejected request cannot
-- flood C_Item.RequestLoadItemDataByID on every repaint.
--------------------------------------------------------------------------------
apply("LibItemInfo-1.0", function()
    -- LibStub is a table with a __call metamethod in the vendored 2.x
    -- implementation, so call it through pcall instead of checking its type.
    local libStub = _G.LibStub
    if libStub == nil then return false end
    local ok, lib, minor = pcall(libStub, "LibItemInfo-1.0", true)
    if not ok or type(lib) ~= "table" or type(lib.cache) ~= "table" then
        return false
    end
    if lib._nnRequestsItemData or (type(minor) == "number" and minor >= 10) then
        return true
    end
    local metatable = getmetatable(lib.cache)
    if type(metatable) ~= "table" or type(metatable.__index) ~= "function" then
        return false
    end
    local originalIndex = metatable.__index
    -- Item IDs already asked for once: repeated cache misses (repaints,
    -- tooltips, previews) must not hit the client loader again.
    local requestedItemIds = {}
    metatable.__index = function(cache, item)
        local result = originalIndex(cache, item)
        if result == nil then
            local itemData = _G.C_Item
            local request = itemData and itemData.RequestLoadItemDataByID
            if type(request) == "function" then
                local itemID = item
                if type(itemID) == "string" then
                    local parsed = string.match(itemID, "item:(%d+)")
                    itemID = parsed and tonumber(parsed)
                end
                if type(itemID) == "number" and not requestedItemIds[itemID] then
                    requestedItemIds[itemID] = true
                    pcall(request, itemID)
                end
            end
        end
        return result
    end
    return true
end)
