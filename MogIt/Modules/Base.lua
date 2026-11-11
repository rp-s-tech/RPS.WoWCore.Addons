local MogIt, mog = ...;
local L = mog.L;

mog.base = {};
local tinsert = table.insert;
local sort = table.sort;
local ipairs = ipairs;


--// Base Functions
local list = {};

local slotNames = {
	head = "HEADSLOT", shoulders = "SHOULDERSLOT", lshoulder = "SHOULDERSLOT",
	shirt = "SHIRTSLOT", chest = "CHESTSLOT", waist = "WAISTSLOT", legs = "LEGSSLOT",
	feet = "FEETSLOT", wrists = "WRISTSLOT", hands = "HANDSSLOT", back = "BACKSLOT",
	tabard = "TABARDSLOT", mainhand = "MAINHANDSLOT", offhand = "SECONDARYHANDSLOT",
}
local clothing = { "chest", "waist", "legs", "tabard", "shirt" }

local function isClothing(slotKey)
	for _, key in ipairs(clothing) do
		if slotKey == key then return true end
	end
	return false
end

local function clothingGroup(module)
	if module.clothing then return module.clothing end
	local categories = {}
	for _, key in ipairs(clothing) do
		local location = TransmogUtil.GetTransmogLocation(slotNames[key], Enum.TransmogType.Appearance, false)
		local category = location and module.slots[location:GetArmorCategoryID()]
		if category then table.insert(categories, category) end
	end
	module.clothing = { label = L["All clothing slots"], categories = categories }
	return module.clothing
end

-- Retail exposes one category search at a time. Queue only the visible view.
function mog.base.LoadNextCategory()
	local module = mog.active
	if mog.collectingCategory or not (module and module.base and module.active) then return end
	local view = module.active
	local nextCategory
	if view.categories then
		for _, category in ipairs(view.categories) do
			if not category.loaded then nextCategory = category; break end
		end
	elseif not view.loaded then
		nextCategory = view
	end
	if nextCategory and nextCategory ~= mog.queueModule then
		mog.queueModule = nextCategory
		C_TransmogCollection.SetSearchAndFilterCategory(nextCategory.category)
	end
end

function mog.base.DropdownTier2(self, module, categoryModule)
	module.active = categoryModule
	mog:SetModule(module, module.label.." - "..categoryModule.label)
	mog.base.LoadNextCategory()
	CloseDropDownMenus()
end

-- The class module menu and the catalogue filter both route through the same view.
function mog.base.ClothingFilter(tier)
	local module = mog.active
	if not (module and module.base and module.active) then return end
	local group = clothingGroup(module)
	local visible = module.active == group
	for _, category in ipairs(group.categories) do
		if module.active == category then visible = true; break end
	end
	if not visible then return end
	if tier == 1 then
		UIDropDownMenu_AddButton({ text = L["Clothing slots"], value = "clothingSlots", hasArrow = true, notCheckable = true }, tier)
	else
		local function add(view)
			UIDropDownMenu_AddButton({ text = view.label, checked = view == module.active,
				func = mog.base.DropdownTier2, arg1 = module, arg2 = view }, tier)
		end
		add(group)
		for _, view in ipairs(group.categories) do add(view) end
	end
end

function mog.base.Dropdown(module, tier)
	if tier == 1 then
		local info = UIDropDownMenu_CreateInfo();
		info.text = module.label;
		info.value = module;
		info.hasArrow = true;
		info.keepShownOnClick = true;
		info.notCheckable = true;
		UIDropDownMenu_AddButton(info, tier);
	elseif tier == 2 then
		local info = UIDropDownMenu_CreateInfo();
		info.text = ARMOR;
		info.isTitle = true;
		info.notCheckable = true;
		UIDropDownMenu_AddButton(info, tier);

		local group = clothingGroup(module)
		if #group.categories > 0 then
			UIDropDownMenu_AddButton({ text = group.label, notCheckable = true,
				func = mog.base.DropdownTier2, arg1 = module, arg2 = group }, tier)
		end
		for i, slot in ipairs(module.slotList) do
			if slot.isWeapon and not module.slotList[i - 1].isWeapon then
				local info = UIDropDownMenu_CreateInfo();
				info.text = WEAPON;
				info.isTitle = true;
				info.notCheckable = true;
				UIDropDownMenu_AddButton(info, tier);
			end
			local info = UIDropDownMenu_CreateInfo();
			info.text = slot.label;
			info.value = slot;
			info.notCheckable = true;
			info.func = mog.base.DropdownTier2;
			info.arg1 = module;
			info.arg2 = slot;
			UIDropDownMenu_AddButton(info, tier);
		end
	end
