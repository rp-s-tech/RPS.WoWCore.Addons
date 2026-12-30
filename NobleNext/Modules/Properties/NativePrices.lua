local _, ns = ...
local P = ns.Properties

-- The native move discount and relinquish getters can both return zero on
-- paid plots. Only the server knows the actual fee and the current plot cost.
local channel, eligibility = "nativePrice", "nativeMoveButton"
local unavailable = "Сумма недоступна"
local active, retry
local hooked = {}

local function public(value)
    if issecretvalue and issecretvalue(value) then return nil end
    return value
end

local function number(text)
    if type(text) == "string" and #text <= 15 and text:match("^%d+$") then return tonumber(text) end
end

local function infoFor(action, frame)
    if action == "refund" then return public(frame.houseInfo) end
    local panel = HousingCornerstonePurchaseFrame
    if panel and public(panel.purchaseMode) == Enum.CornerstonePurchaseMode.Move then
        return public(panel.houseInfo)
    end
end

local function neighborhood(info, action)
    local panel = action == "move" and HousingCornerstonePurchaseFrame
    local district = panel and public(panel.neighborhoodInfo)
    return public(info.neighborhoodGUID) or (district and public(district.neighborhoodGUID))
        or public(C_Housing.GetCurrentNeighborhoodGUID())
end

local function context(action, frame)
    local info = infoFor(action, frame)
    if not info then return end
    local plot = public(info.plotID)
    if type(plot) ~= "number" or plot < 0 or plot % 1 ~= 0 then return end
    return {action=action, frame=frame, plot=tostring(plot), house=public(info.houseGUID),
        district=neighborhood(info, action), info=info, player=public(UnitGUID("player"))}
end

local function current(q)
    if not q.frame:IsVisible() or public(UnitGUID("player")) ~= q.player then return false end
    local info = infoFor(q.action, q.frame)
    return info and info == q.info and tostring(public(info.plotID)) == q.plot
        and public(info.houseGUID) == q.house and neighborhood(info, q.action) == q.district
end

-- Some builds expose a session-local Opaque-N. Never send that handle as an
-- authority. Check that it stayed pinned while the core resolved ownership.
local function sameGuid(handle, guid, pattern)
    if type(handle) ~= "string" or type(guid) ~= "string" or not guid:match(pattern) then return false end
    if handle == guid or handle:match("^Opaque%-%d+$") then return true end
    -- The district counter is a hexadecimal string in both representations.
    local prefix, counter = handle:match("^(Housing%-4%-%d+%-%d+%-)0*(%x+)$")
    return prefix and (prefix .. counter):upper() == guid:upper()
end

local function readPrice(q, data)
    if not q or not current(q) or data.ok ~= "1" or data.action ~= q.action or data.plot ~= q.plot then return end
    if not sameGuid(q.district, data.neighborhoodGuid, "^Housing%-4%-%d+%-%d+%-%x+$") then return end
    if q.action == "refund" and not sameGuid(q.house, data.houseGuid, "^Housing%-3%-%d+%-%d+%-%d+$") then return end
    local amount, limit, expires = number(data.amount), number(data.limit), number(data.expires)
    if not amount or not limit or limit == 0 or amount > limit or not expires or expires <= GetServerTime() then return end
    q.amount, q.limit, q.expires = amount, limit, expires
    return true
end

local function restore(q)
    q.label:SetText(q.originalText)
    q.money:Show()
    if q.discount then q.frame.PriceMoneyFrameDiscount:Show() end
    if q.strike then q.frame.OriginalStrikethrough:Show() end
    if q.enabled then q.frame.ConfirmButton:Enable() end
end

local function hideAmount(q, text)
    q.amount = nil
    q.label:SetText(text)
    q.money:Hide()
    q.frame.ConfirmButton:Disable()
end

local function refresh(q)
    if not q.amount or not current(q) or GetServerTime() >= q.expires then
        return hideAmount(q, unavailable)
    end
    local balance = public(GetMoney())
    local move = q.action == "move"
    local reason
    if not balance then reason = "Баланс недоступен"
    elseif move and balance < q.amount then reason = "Недостаточно золота"
    elseif not move and balance > q.limit - q.amount then reason = "Превышен лимит золота" end
    q.label:SetText(reason or (move and HOUSING_CORNERSTONE_PRICE or HOUSING_HOUSE_SETTINGS_ABANDON_REFUND))
    MoneyFrame_Update(q.money, q.amount, true)
    q.money:Show()
    if reason or not q.enabled then q.frame.ConfirmButton:Disable() else q.frame.ConfirmButton:Enable() end
