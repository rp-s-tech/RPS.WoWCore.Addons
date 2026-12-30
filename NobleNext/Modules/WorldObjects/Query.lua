-- Read-only workshop requests use the native command channel. Never infer a
-- reply boundary from timing or hide unrelated CHAT_MSG_SYSTEM messages.
local _, ns = ...
if ns.QueryWorldDecor then return end
local PREFIX, U32, U64 = "TrinityCore", "4294967295", "18446744073709551615"
-- Exact UTF-8 punctuation from the server wire format, never drawn as labels.
local BULLET, DASH = string.char(226,128,162), string.char(226,128,148)
-- Windows locales can classify UTF-8 continuation bytes as %c. Reject ASCII controls only.
local CONTROLS = "[%z" .. string.char(1) .. "-" .. string.char(31, 127) .. "]"
local INVALID = "Не удалось разобрать ответ сервера. Обновите список."
local alphabet = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
local sequence, issued = math.random(0, 62^3 - 1), 0
local pending = {}

local function text(value)
    if issecretvalue and issecretvalue(value) then return "" end
    return type(value) == "string" and value or ""
end

local function positive(value, limit)
    return value and value:match("^[1-9]%d*$") and (#value < #limit or (#value == #limit and value <= limit))
end

local function validDyes(value)
    if not value then return false end
    for channel in value:gmatch("%d+") do
        if channel ~= "0" and not positive(channel, U32) then return false end
    end
    return true
end

local function validLayers(value)
    if not value or #value > 86 or value:find("^%+") or value:find("%+$") or value:find("%+%+") then return false end
    local last = 0
    for index in value:gmatch("%d+") do
        if not positive(index, "32") or tonumber(index) <= last then return false end
        last = tonumber(index)
    end
    return true
end

local function request(query)
    if #query > 32 then return end
    if query == "target" then return {} end
    if query == "near 15" or query == "near 50" or query == "near 100" then
        return { radius = query:sub(6) }
    end
    local id = query:match("^info (%d+)$")
    if positive(id, U64) then return { id = id } end
    local entry, page = query:match("^stock (%d+) (%d+)$")
    if (entry == "0" or positive(entry, U32)) and positive(page, U32) then
        return { entry = entry, page = page }
    end
end

-- Only a complete server link can enable a control. Its label is never data.
local revisionActions = {
    duplicate=true, ["return"]=true, store=true, bring=true, convertgo=true, convertdecor=true,
    convertgogroup=true, convertdecorgroup=true, tools=true,
}

local function readLinks(row, value)
    local plain = ns.UnwrapDecorLinks(value):gsub("|Haddon:NobleNext:gdecor:([a-z]+):([%d:]+)|h%[[^|%]]+%]|h", function(key, fields)
        if not row.revision then
            if (key == "add" or key == "trade") and fields == row.entry .. ":" .. row.id then row.actions[key] = true end
        elseif key == "info" and fields == row.id then
            row.actions.info = true
        elseif revisionActions[key] and fields == row.id .. ":" .. row.revision then
            row.actions[key] = true
        end
        return ""
    end)
    return not plain:find("|", 1, true)
end

local sources = { "личная коллекция", "прежний режим", "служебная модель", "служебный каталог", "без экземпляра коллекции" }
local function placement(row, value, req)
    row.id, row.revision, row.distance, row.entry, value =
        value:match("^ID (%d+) " .. BULLET .. " ревизия (%d+) " .. BULLET .. " (%d+%.%d) м Декор entry (%d+) (.+)$")
    if not positive(row.revision, U64) or (req.id and row.id ~= req.id)
        or tonumber(row.distance) > tonumber(req.radius or "100") then return end
    -- Names may themselves contain «quotes». Require the next field as well.
    local name, go, owner = value:match("^«([^|]-)» Форма GO " .. BULLET .. " entry (%d+) Владелец (.+)$")
    if go and not positive(go, U32) then return end
    if not name then name, owner = value:match("^«([^|]-)» Владелец (.+)$") end
    if not name then return end
    row.name, row.go = name, go
    row.owner, row.ownerGuid, value = owner:match("^([^|]-) %(GUID (%d+)%) (.+)$")
    if not positive(row.ownerGuid, U64) or row.owner == "" then return end
    for _, source in ipairs(sources) do
        if value:sub(1, #source + 1) == source .. " " then
            row.source, value = source, value:sub(#source + 2)
            break
        end
    end
    if not row.source then return end
    if not req.radius then
        -- Authoritative class from InspectDecor. A display name may be translated.
        local model = value:match("^([A-Z0-9]+) " .. BULLET .. " FileDataID %d+ ")
        if model == "M2" or model == "WMO" then row.modelType = model end
        row.dyes, row.map, row.phase, value = value:match("^[^|]-Красители по каналам (%d+ / %d+ / %d+) Карта (%d+) " .. BULLET .. " фаза (%d+) (.+)$")
        if not validDyes(row.dyes) then return end
        row.scale = value:match(" Масштаб (%d+%.%d+)%.")
        row.parent, row.children = value:match(" Опора ([^%. ]+)%. Прикреплено напрямую (%d+)%.")
        if row.parent and row.parent ~= "нет" and not positive(row.parent, U64) then return end
    end
    row.layers, value = (value .. " "):match("^Слои ([%d+]+) (.*)$")
    return validLayers(row.layers) and readLinks(row, value)
end

local function stock(row, value, req)
    row.id, row.entry, row.name, row.dyes, value =
        (value.." "):match("^ID склада (%d+) " .. BULLET .. " entry (%d+) «([^|]-)» Красители (%d+ / %d+ / %d+) (.*)$")
    return row.id and (req.entry == "0" or req.entry == row.entry) and validDyes(row.dyes) and readLinks(row, value)
end

-- Exact standalone diagnostics from InspectDecor, ExplainPair and ExplainSource.
-- Only revision-bound links enable actions. A diagnostic is display text only.
local FOREIGN = "Чужое размещение. Изменять его может только персонаж-владелец."
local conversionHints = {
    ["Для этой модели нет однозначной разрешённой пары GO. Совпадения по файлу недостаточно."] = "Для этой модели нет однозначного соответствия GO.",
    ["Совместимая пара GO и декора недоступна. До её восстановления предмет останется на месте."] = "Для этого GO сейчас нет совместимого декора.",
    ["Для смены формы задайте в редакторе масштаб от 0,1 до 3."] = true,
    ["Модель недоступна для смены формы и возврата."] = true,
    [FOREIGN] = "Изменить предмет может только его владелец.",
    ["Это личное размещение. Выключите режим ГМ через .gm off и снова откройте участок .worldsettings."] = "Личный предмет. Выключите режим ГМ и заново откройте участок.",
    ["Нужны служебная библиотека, .gm on и новый участок .worldsettings владельца."] = "Служебный предмет. Включите режим ГМ и заново откройте участок.",
    ["Преобразование постоянных GO отключено на сервере."] = true,
    ["Нужны уровень ГМ, право 3115 и доступ к .gobject add. Для служебного декора также нужно право 3116."] = "Для создания GO нужны права ГМ на установку и смену формы.",
    ["Для смены формы требуется право 3115."] = true,
    ["Для всей группы нужны права на конвертацию, .gobject add, .gobject group create (3010) и add (3012)."] = "Для всей группы нужны права на создание GO и управление группами.",
    ["Нужен свой участок .worldsettings в той же фазе и тех же слоях рядом с предметом."] = "Проверьте границы участка, фазу и слои предмета.",
    ["Идёт сохранение. После него сверьте ревизию."] = "Идёт сохранение. Обновите карточку чуть позже.",
    ["Изменения временно недоступны. Хранилище работает только для чтения."] = "Хранилище временно доступно только для чтения.",
}

local function detailNote(lines, actions)
    local hint
    for _, line in ipairs(lines) do
        if line:match("^Снятие [^|]+ разорвёт [^|]+$") then return line end
        local reason = conversionHints[line]
        if reason and not hint then hint = reason == true and line or reason end
    end
    if actions.convertgo or actions.convertdecor or actions.convertgogroup or actions.convertdecorgroup then return "" end
    return hint or ""
end

-- Line::Add may wrap between any two fields (96 characters or 255 bytes).
-- Every Summary and stock copy starts on its own line.
local function parse(req)
    local first = req.lines[1] or ""
    if first == "" or first:find("|", 1, true) then return nil, INVALID end
    local count, start, note = 1, 1, ""
    if req.radius then
        local radius, shown, total = first:match("^Мировой декор в радиусе (%d+) м%. Показано (%d+) из (%d+)%.$")
        if not radius then return nil, first end
        if radius ~= req.radius or (total ~= "0" and not positive(total, U32))
            or tonumber(shown) ~= math.min(20, tonumber(total)) then return nil, INVALID end
        count, start, note = tonumber(shown), 2, first
    elseif req.page then
        if first == "На вашем складе нет подходящих окрашенных копий."
            or first == "На складе Battle.net нет свободных экземпляров по этому запросу." then
            if #req.lines == 1 then return {}, first end
            return nil, INVALID
        end
        local total = first:match("^На складе Battle%.net по запросу (%d+) шт%. ")
            or first:match("^Окрашенных копий на вашем складе по запросу " .. DASH .. " (%d+)%. ")
        if not total then return nil, first end
        local page, pages = first:match("Страница (%d+) из (%d+)%.$")
        if page ~= req.page or not positive(total, U32) or tonumber(pages) ~= math.ceil(tonumber(total) / 20)
            or tonumber(page) > tonumber(pages) then return nil, INVALID end
        count, start, note = math.min(20, tonumber(total) - (tonumber(page) - 1) * 20), 2, first
    elseif not first:match("^ID ") then
        return nil, first
    end
    local rows, seen = {}, {}
    local read = req.page and stock or placement
    local pattern = req.page and "^ID склада " or "^ID %d+ "
    while start <= #req.lines do
        if #rows >= count or not req.lines[start]:match(pattern) then return nil, INVALID end
        local last = start
        while req.lines[last + 1] and not req.lines[last + 1]:match(pattern) do last = last + 1 end
        local row = { actions = {} }
        if not read(row, table.concat(req.lines, " ", start, last), req) or not positive(row.id, U64)
            or not positive(row.entry, U32) or row.name == "" or seen[row.id] then return nil, INVALID end
        seen[row.id], rows[#rows + 1] = true, row
        start = last + 1
    end
    if #rows ~= count then return nil, INVALID end
    if not req.radius and not req.page then
        local row = rows[1]
        for _, line in ipairs(req.lines) do
            if line == FOREIGN then
                row.foreign, row.actions = true, {}
                break
            end
        end
        note = detailNote(req.lines, row.actions)
    end
    return rows, note
end

-- One request per window. Both windows share the same unique echo sequence.
local function scopeKey(scope)
    if scope == nil then return "workshop" end
    if text(scope) == "context" then return "context" end
end

local function finish(req, rows, note)
    if pending[req.scope] ~= req then return end
    pending[req.scope] = nil
    req.callback(rows, note)
end

local function selfWhisper(channel, sender)
    if text(channel) ~= "WHISPER" or text(sender) == "" or not ns.Util.IsSelfSender(sender) then return false end
    local realm = sender:match("^[^-]+%-(.+)$")
    return not realm or (GetNormalizedRealmName and realm:gsub("%s+", "") == text(GetNormalizedRealmName()))
end

local function receive(prefix, message, channel, sender)
    if not next(pending) or text(prefix) ~= PREFIX then return end
    local echo = text(message):sub(2, 5)
    local req = pending.workshop
    if not req or req.echo ~= echo then req = pending.context end
    if not req or req.echo ~= echo or not selfWhisper(channel, sender) then return end
    if text(UnitGUID("player")) ~= req.character then return finish(req, nil, "Персонаж изменился.") end
    local op, body = message:sub(1, 1), message:sub(6)
    if op ~= "m" and body ~= "" then return finish(req, nil, INVALID) end
    if op == "a" and not req.ack then
        req.ack = true
    elseif not req.ack then
        finish(req, nil, INVALID)
    elseif op == "m" then
        req.bytes = req.bytes + #body
        if #req.lines >= 160 or req.bytes > 32768 or #body == 0 or #body > 1024 or body:find(CONTROLS) then
            return finish(req, nil, INVALID)
        end
        req.lines[#req.lines + 1] = body
    elseif op == "o" then
        finish(req, parse(req))
    elseif op == "f" then
        finish(req, nil, "Сервер отклонил запрос декора.")
    else
        finish(req, nil, INVALID)
    end
end

function ns.CancelWorldQuery(scope)
    local key = scopeKey(scope)
    if key then pending[key] = nil end
end

function ns.QueryWorldDecor(query, callback, scope)
    if type(callback) ~= "function" then return false end
    local key = scopeKey(scope)
    local req = request(text(query))
    if not key or not req then
        callback(nil, "Проверьте параметры запроса декора.")
        return false
    end
    pending[key] = nil
    local name = text(UnitName("player"))
    req.character = text(UnitGUID("player"))
    if name == "" or req.character == "" or not C_ChatInfo or not C_ChatInfo.SendAddonMessage
        or not C_Timer or not C_Timer.After or issued >= 62^3 then
        callback(nil, "Запрос недоступен. Обновите интерфейс.")
        return false
    end
    -- Reserve a separate echo range from object search (!), layers and transmog (~).
    issued, sequence = issued + 1, (sequence + 1) % 62^3
    local parts, n = { "#" }, sequence
    for i = 4, 2, -1 do
        local digit = n % 62 + 1
        parts[i], n = alphabet:sub(digit, digit), math.floor(n / 62)
    end
    req.echo, req.callback, req.lines, req.bytes = table.concat(parts), callback, {}, 0
    req.scope = key
    pending[key] = req
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, "i"..req.echo.."gdecor "..query, "WHISPER", name)
    local codes = Enum and Enum.SendAddonMessageResult
    if not ok or result == false or (type(result) == "number" and result ~= (codes and codes.Success or 0)) then
        finish(req, nil, "Не удалось отправить запрос декора.")
        return false
    end
    C_Timer.After(10, function() finish(req, nil, "Сервер не ответил. Обновите список.") end)
    return true
end

ns.RegisterAddonPrefix(PREFIX, receive, { key = "world-decor-query" })

-- A remote inspection never reuses the AIO menu or its mutable selection.
ns.RegisterAddonPrefix("NN_WPLOT", function(_, body, channel, sender)
    local spawn, entry, model = text(body):match("^INSPECT|(%d+)|(%d+)|([A-Z0-9]+)$")
    if positive(spawn, U64) and positive(entry, U32) and (model == "M2" or model == "WMO")
        and selfWhisper(channel, sender) then
        ns.OpenWorldInspection(spawn, entry, model)
    end
end, { key = "world-go-inspect" })