end

-- A catalogue row groups sources by visual. Links for two distinct sources can
-- be identical, so carry the selected modified appearance ID alongside the link.
local picker
local function slotLabel(key)
	return key == "lshoulder" and LEFTSHOULDERSLOT or _G[slotNames[key]]
end

local function acceptsCategory(slotKey, category)
	if not category then return false end
	if slotKey == "mainhand" or slotKey == "offhand" then
		local _, weapon, _, main, off, ranged = C_TransmogCollection.GetCategoryInfo(category)
		return weapon and ((slotKey == "mainhand" and (main or ranged)) or (slotKey == "offhand" and off))
	end
	local location = TransmogUtil.GetTransmogLocation(slotNames[slotKey], Enum.TransmogType.Appearance, false)
	return location and location:GetArmorCategoryID() == category
end

local function pickerAccepts(info)
	if not info then return false end
	if picker.categories then
		for _, category in ipairs(picker.categories) do
			if category.category == info.categoryID then return true end
		end
		return false
	end
	return acceptsCategory(picker.slot, info.categoryID)
end

function mog:OpenNobleNextCatalog(slotKey, callback, drawCard)
	local _, class = UnitClass("player")
	local module = self:GetModule(class)
	if not module or not slotNames[slotKey] or type(callback) ~= "function" or type(drawCard) ~= "function" then return false end
	local category = module.active
	if isClothing(slotKey) then
		category = clothingGroup(module)
		if #category.categories == 0 then return false end
	elseif not category or not acceptsCategory(slotKey, category.category) then
		category = nil
		for _, candidate in ipairs(module.slotList) do
			if acceptsCategory(slotKey, candidate.category) then
				category = candidate
				break
			end
		end
	end
	if not category then return false end

	self.base.ClearFittingCandidate()
	picker = { slot = slotKey, module = module, categories = category.categories, callback = callback, drawCard = drawCard,
		strata = picker and picker.strata or self.frame:GetFrameStrata() }
	self.frame:SetFrameStrata("DIALOG")
	self.frame:SetTitle(("MogIt - %s - %s"):format(slotLabel(slotKey), L["Alt-click to select"]))
	self.frame:Show()
	self.frame:Raise()
	self.base.DropdownTier2(nil, module, category)
	if self.activePreview then self.base.RefreshFittingRoom(self.activePreview) end
	return true
end

mog.frame:HookScript("OnHide", function(frame)
	if picker then
		frame:SetTitle("MogIt")
		frame:SetFrameStrata(picker.strata)
		mog.base.ClearFittingCandidate()
		picker = nil
		if mog.activePreview then mog.base.RefreshFittingRoom(mog.activePreview) end
	end
end)

function mog:CloseNobleNextCatalog()
	if picker then self.frame:Hide() end
end

-- Matches the preview-only ItemModifiedAppearance/Item pair, even with NobleNext disabled.
function mog.base.IsDisplayPreviewSource(source)
	if source.itemID < 1850000 or source.itemID >= 1857815 then return false end
	if source.sourceID == source.itemID and source.itemModID == 0 then return true end
	local index = source.sourceID - 500000 - source.visualID * 5
	return index >= 0 and index < 5 and source.itemID == 1850000 + math.floor(source.visualID / 128) * 5 + index
		and source.itemModID == 1 + source.visualID % 128
end

function mog.base.CatalogSourceInfo(source)
	local info = source and C_TransmogCollection.GetSourceInfo(source)
	if info and not mog.base.IsDisplayPreviewSource(info) then return info end
end

-- Keep only user picks. Revalidate against client data when reading a saved ID.
function mog:GetNobleNextSourceID(itemID, variant)
	itemID, variant = tonumber(itemID), tonumber(variant)
	if not itemID or itemID <= 0 or not variant then return end
	local saved = self.db and self.db.profile.nobleNextSources
	local source = saved and saved[itemID .. ":" .. variant]
	local info = mog.base.CatalogSourceInfo(source)
	if info and info.itemID == itemID and info.itemModID == variant then return source end
	local _, baseSource = C_TransmogCollection.GetItemInfo(itemID)
	info = mog.base.CatalogSourceInfo(baseSource)
	if info and info.itemID == itemID and info.itemModID == variant then return baseSource end
