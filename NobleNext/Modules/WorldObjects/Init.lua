-- Everyone can inspect decorations. The server checks rights for each edit.
local _, ns = ...
-- Slash handlers, secure hooks and the UI are one instance per addon load.
if ns.WorldObjectsRegistered then return end

local WORLD_SETTINGS_AURA = 1500020
local TITLE = "Декорации"
local Ui = {}

local function Lib()
    local lib = ns and ns.NNL
    if lib then return lib end
    if LibStub then
        local ok, value = pcall(LibStub, "NobleNextLib-1.0", true)
        if ok and value then return value end
    end
    return {}
end

local function PrintError(message)
    if type(ns.PrintError) == "function" then
        ns.PrintError(message)
    else
        print("[NobleNext] " .. tostring(message))
    end
end

-- Режим настройки мира включён, пока на персонаже висит аура 1500020.
-- Любая ошибка клиентского API считается состоянием «выключено»: раздел
-- остаётся рабочим на старых клиентах и в тестовых стабах.
function ns.WorldSettingsActive()
    if not (C_UnitAuras and type(C_UnitAuras.GetPlayerAuraBySpellID) == "function") then
        return false
    end
    local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, WORLD_SETTINGS_AURA)
    return ok and not (issecretvalue and issecretvalue(aura)) and aura ~= nil
end

local topics = {
    editor = ".worldsettings включает и выключает участок. /nnplot или /nnplot editor открывает редактор. /nnplot off закрывает только редактор.",
    status = "/nnplot status - режим, лимит и состояние участка. Обновить данные участка - .gdecor edit.",
    target = "/nnplot target - ближайший видимый предмет. /nnplot info <ID> - сведения о размещении в пределах 100 м.",
    near = "/nnplot near [радиус] - получить ID размещений и ревизии рядом. От 1 до 100 м, по умолчанию 15 м.",
    match = "/nnplot match <entry GO> - найти модель из .gobject target в декоре. Совпадение модели не даёт разрешения на смену формы.",
    stock = "/nnplot stock [entry] [страница] - личный склад. Entry обозначает тип декора. /nnplot stock 0 2 - вторая страница всех типов.",
    add = "/nnplot add <entry> [ID склада] - поставить декор у ног. Личный экземпляр выбирайте через /nnplot stock. Без ID на личном складе нужен экземпляр без окраски.",
    duplicate = "/nnplot duplicate <ID> <ревизия> - повторить у ног один свой декор с его поворотом и масштабом. Связи и окраска не копируются. На личном складе нужен экземпляр без окраски.",
    convert = "/nnplot convert <ID> <go|decor> <ревизия> [group] - создать постоянный GO с GUID спавна или вернуть связанный декор. Для всей группы добавьте group. В форме GO цвета сохраняются, но могут не отображаться.",
    fromgo = "/nnplot fromgo <GUID спавна> [group] - заменить свой GO декором на месте. С group заменяется вся группа. Спавны удаляются. GUID покажет .gobject target.",
    ["return"] = "/nnplot return <ID> <ревизия> - снять свой предмет и вернуть на личный склад в виде декора.",
    store = "/nnplot store <ID> <ревизия> - списать свой служебный декор без возврата на склад. Нужны режим ГМ и право 3112.",
    bring = "/nnplot bring <ID> <ревизия> - перенести прежний GO без GUID к персонажу. Постоянные GO перемещайте через .gobject move <GUID спавна>.",
    editgo = "/nnplot editgo <GUID спавна> - выбрать постоянный GO из .gobject target. Откройте /nnplot и измените его положение, поворот или размер один раз.",
    endgo = "/nnplot endgo - отменить выбор GO до сохранения. Закрывать редактор не нужно. Сам GO на склад не поступает.",
    group = "/nnplot group [ID] - связи выбранной вещи или размещения по ID. Опора перемещается вместе с прикреплёнными вещами.",
    tools = "/nnplot tools [ID] или /nngroup - дерево группы, шаблоны, копирование и возврат. Примеры команд - /nnplot help tools.",
    attach = "Выберите опору в редакторе и введите /nnplot support. Затем выберите предмет и введите /nnplot attach. По ID - /nnplot attach <ID предмета> <ID опоры>.",
    detach = "/nnplot detach [ID] - отделить выбранный предмет или размещение по ID от опоры.",
}
local aliases = { off = "editor", info = "target", support = "attach", bp = "tools" }
local buildHelp = "Для установки и дубля нужны права ГМ на строительство. В личном режиме тратится один экземпляр со склада. В служебном режиме ID склада не нужен."
local idleHelp = "Закройте редактор через /nnplot off. Участок останется открыт. ID размещения и текущую ревизию покажут /nnplot target и /nnplot info <ID>."
local goHelp = "Для правки через /nnplot editgo нужны .gm on, .worldsettings и разрешение на правку. Сначала закройте редактор через /nnplot off."
local convertHelp = "Для смены формы нужны ГМ уровня 2 или выше, права 3067 и 3115, для создания GO - .gobject add, для возврата в декор - .gobject delete."
local fromGoHelp = "В .gm off можно вернуть свой GO из личного декора. В .gm on с правами 3114 и 3116 можно также заменить свой обычный GO служебным декором."

local function GroupToolsAvailable()
    local editor = ns.Properties
    return editor and editor.GroupToolsContext and editor.GroupToolsContext()
end

