-- Target inspector for the battle panel.
local _, ns = ...
local R = ns.RPSClient

local function HasTargetGuid(unit)
    return type(unit) == "table" and ((unit.targetGuid and unit.targetGuid ~= "") or (unit.guid and unit.guid ~= ""))
end

local function UnitTargetGuid(unit)
    if type(unit) ~= "table" then return nil end
    return unit.targetGuid or unit.guid
end

local function GetActiveInspectorUnit()
    if R and R.target and HasTargetGuid(R.target) then
        if not UnitExists or UnitExists("target") then
            R.remembered = R.target
            return R.target, "Текущая цель"
        end
    end
    if R and R.focus and HasTargetGuid(R.focus) and (not UnitExists or UnitExists("focus")) then
        return R.focus, "Запомненная цель (Фокус)"
    end
    if R and R.remembered and HasTargetGuid(R.remembered) then
        return R.remembered, "Запомненный юнит"
    end
    if R and R.target and HasTargetGuid(R.target) then
        return R.target, "Текущая цель"
    end
    return nil, "Нет цели"
end

local ICONS = {
    target = "Interface\\Icons\\Ability_Marksmanship",
    stats = "Interface\\Icons\\INV_Misc_Dice_01",
    xp = "Interface\\Icons\\INV_Misc_Book_11",
    resources = "Interface\\Icons\\Spell_Holy_Restoration",
    defense = "Interface\\Icons\\INV_Shield_06",
    combat = "Interface\\Icons\\INV_Sword_04",
    mastery = "Interface\\Icons\\Spell_Holy_SealOfWisdom",
}

local function Icon(parent, path, size)
    local icon = parent:CreateTexture(nil, "ARTWORK")
    icon:SetSize(size or 16, size or 16)
    icon:SetTexture(path)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    return icon
end

-- Titled block with an icon and a divider under the title (NobleNextLib section style).
local function Section(parent, title, icon)
    local widgets = ns.NNL and ns.NNL.Widgets
    local section
    if widgets and widgets.CreateSection then
        section = widgets.CreateSection(parent, { title = title })
    else
        section = CreateFrame("Frame", nil, parent)
        section.Title = section:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        section.Title:SetText(title)
    end
    Icon(section, icon):SetPoint("TOPLEFT", section, "TOPLEFT", 10, -6)
    section.Title:ClearAllPoints()
    section.Title:SetPoint("TOPLEFT", section, "TOPLEFT", 32, -8)
    section.Title:SetPoint("TOPRIGHT", section, "TOPRIGHT", -12, -8)
    return section
end

