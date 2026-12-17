local _, ns = ...
local R = ns.Reputation
local Lib = LibStub("NobleNextLib-1.0")
local scopes = { [0] = "Только вам", "Участникам организации", "Осведомлённым персонажам", "Всем очевидцам" }
local sources = { manual = "Решение ГМа", event = "События", guild = "Гильдия", relation = "Связи организаций" }
local colors = { [0] = "aaaaaa", "ff665c", "ff875d", "f9aa58", "f2d986",
    "7ad68d", "54e49c", "58dcd1", "72cfff" }

local function safe(value)
    if type(value) ~= "string" then return "" end
    return R.DisplayText(value)
end

local function label(parent, font)
    local text = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
    text:SetJustifyH("LEFT")
    text:SetNonSpaceWrap(true)
    return text
end

local function status(state, data, empty)
    if state == "loading" then return "Загрузка..." end
    if state == "error" then return R.ErrorText(data) end
    if state == "ready" and #data == 0 then return empty end
    return ""
end

local function scrollArea(parent, width, x, y, bottom)
    local scroll = Lib.Scroll.CreateFrame(parent)
    scroll:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    scroll:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", x, bottom)
    scroll:SetWidth(width)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(width, 1)
    scroll:SetScrollChild(child)
    return scroll, child
end

local function article(parent, width, x, y, bottom)
    local scroll, child = scrollArea(parent, width, x, y, bottom)
    local text = label(child)
    text:SetWidth(width - 4)
    text:SetPoint("TOPLEFT", 2, -2)
    text:SetSpacing(3)
    return function(content, reset)
        if reset then scroll:SetVerticalScroll(0) end
        if text:GetText() == content then return end
        text:SetText(content)
        child:SetHeight(text:GetStringHeight() + 10)
    end
end

local function rating(row)
    return "|cff" .. (colors[row.rating] or colors[0]) .. R.RatingName(row.rating) .. "|r"
end