local function PlotHelp(topic)
    if not topic or topic == "" or topic == "panel" then
        ns.Print(ns.WorldWorkshopLink() .. " /nnplot panel - декор рядом, склад, группы и объекты.")
        if topic == "panel" then return end
    end
    if topic and topic ~= "" then
        topic = aliases[topic] or topic
        if not topics[topic] then return PrintError("Укажите одну команду, например /nnplot help convert. Все команды - /nnplot help.") end
        if topic == "tools" then
            if not GroupToolsAvailable() then
                return PrintError("Сервер не подтвердил доступ к шаблонам. Включите .worldsettings и проверьте /nnplot status.")
            end
            ns.Print("/nnplot tools 42 - группа декора по ID. Для группы GO укажите GUID спавна через /nngroup go 50004903.")
            ns.Print("Дерево связей - .gdecor bp tree decor 42. Перед изменениями закройте редактор через /nnplot off.")
            ns.Print("Сохранить группу с окраской - .gdecor bp save decor 42 Лагерь. Найти ключ шаблона - .gdecor bp list.")
            ns.Print("Проверить комплект - .gdecor bp check plan D123. Запросить установку - .gdecor bp spawn D123.")
            ns.Print("Сверьте состав и подтвердите один раз через .gdecor bp confirm <код из ответа сервера>.")
            ns.Print("Для каждой личной копии нужны вещи с такой же окраской. При снятии служебной группы на личный склад ничего не поступит.")
            return
        end
        ns.Print(topics[topic])
        if topic == "add" or topic == "duplicate" then
            ns.Print(buildHelp)
            ns.Print("На сервере без единой коллекции используйте .gdecor " .. topic .. ". Синтаксис покажет .gdecor help " .. topic .. ".")
        end
        if topic == "editgo" then ns.Print(goHelp) end
        if topic == "convert" or topic == "fromgo" then
            ns.Print(convertHelp)
            ns.Print(fromGoHelp)
            ns.Print("Включите .worldsettings и нажмите ПКМ по предмету. Если редактор открыт, выберите «Завершить правку» или введите /nnplot off.")
            ns.Print("Для служебных моделей M2 и WMO нужен совместимый GO без действий и скриптов. Для личной вещи нужна проверенная пара моделей.")
            ns.Print("Для всей группы добавьте group. Все её объекты должны принадлежать вам и быть видны в пределах 100 м. Максимум 129 с корнем. Для создания группы GO нужны также права 3010 и 3012, для перевода в декор - 3017.")
            ns.Print("Вся группа в GO - /nnplot convert 42 go 7 group. Обратно - /nnplot fromgo 50004903 group. Связи сохраняются, положение, поворот и масштаб берутся на момент возврата.")
            if topic == "convert" then
                ns.Print("Уточните ID и ревизию через /nnplot target. Пример для декора - /nnplot convert 42 go 7. В служебном режиме для возврата нажмите [В декор] в ответе сервера.")
                ns.Print(topics.fromgo)
            else
                ns.Print("Пример для спавна - /nnplot fromgo 50004903. Если требуется только поправить положение GO, используйте /nnplot editgo.")
            end
        end
        if topic == "add" or topic == "duplicate" or topic == "return" or topic == "bring" then ns.Print(idleHelp) end
        return
    end
    ns.Print("/nnplot help <команда> - подробности. Доступные серверные команды - .gdecor. Нажмите [Сведения] в чате, чтобы увидеть действия с предметом.")
    ns.Print(topics.editor)
    ns.Print(topics.status)
    ns.Print(topics.target)
    ns.Print(topics.near)
    ns.Print(topics.match)
    local hint, mode
    if ns.Properties and ns.Properties.WorldStockHint then hint, mode = ns.Properties.WorldStockHint() end
    if hint then ns.Print(hint) end
    if not mode or mode == "personal" then ns.Print(topics.stock) end
    if mode == "personal" or mode == "service" then
        ns.Print(idleHelp)
        ns.Print(buildHelp)
        ns.Print(mode == "personal" and topics.add or "/nnplot add <entry> - поставить служебный декор у ног. В поле поиска склада можно ввести часть пути модели GO, например 6hu_.")
        ns.Print(topics.duplicate)
        ns.Print(topics.convert)
        ns.Print(topics.fromgo)
        ns.Print(convertHelp)
        ns.Print(fromGoHelp)
    end
    if mode == "personal" then
        ns.Print(topics["return"])
        ns.Print(topics.bring)
    elseif mode == "service" then
        ns.Print(topics.store)
        ns.Print(goHelp)
        ns.Print(topics.editgo)
        ns.Print(topics.endgo)
    end
    ns.Print(topics.group)
    if GroupToolsAvailable() then ns.Print(topics.tools) end
    ns.Print(topics.attach)
    ns.Print(topics.detach)
    ns.Print("Включите настройку мира и нажмите ПКМ по декору или объекту. У GO выберите «Переместить» или «Пульт GO». Для смены формы завершите правку кнопкой на панели. Для старой коллекции используйте /collection.")
end