local function Build(parent)
    local panel = CreateFrame("Frame", nil, parent); panel:SetAllPoints(parent)
    local targetBox = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    if ns.NNL and ns.NNL.Theme then ns.NNL.Theme.Apply(targetBox, "card") end
    targetBox:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -8)
    targetBox:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -8, -8)
    targetBox:SetHeight(78)
    local portrait = Icon(targetBox, ICONS.target, 38)
    portrait:SetPoint("LEFT", targetBox, "LEFT", 10, 0)
    local targetTitle = targetBox:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    targetTitle:SetPoint("TOPLEFT", targetBox, "TOPLEFT", 58, -10)
    targetTitle:SetPoint("TOPRIGHT", targetBox, "TOPRIGHT", -170, -10)
    targetTitle:SetJustifyH("LEFT")
    local status = ns.CreateNGLabel(targetBox, "")
    status:SetPoint("TOPLEFT", targetTitle, "BOTTOMLEFT", 0, -3)
    status:SetPoint("TOPRIGHT", targetTitle, "BOTTOMRIGHT", 0, -3)
    status:SetJustifyH("LEFT")
    local function ResourceBar(y)
        local bar = CreateFrame("StatusBar", nil, targetBox)
        bar:SetSize(144, 16)
        bar:SetPoint("TOPRIGHT", targetBox, "TOPRIGHT", -12, y)
        bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
        local bg = bar:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints(bar)
        bg:SetColorTexture(0.08, 0.09, 0.11, 0.95)
        bar.caption = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        bar.caption:SetPoint("CENTER", bar, "CENTER", 0, 0)
        return bar
    end
    local healthState = ns.CreateNGLabel(targetBox, "")
    healthState:SetPoint("BOTTOMLEFT", targetBox, "BOTTOMLEFT", 58, 7)
    healthState:SetPoint("RIGHT", targetBox, "RIGHT", -12, 0)
    healthState:SetJustifyH("LEFT")
    local health, energy = ResourceBar(-11), ResourceBar(-32)
    energy:SetStatusBarColor(0.15, 0.48, 0.78)
    local function UpdateBar(bar, value, maximum, unit)
        if value == nil or maximum == nil then bar:Hide(); return end
        bar:SetMinMaxValues(0, math.max(1, maximum))
        bar:SetValue(value)
        bar.caption:SetText(("%s / %s %s"):format(value, maximum, unit))
        if bar == health then
            local ratio = math.max(0, math.min(1, value / math.max(1, maximum)))
            bar:SetStatusBarColor(0.78 - 0.58 * ratio, 0.17 + 0.42 * ratio, 0.20)
        end
        bar:Show()
    end
    local statsBox = Section(panel, "Характеристики цели", ICONS.stats)
    statsBox:SetPoint("TOPLEFT", targetBox, "BOTTOMLEFT", 0, -8)
    statsBox:SetPoint("TOPRIGHT", targetBox, "BOTTOMRIGHT", 0, -8)
    local xpBox = Section(panel, "Выдача опыта", ICONS.xp)
    xpBox:SetPoint("TOPLEFT", statsBox, "BOTTOMLEFT", 0, -8)
    xpBox:SetPoint("TOPRIGHT", statsBox, "BOTTOMRIGHT", 0, -8)
    xpBox:SetHeight(96)
    local scroll = CreateFrame("ScrollFrame", nil, statsBox, "ScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", statsBox, "TOPLEFT", 10, -34)
    scroll:SetPoint("BOTTOMRIGHT", statsBox, "BOTTOMRIGHT", -28, 46)
    if type(scroll.ScrollBar) == "table" and scroll.ScrollBar.SetHideIfUnscrollable then
        scroll.ScrollBar:SetHideIfUnscrollable(true)
    end
    local content = CreateFrame("Frame", nil, scroll); content:SetSize(430, 550); scroll:SetScrollChild(content)
    local fields, statFields, groups = {}, {}, {}
    local schema = {
        { "Ресурсы", ICONS.resources, {
            { "curHealth", "Текущие ОЗ", 10 },
            { "maxHealth", "Максимальные ОЗ", 10 },
            { "curEnergy", "Текущие ОЭ", 0 },
            { "maxEnergy", "Максимальные ОЭ", 0 } } },
        { "Защита и урон", ICONS.defense, {
            { "armor", "Броня", 0 },
            { "speed", "Скорость", 10 },
            { "weaponDice", "Кость урона", "1d6" },
            { "blockDice", "Кость Блока", "1d4" } } },
    }
    local dirty, shown, pending = false, nil, nil
    local pendingPayload, sentAt, retries
    local blocks, chips = {}, {}
    local RefreshDraft
    local function Group(title, icon)
        local card = Section(content, title, icon)
        if ns.NNL and ns.NNL.Theme then ns.NNL.Theme.Apply(card, "card") end
        local block = { card = card, height = 40 }
        blocks[#blocks + 1] = block
        return block
    end
    local function Field(block, key, label, isStat, default)
        local card = block.card
        local y = block.height - 5
        local dice = key == "weaponDice" or key == "blockDice"
        local text = ns.CreateNGLabel(card, label)
        local options
        if not dice then
            options = { numericStep = 1, onStep = function() if RefreshDraft then RefreshDraft() end end }
        end
        local box = ns.CreateNGEditBox(card, nil, dice and 52 or 98, 22, options)
        box:SetPoint("TOPRIGHT", card, "TOPRIGHT", -12, -y)
        text:SetPoint("LEFT", card, "TOPLEFT", 12, -y - 11)
        text:SetPoint("RIGHT", box, "LEFT", -4, 0)
        text:SetJustifyH("LEFT")
        box:SetText(tostring(default or 0))
        box:HookScript("OnTextChanged", function() if RefreshDraft then RefreshDraft() end end)
        fields[key] = box
        if isStat then statFields[key] = true end
        block.height = block.height + 28
        if dice then
            text:ClearAllPoints()
            text:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -y)
            text:SetPoint("RIGHT", card, "RIGHT", -12, 0)
            box:ClearAllPoints()
            box:SetPoint("TOPRIGHT", card, "TOPRIGHT", -12, -y - 22)
            local previous
            for _, sides in ipairs({ 4, 6, 8, 10, 12 }) do
                local value = "1d" .. sides
                local chip = ns.CreateNGButton(card, "d" .. sides, sides >= 10 and 36 or 28, 22, { variant = "subtle" })
                if previous then chip:SetPoint("LEFT", previous, "RIGHT", 3, 0)
                else chip:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -y - 22) end
                chip:SetScript("OnClick", function()
                    if not shown or not shown.canEdit or pending then return end
                    box:SetText(value)
                    if RefreshDraft then RefreshDraft() end
                end)
                chip.field, chip.value = box, value
                chips[#chips + 1] = chip
                previous = chip
            end
            block.height = block.height + 24
        end
        box:SetEnabled(shown ~= nil and shown.canEdit == true and not pending)
    end
    local function Reflow()
        local width = math.max(250, tonumber(scroll.GetWidth and scroll:GetWidth()) or 430)
        local columns = width >= 520 and 2 or 1
        local gap = 8
        local columnWidth = math.floor((width - gap * (columns - 1)) / columns)
        local y, rowHeight = 0, 0
        for index, block in ipairs(blocks) do
            local column = (index - 1) % columns
            if column == 0 and index > 1 then y = y + rowHeight + gap; rowHeight = 0 end
            block.card:ClearAllPoints()
            block.card:SetPoint("TOPLEFT", content, "TOPLEFT", column * (columnWidth + gap), -y)
            block.card:SetSize(columnWidth, block.height)
            rowHeight = math.max(rowHeight, block.height)
        end
        local total = y + rowHeight
        content:SetSize(width, total)
        local available = (tonumber(panel.GetHeight and panel:GetHeight()) or 600) - 206
        statsBox:SetHeight(math.max(120, math.min(total + 82, available)))
    end
    scroll:SetScript("OnSizeChanged", Reflow)
    panel:SetScript("OnSizeChanged", Reflow)
    local baseFields = {}
    for _, group in ipairs(schema) do
        local block = Group(group[1], group[2])
        for _, item in ipairs(group[3]) do
            Field(block, item[1], item[2], false, item[3])
            baseFields[#baseFields + 1] = item
        end
    end
    local REGISTRY_GROUPS = { { "combat", "Боевые бонусы", ICONS.combat }, { "mastery", "Мастерство", ICONS.mastery } }
    local function Registry()
        for _, group in ipairs(REGISTRY_GROUPS) do
            for _, def in ipairs(R.registry) do
                if def.category == group[1] and not fields[def.key] then
                    if not groups[group[1]] then groups[group[1]] = Group(group[2], group[3]) end
                    Field(groups[group[1]], def.key, (R.GetLocalizedStatName and R.GetLocalizedStatName(def.key)) or def.name, true, 0)
                end
            end
        end
        Reflow()
    end
    Registry()
    local save = ns.CreateNGButton(statsBox, "Сохранить цель", 150, 26, { variant = "primary" }); save:SetPoint("BOTTOMLEFT", statsBox, "BOTTOMLEFT", 12, 10)
    local targetRefresh = ns.CreateNGButton(targetBox, "Обновить цель", 132, 24, {variant="secondary"})
    targetRefresh:SetPoint("TOPRIGHT", targetBox, "TOPRIGHT", -12, -20)
    local refresh = ns.CreateNGButton(statsBox, "Обновить", 110, 26, { variant = "secondary" }); refresh:SetPoint("LEFT", save, "RIGHT", 8, 0)
    local round = ns.CreateNGButton(statsBox, "Новый раунд цели", 160, 26); round:SetPoint("LEFT", refresh, "RIGHT", 8, 0)
    RefreshDraft = function()
        local changed = false
        for _, box in pairs(fields) do
            local value, baseline = box:GetText(), box._rpsBaseline
            local equal = value == baseline or (tonumber(value) ~= nil and tonumber(value) == tonumber(baseline))
            local modified = shown ~= nil and baseline ~= nil and not equal
            changed = changed or modified
            if box.SetTextColor then
                if modified then box:SetTextColor(1, 0.85, 0.35, 1)
                else box:SetTextColor(0.95, 0.90, 0.80, 1) end
            end
        end
        dirty = changed
        if save.SetActiveState then save:SetActiveState(changed and not pending) end
        for _, chip in ipairs(chips) do
            if chip.SetActiveState then chip:SetActiveState(chip.field:GetText():lower() == chip.value) end
        end
    end
    -- XP only from the DM; the server checks staff rights and replays the same requestId idempotently.
    local xpAmount = ns.CreateNGEditBox(xpBox, nil, 50, 22)
    local xpPresets, previous = {}, nil
    for _, amount in ipairs({ 10, 25, 50 }) do
        local button = ns.CreateNGButton(xpBox, "+" .. amount, 38, 22, {variant="subtle"})
        if previous then button:SetPoint("LEFT", previous, "RIGHT", 4, 0)
        else button:SetPoint("TOPLEFT", xpBox, "TOPLEFT", 12, -32) end
        button:SetScript("OnClick", function() xpAmount:SetText(tostring(amount)) end)
        button.amount = amount
        xpPresets[#xpPresets + 1] = button
        previous = button
    end
    xpAmount:HookScript("OnTextChanged", function()
        for _, button in ipairs(xpPresets) do
            if button.SetActiveState then button:SetActiveState(tonumber(xpAmount:GetText()) == button.amount) end
        end
    end)
    local xpLabel = ns.CreateNGLabel(xpBox, "Опыт:")
    xpLabel:SetPoint("LEFT", previous, "RIGHT", 12, 0)
    xpAmount:SetPoint("LEFT", xpLabel, "RIGHT", 6, 0)
    local xpReasonLabel = ns.CreateNGLabel(xpBox, "Причина:")
    xpReasonLabel:SetPoint("TOPLEFT", xpBox, "TOPLEFT", 12, -68)
    local xpGrant = ns.CreateNGButton(xpBox, "Выдать XP", 132, 24, { variant = "primary" })
    xpGrant:SetPoint("BOTTOMRIGHT", xpBox, "BOTTOMRIGHT", -12, 10)
    local xpReason = ns.CreateNGEditBox(xpBox, nil, 210, 22)
    xpReason:SetPoint("LEFT", xpReasonLabel, "RIGHT", 8, 0)
    xpReason:SetPoint("RIGHT", xpGrant, "LEFT", -8, 0)
    local xpWatch = CreateFrame("Frame", nil, panel)
    NobleNextCharDB = NobleNextCharDB or {}
    local xpPending = NobleNextCharDB.rpsPendingXpGrant
    if xpPending then xpPending.sentAt, xpPending.retries = GetTime(), 0 end
    local function SetXpEditorEnabled(enabled)
        xpAmount:SetEnabled(enabled)
        xpReason:SetEnabled(enabled)
        for _, button in ipairs(xpPresets) do button:SetEnabled(enabled) end
    end
    local function SetFieldsEnabled(enabled)
        for _, box in pairs(fields) do box:SetEnabled(enabled) end
        for _, button in ipairs(chips) do button:SetEnabled(enabled) end
    end
    local function SetXpPending(value)
        xpPending = value
        NobleNextCharDB.rpsPendingXpGrant = value
        SetXpEditorEnabled(shown ~= nil and shown.isPlayer == true and not value)
    end

    local function Display(explicitTarget, force)
        local target, sourceLabel = explicitTarget, "Текущая цель"
        if not target or not HasTargetGuid(target) then
            target, sourceLabel = GetActiveInspectorUnit()
        elseif R and target == R.focus then
            sourceLabel = "Запомненная цель (Фокус)"
        elseif R and target == R.remembered and target ~= R.target then
            sourceLabel = "Запомненный юнит"
        end

        local targetGuid = UnitTargetGuid(target)
        local editable = targetGuid and target.canEdit == true and not pending
        statsBox:SetAlpha(targetGuid and 1 or 0.55)
        xpBox:SetAlpha(targetGuid and 1 or 0.55)
        if targetGuid then targetRefresh:Hide() else targetRefresh:Show() end
        SetFieldsEnabled(not not editable)
        local xpEditable = targetGuid and target.isPlayer == true and not xpPending
        SetXpEditorEnabled(not not xpEditable)
        local hp, maxHp = target and target.curHealth, target and target.maxHealth
        local condition = ""
        if targetGuid and hp ~= nil and maxHp and maxHp > 0 then
            local ratio = hp / maxHp
            if hp <= 0 then condition = "|cffcc5555Повержен / без сознания (0 ОЗ)|r"
            elseif ratio >= 1 then condition = "|cff66dd66Полные силы|r"
            elseif ratio >= 0.5 then condition = "|cffffcc44Потрёпан в бою|r"
            else condition = "|cffff8844Тяжело ранен|r" end
        end
        healthState:SetText(condition)
        UpdateBar(health, target and target.curHealth, target and target.maxHealth, "ОЗ")
        UpdateBar(energy, target and target.curEnergy, target and target.maxEnergy, "ОЭ")
        if not target or not targetGuid then
            shown, dirty = nil, false
            for _, box in pairs(fields) do box._rpsBaseline = nil; box:SetText("-") end
            RefreshDraft()
            targetTitle:SetText("Цель не выбрана")
            portrait:SetTexture(ICONS.target)
            status:SetText("Выберите игрока или существо и нажмите «Обновить».")
            save:SetEnabled(false)
            round:SetEnabled(false)
            xpGrant:SetEnabled(xpPending ~= nil and xpPending.retries > 2)
            return
        end
        target.targetGuid = targetGuid
        local name = target.name or "Цель"
        targetTitle:SetText(target.level and (name .. "  |cffa9a9a9ур. " .. target.level .. "|r") or name)
        portrait:SetTexture(target.isPlayer and "Interface\\Icons\\INV_Misc_GroupLooking" or "Interface\\Icons\\Ability_Hunter_BeastCall")
        if SetPortraitTexture then
            for _, unit in ipairs({ "target", "focus" }) do
                local guid = R.SafeGuid(unit)
                if guid and guid == R.NormalizeGuid(target.runtimeGuid or targetGuid) then
                    SetPortraitTexture(portrait, unit)
                    break
                end
            end
        end
        if not force and dirty and target.canEdit and shown and UnitTargetGuid(shown) == targetGuid then
            status:SetText("Есть несохранённые изменения. Обновите данные при конфликте версии.")
            return
        end
        shown = target; dirty = false
        status:SetText(string.format("%s%s%s", sourceLabel,
            target.inSystem and "" or (target.canEdit and " (профиль будет создан)" or " (нет профиля)"),
            target.canEdit and "" or " - только просмотр"))
        for _, item in ipairs(baseFields) do
            local box = fields[item[1]]
            box._rpsBaseline = tostring(target[item[1]] or item[3])
            box:SetText(box._rpsBaseline)
        end
        for key in pairs(statFields) do
            fields[key]._rpsBaseline = tostring(target.stats and target.stats[key] or 0)
            fields[key]:SetText(fields[key]._rpsBaseline)
        end
        RefreshDraft()
        save:SetEnabled(target.canEdit == true and not pending)
        round:SetEnabled(target.canEdit == true and target.isPlayer == true and not pending)
        xpGrant:SetEnabled((xpPending ~= nil and xpPending.retries > 2) or (target.isPlayer == true and not xpPending))
    end

    local function Submit(beginRound)
        if not shown or not shown.canEdit or pending then return end
        if beginRound and dirty then ns.PrintError("Сначала сохраните или обновите поля цели."); return end
        local payload = { targetGuid = UnitTargetGuid(shown), revision = shown.revision or 0, beginRound = beginRound }
        if not beginRound then
            payload.stats = {}
            for key, box in pairs(fields) do
                local text = box:GetText()
                if statFields[key] then
                    payload.stats[key] = tonumber(text)
                    if payload.stats[key] == nil then ns.PrintError("Введите число: " .. key); return end
                elseif key == "weaponDice" or key == "blockDice" then
                    payload[key] = text
                else
                    payload[key] = tonumber(text)
                    if payload[key] == nil then ns.PrintError("Введите число: " .. key); return end
                end
            end
        end
        local id = R.RequestId()
        if R.Send("DmSaveTargetStats", payload, id) then
            pending = id; save:SetEnabled(false); round:SetEnabled(false)
            RefreshDraft()
            SetFieldsEnabled(false)
            pendingPayload, sentAt, retries = payload, GetTime(), 0
            status:SetText("Ожидание подтверждения записи...")
        end
    end

    save:SetScript("OnClick", function() Submit(false) end)
    round:SetScript("OnClick", function() Submit(true) end)

    local function GrantXp()
        if xpPending then
            local a = xpPending.args
            xpPending.sentAt, xpPending.retries = GetTime(), 0
            R.Send("DmGrantXp", a[1], a[2], a[3], a[4])
            xpGrant:SetEnabled(false)
            status:SetText("Проверка прежней выдачи опыта: ожидание подтверждения...")
            return
        end
        if not shown or shown.isPlayer ~= true then return end
        local amount = tonumber(xpAmount:GetText())
        if not amount or amount < 1 or amount > 500 or amount % 1 ~= 0 then
            ns.PrintError("Опыт: целое число от 1 до 500."); return
        end
        local reason = (xpReason:GetText() or ""):match("^%s*(.-)%s*$")
        if #reason < 3 then ns.PrintError("Укажите причину выдачи опыта."); return end
        local id = R.RequestId()
        local args = { UnitTargetGuid(shown), amount, reason, id }
        if R.Send("DmGrantXp", args[1], args[2], args[3], args[4]) then
            SetXpPending({ id = id, args = args, sentAt = GetTime(), retries = 0, name = shown.name })
            xpGrant:SetEnabled(false)
            status:SetText("Выдача опыта: ожидание ответа сервера...")
        end
    end
    xpGrant:SetScript("OnClick", GrantXp)
    xpWatch:SetScript("OnUpdate", function()
        if not xpPending or xpPending.retries > 2 or GetTime() - xpPending.sentAt < 10 then return end
        xpPending.sentAt = GetTime(); xpPending.retries = xpPending.retries + 1
        if xpPending.retries <= 2 then
            local a = xpPending.args
            R.Send("DmGrantXp", a[1], a[2], a[3], a[4])
        else
            xpGrant:SetEnabled(true)
            xpGrant:SetText("Проверить выдачу")
            status:SetText("Подтверждение не получено. Проверьте прежнюю выдачу тем же запросом.")
        end
    end)
    ns.Subscribe("RPS_XP_GRANT_RESULT", "rps_dm_xp", function(result)
        if not xpPending or result.requestId ~= xpPending.id then return end
        if not result.ok and (result.code == "request_pending" or result.code == "pending_recovery"
            or result.code == "receipt_incomplete") then
            status:SetText("Выдача опыта ожидает подтверждения. Проверяется прежний запрос.")
            return
        end
        local name = xpPending.name or "Игрок"
        SetXpPending(nil)
        xpGrant:SetText("Выдать XP")
        xpGrant:SetEnabled(shown ~= nil and shown.isPlayer == true)
        if result.ok then
            xpReason:SetText("")
            status:SetText(string.format("%s: опыт выдан, уровень %s (RP %s)%s", name, tostring(result.newLevel),
                tostring(result.rpLevel or "?"), result.code and (" — " .. tostring(result.code)) or ""))
        else
            local label = (ns.Progression and ns.Progression.ErrorText and ns.Progression.ErrorText(result.code))
                or (R.FormatSystemError and R.FormatSystemError(result.code)) or tostring(result.code)
            status:SetText("Опыт не выдан: " .. label)
        end
    end)
    local function RefreshTarget()
        dirty = false
        R.Send("RequestTargetSync")
        if R.RequestVisibleUnitsSync then R.RequestVisibleUnitsSync() end
    end
    refresh:SetScript("OnClick", RefreshTarget)
    targetRefresh:SetScript("OnClick", RefreshTarget)
    ns.Subscribe("RPS_TARGET_CHANGED", "rps_dm_inspector", function(target) Display(target, false) end)
    ns.Subscribe("RPS_FOCUS_CHANGED", "rps_dm_focus_inspector", function() Display(nil, false) end)
    ns.Subscribe("RPS_REMEMBERED_CHANGED", "rps_dm_remembered_inspector", function() Display(nil, false) end)
    ns.Subscribe("RPS_PROFILE_CHANGED", "rps_dm_registry", Registry)
    ns.Subscribe("RPS_COMMITTED", "rps_dm_commit", function(receipt)
        if not pending or receipt.requestId ~= pending then return end
        pending = nil; dirty = false; Display(nil, true)
    end)
    ns.Subscribe("RPS_REQUEST_FAILED", "rps_dm_error", function(error)
        if not pending or error.requestId ~= pending then return end
        pending = nil; Display(nil, true)
        local label = (R.FormatSystemError and R.FormatSystemError(error.code)) or tostring(error.code)
        status:SetText("Запись не подтверждена: " .. label)
    end)
    panel:SetScript("OnShow", function()
        Registry()
        R.Send("RequestSync")
        R.Send("RequestTargetSync")
        if R.RequestVisibleUnitsSync then R.RequestVisibleUnitsSync() end
    end)
    panel:SetScript("OnUpdate", function()
        if not pending or GetTime() - sentAt < 10 then return end
        sentAt = GetTime(); retries = retries + 1
        if retries <= 2 then
            -- Retry the same immutable intent; never manufacture a fresh request ID.
            R.Send("DmSaveTargetStats", pendingPayload, pending)
        else
            pending = nil; dirty = false; Display(nil, true)
            status:SetText("Статус записи неизвестен. Обновите цель перед изменениями.")
            R.Send("RequestTargetSync")
        end
    end)
    Display(nil, true)
    return panel
end

ns.RegisterModule("Бой 3d6", Build, "Ролевые характеристики, инспектор цели и бюджет раунда")
