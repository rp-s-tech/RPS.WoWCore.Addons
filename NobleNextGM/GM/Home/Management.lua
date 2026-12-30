local _, ns = ...
local NNL = LibStub("NobleNextLib-1.0")
local Widgets = NNL.Widgets

local function label(parent, text, x, y, width)
    local line = ns.CreateNGLabel(parent, text)
    line:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
    line:SetJustifyH("LEFT")
    if width then
        line:SetWidth(width)
    else
        line:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -10, -y)
    end
    line:SetWordWrap(true)
    return line
end

local function button(parent, text, x, y, width, onClick, variant)
    local b = ns.CreateNGButton(parent, text, width, 25, { variant = variant })
    b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
    b:SetScript("OnClick", onClick)
    return b
end

local function edit(parent, name, x, y, width, max)
    local box = ns.CreateNGEditBox(parent, "PropertyAdmin" .. name, width, 24)
    box:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
    box:SetMaxLetters(max)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    return box
end

-- Preserve the exact decimal string even for spawns beyond Lua's integer precision.
local function id(value)
    local checked = ns.Util.SpawnId(value)
    return checked and tostring(checked)
end

local function value(box)
    return ns.Util.Trim(box:GetText())
end

local function choice(parent, options, x, y, width, changed)
    local box = Widgets.CreateDropdown(parent, { width = width })
    box:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
    box:SetupMenu(function(_, menu)
        for _, item in ipairs(options) do
            local code = item[1]
            menu:CreateRadio(item[2], function() return code == box.value end, function()
                if box.value ~= code then
                    box.value = code
                    if changed then changed(code) end
                end
            end)
        end
    end)
    function box:SelectValue(code)
        self.value = code
        for _, item in ipairs(options) do
            if item[1] == code then self:SetDefaultText(item[2]) end
        end
        self:GenerateMenu()
    end
    box:SelectValue(options[1][1])
    return box
end

local function fromSelection(kind, box, message)
    local context = ns.SelectionContext
    local get = context and (kind == 1 and context.GetGo or context.GetNpc)
    local row = get and get()
    local spawn = row and id(row.guid)
    if not spawn then
        message:SetText(kind == 1 and "Выберите объект в редакторе или введите GUID спавна."
            or "Выберите НИП в списке существ или введите GUID спавна.")
        return
    end
    box:SetText(spawn)
    message:SetText("Вставлен GUID спавна " .. spawn .. ". Проверьте его перед сохранением.")
end

local sourceNames = { "Объект", "НИП" }
local stateNames = { [0] = "Закрыто", "Общий зал", "Продаётся", "Куплено", "На хранении" }
local contracts = { [0] = "С содержанием", "Квартира", "Стартовая" }
local sources = { { 1, sourceNames[1] }, { 2, sourceNames[2] } }
local flags = {
    { 1, "Войти", "Пропускать гостей по действующим правам дома." },
    { 2, "Осмотреть", "Показывать помещение покупателю до сделки." },
    { 4, "Купить", "Позволить оформить покупку у этого входа." },
    { 8, "Продлить", "Принимать оплату продления у владельца." },
    { 16, "Выкупить", "Владелец сможет вернуть дом серверу." },
}
local terms = {
    { "price", "Цена", 0, 1000000000, 0 },
    { "rent", "Продление", 0, 1000000000, 0 },
    { "refund", "Выкуп", 0, 1000000000, 0 },
    { "days", "Срок, дней", 1, 365, 14 },
    { "maxDays", "Предоплата, дней", 1, 3650, 28 },
    { "graceDays", "Льгота, дней", 0, 365, 7 },
}

local function numberField(box, title, minimum, maximum, message)
    local s = value(box)
    local n = s:match("^%d+$") and ns.Util.Integer(s, minimum, maximum)
    if not n then
        message:SetText(("%s - введите целое число от %d до %d."):format(title, minimum, maximum))
        box:SetFocus()
    end
    return n
end

