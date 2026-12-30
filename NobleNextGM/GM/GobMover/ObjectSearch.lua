-- Use the native command channel to keep lookup RBAC, matching and limits.
local _, ns = ...
local NNL = LibStub("NobleNextLib-1.0")
local Search = {}
ns.GobObjectSearch = Search

local PREFIX, PAGE_SIZE, MAX_RESULTS = "TrinityCore", 50, 1000
local alphabet, echoSpace = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz", 62^3
local sequence, issued = math.random(0, echoSpace - 1), 0
local pending, selected, win, ui
local mode = "lookup"
local rows, page, notice = {}, 1, ""
local LOOKUP_PROMPT = "Введите часть названия и нажмите Enter или «Найти»."
local statusText = LOOKUP_PROMPT
local emptyHint
local rebuild

local function allowed()
    return ns.Access and ns.Access.Allows(2)
end

local function canGrantToCollection()
    local collection = _G.NobleNextCollection
    return not (collection and collection.UsesServerStorage and collection.UsesServerStorage())
end

local function text(value)
    return type(value) == "string" and not (issecretvalue and issecretvalue(value)) and value or ""
end

local function display(value)
    return (value:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|", "||"))
end

local function queryText(value)
    return text(value):match("^%s*(.-)%s*$") or ""
end

-- A radar row names a spawn. A template search names a model and can
-- never authorize a replacement, even if the mover still has a target.
local function conversionTarget()
    local editor = ns.Properties
    if mode ~= "nearby" or not allowed() or not (ns.WorldSettingsActive and ns.WorldSettingsActive())
        or not (editor and editor.WorldWorkshopState and editor.WorldDecorCommand) then return end
    local s = editor.WorldWorkshopState()
    if not s or not s.serial or s.mode ~= "service" or s.inside then return end
    local mover = _G.NobleNextGobMover
    if not pending and not s.busy and not s.active and selected and selected.guid and mover and mover.GetTarget then
        local guid, _, phase, entry = mover.GetTarget()
        if guid == selected.guid and entry == selected.entry
            and (not selected.phaseId or selected.phaseId == tostring(phase)) then
            return s.serial, guid
        end
    end
    return s.serial
end

local function refreshConversion(reset)
    local serial, guid = conversionTarget()
    if reset or ui.convert:IsShown() ~= (serial ~= nil) then
        ui.convert:SetShown(serial ~= nil)
        ui.hint:SetText(serial and "«В декор» заменит выбранный объект. «Как декор» найдёт модель для копии."
            or mode == "nearby" and "Радар / GUID указывает на конкретный спавн. Entry нужен для новой установки."
            or "Поиск шаблонов / Все слова должны быть в названии. Например, wmo kobold house")
    end
    ui.convert:SetEnabled(guid ~= nil)
end

local function convertSpawn()
    local row = selected
    local serial, guid = conversionTarget()
    if not guid or not win.frame:IsShown() then return refreshConversion() end
    ns.Properties.WorldDecorCommand("fromgo " .. tostring(guid), true, function()
        local current, target = conversionTarget()
        if current ~= serial or guid ~= target or selected ~= row or not win.frame:IsShown() then return false end
        selected = nil
        rebuild()
        return true
    end)
end

local function render()
    if not ui then return end
    local ready = allowed() and not pending
    local nearby = mode == "nearby"
    local canUseTemplate = ready and selected ~= nil or false
    ui.status:SetText(statusText)
    ui.query:SetEnabled(not nearby)
    ui.query:SetShown(not nearby)
    ui.radius:SetShown(nearby)
    ui.switch:SetText(nearby and "По названию" or "Радар")
    ui.search:SetText(nearby and "Обновить" or "Найти")
    refreshConversion(true)
    ui.search:SetEnabled(ready and true or false)
    ui.previous:SetEnabled(ready and page > 1 or false)
    ui.next:SetEnabled(ready and page * PAGE_SIZE < #rows or false)
    ui.page:SetEnabled(ready and #rows > PAGE_SIZE or false)
    ui.spawn:SetEnabled(canUseTemplate)
    ui.temporary:SetEnabled(canUseTemplate)
    ui.decor:SetEnabled(canUseTemplate)
    local grant = canGrantToCollection()
    ui.collection:SetShown(grant)
    ui.collection:SetEnabled(grant and canUseTemplate)
    ui.layers:SetShown(nearby)
    ui.layers:SetEnabled(ready and selected and selected.guid ~= nil or false)
    ui.page:SetText(tostring(page))
    ui.selected:SetText(selected and display(selected.name)
        or (nearby and "Выберите спавн для редактирования." or "Выберите шаблон в списке."))
    ui.details:SetText(selected and ("Шаблон (Entry) " .. selected.entry
        .. (selected.guid and ("   /   GUID " .. selected.guid) or ""))
        or "Для новой установки нажмите «Поставить здесь».")
    ui.empty:SetShown(#rows == 0)
    ui.empty:SetText(pending and "Ждём ответ сервера..." or emptyHint
        or (nearby and "Нажмите «Обновить», чтобы повторить поиск."
            or "Введите хотя бы два символа. Для поиска уже установленных объектов откройте «Радар»."))
    ui.list:Refresh()
end

local function setStatus(value)
    statusText = value
    render()
end

local function resultStatus()
    statusText = #rows > 0 and string.format("Найдено: %d. Страница %d/%d. Результаты: %d-%d.", #rows, page,
        math.max(1, math.ceil(#rows / PAGE_SIZE)), #rows > 0 and (page - 1) * PAGE_SIZE + 1 or 0,
        math.min(page * PAGE_SIZE, #rows)) or (mode == "nearby"
            and "Рядом нет сохранённых объектов текущей фазы." or "Объекты не найдены.")
    if #rows == 0 then
        emptyHint = mode == "nearby" and "Подойдите ближе к объекту, проверьте фазу и нажмите «Обновить»."
            or "Оставьте одно слово из названия или попробуйте его часть."
    end
    if notice ~= "" then statusText = statusText .. "\n" .. notice end
end

rebuild = function()
    local visible = {}
    for i = (page - 1) * PAGE_SIZE + 1, math.min(page * PAGE_SIZE, #rows) do visible[#visible + 1] = rows[i] end
    ui.list:SetRows(visible)
    render()
end

-- Listen once per receipt, independent of how many chat frames display it.
-- Only a single-spawn receipt carries an unambiguous original GUID.
local imported = "^GO (%d+) переведён в декор ID (%d+), ревизия (%d+)%. Проверить "
    .. string.char(226,128,148) .. " %.gdecor info %2%.$"
local receipts = CreateFrame("Frame")
receipts:RegisterEvent("CHAT_MSG_SYSTEM")
receipts:SetScript("OnEvent", function(_, _, message)
    local raw, id, revision = text(message):match(imported)
    local guid = ns.Util.SpawnId(raw)
    if not guid or not ns.Util.SpawnId(id) or not ns.Util.SpawnId(revision) then return end
    _G.NobleNextGobMover.ForgetSpawn(guid)
    if ns.Properties and ns.Properties.ForgetWorldSpawn then ns.Properties.ForgetWorldSpawn(guid) end
    if mode ~= "nearby" then return end
    -- An older radar request can still be streaming its results.
    if pending then pending.seen[guid] = true end
    local list = pending and pending.rows or rows
    for i, row in ipairs(list) do
        if row.guid == guid then
            table.remove(list, i)
            if pending then return end
            if selected == row then selected = nil end
            page = math.min(page, math.max(1, math.ceil(#rows / PAGE_SIZE)))
            resultStatus()
            rebuild()
            return
        end
    end
end)

local function fail(value)
    pending = nil
    setStatus(value)
end

local function beginSearch()
    if not allowed() or pending then return end
    emptyHint = nil
    local query = mode == "nearby" and "" or queryText(ui.query:GetText())
    local _, length = query:gsub("[^\128-\191]", "")
    -- Explicit ASCII control range: the C runtime locale may flag 0x98/0xAD inside Cyrillic UTF-8.
    if mode == "lookup" and (length < 2 or query:find("[\127%z\1-\31]") or query:find("|", 1, true)) then
        setStatus("Введите слова из названия объекта, минимум два символа, без ссылок и переносов строк.")
        return
    end
    local command = mode == "nearby" and "gobject near 50" or ("lookup object like " .. query)
    if #command + 5 > 255 then setStatus("Сократите поисковый запрос."); return end
    local character = text(UnitGUID("player"))
    local name = text(UnitName("player"))
    if character == "" or name == "" or not C_ChatInfo or not C_ChatInfo.SendAddonMessage then
        setStatus("Поиск недоступен. Дождитесь входа в мир и обновите интерфейс.")
        return
    end
    if issued >= echoSpace then setStatus("Обновите интерфейс командой /reload, чтобы продолжить поиск."); return end
    issued, sequence = issued + 1, (sequence + 1) % echoSpace
    -- Access discovery uses alphanumeric echoes; reserve a separate namespace.
    local n, parts = sequence, { "!" }
    for i = 4, 2, -1 do
        local digit = n % 62
        parts[i], n = alphabet:sub(digit + 1, digit + 1), math.floor(n / 62)
    end
    local token = { echo = table.concat(parts), character = character, query = query, mode = mode, rows = {}, seen = {}, notices = {} }
    pending, selected, rows, page, notice = token, nil, {}, 1, ""
    statusText = mode == "nearby" and "Загрузка ближайших объектов..." or ("Идёт поиск: " .. display(query))
    rebuild()
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, "i" .. token.echo .. command, "WHISPER", name)
    local codes = Enum and Enum.SendAddonMessageResult
    if not ok or result == false or (codes and type(result) == "number" and result ~= codes.Success) then
        fail("Не удалось отправить поиск. Повторите запрос.")
        return
    end
    C_Timer.After(12, function()
        if pending == token then fail("Ответ не получен. Повторите поиск.") end
    end)
end

local function spawn(temporary)
    if not allowed() or pending or not selected then return end
    -- Spawn actions are native GM commands; keep the canonical leading dot.
    local command = (temporary and ".gobject add temp " or ".gobject add ") .. tostring(selected.entry)
    if ns.RunGmCommand(command) then
        local kind = temporary and "временного" or "постоянного"
        setStatus("Отправлен запрос на установку " .. kind .. " объекта по шаблону " .. selected.entry
            .. ".\nДля следующей копии перейдите в нужное место и нажмите кнопку ещё раз.")
    else
        setStatus("Не удалось отправить команду установки.")
    end
end

local function findDecor()
    if not allowed() or pending or not selected then return end
    -- Only the server can map a GO template to the available decor entries.
    -- Its chat links route placement through the plot's existing confirmation.
    if ns.RunGmCommand(".gdecor match " .. tostring(selected.entry)) then
        setStatus("Проверьте варианты в чате. Для отдельной установки выберите «Поставить» у подходящей модели.")
    else
        setStatus("Не удалось отправить запрос на поиск декора.")
    end
end

local function grantToCollection()
    if not allowed() or pending or not selected then return end
    if not canGrantToCollection() then return render() end
    -- The stock belongs to the Battle.net account of the target (or of the sender):
    -- no character name is sent, so the server resolves the current target or self.
    local command = ".collection add " .. tostring(selected.entry) .. " 1"
    if ns.RunGmCommand(command) then
        setStatus("Команда выдачи в коллекцию отправлена. Подтверждение сервера появится в чате.")
    else
        setStatus("Не удалось отправить команду выдачи в коллекцию.")
    end
end

local function createWindow()
    win = NNL.Window.CreateMini({ name = "NobleNextObjectSearch", title = "Поиск объектов",
        icon = "Interface\\Icons\\inv_misc_spyglass_03", width = 660, height = 560, strata = "HIGH", closeOnEscape = true })
    local body = win:GetContent()
    ui = {}
    local hint = ns.CreateNGLabel(body, "")
    ui.hint = hint
    hint:SetPoint("TOPLEFT", body, "TOPLEFT", 12, -10)
    hint:SetPoint("TOPRIGHT", body, "TOPRIGHT", -12, -10)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(false)
    ui.switch = NNL.Widgets.CreateButton(body, { text = "Радар", width = 112, height = 24,
        tooltip = "Переключить поиск",
        tooltipLines = { "По названию - шаблоны для установки.", "Радар - объекты рядом с персонажем." },
        onClick = function()
            if mode == "nearby" then Search.Open() else Search.OpenNearby() end
        end })
    ui.switch:SetPoint("TOPRIGHT", body, "TOPRIGHT", -12, -32)
    ui.search = ns.CreateNGButton(body, "Найти", 84, 24)
    ui.search:SetPoint("RIGHT", ui.switch, "LEFT", -8, 0)
    ui.search:SetScript("OnClick", beginSearch)
    ui.radius = ns.CreateNGLabel(body, "Сохранённые объекты в текущей фазе в радиусе 50 м")
    ui.radius:SetPoint("LEFT", body, "TOPLEFT", 12, -44)
    ui.radius:SetPoint("RIGHT", ui.search, "LEFT", -8, 0)
    ui.radius:SetJustifyH("LEFT")
    ui.query = ns.CreateNGEditBox(body, "ObjectSearch_Query", 400, 24)
    ui.query:SetPoint("TOPLEFT", body, "TOPLEFT", 12, -32)
    ui.query:SetPoint("RIGHT", ui.search, "LEFT", -8, 0)
    ui.query:SetScript("OnEnterPressed", function(self) self:ClearFocus(); beginSearch() end)
    ui.query:SetScript("OnTextChanged", function()
        if mode ~= "lookup" then return end
        emptyHint = nil
        if pending and queryText(ui.query:GetText()) ~= pending.query then
            fail("Запрос изменён. Нажмите «Найти».")
        elseif not pending then
            selected, rows, page, notice = nil, {}, 1, ""
            statusText = "Запрос изменён. Нажмите «Найти»."
            rebuild()
        end
    end)
    ui.status = ns.CreateNGLabel(body, statusText)
    ui.status:SetPoint("TOPLEFT", body, "TOPLEFT", 12, -64)
    ui.status:SetPoint("TOPRIGHT", body, "TOPRIGHT", -12, -64)
    ui.status:SetHeight(32)
    ui.status:SetJustifyH("LEFT")
    ui.status:SetWordWrap(true)

    local section = ns.CreateNGSection(body)
    section:SetPoint("TOPLEFT", body, "TOPLEFT", 12, -100)
    section:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -12, 104)
    ui.list = NNL.Scroll.CreateList(section, {
        rowHeight = 40,
        onClick = function(row)
            if not allowed() or pending then return end
            selected = row
            resultStatus()
            local mover = _G.NobleNextGobMover
            if mover and mover.SelectTemplate then mover.SelectTemplate(row.entry, row.name) end
            if row.guid and mover and mover.RequestTarget then mover.RequestTarget(row.guid) end
            render()
        end,
        renderRow = function(button, row)
            if not button.title then
                button.title = button:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                button.title:SetPoint("TOPLEFT", button, "TOPLEFT", 8, -5)
                button.title:SetPoint("TOPRIGHT", button, "TOPRIGHT", -8, -5)
                button.title:SetJustifyH("LEFT")
                button.title:SetWordWrap(false)
                button.meta = button:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
                button.meta:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 8, 5)
                button.meta:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -8, 5)
                button.meta:SetJustifyH("LEFT")
                button.meta:SetWordWrap(false)
                button.meta:SetTextColor(0.7, 0.7, 0.7)
                button:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
                button:SetScript("OnEnter", function(self)
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:AddLine(self.title:GetText(), 1, 0.82, 0, true)
                    GameTooltip:AddLine(self.meta:GetText(), 0.8, 0.8, 0.8, true)
                    GameTooltip:AddLine(mode == "nearby" and "Нажмите, чтобы выбрать этот спавн в пульте по GUID."
                        or "Нажмите, чтобы перенести номер шаблона (Entry) в пульт.", 1, 1, 1, true)
                    GameTooltip:AddLine("«Поставить здесь» создаст новый объект по шаблону у ног персонажа.", 1, 1, 1, true)
                    GameTooltip:Show()
                end)
                button:SetScript("OnLeave", function() GameTooltip:Hide() end)
            end
            NNL.Theme.Apply(button, row == selected and "rowSelected" or "row")
            button:SetEnabled(allowed() and not pending or false)
            button.title:SetText(display(row.name))
            button.meta:SetText((row.guid and ("Спавн / GUID: " .. row.guid .. "   Шаблон / ") or "")
                .. "Entry: " .. row.entry .. (row.phaseId and ("   Фаза: " .. row.phaseId) or "")
                .. (row.layers and ("   Слои: " .. row.layers) or ""))
        end,
    })
    ui.list:SetPoint("TOPLEFT", section, "TOPLEFT", 6, -6)
    ui.list:SetPoint("BOTTOMRIGHT", section, "BOTTOMRIGHT", -8, 6)
    ui.empty = ns.CreateNGLabel(section, "")
    ui.empty:SetPoint("TOPLEFT", section, "TOPLEFT", 14, -16)
    ui.empty:SetPoint("TOPRIGHT", section, "TOPRIGHT", -30, -16)
    ui.empty:SetJustifyH("LEFT")
    ui.empty:SetWordWrap(true)
    -- Keep both identifiers visible even for long model names.
    local function selectionLine(bottom)
        local label = ns.CreateNGLabel(body, "")
        label:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 12, bottom)
        label:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -308, bottom)
        label:SetJustifyH("LEFT")
        label:SetWordWrap(false)
        return label
    end
    ui.selected, ui.details = selectionLine(78), selectionLine(56)
    ui.decor = NNL.Widgets.CreateButton(body, { text = "Как декор", width = 104, height = 24,
        tooltip = "Найти декор по модели шаблона",
        tooltipLines = { "Подходящие модели и доступные действия появятся в чате.",
            "Выберите «Поставить» и подтвердите отдельную установку. Исходный объект останется на месте." },
        onClick = findDecor })
    ui.decor:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -12, 64)
    ui.layers = NNL.Widgets.CreateButton(body, { text = "Слои", width = 76, height = 24,
        tooltip = "Открыть слои выбранного спавна по GUID",
        onClick = function()
            if allowed() and not pending and mode == "nearby" and selected and selected.guid then
                ns.PhaseLayers.Open("gameobject", selected.guid)
            end
        end })
    ui.layers:SetPoint("RIGHT", ui.decor, "LEFT", -8, 0)
    ui.convert = NNL.Widgets.CreateButton(body, { text = "В декор", width = 88, height = 24,
        tooltip = "Заменить выбранный объект декором",
        tooltipLines = { "Выберите свой одиночный объект и закройте редактор декора.",
            "Проверьте GUID перед подтверждением. Декор останется на месте объекта." },
        onClick = convertSpawn })
    ui.convert:SetPoint("RIGHT", ui.layers, "LEFT", -8, 0)
    ui.spawn = NNL.Widgets.CreateButton(body, { text = "Поставить здесь", width = 144, height = 24,
        tooltip = "Поставить постоянный объект у ног персонажа",
        tooltipLines = { "Используется шаблон (Entry). Поворот и размер найденного спавна не копируются.",
            "Для следующего объекта перейдите в нужное место и нажмите ещё раз." },
        onClick = function() spawn(false) end })
    ui.spawn:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 12, 14)
    ui.temporary = NNL.Widgets.CreateButton(body, { text = "Поставить временно", width = 148, height = 24,
        tooltip = "Поставить объект у ног персонажа на 5 минут",
        tooltipLines = { "Для сохранения последнего временного объекта откройте «Вейпоинты» и нажмите «Запечь объект»." },
        onClick = function() spawn(true) end })
    ui.temporary:SetPoint("LEFT", ui.spawn, "RIGHT", 8, 0)
    -- Grant the selected template to the account of the current target (or to self):
    -- `.collection add <entry> 1` without a character name lets the server pick it.
    ui.collection = NNL.Widgets.CreateButton(body, { text = "В коллекцию цели", width = 128, height = 24,
        tooltip = "Выдать один экземпляр в коллекцию аккаунта цели",
        tooltipLines = { "Сначала выберите игрока. Без цели предмет достанется вам." },
        onClick = function() grantToCollection() end })
    ui.collection:SetPoint("LEFT", ui.temporary, "RIGHT", 8, 0)
    if ns.SetActionTone then
        ns.SetActionTone(ui.switch, "editor")
        ns.SetActionTone(ui.search, "info")
        ns.SetActionTone(ui.decor, "info")
        ns.SetActionTone(ui.layers, "editor")
        ns.SetActionTone(ui.convert, "convert")
        ns.SetActionTone(ui.spawn, "create")
        ns.SetActionTone(ui.temporary, "create")
        ns.SetActionTone(ui.collection, "transfer")
    end
    ui.next = ns.CreateNGButton(body, "Далее", 64, 24)
    ui.next:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -12, 14)
    ui.page = ns.CreateNGEditBox(body, "ObjectSearch_Page", 38, 24)
    ui.page:SetPoint("RIGHT", ui.next, "LEFT", -6, 0)
    ui.page:SetNumeric(true)
    ui.previous = ns.CreateNGButton(body, "Назад", 64, 24)
    ui.previous:SetPoint("RIGHT", ui.page, "LEFT", -6, 0)
    local function goToPage(number)
        if pending or not allowed() then return end
        if number and number == math.floor(number) and number >= 1 and number <= math.max(1, math.ceil(#rows / PAGE_SIZE)) then
            if mode == "nearby" and number ~= page then selected = nil end
            page = number; resultStatus(); rebuild()
        else
            render()
        end
    end
    ui.previous:SetScript("OnClick", function() goToPage(page - 1) end)
    ui.next:SetScript("OnClick", function() goToPage(page + 1) end)
    ui.page:SetScript("OnEnterPressed", function(self) self:ClearFocus(); goToPage(tonumber(self:GetText())) end)
    win.frame:HookScript("OnHide", function()
        if pending then fail("Поиск прерван при закрытии окна.") end
        if mode == "nearby" then selected = nil end
    end)
    -- Both the mover acknowledgement and the plot state can change while
    -- this window stays open. Read only the local state, never query on tick.
    local elapsed = 0
    win.frame:HookScript("OnUpdate", function(_, dt)
        if mode ~= "nearby" then return end
        elapsed = elapsed + dt
        if elapsed < .25 then return end
        elapsed = 0
        refreshConversion()
    end)
    rebuild()
end

function Search.Open(query)
    if not allowed() then return false end
    if mode ~= "lookup" then
        mode, pending, selected, rows, page, notice = "lookup", nil, nil, {}, 1, ""
        statusText, emptyHint = LOOKUP_PROMPT, nil
    end
    if not win then createWindow() end
    win:SetMinimized(false)
    win:Show()
    rebuild()
    query = queryText(query)
    if query ~= "" then
        ui.query:SetText(query)
        beginSearch()
    else
        ui.query:SetFocus()
    end
    return true
end

function Search.OpenNearby()
    if not allowed() then return false end
    if not win then createWindow() end
    mode, pending, selected, rows, page, notice = "nearby", nil, nil, {}, 1, ""
    ui.query:ClearFocus()
    win:SetMinimized(false)
    win:Show()
    rebuild()
    beginSearch()
    return true
end

ns.RegisterAddonPrefix(PREFIX, function(_, message, channel, sender)
    local token = pending
    if not token or not allowed() or channel ~= "WHISPER" or text(sender) == "" or not ns.Util.IsSelfSender(sender)
        or text(UnitGUID("player")) ~= token.character or text(message) == "" or message:sub(2, 5) ~= token.echo then return end
    local opcode, body = message:sub(1, 1), message:sub(6)
    if opcode == "a" and body == "" then
        token.ack = true
    elseif opcode == "m" and token.ack then
        local rawEntry, name = body:match("|Hgameobject_entry:(%d+)|h%[(.-)%]|h")
        local guid
        if token.mode == "nearby" then
            rawEntry = body:match("Entry:%s*(%d+)")
            local rawGuid, label = body:match("|Hgameobject:(%d+)|h%[(.-)%]|h")
            guid = ns.Util.SpawnId(rawGuid)
            name = label and label:match("^(.-)%s+X:")
            if not guid or not name then rawEntry = nil end
        end
        local entry = tonumber(rawEntry)
        local key = guid or entry
        if entry and entry > 0 and entry <= 4294967295 then
            if not token.seen[key] then
                if #token.rows < MAX_RESULTS then
                    token.seen[key] = true
                    token.rows[#token.rows + 1] = {
                        entry = entry, name = name, guid = guid,
                        phaseId = body:match("%[RP phase: (%d+)%]"),
                        layers = guid and body:match("%[RP phase: %d+%]%s+%[RP Layers: ([%d+]+)%]"),
                    }
                else token.truncated = true end
            end
        elseif token.mode == "nearby" and body:match("^Found nearby gameobjects %(distance [%d%.]+%): %d+$") then
            -- The local result count also tracks conversions after the search.
        elseif #token.notices < 3 then
            token.notices[#token.notices + 1] = display(body)
        end
    elseif (opcode == "o" or opcode == "f") and body == "" then
        if opcode == "f" or not token.ack then
            fail("Сервер отклонил поиск. " .. table.concat(token.notices, " "))
            return
        end
        pending, rows, page = nil, token.rows, 1
        if token.mode == "lookup" then table.sort(rows, function(a, b) return a.entry < b.entry end) end
        notice = table.concat(token.notices, " ")
        if token.truncated then notice = "Показаны первые " .. MAX_RESULTS .. " объектов. Уточните запрос. " .. notice end
        resultStatus()
        rebuild()
    end
end, { key = "gm-object-search" })

ns.RegisterSlashCommand("NNGOBSEARCH", Search.Open, { "nngobsearch" })
if ns.RegisterQuickAction then
    ns.RegisterQuickAction({ id = "gobsearch", title = "Поиск объектов", icon = "Interface\\Icons\\inv_misc_spyglass_03",
        order = 204, requiredLevel = 2, allowInCombat = true, onClick = function() return Search.Open() end })
end
ns.Subscribe("RP_LAYERS_READ", "gm-object-search", function(kind, id, phase, layers)
    if kind ~= "gameobject" or mode ~= "nearby" or pending or not allowed() then return end
    for _, row in ipairs(rows) do
        if tostring(row.guid) == id and row.phaseId == phase then
            row.layers = layers
            render()
            return
        end
    end
end)
ns.Subscribe("ACCESS_CHANGED", "gm-object-search", function()
    if not allowed() then
        pending, selected, rows, page, notice = nil, nil, {}, 1, ""
        statusText, emptyHint = LOOKUP_PROMPT, nil
        if ui then rebuild(); win:Hide() end
    end
end)
