local _, ns = ...
local NNL = LibStub("NobleNextLib-1.0")

local tabs = {
    { "standing", "Статус" }, { "member", "Состав" }, { "override", "Отношение" },
    { "knowledge", "Знания" }, { "mask", "Узнавание" }, { "history", "История" },
}
local actions = {
    standing = "Изменить статус", member = "Изменить членство", override = "Изменить ручную оценку",
    knowledge = "Изменить знакомство", revoke = "Снять статус", event = "Провести событие",
    mask = "Изменить узнаваемость персонажа",
}
local audiences = { [0] = "Только владелец и ГМ", "Члены организации", "Знающие организацию", "Все очевидцы" }
local knowledge = { [0] = "Без знакомства", "Знает название", "Узнаёт представителей" }
local masking = { [0] = "Разрешить узнавание", "Скрыть при осмотре" }
local expiryKey = { standing = "expires", override = "manualExpires", knowledge = "knowledgeExpires", mask = "maskExpires" }
local sources = { manual = "решение ГМа", event = "событие", guild = "гильдия", relation = "связь" }

local function trim(value)
    return (value or ""):match("^%s*(.-)%s*$")
end

local function plain(value)
    return ns.Reputation.DisplayText(tostring(value or ""))
end

local function timestamp(value)
    return value and value > 0 and date("%d.%m.%Y %H:%M", value) or "Бессрочно"
end

local function existingDeadline(row, op, profile)
    -- Inactive grants can still have a historical end time in the profile.
    if op == "mask" then return profile.masked and profile.maskExpires or 0 end
    if op == "override" and row.manual == 0 or op == "knowledge" and row.knowledge == 0 then return 0 end
    return row[expiryKey[op]] or 0
end

local function selectValue(box, value)
    box.value = value
    local text = "Выберите"
    for _, option in ipairs(box.options) do
        if value == option[1] then text = option[2]; break end
    end
    box:SetDefaultText(text)
    box:GenerateMenu()
end

local function dropdown(parent, name, width, onChoose)
    local box = NNL.Widgets.CreateDropdown(parent, { name = "NobleNextRep" .. name, width = width })
    box.options = {}
    box:SetupMenu(function(_, menu)
        menu:SetMinimumWidth(width)
        menu:SetScrollMode(240)
        for _, option in ipairs(box.options) do
            local value = option[1]
            menu:CreateRadio(option[2], function() return value == box.value end, function()
                if value ~= box.value then onChoose(value, box) end
            end)
        end
    end)
    return box
end

local function label(parent, text, y)
    local line = ns.CreateNGLabel(parent, text)
    line:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, -y)
    line:SetJustifyH("LEFT")
    line:SetWordWrap(false)
    return line
end

local function edit(parent, name, max, width)
    local box = ns.CreateNGEditBox(parent, "Reputation" .. name, width, 25)
    box:SetMaxLetters(max)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    return box
end

local function historyText(rows)
    local lines = {}
    for _, row in ipairs(rows) do
        lines[#lines+1] = string.format("|cffffd274%s   %s   Версия %s|r\n%s   Автор %s\n%s\n%s",
            timestamp(row.at), plain(row.orgName), plain(row.revision),
            actions[row.op] or "Изменение", plain(row.actor), plain(row.summary), plain(row.reason))
    end
    return #lines > 0 and table.concat(lines, "\n\n") or "Нет более ранних решений."
end

