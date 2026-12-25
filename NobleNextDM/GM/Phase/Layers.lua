-- One editor for the DM panel, the GM tools and chat links. The server owns access and persistence.
local _, ns = ...
local Layers = {}
ns.PhaseLayers = Layers

local kinds = { player = "Игрок", creature = "НИП", gameobject = "Объект" }
local prefix, alphabet = "TrinityCore", "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
local sequence = math.random(0, 62^3 - 1)
local win, ui, pending, saving, current
local kind, selected, recent = "player", {}, {}
local render

local function allowed()
    return ns.Access and ns.Access.Allows(1)
end

local function secret(value)
    return issecretvalue and issecretvalue(value)
end

local function text(value)
    if not secret(value) and type(value) == "string" then return value end
    return ""
end

local function subject()
    return text(ui.subject:GetText()):match("^%s*(.-)%s*$")
end

local function validTarget(value)
    if kind == "player" then
        -- A single local character name. Never pass pasted commands, links or realm suffixes.
        return #value <= 48 and value:match("^[a-zA-Z\128-\255]+$")
    end
    return ns.Util.SpawnId(value) or (kind == "creature" and value == "target")
end

local function formatLayers(set)
    local numbers = {}
    for i = 1, 32 do
        if set[i] then numbers[#numbers+1] = tostring(i) end
    end
    return table.concat(numbers, "+")
end

local function decode(body, request)
    local readOnly = body:sub(-5) == " view"
    if readOnly then body = body:sub(1, -6) end
    local targetKind, phase, id, mask, list = body:match("^L1 (%a+) (%d+):(%d+):(%d+) ([%d+]+)$")
    if targetKind ~= request.kind or not ns.Util.SpawnId(id)
        or (phase ~= "0" and not ns.Util.SpawnId(phase)) then return end
    if targetKind ~= "player" and request.subject ~= "target" and id ~= request.subject then return end
    local bits, sum = {}, 0
    for part in list:gmatch("%d+") do
        local n = tonumber(part)
        if not n or n < 1 or n > 32 then return end
        bits[n], sum = true, sum + 2^(n-1)
    end
    if formatLayers(bits) ~= list or sum ~= tonumber(mask) then return end
    return { phase = phase, id = id, version = phase..":"..id..":"..mask, list = list, readOnly = readOnly }, bits
end

local function invalidate(reason)
    pending, saving, current, selected = nil, nil, nil, {}
    if ui then render(reason) end
end

-- Keep the last few subjects, never a cached layer set. A hidden actor can still be brought back by name or spawn.
local function remember(id)
    if kind == "player" and subject() == "self" then return end
    for i, row in ipairs(recent) do
        if row.kind == kind and row.id == id then table.remove(recent, i); break end
    end
    table.insert(recent, 1, { kind = kind, id = id, value = subject() })
    if #recent > 10 then table.remove(recent) end
    ui.recent:GenerateMenu()
end

-- "~" never overlaps the radar's "!" or the alphanumeric command echoes.
local function send(action)
    local character, name = text(UnitGUID("player")), text(UnitName("player"))
    if not allowed() or character == "" or name == "" or not C_ChatInfo or not C_ChatInfo.SendAddonMessage then
        invalidate("Запрос недоступен. Дождитесь входа в мир.")
        return
    end
    sequence = (sequence + 1) % (62^3)
    local n, parts = sequence, { "~" }
    for i = 4, 2, -1 do
        local digit = n % 62
        parts[i], n = alphabet:sub(digit+1, digit+1), math.floor(n/62)
    end
    local req = { echo = table.concat(parts), character = character, kind = kind, subject = subject(), action = action }
    local cmd = "i"..req.echo.."rps phase layer "..kind.." "..req.subject.." "..action
    if action == "set" then cmd = cmd.." "..saving.list.." "..current.version end
    if #cmd > 255 then invalidate("Слишком длинное имя или GUID."); return end
    pending = req
    render(saving and "Сохранение... Ждём подтверждения сервера." or "Проверяем слои...")
    local ok, code = pcall(C_ChatInfo.SendAddonMessage, prefix, cmd, "WHISPER", name)
    local codes = Enum and Enum.SendAddonMessageResult
    if not ok or code == false or (codes and type(code) == "number" and code ~= codes.Success) then
        invalidate("Не удалось отправить запрос. Проверьте слои заново.")
        return
    end
    C_Timer.After(10, function()
        if pending == req then invalidate("Нет ответа. Нажмите «Проверить» перед следующим изменением.") end
    end)
end

-- Native 'o' only acknowledges queueing. Poll reads, never resend a write.
local function verify()
    local job = saving
    job.attempt = job.attempt + 1
    if job.attempt > 5 then
        invalidate("Сервер не подтвердил изменение. Проверьте слои заново.")
        return
    end
    C_Timer.After(0.25 * 2^(job.attempt-1), function()
        if saving == job then send("info") end
    end)
end

ns.RegisterAddonPrefix(prefix, function(_, message, channel, sender)
    local req = pending
    if not req or not allowed() or channel ~= "WHISPER" or text(sender) == "" or not ns.Util.IsSelfSender(sender)
        or text(UnitGUID("player")) ~= req.character or text(message):sub(2,5) ~= req.echo then return end
    local op, body = message:sub(1,1), message:sub(6)
    if op == "a" and body == "" then req.ack = true; return end
    if not req.ack then return end
    if op == "m" then req.body = req.body or body; return end
    if (op ~= "o" and op ~= "f") or body ~= "" then return end
    pending = nil
    if op == "f" then
        invalidate(req.body and req.body:gsub("|", "||") or "Нет доступа или цель недоступна.")
        return
    end
    if req.action == "set" then verify(); return end
    local state, bits = decode(req.body or "", req)
    if not state then invalidate("Сервер не вернул слои этой цели. Проверьте версию команды."); return end
    if kind == "creature" and req.subject == "target" then
        if req.target ~= text(UnitGUID("target")) or req.target == "" then
            invalidate("Цель сменилась. Выберите НИП заново.")
            return
        end
        ui.subject:SetText(state.id)
    end
    local messageText
    if saving then
        if state.id ~= current.id or state.phase ~= current.phase then
            invalidate("Фаза или цель изменилась. Проверьте слои заново.")
            return
        end
        if state.version == current.version then verify(); return end
        messageText = state.list == saving.list and "Слои подтверждены сервером."
            or "Слои изменились на сервере. Проверьте текущий набор."
    end
    current, selected, saving = state, bits, nil
    remember(state.id)
    render(messageText)
    ns.Emit("RP_LAYERS_READ", kind, state.id, state.phase, state.list)
end, { key = "dm-phase-layers" })

local function inspect()
    if saving then return end
    ui.subject:ClearFocus()
    invalidate()
    if not validTarget(subject()) then
        render(kind == "player" and "Введите имя игрока без мира или нажмите «Я»." or "Укажите GUID постоянного спавна.")
        return
    end
    send("info")
    if pending and kind == "creature" and pending.subject == "target" then
        pending.target = text(UnitGUID("target"))
    end
end

local function apply()
    if saving or pending or not current or current.readOnly then return end
    local list = formatLayers(selected)
    if list == "" or list == current.list then return end
    saving = { list = list, attempt = 0 }
    send("set")
end

render = function(status)
    local ready = current ~= nil and not current.readOnly and not saving and not pending
    local draft = formatLayers(selected)
    for key, btn in pairs(ui.kinds) do
        btn:SetActiveState(key == kind)
        btn:SetEnabled(not saving)
    end
    for _, btn in ipairs(ui.sources) do btn:SetEnabled(not saving) end
    ui.subject:SetEnabled(not saving)
    ui.recent:SetEnabled(#recent > 0 and not saving)
    ui.label:SetText(kind == "player" and "Имя" or "GUID")
    ui.check:SetEnabled(not pending and not saving)
    ui.reset:SetEnabled(ready)
    ui.undo:SetEnabled(ready and draft ~= current.list)
    ui.apply:SetEnabled(ready and draft ~= "" and draft ~= current.list)
    for i, btn in ipairs(ui.numbers) do
        btn:SetActiveState(selected[i] == true)
        btn:SetEnabled(ready)
    end
    local scope = current and (current.phase == "0" and "Общий мир" or "RP-фаза "..current.phase)
    local name = kind == "player" and subject() == "self" and text(UnitName("player")) or subject()
    ui.scope:SetText(scope and (scope.."   /   "..kinds[kind].."   "..name) or "Текущая RP-фаза")
    ui.now:SetText("Сейчас: "..(current and current.list or "-"))
    ui.next:SetText("Будет: "..(draft ~= "" and draft or "-"))
    if current and current.readOnly then
        status = "Только просмотр. Для изменения нужен RBAC " .. (kind == "player" and "3101." or "3102.")
    elseif not status and ready then
        if draft == "" then status = "Оставьте хотя бы один слой."
        elseif draft ~= current.list then status = "Проверьте набор и нажмите «Применить»."
        else status = "Общий слой позволяет видеть друг друга в одной фазе." end
    end
    ui.status:SetText(status or "Выберите цель или введите данные и нажмите «Проверить».")
end

local function choose(newKind, value)
    if saving then return end
    kind = newKind
    ui.subject:SetText(value)
    invalidate()
    if value ~= "" then inspect() end
end

local function clearContext(reason)
    if not ui then return end
    recent = {}
    ui.recent:GenerateMenu()
    ui.subject:SetText("")
    invalidate(reason)
end

function Layers.OpenTarget()
    local exists, player = UnitExists("target"), UnitIsPlayer("target")
    if secret(exists) or secret(player) or not exists or text(UnitGUID("target")) == "" then
        ns.PrintError("Выберите игрока или постоянного НИП.")
        return
    end
    if not player then return Layers.Open("creature", "target") end
    local name = text(UnitName("target"))
    if name == "" then ns.PrintError("Имя игрока недоступно."); return end
    return Layers.Open("player", name)
end

local function build()
    win = ns.NNL.Window.CreateMini({ name = "NobleNextPhaseLayers", title = "Слои текущей фазы",
        icon = "Interface\\Icons\\Spell_Arcane_Blink", width = 478, height = 462, strata = "HIGH", closeOnEscape = true })
    local body = win:GetContent()
    ui = { kinds = {}, numbers = {} }
    local function button(title, x, y, width, click)
        local b = ns.CreateNGButton(body, title, width, 25)
        b:SetPoint("TOPLEFT", body, "TOPLEFT", x, -y)
        b:SetScript("OnClick", click)
        return b
    end
    local function label(y, height, value, width)
        local line = ns.CreateNGLabel(body, value or "")
        line:SetPoint("TOPLEFT", body, "TOPLEFT", 13, -y)
        line:SetWidth(width or 441)
        line:SetHeight(height)
        line:SetJustifyH("LEFT")
        line:SetWordWrap(true)
        return line
    end
    ui.sources = {
        button("Я", 13, 12, 45, function() choose("player","self") end),
        button("Цель", 64, 12, 72, Layers.OpenTarget),
    }
    for i, key in ipairs({ "player", "creature", "gameobject" }) do
        ui.kinds[key] = button(kinds[key], 161+(i-1)*100, 12, 94, function() choose(key, "") end)
    end
    ui.label = label(46, 24, "", 50)
    ui.subject = ns.CreateNGEditBox(body, "PhaseLayerSubject", 178, 24)
    ui.subject:SetPoint("TOPLEFT", body, "TOPLEFT", 61, -46)
    ui.subject:SetScript("OnTextChanged", function() invalidate() end)
    ui.subject:SetScript("OnEnterPressed", inspect)
    ui.check = button("Проверить", 245, 46, 98, inspect)
    ui.recent = ns.NNL.Widgets.CreateDropdown(body, { name = "NobleNextLayerRecent", width = 106,
        defaultText = "Недавние", menu = function(_, root)
            for _, row in ipairs(recent) do
                root:CreateRadio(kinds[row.kind].."   "..row.value, function() return false end,
                    function(item) choose(item.kind, item.value) end, row)
            end
        end })
    ui.recent:SetPoint("TOPLEFT", body, "TOPLEFT", 349, -45)
    ui.scope = label(78, 20)
    ui.scope:SetTextColor(1, .82, .42)
    ui.now = label(98, 36)
    label(139, 20, "ЛКМ - добавить или снять слой. ПКМ - оставить только его.")
    for i = 1, 32 do
        local btn = button(tostring(i), 13+((i-1)%8)*56, 165+math.floor((i-1)/8)*31, 50, function(_, mouse)
            if not current or current.readOnly or saving or pending then return end
            if mouse == "RightButton" then selected = { [i] = true }
            else selected[i] = not selected[i] end
            render()
        end)
        btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        ns.NNL.Widgets.SetTooltip(btn, "Слой " .. i,
            "ЛКМ добавляет или снимает этот слой. ПКМ оставляет только его. Изменения вступят в силу после применения.")
        ui.numbers[i] = btn
    end
    ui.next = label(291, 36)
    ui.next:SetTextColor(.58, .92, .74)
    ui.reset = button("Слой 1", 13, 334, 99, function() selected = { true }; render() end)
    ui.undo = button("Отменить выбор", 119, 334, 156, function()
        if not current or saving then return end
        selected = {}
        for n in current.list:gmatch("%d+") do selected[tonumber(n)] = true end
        render()
    end)
    ui.apply = button("Применить", 293, 334, 162, apply)
    local tip = ns.NNL.Widgets.SetTooltip
    tip(ui.sources[1], "Мой персонаж", "Проверить свои слои в текущей фазе. Чтобы вернуться к обычной видимости, выберите «Слой 1» и примените.")
    tip(ui.sources[2], "Взять цель", "Выберите игрока или постоянного НИП в мире. После проверки цель останется в окне, даже если исчезнет из виду.")
    tip(ui.kinds.player, "Игрок", "Введите имя персонажа на той же карте без названия мира. Для изменения нужен управляющий фазы и RBAC 3101.")
    tip(ui.kinds.creature, "Постоянный НИП", "Введите GUID из .npc near или нажмите «Цель». Для изменения нужен редактор фазы и RBAC 3102.")
    tip(ui.kinds.gameobject, "Объект", "Введите GUID спавна из .gobject target. У одного Entry может быть несколько спавнов. Для изменения нужен редактор фазы и RBAC 3102.")
    tip(ui.check, "Запросить слои", "Проверка сбросит черновик. Для доступа нужен RBAC 3100. В общем мире и серверных фазах требуется GM.")
    tip(ui.reset, "Вернуть в первый слой", "Оставить только слой 1 в черновике. Для сохранения нажмите «Применить».")
    tip(ui.undo, "Сбросить черновик", "Вернуть выбор к набору в строке «Сейчас». Команда на сервер не отправляется.")
    tip(ui.apply, "Сохранить набор", "Слой 2 скроет первый слой. Набор 1+2 позволит видеть оба. Для возврата скрытой цели используйте «Недавние».")
    ui.status = label(367, 50)
    win.frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    win.frame:SetScript("OnEvent", function() clearContext("Карта изменилась. Выберите цель заново.") end)
    win.frame:HookScript("OnHide", function() invalidate() end)
end

function Layers.Open(newKind, value)
    if not allowed() then return false end
    if not win then build() end
    win:SetMinimized(false)
    win:Show()
    if saving then return true end
    if newKind and kinds[newKind] then
        if newKind ~= "player" and value ~= "target" then value = ns.Util.SpawnId(value) end
        choose(newKind, value and tostring(value) or "")
    elseif subject() == "" then
        choose("player", "self")
    elseif not current and not pending then
        inspect()
    end
    return true
end

local function openEditor() return Layers.Open() end
ns.RegisterSlashCommand("NNLAYERS", openEditor, { "nnlayers", "nnlayer" })
ns.RegisterQuickAction({ id = "phaselayers", title = "Слои", icon = "Interface\\Icons\\Spell_Arcane_Blink",
    order = 203, requiredLevel = 1, allowInCombat = true, onClick = openEditor })
ns.Phases.On("context", function(context, previous)
    if ui and context and (previous and previous.phase ~= context.phase or current and current.phase ~= context.phase) then
        clearContext("Фаза изменилась. Выберите цель заново.")
    end
end)
ns.Subscribe("ACCESS_CHANGED", "dm-phase-layers", function()
    if not allowed() and win then clearContext(); win:Hide() end
end)