end

function mog.base.SelectSource(data, index)
	data.cycle = index
	data.item = data.items[index]
	data.sourceID = data.sources[index]
	local info = mog.base.CatalogSourceInfo(data.sourceID)
	if not info then data.item, data.sourceID = nil, nil end
	data.frame:ShowIndicator("label")
	local label = info and info.itemID and info.itemModID and ("%d:%d"):format(info.itemID, info.itemModID)
	data.sourceLabel = label
	data.frame:SetText(label or "")
	if label and (not picker or pickerAccepts(info)) then
		data.frame:ShowIndicator("wear")
	elseif data.frame.indicators and data.frame.indicators.wear then
		data.frame.indicators.wear:Hide()
	end
	mog.Item_FrameUpdate(data.frame, data)
end

function mog.base:FrameUpdate(frame, value)
	local items, sources = {}, {}
	local canUse = false
	for _, source in ipairs(value) do
		local info = mog.base.CatalogSourceInfo(source)
		if info then
			local item = mog:GetItemLinkFromSource(source) or ("item:" .. info.itemID)
			tinsert(items, item)
			tinsert(sources, source)
			if info.useErrorType ~= Enum.TransmogUseErrorType.Race and info.useErrorType ~= Enum.TransmogUseErrorType.Faction then
				canUse = true
			end
		end
	end
	if not canUse then
		frame.bg:SetColorTexture(1.0, 0.3, 0.3, 0.2);
	else
		frame.bg:SetColorTexture(0.3, 0.3, 0.3, 0.2);
	end
	frame.data.items = items;
	frame.data.sources = sources;
	if not items[1] then
		frame.data.item, frame.data.sourceID, frame.data.cycle = nil, nil, nil
		frame.data.sourceLabel, frame.data.slotPreview, frame.data.waitingForPickerModel = nil, nil, nil
		frame:SetText("")
		if frame.indicators and frame.indicators.wear then frame.indicators.wear:Hide() end
		frame:ApplyDress()
		return
	end
	for i, item in ipairs(items) do
		if mog:HasItem(sources[i]) then
			frame:ShowIndicator("hasItem");
		end
		if mog.wishlist:IsItemInWishlist(item) then
			frame:ShowIndicator("wishlist");
		end
	end
	mog.base.SelectSource(frame.data, 1);
end

function mog.base:OnEnter(frame, value)
	local data = frame.data;
	mog.ShowItemTooltip(frame, data.item, data.items, data.sourceID);
	if data.item and picker then
		GameTooltip:AddLine(L["Alt-click to select"], 1, 0.82, 0)
		if data.slotPreview == false then
			GameTooltip:AddLine(L["Preview unavailable for this slot."], 1, 0.65, 0)
		end
		GameTooltip:Show()
	end
end

local function rememberSource(info, source)
	local profile = mog.db.profile
	profile.nobleNextSources = profile.nobleNextSources or {}
	profile.nobleNextSources[info.itemID .. ":" .. info.itemModID] = source
end

local function pickSource(source)
	local info = mog.base.CatalogSourceInfo(source)
	if not picker then return end
	if not (pickerAccepts(info) and info.itemID and info.itemModID) then
		mog:Error(L["Choose an appearance for the selected slot."])
		return
	end
	rememberSource(info, source)
	picker.callback(info.itemID, info.itemModID)
end

local itemSlots = {
	INVTYPE_HEAD = "head", INVTYPE_SHOULDER = "shoulders", INVTYPE_BODY = "shirt",
	INVTYPE_CHEST = "chest", INVTYPE_ROBE = "chest", INVTYPE_WAIST = "waist",
	INVTYPE_LEGS = "legs", INVTYPE_FEET = "feet", INVTYPE_WRIST = "wrists",
	INVTYPE_HAND = "hands", INVTYPE_CLOAK = "back", INVTYPE_TABARD = "tabard",
	INVTYPE_WEAPON = "mainhand", INVTYPE_WEAPONMAINHAND = "mainhand",
	INVTYPE_2HWEAPON = "mainhand", INVTYPE_RANGED = "mainhand", INVTYPE_RANGEDRIGHT = "mainhand",
	INVTYPE_WEAPONOFFHAND = "offhand", INVTYPE_HOLDABLE = "offhand", INVTYPE_SHIELD = "offhand",
}