local function init(parent)
    local R = ns.Reputation
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetAllPoints(parent)
    panel:Hide()
    if not R then
        label(panel, "Обновите основной аддон NobleNext для работы с репутацией.", 16)
        return panel
    end

    local current, row, active, trackTarget
    local pending, retry, dirty, changed, generation, review, suspended
    local ratings = { [0] = "Снять ручную оценку" }
    for i = 1, 8 do ratings[i] = R.RatingName(i) end

    local name = edit(panel, "Name", 32, 160)
    name:SetPoint("TOPLEFT", panel, "TOPLEFT", 12, -12)
    local open = ns.CreateNGButton(panel, "Открыть", 100, 25)
    open:SetPoint("LEFT", name, "RIGHT", 6, 0)
    local target = ns.CreateNGButton(panel, "Из цели", 100, 25)
    target:SetPoint("LEFT", open, "RIGHT", 6, 0)
    local refresh = ns.CreateNGButton(panel, "Обновить", 108, 25)
    refresh:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -12, -12)
    NNL.Widgets.SetTooltip(open, "Открыть дело по имени", "Введите имя персонажа, в том числе вне игры.")
    NNL.Widgets.SetTooltip(target, "Открыть дело выбранного игрока", "Выберите персонажа в мире и нажмите «Из цели».")
    local lookupHelp = "Введите имя персонажа и нажмите «Открыть». Можно искать и тех, кто вне игры.\nЧтобы открыть дело выбранного игрока, нажмите «Из цели»."
    local lookup = NNL.Widgets.CreateStateView(panel, {
        title = "Репутация персонажа", icon = "Interface/AddOns/NobleNext/Assets/Icons/Rulebook",
        text = lookupHelp,
    })
    lookup:SetPoint("TOPLEFT", panel, "TOPLEFT", 12, -48)
    lookup:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -12, 12)
    local heading = label(panel, "", 53)
    heading:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -383, -53)

    local body = ns.CreateNGSection(panel, nil)
    body:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -117)
    body:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -8, 102)
    local summary = label(body, "", 10)
    summary:SetPoint("TOPRIGHT", body, "TOPRIGHT", -12, -10)
    local detail = label(body, "", 29)
    detail:SetPoint("TOPRIGHT", body, "TOPRIGHT", -12, -29)

    local buttons, pages, controls = {}, {}, {}
    local function markDirty()
        dirty = true
    end
    local function bind(input)
        controls[#controls+1] = input
        input:SetScript("OnTextChanged", function(_, userInput) if userInput then markDirty() end end)
        return input
    end
    local function choice(page, id, labels, top, width)
        local box = dropdown(page, id, width, function(value, selector)
            selectValue(selector, value)
            markDirty()
        end)
        if labels then
            for i = 0, #labels do box.options[#box.options+1] = { i, labels[i] } end
        end
        controls[#controls+1] = box
        box:SetPoint("TOPLEFT", page, "TOPLEFT", 12, -top)
        return box
    end
    for i, t in ipairs(tabs) do
        local key = t[1]
        local button = ns.CreateNGButton(panel, t[2], 90, 25)
        button:SetPoint("TOPLEFT", panel, "TOPLEFT", 12 + (i-1)*94, -83)
        buttons[key] = button
        local page = CreateFrame("Frame", nil, body)
        page:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -50)
        page:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT")
        pages[key] = page
    end

    local status = pages.standing
    label(status, "Статус для осмотра", 0)
    local title = bind(edit(status, "Title", 80, 267))
    title:SetPoint("TOPLEFT", status, "TOPLEFT", 12, -18)
    local audienceLabel = label(status, "Кому известно", 0)
    audienceLabel:ClearAllPoints()
    audienceLabel:SetPoint("TOPLEFT", status, "TOPLEFT", 292, 0)
    local scope = choice(status, "Scope", nil, 18, 245)
    scope:ClearAllPoints()
    scope:SetPoint("TOPLEFT", status, "TOPLEFT", 292, -18)
    label(status, "Открытое описание", 51)
    local story = bind(edit(status, "Story", 240))
    story:SetPoint("TOPLEFT", status, "TOPLEFT", 12, -69)
    story:SetPoint("TOPRIGHT", status, "TOPRIGHT", -12, -69)

    label(pages.member, "Прямое назначение в организации", 0)
    local role = choice(pages.member, "Role", nil, 18, 345)
    local membership = label(pages.member, "Снятие назначения не меняет состав игровой гильдии.", 60)
    membership:SetPoint("TOPRIGHT", pages.member, "TOPRIGHT", -12, -60)
    label(pages.override, "Ручное отношение", 0)
    local rating = choice(pages.override, "Rating", ratings, 18, 255)
    local raise = ns.CreateNGButton(pages.override, "Повысить", 120, 25)
    raise:SetPoint("TOPLEFT", pages.override, "TOPLEFT", 290, -19)
    local lower = ns.CreateNGButton(pages.override, "Понизить", 120, 25)
    lower:SetPoint("LEFT", raise, "RIGHT", 8, 0)
    local eventHint = label(pages.override, "Событие меняет игровую оценку на ступень. Решение ГМа остаётся в силе.", 56)
    eventHint:SetPoint("TOPRIGHT", pages.override, "TOPRIGHT", -12, -56)
    eventHint:SetWordWrap(true)
    label(pages.knowledge, "Личное знакомство или допуск", 0)
    local known = choice(pages.knowledge, "Knowledge", knowledge, 18, 310)
    local knowHint = label(pages.knowledge, "Допуск не даёт членство и не открывает записи только для членов.", 60)
    knowHint:SetPoint("TOPRIGHT", pages.knowledge, "TOPRIGHT", -12, -60)
    knowHint:SetWordWrap(true)

    label(pages.mask, "Узнаваемость персонажа во всех организациях", 0)
    local mask = choice(pages.mask, "Mask", masking, 18, 310)
    local maskHint = label(pages.mask, "Скрытие убирает всю ролевую репутацию из осмотра. Выбранная организация указывается в журнале решения.", 57)
    maskHint:SetPoint("TOPRIGHT", pages.mask, "TOPRIGHT", -12, -57)
    maskHint:SetWordWrap(true)

    local expiry = bind(edit(body, "Days", 5, 65))
    expiry:SetPoint("TOPLEFT", body, "TOPLEFT", 12, -153)
    local expiresLabel = ns.CreateNGLabel(body, "")
    expiresLabel:SetPoint("LEFT", expiry, "RIGHT", 8, 0)
    expiresLabel:SetPoint("RIGHT", body, "RIGHT", -10, 0)
    expiresLabel:SetJustifyH("LEFT")
    expiresLabel:SetWordWrap(true)

    local log = pages.history
    local scroll = NNL.Scroll.CreateFrame(log)
    scroll:SetPoint("TOPLEFT", log, "TOPLEFT", 12, -3)
    scroll:SetPoint("BOTTOMRIGHT", log, "BOTTOMRIGHT", -34, 10)
    local paper = CreateFrame("Frame", nil, scroll)
    scroll:SetScrollChild(paper)
    local entries = label(paper, "", 0)
    entries:SetPoint("TOPRIGHT", paper, "TOPRIGHT", -6, 0)
    entries:SetWordWrap(true)
    local function resizeLog()
        paper:SetWidth(math.max(1, scroll:GetWidth()))
        paper:SetHeight(math.max(1, entries:GetStringHeight()) + 8)
    end
    scroll:HookScript("OnSizeChanged", resizeLog)
    local newer = ns.CreateNGButton(panel, "Новее", 96, 25)
    newer:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 12, 63)
    local older = ns.CreateNGButton(panel, "Ранее", 96, 25)
    older:SetPoint("LEFT", newer, "RIGHT", 6, 0)
    local cursors, before

    local reasonLabel = ns.CreateNGLabel(panel, "Основание для ГМ")
    reasonLabel:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 12, 69)
    local reason = bind(edit(panel, "Reason", 240))
    reason:SetPoint("LEFT", reasonLabel, "RIGHT", 12, 0)
    reason:SetPoint("RIGHT", panel, "RIGHT", -12, 0)
    local note = ns.CreateNGLabel(panel, "")
    note:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 12, 9)
    note:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -265, 9)
    note:SetHeight(44)
    note:SetJustifyH("LEFT")
    note:SetWordWrap(true)
    local function lookupWarning(message)
        if current then
            note:SetText(message)
        else
            lookup:SetState("warning", lookupHelp, message)
        end
    end
    local save = ns.CreateNGButton(panel, "Сохранить", 110, 27)
    save:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -12, 16)
    local revoke = ns.CreateNGButton(panel, "Снять статус", 124, 27)
    revoke:SetPoint("RIGHT", save, "LEFT", -8, 0)
    local resend = ns.CreateNGButton(panel, "Повторить", 110, 27)
    resend:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -12, 16)

    local org
    local function canEdit()
        return row and current and not suspended and active ~= "history" and current.canEdit == true
            and (not pending or pending.quiet) and not retry
    end
    local function enabled()
        local locked = suspended or retry or review or (pending and not pending.quiet)
        local editAllowed = canEdit() and true or false
        for _, box in ipairs(controls) do box:SetEnabled(editAllowed) end
        org:SetEnabled(not locked and row ~= nil and active ~= "history")
        name:SetEnabled(not review)
        open:SetEnabled(not review and not retry and not (pending and pending.write))
        target:SetEnabled(not review and not retry and not (pending and pending.write))
        refresh:SetEnabled(current and (not locked or suspended and not pending) or false)
        save:SetEnabled(editAllowed)
        raise:SetEnabled(editAllowed)
        lower:SetEnabled(editAllowed)
        revoke:SetEnabled(editAllowed and (review ~= nil or (row.customTitle or "") ~= ""))
        resend:SetShown(not suspended and retry ~= nil)
        resend:SetEnabled(not pending)
        save:SetShown(current ~= nil and current.canEdit == true and not suspended and not retry and row ~= nil and active ~= "history")
        revoke:SetShown(current ~= nil and current.canEdit == true and not suspended and not retry and row ~= nil and (active == "standing" or review ~= nil))
        save:SetText(review and "Подтвердить" or "Сохранить")
        revoke:SetText(review and "Назад" or "Снять статус")
        older:SetEnabled(not pending and before ~= nil)
        newer:SetEnabled(not pending and cursors and #cursors > 1 or false)
        for key, button in pairs(buttons) do
            button:SetEnabled(not locked and current ~= nil and key ~= active and (row ~= nil or key == "history"))
        end
    end

    local function confirmDiscard(fn)
        if not dirty then return fn() end
        local stamp = generation
        ns.Confirm.Show({ text = "Отменить несохранённую правку?", onAccept = function()
            if stamp == generation and panel:IsVisible() and not retry and not review
                and not (pending and pending.write) then fn() end
        end })
    end
    local function cancelPending()
        if pending and R.Cancel then R.Cancel(pending.request.requestId) end
        pending = nil
    end
    local function resetLog()
        cursors, before = { 0 }, nil
        entries:SetText("")
    end

    local render, read, history, send
    org = ns.CreateNGButton(panel, "Организации", 360, 25)
    org:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -12, -46)
    local directory = ns.CreateNGSection(panel, nil)
    directory:SetAllPoints(body)
    directory:Hide()
    local search = edit(directory, "Search", 70, 235)
    label(directory, "Поиск", 16)
    search:SetPoint("TOPLEFT", directory, "TOPLEFT", 65, -10)
    NNL.Widgets.SetTooltip(search, "Поиск по всему каталогу", "Введите название организации или должность.")
    local function nav(text, width, x)
        local b = ns.CreateNGButton(directory, text, width, 25)
        b:SetPoint("TOPRIGHT", directory, "TOPRIGHT", x, -10)
        return b
    end
    local back, prev, nextPage, cancel = nav("К разделам",112,-251), nav("<",34,-133), nav(">",34,-94), nav("Закрыть",78,-10)
    local counter = label(directory, "", 16)
    counter:ClearAllPoints()
    counter:SetPoint("RIGHT",prev,"LEFT",-8,0)
    local trail = label(directory, "", 44)
    trail:SetPoint("RIGHT", directory, "RIGHT", -12, 0)
    local matches, items, branch, page, index, groups = {}, {}, "", 1, {}, {}
    local function fold(text)
        return (strlower or string.lower)(plain(text)):gsub("ё","е")
    end
    local function display()
        local pages = math.max(1, math.ceil(#matches / 7))
        page = math.max(1, math.min(page, pages))
        counter:SetText(page .. " / " .. pages)
        prev:SetEnabled(page > 1)
        nextPage:SetEnabled(page < pages)
        back:SetEnabled(branch ~= "" or search:GetText() ~= "")
        local parent = index[branch]
        trail:SetText(#matches == 0 and "Ничего не найдено. Измените запрос." or
            (search:GetText() ~= "" and "Поиск по организациям и ролям" or parent and plain(parent.orgName) or "Разделы  /  Поиск по организациям и ролям") .. "  /  " .. #matches)
        for i, pair in ipairs(items) do
            local item = matches[(page-1)*7+i]
            pair.item = item
            pair.pick:SetShown(item ~= nil)
            local children = item and groups[item.org]
            pair.open:SetShown(children ~= nil)
            if item then
                local root = index[item.parent]
                local caption = plain(item.orgName)
                if search:GetText() ~= "" and root then caption = caption .. "  /  " .. plain(root.orgName) end
                pair.pick:SetText((item == row and "[x] " or "") .. caption)
                if children then pair.open:SetText("Ветви (" .. #children .. ") >") end
            end
        end
    end
    local function filter(restorePage)
        local q = fold(trim(search:GetText()))
        matches, page = {}, type(restorePage) == 'number' and restorePage or 1
        for _, item in ipairs(current and current.rows or {}) do
            local hit = q == "" and (index[item.parent] and item.parent or "") == branch
            if q ~= "" then
                hit = fold(item.orgName):find(q,1,true)
                if not hit then
                    for _, roleInfo in ipairs(item.roles or {}) do
                        if fold(roleInfo.name):find(q,1,true) then hit=true; break end
                    end
                end
            end
            if hit then matches[#matches+1] = item end
        end
        display()
    end
    local function browse(id)
        branch = id
        search:SetText("")
        filter()
    end
    for i=1,7 do
        local pair = { pick=ns.CreateNGButton(directory,"",400,24), open=ns.CreateNGButton(directory,"",132,24) }
        items[i] = pair
        pair.open:SetPoint("TOPRIGHT",directory,"TOPRIGHT",-12,-65-(i-1)*27)
        pair.pick:SetPoint("TOPLEFT",directory,"TOPLEFT",12,-65-(i-1)*27)
        pair.pick:SetPoint("RIGHT",pair.open,"LEFT",-6,0)
        pair.open:SetScript("OnClick",function() browse(pair.item.org) end)
        pair.pick:SetScript("OnClick",function()
            local chosen = pair.item
            confirmDiscard(function()
                if current and index[chosen.org] == chosen then row=chosen; render(false) end
            end)
        end)
    end
    prev:SetScript("OnClick",function() page=page-1;display() end)
    nextPage:SetScript("OnClick",function() page=page+1;display() end)
    search:SetScript("OnTextChanged",filter)
    back:SetScript("OnClick",function() browse("") end)
    local function closeDirectory()
        directory:Hide()
        search:ClearFocus()
        body:SetShown(not suspended and current ~= nil)
        enabled()
    end
    cancel:SetScript("OnClick",closeDirectory)
    search:SetScript("OnEscapePressed",closeDirectory)
    org:SetScript("OnClick",function()
        if directory:IsShown() then return closeDirectory() end
        body:Hide()
        directory:Show()
        save:Hide(); revoke:Hide()
        browse("")
    end)

    local function snapshot()
        if not row then return "" end
        return string.format("%s   %s   %s", plain(row.title), plain(row.roleName),
            R.RatingName(row.rating or 0) .. (sources[row.source] and " (" .. sources[row.source] .. ")" or ""))
    end

    render = function(keep, browsing)
        if not browsing then directory:Hide() end
        if not keep and review then review = nil; resetLog() end
        local showingLog = active == "history" or review ~= nil
        lookup:SetShown(current == nil)
        refresh:SetShown(current ~= nil)
        for _, button in pairs(buttons) do button:SetShown(current ~= nil) end
        org:SetShown(not suspended and not showingLog and row ~= nil)
        for key, page in pairs(pages) do
            page:SetShown(showingLog and key == "history" or not showingLog and key == active and row ~= nil)
        end
        older:SetShown(active == "history"); newer:SetShown(active == "history")
        reasonLabel:SetShown(not suspended and not showingLog and row ~= nil)
        reason:SetShown(not suspended and not showingLog and row ~= nil)
        expiry:SetShown(not showingLog and expiryKey[active] ~= nil and row ~= nil)
        expiresLabel:SetShown(expiry:IsShown())
        body:SetShown(not browsing and not suspended and current ~= nil)
        heading:SetText(not suspended and current and (plain(current.name) .. "  /  " .. (current.canEdit and "Редактирование" or "Только просмотр") .. (current.ownAccount and " / Свой аккаунт" or "")) or "")
        summary:SetText(review and "Проверьте решение" or showingLog and "История решений по всем организациям" or snapshot())
        if review then
            detail:SetText("Основание видно только уполномоченным ГМам.")
        elseif showingLog then
            detail:SetText("Страница " .. #cursors)
        elseif row then
            local details = {
                standing = (audiences[row.scope] or "") .. (row.secret and "  /  Закрытая организация" or ""),
                member = (row.member and "В составе" or row.former and "Бывший участник" or "Вне состава"),
                knowledge = knowledge[row.knowledge or 0],
                mask = current.masked and "Сейчас репутация скрыта при осмотре" or "Сейчас действуют обычные правила узнавания",
                override = "Игровая оценка - " .. R.RatingName(row.game or 0)
                    .. "   /   Ручная - " .. R.RatingName(row.manual or 0),
            }
            detail:SetText(details[active] or "")
        else
            detail:SetText("")
        end
        local selectedRole, selectedScope = role.value, scope.value
        if not keep then
            selectedRole = row and row.role or ""
            selectedScope = row and row.customScope or 0
        end
        role.options = { { "", "Без прямого назначения" } }
        local validRole = selectedRole == ""
        for _, item in ipairs(row and row.roles or {}) do
            role.options[#role.options+1] = { item.id, plain(item.name) }
            if selectedRole == item.id then validRole = true end
        end
        selectValue(role, validRole and selectedRole or nil)
        scope.options = {}
        local maxScope = row and row.secret and 2 or 3
        for i = 0, maxScope do scope.options[#scope.options+1] = { i, audiences[i] } end
        selectValue(scope, selectedScope and selectedScope <= maxScope and selectedScope or nil)
        if not keep then
            generation = (generation or 0) + 1
            dirty, changed = false, false
            for _, box in ipairs({ title, story, reason, expiry }) do box:SetText(""); box:ClearFocus() end
            if row then
                title:SetText(row.customTitle or "")
                story:SetText(row.customStory or "")
            end
            selectValue(rating, row and row.manual or 0)
            selectValue(known, row and row.knowledge or 0)
            selectValue(mask, current and current.masked and 1 or 0)
        end
        if row and expiryKey[active] then
            expiresLabel:SetText("Дней от сегодня, 0 - бессрочно. Оставьте пустым, чтобы сохранить срок.\n"
                .. "Сейчас - " .. timestamp(existingDeadline(row, active, current)))
        else
            expiresLabel:SetText("")
        end
        org:SetText(row and ("Выбрать  /  " .. plain(row.orgName) .. "  >") or "Организации")
        enabled()
    end

    local function clear(message, level)
        cancelPending()
        current, row, active, trackTarget, retry, suspended = nil, nil, nil, nil, nil, nil
        resetLog()
        index, groups, matches = {}, {}, {}
        search:SetText("")
        filter()
        render(false)
        note:SetText("")
        lookup:SetState(level or (message and "warning" or "empty"), message or lookupHelp)
    end

    local function fail(job, code)
        local message = R.ErrorText(job.request.name and code == "invalid_target" and "not_found" or code)
        local transient = code == "timeout" or code == "unavailable" or code == "busy" or code == "rate_limit"
        if code == "forbidden" or code == "invalid_target" or code == "not_found" then
            clear(message, "error")
        elseif job.write and code == "conflict" then
            changed, dirty = true, true
            read({ targetGuid = current.targetGuid }, "Конфликт версий. Сверьте черновик с новым состоянием.")
        elseif job.write and transient then
            retry = job.request
            note:SetText("Нет подтверждения. Повторите тот же запрос.")
            if job.invalidated then read({ targetGuid = current.targetGuid }) else enabled() end
        elseif job.request.op == "case" and current and dirty and transient then
            -- A transport error cannot confirm access. Hide the case while a
            -- draft awaits the next permission check, never save it to disk.
            suspended, review = true, nil
            resetLog()
            render(true)
            note:SetText("Дело недоступно. Нажмите «Обновить», чтобы вернуть черновик.")
        elseif job.request.op == "case" or job.request.op == "history" then
            clear(message, "error")
        elseif job.invalidated then
            read({ targetGuid = current.targetGuid }, message)
        else
            note:SetText(message)
            enabled()
        end
    end

    send = function(request, write, message, quiet)
        cancelPending()
        request.requestId = request.requestId or R.RequestId()
        local job = { request = request, write = write, message = message, quiet = quiet }
        pending = job
        if write then
            retry = nil
            note:SetText("Сохранение...")
        end
        enabled()
        if not R.Send("Request", request) then
            pending = nil
            return fail(job, "unavailable")
        end
        C_Timer.After(15, function()
            if pending ~= job then return end
            cancelPending()
            fail(job, "timeout")
        end)
    end
    read = function(request, message)
        request.op = "case"
        send(request, false, message, not message)
    end
    history = function(quiet)
        local cursor = cursors[#cursors]
        if not quiet then
            before = nil
            entries:SetText("Загрузка...")
            render(false)
        end
        send({ op = "history", targetGuid = current.targetGuid, before = cursor > 0 and cursor or nil }, false, nil, quiet)
    end

    R.On("Invalidate", function(op)
        if not current or not panel:IsVisible() then return end
        if op ~= (active == "history" and "history" or "case") then return end
        if pending and pending.write then
            -- An acknowledged change already causes a fresh read. Keep its
            -- request ID intact if the reload arrives before the receipt.
            pending.invalidated = true
        elseif op == "history" then
            history(true)
        else
            read({ targetGuid = current.targetGuid }, pending and pending.message)
        end
    end)

    R.On("Result", function(answer)
        local job = pending
        if not job or not panel:IsVisible() or type(answer) ~= "table"
            or answer.requestId ~= job.request.requestId or answer.op ~= job.request.op then return end
        pending = nil
        if trackTarget and trackTarget ~= R.TargetGuid("target") then return clear("Цель изменилась.") end
        if answer.ok ~= true then return fail(job, answer.code) end
        if job.request.targetGuid and (answer.targetGuid or not job.write) and answer.targetGuid ~= job.request.targetGuid then
            return clear("Данные другого персонажа отклонены.")
        end
        if job.write then
            dirty, changed = false, false
            note:SetText("Решение принято. Обновление...")
            read({ targetGuid = current.targetGuid }, "Решение сохранено.")
        elseif answer.op == "history" then
            local rows = answer.rows or {}
            entries:SetText(historyText(rows))
            before = #rows == 20 and rows[#rows].revision or nil
            resizeLog()
            if not job.quiet then scroll:SetVerticalScroll(0) end
            note:SetText("")
            enabled()
        else
            if type(answer.targetGuid) ~= "string" or not answer.targetGuid:match("^[1-9]%d*$") or type(answer.revision) ~= "number"
                or type(answer.catalogRevision) ~= "number" then return clear("Неполный ответ сервера.") end
            local browsing = directory:IsShown() and current and current.targetGuid == answer.targetGuid
                and current.catalogRevision == answer.catalogRevision and not suspended
            local previous = row and row.org
            local wasSuspended = suspended
            suspended = nil
            local keep = dirty and current and current.targetGuid == answer.targetGuid and answer.canEdit == true
            local updated = keep and (current.revision ~= answer.revision or current.catalogRevision ~= answer.catalogRevision)
            -- Only a new lookup owns the search field. Polls must preserve typing.
            if not current then name:SetText(plain(answer.name)) end
            current, row = answer, nil
            current.rows = current.rows or {}
            index, groups = {}, {}
            for _, item in ipairs(current.rows) do
                index[item.org] = item
                if item.parent and item.parent ~= "" then
                    groups[item.parent] = groups[item.parent] or {}
                    table.insert(groups[item.parent], item)
                end
                if item.org == previous then row = item end
            end
            local lostOrg = previous and not row
            if not row then keep = false; row = current.rows[1] end
            if not keep then retry = nil end
            active = active or "standing"
            if updated and review then review = nil; resetLog() end
            changed = changed or updated
            render(keep, browsing and not lostOrg and row ~= nil)
            if browsing and not lostOrg and row then
                body:Hide()
                directory:Show()
                save:Hide(); revoke:Hide()
                filter(page)
            end
            if lostOrg then note:SetText("Организация недоступна. Предыдущие данные очищены.")
            elseif not row then note:SetText("Нет доступных организаций.")
            elseif not answer.canEdit then note:SetText("Только просмотр. Для изменений нужно право 3091.")
            elseif retry then note:SetText("Нет подтверждения. Повторите тот же запрос.")
            elseif changed then note:SetText("Дело изменилось. Проверьте черновик перед подтверждением.")
            elseif wasSuspended and keep then note:SetText("Черновик восстановлен. Проверьте данные.")
            elseif job.message then note:SetText(job.message) end
        end
    end)

    local function openCase(request)
        confirmDiscard(function()
            if request.targetGuid and R.TargetGuid("target") ~= request.targetGuid then
                return lookupWarning("Цель изменилась. Выберите её ещё раз.")
            end
            clear("Загрузка...", "loading")
            trackTarget = request.targetGuid
            read(request, "Дело открыто.")
        end)
    end
    local function openByName()
        if review or retry or (pending and pending.write) then return end
        local query = trim(name:GetText())
        if query == "" or query:find("[|%c]") then return lookupWarning("Введите имя персонажа.") end
        local nick, realm = query:match("^([^-]+)%-(.+)$")
        if realm then
            local function key(value) return strlower((value or ""):gsub("[%s%-]", "")) end
            if key(realm) == "" or (key(realm) ~= key(GetRealmName()) and key(realm) ~= key(GetNormalizedRealmName())) then
                return lookupWarning("Укажите персонажа этого игрового мира.")
            end
            query = nick
        end
        name:ClearFocus()
        openCase({ name = query })
    end
    open:SetScript("OnClick", openByName)
    name:SetScript("OnEnterPressed", openByName)
    target:SetScript("OnClick", function()
        local guid = R.TargetGuid("target")
        if not guid then return lookupWarning("Цель не выбрана. Выберите игрока.") end
        openCase({ targetGuid = guid })
    end)
    refresh:SetScript("OnClick", function()
        if active == "history" then resetLog(); return history() end
        read({ targetGuid = current.targetGuid }, "Данные обновлены.")
    end)
    older:SetScript("OnClick", function()
        if before then cursors[#cursors+1] = before; history() end
    end)
    newer:SetScript("OnClick", function()
        if #cursors > 1 then table.remove(cursors); history() end
    end)
    for _, t in ipairs(tabs) do
        local key = t[1]
        buttons[key]:SetScript("OnClick", function()
            confirmDiscard(function()
                local reread = active == "history"
                active = key
                resetLog()
                if active == "history" then return history() end
                if reread then return read({ targetGuid = current.targetGuid }, "Данные обновлены.") end
                render(false)
                if current.canEdit then note:SetText("") end
            end)
        end)
    end

    local function saveAction(op, delta)
        if not canEdit() then return end
        if trim(name:GetText()) ~= plain(current.name) then
            return note:SetText("Имя изменилось. Нажмите Открыть и проверьте персонажа.")
        end
        local why = trim(reason:GetText())
        if why == "" then return note:SetText("Укажите основание решения.") end
        if why:find("[|%c]") then return note:SetText("Уберите разметку и переносы строк из основания.") end
        local req = {
            op = op, targetGuid = current.targetGuid, org = row.org, revision = current.revision,
            catalogRevision = current.catalogRevision, reason = why,
        }
        local preview = { actions[op] .. "?", plain(current.name) .. " - " .. plain(row.orgName) }
        if current.ownAccount then preview[#preview+1] = "Вы меняете репутацию своего аккаунта." end
        if changed then preview[#preview+1] = "Новая версия " .. current.revision .. ". Проверьте изменения." end
        if op == "standing" then
            req.title, req.story, req.scope = trim(title:GetText()), trim(story:GetText()), scope.value
            if req.title == "" then return note:SetText("Введите статус для осмотра.") end
            if not req.scope then return note:SetText("Выберите допустимую аудиторию.") end
            if req.title:find("[|%c]") or req.story:find("[|%c]") then
                return note:SetText("Уберите разметку и переносы строк из статуса и описания.")
            end
            preview[#preview+1] = "Сейчас - " .. plain(row.title) .. ", " .. audiences[row.scope or 0]
            preview[#preview+1] = plain(row.story)
            preview[#preview+1] = "После - " .. plain(req.title) .. ", " .. audiences[req.scope]
            preview[#preview+1] = plain(req.story)
            if req.scope > (row.scope or 0) then
                preview[#preview+1] = "|cffffd274Статус станет доступен более широкой аудитории.|r"
            end
        elseif op == "member" then
            req.role = role.value
            if not req.role then return note:SetText("Выберите действующую роль или снимите назначение.") end
            if req.role == row.role then return note:SetText("Выберите другую роль.") end
            preview[#preview+1] = "Сейчас - " .. plain(row.roleName)
            for _, item in ipairs(role.options) do
                if req.role == item[1] then preview[#preview+1] = "После - " .. item[2] end
            end
            if (row.role or "") ~= "" and (row.customTitle or "") ~= "" then
                preview[#preview+1] = "Статус, связанный с прежним назначением, будет снят."
            end
        elseif op == "knowledge" then
            req.knowledge = known.value
            preview[#preview+1] = "Сейчас - " .. knowledge[row.knowledge or 0]
            preview[#preview+1] = "После - " .. knowledge[req.knowledge]
        elseif op == "mask" then
            req.masked = mask.value
            preview[#preview+1] = "|cffffd274Решение касается всех организаций персонажа.|r"
            preview[#preview+1] = current.masked and "Сейчас репутация скрыта." or "Сейчас узнавание разрешено."
            preview[#preview+1] = masking[req.masked]
        elseif op == "override" then
            req.rating = rating.value
            preview[#preview+1] = "Сейчас - " .. R.RatingName(row.manual or 0)
            preview[#preview+1] = ratings[req.rating]
        elseif op == "event" then
            req.delta = delta
            preview[#preview+1] = "Игровая оценка - " .. R.RatingName(row.game or 0)
            preview[#preview+1] = delta == 1 and "Повысить игровую оценку на ступень" or "Понизить игровую оценку на ступень"
            if (row.manual or 0) > 0 then
                preview[#preview+1] = "Останется в силе ручная оценка - " .. R.RatingName(row.manual)
            end
            if rating.value ~= (row.manual or 0) or trim(expiry:GetText()) ~= "" then
                preview[#preview+1] = "Черновик ручной оценки и срока будет сброшен."
            end
        elseif op == "revoke" then
            preview[#preview+1] = plain(row.customTitle)
        end
        if expiryKey[op] then
            local days = trim(expiry:GetText())
            if days ~= "" and (not days:match("^%d+$") or tonumber(days) > 3650) then
                return note:SetText("Укажите целое число дней от 0 до 3650.")
            end
            req.expires = days == "" and existingDeadline(row, op, current)
                or days:match("^0+$") and 0 or GetServerTime() + tonumber(days)*86400
            if req.rating == 0 or req.knowledge == 0 or req.masked == 0 then req.expires = 0 end
            if req.expires > 0 and req.expires <= GetServerTime() then
                return note:SetText("Срок истёк. Укажите число дней или 0.")
            end
            preview[#preview+1] = timestamp(req.expires)
        end
        preview[#preview+1] = "Основание - " .. plain(why)
        -- Keep the private reason and title in this window. A queued global
        -- popup would outlive the selected target or a loss of staff access.
        review = req
        entries:SetText(table.concat(preview, "\n"))
        render(true)
        resizeLog()
        scroll:SetVerticalScroll(0)
        note:SetText("")
    end
    local function back()
        review = nil
        resetLog()
        render(true)
    end
    save:SetScript("OnClick", function()
        if not review then return saveAction(active) end
        if not panel:IsVisible() or not canEdit() then return end
        if trackTarget and trackTarget ~= R.TargetGuid("target") then return clear("Цель изменилась.") end
        local req = review
        back()
        if req.revision ~= current.revision or req.catalogRevision ~= current.catalogRevision then
            return note:SetText("Дело изменилось. Сверьте черновик и подтвердите снова.")
        end
        send(req, true)
    end)
    revoke:SetScript("OnClick", function()
        if review then return back() end
        saveAction("revoke")
    end)
    raise:SetScript("OnClick", function() saveAction("event", 1) end)
    lower:SetScript("OnClick", function() saveAction("event", -1) end)
    resend:SetScript("OnClick", function() if retry and not pending and not suspended then send(retry, true) end end)

    panel:RegisterEvent("PLAYER_TARGET_CHANGED")
    panel:RegisterEvent("PLAYER_LEAVING_WORLD")
    panel:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_LEAVING_WORLD" then
            name:SetText("")
            return clear()
        end
        if trackTarget and trackTarget ~= R.TargetGuid("target") then clear("Цель изменилась.") end
    end)
    local refreshToken
    local function schedule(token)
        C_Timer.After(9, function()
            if token ~= refreshToken or not panel:IsVisible() then return end
            if current and not pending then
                if active == "history" then history(true) else read({ targetGuid = current.targetGuid }) end
            end
            schedule(token)
        end)
    end
    panel:SetScript("OnShow", function()
        clear()
        refreshToken = {}
        schedule(refreshToken)
    end)
    panel:SetScript("OnHide", function()
        refreshToken = nil
        clear()
        name:SetText("")
    end)
    return panel
end

ns.RegisterModule({
    id = "reputation", title = "Репутация", init = init, tooltip = "Ролевой статус, знания и история решений",
    order = 530, group = "combat", groupOrder = 45, groupLabel = "Боёвка и RP",
    icon = "Interface/AddOns/NobleNext/Assets/Icons/Rulebook", slash = "/nngmrep",
})
ns.RegisterSlashCommand("NNGMREP", function() ns.ShowModule("reputation") end, "nngmrep")
