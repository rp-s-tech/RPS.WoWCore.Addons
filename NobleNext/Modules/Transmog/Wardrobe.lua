local _, ns = ...
local slots = {
    {"head", "Голова", "HeadSlot"}, {"shoulders", "Плечи", "ShoulderSlot"}, {"lshoulder", "Левое плечо", "ShoulderSlot"},
    {"back", "Спина", "BackSlot"}, {"chest", "Грудь", "ChestSlot"}, {"shirt", "Рубашка", "ShirtSlot"}, {"tabard", "Гербовая накидка", "TabardSlot"},
    {"wrists", "Запястья", "WristSlot"}, {"hands", "Кисти рук", "HandsSlot"}, {"waist", "Пояс", "WaistSlot"}, {"legs", "Ноги", "LegsSlot"},
    {"feet", "Ступни", "FeetSlot"}, {"mainhand", "Правая рука", "MainHandSlot"}, {"offhand", "Левая рука", "SecondaryHandSlot"},
}

-- The native command channel sends a/m/o/f frames with a four-byte echo.
local inventorySlot = C_PaperDollInfo and C_PaperDollInfo.GetInventorySlotInfo or GetInventorySlotInfo
local pending
local sequence = 0
local function request(command, done)
    -- 12.1.5: UnitName("player") can be a secret value while the unit identity
    -- is restricted. C_ChatInfo.SendAddonMessage declares SecretArguments =
    -- "NotAllowed", so guard before creating the token and fail without sending.
    local playerName = UnitName and UnitName("player")
    if issecretvalue and issecretvalue(playerName) then
        playerName = nil
    end
    if type(playerName) ~= "string" or playerName == "" then
        done(nil, "Имя игрока недоступно.")
        return
    end
    sequence = (sequence + 1) % 4096
    local token = { echo = ("~%03x"):format(sequence), lines = {}, done = done }
    pending = token
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, "TrinityCore", "i" .. token.echo .. command, "WHISPER", playerName)
    if not ok or result == false or (type(result) == "number" and result ~= 0) then
        pending = nil
        done(nil, "Команда не отправлена.")
        return
    end
    C_Timer.After(10, function()
        if pending == token then
            pending = nil
            done(nil, "Ответ сервера не получен. Обновите экипировку.")
        end
    end)
end