end

local function close(frame)
    if not active or active.frame ~= frame then return end
    P.Cancel(channel)
    restore(active)
    active = nil
end

local function start(frame, action)
    if active then close(active.frame) end
    local q = context(action, frame) or {frame=frame}
    if action == "move" then
        q.money, q.label = frame.PriceMoneyFrameOriginal, frame.PriceLabel
        q.discount, q.strike = frame.PriceMoneyFrameDiscount:IsShown(), frame.OriginalStrikethrough:IsShown()
        frame.PriceMoneyFrameDiscount:Hide()
        frame.OriginalStrikethrough:Hide()
    else
        q.money, q.label = frame.RefundContainer.RefundMoneyFrame, frame.RefundContainer.RefundText
    end
    q.enabled, q.originalText = frame.ConfirmButton:IsEnabled(), q.label:GetText()
    active = q
    hideAmount(q, "Уточняем сумму...")
    if not q.plot or not q.player or not P.Send("nativePrice", {action=action, plot=q.plot}, channel) then
        hideAmount(q, unavailable)
    end
end

-- PLAYER_MONEY and neighborhood updates compare against the full purchase cost. Re-run
-- Blizzard's permission and cooldown checks only for a verified affordable move.
local function checkMoveButton(frame)
    if not frame:IsVisible() or frame.BuyButton:IsEnabled()
        or public(frame.ErrorText:GetText()) ~= HOUSING_CORNERSTONE_CANT_AFFORD then return end
    retry = context("move", frame)
    if retry then P.Send("nativePrice", {action="move", plot=retry.plot}, eligibility) end
end

P.On("Result", function(data)
    if data.op ~= "nativePrice" then return end
    if data.channel == eligibility then
        local q = retry
        retry = nil
        if readPrice(q, data) and (public(GetMoney()) or -1) >= q.amount
            and public(q.frame.ErrorText:GetText()) == HOUSING_CORNERSTONE_CANT_AFFORD then
            q.frame:CheckPurchaseEligibility(true)
            q.frame:CheckMoveCooldown()
        end
    elseif data.channel == channel and active then
        local q = active
        if data.status == "disabled" and current(q) then return close(q.frame) end
        if not readPrice(q, data) then return hideAmount(q, unavailable) end
        refresh(q)
        C_Timer.After(math.min(30, math.max(0, q.expires - GetServerTime())), function()
            if active == q then hideAmount(q, "Сумма устарела") end
        end)
    end
end)

local function hookDialog(frame, action)
    if not frame or hooked[frame] then return end
    hooked[frame] = true
    frame:HookScript("OnShow", function(self) start(self, action) end)
    frame:HookScript("OnHide", close)
    if action == "refund" then
        hooksecurefunc(frame, "SetHouseInfo", function(self)
            if self:IsVisible() then start(self, action) end
        end)
    end
end

local function install()
    hookDialog(MoveHouseConfirmationDialog, "move")
    hookDialog(AbandonHouseConfirmationDialog, "refund")
    local panel = HousingCornerstonePurchaseFrame
    if panel and not hooked[panel] then
        hooked[panel] = true
        hooksecurefunc(panel, "CheckPurchaseEligibility", function(self, ignoreCostCheck)
            if ignoreCostCheck == false then checkMoveButton(self) end
        end)
        panel:HookScript("OnHide", function()
            retry = nil
            P.Cancel(eligibility)
        end)
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_MONEY")
events:RegisterEvent("PLAYER_LEAVING_WORLD")
events:SetScript("OnEvent", function(_, event, addon)
    if event == "ADDON_LOADED" then
        if addon == "Blizzard_HousingCornerstone" or addon == "Blizzard_HousingHouseSettings" then install() end
    elseif event == "PLAYER_LEAVING_WORLD" then
        retry = nil
        P.Cancel(eligibility)
        P.Cancel(channel)
        if active then hideAmount(active, unavailable) end
    elseif active and active.amount then
        refresh(active)
    end
end)
install()
