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
    sequence = (sequence + 1) % 4096
    local token = { echo = ("~%03x"):format(sequence), lines = {}, done = done }
    pending = token
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, "TrinityCore", "i" .. token.echo .. command, "WHISPER", UnitName("player"))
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
    if variant and MogIt and MogIt.GetNobleNextSourceID then
        local source = MogIt:GetNobleNextSourceID(id, variant)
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
    if not original or not original.visualID or original.visualID <= 0 or original.visualID >= 200000 then return end
    local visual = original.visualID
    local alias = 500000 + visual * 5 + index
    local fitted = C_TransmogCollection.GetSourceInfo(alias)
    if fitted and fitted.visualID == visual and fitted.itemModID == 1 + visual % 128
        and fitted.itemID == 1850000 + math.floor(visual / 128) * 5 + index then return alias end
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
    local inspector = ns.CreateNGSection(frame, "Ячейка", 220)
    inspector:SetPoint("TOPRIGHT", -8, -8)
    inspector:SetPoint("BOTTOMRIGHT", -8, 31)
    local scene = ns.CreateNGSection(frame, UnitName("player"), nil)
    scene:SetPoint("TOPLEFT", 8, -8)
    scene:SetPoint("BOTTOMRIGHT", inspector, "BOTTOMLEFT", -6, 0)
    local background = scene:CreateTexture(nil, "BACKGROUND", nil, 1)
    background:SetPoint("TOPLEFT", 2, -27)
    background:SetPoint("BOTTOMRIGHT", -2, 2)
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
        view:SetPoint("TOPLEFT", background, "TOPLEFT", 26, -2)
        view:SetPoint("BOTTOMRIGHT", background, "BOTTOMRIGHT", -26, 18)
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
    local function button(parent, text, x, y, width, click)
        local b = widgets.CreateButton(parent, {text=text, width=width, onClick=click})
        b:SetPoint("TOPLEFT", x, y)
        return b
    end
    local status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetPoint("TOPLEFT", scene, "BOTTOMLEFT", 2, -6)
    status:SetPoint("TOPRIGHT", inspector, "BOTTOMRIGHT", -2, -6)
    status:SetJustifyH("LEFT")
    local title = label(inspector, "", 12, -34, "GameFontNormalLarge")
    local worn = label(inspector, "", 12, -59)
    local field = widgets.CreateEditBox(inspector, {width=196})
    field:SetPoint("TOPLEFT", 12, -80)
    field:SetMaxLetters(22)
    field:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("ID предмета или ID:вариант")
        GameTooltip:Show()
    end)
    field:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local draft, buttons = {}, {}
    local current, selected, busy, revision = nil, nil, false, 0
    local active = slots[1]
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

    -- Render the same complete snapshot on the main model, the outfit tiles
    -- and recycled MogIt cards. The card override never changes the draft.
    local picker, retryTimer, retryData
    local needsData, retryCount = false, 0
    local function dataPending()
        needsData = true
        if not retryTimer and retryCount < 4 then
            retryTimer = C_Timer.NewTimer(0.15 * 2^retryCount, retryData)
        end
        return nil
    end
    local function dressPreview(target, gear, overrides)
        if not current then return false end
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
        target:Undress()
        local missing, loading = false, false
        local left, leftSource = entry("lshoulder")
        for _, key in ipairs(dressOrder) do
            local v, source = entry(key)
            local ok
            if (v or not source) and (key ~= "shoulders" or left or not leftSource) then
                ok = drawSlot(target, key, v, source, left, leftSource)
            end
            if not ok then
                if ok == nil then loading = true else missing = true end
                -- Keep the previous layer when a pending/rejected item cannot be drawn.
                local baseline = overrides and gear or current
                if v ~= baseline[key] or key == "shoulders" and left ~= baseline.lshoulder then
                    local sources = baseline.previewSources
                    drawSlot(target, key, slotValue(key, baseline[key]), sources and sources[key],
                        slotValue("lshoulder", baseline.lshoulder), sources and sources.lshoulder)
                end
            end
        end
        if loading then return dataPending() end
        return not missing
    end
    local function paintDraft()
        if current and model:IsVisible() then
            local complete = dressPreview(model, draft)
            previewHint:SetText(complete == nil and "Загрузка обликов…" or complete and "" or "Часть обликов недоступна для этой примерки.")
        end
    end
    retryData = function()
        if retryTimer then retryTimer:Cancel(); retryTimer = nil end
        if not needsData or not frame:IsVisible() then return end
        needsData = false
        retryCount = retryCount + 1
        paintDraft()
        if picker then picker:Repaint() end
        if MogIt and MogIt.RefreshNobleNextCatalog then MogIt:RefreshNobleNextCatalog() end
        if not needsData then retryCount = 0 end
    end
    frame:RegisterEvent("ITEM_DATA_LOAD_RESULT")
    frame:RegisterEvent("TRANSMOG_COLLECTION_ITEM_UPDATE")
    frame:HookScript("OnEvent", function()
        if needsData and not retryTimer and frame:IsVisible() then
            retryCount = 0
            dataPending()
        end
    end)
    local awaitingDraftModel
    model:SetScript("OnModelLoaded", function()
        if awaitingDraftModel then
            awaitingDraftModel = false
            paintDraft()
        end
    end)
    local previewTimer
    local function schedulePreview()
        retryCount = 0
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
                        awaitingDraftModel = true
                        model:RefreshUnit()
                    end
                    paintDraft()
                else
                    awaitingDraftModel = false
                    wornModel:RefreshUnit()
                end
                if MogIt and MogIt.RefreshNobleNextCatalog then MogIt:RefreshNobleNextCatalog() end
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
        b.border:SetAtlas(active == slot and "transmog-gearslot-selected" or "transmog-gearslot-default")
        b.changed:SetShown(current and draft[slot[1]] ~= current[slot[1]] or false)
    end
    local function closeCatalog()
        revision = revision + 1
        if MogIt and MogIt.CloseNobleNextCatalog then MogIt:CloseNobleNextCatalog() end
    end
    local function selectSlot(slot)
        field:ClearFocus()
        local old = active
        active = slot
        if old ~= slot or not (current and current[slot[1]]) then closeCatalog() end
        updateIcon(old)
        updateIcon(active)
        title:SetText(slot[2])
        local value = current and current[slot[1]]
        worn:SetText(value and ("Надето: " .. value) or "Ячейка пуста")
        field:SetText(draft[slot[1]] or "")
        local editable = value and not busy or false
        field:SetEnabled(editable)
        hideButton:SetEnabledEx(editable and active[1] ~= "mainhand" and active[1] ~= "offhand")
        resetButton:SetEnabledEx(editable)
        catalog:SetEnabledEx(editable and MogIt and MogIt.OpenNobleNextCatalog ~= nil,
            not value and "Сначала наденьте предмет в эту ячейку." or "Для выбора из каталога включите MogIt.")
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
            b:SetPoint("BOTTOM", i==13 and -21 or 21, 6)
        end
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetPoint("CENTER")
        b.icon:SetSize(30, 30)
        b.border = b:CreateTexture(nil, "OVERLAY")
        b.border:SetAllPoints()
        b.changed = b:CreateTexture(nil, "OVERLAY", nil, 1)
        b.changed:SetAtlas("transmog-icon-tick")
        b.changed:SetSize(13,13)
        b.changed:SetPoint("BOTTOMRIGHT")
        updateIcon(slot)
        b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
        b:SetScript("OnClick", function() if not busy then selectSlot(slot) end end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(slot[2])
            GameTooltip:AddLine(draft[slot[1]] or "Ячейка пуста", 1, 1, 1)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    local function setDraft(value)
        if busy or not current or not current[active[1]] then return end
        if active[1] == "shoulders" and draft.lshoulder == draft.shoulders then
            draft.lshoulder = value
            updateIcon(slots[3])
        end
        draft[active[1]] = value
        updateIcon(active)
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
    hideButton = button(inspector, "Скрыть", 12, -108, 93, function() choose("-1") end)
    resetButton = button(inspector, "Сбросить", 112, -108, 96, function() choose("0") end)
    catalog = button(inspector, "Каталог MogIt", 12, -138, 196, function()
        if busy or not current or not current[active[1]] then return end
        if not MogIt or not MogIt.OpenNobleNextCatalog then return end
        revision = revision + 1
        local openedAt = revision
        local opened = MogIt:OpenNobleNextCatalog(active[1], function(item, variant)
            if revision == openedAt and frame:IsVisible() then choose(item .. ":" .. variant) end
        end, function(cardModel, sourceID, overrides)
            if revision ~= openedAt or not current then return false end
            if sourceID then overrides = { [active[1]] = sourceID } end
            return dressPreview(cardModel, draft, overrides)
        end)
        status:SetText(opened and "Alt + ЛКМ по предмету в MogIt — примерить вариант." or "Для этой ячейки каталог недоступен.")
    end)
    local function render(gear)
        for _, slot in ipairs(slots) do
            local key = slot[1]
            draft[key] = current and current[key] and (slotValue(key, gear[key]) or current[key]) or false
            updateIcon(slot)
        end
        draft.previewSources = gear and gear.previewSources
        selectSlot(active)
        schedulePreview()
    end
    local function refresh(note, wornSlot)
        busy = true
        status:SetText("Чтение экипировки…")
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
            status:SetText(err or note or "Показан текущий облик.")
        end)
    end
    -- MogIt calls this when the wardrobe has been initialized. Before that it uses
    -- the same native command directly, without creating or opening this panel.
    function ns.WearDisplayItem(key, item, variant)
        local slotLabel
        for _, slot in ipairs(slots) do
            if slot[1] == key then slotLabel = slot[2]; break end
        end
        if not slotLabel or type(item) ~= "number" or item < 1 or item > 4294967295 or item % 1 ~= 0
            or type(variant) ~= "number" or variant < 0 or variant > 65535 or variant % 1 ~= 0 then return false end
        if busy then ns.Print("Дождитесь ответа сервера по экипировке."); return false end
        busy = true
        request(("display %s %d v%d"):format(key, item, variant), function(lines, err)
            local failure = err or (lines and lines[1])
            local note = failure or ("Надето: " .. slotLabel .. " (" .. item .. ":" .. variant .. ").")
            ns.Print(note)
            if frame:IsVisible() then
                -- Keep other draft edits. On rejection also keep the target draft.
                refresh(note, failure and "" or key)
            else
                busy = false
            end
        end)
        return true
    end
    local function apply()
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
                    status:SetText("Проверьте значение в поле «" .. slot[2] .. "»."); return
                end
                changes[#changes+1] = { key, id .. (variant and (" v" .. variant) or ""), slot[2] }
                if key == "shoulders" then primaryChanged = true end
            end
        end
        if #changes == 0 then status:SetText("Этот облик уже надет."); return end
        busy = true
        local function nextSlot(i)
            local change = changes[i]
            if not change then refresh("Облик обновлён по данным сервера."); return end
            status:SetText("Применение: " .. change[3])
            request("display " .. change[1] .. " " .. change[2], function(lines, err)
                if err or lines[1] then
                    refresh(change[3] .. " — " .. (err or lines[1])); return
                end
                nextSlot(i+1)
            end)
        end
        readGear(function(gear, err)
            if not gear then
                busy, current = false, nil
                render(nil)
                status:SetText(err)
                return
            end
            for _, slot in ipairs(slots) do
                if gear[slot[1]] ~= current[slot[1]] then
                    busy, current = false, gear
                    render(gear)
                    status:SetText("Экипировка изменилась. Проверьте наряд и примените снова.")
                    return
                end
            end
            nextSlot(1)
        end)
    end
    NobleNextCharDB = NobleNextCharDB or {}
    NobleNextCharDB.displayOutfits = NobleNextCharDB.displayOutfits or {}
    local outfits = NobleNextCharDB.displayOutfits
    label(inspector, "Мои наряды", 12, -179, "GameFontNormal")
    local nameBox = widgets.CreateEditBox(inspector, {width=196})
    nameBox:SetPoint("TOPLEFT", 12, -236)
    nameBox:SetMaxLetters(32)
    local placeholder = nameBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    placeholder:SetPoint("LEFT", 6, 0)
    placeholder:SetText("Название наряда")
    nameBox:HookScript("OnTextChanged", function(self) placeholder:SetShown(self:GetText() == "") end)
    nameBox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Название наряда")
        GameTooltip:Show()
    end)
    nameBox:SetScript("OnLeave", function() GameTooltip:Hide() end)
    picker = ns.CreateDisplayOutfitPicker(frame, outfits, function(name)
        if busy or not current or not outfits[name] then return false end
        selected = name
        nameBox:SetText(name)
        render(outfits[name])
        status:SetText("Примерка: " .. name)
        return true
    end, dressPreview)
    button(inspector, "Выберите наряд", 12, -202, 196, function()
        if current and not busy then picker:Toggle() end
    end)
    local confirm = widgets.CreateButton(scene, {
        text = "Применить", width = 145, height = 27, style = "primary", onClick = apply,
    })
    confirm:SetFrameLevel(model:GetFrameLevel() + 1)
    confirm:SetPoint("BOTTOM", scene, "BOTTOM", 0, 51)
    local reload = button(inspector, "Обновить", 0, 0, 86, function() if not busy then refresh() end end)
    reload:ClearAllPoints()
    reload:SetPoint("TOPRIGHT", -8, -3)
    button(inspector, "Сохранить надетое", 12, -264, 196, function()
        if busy then return end
        local name = strtrim(nameBox:GetText())
        if name == "" or name:find("[|%c]") then status:SetText("Введите название наряда."); return end
        busy = true
        readGear(function(gear, err)
            busy = false
            if not gear then status:SetText(err); return end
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
            status:SetText("Сохранён наряд «" .. name .. "».")
        end)
    end)
    button(inspector, "Удалить наряд", 12, -291, 196, function()
        if busy or not selected then return end
        outfits[selected], selected = nil, nil
        nameBox:SetText("")
        picker:Refresh(selected)
        if current then render(current) end
        status:SetText("Наряд удалён из коллекции.")
    end)
    frame:HookScript("OnHide", function()
        closeCatalog()
        needsData, retryCount = false, 0
        if retryTimer then retryTimer:Cancel(); retryTimer = nil end
    end)
    frame:HookScript("OnShow", function()
        wornModel:SetUnit("player")
        model:SetUnit("player")
        selectSlot(active)
        if not busy then refresh() end
    end)
    return scene
end
