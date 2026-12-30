local _, ns = ...
local P = ns.Properties
if not P then return end
local Lib = LibStub("NobleNextLib-1.0")
local ui, data, busy, errorText
local chosen, tab, filter, page = nil, "main", "all", 1
local draw, showTab, search, updateQuote
local gold, green, blue, dim, red = "|cffffd483", "|cff95e6a5", "|cff9fceff", "|cffc5b99f", "|cffff9c86"

local function text(value)
    if type(value) ~= "string" then return "" end
    return P.DisplayText(value)
end

local function physical(snapshot)
    return snapshot.session and snapshot.session ~= "0"
end

local function sourceCaption(snapshot)
    local name = text(snapshot.sourceName)
    if not physical(snapshot) then return name end
    -- The interaction carries no source GUID. A later target or mouseover may
    -- be unrelated. Keep Cyrillic signs, hide template names and model paths.
    local lower = name:lower()
    if not name:find("[\208\209][\128-\191]") or name:find("[/\\].*[/\\]")
        or lower:find("%.m2$") or lower:find("%.wmo$") then
        return "Помещения"
    end
    return name
end

local function label(parent, x, y, width, font, align)
    local f = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
    f:SetPoint("TOPLEFT", x, -y)
    f:SetWidth(width)
    f:SetJustifyH(align or "LEFT")
    f:SetWordWrap(false)
    return f
end

local function art(parent, atlas, layer, level)
    if not (C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas)) then return end
    local texture = parent:CreateTexture(nil, layer or "BACKGROUND", nil, level or 0)
    texture:SetAtlas(atlas)
    return texture
end

local function panel(parent, x, y, width, height)
    local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    f:SetPoint("TOPLEFT", x, -y)
    f:SetSize(width, height)
    Lib.Theme.Apply(f, "card")
    return f
end

local function button(parent, caption, x, y, width, onClick)
    local b = Lib.Widgets.CreateButton(parent, {
        text = caption, width = width, height = 26, variant = "secondary", onClick = onClick,
    })
    b:SetPoint("TOPLEFT", x, -y)
    return b
end

local function primary(parent, x, y, width)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetPoint("TOPLEFT", x, -y)
    b:SetSize(width, 28)
    return b
end

local function slot(parent, height)
    local box = Lib.Scroll.CreateFrame(parent)
    box:SetPoint("TOPLEFT", 20, -107)
    box:SetSize(442, height)
    local child = CreateFrame("Frame", nil, box)
    child:SetSize(442, 1)
    box:SetScrollChild(child)
    return box, child
end

-- Keep a fixed pool of controls. Incoming snapshots only change their labels and callbacks.
local function action(title, callback, enabled)
    ui.count = ui.count + 1
    local b = ui.buttons[ui.count]
    if not b then
        b = ui.count == 1 and primary(ui.card, 0, 0, 140) or button(ui.card, "", 0, 0, 140)
        ui.buttons[ui.count] = b
    end
    b:SetText(title)
    b:SetEnabled(not busy and enabled ~= false)
    b:SetScript("OnClick", function()
        if not busy and b:IsEnabled() then callback() end
    end)
    b:Show()
end

local function positionActions()
    local width = math.floor((452 - (ui.count - 1) * 6) / math.max(ui.count, 1))
    width = math.min(width, 192)
    for i, b in ipairs(ui.buttons) do
        if i <= ui.count then
            b:ClearAllPoints()
            b:SetWidth(width)
            b:SetPoint("BOTTOMLEFT", ui.card, "BOTTOMLEFT", 18 + (i - 1) * (width + 6), 19)
        else
            b:Hide()
            b:SetScript("OnClick", nil)
        end
    end
end

local function plural(n, one, few, many)
    if n % 100 >= 11 and n % 100 <= 14 then return many end
    if n % 10 == 1 then return one end
    return n % 10 >= 2 and n % 10 <= 4 and few or many
end

local function money(value)
    local n = tonumber(value)
    if not n then return "Уточняется" end
    return value .. " " .. plural(n, "жетон", "жетона", "жетонов")
end

local function stamp(value)
    local t = tonumber(value)
    if t and t > 0 and t <= 253402300799 then return date("!%d.%m.%Y %H:%M UTC", t) end
end

