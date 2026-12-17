-- One AIO channel for player views and the optional GM extension.
local _, ns = ...
local R = {}
ns.Reputation = R

-- Display only. Keep original server strings for editing and persistence.
local punctuation = {
    [string.char(194,160)] = " ", [string.char(194,183)] = "/",
    [string.char(226,128,162)] = "/", [string.char(226,128,166)] = "...",
    [string.char(226,128,175)] = " ", [string.char(226,136,146)] = "-",
    [string.char(226,134,144)] = "<-", [string.char(226,134,146)] = "->",
    [string.char(226,156,147)] = "[x]", [string.char(226,156,148)] = "[x]",
}
-- U+2010 through U+2015 include nonbreaking hyphens, en and em dashes.
for byte = 144, 149 do punctuation[string.char(226,128,byte)] = "-" end

function R.DisplayText(text)
    return (text:gsub("[|%c]", " "):gsub("[\194-\244][\128-\191]*", punctuation))
end

local ratings = { [0] = "Без оценки", "Ненависть", "Враждебность", "Неприязнь", "Равнодушие",
    "Дружелюбие", "Уважение", "Почтение", "Превознесение" }
local errors = {
    forbidden = "Недостаточно прав.",
    invalid = "Проверьте введённые данные.",
    unavailable = "Сведения о репутации временно недоступны.",
    not_found = "Персонаж не найден.",
    conflict = "Сведения изменились. Обновите дело перед сохранением.",
    rate_limit = "Слишком много запросов. Подождите несколько секунд.",
    invalid_target = "Выберите видимого персонажа рядом с вами.",
    request_conflict = "Запрос уже использован для другого действия.",
    timeout = "Сервер не ответил. Повторите запрос позже.",
}
function R.RatingName(value) return ratings[value] or ratings[0] end
function R.ErrorText(code) return errors[code] or errors.unavailable end

local session = math.random(100000, 999999)
function R.RequestId()
    return "rep-" .. session .. "-" .. ns.RPSClient.RequestId()
end

-- A player counter can exceed the exact integer range of Lua doubles.
function R.TargetGuid(unit)
    local guid = ns.RPSClient.SafeGuid(unit)
    local own = ns.RPSClient.SafeGuid("player")
    if not guid or not own then return nil end
    local realm, hex = guid:match("^Player%-(%d+)%-(%x+)$")
    -- Requests carry only a low counter. Never resolve a visitor against
    -- a local character who happens to have the same counter.
    if not hex or #hex > 16 or realm ~= own:match("^Player%-(%d+)%-") then return nil end
    local digits = "0"
    for i = 1, #hex do
        local carry, result = tonumber(hex:sub(i, i), 16), ""
        for j = #digits, 1, -1 do
            local value = tonumber(digits:sub(j, j)) * 16 + carry
            result = (value % 10) .. result
            carry = math.floor(value / 10)
        end
        digits = carry > 0 and (carry .. result) or result
    end
    if digits ~= "0" then return digits end
end