-- The wardrobe owns the entire outfit, including the candidate in its requested slot.
function mog.base.IsPickerCard(frame)
	return picker and frame.type == "catalogue" and mog.active == picker.module
end

function mog.base.DrawPickerCard(frame)
	local data = frame.data
	if not (mog.base.IsPickerCard(frame) and data.sourceID) then return false end
	data.waitingForPickerModel = not frame.model:IsGeoReady()
	data.slotPreview = nil
	if not data.waitingForPickerModel then
		data.slotPreview = picker.drawCard(frame.model, data.sourceID)
	end
	local label = data.sourceLabel or ""
	frame:SetText(data.slotPreview == false and (label .. " (!)") or label)
	return true
end

function mog:RefreshNobleNextCatalog()
	if not picker or not self.frame:IsVisible() then return end
	for _, frame in ipairs(self.models) do
		if frame:IsVisible() then self.base.DrawPickerCard(frame) end
	end
	if self.activePreview then self.base.RefreshFittingRoom(self.activePreview) end
end

-- The fitting room keeps its own equipment. Only the active room overlays that equipment on the draft.
function mog.base.IsPickerPreview(preview)
	return picker and preview and preview == mog.activePreview
end

function mog.base.FittingCandidate(preview, slot)
	local pick = picker and picker.fitting
	if pick and pick.preview == preview and pick.slot == slot then return pick end
end

function mog.base.ClearFittingCandidate()
	local pick = picker and picker.fitting
	if not pick then return end
	picker.fitting = nil
	local button = pick.preview.slots[pick.slot]
	button.icon:SetTexture(button.item and C_Item.GetItemIconByID(button.item) or select(2, GetInventorySlotInfo(pick.slot)))
end

function mog.base.SetFittingCandidate(preview, item, source)
	if not picker or not source then return false end
	local info = mog.base.CatalogSourceInfo(source)
	if not pickerAccepts(info) then return false end
	local slot = mog.mogSlots[GetInventorySlotInfo(slotNames[picker.slot])]
	if not slot or not preview.slots[slot] then return false end
	if preview ~= mog.activePreview then mog:ActivatePreview(preview) end
	mog.base.ClearFittingCandidate()
	picker.fitting = { preview = preview, slot = slot, item = item, source = source }
	preview.slots[slot].icon:SetTexture(C_Item.GetItemIconByID(item))
	mog.base.RefreshFittingRoom(preview)
	return true
end

function mog.base.RefreshFittingRoom(preview)
	local frame = preview.model
	if not mog.base.IsPickerPreview(preview) then
		if frame.data.wardrobeFitting then
			frame.data.wardrobeFitting = nil
			frame:SetText("")
			if preview:IsVisible() then
				frame.model:Undress()
				mog.DressFromPreview(frame, preview)
			end
		end
		return
	end
	if not preview:IsVisible() then return end
	frame.data.wardrobeFitting = true
	frame.data.waitingForPickerModel = not frame.model:IsGeoReady()
	frame:SetText("")
	if frame.data.waitingForPickerModel then return end
	local overrides, missingSource = {}, false
	for key, name in pairs(slotNames) do
		if key ~= "lshoulder" then
			local slot = preview.slots[mog.mogSlots[GetInventorySlotInfo(name)]]
			if slot and slot.item then
				overrides[key] = mog:GetSourceFromItem(slot.item)
				if not overrides[key] then missingSource = true end
			end
		end
	end
	local pick = picker.fitting
	if pick and pick.preview == preview then overrides[picker.slot] = pick.source end
	local complete = picker.drawCard(frame.model, nil, overrides)
	if complete == false or missingSource then frame:SetText(L["Preview unavailable for this slot."]) end
end

local function wearSource(source)
	local info = mog.base.CatalogSourceInfo(source)
	if not (info and info.itemID and info.itemModID) then return end
	local slot
	if picker then
		if not pickerAccepts(info) then mog:Error(L["Choose an appearance for the selected slot."]); return end
		slot = picker.slot
	else
		local _, _, _, equipType = C_Item.GetItemInfoInstant(info.itemID)
		slot = itemSlots[equipType]
	end
	if not slot then mog:Error(L["No equipment slot for this item."]); return end
	rememberSource(info, source)
	if NobleNextAPI and NobleNextAPI.WearDisplayItem then
		NobleNextAPI.WearDisplayItem(slot, info.itemID, info.itemModID)
	else
		local send = C_ChatInfo and C_ChatInfo.SendChatMessage or SendChatMessage
		send((".display %s %d v%d"):format(slot, info.itemID, info.itemModID), "WHISPER", nil, UnitName("player"))
	end
