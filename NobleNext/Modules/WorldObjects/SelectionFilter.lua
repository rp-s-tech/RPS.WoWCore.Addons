-- The same selection mask applies to world settings and to its Housing editor.
-- Keep both bits independent. Zero locks selection without hiding the scene.
local _, ns = ...
local mask, inspect, confirmed = 3, false, false
local pickable = {}
local events = CreateFrame("Frame")
local panel, title, m2, wmo, pending
local host, watchedEditor

function ns.WorldSelectionMask()
    return mask
end

function ns.CanInspectWorldObjects()
    return inspect
end

local function setSelection(bits, access, ready)
    local changed = mask ~= bits or inspect ~= access
    local revoked = inspect and not access
    mask, inspect, confirmed, pending = bits, access, ready, nil
    if changed then
        ns.CancelWorldPick()
        ns.CloseWorldContext()
    end
    -- SELECT reports the combined GM and GM world grant. Neither command
    -- necessarily changes the plot, aura or access on its own.
    if revoked and ns.ForgetWorldInspection then ns.ForgetWorldInspection() end
end

-- Only server-approved placement IDs can display a gear. A visible public
-- mesh can still serve as a surface without being a valid click target.
function ns.CanPickWorldPlacement(id)
    return confirmed and not pending and mask ~= 0 and pickable[id] == true
end

function ns.HasWorldPickTargets()
    return confirmed and not pending and mask ~= 0 and next(pickable) ~= nil
end

