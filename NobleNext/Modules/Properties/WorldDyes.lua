local _, ns = ...
local P = ns.Properties
local listener = CreateFrame("Frame")
local dyeFailure = "HOUSING_DECOR_DYE_FAILURE"

local function FailureText(result)
    if not ((issecretvalue and issecretvalue(result)) or (canaccessvalue and not canaccessvalue(result)))
        and type(result) == "number" then
        local codes = Enum and Enum.HousingResult
        if codes and result == codes.DbError then
            return "Не удалось подтвердить окраску. Перед повтором проверьте цвет декорации и остаток краски."
        end
        if codes and result == codes.MissingDye and HOUSING_DECOR_MISSING_DYE_ERROR_TEXT then
            return HOUSING_DECOR_MISSING_DYE_ERROR_TEXT
        end
        local text = HousingResultToErrorText and HousingResultToErrorText[result]
        if text then return text end
    end
    return "Не удалось окрасить декорацию."
end

-- Blizzard registers this event on each mode show and reports every failure
-- as missing dye. Take only that event, after the native OnShow. The pane
-- itself can already be hidden when the server answers a home or plot edit.
local function InstallFailureHandler(mode)
    if not (mode.HookScript and mode.IsVisible and mode.IsEventRegistered
        and mode.UnregisterEvent and listener.IsEventRegistered) then return end
    local function OnShow()
        if not (UIErrorsFrame and UIErrorsFrame.AddExternalErrorMessage)
            or (mode.IsForbidden and mode:IsForbidden()) or not mode:IsEventRegistered(dyeFailure) then return end
        listener:RegisterEvent(dyeFailure)
        if not listener:IsEventRegistered(dyeFailure) then return end
        if not pcall(mode.UnregisterEvent, mode, dyeFailure) or mode:IsEventRegistered(dyeFailure) then
            listener:UnregisterEvent(dyeFailure)
        end
    end
    mode:HookScript("OnShow", OnShow)
    mode:HookScript("OnHide", function() listener:UnregisterEvent(dyeFailure) end)
    if mode:IsVisible() then OnShow() end
end

local function Readable(info)
    return not (issecretvalue and issecretvalue(info)) and type(info) == "table"
        and (not canaccesstable or canaccesstable(info))
end

-- The server exposes editor handles only for placements on the current shelf.
-- A GUID may be opaque: match it to the live selection, never parse it as proof
-- of ownership. EditablePlacement and Dye recheck the actual row on commit.
local function Selected(pane, dye)
    local api = C_HousingCustomizeMode
    if not (api and api.GetSelectedDecorInfo) then return end
    local ok, info = pcall(api.GetSelectedDecorInfo)
    if not ok or not Readable(info) then return end
    if issecretvalue and (issecretvalue(info.decorGUID) or issecretvalue(pane.decorGUID) or issecretvalue(dye.decorGUID)
        or issecretvalue(info.isLocked) or issecretvalue(info.canBeCustomized)) then return end
    return info.decorGUID and info.decorGUID == pane.decorGUID and info.decorGUID == dye.decorGUID
        and info.canBeCustomized and not info.isLocked
end

local function ServiceSelection(pane, dye)
    if not (ns.Access and ns.Access.Allows and ns.Access.Allows(2)) then return end
    local state = P.WorldWorkshopState()
    if state.active and state.serial and not state.inside and state.mode == "service" and Selected(pane, dye) then
        return state
    end
end

local function Count(value)
    if not (issecretvalue and issecretvalue(value)) and (not canaccessvalue or canaccessvalue(value))
        and type(value) == "number" and value >= 0 and value % 1 == 0 then return value end
end

-- DyeColorDisplayInfo.numOwned includes banked items. Count carried items
-- (including the equipped reagent bag) once per item per UI refresh.
local function BagCount(counts, item)
    if not Count(item) or item == 0 then return end
    if counts[item] == nil then
        local get = C_Item and C_Item.GetItemCount
        if type(get) ~= "function" then return end
        local ok, value = pcall(get, item, false, false, false, false)
        counts[item] = ok and Count(value) or false
    end
    return counts[item] or nil
end

local function PaidSelection(pane, dye)
    local state = P.WorldWorkshopState()
    return (state.inside or (state.active and state.mode == "personal")) and Selected(pane, dye)
end