ns.RegisterAddonPrefix("TrinityCore", function(_, message, channel, sender)
    local t = pending
    if not t or channel ~= "WHISPER" or not ns.Util.IsSelfSender(sender) or message:sub(2,5) ~= t.echo then return end
    local op = message:sub(1,1)
    if op == "a" then t.ack = true
    elseif op == "m" and t.ack then t.lines[#t.lines+1] = message:sub(6)
    elseif op == "f" or op == "o" then
        pending = nil
        if op == "o" and t.ack then t.done(t.lines)
        else t.done(nil, t.lines[1] or "Сервер отклонил команду.") end
    end
end, {key = "display-wardrobe"})

-- .display info reports the appearance item used by DisplayHandler::Hide.
-- Use the command value in the editor and in outfits, including older saves.
local hiddenItems = {
    head = 134110, shoulders = 134112, lshoulder = 134112, shirt = 142503, chest = 168659,
    waist = 143539, legs = 216696, feet = 168664, wrists = 168665, hands = 158329,
    back = 134111, tabard = 142504,
}

local function slotValue(key, value)
    local hidden = hiddenItems[key]
    if hidden and value and (value == tostring(hidden) or value == hidden .. ":0") then return "-1" end
    return value
end

local function readGear(done)
    request("display info", function(lines, err)
        if not lines then done(nil, err); return end
        local gear = {}
        for _, line in ipairs(lines) do
            local key, id, variant = line:match('^"(%a+)":%[(%d+),(%d+)%],?$')
            if key then gear[key] = slotValue(key, id .. ":" .. variant)
            else
                key = line:match('^"(%a+)":null,?$')
                if key then gear[key] = false end
            end
        end
        for _, slot in ipairs(slots) do
            if gear[slot[1]] == nil then done(nil, "Сервер вернул неполный список экипировки."); return end
        end
        done(gear)
    end)
end

local function appearance(value)
    if not value then return end
    local id, variant = value:match("^(%d+):(%d+)$")
    if not id then id = value:match("^%d+$") or (value == "-1" and value) end
    id, variant = tonumber(id), tonumber(variant)
    if id and id <= 4294967295 and (not variant or variant <= 65535) then return id, variant end
end

local clothingTypes = {
    INVTYPE_CHEST = "chest", INVTYPE_ROBE = "chest", INVTYPE_BODY = "shirt",
    INVTYPE_WAIST = "waist", INVTYPE_LEGS = "legs", INVTYPE_TABARD = "tabard",
}
local clothingSlots = {chest = "ChestSlot", shirt = "ShirtSlot", waist = "WaistSlot", legs = "LegsSlot", tabard = "TabardSlot"}
-- The UI lists slots around the model. Dress the underlayers before the pieces covering them.
local slotByKey = {}
for _, slot in ipairs(slots) do slotByKey[slot[1]] = slot end
local wardrobeWear
function ns.WearDisplayItem(key, item, variant, onWorn)
    local slot = slotByKey[key]
    if not slot or type(item) ~= "number" or item < 1 or item > 4294967295 or item % 1 ~= 0
        or type(variant) ~= "number" or variant < 0 or variant > 65535 or variant % 1 ~= 0 then return false end
    if wardrobeWear then return wardrobeWear(key, item, variant, slot[2], onWorn) end
    if pending then ns.Print("Дождитесь ответа сервера по экипировке."); return false end
    request(("display %s %d v%d"):format(key, item, variant), function(lines, err)
        if onWorn and lines and not lines[1] and not err then onWorn() end
        ns.Print(err or (lines and lines[1]) or ("Надето: " .. slot[2] .. " (" .. item .. ":" .. variant .. ")."))
    end)
    return true
end
local dressOrder = {"shirt", "legs", "chest", "feet", "tabard", "waist", "wrists", "hands",
    "back", "head", "shoulders", "mainhand", "offhand"}

local function nativeClothingSlot(value)
    local id = appearance(value)
    if id and id > 0 then
        local _, _, _, equipType = C_Item.GetItemInfoInstant(id)
        return clothingTypes[equipType]
    end
end

local function matchesSource(source, id, variant)
    local info = source and source > 0 and C_TransmogCollection.GetSourceInfo(source)
    return info and info.itemID == id and info.itemModID == variant
end

local function equippedTransmog(slotID, base)
    local location = ItemLocation:CreateFromEquipmentSlot(slotID)
    if not location:IsValid() then return end
    if base then return C_Item.GetBaseItemTransmogInfo(location) end
    return C_Item.GetAppliedItemTransmogInfo(location)
end

local function previewSource(value, slotID, secondary, savedSource)
    local id, variant = appearance(value)
    if not id then return end
    if id == -1 then
        -- A secondary shoulder needs a hidden source; zero would mirror the primary.
        if slotID == inventorySlot("ShoulderSlot") then id = 134112 else return 0 end
    elseif id == 0 then
        if secondary then return 0 end
        local base = equippedTransmog(slotID, true)
        return base and base.appearanceID
    end
    if matchesSource(savedSource, id, variant) then return savedSource end
    if variant and ns.MogItBridge then
        local source = ns.MogItBridge:GetSourceID(id, variant)
        if source then return source end
    end
    local equipped = equippedTransmog(slotID)
    local field = secondary and "secondaryAppearanceID" or "appearanceID"
    if equipped and matchesSource(equipped[field], id, variant) then return equipped[field] end
    local base = not secondary and equippedTransmog(slotID, true)
    if base and matchesSource(base.appearanceID, id, variant) then return base.appearanceID end
    local _, source = C_TransmogCollection.GetItemInfo(id)
    if not variant then return source end
    if matchesSource(source, id, variant) then return source end
end

-- Resolve the same visual on an item of the target type. Fitted sources
-- are passed only to the model; .display always receives the original item.
local previewSlotIndex = { [4]=0, [5]=1, [6]=2, [7]=3, [19]=4 }
local function fittedSource(source, slotID)
    local index = previewSlotIndex[slotID]
    local original = index and C_TransmogCollection.GetSourceInfo(source)
    if not original or not original.visualID or original.visualID <= 0 or original.visualID >= 210000 then return end
    local visual = original.visualID
    local alias = 500000 + visual * 5 + index
    local fitted = C_TransmogCollection.GetSourceInfo(alias)
    if fitted and fitted.visualID == visual and fitted.itemModID == 1 + visual % 128
        and fitted.itemID == 1850000 + math.floor(visual / 128) * 5 + index then return alias end
    -- A hotfixed appearance may have a real item in the requested slot even
    -- when the client's generated projection carriers predate this visual.
    local getSources = C_TransmogCollection.GetAllAppearanceSources
    if not getSources then return end
    for _, id in ipairs(getSources(visual) or {}) do
        local other = id ~= source and id ~= alias and C_TransmogCollection.GetSourceInfo(id)
        if other and other.visualID == visual and other.itemID and other.itemID < 1850000 then
            local slot = nativeClothingSlot(tostring(other.itemID))
            if slot and inventorySlot(clothingSlots[slot]) == slotID then return id end
        end
    end
end

-- Keep the second camera aligned even when rotating or zooming a card.
-- Only visible projected models run this update.
local function syncView(view)
    local target, actor = view.target, view.actor
    local angle = target:GetFacing()
    local x, y, z = target:GetPosition()
    if angle ~= view.angle then actor:SetFacing(angle); view.angle = angle end
    if x ~= view.x or y ~= view.y or z ~= view.z then
        actor:SetPosition(x, y, z)
        view.x, view.y, view.z = x, y, z
    end
    if view.paused ~= target._nnPaused then
        view.paused = target._nnPaused
        actor:SetPaused(view.paused or false)
    end
    if view.upper and target:GetBottom() and view.host:GetBottom() then
        local height = target:GetHeight()
        local offset = target:GetBottom() - view.host:GetBottom()
        if height ~= view.height or offset ~= view.offset or x ~= view.zoom or z ~= view.pan then
            view.height, view.offset, view.zoom, view.pan = height, offset, x, z
            -- MogIt moves the model towards the camera on X and vertically
            -- on Z. Project the waist with that same change in depth.
            local ratio = 0.39
            if (x ~= 0 or z ~= 0) and target.GetCameraPosition then
                local distance = target:GetCameraPosition()
                if distance and distance > 0 then
                    local depth = math.max(0.01, distance - x)
                    ratio = 0.5 - (0.11 * distance + 0.075 * x - 2.45 * z) / depth
                end
            end
            local hem = math.max(1, math.min(height - 1, height * ratio))
            view:SetHeight(hem)
            view.upper:SetPoint("BOTTOMRIGHT", view.host, "BOTTOMRIGHT", 0, offset + hem)
        end
    end
end

local function projectionView(target, worn)
    local field = worn and "_nnWorn" or "_nnHem"
    local view = target[field]
    if not view then
        local host = target:GetParent()
        view = CreateFrame("Frame", nil, worn and target or host)
        target[field], view.target = view, target
        if worn then
            view:SetAllPoints(target)
        else
            -- These views must be siblings. Clipping only the lower actor
            -- leaves the original legs, hands and tail visible behind it.
            local upper = CreateFrame("Frame", nil, host)
            view.upper, view.host = upper, host
            upper:SetPoint("TOPLEFT", host, "TOPLEFT")
            upper:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT")
            upper:EnableMouse(false)
            target:SetParent(upper)
            target:HookScript("OnHide", function()
                ns.ClearDisplayProjection(target)
                target._nnDressSignature = nil
            end)
            view:SetPoint("BOTTOMLEFT", target, "BOTTOMLEFT")
            view:SetPoint("BOTTOMRIGHT", target, "BOTTOMRIGHT")
            view:SetClipsChildren(true)
        end
        view:EnableMouse(false)
        local actor = CreateFrame(worn and "PlayerModel" or "DressUpModel", nil, view)
        view.actor = actor
        actor:SetAllPoints(target)
        actor:EnableMouse(false)
        if not worn then actor:SetAutoDress(false) end
        view:SetScript("OnUpdate", syncView)
        -- WoW rebuilds the camera around the last position on the next show.
        -- Match MogIt's OnHide reset so zoom is not applied twice on reuse.
        view:SetScript("OnHide", function(self)
            self.actor:SetPosition(0, 0, 0)
            self.x, self.angle, self.zoom = nil, nil, nil
        end)
    end
    view:Show()
    local actor = view.actor
    if worn or not view.initialized then
        actor:SetUnit("player")
        view.initialized = true
        view.x, view.angle = nil, nil
    end
    actor:SetLight(target:GetLight())
    syncView(view)
    return view
end

function ns.ClearDisplayProjection(target)
    if target._nnWorn and target._nnWorn:IsShown() then
        target._nnDressSignature = nil
        target._nnWorn:Hide()
        target:SetModelAlpha(target._nnWorn.alpha)
    end
    if target._nnHem and target._nnHem:IsShown() then
        target._nnDressSignature = nil
        target._nnHem:Hide()
        target._nnHem.upper:SetClipsChildren(false)
        target:SetAnimation(0, 0)
    end
end

-- A successful direct equip may arrive before the first wardrobe snapshot.
function ns.ShowWornDisplay(target)
    if not target.SetModelAlpha or not target.GetPosition then return false end
    ns.ClearDisplayProjection(target)
    local view = projectionView(target, true)
    view.alpha = target:GetModelAlpha()
    target:SetModelAlpha(0)
    return true
end

-- Some clients redirect a robe to the chest even with an explicit leg slot.
-- If no fitted source exists, show the hem in a clipped second 3D view.
-- Preserve the actual chest and never send the substitute to the server.
local function showHem(target, source)
    if not target.SetClipsChildren or not target.GetPosition or not source then return false end
    local clip = projectionView(target, false)
    local actor = clip.actor
    actor:Undress()
    local result = actor:SetItemTransmogInfo(ItemUtil.CreateItemTransmogInfo(source), 5, true)
    if result ~= Enum.ItemTryOnReason.Success then
        clip:Hide()
        if result == Enum.ItemTryOnReason.DataPending then return nil end
        return false
    end
    for _, slot in ipairs({6,8,9,10,15,16,17,19}) do
        local info = target:GetItemTransmogInfo(slot)
        if info and info.appearanceID and info.appearanceID > 0 then actor:SetItemTransmogInfo(info,slot,true) end
    end
    -- Start the same variation together. A static pose here used to make
    -- every draft containing a robe appear to have stopped animating.
    clip.upper:SetClipsChildren(true)
    target:SetAnimation(0, 0)
    actor:SetAnimation(0, 0)
    return true
end

-- A normal MogIt card starts with Dress(), which resolves a robe on legs
-- as a chestpiece. Trying on another chestpiece then erases the entire robe.
-- Reconstruct only the missing lower layer, independently of any open draft.
function ns.EquippedRobeSource()
    local legs = inventorySlot("LegsSlot")
    local applied = equippedTransmog(legs)
    local source = applied and applied.appearanceID
    local info = source and source > 0 and C_TransmogCollection.GetSourceInfo(source)
    if info and info.itemID and select(4, C_Item.GetItemInfoInstant(info.itemID)) == "INVTYPE_ROBE" then
        return source
    end
end

-- Dress() can also leave the upper half of the leg robe on the chest.
-- Use the equipped slot data even before the wardrobe is first opened.
function ns.DrawEquippedCandidate(target, source, slot, hem)
    target:Undress()
    for _, key in ipairs(dressOrder) do
        if key ~= "legs" and key ~= slot then
            local id = inventorySlot(slotByKey[key][3])
            local info = equippedTransmog(id)
            if not info or not info.appearanceID or info.appearanceID <= 0 then
                info = equippedTransmog(id, true)
            end
            if info and info.appearanceID and info.appearanceID > 0 then
                target:SetItemTransmogInfo(info, id, key ~= "mainhand")
            end
        end
    end
    local result = target:TryOn(source)
    if result == Enum.ItemTryOnReason.DataPending then return nil end
    if result and result ~= Enum.ItemTryOnReason.Success then return false end
    if slot == "legs" then return true end
    return showHem(target, hem)
end

local function sameVisual(a, b)
    if a == b then return true end
    if not a or a == 0 or not b or b == 0 then return false end
    local first, second = C_TransmogCollection.GetSourceInfo(a), C_TransmogCollection.GetSourceInfo(b)
    return first and second and first.visualID and first.visualID > 0 and first.visualID == second.visualID
end

-- TryOn guesses the slot from the item. Both the wardrobe and MogIt need to
-- detect clients that redirect an appearance even when passed an explicit slot.
function ns.PreviewDisplaySlot(model, info, slotID, sourceSlotID)
    local ignoreChildren = slotID ~= inventorySlot("MainHandSlot")
    if not sourceSlotID or sourceSlotID == slotID then
        local result = model:SetItemTransmogInfo(info, slotID, ignoreChildren)
        if result == Enum.ItemTryOnReason.DataPending then return nil end
        return result == Enum.ItemTryOnReason.Success
    end
    local before = model:GetItemTransmogInfo(slotID)
    local nativeBefore = model:GetItemTransmogInfo(sourceSlotID)
    local alias = fittedSource(info.appearanceID, slotID)
    local look = alias and ItemUtil.CreateItemTransmogInfo(alias, info.secondaryAppearanceID, info.illusionID) or info
    local result = model:SetItemTransmogInfo(look, slotID, ignoreChildren)
    local after = model:GetItemTransmogInfo(slotID)
    local nativeAfter = model:GetItemTransmogInfo(sourceSlotID)
    local function sameLook(a, b)
        return sameVisual(a and a.appearanceID or 0, b and b.appearanceID or 0)
            and sameVisual(a and a.secondaryAppearanceID or 0, b and b.secondaryAppearanceID or 0)
            and (a and a.illusionID or 0) == (b and b.illusionID or 0)
    end
    if result == Enum.ItemTryOnReason.Success and after and sameVisual(after.appearanceID, look.appearanceID)
        and sameLook(nativeAfter, nativeBefore) then return true end
    local function restore(id, old)
        if old and old.appearanceID ~= 0 then model:SetItemTransmogInfo(old, id, true)
        else model:UndressSlot(id) end
    end
    if not sameLook(after, before) then restore(slotID, before) end
    if not sameLook(nativeAfter, nativeBefore) then restore(sourceSlotID, nativeBefore) end
    if result == Enum.ItemTryOnReason.DataPending then return nil end
    return false
end

function ns.CreateDisplayWardrobe(frame)
    local widgets = ns.NNL.Widgets
    local inspector = ns.CreateNGSection(frame, "Ячейка", 244)
    inspector:SetPoint("TOPRIGHT", -8, -8)
    inspector:SetPoint("BOTTOMRIGHT", -8, 31)
    local scene = ns.CreateNGSection(frame, UnitName("player"), nil)
    scene:SetPoint("TOPLEFT", 8, -8)
    scene:SetPoint("BOTTOMRIGHT", inspector, "BOTTOMLEFT", -6, 0)
    local background = scene:CreateTexture(nil, "BACKGROUND", nil, 1)
    background:SetPoint("TOPLEFT", 2, -27)
    -- Keep both preview cameras above the two action rows, even in a mini window.
    background:SetPoint("BOTTOMRIGHT", -2, 78)
    background:SetAtlas("transmog-locationbg")
    -- The unit model follows VisibleItems from the server, including a robe
    -- worn as legs. DressUpModel is only used for unapplied changes.
    local wornModel = CreateFrame("PlayerModel", nil, scene)
    local model = CreateFrame("DressUpModel", nil, scene)
    local function startRotating(self, mouse)
        if mouse ~= "LeftButton" then return end
        local x = GetCursorPosition()
        local facing = self:GetFacing()
        self:SetScript("OnUpdate", function(m)
            m:SetFacing(facing + (GetCursorPosition() - x) * 0.012)
        end)
    end
    local function stopRotating(self) self:SetScript("OnUpdate", nil) end
    for _, view in ipairs({wornModel, model}) do
        view:SetPoint("TOPLEFT", background, "TOPLEFT", 46, -2)
        view:SetPoint("BOTTOMRIGHT", background, "BOTTOMRIGHT", -46, 2)
        view:EnableMouse(true)
        view:SetScript("OnMouseDown", startRotating)
        view:SetScript("OnMouseUp", stopRotating)
        view:SetScript("OnHide", stopRotating)
    end
    model:SetAutoDress(true)
    model:Hide()
    wornModel:RegisterUnitEvent("UNIT_MODEL_CHANGED", "player")
    wornModel:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player")
    wornModel:SetScript("OnEvent", function(self)
        if self:IsVisible() then self:RefreshUnit() end
    end)

    local function label(parent, text, x, y, font)
        local f = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
        f:SetPoint("TOPLEFT", x, y)
        f:SetPoint("TOPRIGHT", -12, y)
        f:SetJustifyH("LEFT")
        f:SetText(text)
        return f
    end
    local function button(parent, text, x, y, width, click, variant)
        local b = widgets.CreateButton(parent, {text=text, width=width, onClick=click, variant=variant})
        b:SetPoint("TOPLEFT", x, y)
        return b
    end
    local footer = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    footer:SetPoint("BOTTOMLEFT", 8, 3)
    footer:SetPoint("BOTTOMRIGHT", -8, 3)
    footer:SetHeight(24)
    if ns.NNL.Theme then ns.NNL.Theme.Apply(footer, "input") end
    local status = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetPoint("LEFT", 18, 0)
    status:SetPoint("RIGHT", -8, 0)
    status:SetJustifyH("LEFT")
    local function SetNote(text, level)
        status:SetText(text)
        if ns.NNL.Theme and ns.NNL.Theme.MarkStatus then ns.NNL.Theme.MarkStatus(status, level or "info") end
    end
    local slotIcon = inspector:CreateTexture(nil, "ARTWORK")
    slotIcon:SetSize(36, 36)
    slotIcon:SetPoint("TOPLEFT", 12, -38)
    local iconBorder = CreateFrame("Frame", nil, inspector, "BackdropTemplate")
    iconBorder:SetPoint("TOPLEFT", slotIcon, "TOPLEFT", -1, 1)
    iconBorder:SetPoint("BOTTOMRIGHT", slotIcon, "BOTTOMRIGHT", 1, -1)
    iconBorder:SetBackdrop({edgeFile="Interface\\Buttons\\WHITE8X8", edgeSize=1})
    local title = label(inspector, "", 56, -36, "GameFontNormalLarge")
    local worn = label(inspector, "", 56, -57)
    worn:SetHeight(32)
    worn:SetWordWrap(true)
    local itemDetails = label(inspector, "", 12, -96, "GameFontDisableSmall")
    itemDetails:SetWordWrap(false)
    local entryHint = label(inspector, "ID предмета или ID:вариант.\nAlt + ЛКМ в MogIt - примерить.", 12, -116)
    entryHint:SetHeight(28)
    local field = widgets.CreateEditBox(inspector, {width=220})
    field:SetPoint("TOPLEFT", 12, -150)
    field:SetMaxLetters(22)
    widgets.SetTooltip(field, "ID предмета или ID:вариант", nil, "ANCHOR_TOP")

    local draft, buttons = {}, {}
    local current, selected, busy, revision = nil, nil, false, 0
    local active = slots[1]
    local confirm, chooseOutfit, saveOutfit, deleteOutfit, applyGlow
    local updateDraftPresentation
    local pendingItemNames = {}
    local function updateInspector()
        local value = draft[active[1]]
        local id, variant = appearance(value)
        local _, empty = inventorySlot(active[3])
        local texture = id and id > 0 and C_Item.GetItemIconByID(id) or empty
        slotIcon:SetTexture(texture)
        slotIcon:SetVertexColor(1, 1, 1)
        iconBorder:SetBackdropBorderColor(0.4, 0.42, 0.48, 0.9)
        if id == -1 then
            worn:SetText("|cffff8888Слот скрыт|r")
            itemDetails:SetText("Скрытие ячейки")
        elseif id == 0 then
            worn:SetText("Обычный вид экипировки")
            itemDetails:SetText("Облик надетого предмета")
        elseif id and id > 0 then
            local name = C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
                or C_Item.GetItemInfo and C_Item.GetItemInfo(id)
            local quality = C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(id)
            if issecretvalue and issecretvalue(quality) then quality = nil end
            local color = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
            if color then iconBorder:SetBackdropBorderColor(color.r, color.g, color.b, 1) end
            if color and color.hex and name then name = color.hex .. name .. "|r" end
            local completed = pendingItemNames[id] == "failed" or pendingItemNames[id] == "loaded"
            worn:SetText(name or (completed and "Название предмета недоступно" or "Загрузка названия предмета..."))
            itemDetails:SetText("ID: " .. id .. " (Вариант: " .. (variant or 0) .. ")")
            if not name and not pendingItemNames[id] and frame:IsVisible() and C_Item.RequestLoadItemDataByID then
                pendingItemNames[id] = true
                C_Item.RequestLoadItemDataByID(id)
            end
        else
            worn:SetText(current and "Ячейка пуста" or "Обновите экипировку")
            itemDetails:SetText("")
        end
    end
    local previewHint = model:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    previewHint:SetPoint("TOPLEFT", 40, -4)
    previewHint:SetPoint("TOPRIGHT", -40, -4)
    local function drawSlot(target, key, value, source, left, leftSource)
        if not value then return true end
        local slotID = inventorySlot(slotByKey[key][3])
        local primary = previewSource(value, slotID, false, source)
        if primary == nil then return false end
        if primary == 0 then return true end
        local secondary
        if key == "shoulders" and left then
            secondary = previewSource(left, slotID, true, leftSource)
            if secondary == nil then return false end
        end
        local native = clothingSlots[key] and nativeClothingSlot(value)
        local worn = (key == "mainhand" or key == "offhand") and equippedTransmog(slotID)
        local info = ItemUtil.CreateItemTransmogInfo(primary, secondary, worn and worn.illusionID or 0)
        return ns.PreviewDisplaySlot(target, info, slotID, native and inventorySlot(clothingSlots[native]))
    end

    -- The catalogue is a satellite of the real NobleNext window that currently
    -- HOSTS this module: the main shell while it is docked, or the Transmog
    -- mini/popout window while the module lives there. Walking up from this
    -- frame is the only reliable way to tell them apart: while the module is a
    -- popout the main shell is hidden, so handing the shell to MogIt made
    -- Ctrl+Click/"В примерочную" open an empty hidden window instead of the
    -- visible Transmog mini window.
    local function resolveHostWindow(widget)
        local current = widget
        for _ = 1, 8 do
            if not current then break end
            local parent = current.GetParent and current:GetParent()
            if not parent or parent == UIParent then return current end
            current = parent
        end
        return (ns._shell and ns._shell.frame) or widget
    end
    -- Render the same complete snapshot on the main model, the outfit tiles
    -- and recycled MogIt cards. The card override never changes the draft.
    local picker, retryTimer, retryData
    local projections = setmetatable({}, {__mode="k"})
    local retryModels = setmetatable({}, {__mode="k"})
    local function dressPreview(target, gear, overrides, managed)
        if not current then return false end
        if target.IsVisible and not target:IsVisible() or target.IsGeoReady and not target:IsGeoReady() then
            target._nnDressSignature = nil
            target._nnDressResult = nil
            target._nnPendingProjection = true
            return nil
        end
        local parts = {}
        local matchesPlayer = managed and overrides and target.SetModelAlpha and target.GetPosition
        for _, slot in ipairs(slots) do
            local key = slot[1]
            local value = gear[key]
            if value == nil then value = current[key] end
            if matchesPlayer then
                local source = overrides[key]
                if source then
                    local id, variant = appearance(current[key])
                    matchesPlayer = matchesSource(source, id, variant)
                elseif value ~= current[key] then
                    matchesPlayer = false
                end
            end
            parts[#parts+1] = key .. "=" .. tostring(value) .. ":" ..
                tostring(gear.previewSources and gear.previewSources[key]) .. ":" .. tostring(overrides and overrides[key])
        end
        -- Applying a draft can leave every item and override unchanged. Still
        -- switch to the exact VisibleItems view once the server confirms it.
        if matchesPlayer then parts[#parts+1] = "worn" end
        local signature = table.concat(parts, ";")
        local state = projections[target]
        if state and state.signature == signature and target._nnDressSignature == signature then
            return target._nnDressResult
        end
        if not state or state.signature ~= signature or target._nnDressSignature ~= signature and not state.retrying then
            state = {signature=signature, retries=0}
            projections[target] = state
        end
        state.gear, state.overrides, state.items, state.managed = gear, overrides, {}, managed
        state.pending = false
        local function entry(key)
            local source = overrides and overrides[key]
            if not source and overrides and key == "lshoulder" and gear.lshoulder == gear.shoulders then
                source = overrides.shoulders
            end
            if source then
                local candidate = C_TransmogCollection.GetSourceInfo(source)
                if candidate then return candidate.itemID .. ":" .. candidate.itemModID, source end
                return nil, source
            end
            local v = gear[key]
            if v == nil then v = current[key] end
            return slotValue(key, v), gear.previewSources and gear.previewSources[key]
        end
        local function waiting(value, source, key)
            local id = appearance(value)
            if not id and source then
                local info = C_TransmogCollection.GetSourceInfo(source)
                id = info and info.itemID
            end
            if id and id > 0 then state.items[id] = true end
            local native = key and clothingSlots[key] and nativeClothingSlot(value)
            local targetSlot = key and inventorySlot(slotByKey[key][3])
            if native and inventorySlot(clothingSlots[native]) ~= targetSlot then
                local primary = source or previewSource(value, targetSlot, false)
                local alias = primary and fittedSource(primary, targetSlot)
                local info = alias and C_TransmogCollection.GetSourceInfo(alias)
                if info and info.itemID and info.itemID > 0 then state.items[info.itemID] = true end
            end
        end
        if matchesPlayer and ns.ShowWornDisplay(target) then
            target._nnDressSignature, target._nnDressResult, target._nnPendingProjection = signature, true, false
            return true
        end
        ns.ClearDisplayProjection(target)
        target:Undress()
        local hem
        local missing, loading = false, false
        local left, leftSource = entry("lshoulder")
        for _, key in ipairs(dressOrder) do
            local v, source = entry(key)
            local ok
            if (v or not source) and (key ~= "shoulders" or left or not leftSource) then
                ok = drawSlot(target, key, v, source, left, leftSource)
            end
            if ok == false and key == "legs" and target.SetClipsChildren and target.SetAnimation then
                local item = appearance(v)
                if item and item > 0 and select(4,C_Item.GetItemInfoInstant(item))=="INVTYPE_ROBE" then
                    hem = source or previewSource(v, 7, false)
                    if hem then ok = true end
                end
            end
            if not ok then
                if ok == nil then
                    loading = true
                    waiting(v, source, key)
                    if key == "shoulders" then waiting(left, leftSource) end
                else missing = true end
                -- Keep the previous layer when a pending/rejected item cannot be drawn.
                local baseline = overrides and gear or current
                if v ~= baseline[key] or key == "shoulders" and left ~= baseline.lshoulder then
                    local sources = baseline.previewSources
                    drawSlot(target, key, slotValue(key, baseline[key]), sources and sources[key],
                        slotValue("lshoulder", baseline.lshoulder), sources and sources.lshoulder)
                end
            end
        end
        if hem then
            local shown = showHem(target, hem)
            if shown == nil then loading = true; waiting(nil, hem)
            elseif not shown then missing = true end
        end
        state.pending = loading and state.retries == 0
        target._nnPendingProjection = state.pending
        local result = not missing and not loading
        if state.pending then result = nil end
        target._nnDressSignature, target._nnDressResult = signature, result
        -- Request item data AFTER state.pending and signature are committed: in 12.1.5
        -- RequestLoadItemDataByID can fire ITEM_DATA_LOAD_RESULT synchronously when the
        -- item is already cached, scheduling the single bounded retryData pass.
        if state.pending and C_Item and C_Item.RequestLoadItemDataByID then
            for id in pairs(state.items) do
                pcall(C_Item.RequestLoadItemDataByID, id)
            end
        end
        return result
    end
    local draftRetryTimer, draftRetrySig, draftRetryCount
    local function paintDraft()
        if draftRetryTimer then draftRetryTimer:Cancel(); draftRetryTimer = nil end
        if current and model:IsVisible() then
            local complete = dressPreview(model, draft)
            previewHint:SetText(complete == nil and "Загрузка обликов..." or not complete and "Часть обликов недоступна для этой примерки."
                or model._nnHem and model._nnHem:IsShown() and "Ноги: примерный вид подола" or "")
            if complete == nil then
                -- When switching from wornModel to model, RefreshUnit() makes IsGeoReady()
                -- temporarily false and dressPreview leaves _nnDressSignature == nil.
                -- Use a fallback token so the bounded retry still fires once geometry settles.
                local sig = model._nnDressSignature or "__geo_pending__"
                if C_Timer and C_Timer.NewTimer then
                    if draftRetrySig ~= sig then
                        draftRetrySig, draftRetryCount = sig, 0
                    end
                    if draftRetryCount < 3 then
                        draftRetryCount = draftRetryCount + 1
                        local delay = draftRetryCount == 1 and 0.20 or (draftRetryCount == 2 and 0.45 or 0.90)
                        draftRetryTimer = C_Timer.NewTimer(delay, function()
                            draftRetryTimer = nil
                            if current and model:IsVisible() and model._nnDressResult == nil then
                                model._nnDressSignature = nil
                                paintDraft()
                            end
                        end)
                    end
                end
            else
                draftRetrySig, draftRetryCount = nil, 0
            end
        end
    end
    retryData = function()
        if retryTimer then retryTimer:Cancel(); retryTimer = nil end
        local ready = retryModels
        retryModels = setmetatable({}, {__mode="k"})
        if not frame:IsVisible() then return end
        local changed = {}
        for target, state in pairs(ready) do
            -- An intermediate repaint (for example the catalogue's open-time
            -- readiness pass) may replace the state object while keeping the
            -- same signature. Comparing identity only (projections[target] == state)
            -- used to cancel the single authorized retry exactly then; compare the
            -- signature of the CURRENT state instead and retry on its behalf.
            local currentState = projections[target]
            if currentState and currentState.pending and currentState.retries == 0
                and currentState.signature == state.signature
                and target._nnDressSignature == state.signature and (not target.IsVisible or target:IsVisible()) then
                currentState.retries, currentState.retrying = 1, true
                target._nnDressSignature = nil
                if not currentState.managed then
                    dressPreview(target, currentState.gear, currentState.overrides)
                end
                changed[target] = true
            end
        end
        if changed[model] then paintDraft() end
        if picker then picker:Repaint() end
        if ns.MogItBridge and next(changed) then ns.MogItBridge:Refresh(true, changed) end
        for target in pairs(changed) do
            local state = projections[target]
            if state then state.retrying = nil end
        end
    end
    frame:RegisterEvent("ITEM_DATA_LOAD_RESULT")
    frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    frame:HookScript("OnEvent", function(_, event, itemID, success)
        if (event ~= "ITEM_DATA_LOAD_RESULT" and event ~= "GET_ITEM_INFO_RECEIVED") or not itemID then return end
        if pendingItemNames[itemID] == true then
            pendingItemNames[itemID] = success and "loaded" or "failed"
            if frame:IsVisible() and appearance(draft[active[1]]) == itemID then updateInspector() end
        end
        if not frame:IsVisible() then return end
        local failed = {}
        for target, state in pairs(projections) do
            if state.pending and state.retries == 0 and state.items[itemID]
                and target._nnDressSignature == state.signature and (not target.IsVisible or target:IsVisible()) then
                if success == false then
                    state.pending = false
                    target._nnPendingProjection, target._nnDressResult = false, false
                    retryModels[target] = nil
                    failed[target] = true
                elseif success == true then retryModels[target] = state end
            end
        end
        if next(retryModels) and not retryTimer then retryTimer = C_Timer.NewTimer(0.4, retryData) end
        if ns.MogItBridge and next(failed) then ns.MogItBridge:Refresh(true, failed) end
    end)
    local function draftModelReady()
        model._nnDressSignature = nil
        paintDraft()
    end
    local requestDraftModel = widgets.BindModelReady(model, draftModelReady)
    local previewTimer
    local function schedulePreview()
        model._nnDressSignature = nil
        if previewTimer then previewTimer:Cancel() end
        previewTimer = C_Timer.NewTimer(0.12, function()
            previewTimer = nil
            if frame:IsVisible() and current then
                local changed = false
                for _, slot in ipairs(slots) do
                    if draft[slot[1]] ~= current[slot[1]] then changed = true; break end
                end
                local switching = changed ~= model:IsShown()
                if switching then
                    local previous, nextView = wornModel, model
                    if not changed then previous, nextView = model, wornModel end
                    nextView:SetFacing(previous:GetFacing())
                end
                wornModel:SetShown(not changed)
                model:SetShown(changed)
                if changed then
                    if switching then
                        model:RefreshUnit()
                        requestDraftModel()
                    end
                    paintDraft()
                else
                    wornModel:RefreshUnit()
                end
                if ns.MogItBridge then ns.MogItBridge:Refresh() end
            end
        end)
    end
    local hideButton, resetButton, catalog
    local function updateIcon(slot)
        local b = buttons[slot[1]]
        local id = appearance(draft[slot[1]])
        local _, empty = inventorySlot(slot[3])
        b.icon:SetTexture(id and id > 0 and C_Item.GetItemIconByID(id) or empty)
        b.icon:SetDesaturated(not (current and current[slot[1]]))
        b.icon:SetAlpha(id == -1 and 0.35 or 1)
        b.hidden:SetShown(id == -1)
        b.hiddenBackdrop:SetShown(id == -1)
        b.border:SetAtlas(active == slot and "transmog-gearslot-selected" or "transmog-gearslot-default")
        local changed = current and draft[slot[1]] ~= current[slot[1]]
        b.border:SetVertexColor(1, changed and 0.78 or 1, changed and 0.25 or 1)
        b.changed:SetShown(current and draft[slot[1]] ~= current[slot[1]] or false)
        widgets.SetTooltip(b, slot[2], draft[slot[1]] or "Ячейка пуста")
    end
    local function closeCatalog()
        revision = revision + 1
        if ns.MogItBridge then ns.MogItBridge:Close(true) end
    end
    local function selectSlot(slot, keepCatalog)
        field:ClearFocus()
        local old = active
        active = slot
        if not keepCatalog and (old ~= slot or not (current and current[slot[1]])) then closeCatalog() end
        updateIcon(old)
        updateIcon(active)
        title:SetText(slot[2])
        local value = current and current[slot[1]]
        updateInspector()
        field:SetText(draft[slot[1]] or "")
        local editable = value and not busy or false
        field:SetEnabled(editable)
        hideButton:SetEnabledEx(editable and active[1] ~= "mainhand" and active[1] ~= "offhand")
        resetButton:SetEnabledEx(editable)
        local available, reason = false, "Для выбора из каталога включите MogIt."
        if ns.MogItBridge then available, reason = ns.MogItBridge:IsAvailable() end
        catalog:SetEnabledEx(editable and available, not value and "Сначала наденьте предмет в эту ячейку." or reason)
    end
    for i, slot in ipairs(slots) do
        local b = CreateFrame("Button", nil, scene)
        buttons[slot[1]] = b
        b:SetSize(38, 38)
        b:SetFrameLevel(model:GetFrameLevel() + 1)
        if i <= 7 then
            b:SetPoint("TOPLEFT", 8, -34 - (i-1)*40)
        elseif i <= 12 then
            b:SetPoint("TOPRIGHT", -8, -34 - (i-8)*40)
        else
            b:SetPoint("BOTTOM", i==13 and -108 or 108, 6)
        end
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetPoint("CENTER")
        b.icon:SetSize(30, 30)
        b.border = b:CreateTexture(nil, "OVERLAY")
        b.border:SetAllPoints()
        b.changed = b:CreateTexture(nil, "OVERLAY", nil, 1)
        b.changed:SetAtlas("transmog-icon-tick")
        b.changed:SetSize(13,13)
        b.changed:SetPoint("TOPRIGHT")
        b.hiddenBackdrop = b:CreateTexture(nil, "ARTWORK", nil, 2)
        b.hiddenBackdrop:SetSize(28, 12)
        b.hiddenBackdrop:SetPoint("BOTTOM", b, "BOTTOM", 0, 4)
        b.hiddenBackdrop:SetColorTexture(0.04, 0.03, 0.02, 0.75)
        b.hidden = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.hidden:SetPoint("BOTTOM", b, "BOTTOM", 0, 4)
        b.hidden:SetText("Скр.")
        updateIcon(slot)
        b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
        b:SetScript("OnClick", function() if not busy then selectSlot(slot) end end)
    end
    local function setDraft(value, key)
        key = key or active[1]
        if busy or not current or not current[key] then return end
        if key == "shoulders" and draft.lshoulder == draft.shoulders then
            draft.lshoulder = value
            updateIcon(slots[3])
        end
        draft[key] = value
        updateIcon(slotByKey[key])
        updateInspector()
        if updateDraftPresentation then updateDraftPresentation() end
        schedulePreview()
    end
    field:SetScript("OnTextChanged", function(self, user)
        if user then setDraft(self:GetText()) end
    end)
    local function choose(value)
        if not current or not current[active[1]] or busy then return end
        field:SetText(value)
        setDraft(value)
    end
    local function retarget(key)
        if busy or not current or not current[key] then
            SetNote("Для примерки нужен предмет в выбранной ячейке.", "error")
            return false
        end
        selectSlot(slotByKey[key], true)
        return true
    end
    ns.DrawDisplayCandidate = function(target, key, source)
        if not current or not slotByKey[key] then return false end
        return dressPreview(target, draft, {[key]=source}, true)
    end
    local pendingExternalPreview
    local function showExternalPreview()
        if not pendingExternalPreview or not frame:IsVisible() or busy then return end
        local pending = pendingExternalPreview
        pendingExternalPreview = nil
        if not current or not retarget(pending.key) then return end
        choose(pending.value)
        if pending.drawn then pending.drawn() end
    end
    hideButton = button(inspector, "Скрыть", 12, -180, 106, function() choose("-1") end, "subtle")
    resetButton = button(inspector, "Сбросить", 124, -180, 108, function() choose("0") end, "subtle")
    local apply
    catalog = button(inspector, "Каталог MogIt", 12, -210, 220, function()
        if busy or not current or not current[active[1]] then return end
        if not ns.MogItBridge or not ns.MogItBridge:IsAvailable() then return end
        revision = revision + 1
        local openedAt = revision
        local opened = ns.MogItBridge:Open(active[1], function(item, variant)
            if revision == openedAt and frame:IsVisible() then choose(item .. ":" .. variant) end
        end, function(cardModel, sourceID, overrides)
            if revision ~= openedAt or not current then return false end
            if sourceID then overrides = { [active[1]] = sourceID } end
            return dressPreview(cardModel, draft, overrides, true)
        end, {label=active[2], retarget=retarget, apply=function() if apply then apply() end end,
            isDraft=function(item, variant) return draft[active[1]] == item .. ":" .. variant end,
            owner=resolveHostWindow(frame)})
        SetNote(opened and "Alt + ЛКМ по предмету в MogIt - примерить вариант." or "Для этой ячейки каталог недоступен.")
    end, "primary")
    catalog:SetHeight(28)
    local quickLook = CreateFrame("Frame", nil, scene)
    quickLook:SetPoint("BOTTOM", scene, "BOTTOM", 0, 50)
    quickLook:SetSize(254, 22)
    local function QuickHide(text, keys, x, width)
        local action = widgets.CreateButton(quickLook, {text=text, width=width, height=22, variant="subtle", onClick=function()
            if busy or not current then return end
            for _, key in ipairs(keys) do setDraft("-1", key) end
            field:SetText(draft[active[1]] or "")
        end})
        action:SetPoint("TOPLEFT", x, 0)
        return action
    end
    local hideHeadBack = QuickHide("Без шлема и плаща", {"head", "back"}, 0, 152)
    local hideShoulders = QuickHide("Без плеч", {"shoulders", "lshoulder"}, 158, 96)
    local function render(gear)
        for _, slot in ipairs(slots) do
            local key = slot[1]
            draft[key] = current and current[key] and (slotValue(key, gear[key]) or current[key]) or false
            updateIcon(slot)
        end
        draft.previewSources = gear and gear.previewSources
        selectSlot(active)
        if updateDraftPresentation then updateDraftPresentation() end
        schedulePreview()
    end
    local function refresh(note, wornSlot, failed, onWorn)
        busy = true
        pendingItemNames = {}
        if updateDraftPresentation then updateDraftPresentation() end
        SetNote("Чтение экипировки...")
        readGear(function(gear, err)
            local previous = current
            busy, current = false, gear
            local view = gear
            if wornSlot and previous and gear then
                view = { previewSources = draft.previewSources }
                for _, slot in ipairs(slots) do
                    local key = slot[1]
                    if key ~= wornSlot and previous[key] and draft[key] ~= previous[key] then
                        view[key] = draft[key]
                    end
                end
            end
            render(view)
            SetNote(err or note or "Показан текущий облик.", (err or failed) and "error" or "success")
            showExternalPreview()
            if wornSlot and wornSlot ~= "" and not err then
                updateDraftPresentation()
                if onWorn then onWorn(gear[wornSlot]) end
            end
        end)
    end
    -- Once the panel exists, wear keeps unrelated draft slots and refreshes its snapshot.
    wardrobeWear = function(key, item, variant, slotLabel, onWorn)
        if busy then ns.Print("Дождитесь ответа сервера по экипировке."); return false end
        busy = true
        if updateDraftPresentation then updateDraftPresentation() end
        request(("display %s %d v%d"):format(key, item, variant), function(lines, err)
            local failure = err or (lines and lines[1])
            local note = failure or ("Надето: " .. slotLabel .. " (" .. item .. ":" .. variant .. ").")
            ns.Print(note)
            if frame:IsVisible() then
                -- Keep other draft edits. On rejection also keep the target draft.
                refresh(note, failure and "" or key, failure, onWorn)
            else
                busy = false
                if not failure then
                    if current then
                        current[key] = slotValue(key, item .. ":" .. variant)
                        draft[key] = current[key]
                    end
                    if onWorn then onWorn() end
                end
            end
        end)
        return true
    end
    apply = function()
        if busy or not current then return end
        local changes, primaryChanged = {}, false
        for _, slot in ipairs(slots) do
            local key, value = slot[1], draft[slot[1]]
            -- A primary shoulder command also writes the secondary. Restore it only for an asymmetric pair.
            local changed = value ~= current[key]
            if key == "lshoulder" and primaryChanged then changed = value ~= draft.shoulders end
            if current[key] and changed then
                local id, variant = appearance(value)
                if not id then
                    SetNote("Проверьте значение в поле «" .. slot[2] .. "»."); return
                end
                changes[#changes+1] = { key, id .. (variant and (" v" .. variant) or ""), slot[2] }
                if key == "shoulders" then primaryChanged = true end
            end
        end
        if #changes == 0 then SetNote("Этот облик уже надет."); return end
        busy = true
        if updateDraftPresentation then updateDraftPresentation() end
        local function nextSlot(i)
            local change = changes[i]
            if not change then refresh("Облик обновлён по данным сервера."); return end
            SetNote("Применение образа: осталось " .. (#changes - i + 1) .. " ячеек. " .. change[3])
            request("display " .. change[1] .. " " .. change[2], function(lines, err)
                if err or lines[1] then
                    refresh(change[3] .. " - " .. (err or lines[1]), nil, true); return
                end
                nextSlot(i+1)
            end)
        end
        readGear(function(gear, err)
            if not gear then
                busy, current = false, nil
                render(nil)
                SetNote(err, "error")
                return
            end
            for _, slot in ipairs(slots) do
                if gear[slot[1]] ~= current[slot[1]] then
                    busy, current = false, gear
                    render(gear)
                    SetNote("Экипировка изменилась. Проверьте наряд и примените снова.")
                    return
                end
            end
            nextSlot(1)
        end)
    end
    NobleNextCharDB = NobleNextCharDB or {}
    NobleNextCharDB.displayOutfits = NobleNextCharDB.displayOutfits or {}
    local outfits = NobleNextCharDB.displayOutfits
    label(inspector, "Мои наряды", 12, -256, "GameFontNormal")
    local nameBox = widgets.CreateEditBox(inspector, {width=220, clearable=true})
    nameBox:SetPoint("TOPLEFT", 12, -314)
    nameBox:SetMaxLetters(32)
    local placeholder = nameBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    placeholder:SetPoint("LEFT", 6, 0)
    placeholder:SetText("Название наряда")
    nameBox:HookScript("OnTextChanged", function(self) placeholder:SetShown(self:GetText() == "") end)
    widgets.SetTooltip(nameBox, "Название наряда", nil, "ANCHOR_TOP")
    picker = ns.CreateDisplayOutfitPicker(frame, outfits, function(name)
        if busy or not current or not outfits[name] then return false end
        selected = name
        nameBox:SetText(name)
        render(outfits[name])
        SetNote("Примерка: " .. name)
        updateDraftPresentation()
        return true
    end, dressPreview)
    chooseOutfit = button(inspector, "Выберите наряд", 12, -282, 220, function()
        if current and not busy then picker:Toggle() end
    end, "secondary")
    confirm = widgets.CreateButton(scene, {
        text = "Применить", width = 160, height = 30, variant = "primary", onClick = apply,
    })
    confirm:SetFrameLevel(model:GetFrameLevel() + 1)
    confirm:SetPoint("BOTTOM", scene, "BOTTOM", 0, 10)
    local reload = button(inspector, "Обновить", 0, 0, 86, function() if not busy then refresh() end end)
    reload:ClearAllPoints()
    reload:SetPoint("TOPRIGHT", -8, -3)
    saveOutfit = button(inspector, "Сохранить надетое", 12, -346, 220, function()
        if busy then return end
        local name = strtrim(nameBox:GetText())
        if name == "" then
            local number = 1
            while outfits["Наряд #" .. number] do number = number + 1 end
            name = "Наряд #" .. number
            nameBox:SetText(name)
        end
        -- Explicit ASCII control range: the C runtime locale may flag 0x98/0xAD inside Cyrillic UTF-8.
        if name:find("[\127|%z\1-\31]") then SetNote("Введите название наряда."); return end
        busy = true
        if updateDraftPresentation then updateDraftPresentation() end
        readGear(function(gear, err)
            busy = false
            if not gear then updateDraftPresentation(); SetNote(err, "error"); return end
            -- Keep exact sources even for colors that were equipped without using MogIt.
            local sources = {}
            for _, slot in ipairs(slots) do
                local key = slot[1]
                local id, variant = appearance(gear[key])
                if id and id > 0 then
                    local slotID = inventorySlot(slot[3])
                    local wornInfo = equippedTransmog(slotID)
                    local source = wornInfo and wornInfo[key == "lshoulder" and "secondaryAppearanceID" or "appearanceID"]
                    if key ~= "lshoulder" and not matchesSource(source, id, variant) then
                        local base = equippedTransmog(slotID, true)
                        source = base and base.appearanceID
                    end
                    if matchesSource(source, id, variant) then sources[key] = source end
                end
            end
            gear.previewSources = sources
            current, selected, outfits[name] = gear, name, gear
            render(gear)
            picker:Refresh(selected)
            SetNote("Сохранён наряд «" .. name .. "».")
        end)
    end, "primary")
    deleteOutfit = button(inspector, "Удалить наряд", 12, -378, 220, function()
        if busy or not selected then return end
        outfits[selected], selected = nil, nil
        nameBox:SetText("")
        picker:Refresh(selected)
        if current then render(current) end
        SetNote("Наряд удалён из коллекции.")
    end, "danger")
    applyGlow = CreateFrame("Frame", nil, confirm, "BackdropTemplate")
    applyGlow:SetPoint("TOPLEFT", -2, 2)
    applyGlow:SetPoint("BOTTOMRIGHT", 2, -2)
    applyGlow:SetBackdrop({edgeFile="Interface\\Buttons\\WHITE8X8", edgeSize=1})
    applyGlow:SetBackdropBorderColor(0.90, 0.72, 0.30, 1)
    applyGlow:EnableMouse(false)
    local pulse
    if applyGlow.CreateAnimationGroup then
        pulse = applyGlow:CreateAnimationGroup()
        pulse:SetLooping("REPEAT")
        for order, alpha in ipairs({{0.4, 1}, {1, 0.4}}) do
            local animation = pulse:CreateAnimation("Alpha")
            animation:SetFromAlpha(alpha[1])
            animation:SetToAlpha(alpha[2])
            animation:SetDuration(0.7)
            animation:SetOrder(order)
        end
    end
    local hadChanges = false
    updateDraftPresentation = function()
        local changed, count = false, 0
        if current then
            for _, slot in ipairs(slots) do
                if current[slot[1]] and draft[slot[1]] ~= current[slot[1]] then changed = true; break end
            end
        end
        for _ in pairs(outfits) do count = count + 1 end
        chooseOutfit:SetText("Выберите наряд (" .. count .. ")")
        chooseOutfit:SetEnabledEx(not busy and current ~= nil)
        saveOutfit:SetEnabledEx(not busy)
        deleteOutfit:SetEnabledEx(not busy and selected ~= nil and outfits[selected] ~= nil)
        confirm:SetEnabledEx(not busy and changed)
        hideHeadBack:SetEnabledEx(not busy and current ~= nil)
        hideShoulders:SetEnabledEx(not busy and current ~= nil)
        applyGlow:SetShown(not busy and changed)
        if pulse then
            if changed and not busy and frame:IsVisible() then pulse:Play() else pulse:Stop() end
        end
        if not busy and changed then
            SetNote("|cffffd100Есть неприменённые изменения в черновике|r", "warning")
        elseif hadChanges and status:GetText() == "|cffffd100Есть неприменённые изменения в черновике|r" then
            SetNote("Показан текущий облик.", "success")
        end
        hadChanges = changed
    end
    updateDraftPresentation()
    ns.PreviewDisplayItem = function(slotKey, itemID, itemModID, drawn)
        local targetSlot = slotKey and slotByKey[slotKey]
        if not targetSlot then return false end
        local value = tostring(tonumber(itemID) or 0) .. ":" .. tostring(tonumber(itemModID) or 0)
        pendingExternalPreview = {key=slotKey, value=value, drawn=drawn}
        if not frame:IsVisible() then
            if ns.PopoutModule then ns.PopoutModule("transmog")
            elseif ns.ShowModule then ns.ShowModule("transmog") end
        end
        if not pendingExternalPreview then return true end
        if not frame:IsVisible() then pendingExternalPreview=nil;return false end
        if not busy and not current then refresh() else showExternalPreview() end
        return true
    end
    frame:HookScript("OnHide", function()
        if pulse then pulse:Stop() end
        -- Defer catalog close by one tick so docking/popout reparenting
        -- ("В окно" <-> "Мини-окно") keeps MogIt bound to Transmog.
        if C_Timer and C_Timer.After then
            C_Timer.After(0, function()
                if not frame:IsVisible() then closeCatalog() end
            end)
        else
            closeCatalog()
        end
        retryModels = setmetatable({}, {__mode="k"})
        if retryTimer then retryTimer:Cancel(); retryTimer = nil end
    end)
    frame:HookScript("OnShow", function()
        wornModel:SetUnit("player")
        model:SetUnit("player")
        if ns.MogItBridge and ns.MogItBridge.UpdateOwner then
            ns.MogItBridge:UpdateOwner(resolveHostWindow(frame))
        end
        if pendingExternalPreview and current then showExternalPreview() else selectSlot(active) end
        if not busy and not current then refresh() end
    end)
    return scene
end