end

mog:CreateIndicator("wear", function(model)
	local button = CreateFrame("Button", nil, model, "UIPanelButtonTemplate")
	button:SetSize(64, 20)
	button:SetPoint("TOPLEFT", 4, -4)
	button:SetText(L["Wear"])
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(picker and L["Wear in slot: %s"]:format(slotLabel(picker.slot)) or L["Wear in the item's own slot"])
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	button:SetScript("OnClick", function()
		wearSource(model:GetParent().data.sourceID)
	end)
	return button
end)

function mog.base.AddPickerMenuItem(menu, data)
	if not picker or not data.sources then return end
	local source = data.sourceID
	if not mog.base.CatalogSourceInfo(source) then return end
	menu:AddButton({ text = L["Try on in NobleNext"], notCheckable = true, func = function()
		CloseDropDownMenus()
		pickSource(source)
	end })
end

function mog.base:OnClick(frame, btn, value)
	if picker and btn == "LeftButton" and IsAltKeyDown() then
		pickSource(frame.data.sourceID)
		return
	end
	mog.Item_OnClick(frame, btn, frame.data);
end

function mog.base.Unlist(module)
	wipe(list);
end

local function itemSort(a, b)
	local aLevel = mog:GetData("item", a, "level") or 0;
	local bLevel = mog:GetData("item", b, "level") or 0;
	if aLevel == bLevel then
		return a > b;
	else
		return aLevel < bLevel;
	end
end

local function buildList(module, slot, list, items)
	for _, item in ipairs(slot) do
		if mog:CheckFilters(module, item) then
			local display = mog:GetData("item", item, "display");
			if display then
				if not items[display] then
					items[display] = {};
					tinsert(list, items[display]);
				end
				tinsert(items[display], item);
			end
		end
	end
end

function mog.base.BuildList(module)
	wipe(list);
	local items = {};
	if module.active and module.active.categories then
		for _, category in ipairs(module.active.categories) do
			buildList(module, category.list, list, items)
		end
	elseif module.active then
		buildList(module, module.active.list, list, items);
	else
		for _, data in pairs(module.slots) do
			buildList(module, data.list, list, items);
		end
	end
	for _,tbl in ipairs(list) do
		sort(tbl, itemSort);
	end
	items = nil;
	return list;
end

mog.base.Help = {
	L["Left click to cycle through items"],
	L["Right click for additional options"],
	L["Shift-left click to link"],
	L["Shift-right click for item URL"],
	L["Ctrl-left click to try on in dressing room"],
	L["Ctrl-right click to preview with MogIt"],
}

function mog.base.GetFilterArgs(filter,item)
	if filter == "name" or filter == "level" or filter == "expansion" or filter == "quality" or filter == "itemLevel" or filter == "bind" or filter == "hasItem" or filter == "chestType" then
		return item;
	elseif filter == "source" then
		return mog:GetData("item", item, "source"),mog:GetData("item", item, "sourceinfo");
	else
		return mog:GetData("item", item, filter);
	end
end

--//


--// Register Modules
local classes = { }

for classID = 1, GetNumClasses() do
	local classInfo = C_CreatureInfo.GetClassInfo(classID)
	table.insert(classes, classInfo)
end

for _, class in ipairs(classes) do
	local module = mog:RegisterModule(class.classFile, mog.moduleVersion, {
		label = class.className,
		base = true,
		classID = class.classID,
		slots = { },
		slotList = { },
		Dropdown = mog.base.Dropdown,
		BuildList = mog.base.BuildList,
		FrameUpdate = mog.base.FrameUpdate,
		OnEnter = mog.base.OnEnter,
		OnClick = mog.base.OnClick,
		Unlist = mog.base.Unlist,
		Help = mog.base.Help,
		GetFilterArgs = mog.base.GetFilterArgs,
		filters = {
			"name",
			"level",
			"itemLevel",
			"source",
			"expansion",
			"quality",
			"bind",
			"chestType",
		},
		sorting = {
			"display",
		},
		sorts = { },
	})
	if module then
		-- dirty fix for now - if the "slot" filter is not present the array is broken unless we do this
		tinsert(module.filters, "hasItem")
	end
end
--//