-- Blizzard supplies only new/changed consumables, not the already painted
-- channels or removals. Preserve its order for multiple uses of one item.
local function CheckBags(dye, apply, counts)
    local used, reason = {}, nil
    for i, cost in ipairs(dye:GetPreviewDyeInfos() or {}) do
        local item = Readable(cost) and cost.itemID
        local have = BagCount(counts, item)
        if not have then
            reason = "Не удалось проверить запас в сумках. Число в палитре может включать краску в банке."
        else
            used[item] = (used[item] or 0) + 1
            local missing = used[item] > have
            local icon = dye.dyeCostIcons and dye.dyeCostIcons[i]
            if icon and icon.Init and have ~= Count(cost.numOwned) then
                icon:Init(item, have, missing)
            end
            if missing then
                reason = "В сумках недостаточно краски. Переложите краску из банка в сумки."
            end
        end
    end
    if reason then
        apply.disabledTooltip = apply.disabledTooltip or reason
        apply:SetEnabled(false)
    end
end

-- Never edit shared C_DyeColor records or reset the selected/clearing state.
local function RefreshSwatch(swatch, counts, fromPool)
    local old = swatch and swatch.dyeColorInfo
    if not Readable(old) or not Count(old.ID) then return end
    local info = old
    if not fromPool then
        local get = C_DyeColor and C_DyeColor.GetDyeColorInfo
        if type(get) ~= "function" then return end
        local ok, current = pcall(get, old.ID)
        if not ok or not Readable(current) then return end
        info = current
    end
    local have
    if counts then
        have = BagCount(counts, info.itemID)
        if have and have ~= Count(info.numOwned) then
            local copy = {}
            for key, value in pairs(info) do copy[key] = value end
            copy.numOwned = have
            info = copy
        end
    end
    if Count(info.numOwned) ~= Count(old.numOwned) then
        swatch.dyeColorInfo = info
        if GameTooltip and GameTooltip:IsOwned(swatch) and swatch.OnEnter then swatch:OnEnter() end
    end
    return have
end