local MAX_ROWS = 1024
local bound, pending = false, {}
local listeners = { Result = {}, Invalidate = {} }
function R.On(event, callback)
    local handlers = listeners[event]
    assert(handlers and type(callback) == "function")
    handlers[#handlers + 1] = callback
end

function R.Cancel(requestId)
    if requestId then pending[requestId] = nil end
end

-- Large GM responses arrive as separately serialized AIO messages. Never
-- publish a half-filled view, or retain fragments after the window closes.
local function result(_, payload)
    if type(payload) ~= "table" then return end
    local request = pending[payload.requestId]
    if not request or payload.op ~= request.op then return end
    if payload.ok and type(payload.rows) == "table" and (request.size or 0) + #payload.rows > MAX_ROWS then return end
    if payload.ok and (payload.parts or payload.part) then
        local n, part = payload.parts, payload.part
        if type(n) ~= "number" or n % 1 ~= 0 or n < 1 or n > MAX_ROWS or
            type(part) ~= "number" or part % 1 ~= 0 or part < 1 or part > n or
            type(payload.rows) ~= "table" or #payload.rows == 0 then return end
        if not request.chunks then
            request.chunks, request.parts, request.count, request.size = {}, n, 0, 0
            request.guid, request.rev, request.catalog = payload.targetGuid, payload.revision, payload.catalogRevision
        end
        if request.parts ~= n or request.guid ~= payload.targetGuid or request.rev ~= payload.revision
            or request.catalog ~= payload.catalogRevision or request.chunks[part] then return end
        request.size = request.size + #payload.rows
        request.chunks[part] = payload.rows
        request.count = request.count + 1
        if request.count ~= n then return end
        payload.rows, payload.part, payload.parts = {}, nil, nil
        for i = 1, n do
            for _, row in ipairs(request.chunks[i]) do payload.rows[#payload.rows + 1] = row end
        end
    elseif payload.ok and request.chunks then
        return
    end
    R.Cancel(payload.requestId)
    for _, listener in ipairs(listeners.Result) do listener(payload) end
end

local function invalidate(_, op)
    if op ~= "self" and op ~= "inspect" and op ~= "case" and op ~= "history" then return end
    for _, listener in ipairs(listeners.Invalidate) do listener(op) end
end

function R.Send(method, payload)
    if method ~= "Request" or type(payload) ~= "table" or type(payload.requestId) ~= "string"
        or not AIO or not AIO.AddHandlers or not AIO.Handle then return false end
    if not bound then
        AIO.AddHandlers("NN_Reputation", { Result = result, Invalidate = invalidate })
        bound = true
    end
    local id, token = payload.requestId, {}
    pending[id] = { op = payload.op, token = token }
    local ok, message, sent = pcall(AIO.Handle, "NN_Reputation", method, payload)
    if not ok or message == false or sent == false then
        R.Cancel(id)
        return false
    end
    C_Timer.After(30, function()
        if pending[id] and pending[id].token == token then R.Cancel(id) end
    end)
    return true
end

-- The two open windows have independent lifetimes. No profile cache, saved
-- variables or broadcast to nameplates. Re-read even on unchanged revisions
-- because the viewer's permissions and time-based knowledge may have changed.
local active = {}
function R.CloseView(op)
    local view = active[op]
    if not view then return end
    active[op] = nil
    R.Cancel(view.pending)
    if view.timer then view.timer:Cancel() end
    view.render("closed")
end

local function current(view)
    if active[view.op] ~= view then return false end
    if view.unit and ns.RPSClient.SafeGuid(view.unit) ~= view.guid then
        R.CloseView(view.op)
        return false
    end
    return true
end

local function refresh(view)
    if not current(view) then return end
    if view.pending then
        R.Cancel(view.pending)
        view.render("error", "timeout")
    end
    view.pending = R.RequestId()
    local request = { op = view.op, requestId = view.pending, targetGuid = view.targetGuid }
    if not R.Send("Request", request) then
        view.pending = nil
        view.render("error", "unavailable")
    end
    if active[view.op] == view then
        view.timer = C_Timer.NewTimer(8, function() refresh(view) end)
    end
end

R.On("Invalidate", function(op)
    local view = active[op]
    if not view or not current(view) or view.queued then return end
    -- Revoke immediately. Coalesce bursts before fetching the new projection.
    R.Cancel(view.pending)
    view.pending = nil
    if view.timer then view.timer:Cancel() end
    view.render("loading")
    view.queued = true
    view.timer = C_Timer.NewTimer(0.2, function()
        view.queued = nil
        refresh(view)
    end)
end)

function R.OpenView(op, unit, render)
    R.CloseView(op)
    local view = { op = op, render = render, unit = unit }
    if op == "inspect" then
        view.guid = ns.RPSClient.SafeGuid(unit)
        view.targetGuid = R.TargetGuid(unit)
        if not view.targetGuid or view.guid == ns.RPSClient.SafeGuid("player") then
            return false, errors.invalid_target
        end
    end
    active[op] = view
    render("loading")
    refresh(view)
    return true
end

R.On("Result", function(payload)
    local view = active[payload.op]
    if not view or view.pending ~= payload.requestId or not current(view) then return end
    view.pending = nil
    if payload.ok ~= true then
        view.render("error", payload.code)
    elseif type(payload.rows) ~= "table" or (view.targetGuid and payload.targetGuid ~= view.targetGuid) then
        view.render("error", "unavailable")
    else
        view.render("ready", payload.rows)
    end
end)
