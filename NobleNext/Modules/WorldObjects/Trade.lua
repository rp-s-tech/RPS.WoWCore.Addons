local _, ns = ...
local Lib = ns.NNL
local Trade = {}
ns.DecorTrade = Trade

local U64, U32, MAX_BALANCE = "18446744073709551615", "4294967295", "1000000000000"
local ui, selected, request, offer, draft, payment, loaded, notice
local page, pages, vendor, rows = 1, 1, nil, {}
local retired = {}
local checkSequence = math.random(1, 1000000000)
local events = CreateFrame("Frame")
local render, browse, decide, propose, build, startStock

local function secret(value)
    return issecretvalue and issecretvalue(value)
end

-- Lua 5.1 on Windows can classify bytes of Russian UTF-8 names as %c.
local controls = "[%z" .. string.char(1) .. "-" .. string.char(31, 127) .. "]"
local function text(value)
    return not secret(value) and type(value) == "string" and value ~= ""
        and not value:find("|", 1, true) and not value:find(controls)
end

local function uint(value, limit, zero)
    return type(value) == "string" and ((zero and value == "0") or (value:match("^[1-9]%d*$")
        and (#value < #limit or (#value == #limit and value <= limit))))
end

local function number32(value)
    return uint(value, U32, true)
end

-- Player GUIDs, item keys, revisions and tickets can exceed Lua's exact integer range.
local function playerId(hex)
    if not hex or #hex > 16 then return end
    local digits = "0"
    for nibble in hex:gmatch(".") do
        local carry, result = tonumber(nibble, 16), ""
        for i = #digits, 1, -1 do
            local n = tonumber(digits:sub(i, i)) * 16 + carry
            result, carry = (n % 10) .. result, math.floor(n / 10)
        end
        digits = (carry > 0 and tostring(carry) or "") .. result
    end
    if digits ~= "0" then return digits end
end

local function target()
    local guid, me = UnitGUID("target"), UnitGUID("player")
    local name = UnitName("target")
    if not text(guid) or not text(me) or guid == me or not text(name) then return end
    local player = playerId(guid:match("^Player%-%d+%-(%x+)$"))
    local npc = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-%x+$")
    if player or uint(npc, U32) then return { guid = guid, name = name, player = player, npc = npc } end
end

local function selfWhisper(sender)
    if not text(sender) or not ns.Util.IsSelfSender(sender) then return false end
    local name, realm = UnitFullName("player")
    if not text(name) then return false end
    if sender == name then return true end
    if not text(realm) then realm = GetNormalizedRealmName and GetNormalizedRealmName() end
    return text(realm) and sender == name .. "-" .. realm:gsub(" ", "")
end

local function info(fn, ...)
    if not fn then return end
    local ok, result = pcall(fn, ...)
    if ok and not secret(result) and type(result) == "table" and (not canaccesstable or canaccesstable(result)) then
        return result
    end
end

local function catalog(row)
    local kind = Enum.HousingCatalogEntryType and Enum.HousingCatalogEntryType.Decor
    local data = kind and info(C_HousingCatalog and C_HousingCatalog.GetCatalogEntryInfoByRecordID, kind, tonumber(row.decor))
    row.name = data and text(data.name) and data.name or ("Декор #" .. row.decor)
    row.asset = data and not secret(data.asset) and data.asset
    row.icon = data and not secret(data.iconTexture) and data.iconTexture
    return row
end

local function showModel(row)
    if ui.displayed == row then return end
    ui.displayed = row
    local scene = ui.scene
    if scene then scene:Hide() end
    ui.icon:Hide()
    if not row then return end
    if scene and row.asset then
        -- Blizzard_HousingCatalogEntry uses scene 691 and a separate dye display.
        local ok, shown = pcall(function()
            scene:TransitionToModelSceneID(691, CAMERA_TRANSITION_TYPE_IMMEDIATE, CAMERA_MODIFICATION_TYPE_MAINTAIN, true)
            local actor = scene:GetActorByTag("decor")
            return actor and actor:SetModelByFileID(row.asset) ~= false
        end)
        if ok and shown then scene:Show() return end
    end
    ui.icon:SetTexture(row.icon or 134400)
    ui.icon:Show()
end

local function showDyes(row)
    for i, dot in ipairs(ui.swatches) do
        local id = row and row.dyes[i]
        local dye = id and id ~= "0" and info(C_DyeColor and C_DyeColor.GetDyeColorInfo, tonumber(id))
        local color = dye and not secret(dye.swatchColorStart) and dye.swatchColorStart
        dot:SetShown(row ~= nil)
        if color and color.GetRGB then dot:SetColorTexture(color:GetRGB())
        else dot:SetColorTexture(0.35, 0.32, 0.28, 1) end
    end
end

local function terms(price, fee, seller)
    local result = "Цена " .. price .. " жет.\nКомиссия " .. fee .. " жет."
    if seller then return result .. "\nПродавец получит " .. ("%.0f"):format(tonumber(price) - tonumber(fee)) .. " жет." end
    return result
end

local function show()
    if not ui then build() end
    ui.shell:SetMinimized(false)
    ui.shell:Show()
end

local function visible()
    return ui and ui.shell:IsShown() and not ui.shell:IsMinimized()
end

local function send(args)
    local ok, sent = pcall(ns.RunGmCommand, ".gdecor trade " .. args)
    return ok and sent ~= false
end

local function clear()
    rows, selected, request, draft, vendor = {}, nil, nil, nil, nil
    loaded, notice = false, nil
    page, pages = 1, 1
end

local function finish(message, refresh, expired)
    offer, payment = nil, nil
    clear()
    if refresh and visible() then
        return startStock({ result = message, expired = expired }, message .. " Обновляем склад...")
    end
    notice = message
    if ui then render() end
end

-- A transport timeout cannot establish the outcome of an accepted payment.
-- Leave only the read-only status check available until DONE or a fresh list.
local function requestError(message)
    if request and request.result then
        return finish(request.result .. " Не удалось обновить склад. Нажмите «Мой склад».")
    end
    if not payment and request and request.token then
        payment = { token = request.token, confirmed = false }
    end
    if not payment then return finish(message, request and (request.give or request.npc)) end
    request = nil
    render("Статус сделки пока неизвестен. Проверьте его через /nntrade.")
end

local function tick()
    if not request and not offer then events:SetScript("OnUpdate", nil) return end
    local now = GetTime()
    if request and now >= request.deadline then
        requestError("Ответ не получен. Перед новой попыткой проверьте склад и сообщения в чате.")
    elseif payment and not request then
        events:SetScript("OnUpdate", nil)
    elseif offer and not request then
        local left = math.ceil(offer.deadline - now)
        if left <= 0 then
            -- A late PENDING may still arrive if the recipient accepted just in time.
            retired[offer.token] = "expired"
            finish("Срок предложения истёк.", true, offer.token)
        elseif left ~= offer.left then
            offer.left = left
            local clock = ("%02d:%02d"):format(math.floor(left / 60), left % 60)
            if left <= 5 then clock = "|cffff6565" .. clock .. "|r" end
            ui.time:SetText("До конца предложения  " .. clock)
        end
    end
end

local function start(query, args, status)
    draft, request = nil, query
    query.deadline = GetTime() + 15
    events:SetScript("OnUpdate", tick)
    render(status)
    if not send(args) and request == query then requestError("Не удалось отправить запрос. Проверьте склад.") end
end

startStock = function(query, status)
    query.page, query.vendor = 1, "0"
    local args = "list 1"
    if query.check or query.expired then
        checkSequence = checkSequence % 4294967295 + 1
        query.nonce = tostring(checkSequence)
        args = args .. " " .. query.nonce
    end
    start(query, args, status)
end

local function checkPayment()
    if not payment or request then return end
    startStock({ check = payment.token }, "Проверяем статус сделки...")
end

-- A newer trade may be active when the previous DONE was lost. Switch only
-- after STATE names the new token and the same check receives a valid payload.
local function checked(token)
    return payment and request and request.check == payment.token and request.active == token
end

local function replacePayment(token)
    if payment and payment.token ~= token then
        retired[payment.token] = true
        offer = nil
    end
end

browse = function(shop, number, item)
    if request or offer or payment then return end
    local who = target()
    if shop and not (who and who.npc) then return render("Выберите торговца в мире.") end
    clear()
    local query = { item = item, page = number, vendor = shop and who.npc or "0", guid = shop and who.guid or nil }
    local args = item and ("item " .. item) or ((shop and "shop " or "list ") .. number)
    start(query, args, "Запрашиваем список у сервера...")
end

local function eligible(row, who)
    if not row or not who then return false end
    if row.id then return who.player or who.npc end
    return who.guid == vendor and row.stock ~= "0" and row.price ~= "0"
end

propose = function()
    if request or offer or payment or draft or not ui.shell:IsShown() then return end
    local row, who = selected, target()
    if row and row.stock == "0" then return end
    if not eligible(row, who) or who.guid ~= ui.target then return render("Снова проверьте выбранную цель.") end
    if who.npc then
        local args = row.id and ("sell " .. row.id) or ("buy " .. row.decor)
        return start({ npc = who.guid }, args .. " " .. row.rev .. " " .. who.npc, "Запрашиваем условия у торговца...")
    end
    local price = ui.price:GetText()
    if secret(price) or not number32(price) then return render("Укажите цену от 0 до 4294967295 жетонов.") end
    local fee = math.ceil(tonumber(price) / 20)
    local action = price == "0" and "Подарить" or "Предложить"
    local proposal = { row = row, guid = who.guid, price = price }
    draft = proposal
    render("Проверьте получателя, экземпляр и цену.")
    Lib.Confirm.Show({
        text = action .. " предмет «" .. row.name .. "» игроку " .. who.name .. "?\nЭкземпляр #" .. row.id
            .. "\nКаналы 0 / 1 / 2   " .. table.concat(row.dyes, " / ") .. "\n" .. terms(price, fee, true),
        acceptLabel = action, cancelLabel = "Отмена",
        onCancel = function()
            if draft == proposal then draft = nil render() end
        end,
        onAccept = function()
            if draft ~= proposal then return end
            draft = nil
            local current, value = target(), ui.price:GetText()
            if not ui.shell:IsShown() or not current or current.guid ~= proposal.guid or selected ~= proposal.row
                or secret(value) or value ~= proposal.price or request or offer or payment then
                return render("Цель или условия изменились. Проверьте предложение.")
            end
            start({ give = true }, "give " .. row.id .. " " .. row.rev .. " " .. who.player .. " " .. price,
                "Ожидаем резервирования предмета...")
        end,
    })
end

local function sameMerchant(who)
    return who and who.npc and who.guid == offer.npc and (not offer.vendor or offer.vendor == who.npc)
end

decide = function(accept)
    if request or payment or not offer or not ui.shell:IsShown() then return end
    if GetTime() >= offer.deadline then return tick() end
    if accept then
        if offer.side ~= "1" then return end
        if offer.kind >= 2 and not sameMerchant(target()) then
            return render("Торговец изменился. Отклоните предложение.")
        end
    end
    start({ token = offer.token }, (accept and "accept " or "cancel ") .. offer.token, "Ждём ответа сервера...")
end

local function readPage(data)
    local q = request
    if not q or not q.vendor or (q.check and not checked("0")) or (q.expired and q.active ~= "0") then return end
    local verb = data[1]
    if verb == "LIST" and #data == 4 and not q.rows and data[4] == q.vendor
        and uint(data[2], U32) and uint(data[3], U32) and tonumber(data[2]) <= tonumber(data[3])
        and (q.item or tonumber(data[2]) == q.page) then
        q.rows, q.keys, q.page, q.pages = {}, {}, tonumber(data[2]), tonumber(data[3])
        return
    end
    if not q.rows then return end
    if verb == "END" and #data == 1 then
        local who = target()
        if q.guid and (not who or who.guid ~= q.guid) then return requestError("Торговец изменился. Запросите товары заново.") end
        if q.item and not q.keys[q.item] then return requestError("Этот экземпляр больше недоступен. Обновите склад.") end
        if q.check then
            retired[q.check] = true
            payment, offer = nil, nil
        end
        rows, page, pages, vendor, selected = q.rows, q.page, q.pages, q.guid, q.keys[q.item]
        loaded, notice = true, q.result
        request = nil
        ui.price:SetText("0")
        return render(q.check and "На сервере нет активной сделки. Сверьте склад и баланс жетонов.")
    end
    local row
    if verb == "ITEM" and q.vendor == "0" and #data == 7 and uint(data[2], U64) and uint(data[3], U64)
        and uint(data[4], U32) and number32(data[5]) and number32(data[6]) and number32(data[7]) then
        row = { id = data[2], rev = data[3], decor = data[4], dyes = { data[5], data[6], data[7] } }
    elseif verb == "PRODUCT" and q.vendor ~= "0" and #data == 6 and uint(data[2], U32) and uint(data[3], U32)
        and uint(data[4], MAX_BALANCE) and uint(data[5], MAX_BALANCE, true) and number32(data[6]) then
        row = { decor = data[2], rev = data[3], price = data[4], buyback = data[5], stock = data[6], dyes = { "0", "0", "0" } }
    end
    if not row or #q.rows >= 8 or q.keys[row.id or row.decor] then
        return requestError("Получен неполный список. Обновите его.")
    end
    q.keys[row.id or row.decor] = row
    q.rows[#q.rows + 1] = catalog(row)
end

local function readOffer(d)
    local recovering = checked(d[2]) and (not payment.confirmed or payment.token ~= d[2])
    if #d ~= 13 or ((offer or payment) and not recovering) or not uint(d[2], U64) or retired[d[2]] or not d[3]:match("^[0-3]$")
        or not d[4]:match("^[01]$") or not text(d[5]) or not uint(d[6], U64, d[3] == "2")
        or not uint(d[7], U32) or not number32(d[8]) or not number32(d[9]) or not number32(d[10])
        or not uint(d[11], MAX_BALANCE, true) or not uint(d[12], MAX_BALANCE, true) or not uint(d[13], U32) then return end
    local kind, side = tonumber(d[3]), d[4]
    if (kind >= 2 and side ~= "1") or (kind == 2) ~= (d[6] == "0") or tonumber(d[12]) > tonumber(d[11])
        or (kind == 0) ~= (d[11] == "0") or (kind ~= 1 and d[12] ~= "0") then return end
    replacePayment(d[2])
    local who = target()
    local npc = kind >= 2 and ((offer and offer.npc) or (request and request.npc) or (who and who.npc and who.guid))
    local closed = ui and not visible() and (request or offer or payment)
    clear()
    payment = nil
    offer = catalog({ token = d[2], kind = kind, side = side, other = d[5], vendor = d[5]:match("^НИП (%d+)$"),
        id = d[6], decor = d[7],
        dyes = { d[8], d[9], d[10] }, price = d[11], fee = d[12], deadline = GetTime() + tonumber(d[13]), npc = npc })
    if not closed then show() end
    events:SetScript("OnUpdate", tick)
    render()
    tick()
end

local reasons = {
    FUNDS = "Сервер отклонил сделку. Недостаточно жетонов.",
    EXPIRED = "Срок предложения истёк.",
    DECLINED = "Получатель отказался от предложения.",
    CANCELLED = "Предложение отменено. Резерв снят.",
    REJECTED = "Сервер отклонил сделку. Проверьте условия обмена и наличие предмета.",
    UNAVAILABLE = "Предложение недоступно. Проверьте расстояние до участника и доступ к обмену.",
}

local function outcome(d)
    if #d == 3 then
        if d[3] == "1" then return "Сделка завершена." end
        -- Older servers sent no reason. A confirmed payment cannot be cancelled by a player.
        if d[3] == "0" then
            return payment and payment.token == d[2] and payment.confirmed
                and "Сервер отклонил сделку. Подробности в чате." or "Сделка отменена."
        end
    elseif #d == 4 and d[3] == "0" then
        -- Only the buyer receives FUNDS. Never infer it from another participant's result.
        if d[4] == "FUNDS" and offer and offer.token == d[2] then
            return reasons.FUNDS .. " Цена " .. offer.price .. " жет."
        end
        return reasons[d[4]]
    end
end

ns.RegisterAddonPrefix("NN_DTRADE", function(_, body, channel, sender)
    if secret(channel) or channel ~= "WHISPER" or not selfWhisper(sender) or secret(body)
        or type(body) ~= "string" or #body > 255 or body:find(controls) then return end
    local d = {}
    for value in (body .. "|"):gmatch("([^|]*)|") do d[#d + 1] = value end
    local verb = d[1]
    if verb == "STATE" and #d == 3 and request and request.nonce == d[2] and not request.active
        and uint(d[3], U64, true) then
        request.active = d[3]
    elseif verb == "OFFER" then
        readOffer(d)
    elseif verb == "PENDING" and #d == 2 and uint(d[2], U64) and retired[d[2]] ~= true then
        if checked(d[2]) then
            replacePayment(d[2])
        elseif (request and request.check) or (payment and payment.token ~= d[2]) or (offer and offer.token ~= d[2]) then
            return
        end
        clear()
        payment = { token = d[2], confirmed = true }
        if not ui then show() end
        render()
    elseif verb == "DONE" and uint(d[2], U64) then
        local message = outcome(d)
        if not message or retired[d[2]] == true then return end
        retired[d[2]] = true
        local active = payment or offer
        -- Resume can return DONE instead of LIST after /reload or a local expiry.
        -- Only STATE for this request can distinguish the latter from a late DONE.
        local restoring = request and request.vendor == "0" and not request.item and not request.rows
            and (not request.result or (request.expired == d[2] and request.active == d[2]))
        if request and request.check and request.active then
            if not checked(d[2]) then return end
            replacePayment(d[2])
        elseif active and active.token ~= d[2] or not active and not restoring then
            return
        end
        finish(message, true)
    elseif verb == "ERR" and request then
        if request.token and #d == 2 and d[2] == request.token and not payment then
            finish("Сервер отклонил действие. Подробности в чате.", true)
        elseif body == "ERR" and not request.token then
            requestError("Запрос отклонён. Подробности в чате.")
        end
    elseif verb == "LIST" or verb == "ITEM" or verb == "PRODUCT" or verb == "END" then
        readPage(d)
    end
end, { key = "decorTrade" })

local kinds = { [0] = "Подарок", "Продажа игроку", "Покупка у НИП", "Продажа НИП" }

local function displayTerms(row, who)
    if offer then
        local selling = offer.kind == 3 or offer.side == "0"
        local me = UnitName("player")
        if not text(me) then me = "Вы" end
        local peer = offer.vendor and sameMerchant(who) and who.name or offer.other
        ui.party:SetText(selling and (me .. "  ->  " .. peer) or (peer .. "  ->  " .. me))
        ui.terms:SetText(terms(offer.price, offer.fee, offer.kind == 1))
        if offer.side == "0" then return "Ожидаем решения получателя. Предмет зарезервирован." end
        if offer.kind == 3 then return "Торговец выкупит этот экземпляр вместе с окраской." end
        if offer.kind == 0 then return "Подарок поступит на ваш личный склад бесплатно." end
        return "При подтверждении с персонажа спишут " .. offer.price .. " жет."
    end
    if not row then return end
    if not row.id then
        local buyback = row.buyback == "0" and "Выкуп недоступен" or ("Выкуп " .. row.buyback .. " жет.")
        ui.terms:SetText("Цена " .. row.price .. " жет.\n" .. buyback .. "\nВ наличии " .. row.stock)
        if not who or who.guid ~= vendor then return "Торговец изменился. Откройте список товаров заново." end
        ui.party:SetText("Торговец  *  " .. who.name)
        if row.stock == "0" then return "Товар закончился. Обновите список через «Товары НИП»." end
        return "Перед покупкой сервер предложит проверить окончательную цену."
    end
    if not who then return "Выберите другого игрока или торговца своей целью." end
    if who.npc then
        ui.party:SetText("Торговец  *  " .. who.name)
        ui.terms:SetText("Цена выкупа появится перед подтверждением.\nТорговцу перейдёт и окраска экземпляра.")
        return "Запрос цены не списывает предмет."
    end
    ui.party:SetText("Получатель  *  " .. who.name)
    local price = ui.price:GetText()
    if secret(price) or not number32(price) then return "Введите целое число от 0 до 4294967295." end
    ui.terms:SetText(terms(price, math.ceil(tonumber(price) / 20), true))
    return "Нулевая цена означает подарок. За продажу удерживается 5% с округлением вверх."
end

render = function(status)
    local who, row = target(), offer or selected
    local idle = not payment and not offer and not request and not draft
    ui.target = who and who.guid
    ui.stock:SetEnabledEx(idle)
    ui.shop:SetEnabledEx(idle and who and who.npc ~= nil, "Выберите торговца своей целью.")
    ui.stock:SetActiveState(not vendor and not offer and not payment)
    ui.shop:SetActiveState(vendor ~= nil)
    ui.prev:SetEnabledEx(idle and page > 1)
    ui.next:SetEnabledEx(idle and page < pages)
    ui.page:SetText(page .. " / " .. pages)
    ui.empty:SetText(#rows == 0 and ((offer or payment) and "Пока предложение активно, другой предмет выбрать нельзя."
        or request and "Загрузка..." or not loaded and "Список не загружен."
        or vendor and "Нет товаров." or "Нет доступных экземпляров.") or "")
    for i, button in ipairs(ui.items) do
        local item = rows[i]
        button:SetShown(item ~= nil)
        if item then
            button:SetText(item.name)
            button.detail:SetText(item.id and ("#" .. item.id) or (item.price .. " жет."))
            button:SetEnabledEx(idle)
            button:SetActiveState(item == selected)
        end
    end
    ui.title:SetText(payment and "Ожидаем результат" or offer and kinds[offer.kind] or vendor and "У торговца" or "Личный экземпляр")
    ui.name:SetText(row and row.name or payment and "" or "Выберите предмет слева")
    ui.item:SetText(row and ("Модель #" .. row.decor .. (row.id and row.id ~= "0" and ("\nЭкземпляр #" .. row.id) or "")) or "")
    ui.colors:SetText(row and ("Каналы 0 / 1 / 2     " .. table.concat(row.dyes, " / ")) or "")
    ui.caption:SetText(row and "Базовая модель" or "")
    showModel(row)
    showDyes(row)
    ui.party:SetText("")
    ui.terms:SetText("")
    local hint = displayTerms(row, who)
    local soldOut = row and row.stock == "0"
    local pricing = not offer and row and row.id and who and who.player ~= nil
    ui.price:SetShown(not not pricing)
    ui.priceLabel:SetShown(not not pricing)
    ui.price:SetEnabled(idle)
    ui.propose:SetShown(not offer and row ~= nil)
    ui.propose:SetText(soldOut and "Нет в наличии" or row and not row.id and "Купить"
        or (who and who.npc and "Продать НИП" or "Предложить"))
    ui.propose:SetEnabledEx(idle and eligible(row, who) and true or false, soldOut and hint or nil)
    ui.accept:SetShown(not payment and offer ~= nil and offer.side == "1")
    ui.accept:SetEnabledEx(not payment and not request and offer and (offer.kind < 2 or sameMerchant(who)))
    ui.cancel:SetShown(not payment and offer ~= nil)
    ui.cancel:SetEnabledEx(not payment and not request and offer ~= nil)
    ui.check:SetShown(payment ~= nil)
    ui.check:SetEnabledEx(payment ~= nil and not request)
    ui.time:SetShown(payment ~= nil or (offer ~= nil and not request))
    if payment then
        ui.time:SetText("Сделка #" .. payment.token)
        hint = payment.confirmed and "Сервер завершает расчёт. Проверьте статус через /nntrade. Повторно платить не нужно."
            or "Ответ не получен. Проверьте статус через /nntrade."
    end
    ui.status:SetText(status or notice or hint or "Выберите экземпляр на складе или возьмите торговца в цель и откройте «Товары НИП».")
end

build = function()
    local shell = Lib.Window.Create({
        name = "NobleNextDecorTrade", title = "Обмен декором", width = 720, height = 560,
        resizable = false, strata = "DIALOG",
    })
    local host = shell:GetContent()
    ui = { shell = shell, items = {}, swatches = {} }
    local function label(parent, x, y, width, height, font)
        local f = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
        f:SetPoint("TOPLEFT", x, -y)
        f:SetSize(width, height)
        f:SetJustifyH("LEFT")
        f:SetJustifyV("TOP")
        f:SetWordWrap(true)
        return f
    end
    local function button(parent, text, x, y, width, tone, click, height)
        local b = Lib.Widgets.CreateButton(parent, {
            text = text, width = width, height = height or 28, onClick = click,
            variant = tone == "danger" and "danger" or "secondary",
        })
        b:SetPoint("TOPLEFT", x, -y)
        if ns.SetActionTone then ns.SetActionTone(b, tone) end
        return b
    end
    ui.stock = button(host, "Мой склад", 10, 10, 130, "editor", function() browse(false, 1) end)
    ui.shop = button(host, "Товары НИП", 146, 10, 130, "editor", function() browse(true, 1) end)
    ui.empty = label(host, 18, 65, 244, 125)
    for i = 1, 8 do
        local b = button(host, "", 10, 48 + (i - 1) * 44, 266, "info", function()
            if request or offer or draft or not rows[i] then return end
            selected, notice = rows[i], nil
            ui.price:SetText("0")
            render()
        end, 41)
        -- Native buttons disable word wrapping. Keep the unique key on its own line.
        local title = b:GetFontString()
        if title then
            title:ClearAllPoints()
            title:SetPoint("TOPLEFT", 5, -4)
            title:SetPoint("TOPRIGHT", -5, -4)
        end
        b.detail = label(b, 5, 23, 256, 16, "GameFontHighlightSmall")
        b.detail:SetJustifyH("CENTER")
        Lib.Widgets.SetTooltip(b, function()
            local item = rows[i]
            if item then return item.name, "Модель #" .. item.decor .. "   *   " .. table.concat(item.dyes, " / ") end
        end)
        ui.items[i] = b
    end
    local function turn(step)
        local number = page + step
        if number >= 1 and number <= pages then browse(vendor ~= nil, number) end
    end
    ui.prev = button(host, "Назад", 10, 409, 82, "info", function() turn(-1) end)
    ui.next = button(host, "Далее", 194, 409, 82, "info", function() turn(1) end)
    ui.page = label(host, 94, 415, 98, 22)
    ui.page:SetJustifyH("CENTER")
    ui.status = label(host, 15, 452, 660, 43, "GameFontNormal")

    local card = CreateFrame("Frame", nil, host, "BackdropTemplate")
    card:SetPoint("TOPLEFT", 286, -10)
    card:SetSize(392, 428)
    Lib.Theme.Apply(card, "card")
    ui.title = label(card, 15, 14, 360, 20, "GameFontNormalLarge")
    ui.name = label(card, 144, 48, 233, 57, "GameFontNormal")
    ui.item = label(card, 144, 109, 233, 54, "GameFontHighlightSmall")
    ui.caption = label(card, 14, 157, 125, 18, "GameFontDisableSmall")
    ui.icon = card:CreateTexture(nil, "ARTWORK")
    ui.icon:Hide()
    ui.icon:SetPoint("TOPLEFT", 31, -59)
    ui.icon:SetSize(76, 76)
    local ok, scene = pcall(CreateFrame, "ModelScene", nil, card, "NonInteractableModelSceneMixinTemplate")
    if ok and scene then
        ui.scene = scene
        scene:SetPoint("TOPLEFT", 12, -38)
        scene:SetSize(116, 116)
        scene:Hide()
    end
    ui.colors = label(card, 15, 186, 296, 34)
    for i = 1, 3 do
        local dot = card:CreateTexture(nil, "ARTWORK")
        dot:SetPoint("TOPLEFT", 292 + i * 22, -185)
        dot:SetSize(16, 16)
        ui.swatches[i] = dot
    end
    ui.party = label(card, 15, 222, 360, 43, "GameFontNormal")
    ui.priceLabel = label(card, 15, 269, 175, 20)
    ui.priceLabel:SetText("Цена в жетонах")
    ui.price = Lib.Widgets.CreateEditBox(card, { width = 162, height = 27, numeric = true, text = "0" })
    ui.price:SetPoint("TOPLEFT", 191, -262)
    ui.price:HookScript("OnTextChanged", function(_, user)
        if user and not request and not offer then draft = nil render() end
    end)
    ui.terms = label(card, 15, 306, 364, 59)
    ui.time = label(card, 15, 269, 360, 22, "GameFontNormal")
    ui.propose = button(card, "Предложить", 189, 381, 184, "transfer", propose)
    ui.accept = button(card, "Принять", 16, 381, 162, "transfer", function() decide(true) end)
    ui.cancel = button(card, "Отказаться", 194, 381, 179, "danger", function() decide(false) end)
    ui.check = button(card, "Проверить статус", 189, 381, 184, "info", checkPayment)
    shell.frame:HookScript("OnHide", function()
        draft = nil
        ui.price:ClearFocus()
    end)
end

function Trade.Open(itemId, shop)
    if secret(itemId) then return end
    if type(itemId) == "number" and itemId <= 9007199254740991 and itemId % 1 == 0 then
        itemId = ("%.0f"):format(itemId)
    end
    if itemId ~= nil and not uint(itemId, U64) then return ns.PrintError("Введите /nntrade [ID экземпляра] или /nntrade shop.") end
    show()
    if payment then return checkPayment() end
    if request then return end
    if offer then return render() end
    draft = nil
    browse(shop, 1, itemId)
end

ns.RegisterSlashCommand("NNTRADE", function(value)
    if secret(value) then return end
    local args = (value or ""):match("^%s*(.-)%s*$")
    if args == "shop" then return Trade.Open(nil, true) end
    Trade.Open(args ~= "" and args or nil)
end, "nntrade")

events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:RegisterEvent("PLAYER_LEAVING_WORLD")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LEAVING_WORLD" then
        if payment or (request and request.token) then requestError()
        else finish("После перехода обновите склад.") end
        if ui then ui.shell:Hide() end
    elseif ui and ui.shell:IsShown() and not request then
        draft = nil
        render()
    end
end)
