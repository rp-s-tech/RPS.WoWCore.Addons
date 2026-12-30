-- One channel serves the public window, the editor and optional staff tools.
local _, ns = ...
-- Core/Extensions may already have registered StaffHomeCommand on this table.
local P = ns.Properties or {}
ns.Properties = P

local CHANNEL, TIMEOUT = "NN_Properties", 12
local pending, listeners = {}, {}
local current, session, latestSession, lastList, dirty, crossing
local bound = false
local writes = { confirm=true, grant=true, revoke=true, rules=true, recall=true, enter=true, preview=true, leave=true,
    bind=true, unbind=true, publish=true }
local lists = { list=true, mine=true, open=true }
local unavailable = "Не удалось связаться с сервером домов. Проверьте AIO_Client."
local uncertain = "Результат операции пока неизвестен. Проверьте его перед повторной попыткой."

function P.DisplayText(value)
    if type(value) ~= "string" then return "" end
    return (value:gsub("[|%c]", " "))
end

function P.IsReadOnlyVisit(houseGuid)
    return current and current.op == "visit" and current.houseGuid == houseGuid
        and (current.preview == "1" or current.canEdit ~= "1")
end

function P.On(event, listener)
    assert(event == "Result" and type(listener) == "function")
    listeners[#listeners + 1] = listener
end

function P.Cancel(channel)
    pending[channel or "player"] = nil
end

function P.Close()
    P.Cancel("player")
    P.Cancel("arrival")
    crossing = nil
    if P.CancelEditor then P.CancelEditor() end
    P.snapshot, session, current, lastList, dirty = nil, nil, nil, nil, nil
    if P.Hide then P.Hide() end
end

function P.Restore()
    if pending.player and writes[pending.player.op] then return end
    P.Cancel("player")
    if dirty and lastList then
        return P.Send(lastList.op, { page=lastList.page, filter=lastList.filter, search=lastList.search })
    end
    current = P.snapshot
    if current then P.Render(current, nil, false) else P.Send("mine") end
end

-- IDs may exceed the exact integer range of client Lua.
local function id(value)
    if type(value) ~= "string" or #value > 20 or (#value == 20 and value > "18446744073709551615") then return nil end
    return value:match("^[1-9]%d*$")
end

local function rememberQuote(value)
    -- Only a receipt lookup key survives reload. Never replay a payment on login.
    P.pendingQuoteId = value
    NobleNextCharDB = NobleNextCharDB or {}
    NobleNextCharDB.pendingPropertyQuote = value
end

local function send(packet)
    local ok, message, sent = pcall(AIO.Handle, CHANNEL, "Request", packet)
    return ok and message ~= false and sent ~= false
end

local function requestId()
    return "home-" .. ns.RPSClient.RequestId()
end

-- The seller gets a system notice, not the buyer's receipt. Only a matching
-- status response may confirm the sale, even when the invitation has elapsed.
local checkedOfferId
local function checkOffer(offer)
    if current ~= offer or pending.player or checkedOfferId == offer.quoteId or not id(offer.quoteId) then return end
    checkedOfferId = offer.quoteId
    P.Send("status", { quoteId=offer.quoteId })
end

local function renderResult(data, request)
    local errorText
    if data.ok == "1" then
        if data.op == "status" and data.status == "missing" and current and current.quoteId == data.quoteId
            and id(current.offerExpires) and tonumber(current.offerExpires) <= GetServerTime() then
            -- Keep the receipt response intact for listeners. Only the seller's view knows the deadline.
            current = { op=data.op, status=data.status, quoteId=data.quoteId, unitId=current.unitId, expiredOffer=true }
        else
            current = data
        end
        if data.status == "offered" and id(data.offerExpires) and #data.offerExpires <= 12
            and checkedOfferId ~= data.quoteId then
            local delay = math.max(0, tonumber(data.offerExpires) - GetServerTime())
            C_Timer.After(delay, function() checkOffer(data) end)
        end
    else
        errorText = P.DisplayText(data.error)
        if errorText == "" then errorText = "Действие с домом не выполнено." end
        if data.status == "unknown" and P.pendingQuoteId then
            current = data
            current.quoteId, current.message = P.pendingQuoteId, uncertain
        elseif request and (request.accept == "1" or (request.op == "confirm" and current and current.accept == "1")) then
            -- The invitation may have been withdrawn before its deadline.
            -- Keep the rejection visible until the buyer explicitly refreshes.
            dirty = true
            current = { op="offerFailed", unitId=request.unitId }
        elseif data.op == "confirm" or data.op == "quote" then
            current = P.snapshot
        end
    end
    P.Render(current, errorText, false)
end

local function complete(channel, request, data)
    pending[channel] = nil
    data.channel = channel
    if channel == "arrival" then
        -- No automatic window for a native Blizzard house or an unrelated
        -- teleport. Only show the visit corresponding to our exact entrance.
        if data.ok == "1" and data.visitId == request.session and not current and not pending.player then
            renderResult(data)
        end
    elseif channel == "player" then
        if crossing == request and data.ok ~= "1" then crossing = nil end
        if lists[data.op] and data.ok == "1" then
            P.snapshot, lastList, dirty = data, request, nil
        elseif data.op == "rules" or data.op == "grant" or data.op == "revoke"
            or data.op == "recall" or data.op == "confirm" or (data.op == "status" and (data.status == "done" or data.status == "offered")) then
            dirty = true
        end
        if (request.op == "confirm" or request.op == "status") and P.pendingQuoteId == request.quoteId then
            if (data.ok == "1" and (data.status == "done" or data.status == "missing" or data.status == "offered"))
                or (data.op == "confirm" and data.ok == "0" and data.status ~= "unknown") then
                rememberQuote(nil)
            end
        end
        if data.op == "recall" and data.ok == "1" then
            current = data
            P.Send("interiors", { unitId="0" })
        else
            renderResult(data, request)
        end
    end
    for _, listener in ipairs(listeners) do listener(data) end
end

local function timedOut(channel, request)
    if pending[channel] ~= request then return end
    local data = { op=request.op, requestId=request.requestId, ok="0", timeout=true,
        error="Сервер не ответил. Обновите сведения о доме." }
    if request.op == "confirm" or request.op == "status" then
        data.status, data.quoteId, data.error = "unknown", request.quoteId, uncertain
    end
    complete(channel, request, data)
end

local function openDoor(data)
    local token = id(data.session)
    if not token or data.ok ~= "1" or type(data.rows) ~= "table" then return end
    if latestSession and (#token < #latestSession or (#token == #latestSession and token <= latestSession)) then
        return
    end
    -- Close a dialog for the previous source before showing another. Failure
    -- to render must leave the server free to offer its gossip fallback.
    P.Close()
    latestSession, session, current, P.snapshot = token, token, data, data
    lastList = { op="list" }
    if P.Render(data, nil, false) ~= false and session == token then
        send({ op="shown", requestId=requestId(), session=token })
    else
        P.Close()
    end
end

-- Only the estimate can select a peer or a furnishing option. The confirmation
-- carries the quote ID, never a new choice read from the current target.
local choices = { give="sell", accept="buy", furnished="both" }

local function matchesQuote(request, data)
    if data.action ~= request.action or (data.interiorId ~= nil and type(data.interiorId) ~= "string")
        or (data.interiorId or "0") ~= (request.interiorId or "0") then return false end
    for key in pairs(choices) do
        local flag = data[key]
        if flag ~= nil and flag ~= "0" and flag ~= "1" then return false end
        if (flag == "1") ~= (request[key] == "1") then return false end
    end
    return true
end

-- One physical interaction permits a single admission. Its acknowledgement
-- may arrive before or after a refusal from the asynchronous scene load.
local function stopCrossing(request, message)
    if crossing ~= request then return end
    crossing = nil
    if pending.player ~= request then
        if not current or current.requestId ~= request.requestId or current.op ~= request.op then return end
        if pending.player and pending.player.op ~= "visit" then return end
    end
    -- Never return to the spent door, retry admission, or replay a payment.
    P.Cancel("player")
    session, current, P.snapshot, lastList, dirty = nil, nil, nil, nil, nil
    P.Render(nil, message, false)
end

local function result(_, data)
    if type(data) ~= "table" or (data.ok ~= "1" and data.ok ~= "0") then return end
    if data.rows and type(data.rows) ~= "table" then return end
    if data.op == "open" then return openDoor(data) end
    if data.op == "admissionFailed" then
        if data.ok == "0" and crossing and crossing.session and crossing.unitId
            and data.session == crossing.session and data.requestId == crossing.session
            and data.unitId == crossing.unitId then
            local message = P.DisplayText(data.error)
            stopCrossing(crossing, message ~= "" and message or "Вход отклонён. Откройте меню у входа заново.")
        end
        return
    end
    for channel, request in pairs(pending) do
        if data.requestId == request.requestId and data.op == request.op then
            if data.ok == "1" then
                if request.session and request.session ~= data.session then return end
                if (lists[data.op] or data.op == "interiors") and type(data.rows) ~= "table" then return end
                if data.op == "interiors" then
                    for _, row in ipairs(data.rows) do
                        if type(row) ~= "table" then return end
                        if row.waiting == "1" then
                            if not id(row.unitId) or not id(row.sceneId) then return end
                        elseif not id(row.interiorId) then
                            return
                        end
                    end
                end
                if request.quoteId and data.quoteId ~= request.quoteId then return end
                if data.op == "quote" and not matchesQuote(request, data) then return end
                if request.unitId and request.unitId ~= "0" and request.unitId ~= data.unitId then return end
            end
            return complete(channel, request, data)
        end
    end
end

local function bind()
    if not AIO or type(AIO.AddHandlers) ~= "function" or type(AIO.Handle) ~= "function" then return false end
    if not bound then
        AIO.AddHandlers(CHANNEL, { Result = result })
        bound = true
    end
    return true
end

local function canRecall(params)
    if not params or not id(params.sceneId) or not id(params.unitId) then return false end
    if not current or current.op ~= "interiors" or (current.unitId and current.unitId ~= "0") then return false end
    for _, item in ipairs(current.rows) do
        if item.waiting == "1" and item.unitId == params.unitId and item.sceneId == params.sceneId then return true end
    end
    return false
end

function P.Send(action, params, channel)
    channel = channel or "player"
    local player = channel == "player"
    if pending[channel] and writes[pending[channel].op] then return nil end
    if action == "recall" and (not player or not canRecall(params)) then return nil end
    if not bind() then
        if player then P.Render(current, unavailable, false) end
        return nil
    end

    local packet = {}
    for key, value in pairs(params or {}) do
        if action == "recall" and key ~= "sceneId" and key ~= "unitId" then return nil end
        if key == "sceneId" and action ~= "recall" then return nil end
        if key == "offer" then return nil end
        local choice = choices[key]
        if choice and (action ~= "quote" or value ~= "1" or params.interiorId ~= nil
            or (params.action ~= "buy" and params.action ~= "sell")
            or (choice ~= "both" and choice ~= params.action)) then return nil end
        if key == "interiorId" and (action ~= "quote" or params.action ~= "buy" or (value ~= "0" and not id(value))) then
            return nil
        end
        if type(value) == "number" and value % 1 == 0 and math.abs(value) <= 4294967295 then
            value = tostring(value)
        end
        if type(value) ~= "string" then return nil end
        packet[key] = value
    end
    packet.op, packet.requestId = action, requestId()
    if player then
        if P.pendingQuoteId and (action == "quote" or action == "confirm") then
            return P.Send("status", { quoteId=P.pendingQuoteId })
        end
        if action == "mine" or packet.session == "0" then
            session, current, P.snapshot, lastList, dirty = nil, nil, nil, nil, nil
        end
        if action ~= "status" and action ~= "visit" and action ~= "leave" and action ~= "recall" then
            packet.session = session
        end
        if action == "confirm" then
            if not id(packet.quoteId) then return nil end
            rememberQuote(packet.quoteId)
        elseif action == "status" and current and current.status == "offered" and current.quoteId == packet.quoteId then
            current = { op="status", status="pending", quoteId=packet.quoteId, unitId=current.unitId,
                offerExpires=current.offerExpires }
        end
    end
    pending[channel] = packet
    if player and (action == "enter" or action == "preview") then
        crossing = packet
        C_Timer.After(60, function()
            stopCrossing(packet, "Вход не подтверждён. Если вы остались снаружи, откройте меню у входа заново.")
        end)
    end
    if player then P.Render(current, nil, true) end
    if not send(packet) then
        if crossing == packet then crossing = nil end
        if pending[channel] == packet then
            pending[channel] = nil
            if player then
                if action == "confirm" then
                    current = { op=action, status="unknown", quoteId=P.pendingQuoteId, message=uncertain }
                    P.Render(current, uncertain, false)
                else
                    P.Render(current, unavailable, false)
                end
            end
        end
        return nil
    end
    C_Timer.After(TIMEOUT, function() timedOut(channel, packet) end)
    return packet.requestId
end

local function insideMap()
    local map = GetInstanceInfo and select(8, GetInstanceInfo())
    return not (issecretvalue and issecretvalue(map)) and (map == 2783 or map == 5001)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_LEAVING_WORLD")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("CHAT_MSG_SYSTEM")
events:SetScript("OnEvent", function(_, event, message)
    if event == "CHAT_MSG_SYSTEM" then
        if current and current.status == "offered" and not (issecretvalue and issecretvalue(message))
            and (message == "Дом передан с мебелью. Склад доступен в архиве. Возврат зачислен."
                or message == "Дом передан без мебели. Обстановка сохранена в вашем архиве. Возврат зачислен.") then
            checkOffer(current)
        end
    elseif event == "PLAYER_LOGIN" then
        bind()
        P.pendingQuoteId = id(NobleNextCharDB and NobleNextCharDB.pendingPropertyQuote)
    elseif event == "PLAYER_LEAVING_WORLD" then
        local transfer = crossing
        pending = {}
        P.Close()
        crossing = transfer
    elseif crossing then
        local transfer = crossing
        crossing = nil
        if transfer.session and insideMap() then
            P.Send("visit", { unitId=transfer.unitId, session=transfer.session }, "arrival")
        end
    end
end)
bind()

local function openHomes()
    P.Close()
    -- Unresolved payments must never hide the exit during a visit.
    if insideMap() then
        P.Send("visit")
    elseif P.pendingQuoteId then
        P.Send("status", { quoteId=P.pendingQuoteId })
    else
        P.Send("mine")
    end
end

ns.RegisterQuickAction({ id="properties", title="Мои дома", order=34,
    icon="Interface\\Icons\\INV_Misc_Key_03", onClick=openHomes })
ns.RegisterSlashCommand("NNHOUSES", function() ns.RunQuickAction("properties") end, "nnhouses")