local function init(parent)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetAllPoints(parent)
    panel:Hide()
    local P = ns.Properties
    if not P then
        label(panel, "Обновите основной модуль NobleNext для управления домами.", 12, 14)
        return panel
    end

    local selected, pending, review, page, more, canFinance, interiors
    local tabs, pages, rows = {}, {}, {}
    local message = label(panel, "", 12, 0)
    message:ClearAllPoints()
    message:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 12, 8)
    message:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -12, 8)
    message:SetHeight(34)

    local function show(which)
        for key, frame in pairs(pages) do
            frame:SetShown(which == key)
            ns.SetNGTabSelected(tabs[key], which == key)
        end
    end
    local function tab(key, caption, x)
        local body = ns.CreateNGSection(panel, nil)
        body:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -42)
        body:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -8, 48)
        pages[key] = body
        local b = ns.CreateNGTab(panel, caption, key, function()
            if pending or review then return end
            if key ~= "list" and not selected then
                return message:SetText("Выберите помещение в списке или создайте его из готового дома.")
            end
            if key == "route" and selected.unitId == "0" then
                return message:SetText("Сначала сохраните закрытое помещение.")
            end
            if key == "list" and selected and selected.unitId ~= "0" then
                message:SetText("Нажмите «Найти», чтобы обновить версии помещений после изменений.")
            end
            show(key)
        end)
        b:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -10)
        tabs[key] = b
        return body
    end
    local list = tab("list", "Помещения", 10)
    local route = tab("route", "Вход", 126)
    local offer = tab("offer", "Условия", 212)

    local function send(op, args)
        if pending or review or not panel:IsVisible() then return end
        pending = P.Send(op, args, "staff")
        if not pending then return message:SetText("Запрос не отправлен. Проверьте соединение и повторите.") end
        message:SetText(op == "staff" and "Получаем список помещений..." or "Ожидаем подтверждения сервера...")
    end

    local function confirm(text, action, args)
        if pending or review then return end
        review = args
        ns.Confirm.Show({
            text = text, acceptLabel = "Подтвердить",
            onCancel = function() if review == args then review = nil end end,
            onAccept = function()
                if review ~= args or not panel:IsVisible() then return end
                review = nil
                send(action, args)
            end,
        })
    end

    local search = edit(list, "Search", 168, 12, 159, 20)
    local pick
    local filter = choice(list, { { 0, "ID помещения" }, sources[1], sources[2] }, 8, 10, 150,
        function(kind)
            pick:SetEnabled(kind ~= 0)
            search:SetText("")
        end)
    pick = button(list, "Из выбора", 334, 12, 88, function() fromSelection(filter.value, search, message) end)
    pick:SetEnabled(false)
    Widgets.SetTooltip(search, "Поиск", "ID помещения или GUID спавна. Оставьте поле пустым для полного списка.")
    local function query(n)
        local key = value(search)
        if key ~= "" and not id(key) then
            return message:SetText("Укажите положительный ID без пробелов или очистите поле поиска.")
        end
        local kind = key ~= "" and filter.value or 0
        send("staff", { page = n, unitId = kind == 0 and id(key) or "0",
            kind = kind, spawn = kind ~= 0 and key or "0" })
    end
    button(list, "Найти", 430, 12, 68, function() query(1) end)
    button(list, "Все", 506, 12, 52, function()
        if pending or review then return end
        search:SetText("")
        query(1)
    end)
    search:SetScript("OnEnterPressed", function(self) self:ClearFocus(); query(1) end)

    local scroll = CreateFrame("ScrollFrame", nil, list, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", list, "TOPLEFT", 10, -48)
    scroll:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -32, 46)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(520, 1)
    scroll:SetScrollChild(child)
    scroll:HookScript("OnSizeChanged", function(_, width) child:SetWidth(math.max(1, width)) end)
    local prev = ns.CreateNGButton(list, "Назад", 80, 24)
    prev:SetPoint("BOTTOMLEFT", list, "BOTTOMLEFT", 12, 10)
    prev:SetScript("OnClick", function() if page and page > 1 then query(page - 1) end end)
    local nextPage = ns.CreateNGButton(list, "Далее", 80, 24)
    nextPage:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -12, 10)
    nextPage:SetScript("OnClick", function() if more then query(page + 1) end end)
    local counter = ns.CreateNGLabel(list, "")
    counter:SetPoint("BOTTOM", list, "BOTTOM", 0, 15)

    local routeTitle = label(route, "", 14, 14)
    routeTitle:SetWordWrap(false)
    local routeDetails = label(route, "", 14, 37)
    label(route, "Вход", 14, 70, 154)
    label(route, "GUID спавна", 186, 70, 172)
    label(route, "Порядок", 464, 70, 92)
    local spawn = edit(route, "Spawn", 184, 90, 169, 20)
    local source = choice(route, sources, 10, 88, 161, function() spawn:SetText("") end)
    local use = button(route, "Из выбора", 360, 90, 91, function()
        fromSelection(source.value, spawn, message)
    end)
    Widgets.SetTooltip(use, "Подставить GUID", "Используется выбор из редактора объектов или списка существ NobleNext.")
    local sort = edit(route, "Sort", 463, 90, 84, 5)
    Widgets.SetTooltip(sort, "Позиция в меню", "Меньшие числа поднимают помещение выше в меню входа.")
    label(route, "Что можно сделать у этого входа", 14, 137)
    local checks = {}
    for i, flag in ipairs(flags) do
        local check = CreateFrame("CheckButton", nil, route, "UICheckButtonTemplate")
        check:SetSize(25, 25)
        check:SetPoint("TOPLEFT", route, "TOPLEFT", 10 + (i - 1) * 107, -158)
        local text = check:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetPoint("LEFT", check, "RIGHT", 0, 0)
        text:SetText(flag[2])
        Widgets.SetTooltip(check, flag[2], flag[3])
        checks[i] = check
    end
    local function setActions(mask)
        for i, flag in ipairs(flags) do checks[i]:SetChecked(math.floor(mask / flag[1]) % 2 == 1) end
    end
    label(route, "Быстрый выбор", 14, 205, 124)
    button(route, "Дверь", 138, 200, 92, function() setActions(1) end)
    button(route, "Распорядитель", 240, 200, 142, function() setActions(4 + 8 + 16) end)
    button(route, "Все действия", 392, 200, 136, function() setActions(31) end)
    local routeHint = label(route, "", 14, 241)
    local function supported(row)
        if not row or not stateNames[tonumber(row.status)] or not contracts[tonumber(row.contract or "0")] then return false end
        return interiors or row.unitId == "0" or ((row.contract or "0") == "0" and row.unitId == row.templateId)
    end
    local function routeAction(remove)
        if not supported(selected) or pending or review then return end
        local key = id(value(spawn))
        if not key then return message:SetText("Введите GUID постоянного спавна.") end
        local args = { unitId = selected.unitId, revision = selected.revision, kind = source.value, spawn = key }
        local target = ("%s %s - #%s %s"):format(sourceNames[args.kind], key, args.unitId, P.DisplayText(selected.name))
        if remove then
            if key ~= selected.spawn or args.kind ~= tonumber(selected.kind) then
                return message:SetText("Для отвязки выберите сохранённый вход заново в списке.")
            end
            return confirm(target .. "\nОтвязать этот вход? Помещение и вещи сохранятся.", "unbind", args)
        end
        args.sort = numberField(sort, "Порядок", 0, 65535, message)
        if not args.sort then return end
        args.flags = 0
        local actions = {}
        for i, flag in ipairs(flags) do
            if checks[i]:GetChecked() then
                args.flags = args.flags + flag[1]
                actions[#actions + 1] = flag[2]
            end
        end
        if args.flags == 0 then return message:SetText("Выберите хотя бы одно действие у входа.") end
        confirm(target .. "\n" .. table.concat(actions, ", ") .. ". Порядок " .. args.sort ..
            ".\nСохранить действия у этого входа?", "bind", args)
    end
    local saveRoute = button(route, "Сохранить", 14, 298, 117, function() routeAction(false) end)
    local unbind = button(route, "Отвязать", 144, 298, 112, function() routeAction(true) end, "danger")
    button(route, "К списку", 268, 298, 106, function()
        if not pending and not review then show("list") end
    end)
    local access = button(route, "Ключи", 388, 298, 106, function()
        if not supported(selected) or selected.status ~= "1" or pending or review then return end
        P.Close()
        if not P.Send("access", { unitId = selected.unitId }) then
            message:SetText("Не удалось открыть список ключей. Повторите после завершения запроса.")
        end
    end)
    Widgets.SetTooltip(access, "Ключи общего зала", "Управление публичным входом и личными ключами общего зала.")

    local offerTitle = label(offer, "", 14, 14)
    offerTitle:SetWordWrap(false)
    label(offer, "Название адреса", 14, 38, 220)
    label(offer, "ID дома-образца", 251, 38, 138)
    label(offer, "Режим", 400, 38, 153)
    local name = edit(offer, "Name", 12, 55, 225, 64)
    local template = edit(offer, "Template", 249, 55, 135, 20)
    local occupied = label(offer, "Куплено", 400, 61, 147)
    local updateOffer
    local function onChoice() updateOffer() end
    local mode = choice(offer, { { 0, stateNames[0] }, { 1, stateNames[1] }, { 2, stateNames[2] } }, 396, 53, 157, onChoice)
    local contract = choice(offer, { { 0, contracts[0] }, { 1, contracts[1] }, { 2, contracts[2] } }, 8, 84, 175, onChoice)
    local description = label(offer, "", 191, 86)
    local fields, labels = {}, {}
    for i, term in ipairs(terms) do
        local x = 14 + (i - 1) % 3 * 184
        local y = i <= 3 and 126 or 177
        labels[term[1]] = label(offer, term[2], x, y, 172)
        fields[term[1]] = edit(offer, term[1], x - 2, y + 18, 163, 10)
        Widgets.SetTooltip(fields[term[1]], term[2], ("Целое число от %d до %d."):format(term[3], term[4]))
    end
    local guidance = label(offer, "", 14, 232)
    local function editable()
        return supported(selected) and canFinance and selected.status ~= "3" and selected.status ~= "4"
    end
    local function contractCode()
        return mode.value == 1 and 0 or contract.value
    end
    updateOffer = function()
        if not selected then return end
        local code = contractCode()
        local public = mode.value == 1
        contract:SetShown(not public)
        contract:SetEnabled(editable() and interiors)
        if public then
            description:SetText("Общий зал без оплаты. Ключи доступны во вкладке «Вход».")
        elseif code == 2 then
            description:SetText("Бесплатная квартира. Одна на учётную запись Battle.net.")
        elseif code == 1 then
            description:SetText("Разовая оплата. Квартира бессрочная, без продления и выкупа.")
        else
            description:SetText("Суммы в жетонах. При выкупе удерживается хотя бы одна ставка продления.")
        end
        for key, field in pairs(fields) do
            local visible = not public and (code == 0 or (code == 1 and key == "price"))
            labels[key]:SetShown(visible)
            field:SetShown(visible)
        end
        if selected.unitId == "0" then
            guidance:SetText("Выйдите из дома-образца из /nnhome list. Для 5001 поставьте WMO до выхода. Сохраните закрытый адрес, затем назначьте вход.")
        elseif not supported(selected) then
            guidance:SetText("Изменения этого адреса недоступны. Проверьте настройки интерьеров и версию аддона.")
        elseif selected.status == "4" then
            guidance:SetText("У квартиры сохраняется владелец. Назначьте хотя бы один вход для восстановления.")
        elseif selected.status == "3" then
            guidance:SetText("У помещения есть владелец. Менять условия действующего договора нельзя.")
        elseif not canFinance then
            guidance:SetText("Для изменения режима и условий нужны права на финансы домов.")
        elseif public then
            guidance:SetText("Перед открытием назначьте хотя бы один вход.")
        elseif code == 0 then
            guidance:SetText("Для продажи нужны вход, покупка, продление и выкуп. Их можно назначить разным объектам и НИП.")
        else
            guidance:SetText("Для выдачи квартиры нужны вход и покупка. Их можно назначить разным объектам и НИП.")
        end
    end
    local publish = button(offer, "Сохранить", 14, 289, 119, function()
        if pending or review or not editable() then return end
        local title = value(name)
        if title == "" or #title > 128 or title:find("[|%c]") then
            return message:SetText("Укажите название до 64 букв без разметки и управляющих символов.")
        end
        local args = { unitId = selected.unitId, revision = selected.revision, name = title,
            templateId = id(value(template)), status = mode.value, contract = contractCode() }
        if not args.templateId then return message:SetText("Введите ID готового дома из /nnhome list.") end
        for _, term in ipairs(terms) do
            local key = term[1]
            if args.status == 1 then
                args[key] = (selected.contract or "0") == "0" and tonumber(selected[key]) or term[5]
            elseif args.contract ~= 0 and not (args.contract == 1 and key == "price") then
                args[key] = 0
            else
                args[key] = numberField(fields[key], term[2], term[3], term[4], message)
                if not args[key] then return end
            end
        end
        if args.contract == 1 and args.price == 0 then
            return message:SetText("Укажите положительную цену квартиры.")
        elseif args.contract == 0 then
            if args.status == 2 and (args.price < 1 or args.rent < 1) then
                return message:SetText("Для продажи укажите положительные цену и продление.")
            end
            if args.refund > args.price then return message:SetText("Выкуп не может быть выше цены покупки.") end
            if args.status == 2 and args.price - args.refund < args.rent then
                return message:SetText("Цена за вычетом выкупа должна покрывать хотя бы одно продление.")
            end
            if args.graceDays >= args.days then return message:SetText("Льгота должна быть короче срока.") end
            if args.maxDays <= args.days then return message:SetText("Предел предоплаты должен превышать срок.") end
        end
        local text = ("%s - %s. Образец %s."):format(title, stateNames[args.status], args.templateId)
        if selected.unitId == "0" then
            text = text .. "\nСоздать новый адрес? Для публикации потребуется настроить вход."
        else
            text = text .. "\nУсловия изменятся у всех входов адреса #" .. args.unitId .. "."
        end
        if args.contract == 2 then
            text = text .. "\nСтартовая квартира бесплатно. Одна на Battle.net."
        elseif args.contract == 1 then
            text = text .. ("\nРазовая покупка за %d жет. Без продления и выкупа."):format(args.price)
        elseif args.status == 2 then
            text = text .. ("\nЦена %d за %d дн., продление %d, выкуп %d."):format(args.price, args.days, args.rent, args.refund)
        end
        if selected.status == "1" and args.status ~= 1 then
            text = text .. "\nДействующие ключи и правила доступа будут сброшены."
        end
        confirm(text, "publish", args)
    end)
    local toRoute = button(offer, "Настроить вход", 146, 289, 151, function()
        if not pending and not review then show("route") end
    end)
    button(offer, "К списку", 309, 289, 102, function()
        if not pending and not review then show("list") end
    end)

    local duplicate
    local function fill(row)
        if pending or review then return end
        selected = row
        local draft = row.unitId == "0"
        local owned = row.status == "3" or row.status == "4"
        local mayEdit = editable()
        local kind = tonumber(row.kind)
        local state = stateNames[tonumber(row.status)] or "Недоступно"
        local title = draft and "Создание помещения" or
            ("#%s   %s   -   %s   -   карта %s"):format(row.unitId, P.DisplayText(row.name), state, row.mapId)
        routeTitle:SetText(title)
        offerTitle:SetText(title)
        routeDetails:SetText(sourceNames[kind] and
            ("%s %s   -   шаблон %s   -   карта %s"):format(sourceNames[kind], row.spawn, row.entry, row.map)
            or "Настройте первый вход у двери, портала или распорядителя.")
        source:SelectValue(sourceNames[kind] and kind or 1)
        spawn:SetText(sourceNames[kind] and row.spawn or "")
        sort:SetText(row.sort or "0")
        setActions(sourceNames[kind] and tonumber(row.flags) or 1)
        local canRoute = supported(row) and not draft
        saveRoute:SetEnabled(canRoute)
        unbind:SetEnabled(canRoute and sourceNames[kind] ~= nil)
        access:SetShown(canRoute and row.status == "1")
        if not canRoute then
            routeHint:SetText("Изменение входов отключено. Проверьте настройки интерьеров и версию аддона.")
        elseif row.status == "4" then
            routeHint:SetText("У квартиры сохраняется владелец. Оставьте хотя бы один вход для восстановления.")
        else
            routeHint:SetText("Подойдите к объекту или НИП на 20 м. Для дополнительного входа укажите новый GUID и нажмите «Сохранить». Остальные входы сохранятся.")
        end
        name:SetText(P.DisplayText(row.name or ""))
        template:SetText(row.templateId or "")
        template:SetEnabled(draft and mayEdit)
        contract:SelectValue(tonumber(row.contract) or 0)
        mode:SelectValue(owned and 0 or tonumber(row.status))
        mode:SetShown(not owned)
        occupied:SetText(state)
        occupied:SetShown(owned)
        mode:SetEnabled(mayEdit and not draft)
        name:SetEnabled(mayEdit)
        publish:SetEnabled(mayEdit)
        toRoute:SetEnabled(not draft)
        duplicate:SetShown(interiors and canFinance and not draft)
        for _, term in ipairs(terms) do
            local field = fields[term[1]]
            local raw = row[term[1]]
            if contract.value ~= 0 and term[1] ~= "price" then raw = nil end
            field:SetText(raw or tostring(term[5]))
            field:SetEnabled(mayEdit)
        end
        updateOffer()
        message:SetText("")
        show(draft and "offer" or "route")
    end

    duplicate = button(offer, "Ещё адрес", 421, 289, 125, function()
        if not interiors or not canFinance or not selected or pending or review then return end
        fill({ unitId = "0", revision = "0", status = "0", templateId = selected.templateId })
        message:SetText("Введите новое название. Входы, права, договор и вещи владельца не копируются.")
        name:SetFocus()
    end)
    Widgets.SetTooltip(duplicate, "Ещё адрес", "Использовать тот же образец для отдельного помещения с уникальным названием.")
    local create = ns.CreateNGButton(panel, "Новое помещение", 157, 26)
    create:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -10, -10)
    create:SetScript("OnClick", function()
        if canFinance then fill({ unitId = "0", revision = "0", status = "0" }) end
    end)

    local function render(data)
        local entries = data.rows or {}
        canFinance = data.canFinance == "1"
        interiors = data.interiors == "1"
        create:SetEnabled(canFinance)
        page, more = tonumber(data.page) or 1, data.hasMore == "1"
        prev:SetEnabled(page > 1)
        nextPage:SetEnabled(more)
        counter:SetText(("Страница %d   -   строк %d"):format(page, #entries))
        for _, r in ipairs(rows) do r:Hide() end
        for i, row in ipairs(entries) do
            local b = rows[i]
            if not b then
                b = ns.CreateNGButton(child, "", 510, 38)
                b:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -(i - 1) * 42)
                b:SetPoint("TOPRIGHT", child, "TOPRIGHT", 0, -(i - 1) * 42)
                b:SetScript("OnClick", function(self) fill(self.record) end)
                b:GetFontString():SetJustifyH("LEFT")
                rows[i] = b
            end
            b.record = row
            local kind = sourceNames[tonumber(row.kind)]
            local line = kind and ("%s %s   -   карта %s   -   порядок %s"):format(kind, row.spawn, row.map, row.sort)
                or "Входы ещё не добавлены"
            local state = row.status == "1" and row.access == "8" and "По ключам" or stateNames[tonumber(row.status)] or "Недоступно"
            if row.contract == "1" or row.contract == "2" then
                state = contracts[tonumber(row.contract)] .. " / " .. state
            end
            b:SetText(("  #%s   %s   -   %s\n  |cffcabea5%s   -   образец %s|r"):format(
                row.unitId, P.DisplayText(row.name), state, line, row.templateId))
            b:Show()
        end
        child:SetHeight(math.max(1, #entries * 42))
        scroll:SetVerticalScroll(0)
        show("list")
        message:SetText(#entries > 0 and "Выберите помещение, чтобы настроить вход или изменить условия."
            or "Помещений нет. Измените поиск или нажмите «Новое помещение».")
    end

    local function refreshUnit(unitId)
        selected, review = nil, nil
        filter:SelectValue(0)
        pick:SetEnabled(false)
        search:SetText(id(unitId) or "")
        show("list")
        query(1)
    end
    P.On("Result", function(data)
        -- Key edits happen in the player window and also advance the room revision.
        if data.channel == "player" and selected and selected.unitId == data.unitId and data.ok == "1"
            and (data.op == "rules" or data.op == "grant" or data.op == "revoke") and not pending then
            return refreshUnit(data.unitId)
        end
        if data.channel ~= "staff" or not pending or data.requestId ~= pending or not panel:IsVisible() then return end
        pending = nil
        if data.ok ~= "1" then
            message:SetText(P.DisplayText(data.error or "Проверьте состояние помещения на сервере."))
            return
        end
        selected = nil
        if data.op == "staff" then return render(data) end
        ns.Print("Адрес #" .. (id(data.unitId) or "?") .. ". " .. P.DisplayText(data.message or "Настройки помещения сохранены."))
        refreshUnit(data.unitId)
    end)
    local function reset()
        pending, selected, review, page, more, canFinance = nil, nil, nil, nil, nil, false
        create:SetEnabled(false)
        P.Cancel("staff")
        for _, r in ipairs(rows) do r:Hide() end
        prev:SetEnabled(false)
        nextPage:SetEnabled(false)
        counter:SetText("")
        search:SetText("")
        message:SetText("")
        show("list")
    end
    panel:SetScript("OnShow", function()
        reset()
        query(1)
    end)
    panel:SetScript("OnHide", reset)
    panel:RegisterEvent("PLAYER_LEAVING_WORLD")
    panel:RegisterEvent("PLAYER_ENTERING_WORLD")
    panel:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_LEAVING_WORLD" then reset()
        elseif panel:IsVisible() and not pending then query(1) end
    end)
    return panel
end

ns.RegisterModule({
    id = "propertyAdmin", title = "Управление домами", init = init, tooltip = "Помещения, входы и условия продажи",
    order = 130, group = "world", groupOrder = 10, groupLabel = "Мир",
    icon = "Interface/AddOns/NobleNext/Assets/Icons/Portal", slash = "/nngmhome",
})
ns.RegisterSlashCommand("NNGMHOME", function() ns.ShowModule("propertyAdmin") end, "nngmhome")