local function details(row)
    if row.source == "knowledge" then
        return "|cffffd583" .. safe(row.orgName) .. "|r\n\nИзвестная организация"
    end
    local lines = { "|cffffd583" .. safe(row.orgName) .. "|r", rating(row) }
    if sources[row.source] then lines[#lines + 1] = sources[row.source] end
    local role = safe(row.roleName)
    lines[#lines + 1] = "\n|cffffd583Членство|r"
    lines[#lines + 1] = row.member and (role ~= "" and role or "Участник")
        or (row.former and "Бывший участник" or "Не состоите")
    if safe(row.title) ~= "" then
        lines[#lines + 1] = "\n|cffffd583Кому известно|r"
        lines[#lines + 1] = scopes[row.scope] or "Не указано"
        lines[#lines + 1] = "\n|cffffd583Для осмотра|r"
        lines[#lines + 1] = safe(row.title)
        if safe(row.story) ~= "" then lines[#lines + 1] = safe(row.story) end
        if row.expires and row.expires > 0 then
            lines[#lines + 1] = "\nДо " .. date("%d.%m.%Y %H:%M", row.expires)
        end
    end
    return table.concat(lines, "\n")
end

-- This panel sits above the retail scroll box. Its own controls never update
-- C_Reputation, change the selected faction or repurpose native status bars.
local sheet
local function installSheet()
    if sheet or not ReputationFrame or not ns.CharacterSheet.installed or InCombatLockdown() then return end
    local page = ReputationFrame
    local panel = CreateFrame("Frame", "NobleNextRoleReputation", page, "BackdropTemplate")
    panel:Hide()
    panel:SetPoint("TOPLEFT", CharacterFrame.Inset, "TOPLEFT", 3, -3)
    panel:SetPoint("BOTTOMRIGHT", CharacterFrame.InsetRight, "BOTTOMRIGHT", -3, 3)
    panel:SetFrameStrata("HIGH")
    panel:SetFrameLevel(page:GetFrameLevel() + 50)
    panel:EnableMouse(true)
    -- Keep both native insets, their textures and the portrait visible.
    local savedAlpha = {}
    local function displayNative(show)
        if show then
            for frame, alpha in pairs(savedAlpha) do frame:SetAlpha(alpha) end
            savedAlpha = {}
        else
            for _, key in ipairs({"ScrollBox", "ScrollBar", "filterDropdown", "NobleNextDetailsHost"}) do
                local frame = page[key]
                if frame then
                    savedAlpha[frame] = frame:GetAlpha()
                    frame:SetAlpha(0)
                end
            end
        end
    end

    local tabs = CreateFrame("Frame", nil, page)
    tabs:SetPoint("TOPLEFT", CharacterFrame.Inset, "TOPLEFT", 72, -6)
    tabs:SetSize(174, 26)
    tabs:SetFrameStrata("HIGH")
    tabs:SetFrameLevel(panel:GetFrameLevel() + 10)
    local game, role
    local function switch(enabled)
        ns.SetNGTabSelected(game, not enabled)
        ns.SetNGTabSelected(role, enabled)
        panel:SetShown(enabled)
    end
    game = ns.CreateNGTab(tabs, "Игровая", 1, function() switch(false) end)
    role = ns.CreateNGTab(tabs, "Ролевая", 2, function() switch(true) end)
    game:SetPoint("LEFT")
    role:SetPoint("LEFT", game, "RIGHT", 4, 0)
    switch(false)

    local info = label(panel, "GameFontDisable")
    info:SetPoint("TOPLEFT", 16, -58)
    info:SetWidth(358)
    local list, child = scrollArea(panel, 356, 9, -38, 9)
    local describe = article(panel, 191, 405, -14, 8)
    local buttons, selected = {}, nil
    local function selectRow(button)
        if not button.row then return end
        local reset = selected ~= button.row.org
        selected = button.row.org
        for _, entry in ipairs(buttons) do entry.mark:SetShown(entry == button) end
        describe(details(button.row), reset)
    end
    local function createRow(index)
        local button = CreateFrame("Button", nil, child, "BackdropTemplate")
        button:SetSize(352, 48)
        button:SetPoint("TOPLEFT", 2, -48 * (index - 1))
        Lib.Theme.Apply(button, "row")
        button:SetHighlightTexture("Interface\\Buttons\\UI-Listbox-Highlight2", "ADD")
        button.mark = button:CreateTexture(nil, "BACKGROUND", nil, 2)
        button.mark:SetColorTexture(0.84, 0.57, 0.22, 0.28)
        button.mark:SetAllPoints()
        button.nameText = label(button, "GameFontNormal")
        button.nameText:SetPoint("TOPLEFT", 9, -7)
        button.nameText:SetWidth(332)
        button.nameText:SetWordWrap(false)
        button.titleText = label(button, "GameFontHighlightSmall")
        button.titleText:SetPoint("BOTTOMLEFT", 9, 8)
        button.titleText:SetWidth(209)
        button.titleText:SetWordWrap(false)
        button.ratingText = label(button, "GameFontHighlightSmall")
        button.ratingText:SetPoint("BOTTOMRIGHT", -9, 8)
        button:SetScript("OnClick", selectRow)
        buttons[index] = button
        return button
    end

    local categories = { "Все", "Состою", "Бывшие", "Знакомство", "Прочее" }
    local filter = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
    filter:SetPoint("TOPRIGHT", CharacterFrame.Inset, "TOPRIGHT", -24, -7)
    filter:SetWidth(128)
    local category, snapshot = 1, nil
    local function render(state, data)
        snapshot = state == "ready" and data or nil
        local rows = {}
        for _, item in ipairs(snapshot or {}) do
            local group = item.source == "knowledge" and 4 or item.member and 2 or item.former and 3 or 5
            if category == 1 or group == category then rows[#rows + 1] = item end
        end
        info:SetText(status(state, state == "ready" and rows or data,
            snapshot and #snapshot > 0 and "В этой категории нет записей." or "У вас пока нет сведений о репутации."))
        local choice
        for i = 1, math.max(#rows, #buttons) do
            local button = buttons[i] or createRow(i)
            local row = rows[i]
            button.row = row
            button.nameText:SetText(row and safe(row.orgName) or "")
            local title = row and safe(row.title) or ""
            if row and title == "" then title = row.former and "Бывший участник" or safe(row.roleName) end
            local known = row and row.source == "knowledge"
            button.titleText:SetText(known and "Известная организация" or title)
            button.ratingText:SetText(row and not known and rating(row) or "")
            button:SetShown(row ~= nil)
            if row and row.org == selected then choice = button end
        end
        child:SetHeight(math.max(1, #rows * 48))
        if #rows > 0 then
            selectRow(choice or buttons[1])
        else
            selected = nil
            list:SetVerticalScroll(0)
            describe(state == "ready" and "|cffaaaaaaВыберите организацию для просмотра описания.|r" or "", true)
        end
    end
    filter:SetupMenu(function(_, menu)
        for i, title in ipairs(categories) do
            menu:CreateRadio(title, function() return category == i end, function()
                category = i
                list:SetVerticalScroll(0)
                if snapshot then render("ready", snapshot) end
            end)
        end
    end)
    panel:SetScript("OnShow", function()
        displayNative(false)
        R.OpenView("self", nil, render)
    end)
    panel:SetScript("OnHide", function()
        displayNative(true)
        R.CloseView("self")
        snapshot = nil
    end)
    page:HookScript("OnHide", function() switch(false) end)
    sheet = switch
end

function R.OpenSelf()
    if InCombatLockdown() then return false, "Откройте репутацию после боя." end
    installSheet()
    if not sheet then return false, "Окно персонажа недоступно." end
    if not ReputationFrame:IsVisible() then ToggleCharacter("ReputationFrame") end
    if not ReputationFrame:IsVisible() then return false, "Не удалось открыть репутацию." end
    sheet(true)
    return true
end

local card, owner, watchedUnit, writeCard
local function createCard()
    card = CreateFrame("Frame", "NobleNextReputationInspect", UIParent, "BackdropTemplate")
    card:Hide()
    card:SetSize(302, 308)
    card:SetFrameStrata("HIGH")
    card:SetClampedToScreen(true)
    card:EnableMouse(true)
    card:SetMovable(true)
    card:RegisterForDrag("LeftButton")
    card:SetScript("OnDragStart", card.StartMoving)
    card:SetScript("OnDragStop", card.StopMovingOrSizing)
    Lib.Theme.Apply(card, "miniWindow")
    local header = label(card, "GameFontNormal")
    header:SetPoint("TOPLEFT", 13, -12)
    header:SetText("Ролевая репутация")
    local close = CreateFrame("Button", nil, card, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)
    writeCard = article(card, 258, 13, -39, 12)
    card:SetScript("OnHide", function()
        owner, watchedUnit = nil, nil
        R.CloseView("inspect")
    end)
    table.insert(UISpecialFrames, card:GetName())
end

local function renderCard(state, data)
    if state == "closed" then
        writeCard("", true)
        card:Hide()
        return
    end
    local lines = {}
    if state == "ready" then
        for _, row in ipairs(data) do
            lines[#lines + 1] = "|cffffd583" .. safe(row.orgName) .. "|r"
            if safe(row.title) ~= "" then lines[#lines + 1] = safe(row.title) end
            if safe(row.story) ~= "" then lines[#lines + 1] = "|cffd6c6ab" .. safe(row.story) .. "|r" end
            lines[#lines + 1] = ""
        end
    end
    writeCard(#lines > 0 and table.concat(lines, "\n")
        or status(state, data, "Вам ничего не известно об этом персонаже."), #lines == 0)
end

function R.OpenInspect(unit, anchor)
    if InCombatLockdown() then return false, "Осмотрите персонажа после боя." end
    if not card then createCard() end
    card:Hide()
    unit = unit or "target"
    local ok, message = R.OpenView("inspect", unit, renderCard)
    if not ok then return false, message end
    owner, watchedUnit = anchor, unit
    card:ClearAllPoints()
    if anchor then card:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 8, 0)
    else card:SetPoint("CENTER", UIParent, "CENTER", 0, 40) end
    card:Show()
    return true
end

local hooked
-- UnitPopup can outlive the unit token (party reshuffle or a new target).
if Menu and Menu.ModifyMenu then
    local function addReputation(_, root, context)
        local unit = context and context.unit
        if not unit or InCombatLockdown() then return end
        local guid = ns.RPSClient.SafeGuid(unit)
        if not guid or guid == ns.RPSClient.SafeGuid("player") or not R.TargetGuid(unit) then return end
        root:CreateButton("Осмотреть репутацию", function()
            if ns.RPSClient.SafeGuid(unit) ~= guid then return end
            local ok, message = R.OpenInspect(unit)
            if not ok and message then UIErrorsFrame:AddMessage(message, 1, .6, .2) end
        end)
    end
    for _, tag in ipairs({"PLAYER", "PARTY", "RAID_PLAYER", "FRIEND", "FOCUS", "ARENAENEMY"}) do
        Menu.ModifyMenu("MENU_UNIT_" .. tag, addReputation)
    end
end

local function installInspect()
    if hooked or not InspectFrame or InCombatLockdown() then return end
    hooked = true
    local function open(frame)
        if frame.unit then R.OpenInspect(frame.unit, frame) end
    end
    InspectFrame:HookScript("OnShow", open)
    InspectFrame:HookScript("OnHide", function(frame)
        if owner == frame then R.CloseView("inspect") end
    end)
    if InspectFrame:IsVisible() then open(InspectFrame) end
end

local events = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_LOGIN", "ADDON_LOADED", "PLAYER_REGEN_ENABLED", "PLAYER_LEAVING_WORLD",
    "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "GROUP_ROSTER_UPDATE" }) do
    events:RegisterEvent(event)
end
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LEAVING_WORLD" then
        R.CloseView("inspect")
        if sheet then sheet(false) end
    elseif event == "PLAYER_TARGET_CHANGED" or event == "PLAYER_FOCUS_CHANGED" or event == "GROUP_ROSTER_UPDATE" then
        if (event == "PLAYER_TARGET_CHANGED" and watchedUnit == "target")
            or (event == "PLAYER_FOCUS_CHANGED" and watchedUnit == "focus")
            or (event == "GROUP_ROSTER_UPDATE" and watchedUnit and watchedUnit ~= "target") then
            R.CloseView("inspect")
        end
    else
        installSheet()
        installInspect()
    end
end)

ns.RegisterQuickAction({ id = "reputation", title = "Моя репутация", order = 32,
    icon = "Interface\\Icons\\INV_Scroll_03", onClick = R.OpenSelf })
ns.RegisterQuickAction({ id = "reputationInspect", title = "Что мне известно?", order = 33,
    icon = "Interface\\Icons\\INV_Misc_Spyglass_03", onClick = function() return R.OpenInspect("target") end })
ns.RegisterSlashCommand("NNREP", function() ns.RunQuickAction("reputation") end, "nnrep")
ns.RegisterSlashCommand("NNINSPECT", function() ns.RunQuickAction("reputationInspect") end, "nninspect")

-- Separate from OpenView so hovering cannot redirect an open inspection.
if GameTooltip and TooltipDataProcessor and Enum and Enum.TooltipDataType then
    local hover, nextAt = nil, 0
    local levels = { [0] = "Ничего не известно", "Что-то слышно", "Известен в нескольких организациях" }
    local function clearHover()
        if hover and hover.id then R.Cancel(hover.id) end
        hover = nil
    end
    local function hovered()
        if InCombatLockdown() then return end
        local _, unit = GameTooltip:GetUnit()
        if (issecretvalue and issecretvalue(unit)) or type(unit) ~= "string" then return end
        local guid = R.TargetGuid(unit)
        if guid and guid ~= R.TargetGuid("player") then return guid end
    end
    GameTooltip:HookScript("OnTooltipCleared", clearHover)
    GameTooltip:HookScript("OnHide", clearHover)
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tip)
        if tip ~= GameTooltip then return end
        local guid = hovered()
        if hover and hover.guid == guid then return end
        clearHover()
        if not guid then return end
        local job = { guid = guid }
        hover = job
        C_Timer.After(math.max(0.35, nextAt - GetTime()), function()
            if hover ~= job or not tip:IsVisible() or hovered() ~= guid then return end
            nextAt = GetTime() + 1
            job.id = R.RequestId()
            R.Send("Request", { op = "inspect", targetGuid = guid, requestId = job.id, summary = true })
        end)
    end)
    R.On("Result", function(answer)
        if not hover or not hover.id or hover.id ~= answer.requestId then return end
        hover.id = nil
        local text = levels[answer.familiarity]
        if answer.ok == true and text and answer.targetGuid == hover.guid and GameTooltip:IsVisible()
            and hovered() == hover.guid then
            GameTooltip:AddLine("Репутация: " .. text, 1, 0.82, 0.4, true)
            GameTooltip:Show()
        end
    end)
end