local function receivePicks(body)
    if not confirmed or mask == 0 or #body > 255 then return end
    local op, list = body:match("^PICK|([+-])|([0-9,]+)$")
    if not list then return end
    -- Check the entire batch before applying any delta. Placement IDs use
    -- the low 47 bits, with the upper half reserved for GO selection.
    local ids = {}
    for id in (list .. ","):gmatch("([^,]*),") do
        if not id:match("^[1-9]%d*$") or #id > 15 or (#id == 15 and id > "281474976710655") then return end
        -- Bit 47 denotes a private WMO pick mesh. Keep its spawn separate
        -- from a decor placement with the same low bits. Exact in Lua doubles.
        local spawn = tonumber(id) - 140737488355328
        if spawn == 0 then return end
        if spawn < 0 then
            ids[#ids+1] = id
        elseif mask >= 2 then
            ids[#ids+1] = ("go:%.0f"):format(spawn)
        end
    end
    for _, id in ipairs(ids) do
        if op == "+" then
            pickable[id] = true
        else
            pickable[id] = nil
            if ns.ForgetWorldPlacement and not id:match("^go:") then ns.ForgetWorldPlacement(id) end
        end
    end
    if #ids > 0 and ns.WorldPickTargetsChanged then ns.WorldPickTargetsChanged() end
end

local function available()
    return ns.WorldSettingsActive() and not (InCombatLockdown and InCombatLockdown())
        and not ns.Properties.WorldWorkshopState().inside
end

local function paint()
    title:SetText(pending and "Ждём..." or not confirmed and "Повтор" or "Выбор")
    m2:SetChecked(mask % 2 == 1)
    wmo:SetChecked(mask >= 2)
    m2:SetEnabled(not pending)
    wmo:SetEnabled(not pending)
end

-- Removing a private mesh leaves the Expert toolbar pointing at the old
-- selection. Deselect during this click, never on a late server response.
local function releaseExpertSelection(nextMask)
    if not ns.Properties.WorldWorkshopState().active or not Enum or not Enum.HouseEditorMode then return end
    local expert = C_HousingExpertMode
    local frame = HouseEditorFrame and HouseEditorFrame.ExpertDecorModeFrame
    if not expert or not expert.CancelActiveEditing or not C_HouseEditor or not C_HousingDecor
        or C_HouseEditor.GetActiveHouseEditorMode() ~= Enum.HouseEditorMode.ExpertDecor
        or C_HousingDecor.IsPreviewState() ~= false or expert.IsDecorSelected() ~= true
        or (frame and frame.isManipulating) then return end
    local info = expert.GetSelectedDecorInfo()
    if (issecretvalue and issecretvalue(info)) or type(info) ~= "table"
        or (canaccesstable and not canaccesstable(info)) or (issecretvalue and issecretvalue(info.name)) then return end
    -- Localized names have no model extension. End an idle selection in that
    -- case too, since the mesh may disappear before we learn its class.
    local extension = type(info.name) == "string" and info.name:lower():match("%.([%w]+)$")
    if (nextMask == 1 and extension == "m2") or (nextMask == 2 and extension == "wmo") then return end
    expert.CancelActiveEditing()
end

local function request(value)
    if pending or not available() then return end
    local token = {}
    pending = token
    if ns.WorldPickTargetsChanged then ns.WorldPickTargetsChanged() end
    paint()
    local function failed()
        if pending ~= token then return end
        setSelection(mask, false, false)
        paint()
        ns.PrintError("Нет ответа о фильтре выбора. Нажмите M2 или WMO для повторного запроса.")
    end
    if value and value < mask then pcall(releaseExpertSelection, value) end
    local command = value and (".gdecor filter " .. value) or ".gdecor filter"
    if ns.RunGmCommand(command) == false then return failed() end
    C_Timer.After(3, failed)
end

local function check(label, bit, x, width, hint)
    local b = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    b:SetSize(26, 26)
    b:SetPoint("LEFT", x, 0)
    b.Text:SetText(label)
    b:SetHitRectInsets(0, -width, 0, 0)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Выбор " .. label)
        GameTooltip:AddLine(hint, 1, 1, 1, true)
        GameTooltip:AddLine("Снимите обе галочки, чтобы заблокировать выбор. Объекты останутся видимыми.", 1, .82, .35, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:SetScript("OnClick", function()
        -- A timeout leaves the last known mask on screen. Read it again before
        -- changing one bit, so a late reply cannot silently flip the other.
        if not confirmed then return request() end
        local enabled = math.floor(mask / bit) % 2 == 1
        request(enabled and mask - bit or mask + bit)
    end)
    return b
end

-- Housing hides UIParent. Move the same controls to the full-screen editor
-- so a mode switch preserves both the pending request and the pick list.
local function anchor()
    if not panel then return end
    local editor = HouseEditorFrame
    if editor and watchedEditor ~= editor and editor.HookScript then
        watchedEditor = editor
        editor:HookScript("OnShow", anchor)
        editor:HookScript("OnHide", anchor)
    end
    local parent = editor and editor:IsShown() and editor or UIParent
    if host == parent then return end
    host = parent
    panel:ClearAllPoints()
    panel:SetParent(parent)
    panel:SetPoint("TOPLEFT", parent, "TOP", 150, -42)
end

local function create()
    host = HouseEditorFrame and HouseEditorFrame:IsShown() and HouseEditorFrame or UIParent
    panel = CreateFrame("Frame", nil, host, "BackdropTemplate")
    panel:SetSize(202, 34)
    panel:SetPoint("TOPLEFT", host, "TOP", 150, -42)
    panel:SetFrameStrata("HIGH")
    panel:SetClampedToScreen(true)
    panel:SetBackdrop({bgFile="Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile="Interface\\Tooltips\\UI-Tooltip-Border", edgeSize=12,
        insets={left=3,right=3,top=3,bottom=3}})
    panel:SetBackdropColor(.08, .055, .04, .96)
    panel:SetBackdropBorderColor(.83, .62, .23, .95)
    title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("LEFT", 12, 0)
    m2 = check("M2", 1, 70, 24, "Модели предметов, например мебель, светильники и растения.")
    wmo = check("WMO", 2, 126, 40, "Крупные модели, например здания и стены. Оставьте только M2, чтобы работать с предметами внутри.")
end

local function hide()
    if not panel or not panel:IsShown() then return end
    panel:Hide()
    pickable = {}
    setSelection(3, false, false)
end

local function refresh(_, event, addon)
    if event == "ADDON_LOADED" then
        if addon == "Blizzard_HouseEditor" then anchor() end
        return
    end
    if event == "PLAYER_LEAVING_WORLD" or event == "PLAYER_REGEN_DISABLED" or not available() then
        return hide()
    end
    local shown = panel and panel:IsShown()
    if not panel then create() end
    anchor()
    if event == "HOUSE_EDITOR_MODE_CHANGED" then C_Timer.After(0, anchor) end
    if shown then return end
    panel:Show()
    request()
end

ns.RegisterAddonPrefix("NN_WPLOT", function(_, body, channel, sender)
    if issecretvalue and (issecretvalue(body) or issecretvalue(channel) or issecretvalue(sender)) then return end
    if channel ~= "WHISPER" or type(body) ~= "string" or not ns.Util.IsSelfSender(sender) then return end
    if not panel or not panel:IsShown() then return end
    if body:sub(1, 5) == "PICK|" then return receivePicks(body) end
    local bits, access = body:match("^SELECT|([0-3])|([01])$")
    if not bits or not available() then return end
    pickable = {}
    setSelection(tonumber(bits), access == "1", true)
    if ns.WorldPickTargetsChanged then ns.WorldPickTargetsChanged() end
    paint()
end, {key="world.selection"})

events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_LEAVING_WORLD")
events:RegisterEvent("HOUSE_EDITOR_MODE_CHANGED")
events:RegisterEvent("HOUSE_PLOT_ENTERED")
events:RegisterEvent("HOUSE_PLOT_EXITED")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterUnitEvent("UNIT_AURA", "player")
events:SetScript("OnEvent", refresh)