local function Install()
    local mode = HouseEditorFrame and HouseEditorFrame.CustomizeModeFrame
    local pane = mode and mode.DecorCustomizationsPane
    local dye = pane and pane.CustomizeComponentContainer and pane.CustomizeComponentContainer.DyePane
    local apply = pane and pane.ButtonFrame and pane.ButtonFrame.ApplyButton
    if not (dye and dye.DyeCostContainer and apply and pane.RefreshApplyButtonState and hooksecurefunc) then return end

    local label = dye:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("TOP", dye.DyeCostContainer, "TOP", 0, -4)
    label:SetText("Окраска ГМ без расхода краски")
    label:Hide()

    -- The palette is shared with personal plots and homes. Temporarily clear
    -- its bag filter before Blizzard builds the list, then restore it on exit.
    local saved
    local function Restore()
        if not saved then return end
        label:Hide()
        if pane:IsVisible() and dye:IsShown() then
            dye.DyeCostContainer:SetShown(#(dye:GetPreviewDyeInfos() or {}) > 0)
        end
        if saved.filter then
            saved.filter:SetChecked(saved.checked)
            saved.filter:SetShown(saved.shown)
            saved.caption:SetText(saved.text)
            if saved.checked and DyeSelectionPopout:IsShown() then DyeSelectionPopout:Hide() end
        end
        saved = nil
    end

    local function Refresh()
        if not pane:IsVisible() or not dye:IsShown() then return Restore() end
        local state = ServiceSelection(pane, dye)
        local counts = not state and PaidSelection(pane, dye) and {}
        if counts then CheckBags(dye, apply, counts) end
        for _, slot in pairs(dye.dyeSlotFramesByChannel or {}) do RefreshSwatch(slot.CurrentSwatch, counts) end
        if not state then return Restore() end
        if not saved then
            saved = {}
            local popout = DyeSelectionPopout
            if popout and popout.ShowOnlyOwned and popout.ShowOnlyOwnedText then
                local filter, caption = popout.ShowOnlyOwned, popout.ShowOnlyOwnedText
                saved.filter, saved.caption = filter, caption
                saved.checked, saved.shown, saved.text = filter:GetChecked(), filter:IsShown(), caption:GetText()
                filter:SetChecked(false)
                filter:Hide()
                caption:SetText("Все цвета доступны ГМ")
                if saved.checked and popout:IsShown() and popout.dyeSlotInfo then
                    popout:SetDyeSlotInfo(popout.dyeSlotInfo)
                end
            end
        end
        dye.DyeCostContainer:Hide()
        label:Show()
        if state.busy then
            apply:SetEnabled(false)
        elseif apply.disabledTooltip and apply.disabledTooltip == HOUSING_DECOR_DYE_NOT_ENOUGH_DYE and dye:HasAnyChanges() then
            apply.disabledTooltip = nil
            apply:SetEnabled(true)
        end
    end

    -- Keep native preview, cancellation and exactly one native commit.
    hooksecurefunc(pane, "RefreshApplyButtonState", Refresh)
    local palette = DyeSelectionPopout
    if palette and palette.SetDyeSlotInfo then
        hooksecurefunc(palette, "SetDyeSlotInfo", function(popout)
            if not pane:IsVisible() or not dye:IsShown() or not PaidSelection(pane, dye) then return end
            local counts = {}
            local function update(pool, onlyOwned)
                if not pool or not pool.EnumerateActive then return end
                for swatch in pool:EnumerateActive() do
                    local have = RefreshSwatch(swatch, counts, true)
                    if onlyOwned and have == 0 then swatch:Hide() end
                end
            end
            -- The native filter applies to the full list, not recent choices.
            update(popout.dyeSwatchPool, popout.ShowOnlyOwned and popout.ShowOnlyOwned:GetChecked())
            update(popout.recentSwatchPool, false)
        end)
    end
    pane:HookScript("OnHide", function()
        listener:UnregisterEvent("BAG_UPDATE_DELAYED")
        Restore()
    end)
    function P.RefreshWorldDyes()
        if pane:IsVisible() and dye:IsShown() then
            pane:RefreshApplyButtonState()
        else
            Restore()
        end
    end
    -- Same cancellation as Escape in Customize. Do not apply colors, leave the
    -- editor here, or intercept any of Blizzard's selection/error events.
    function P.CancelWorldDyePreview()
        local api = C_HousingCustomizeMode
        if pane:IsVisible() and dye:IsVisible() and Selected(pane, dye)
            and pane.decorGUID ~= "" and type(api.CancelActiveEditing) == "function" then
            pcall(api.CancelActiveEditing)
        end
    end
    listener:SetScript("OnEvent", function(_, event, decorGUID, result)
        if event == dyeFailure then
            if not mode:IsEventRegistered(event) and UIErrorsFrame and UIErrorsFrame.AddExternalErrorMessage then
                UIErrorsFrame:AddExternalErrorMessage(FailureText(result))
            end
            return
        end
        if not pane:IsVisible() or not dye:IsShown() then return end
        local state = P.WorldWorkshopState()
        -- Homes use the same paid palette without an active world plot.
        if not state.inside and (not state.active or state.mode == "denied") then return end
        if not Selected(pane, dye) then return end
        pane:RefreshApplyButtonState()
        if GameTooltip then
            if GameTooltip:IsOwned(apply) then
                if apply.disabledTooltip and apply.OnEnter then apply:OnEnter() else GameTooltip:Hide() end
            end
            for _, icon in ipairs(dye.dyeCostIcons) do
                if GameTooltip:IsOwned(icon) and icon.coloredItemName then icon:OnEnter() end
            end
        end
        local popout = DyeSelectionPopout
        if popout and popout:IsShown() and popout.dyeSlotInfo then
            -- Rebuild cached counts and the owned-only filter without changing channels.
            local bar = popout.DyeSlotScrollBar
            local position = bar and bar:GetScrollPercentage()
            popout:SetDyeSlotInfo(popout.dyeSlotInfo)
            if position then bar:SetScrollPercentage(position) end
        end
    end)
    InstallFailureHandler(mode)
    local function OnShow()
        listener:RegisterEvent("BAG_UPDATE_DELAYED")
        P.RefreshWorldDyes()
    end
    pane:HookScript("OnShow", OnShow)
    if pane:IsVisible() then OnShow() end
    return true
end

if not Install() then
    listener:RegisterEvent("ADDON_LOADED")
    listener:SetScript("OnEvent", function(self, _, name)
        if name == "Blizzard_HouseEditor" then
            self:UnregisterEvent("ADDON_LOADED")
            Install()
        end
    end)
end