-- Сохраняем ID как строку: Lua округляет большие uint64 при преобразовании в число.
local U64 = "18446744073709551615"
local function PositiveID(value, limit)
    return type(value) == "string" and value:match("^[1-9]%d*$") and (#value < #limit or (#value == #limit and value <= limit))
end

local function InspectPlot(verb, args)
    if verb == "target" then
        if args ~= "" then return PrintError("Введите /nnplot target без аргументов.") end
    elseif verb == "match" then
        if not PositiveID(args, "4294967295") then
            return PrintError("Укажите entry игрового объекта, например /nnplot match 536082.")
        end
    elseif verb == "info" then
        if not PositiveID(args, U64) then
            return PrintError("Укажите ID размещения, например /nnplot info 42.")
        end
    elseif args ~= "" then
        local entry, page = args:match("^(%S+) *(.*)$")
        if (entry ~= "0" and not PositiveID(entry, "4294967295"))
            or (page ~= "" and not PositiveID(page, "4294967295")) then
            return PrintError("Введите /nnplot stock [entry] [страница]. Для всех типов укажите 0, страницы начинаются с 1.")
        end
        args = entry .. (page ~= "" and " " .. page or "")
    end
    return ns.RunGmCommand(".gdecor " .. verb .. (args ~= "" and " " .. args or ""))
end

local function OpenPlot(message, onActivated)
    if issecretvalue and issecretvalue(message) then return end
    if message and message:find("[\r\n]") then return PrintError("Введите одну команду. Справка - /nnplot help.") end
    local action = (message or ""):lower():match("^%s*(.-)%s*$")
    local verb, args = action:match("^(%S+) *(.*)$")
    if action == "panel" or action == "ui" then return ns.OpenWorldWorkshop() end
    if verb == "help" then return PlotHelp(args) end
    if verb == "target" or verb == "info" or verb == "stock" or verb == "match" then return InspectPlot(verb, args) end
    local editor = ns.Properties
    if not editor or not editor.OpenWorldEditor then return PrintError("Загрузите модуль домов NobleNext.") end
    if action == "status" then return editor.WorldEditorStatus() end
    if action == "off" then return editor.CloseWorldEditor() end
    if action == "" or action == "editor" then return editor.OpenWorldEditor(onActivated) end
    if editor.WorldDecorCommand and editor.WorldDecorCommand(action) then return end
    PlotHelp()
end

if ns.RegisterSlashCommand then
    ns.RegisterSlashCommand("NNPLOT", function(text) OpenPlot(text) end, "nnplot")
end

-- Use the ChatActions wire format even when the optional GM addon is absent.
-- Blizzard passes only the payload to SetItemRef. Never run the display text.
local linkPrefix = "addon:NobleNext:gdecor:"
local panelPrefix = "addon:NobleNext:workshop:"
-- Keep contextual warnings (notably a return that breaks links) intact.
local caption = {
    ["Инфо"]="Сведения", ["В GO"]="В игровой объект", ["К ногам"]="К себе",
    ["Дубль"]="Повторить", ["Вернуть"]="На склад",
    ["Всю группу в GO"]="Группу в GO", ["Всю группу в декор"]="Группу в декор",
}

local function colored(link, tone)
    return "|c" .. ns.ActionColors[tone] .. link .. "|r"
end

local function chatLink(payload, title, tone)
    return colored("|H" .. payload .. "|h[" .. title .. "]|h", tone)
end

function ns.WorldWorkshopLink(id)
    local payload = id and "card:" .. id or "open:0"
    local title = id and "Карточка" or TITLE
    return chatLink(panelPrefix .. payload, title, id and "info" or "editor")
end

-- Access.Allows can be permissive. Check the current server shelf and its grants.
local function staffPlot()
    if not (ns.Access and ns.Access.Allows and ns.Access.Allows(2) and ns.WorldSettingsActive()) then return end
    local editor = ns.Properties
    local s = editor and editor.WorldWorkshopState and editor.WorldWorkshopState()
    if s and PositiveID(s.serial, U64) and not s.inside and (s.mode == "service" or s.mode == "personal") then return s end
end

local function readyForMover()
    if InCombatLockdown and InCombatLockdown() then return end
    local s = staffPlot()
    if s and s.mode == "service" and not s.pending and not s.busy and not s.active then return s end
end

local function moverAvailable()
    return NobleNextGobMover and type(NobleNextGobMover.OpenForGuid) == "function"
end

-- Only the success receipts from RoleplayCollectionSpawn and SpawnGroup.
-- Match both copies of the ID. The separate model lookup hint is not a receipt.
local DASH = string.char(226,128,148)
local inspectSuffix = ", ревизия (%d+)%. Проверить " .. DASH .. " %.gdecor info %2%.$"
local imported = "^GO (%d+) переведён в декор ID (%d+)" .. inspectSuffix
local importedGroup = "^В декор переведено (%d+) объектов%. Корень ID (%d+)" .. inspectSuffix
local exportedGroup = "^Создана группа GO из (%d+) объектов%. GUID корня (%d+)%. Вернуть " .. DASH .. " %.gdecor fromgo %2 group%.$"
local function groupSize(count)
    return PositiveID(count, "129") and count ~= "1"
end

local function exchangeLinks(message)
    local source, id, revision = message:match(imported)
    if source and not PositiveID(source, U64) then return end
    if not source then
        local size
        size, id, revision = message:match(importedGroup)
        if size and not groupSize(size) then return end
    end
    if id then
        if PositiveID(id, U64) and PositiveID(revision, U64) then return ns.WorldWorkshopLink(id) end
        return
    end
    local count
    local decor, guid, entry = message:match("^Декор (%d+) стал постоянным GO%. GUID спавна (%d+), entry (%d+)%.$")
    if decor then
        if not PositiveID(decor, U64) or not PositiveID(entry, "4294967295") then return end
    else
        count, guid = message:match(exportedGroup)
        if not groupSize(count) then return end
    end
    if not PositiveID(guid, U64) then return end
    local s = staffPlot()
    if not s or (count and not s.groupConversion) then return end
    -- Personal stock needs an explicit reverse grant. Grouping alone is available to players.
    if s.mode == "personal" and not (count and s.groupPermissions and s.groupPermissions.decor) then return end
    local buttons = chatLink(linkPrefix .. (count and "fromgogroup:" or "fromgo:") .. guid,
        count and "Группу в декор" or "В декор", "convert")
    if s.mode == "service" and moverAvailable() then
        buttons = buttons .. " " .. chatLink(panelPrefix .. "mover:" .. guid .. ":" .. s.serial, "Пульт GO", "editor")
    end
    return buttons
end

-- RoleplayCollectionTrade::Invite prints manual commands for clients without
-- Trade.lua. Keep the terms, never copy a ticket into a clickable payload.
local dot = " " .. string.char(194, 183) .. " "
local tradeTerms = "^(([^ ]+)" .. dot .. ".-" .. dot .. ".-" .. dot
    .. "цвета %d+/%d+/%d+" .. dot .. "%d+ жет%." .. dot .. "комиссия %d+%.) "
local tradeEnd = "%. Отмена " .. DASH .. " %.gdecor trade cancel (%d+)%. Срок (%d+) с%.$"
local tradeOffer = tradeTerms .. "Принять " .. DASH .. " %.gdecor trade accept (%d+)" .. tradeEnd
local tradeWaiting = tradeTerms .. "Ожидается ответ получателя" .. tradeEnd
local function tradeReceipt(message)
    if not ns.DecorTrade or type(ns.DecorTrade.Open) ~= "function" or message:find("[|%z\r\n]") then return end
    local terms, kind, accept, cancel, seconds = message:match(tradeOffer)
    if terms then
        if accept ~= cancel then return end
    else
        terms, kind, cancel, seconds = message:match(tradeWaiting)
    end
    if (kind ~= "Покупка" and kind ~= "Продажа" and kind ~= "Подарок") or terms:find(".gdecor", 1, true)
        or not PositiveID(cancel, U64) or not PositiveID(seconds, "60") then return end
    if not accept then terms = terms .. " Ожидается ответ получателя." end
    return terms .. " Срок " .. seconds .. " с. " .. chatLink(panelPrefix .. "trade:0", "Открыть торговлю", "transfer")
end

local function panelReceipt(message)
    return message:find("^Режим настройки мира включён%.") or message == "Режим настройки мира выключен."
        or message:find("^Мировой декор%. Справка " .. string.char(226, 128, 148) .. " %.gdecor help ")
        or message:find("^На складе Battle%.net по запросу ")
        or message:find("^Окрашенных копий на вашем складе по запросу ")
        or message:find("^Открыт личный склад Battle%.net%.")
        or message:find("^Служебный каталог%. Личные вещи не расходуются%.")
        or message == "На складе Battle.net нет свободных экземпляров по этому запросу."
        or message == "На вашем складе нет подходящих окрашенных копий."
        or message:find("^Мировой декор в радиусе %d+ м%. Показано 0 из 0%.$")
        or message:find("^Видимый предмет в радиусе %d+ м не найден%.$")
        or message:find("^Моделей в каталоге декора " .. string.char(226, 128, 148) .. " 0%.")
        or message == "На этой странице нет шаблонов."
end

-- Color the rendered copy only. Each chat frame receives the original message,
-- while TrinityCore whispers and AIO continue to carry the unmodified payload.
local function decorate(link, action, label)
    local tone = ns.WorldActionTones[action]
    if not tone then return end
    if caption[label] then link = link:gsub("%[[^|%]]+%]", "[" .. caption[label] .. "]") end
    return colored(link, tone)
end

local tipsReady, RegisterLinkTips
local function RegisterChatFilter()
    local filter = ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter or ChatFrame_AddMessageEventFilter
    if not filter then return false end
    filter("CHAT_MSG_SYSTEM", function(_, event, message, ...)
        -- A late tooltip must not keep an ADDON_LOADED listener alive.
        tipsReady = tipsReady or RegisterLinkTips()
        if event ~= "CHAT_MSG_SYSTEM" or (issecretvalue and issecretvalue(message))
            or type(message) ~= "string" or message:find(panelPrefix, 1, true) then return false end
        if message:find(".gdecor trade cancel ", 1, true) then
            local out = tradeReceipt(message)
            if out then return false, out, ... end
            return false
        elseif message:find(linkPrefix, 1, true) then
            local raw = ns.UnwrapDecorLinks(message)
            local out = raw:gsub("(|Haddon:NobleNext:gdecor:([a-z]+):[%d:]+|h%[([^|%]]+)%]|h)", decorate)
            local id = raw:match("|Haddon:NobleNext:gdecor:info:(%d+)|h%[Инфо%]|h")
                or raw:match("|Haddon:NobleNext:gdecor:info:(%d+)|h%[Сведения%]|h")
            if PositiveID(id, U64) then out = out .. " " .. ns.WorldWorkshopLink(id) end
            if out ~= message then return false, out, ... end
            return false
        elseif message:find("^Открыта служебная библиотека ГМ%.") and NobleNextGobMover and NobleNextGobMover.OpenNearby then
            -- The service receipt can arrive before UNIT_AURA and the shelf serial.
            -- Only offer navigation here. Re-read the active plot on click.
            return false, message .. " " .. chatLink(panelPrefix .. "radar:0", "Радар GO", "editor"), ...
        elseif panelReceipt(message) then
            return false, message .. " " .. ns.WorldWorkshopLink(), ...
        end
        local links = exchangeLinks(message)
        if links then return false, message .. " " .. links, ... end
        return false
    end)
    return true
end

local groupLinks = { convertgogroup = "convertgo", convertdecorgroup = "convertdecor", fromgogroup = "fromgo" }
local function PlotLink(link, _, button)
    if issecretvalue and (issecretvalue(link) or issecretvalue(button)) then return end
    if button ~= "LeftButton" or type(link) ~= "string"
        or link:find("|", 1, true) or (IsModifiedClick and IsModifiedClick("CHATLINK")) then return end
    if link == panelPrefix .. "open:0" then return ns.OpenWorldWorkshop() end
    if link == panelPrefix .. "trade:0" then
        -- Exactly /nntrade. Old messages can only open the current trade screen.
        if ns.DecorTrade and type(ns.DecorTrade.Open) == "function" then return ns.DecorTrade.Open() end
        return
    end
    if link == panelPrefix .. "radar:0" then
        if readyForMover() and NobleNextGobMover and NobleNextGobMover.OpenNearby then
            return NobleNextGobMover.OpenNearby()
        end
        return
    end
    local card = link:match("^addon:NobleNext:workshop:card:(%d+)$")
    if PositiveID(card, U64) then return ns.OpenWorldWorkshop(card) end
    local guid, serial = link:match("^addon:NobleNext:workshop:mover:(%d+):(%d+)$")
    if guid then
        local s = readyForMover()
        if s and s.serial == serial and PositiveID(guid, U64) and moverAvailable() then
            return NobleNextGobMover.OpenForGuid(guid)
        end
        return
    end
    if link:sub(1, #linkPrefix) ~= linkPrefix then return end
    local action, id, extra
    if ns.ChatActions and ns.ChatActions.Parse then
        local kind
        kind, action, id, extra = ns.ChatActions.Parse(link)
        if kind ~= "gdecor" then return end
    else
        local fields = link:sub(#linkPrefix + 1)
        action, id, extra = fields:match("^(%l+):(%d+):(%d+)$")
        if not action then action, id = fields:match("^(%l+):(%d+)$") end
    end
    if not id then return end
    -- Navigation only. A link may originate in another player's chat.
    -- Never accept a token or send an edit through a blueprint link.
    if action == "layout" or action == "tools" or action == "gotools" then
        local editor = ns.Properties
        if not editor or not editor.OpenGroupTools or not GroupToolsAvailable() then return end
        if action == "layout" and not extra then return editor.OpenGroupTools("decor", nil, nil, "D" .. id) end
        if action == "tools" then return editor.OpenGroupTools("decor", id, extra) end
        if action == "gotools" and not extra then return editor.OpenGroupTools("go", id) end
        return
    end
    local args = id .. (extra and " " .. extra or "")
    if action == "info" or action == "match" or action == "stock" then
        return InspectPlot(action, args)
    end
    local group = groupLinks[action]
    action = group or action
    if action == "convertgo" or action == "convertdecor" then
        if not extra then return end
        args = id .. " " .. action:sub(8) .. " " .. extra
        action = "convert"
    elseif action ~= "add" and action ~= "duplicate" and action ~= "return" and action ~= "bring"
        and action ~= "editgo" and action ~= "fromgo" and action ~= "store" then
        return
    end
    if group then args = args .. " group" end
    local editor = ns.Properties
    if editor and editor.WorldDecorCommand then editor.WorldDecorCommand(action .. " " .. args, true) end
end

-- These links are available without the optional GM chat addon. Never use
-- the caption or resolve a placement on hover, even for a server-looking link.
local decorTips = {
    info = {"Сведения", "Показать в чате сведения о размещении и доступные действия."},
    match = {"Совпадения", "Найти декор по модели GO. Совпадение модели не даёт права на смену формы.", "entry"},
    stock = {"Склад", "Показать свободные экземпляры на личном складе и их окраску.", "stock"},
    add = {"Поставить", "Поставить декор у ног персонажа. Без ID склада в личном режиме нужна неокрашенная копия.", "add"},
    duplicate = {"Повторить", "Поставить копию у ног с тем же поворотом и размером, без окраски и связей. В личном режиме нужна свободная неокрашенная копия.", "revision"},
    bring = {"К себе", "Перенести существующий объект к ногам персонажа. Копии не создаются.", "revision"},
    ["return"] = {"На склад", "Вернуть один предмет на личный склад. Снятие главной опоры разрывает связи всей группы.", "revision"},
    store = {"Списать", "Удалить один служебный предмет без возврата на склад.", "revision"},
    convertgo = {"В игровой объект", "Заменить декор постоянным GO на том же месте. У объекта появится свой GUID.", "revision"},
    convertdecor = {"В декор", "Заменить GO декором на том же месте. Связанный постоянный объект будет удалён.", "revision"},
    convertgogroup = {"Группу в GO", "Заменить всю группу вместе с опорой постоянными GO. Каждый получит свой GUID.", "revision"},
    convertdecorgroup = {"Группу в декор", "Заменить всю группу декором. Игровые объекты будут удалены, расстановка и связи сохранятся.", "revision"},
    tools = {"Группа", "Открыть дерево связей и инструменты группы.", "revision"},
    layout = {"Шаблон", "Открыть сохранённый шаблон группы для просмотра."},
    gotools = {"Группа GO", "Открыть инструменты группы игровых объектов.", "guid"},
    editgo = {"Правка GO", "Выбрать постоянный GO для изменения положения, поворота или размера в редакторе.", "guid"},
    fromgo = {"В декор", "Заменить постоянный GO декором на том же месте. Спавн GO будет удалён.", "guid"},
    fromgogroup = {"Группу в декор", "Заменить всю группу декором с сохранением связей. Спавны GO будут удалены.", "guid"},
}
local workshopTips = {
    open = {TITLE, "Открыть панель декораций, личный склад и инструменты групп.", "open"},
    radar = {"Радар GO", "Открыть список ближайших игровых объектов в служебном режиме.", "open"},
    trade = {"Открыть торговлю", "Показать текущее предложение. Решение принимается в окне торговли.", "open"},
    card = {"Карточка", "Открыть панель декораций и запросить свежие сведения о размещении."},
    mover = {"Пульт GO", "Открыть пульт для этого GO на текущем служебном участке.", "mover"},
}
local function LinkTip(link)
    if (issecretvalue and issecretvalue(link)) or (canaccessvalue and not canaccessvalue(link))
        or type(link) ~= "string" or #link > 90 then return end
    local tips, fields
    if link:sub(1, #linkPrefix) == linkPrefix then
        tips, fields = decorTips, link:sub(#linkPrefix + 1)
    elseif link:sub(1, #panelPrefix) == panelPrefix then
        tips, fields = workshopTips, link:sub(#panelPrefix + 1)
    else return end
    local action, id, extra = fields:match("^([a-z]+):(%d+):(%d+)$")
    if not action then action, id = fields:match("^([a-z]+):(%d+)$") end
    local tip = tips[action]
    if not tip then return end
    local kind, u32 = tip[3], "4294967295"
    if kind == "open" then
        if id == "0" and not extra then return tip[1], tip[2] end
        return
    end
    local target
    if kind == "stock" or kind == "add" or kind == "entry" then
        if not PositiveID(id, u32) and not (kind == "stock" and id == "0") then return end
        if extra and (kind == "entry" or not PositiveID(extra, kind == "stock" and u32 or U64)) then return end
        target = id == "0" and "все модели" or "entry " .. id
        if extra then target = target .. (kind == "stock" and ", стр. " or ", ID склада ") .. extra end
    else
        if not PositiveID(id, U64) then return end
        if kind == "revision" or kind == "mover" then
            if not PositiveID(extra, U64) then return end
        elseif extra then return end
        target = ((kind == "guid" or kind == "mover") and "GUID " or "ID ") .. id
        if kind == "revision" then target = target .. ", ревизия " .. extra end
    end
    return tip[1] .. " (" .. target .. ")", tip[2]
end

local tipOwner, tipChat
local function ShowLinkTip(chat, link)
    local title, body = LinkTip(link)
    if not title or not GameTooltip or (GameTooltip.IsForbidden and GameTooltip:IsForbidden()) then return end
    tipOwner = tipOwner or CreateFrame("Frame", nil, UIParent)
    tipChat = chat
    GameTooltip:SetOwner(tipOwner, "ANCHOR_CURSOR")
    GameTooltip:ClearLines()
    GameTooltip:AddLine(title, 1, 0.82, 0)
    GameTooltip:AddLine(body, 1, 1, 1, true)
    GameTooltip:Show()
end

local function HideLinkTip(chat)
    if not tipOwner or tipChat ~= chat then return end
    tipChat = nil
    if GameTooltip and not (GameTooltip.IsForbidden and GameTooltip:IsForbidden())
        and GameTooltip:IsOwned(tipOwner) then GameTooltip:Hide() end
end

RegisterLinkTips = function()
    if not GameTooltip or not CreateFrame then return false end
    if EventRegistry and type(EventRegistry.RegisterCallback) == "function" then
        EventRegistry:RegisterCallback("ChatFrame.OnHyperlinkEnter", function(_, chat, link) ShowLinkTip(chat, link) end, Ui)
        EventRegistry:RegisterCallback("ChatFrame.OnHyperlinkLeave", function(_, chat) HideLinkTip(chat) end, Ui)
    elseif type(hooksecurefunc) == "function" and type(ChatFrame_OnHyperlinkEnter) == "function"
        and type(ChatFrame_OnHyperlinkLeave) == "function" then
        hooksecurefunc("ChatFrame_OnHyperlinkEnter", ShowLinkTip)
        hooksecurefunc("ChatFrame_OnHyperlinkLeave", HideLinkTip)
    else return false end
    return true
end

-- The filter and SetItemRef can arrive in either order. Keep the first
-- working click path even if EventRegistry loads after the secure hook.
local filterReady, linkReady
local function RegisterChatHandlers()
    filterReady = filterReady or RegisterChatFilter()
    tipsReady = tipsReady or RegisterLinkTips()
    if not linkReady then
        if EventRegistry and EventRegistry.RegisterCallback then
            EventRegistry:RegisterCallback("SetItemRef", function(_, ...) PlotLink(...) end, Ui)
            linkReady = true
        elseif type(hooksecurefunc) == "function" and type(SetItemRef) == "function" then
            hooksecurefunc("SetItemRef", PlotLink)
            linkReady = true
        end
    end
    return filterReady and linkReady
end

if not RegisterChatHandlers() and CreateFrame then
    local listener = CreateFrame("Frame")
    listener:RegisterEvent("ADDON_LOADED")
    listener:RegisterEvent("PLAYER_LOGIN")
    listener:SetScript("OnEvent", function(self)
        if RegisterChatHandlers() then self:UnregisterAllEvents() end
    end)
end

-- Карточки не дублируют игровую логику: они идут через тот же реестр быстрых
-- действий, который на клике перепроверяет доступность и бой.
local function RunQuickAction(id)
    if type(ns.RunQuickAction) == "function" then return ns.RunQuickAction(id) end
    if type(ns.ExecuteQuickAction) == "function" then return ns.ExecuteQuickAction(id) end
    PrintError("Быстрые действия недоступны. Откройте главное окно командой /nn.")
    return false
end

local function State()
    local editor = ns.Properties
    local data = editor and editor.WorldWorkshopState and editor.WorldWorkshopState() or {}
    data.enabled = ns.WorldSettingsActive()
    local api = _G.NobleNextCollection
    data.legacy = not data.mode and api and api.UsesServerStorage and not api.UsesServerStorage()
    return data
end

local function availability(button, enabled, reason)
    if button.SetEnabledEx then button:SetEnabledEx(enabled, reason)
    else button:SetEnabled(enabled) end
end

local function RefreshStatus()
    if not Ui.Status then return end
    local s = State()
    local text
    if s.inside then
        text = "Вы в доме. Откройте «Мои дома» для управления интерьером."
    elseif not s.enabled then
        text = "Для осмотра выберите радиус. Для расстановки включите настройку мира."
    elseif s.mode == "service" then
        text = "|cffffd36bБиблиотека ГМ|r    Установка бесплатна. Снятый декор не попадает на личный склад."
    elseif s.mode == "personal" then
        text = "|cff94e3bbЛичный склад|r    Свободно " .. s.available .. " шт. На установку нужен один экземпляр."
    elseif s.mode == "denied" then
        text = "Склад недоступен. Для личного режима выключите режим ГМ."
    else
        text = "Настройка включена. Если склад не появился, нажмите «Обновить участок»."
    end
    Ui.Status:SetText(text)
    Ui.Count:SetText(s.enabled and s.used and s.limit and ("На карте  " .. s.used .. " / " .. s.limit) or "")
    Ui.Toggle:SetText(s.enabled and "Выключить настройку" or "Включить настройку")
    local wait = s.inside and "Для работы в доме откройте «Мои дома»."
        or s.pending and "Дождитесь открытия редактора."
        or not s.enabled and "Сначала включите настройку мира."
        or s.busy and "Дождитесь завершения операции." or "Уточните состояние участка."
    availability(Ui.Toggle, not s.inside and not s.pending, wait)
    Ui.Plot:SetText(s.active and "Закрыть редактор" or "Редактор декора")
    availability(Ui.Plot, s.active or (s.enabled and not s.inside and not s.busy and s.mode ~= "denied"),
        s.mode == "denied" and text or wait)
    availability(Ui.Refresh, s.enabled and not s.inside and not s.busy and not s.active,
        s.active and "Сначала закройте редактор." or wait)
    Ui.Other:SetText(s.legacy and "Коллекция" or "Мои дома")
    availability(Ui.Other, not s.active, "Сначала закройте редактор декора.")
    if Ui.Workshop then Ui.Workshop.refresh(s) end
end

function ns.RefreshWorldWorkshop()
    if ns.RefreshWorldContext then ns.RefreshWorldContext() end
    if Ui.Frame and Ui.Frame:IsVisible() then RefreshStatus() end
end

-- Housing is a fullscreen panel. UIParent is hidden while the native
-- editor is active. Only the two editing panels follow that specific host.
local function InEditor()
    return HouseEditorFrame and GetAppropriateTopLevelParent
        and GetAppropriateTopLevelParent() == HouseEditorFrame
end

function ns.BindWorldEditorPanel(window, floating)
    if not window or not window.frame or not FrameUtil or not FrameUtil.SetParentMaintainRenderLayering
        or not EventRegistry or not EventRegistry.RegisterCallback then return end
    local frame = window.frame
    local function update()
        local editor = InEditor()
        local host = editor and HouseEditorFrame or UIParent
        if host and frame:GetParent() ~= host then
            FrameUtil.SetParentMaintainRenderLayering(frame, host)
        end
        if floating and window.headerBtn then window.headerBtn:SetShown(not editor) end
    end
    EventRegistry:RegisterCallback("UI.AlternateTopLevelParentChanged", update, frame)
    update()
end

function ns.OpenWorldWorkshop(id, browse)
    if InCombatLockdown and InCombatLockdown() then return PrintError("Дождитесь окончания боя.") end
    if InEditor() and ns.PopoutModule then
        local ok, window = ns.PopoutModule("worldobjects")
        if not ok or not window then return false end
        if Ui.Floating ~= window then
            Ui.Floating = window
            ns.BindWorldEditorPanel(window, true)
        end
        window:SetMinimized(false)
    else
        ns.ShowModule("worldobjects")
    end
    if not Ui.Workshop or not Ui.Frame:IsVisible() then return false end
    RefreshStatus()
    if id then Ui.Workshop.inspect(id)
    elseif browse == "near" then Ui.Workshop.near()
    elseif browse == "target" then Ui.Workshop.inspect() end
    return true
end

local function CreateSection(parent, title, height, offsetY)
    local Widgets = Lib().Widgets or {}
    local section
    if type(Widgets.CreateSection) == "function" then
        section = Widgets.CreateSection(parent, { title = title, height = height })
    else
        section = CreateFrame("Frame", nil, parent, "BackdropTemplate")
        section:SetHeight(height)
        local heading = section:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        heading:SetPoint("TOPLEFT", section, "TOPLEFT", 12, -8)
        heading:SetText(title)
        section.Title = heading
    end
    section:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -offsetY)
    section:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -offsetY)
    return section
end

local function CreateText(parent, text, top)
    local Widgets = Lib().Widgets or {}
    local label
    if type(Widgets.CreateLabel) == "function" then
        label = Widgets.CreateLabel(parent, { text = text })
    else
        label = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetText(text)
    end
    label:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, -top)
    label:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -12, -top)
    label:SetJustifyH("LEFT")
    if label.SetWordWrap then label:SetWordWrap(true) end
    return label
end

local function CreateActionButton(parent, text, width, tooltip, onClick)
    local Widgets = Lib().Widgets or {}
    if type(Widgets.CreateButton) == "function" then
        local button = Widgets.CreateButton(parent, {
            text = text,
            width = width,
            height = 26,
            variant = "secondary",
            onClick = onClick,
        })
        if Widgets.SetTooltip then
            Widgets.SetTooltip(button, function() return button:GetText(), tooltip end)
        end
        return button
    end
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 26)
    if button.SetText then button:SetText(text) end
    button:SetScript("OnClick", onClick)
    return button
end

local function Build(parent)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetAllPoints(parent)
    frame:Hide()
    Ui.Frame = frame

    local world = CreateSection(frame, "Расстановка в мире", 102, 0)
    Ui.Status = CreateText(world, "", 29)
    Ui.Count = CreateText(world, "", 7)
    Ui.Count:SetJustifyH("RIGHT")
    local toggle = CreateActionButton(world, "Включить настройку", 166,
        "Открыть или закрыть участок вокруг персонажа. Для осмотра предметов участок не нужен.",
        function() RunQuickAction("worldsettings") end)
    toggle:SetPoint("BOTTOMLEFT", world, "BOTTOMLEFT", 12, 12)
    Ui.Toggle = toggle
    local plot = CreateActionButton(world, "Редактор декора", 140,
        "Выберите модель, поставьте её в мире и настройте положение. После закрытия редактора участок останется открыт.",
        function()
            if State().active then return OpenPlot("off") end
            OpenPlot("editor", function()
                if Ui.Floating and Ui.Floating:IsShown() then Ui.Floating:Hide() end
                if frame:IsVisible() and ns._shell and ns._shell:IsShown() then ns._shell:Hide() end
            end)
        end)
    plot:SetPoint("LEFT", toggle, "RIGHT", 8, 0)
    Ui.Plot = plot
    Ui.Refresh = CreateActionButton(world, "Обновить участок", 138, "Повторно запросить участок и склад у сервера.",
        function() ns.RunGmCommand(".gdecor edit") end)
    Ui.Refresh:SetPoint("LEFT", plot, "RIGHT", 6, 0)
    Ui.Other = CreateActionButton(world, "Мои дома", 99, "Открыть список домов. На сервере со старым складом открывается коллекция объектов.",
        function()
            local s = State()
            if not s.active then RunQuickAction(s.legacy and "collection" or "properties") end
        end)
    Ui.Other:SetPoint("LEFT", Ui.Refresh, "RIGHT", 6, 0)
    ns.SetActionTone(toggle, "editor")
    ns.SetActionTone(plot, "editor")
    ns.SetActionTone(Ui.Refresh, "info")
    ns.SetActionTone(Ui.Other, "editor")

    if ns.BuildWorldWorkshop then
        Ui.Workshop = ns.BuildWorldWorkshop(frame, State, CreateSection, CreateActionButton)
        frame:SetScript("OnHide", Ui.Workshop.reset)
    end

    -- Аура может появиться или исчезнуть, пока раздел открыт; OnShow обновляет
    -- статус после переключения раздела, потому что скрытые фреймы не получают
    -- события UNIT_AURA.
    frame:RegisterEvent("UNIT_AURA")
    frame:RegisterEvent("PLAYER_LEAVING_WORLD")
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    frame:SetScript("OnEvent", function(_, event, unit)
        if event == "PLAYER_LEAVING_WORLD" then
            if Ui.Workshop then Ui.Workshop.reset() end
        elseif event ~= "UNIT_AURA" or unit == "player" or unit == nil then
            ns.RefreshWorldWorkshop()
        end
    end)
    frame:SetScript("OnShow", RefreshStatus)
    RefreshStatus()
    return frame
end

local function InitWorldObjectsModule(parent)
    if not Ui.Frame then Build(parent) end
    if Ui.Frame then
        Ui.Frame:ClearAllPoints()
        Ui.Frame:SetAllPoints(parent)
    end
    RefreshStatus()
    return Ui.Frame
end

ns.RegisterModule({
    id = "worldobjects",
    title = TITLE,
    tooltip = "Осмотреть декор и открыть склад. В режиме настройки мира нажмите ПКМ по предмету для быстрых действий.",
    order = 25,
    group = "player",
    groupOrder = 5,
    groupLabel = "Игрок",
    icon = "Interface\\Icons\\INV_Box_01",
    requiredLevel = 0,
    init = InitWorldObjectsModule,
})
ns.WorldObjectsRegistered = true