local function unsigned(value)
    if type(value) ~= "string" or #value > 20 then return false end
    return value == "0" or (value:match("^[1-9]%d*$") and (#value < 20 or value <= "18446744073709551615"))
end

local function permanent(row)
    return row.contract == "1" or row.contract == "2"
end

-- Older servers only advertise the initial lifetime. Never restart it on
-- opening a card, switching furniture options or checking a receipt.
local function offerSeconds(row)
    if row.offerExpires == nil then return end
    if not unsigned(row.offerExpires) or #row.offerExpires > 12 then return 0 end
    return math.max(0, tonumber(row.offerExpires) - GetServerTime())
end

-- These labels describe the last server snapshot. Only the server grants entry or renewal.
local function rentalState(row)
    if permanent(row) or row.owner ~= "1" then return end
    local paid, grace = tonumber(row.paidUntil) or 0, tonumber(row.graceUntil) or 0
    local now = tonumber(row.now or (data and data.now)) or GetServerTime()
    if paid == 0 or paid > now then return end
    if grace > now then return "grace" end
    if grace > 0 then return "expired" end
    return "due"
end

local function flag(mask, bit)
    return math.floor((tonumber(mask) or 0) / bit) % 2 == 1
end

local reasons = {
    key = "Личный ключ", public = "Вход для всех", party = "Группа или рейд",
    guild = "Гильдия", staff = "Служебный доступ", owner = "Ваш дом",
}

local function status(row)
    if row.canAccept == "1" and offerSeconds(row) == 0 then return dim .. "Срок предложения истёк|r" end
    if row.canAccept == "1" then return gold .. "Вам предлагают дом|r" end
    if row.owner == "1" then
        if row.status == "4" then return blue .. "В архиве|r" end
        local state = rentalState(row)
        if state == "grace" then return gold .. "Льготный срок|r" end
        if state then return red .. "Срок истёк|r" end
        return green .. (permanent(row) and "Ваш дом без срока" or "Ваш дом") .. "|r"
    end
    if row.status == "2" then
        if row.contract == "2" then return green .. "Стартовая комната|r" end
        if row.contract == "1" then return gold .. "Разовая оплата|r" end
        return gold .. "Продаётся|r"
    end
    if reasons[row.reason] then return blue .. reasons[row.reason] .. "|r" end
    if row.status == "0" then return dim .. "Продажа закрыта|r" end
    return row.canEnter == "1" and green .. "Можно войти|r" or dim .. "Доступ ограничен|r"
end

local function setIcon(icon, row)
    if row and row.reason == "key" then
        icon:SetTexture("Interface\\Icons\\INV_Misc_Key_03")
    elseif row and row.status == "2" then
        icon:SetTexture("Interface\\Icons\\INV_Scroll_03")
    elseif row and row.status == "1" then
        icon:SetTexture("Interface\\Icons\\INV_Drink_05")
    elseif C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("housing-dashboard-homestone-icon") then
        icon:SetAtlas("housing-dashboard-homestone-icon")
        return
    else
        icon:SetTexture("Interface\\Icons\\INV_Misc_Rune_01")
    end
    icon:SetTexCoord(.07, .93, .07, .93)
end

local function nameOf(row)
    local name = text(row.name)
    return name ~= "" and name or ("Дом " .. text(row.unitId))
end

local function renderRow(b, row)
    if not b.mark then
        b:SetHighlightTexture("Interface\\Buttons\\UI-Listbox-Highlight2", "ADD")
        b.mark = b:CreateTexture(nil, "BACKGROUND", nil, 3)
        b.mark:SetAllPoints()
        b.mark:SetColorTexture(0.94, 0.62, 0.17, 0.29)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetPoint("TOPLEFT", 10, -10)
        b.icon:SetSize(32, 32)
        b.unitName = label(b, 51, 9, 198, "GameFontNormal")
        b.note = label(b, 51, 29, 198, "GameFontHighlightSmall")
    end
    b.mark:SetShown(row.unitId == chosen)
    setIcon(b.icon, row)
    b.unitName:SetText(nameOf(row))
    b.note:SetText(status(row) .. (row.status == "2" and row.contract ~= "2" and "   " .. money(row.price) or ""))
    b:SetEnabled(not busy)
    Lib.Widgets.SetTooltip(b, nameOf(row))
end

local function grantKey()
    if busy then return end
    local name = ui.newKey:GetText()
    local days = ui.days:GetText()
    if issecretvalue and (issecretvalue(name) or issecretvalue(days)) then return end
    name = name:match("^%s*(.-)%s*$")
    if name == "" then return ui.newKey:SetFocus() end
    if days == "" then days = "0" end
    if not days:match("^%d+$") or tonumber(days) > 65535 then
        ui.notice:SetText(red .. "Укажите срок от 1 до 65535 дней или 0 для бессрочного ключа.|r")
        return ui.days:SetFocus()
    end
    ui.newKey:ClearFocus()
    ui.days:ClearFocus()
    P.Send("grant", { unitId = data.unitId, name = name, days = days, revision = data.revision })
end

local function createView()
    local shell = Lib.Window.Create({
        name = "NobleNextProperties", title = "Жильё", width = 840, height = 552,
        strata = "DIALOG", resizable = false,
    })
    local host = shell:GetContent()
    local side = panel(host, 7, 7, 306, 484)
    local card = panel(host, 321, 7, 488, 484)
    ui = { shell = shell, side = side, card = card, buttons = {}, filters = {}, lines = {} }
    shell.titleFS:SetWidth(360)
    shell.titleFS:SetWordWrap(false)
    shell.frame:HookScript("OnHide", function()
        if not ui.closing then P.Close() end
    end)

    local background = art(card, "housing-basic-panel-background", "BACKGROUND", 1)
    if background then background:SetAllPoints() end
    local header = art(card, "housing-basic-panel-gradient-header-bg", "BACKGROUND", 2)
    if header then
        header:SetPoint("TOPLEFT", 0, 0)
        header:SetSize(488, 95)
    end
    local footer = art(card, "housing-basic-panel-footer", "BACKGROUND", 2)
    if footer then
        footer:SetPoint("BOTTOMLEFT", 0, 0)
        footer:SetSize(488, 63)
    end
    local border = art(card, "housing-wood-frame", "BORDER")
    if border then border:SetAllPoints() end
    ui.icon = card:CreateTexture(nil, "ARTWORK")
    ui.icon:SetPoint("TOPLEFT", 21, -25)
    ui.icon:SetSize(47, 47)
    ui.title = label(card, 83, 21, 382, "GameFontNormalLarge")
    ui.subtitle = label(card, 83, 49, 382)
    ui.badge = label(card, 20, 82, 448, "GameFontNormal")
    ui.notice = label(card, 18, 376, 450, "GameFontHighlight", "CENTER")
    ui.notice:SetWordWrap(true)
    ui.notice:SetHeight(49)
    ui.scroll, ui.body = slot(card, 259)

    local q = CreateFrame("EditBox", "NobleNextPropertySearch", side, "SearchBoxTemplate")
    q:SetPoint("TOPLEFT", 16, -14)
    q:SetSize(206, 24)
    q:SetMaxLetters(42)
    q:SetAutoFocus(false)
    q:HookScript("OnEnterPressed", function() search(1) end)
    ui.search = q
    ui.find = button(side, "Найти", 230, 13, 64, function() q:ClearFocus() search(1) end)
    for i, item in ipairs({ { "all", "Все" }, { "buy", "Купить" }, { "mine", "Мои и ключи" } }) do
        local key = item[1]
        ui.filters[key] = button(side, item[2], ({ 12, 86, 164 })[i], 49, ({ 68, 72, 130 })[i], function()
            filter = key
            search(1)
        end)
    end
    ui.list = Lib.Scroll.CreateList(side, {
        width = 285, height = 346, rowHeight = 53, visibleCount = 8,
        renderRow = renderRow,
        onClick = function(row)
            if busy then return end
            chosen = row.unitId
            showTab("main")
        end,
    })
    ui.list:SetPoint("TOPLEFT", 10, -83)
    ui.previous = button(side, "Назад", 12, 443, 78, function() search(page - 1) end)
    ui.next = button(side, "Далее", 216, 443, 78, function() search(page + 1) end)
    ui.counter = label(side, 92, 449, 122, "GameFontNormal", "CENTER")

    ui.newKey = CreateFrame("EditBox", nil, ui.body, "InputBoxTemplate")
    ui.newKey:SetSize(177, 27)
    ui.newKey:SetAutoFocus(false)
    ui.newKey:SetMaxLetters(24)
    ui.newKey:SetScript("OnEscapePressed", EditBox_ClearFocus)
    ui.newKey:SetScript("OnEnterPressed", EditBox_ClearFocus)
    ui.days = CreateFrame("EditBox", nil, ui.body, "InputBoxTemplate")
    ui.days:SetSize(58, 27)
    ui.days:SetPoint("LEFT", ui.newKey, "RIGHT", 18, 0)
    ui.days:SetAutoFocus(false)
    ui.days:SetMaxLetters(5)
    ui.days:SetText("0")
    ui.days:SetScript("OnEscapePressed", EditBox_ClearFocus)
    ui.days:SetScript("OnEnterPressed", EditBox_ClearFocus)
    Lib.Widgets.SetTooltip(ui.days, "Срок ключа в днях", "Укажите 0, чтобы выдать ключ без срока.")
    ui.giveKey = button(ui.body, "Выдать ключ", 264, 0, 151, grantKey)
    ui.wallet = button(card, "Баланс", 351, 15, 114, function() P.Send("balance") end)
    ui.journal = button(card, "Журнал", 351, 46, 114, function() P.Send("history") end)
    ui.archive = button(card, "Архив", 351, 76, 114, function() P.Send("interiors", { unitId = "0" }) end)
    Lib.Widgets.SetTooltip(ui.archive, "Сохранённые интерьеры", "Для переезда выберите «Из архива» у нового адреса.")
end

local function line(caption, value, control, callback)
    local i = ui.lineCount + 1
    ui.lineCount = i
    local entry = ui.lines[i]
    if not entry then
        local f = CreateFrame("Frame", nil, ui.body)
        f:SetSize(442, 32)
        f.title = label(f, 6, 8, 226)
        f.value = label(f, 230, 8, 204, "GameFontNormal", "RIGHT")
        f.divider = f:CreateTexture(nil, "BACKGROUND")
        f.divider:SetColorTexture(0.82, 0.62, 0.34, 0.2)
        f.divider:SetPoint("BOTTOMLEFT", 5, 0)
        f.divider:SetSize(429, 1)
        ui.lines[i] = f
        entry = f
    end
    entry:ClearAllPoints()
    entry:SetPoint("TOPLEFT", 0, -ui.y)
    entry.title:SetText(caption)
    entry.title:SetWidth(control and 300 or value and 220 or 424)
    entry.title:SetWordWrap(true)
    entry.value:SetText(value or "")
    entry.value:SetWordWrap(true)
    local height = math.max(32, entry.title:GetStringHeight() + 16, entry.value:GetStringHeight() + 16)
    entry:SetHeight(height)
    if control then
        entry.button = entry.button or button(entry, "", 310, 2, 124)
        entry.button:SetText(control)
        entry.button:SetScript("OnClick", callback)
        entry.button:SetEnabled(not busy)
        entry.button:Show()
    elseif entry.button then
        entry.button:Hide()
    end
    entry:Show()
    ui.y = ui.y + height
end

local function notice(message)
    if not busy and not errorText then ui.notice:SetText(message or "") end
end

local function watchOffer(row, seconds)
    local function show()
        local prefix = row.noProfile == "1" and "Нет свободного профиля жилья. " or ""
        notice(prefix .. "Предложение действует ещё " .. seconds .. " с.")
    end
    show()
    ui.card:SetScript("OnUpdate", function()
        local left = offerSeconds(row)
        if left == seconds then return end
        if left == 0 then return draw() end
        seconds = left
        show()
    end)
end

local function back()
    if P.snapshot then
        P.Restore()
    else
        P.Send("mine")
    end
end

local function restoreButton()
    action(P.snapshot and "К домам" or "Мои дома", back)
end

local function refreshList()
    local snapshot = P.snapshot
    if not snapshot then return P.Send("mine") end
    filter = snapshot.op == "mine" and "mine" or "all"
    ui.search:SetText("")
    ui.searchActive = false
    P.Send(snapshot.op == "mine" and "mine" or "list", { page = 1, filter = filter, search = "" })
end

local function quote(row, operation, interiorId, furnished, give)
    if operation == "buy" and row.canAccept == "1" and offerSeconds(row) == 0 then return draw() end
    P.Send("quote", {
        unitId = row.unitId, action = operation, interiorId = interiorId,
        furnished = furnished and "1" or nil, give = give and "1" or nil,
        accept = operation == "buy" and row.canAccept == "1" and "1" or nil,
    })
end

local function permanentTerms(row)
    line("Срок владения", "Бессрочно")
    line("Содержание", "Без регулярных платежей")
    if row.contract == "2" then line("Одна стартовая комната на учётную запись Battle.net.") end
    line("Продление и обратный выкуп для этого дома недоступны.")
end

local petNote = "Питомцы останутся у вас. После переноса или восстановления выберите их заново."

local function archiveOptions(row, snapshot)
    if row.status == "4" then
        line("Адрес и обстановка сохранены. Вернуть интерьер можно только в эту квартиру.")
        if row.noProfile == "1" then
            notice("Освободите профиль жилья, чтобы восстановить квартиру.")
        elseif row.canResume == "1" then
            action("Восстановить", function() quote(row, "resume") end)
            notice("Восстановление бесплатно. Ключи нужно будет выдать заново.")
        else
            notice("Для восстановления подойдите к двери этой квартиры.")
        end
    elseif row.canPark == "1" then
        action("В архив", function() quote(row, "park") end)
        notice("Архив освободит профиль жилья. Квартира останется за вами.")
    elseif snapshot.interiors == "1" and snapshot.trade == "1" then
        notice("Чтобы освободить профиль жилья, подойдите к двери квартиры и выберите «В архив».")
    end
end

local function leaseTerms(row)
    line("Продление на " .. text(row.days) .. " дн.", money(row.rent))
    line("Предел предоплаты", text(row.maxDays) .. " дн.")
    if row.graceDays then
        line("Льгота без входа", row.graceDays == "0" and "Нет" or text(row.graceDays) .. " дн.")
    end
    line("При освобождении адреса", money(row.refund))
end

local function dates(row)
    local untilDate = stamp(row.paidUntil)
    if untilDate then line("Оплачено до", untilDate) end
    if stamp(row.graceUntil) and row.graceUntil ~= row.paidUntil then
        line("Можно продлить до", stamp(row.graceUntil))
    end
end

local function renewalWarning()
    line(gold .. "При продлении срок отсчитывается от прежней оплаченной даты. Дни просрочки входят в новый период.|r")
end

local function sellOptions(row, give)
    ui.badge:SetText(give and "Передача игроку" or "Освобождение адреса")
    if give then
        line("Выберите игрока рядом с тем же входом или распорядителем. Проверьте имя в смете.")
        line("У получателя будет 120 секунд на покупку. До неё вы остаётесь владельцем.")
    end
    line("В архиве можно сохранить всю обстановку для другого дома.")
    if row.canLeave == "1" then
        line("Если оставить мебель, покупатель сможет взять планировку и размещённые предметы. При отказе они вернутся в ваш архив.")
    end
    notice("Вещи на складе останутся у вас.")
    action("В архив", function() quote(row, "sell", nil, false, give) end)
    if row.canLeave == "1" then
        action("Оставить мебель", function() quote(row, "sell", nil, true, give) end)
    end
    action("Назад", function() showTab("pay") end)
end

local function buyOptions(row)
    ui.badge:SetText("Выбор обстановки")
    if row.canAccept == "1" then line("Предлагает", text(row.sender)) end
    line("Без мебели вы получите базовое помещение. Прежняя обстановка вернётся в архив владельца.")
    line("С мебелью вы получите планировку и размещённые предметы. Вещи на складе останутся у прежнего владельца. Второго стартового комплекта не будет.")
    action("Без мебели", function() quote(row, "buy") end)
    action("С мебелью", function() quote(row, "buy", nil, true) end)
    action("Назад", function() showTab("main") end)
end

local function payments(row)
    ui.badge:SetText("Платежи")
    if row.canGive == "1" then
        line("Переоформить на игрока", nil, "Передать", function() showTab("give") end)
    end
    dates(row)
    if rentalState(row) == "grace" and row.aligned == "1" then renewalWarning() end
    leaseTerms(row)
    if row.canRenew == "1" then action("Продлить", function() quote(row, "renew") end) end
    if row.canSell == "1" then
        local title = row.contract == "0" and "Освободить адрес" or "Продать серверу"
        action(row.refund == "0" and "Отказаться от дома" or title, function()
            if row.canLeave == "1" then showTab("release") else quote(row, "sell") end
        end)
    end
    action("К дому", function() showTab("main") end)
    if row.canGive == "1" or row.canLeave == "1" then
        notice("Перед подтверждением проверьте, кому достанется обстановка.")
    elseif row.canSell == "1" and data.interiors == "1" then
        notice("При освобождении адреса визиты завершатся. Обстановка сохранится в вашем архиве, а ключи перестанут действовать.")
    elseif row.canSell == "1" then
        notice("Перед продажей попросите гостей выйти, уберите личный декор и питомцев. Сохраните исходный комплект декора.")
    elseif row.canRenew ~= "1" then
        notice("Во вкладке «Входы» найдите, где можно продлить договор или освободить адрес.")
    end
end

local function renderCard(row, snapshot)
    ui.title:SetText(nameOf(row))
    setIcon(ui.icon, row)
    ui.subtitle:SetText(status(row))
    if row.owner == "1" and not permanent(row) then
        if tab == "pay" then return payments(row) end
        if tab == "give" and row.canGive == "1" then return sellOptions(row, true) end
        if tab == "release" and row.canSell == "1" and row.canLeave == "1" then return sellOptions(row, false) end
    end
    ui.badge:SetText(row.mapId == "5001" and "Готовое помещение" or "Дом с планировкой")
    local addressed = row.canAccept == "1"
    local seconds = addressed and offerSeconds(row)
    if seconds and seconds > 0 then watchOffer(row, seconds) end
    if seconds == 0 then
        line("Чтобы купить этот дом, попросите новое предложение и откройте тот же вход.")
        action("Обновить", refreshList)
    elseif row.status == "2" or addressed then
        if tab == "furniture" and row.furnished == "1" and (row.canBuy == "1" or addressed) then
            return buyOptions(row)
        end
        if addressed then line("Предлагает", text(row.sender)) end
        if permanent(row) then
            line("Оформление", row.contract == "2" and "Бесплатно" or money(row.price))
            permanentTerms(row)
        else
            line("Покупка на " .. text(row.days) .. " дн.", money(row.price))
            leaseTerms(row)
        end
        if row.noProfile == "1" then
            if not seconds then notice("Нет свободного профиля жилья. Оформление недоступно.") end
        elseif row.canBuy == "1" or addressed then
            action(addressed and "Переоформить" or "Приобрести", function()
                if row.furnished == "1" then showTab("furniture") else quote(row, "buy") end
            end)
            if row.furnished == "1" then line("Обстановка", "На выбор") end
            if snapshot.interiors == "1" and not addressed then
                if row.furnished ~= "1" then line("Обстановка", "Базовая") end
                line("Выбрать сохранённый интерьер", nil, "Из архива", function()
                    P.Send("interiors", { unitId = row.unitId })
                end)
            end
            if addressed then
                if seconds then
                    line("Для отказа закройте окно и дождитесь окончания срока предложения.")
                else
                    notice("У вас 120 секунд с момента отправки предложения. Для отказа закройте окно и дождитесь истечения срока.")
                end
            elseif row.furnished == "1" then
                notice("При покупке можно оставить готовую обстановку.")
            else
                notice("Проверьте смету перед подтверждением. Стартовый комплект включён.")
            end
        else
            notice(snapshot.trade == "1" and "Купить здесь нельзя. Проверьте места продажи." or "Продажа временно недоступна.")
        end
    elseif row.owner == "1" then
        line("Владелец", "Вы")
        if permanent(row) then
            permanentTerms(row)
        else
            dates(row)
            if snapshot.trade == "1" then line("Содержание за " .. text(row.days) .. " дн.", money(row.rent)) end
            local state = rentalState(row)
            if state == "grace" then
                if row.aligned == "1" then renewalWarning() end
                notice("Вход и редактор приостановлены. Продлите договор до окончания льготы.")
            elseif state then
                notice("Оплаченный период завершён. Обновите сведения о доме.")
            end
        end
    else
        line("Продажа", "Не продаётся")
        line("Вход", reasons[row.reason] or "Закрыт")
        if row.reason == "key" then notice("Ключ даёт право входа. За обстановку отвечает владелец.") end
    end
    if row.status ~= "4" and row.canEnter == "1" then action("Войти", function() P.Send("enter", { unitId = row.unitId }) end) end
    if row.canPreview == "1" then action("Осмотреть", function() P.Send("preview", { unitId = row.unitId }) end) end
    if row.owner == "1" and not permanent(row) and snapshot.trade == "1" then
        action("Платежи", function() showTab("pay") end)
    elseif row.owner == "1" and permanent(row) then
        archiveOptions(row, snapshot)
    end
    if row.status ~= "4" and row.canManage == "1" then
        action("Доступ", function() P.Send("access", { unitId = row.unitId }) end)
    end
    if not addressed or row.canEnter == "1" or row.reason == "key" then
        action("Входы", function() P.Send("where", { unitId = row.unitId }) end)
    end
end

local function renderAccess()
    local server = data.server == "1"
    ui.badge:SetText("Кому разрешён вход")
    local mask = tonumber(data.mask) or 0
    local function toggle(title, bit)
        local on = server and mask ~= 8 or not server and flag(mask, bit)
        line(title .. (on and green .. "  Открыто|r" or dim .. "  Закрыто|r"), nil, on and "Закрыть" or "Разрешить", function()
            local value = server and (on and 8 or 0) or (on and mask - bit or mask + bit)
            P.Send("rules", { unitId = data.unitId, mask = value, revision = data.revision })
        end)
    end
    toggle("Всем", 1)
    if not server then
        toggle("Моей группе и рейду", 2)
        toggle("Моей гильдии", 4)
    end
    line("Имя персонажа", "Срок в днях (0 - без срока)")
    ui.newKey:ClearAllPoints()
    ui.newKey:SetPoint("TOPLEFT", 14, -ui.y - 5)
    ui.giveKey:ClearAllPoints()
    ui.giveKey:SetPoint("TOPLEFT", 282, -ui.y - 5)
    ui.giveKey:SetEnabled(not busy)
    ui.newKey:SetEnabled(not busy)
    ui.days:SetEnabled(not busy)
    ui.days:Show()
    ui.newKey:Show()
    ui.giveKey:Show()
    ui.y = ui.y + 43
    for _, key in ipairs(data.rows or {}) do
        local expires = stamp(key.expires)
        local title = text(key.name)
        if title == "" then title = "Персонаж " .. text(key.guid) end
        line(title .. (expires and "   до " .. expires or ""), nil, "Отозвать", function()
            P.Send("revoke", { unitId = data.unitId, guid = key.guid, revision = data.revision })
        end)
    end
    notice(text(data.message) ~= "" and text(data.message) or "Для входа достаточно одного разрешения. Ключ даёт только право входа.")
    if ui.returnVisit then
        action("К дому", function() P.Send("visit") end)
    else
        restoreButton()
    end
end

local function setWaypoint(row)
    if not (C_Map and C_Map.GetMapPosFromWorldPos and C_Map.SetUserWaypoint and UiMapPoint) then return false end
    local x, y, map = tonumber(row.x), tonumber(row.y), tonumber(row.mapId)
    if not x or not y or not map then return false end
    local mapId, point = C_Map.GetMapPosFromWorldPos(map, CreateVector2D(x, y))
    if issecretvalue and (issecretvalue(mapId) or issecretvalue(point)) then return false end
    if not mapId or not point then return false end
    local allowed = C_Map.CanSetUserWaypointOnMap and C_Map.CanSetUserWaypointOnMap(mapId)
    if (issecretvalue and issecretvalue(allowed)) or allowed == false then return false end
    local placed = C_Map.SetUserWaypoint(UiMapPoint.CreateFromVector2D(mapId, point))
    if (issecretvalue and issecretvalue(placed)) or not placed then return false end
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
    return true
end

local function renderEntrances()
    ui.badge:SetText("Где войти или оформить договор")
    for _, row in ipairs(data.rows or {}) do
        local flags, actions = row.flags, {}
        if flag(flags, 1) then actions[#actions + 1] = "Вход" end
        if flag(flags, 2) then actions[#actions + 1] = "Осмотр" end
        if flag(flags, 4) then actions[#actions + 1] = "Продажа" end
        if flag(flags, 8) then actions[#actions + 1] = "Продление" end
        if flag(flags, 16) then actions[#actions + 1] = "Освобождение" end
        local title = row.kind == "2" and "Распорядитель" or "Дверь"
        local loc = string.format("Карта %s  (%.1f, %.1f, %.1f)", text(row.mapId),
            tonumber(row.x) or 0, tonumber(row.y) or 0, tonumber(row.z) or 0)
        line(gold .. title .. "   " .. table.concat(actions, ", ") .. "|r\n" .. loc, nil, "На карте", function()
            local ok, placed = pcall(setWaypoint, row)
            notice(ok and placed and "Метка установлена на карте." or "Метка недоступна. Используйте координаты входа.")
        end)
    end
    if ui.lineCount == 0 then line("Доступных входов пока нет.") end
    restoreButton()
end

local function renderVisit()
    ui.badge:SetText(data.preview == "1" and "Осмотр" or "Вы в помещении")
    if text(data.name) ~= "" then ui.title:SetText(text(data.name)) end
    line("Интерьер", data.mapId == "5001" and "Готовое здание" or "Дом с планировкой")
    if data.returnMapId and tonumber(data.returnX) and tonumber(data.returnY) then
        line("Возврат к месту входа", string.format("Карта %s  (%.1f, %.1f)", text(data.returnMapId),
            tonumber(data.returnX), tonumber(data.returnY)))
    else
        line("Выход ведёт к месту вашего входа. Если оно недоступно, сервер выберет безопасную точку.")
    end
    if data.canEdit == "1" and data.preview ~= "1" and P.OpenEditor then
        if data.mapId == "5001" then
            line("Место входа", "Встаньте у двери и введите .rps home setentry. Для сброса - .rps home setentry reset.")
        end
        local function edit(mode)
            P.OpenEditor(mode, function() P.Close() end, data)
        end
        action("Декор", function() edit("decor") end)
        if data.mapId == "2783" then action("Планировка", function() edit("layout") end) end
        if data.unitId and data.unitId ~= "0" then
            action("Доступ", function() P.Send("access", { unitId = data.unitId }) end)
        end
    elseif data.canMove == "1" and data.preview == "0" and data.canEdit == "0" and P.OpenGuestEditor then
        local visit = data
        line("Владелец разрешил двигать отдельные вещи. Посмотреть список можно командой /nnhome moves.")
        action("Двигать декор", function()
            if data ~= visit then return end
            P.OpenGuestEditor("basic", function()
                if data == visit then P.Close() end
            end, visit)
        end)
    else
        line("Редактирование недоступно.")
    end
    action(data.preview == "1" and "Завершить осмотр" or "Выйти", function() P.Send("leave") end)
end

local transactionTitles = {
    buy = "Приобретение", renew = "Продление", sell = "Обратный выкуп", expired = "Истечение срока",
    park = "Архивация квартиры", resume = "Восстановление квартиры",
}

local function renderRefund(op)
    if op.action ~= "expired" or not op.refundPaid or not op.refundRemaining then return end
    line("Всего возвращено", money(op.refundPaid))
    if op.refundRemaining ~= "0" then
        line("К выплате", money(op.refundRemaining))
        line("Остаток поступит автоматически, когда в кошельке освободится место.")
    end
end

local function renderLedger()
    ui.title:SetText("Журнал персонажа")
    ui.badge:SetText("Последние 20 операций с жильём")
    for _, op in ipairs(data.rows or {}) do
        local direction = (op.action == "sell" or op.action == "expired") and "+" or "-"
        local amount = op.amount == "0" and "Бесплатно" or direction .. money(op.amount)
        if op.refundRemaining then amount = "Зачислено при выселении " .. money(op.amount) end
        line((stamp(op.time) or "") .. "   " .. gold .. (transactionTitles[op.action] or "Операция")
            .. "   " .. amount .. "|r\nДом " .. text(op.unitId)
            .. "   Операция " .. text(op.quoteId) .. "   Остаток " .. money(op.balance))
        renderRefund(op)
    end
    if ui.lineCount == 0 then line("У вас ещё нет операций с жильём.") end
    action("Баланс", function() P.Send("balance") end)
    restoreButton()
end

local function checkReceipt(id)
    action("Проверить операцию", function() P.Send("status", { quoteId = id }) end)
end

local function renderReceipt()
    if data.status == "offered" then
        local seconds = offerSeconds(data)
        ui.badge:SetText(seconds == 0 and "Срок предложения истёк" or gold .. "Предложение отправлено|r")
        if text(data.peer) ~= "" then line("Получатель", text(data.peer)) end
        if seconds == 0 then
            line("Проверьте операцию или журнал, чтобы узнать, успел ли получатель купить дом.")
        else
            line("Получателю нужно открыть эту же дверь или обратиться к тому же распорядителю.")
            line("Оставайтесь рядом. Если вы снова откроете этот или другой вход, предложение отменится. До сделки дом и вещи остаются у вас.")
            if seconds then watchOffer(data, seconds) else notice(text(data.message)) end
        end
        if unsigned(data.quoteId) and data.quoteId ~= "0" then checkReceipt(data.quoteId) end
    elseif data.status == "done" then
        ui.badge:SetText(green .. "Сделка завершена|r")
        line("Операция", text(data.quoteId))
        line(transactionTitles[data.action] or "Сумма", money(data.amount))
        line(data.refundRemaining and "Баланс при выселении" or "Баланс", money(data.after or data.balance))
        renderRefund(data)
        if data.action ~= "sell" and stamp(data.paidUntil) then line("Оплачено до", stamp(data.paidUntil)) end
        if data.action == "park" then
            line("Профиль освобождён. Для восстановления подойдите к двери этой квартиры.")
        elseif data.action == "resume" then
            line("Проверьте доступ гостей и заново выдайте нужные ключи.")
            line(petNote)
        end
        notice(text(data.message))
    elseif data.status == "missing" and data.expiredOffer == true then
        ui.badge:SetText("Срок предложения истёк")
        line("Подтверждённой сделки по этому предложению нет")
    elseif data.status == "missing" then
        line("Операция не найдена. Запросите условия ещё раз.")
    else
        line("Проверяем операцию", text(data.quoteId))
        line("Дождитесь квитанции перед повторным подтверждением.")
        checkReceipt(data.quoteId)
    end
    action("Обновить дома", refreshList)
    action("Журнал", function() P.Send("history") end)
end

local function renderFailedOffer()
    ui.badge:SetText("Переоформление недоступно")
    line("Обновите список у того же входа. Если предложение больше не видно, попросите владельца отправить новое.")
    action("Обновить", refreshList)
end

local function remaining()
    return math.max(0, ui.deadline - GetServerTime())
end

updateQuote = function()
    local seconds = remaining()
    if ui.seconds == seconds then return end
    ui.seconds = seconds
    if seconds == 0 then
        ui.buttons[1]:Disable()
        ui.card:SetScript("OnUpdate", nil)
        notice(red .. "Срок подтверждения истёк. Запросите условия ещё раз.|r")
    else
        notice("Подтверждение действует ещё " .. seconds .. " с.")
    end
end

local function findRow(snapshot, selected)
    for _, row in ipairs(snapshot.rows or {}) do
        if row.unitId == selected then return row end
    end
end

local function matchesTransfer(offer)
    local give, accept, furnished = data.give == "1", data.accept == "1", data.furnished == "1"
    if data.action == "buy" and (offer.canAccept == "1") ~= accept then return false end
    if not give and not accept and not furnished then return true end
    if not data.contract or data.interiorId ~= "0" then return false end
    -- A released address can be relisted under a different contract with
    -- its furniture. Only the original tenant can offer a direct transfer.
    if (give or accept or data.action == "sell") and data.contract ~= "0" then return false end
    if furnished and (not unsigned(data.placed) or not unsigned(data.stored)) then return false end
    if (give or accept) and not text(data.peer):find("%S") then return false end
    if data.action == "sell" then
        return offer.owner == "1" and data.archive == "1"
            and (not give or offer.canGive == "1") and (not furnished or offer.canLeave == "1")
    end
    return data.action == "buy" and (not furnished or offer.furnished == "1")
        and (not accept or data.peer == offer.sender)
end

-- A quote must be complete and consistent with the displayed offer. Never repair
-- missing terms or send a client-computed amount in place of a server value.
local function completeQuote()
    local offer = P.snapshot and findRow(P.snapshot, data.unitId)
    if not offer or not matchesTransfer(offer) or (offer.contract and offer.contract ~= data.contract) then return false end
    local aligned = data.aligned or "0"
    if (aligned ~= "0" and aligned ~= "1") or aligned ~= (offer.aligned or "0") then return false end
    local price = ({ buy = "price", renew = "rent", sell = "refund" })[data.action]
    local parking = data.action == "park" or data.action == "resume"
    if parking then
        if not permanent(offer) or offer.owner ~= "1" or data.archive ~= "1" or data.amount ~= "0" then return false end
        if data.action == "park" then
            if offer.status ~= "3" or offer.canPark ~= "1" then return false end
            if not unsigned(data.keys) or not unsigned(data.placed) or not unsigned(data.stored) then return false end
        elseif offer.status ~= "4" or offer.canResume ~= "1" then
            return false
        end
    elseif not price or (offer[price] and data.amount ~= offer[price]) then
        return false
    end
    if not data.contract then return not parking and aligned == "0" end
    if data.contract ~= "0" and not permanent(data) then return false end
    if data.status ~= "quoted" or type(data.name) ~= "string" or data.name ~= offer.name then return false end
    if data.action ~= "buy" and offer.paidUntil and offer.paidUntil ~= data.currentPaidUntil then return false end
    for _, key in ipairs({ "price", "rent", "refund", "days", "maxDays", "graceDays" }) do
        if not unsigned(data[key]) or offer[key] and offer[key] ~= data[key] then return false end
    end
    for _, key in ipairs({ "paidUntil", "currentPaidUntil", "graceUntil", "priorGraceUntil", "now", "ttl", "expires" }) do
        if not unsigned(data[key]) or #data[key] > 12 then return false end
    end
    local now, ttl = tonumber(data.now), tonumber(data.ttl)
    if ttl <= 0 or now + ttl ~= tonumber(data.expires) then return false end
    if (price and data[price] ~= data.amount) or not unsigned(data.interiorId) then return false end
    local before, after, amount = tonumber(data.balance), tonumber(data.after), tonumber(data.amount)
    if before > 1e12 or after > 1e12 or amount > 1e12 then return false end
    if (data.action == "sell" and before + amount or before - amount) ~= after then return false end
    local old, paid = tonumber(data.currentPaidUntil), tonumber(data.paidUntil)
    local grace = tonumber(data.graceDays) * 86400
    if tonumber(data.priorGraceUntil) ~= (old == 0 and 0 or old + grace)
        or tonumber(data.graceUntil) ~= (paid == 0 and 0 or paid + grace) then return false end
    if data.action ~= "buy" and data.interiorId ~= "0" then return false end
    if aligned == "1" and permanent(data) then return false end
    if data.action == "sell" then
        return not permanent(data) and paid == 0 and (data.archive == "0" or data.archive == "1")
            and unsigned(data.keys) and unsigned(data.placed) and unsigned(data.stored)
    end
    if permanent(data) then
        return (data.action == "buy" or parking) and data.rent == "0" and data.refund == "0" and data.paidUntil == "0"
            and data.days == "0" and data.maxDays == "0" and grace == 0
            and (data.contract == "2") == (data.price == "0")
    end
    local start = now
    if data.action == "renew" then start = aligned == "1" and old or math.max(now, old) end
    return stamp(data.paidUntil) and stamp(data.graceUntil) and paid > now
        and paid == start + tonumber(data.days) * 86400
end

local function archiveSummary()
    if data.keys then line("Будет отозвано ключей", text(data.keys)) end
    if data.placed and data.stored then
        line("В доме и на складе", text(data.placed) .. " / " .. text(data.stored))
    end
end

local function surrender(release)
    if release then line(red .. "Вы отказываетесь от дома без возмещения.|r") end
    archiveSummary()
    if data.furnished == "1" then
        line("Покупатель сможет забрать планировку и размещённую мебель. Если он откажется от обстановки, она вернётся в ваш архив.")
        line("Запасы со склада останутся вашими.")
        if data.give ~= "1" then
            line("До покупки весь этот интерьер вместе со складом будет зарезервирован. В «Архиве» можно нажать «Забрать» и снять мебель с продажи.")
        end
        line(petNote)
    elseif data.archive == "1" then
        line("Интерьер останется в вашем архиве. Его можно выбрать при покупке совместимого дома.")
        line(petNote)
    else
        line("В доме должны остаться только предметы исходного комплекта. Гости должны выйти. Обстановка сохранится в архиве за вашим персонажем.")
    end
    line(red .. "После сделки гости выйдут, доступ и ключи перестанут действовать.|r")
end

local function renderQuote()
    local id = data.quoteId
    local deadline = data.expires or data.ttl
    if not unsigned(id) or id == "0"
        or not unsigned(data.unitId) or data.unitId == "0"
        or not unsigned(data.amount) or not unsigned(data.balance) or not unsigned(data.after)
        or not unsigned(deadline) or #deadline > 12 or not completeQuote() then
        notice(red .. "Условия сделки изменились или получены не полностью. Обновите предложение.|r")
        action("Обновить", refreshList)
        action("Отмена", back)
        return
    end
    local selling = data.action == "sell"
    local giving = data.give == "1"
    local release = selling and data.amount == "0" and not giving
    ui.subtitle:SetText(P.snapshot and sourceCaption(P.snapshot) or "")
    ui.badge:SetText(giving and "Предложение игроку" or data.accept == "1" and "Переоформление"
        or release and "Отказ от дома" or selling and "Освобождение адреса" or transactionTitles[data.action])
    if giving then
        line("Получатель", text(data.peer))
        line("Сейчас будет отправлено приглашение на 120 секунд. Выплата и смена владельца произойдут только после покупки.")
    elseif data.accept == "1" then
        line("Предлагает", text(data.peer))
    end
    line(giving and "Выплата после покупки" or selling and "Будет зачислено" or "К списанию", money(data.amount))
    line("На счёте " .. money(data.balance), "Останется " .. money(data.after))
    if data.action == "buy" and data.furnished == "1" then
        line("Установленных предметов", text(data.placed))
        line("Вы получите планировку и мебель. Склад останется у прежнего владельца. Второго стартового комплекта не будет.")
    elseif data.action == "buy" and ui.storageOnly then
        line("Склад из архива", text(data.interiorId))
        line("Перенесутся только вещи со склада. Прежняя планировка сохранится, переданная мебель останется у нового владельца.")
    elseif data.interiorId and data.interiorId ~= "0" and data.action == "buy" then
        line("Интерьер из архива", text(data.interiorId))
    elseif data.action == "buy" then
        line("Обстановка", "Базовая")
    end
    if data.action == "park" then
        archiveSummary()
        line("Профиль жилья освободится. Квартира и вся обстановка останутся за вами.")
        line(red .. "Гости выйдут, ключи и разрешения будут отозваны.|r")
        line("Бесплатное восстановление доступно только у двери этой квартиры.")
        line(petNote)
    elseif data.action == "resume" then
        line("В этой квартире восстановится ваш интерьер. Потребуется свободный профиль жилья.")
        line("Повторной покупки и нового стартового комплекта не будет. Правила входа и ключи настройте заново.")
        line(petNote)
    elseif selling then
        surrender(release)
    elseif permanent(data) then
        if data.interiorId ~= "0" then
            line(red .. "После привязки этот интерьер можно будет восстановить только в этой квартире.|r")
            line(petNote)
        end
        permanentTerms(data)
    else
        if data.contract == "0" then line("При освобождении адреса", money(data.refund)) end
        if data.action == "renew" and stamp(data.currentPaidUntil) then line("Текущий срок до", stamp(data.currentPaidUntil)) end
        if data.action == "renew" and data.aligned == "1" and tonumber(data.currentPaidUntil) <= tonumber(data.now) then
            renewalWarning()
        end
        dates(data)
        if data.contract == "0" then
            line("Продление на " .. text(data.days) .. " дн.", money(data.rent))
            line("Предоплата до " .. text(data.maxDays) .. " дн.", "Льгота без входа " .. text(data.graceDays) .. " дн.")
        end
        line(data.action == "buy" and "Первый срок включён в стоимость. Продление вручную." or "Выданные ключи сохранятся.")
        if data.interiorId and data.interiorId ~= "0" then line(petNote) end
    end
    if ui.quoteId ~= id then
        ui.quoteId = id
        ui.deadline = tonumber(data.expires) or (GetServerTime() + tonumber(data.ttl))
    end
    local verb = giving and "Предложить" or data.action == "park" and "Сохранить в архив" or data.action == "resume" and "Вернуть дом"
        or release and "Отказаться" or selling and (data.contract == "0" and "Освободить" or "Продать")
        or data.amount == "0" and "Оформить" or "Заплатить"
    action(verb, function()
        if remaining() > 0 then P.Send("confirm", { unitId = data.unitId, quoteId = id }) end
    end, P.pendingQuoteId == nil)
    action("Отмена", back)
    ui.seconds = nil
    updateQuote()
    if remaining() > 0 then ui.card:SetScript("OnUpdate", updateQuote) end
end

local function recallOptions(item)
    ui.title:SetText(nameOf(item))
    ui.subtitle:SetText("Отзыв обстановки")
    line("Мебель исчезнет из предложения. Весь интерьер и склад вернутся в ваш личный архив.")
    line("Забрать вещи можно, пока другой игрок не купил помещение.")
    action("Вернуть в архив", function()
        P.Send("recall", { unitId = item.unitId, sceneId = item.sceneId })
    end)
    action("Отмена", function() ui.recallItem = nil showTab("main") end)
end

local function recallResult()
    ui.title:SetText("Ваш архив")
    line(text(data.message))
    if not busy then action("Обновить", function() P.Send("interiors", { unitId = "0" }) end) end
end

local function renderInteriors()
    local compatible = data.unitId and data.unitId ~= "0"
    if tab == "recall" and ui.recallItem and not compatible then return recallOptions(ui.recallItem) end
    local home = compatible and P.snapshot and findRow(P.snapshot, data.unitId)
    if compatible and (not home or home.canBuy ~= "1" or home.canAccept == "1" or home.unitId ~= chosen) then
        notice("Список предложений изменился. Откройте нужный дом ещё раз.")
        restoreButton()
        return
    end
    if not compatible then ui.title:SetText("Сохранённые интерьеры") end
    ui.subtitle:SetText(compatible and "Можно установить при покупке" or "Ваш архив")
    local at, pages = tonumber(data.page) or 1, tonumber(data.pages) or 1
    ui.badge:SetText((compatible and "Подходящая обстановка" or "Обстановка") .. "   " .. at .. " / " .. pages)
    for _, item in ipairs(data.rows or {}) do
        if item.waiting == "1" then
            if not compatible then
                line(gold .. nameOf(item) .. "|r\nОбстановка ждёт покупателя. Интерьер и склад зарезервированы.", nil, "Забрать", function()
                    ui.recallItem = item
                    showTab("recall")
                end)
            end
        elseif unsigned(item.interiorId) and item.interiorId ~= "0" then
            local title = gold .. nameOf(item) .. "|r   " .. text(item.interiorId) .. "\n"
                .. (item.mapId == "5001" and "Готовое здание" or "Комнат " .. text(item.roomCount))
                .. "   Предметов " .. text(item.decorCount) .. "\n" .. (stamp(item.archivedAt) or "")
            if item.storageOnly == "1" then
                title = title .. "\nОбстановка передана. Можно перенести оставшиеся вещи со склада."
            end
            if item.reserved == "1" then
                line(title .. "\n" .. blue .. "Закреплено за квартирой. Для восстановления подойдите к её двери.|r")
            elseif compatible then
                line(title, nil, "Выбрать", function() quote(home, "buy", item.interiorId) end)
            else
                line(title)
            end
        end
    end
    if ui.lineCount == 0 then line(compatible and "Для этого дома нет совместимых интерьеров." or "Архив пока пуст.") end
    local function requestPage(n) P.Send("interiors", { unitId = data.unitId or "0", page = n }) end
    if compatible then
        action("Базовая", function() quote(home, "buy") end)
        notice(permanent(home) and "После установки в бессрочном доме восстановить интерьер можно будет только в этой квартире."
            or "Выбор откроет смету. Перенос произойдёт только после подтверждения покупки.")
    else
        notice(ui.recallMessage or "У подходящего адреса нажмите «Из архива», чтобы выбрать обстановку при покупке.")
    end
    if at > 1 then action("Назад", function() requestPage(at - 1) end) end
    if at < pages then action("Далее", function() requestPage(at + 1) end) end
    restoreButton()
end

local function renderBalance()
    ui.title:SetText("Баланс жетонов")
    ui.badge:SetText("Кошелёк жилья")
    line("Доступно", money(data.balance))
    if P.pendingQuoteId then checkReceipt(P.pendingQuoteId) end
    action("Журнал", function() P.Send("history") end)
    restoreButton()
end

local views = {
    rules = renderAccess, grant = renderAccess, revoke = renderAccess, access = renderAccess,
    where = renderEntrances, visit = renderVisit, balance = renderBalance, history = renderLedger,
    quote = renderQuote, confirm = renderReceipt, status = renderReceipt, interiors = renderInteriors, recall = recallResult,
    offerFailed = renderFailedOffer,
}
local function isList(snapshot)
    return snapshot and (snapshot.op == "list" or snapshot.op == "mine" or snapshot.op == "open")
end

search = function(toPage)
    if busy then return end
    local query = ui.search:GetText()
    if issecretvalue and issecretvalue(query) then return end
    ui.searchActive = query ~= ""
    local remote = not physical(data)
    local op = remote and filter == "mine" and "mine" or "list"
    local args = { page = math.max(1, toPage), filter = filter, search = query }
    if remote then args.session = "0" end
    P.Send(op, args)
end

showTab = function(key)
    tab = key
    ui.scroll:SetVerticalScroll(0)
    draw()
end

local function renderList()
    local rows = data.rows or {}
    local pages = tonumber(data.pages) or 1
    page = tonumber(data.page) or 1
    local row = findRow(data, chosen) or rows[1]
    chosen = row and row.unitId
    local source = sourceCaption(data)
    local title = source ~= "" and source or (data.op == "mine" and "Мои дома и ключи" or "Поиск жилья")
    ui.shell:SetTitle(title)
    ui.shell.titleFS:SetWidth(ui.side:IsShown() and 630 or 360)
    ui.counter:SetText(page .. " / " .. math.max(page, pages))
    ui.previous:SetEnabled(not busy and page > 1)
    ui.next:SetEnabled(not busy and page < pages)
    ui.find:SetEnabled(not busy)
    ui.search:SetEnabled(not busy)
    for key, b in pairs(ui.filters) do
        b:SetEnabled(not busy)
        b:SetActiveState(key == filter)
    end
    if ui.rows ~= rows then
        ui.rows = rows
        ui.list:SetRows(rows)
    else
        ui.list:Refresh()
    end
    if row then
        renderCard(row, data)
    elseif busy then
        ui.title:SetText("Загрузка...")
    else
        ui.title:SetText("Помещений нет")
        line(data.op == "mine" and not ui.searchActive and "У вас пока нет домов или ключей. Посмотрите, какие дома доступны в каталоге."
            or "По вашему запросу нет доступных помещений.")
        action("Показать все", function()
            ui.search:SetText("")
            filter = "all"
            search(1)
        end)
    end
end

draw = function()
    ui.card:SetScript("OnUpdate", nil)
    ui.count, ui.lineCount, ui.y = 0, 0, 0
    ui.giveKey:Hide()
    ui.newKey:Hide()
    ui.days:Hide()
    ui.notice:SetText(busy and "Запрашиваем сведения..." or errorText and red .. errorText .. "|r" or "")
    ui.title:SetText("")
    ui.subtitle:SetText("")
    ui.badge:SetText("")
    setIcon(ui.icon)
    local list = isList(data)
    local single = list and physical(data) and tonumber(data.total) == 1 and filter == "all"
        and not ui.searchActive
    local wide = list == true and not single
    ui.side:SetShown(wide)
    ui.shell.frame:SetWidth(wide and 840 or 526)
    ui.card:ClearAllPoints()
    ui.card:SetPoint("TOPLEFT", wide and 321 or 7, -7)
    local archive = list == true and data.interiors == "1"
    ui.archive:SetShown(archive)
    ui.archive:SetEnabled(not busy)
    ui.badge:SetWidth(archive and 314 or 448)
    local wallet = list == true and data.trade == "1"
    ui.wallet:SetShown(wallet)
    ui.journal:SetShown(wallet)
    ui.wallet:SetEnabled(not busy)
    ui.journal:SetEnabled(not busy)
    ui.title:SetWidth(wallet and 250 or 382)
    ui.subtitle:SetWidth(wallet and 250 or 382)
    if list then
        renderList()
    else
        ui.shell:SetTitle("Жильё")
        ui.shell.titleFS:SetWidth(360)
        local row = data and (data.unitId and data.unitId ~= "0" and data.unitId or chosen)
        local home = row and P.snapshot and findRow(P.snapshot, row)
        ui.title:SetText(home and nameOf(home) or (row and "Дом " .. text(row) or "Мои дома"))
        if home then setIcon(ui.icon, home) end
        local view = data and views[data.op]
        if view then
            view()
        elseif not busy then
            if data and (data.op == "enter" or data.op == "preview" or data.op == "leave") then
                line("Дождитесь завершения перехода.")
                action("Проверить визит", function() P.Send("visit") end)
                restoreButton()
            else
                line("Сведения о жилье недоступны.")
                action("Мои дома", function() P.Send("mine") end)
            end
        end
    end
    for i = ui.lineCount + 1, #ui.lines do ui.lines[i]:Hide() end
    ui.body:SetHeight(math.max(1, ui.y + 2))
    positionActions()
end

function P.Render(snapshot, message, waiting)
    if not ui then createView() end
    local prev = data
    data, errorText, busy = snapshot, message, waiting
    if snapshot ~= prev then
        ui.recallItem, ui.recallMessage = nil, nil
        if prev and prev.op == "recall" and snapshot and snapshot.op == "interiors" then
            ui.recallMessage = text(prev.message)
        end
        -- The archive row describes the selected copy. Do not retain it across
        -- a different estimate or use the label of another compatible address.
        ui.storageOnly = nil
        if snapshot and snapshot.op == "quote" and prev and prev.op == "interiors"
            and snapshot.unitId == prev.unitId and snapshot.interiorId and snapshot.interiorId ~= "0" then
            for _, item in ipairs(prev.rows) do
                if item.interiorId == snapshot.interiorId then
                    ui.storageOnly = item.storageOnly == "1"
                    break
                end
            end
        end
        local sameAccess = prev and snapshot and views[prev.op] == renderAccess
            and views[snapshot.op] == renderAccess and prev.unitId == snapshot.unitId
        if not sameAccess then
            ui.returnVisit = prev and prev.op == "visit" and snapshot and snapshot.op == "access"
            ui.scroll:SetVerticalScroll(0)
            tab = "main"
        end
        if not sameAccess or snapshot.op == "grant" then
            ui.newKey:SetText("")
            ui.days:SetText("0")
        end
        if isList(snapshot) then
            if snapshot.op == "mine" then filter = "mine" end
            if snapshot.op == "open" and not prev then filter = "all" end
        end
        ui.shell:SetMinimized(false)
    end
    draw()
    if not ui.shell:IsShown() then ui.shell:Show() end
    return ui.shell.frame:IsVisible()
end

function P.Hide()
    data, chosen, errorText, busy = nil, nil, nil, false
    filter, tab, page = "all", "main", 1
    if not ui then return end
    ui.closing = true
    ui.shell:Hide()
    ui.card:SetScript("OnUpdate", nil)
    ui.rows, ui.quoteId, ui.searchActive, ui.storageOnly = nil, nil, nil, nil
    ui.recallItem, ui.recallMessage = nil, nil
    ui.search:SetText("")
    ui.newKey:SetText("")
    ui.closing = nil
end
