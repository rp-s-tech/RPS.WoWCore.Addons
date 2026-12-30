local _, ns = ...
local P = ns.Properties
if not P then return end
local Lib = LibStub("NobleNextLib-1.0")
local ui, pending, popup
local maxId, maxDecor = "18446744073709551615", "140737488355327"

-- Native GO GUIDs and receipt numbers are decimal strings, never Lua doubles.
local function safe(value)
    if issecretvalue and issecretvalue(value) then return "" end
    return type(value) == "string" and value or ""
end

local function unsigned(value, limit)
    limit = limit or maxId
    return value:match("^[1-9]%d*$") and (#value < #limit or (#value == #limit and value <= limit))
end

local function validKey(value)
    return value:sub(1, 1) == "D" and unsigned(value:sub(2))
end

local function validName(name)
    return name ~= "" and not name:find("[%c|]") and not name:find("\194[\128-\159]")
        and not name:find("^%s") and not name:find("%s$") and select(2, name:gsub("[^\128-\191]", "")) <= 64
end

local function selection()
    local id = safe(P.GroupToolsSelection and P.GroupToolsSelection())
    if unsigned(id, maxDecor) then return id end
end

local function available(button, reason)
    if button.SetEnabledEx then button:SetEnabledEx(not reason, reason or "")
    else button:SetEnabled(not reason) end
end

local function updateConfirm()
    local code = safe(ui.token:GetText())
    available(ui.confirm, not pending and "Сначала запросите действие над группой или шаблоном."
        or GetTime() >= pending.expires and "Запросите действие заново."
        or not unsigned(code) and "Дождитесь кода от сервера."
        or pending.code and pending.code ~= code and "Сверьте код с ответом сервера.")
end

local function clearRequest()
    pending, popup, ui.conversion = nil, nil, nil
    ui.token:SetText("")
    ui.token:SetEnabled(false)
    updateConfirm()
    ui.note:SetText("При установке, копировании, снятии или удалении код появится здесь. Сверьте условия в чате и подтвердите действие.")
end

local function conversionBlock()
    return P.GroupConversionBlock(ui.kind == "decor" and "go" or "decor")
end

local function refreshFields()
    local id, key = safe(ui.id:GetText()), safe(ui.key:GetText())
    local page = safe(ui.page:GetText())
    local decor = ui.kind == "decor"
    local source = not unsigned(id, decor and maxDecor or maxId)
        and (decor and "Выберите предмет через «Рядом» или в редакторе." or "Выберите постоянный объект в панели ГМ.")
    local plan = not validKey(key) and "Нажмите «Мои шаблоны», затем «Открыть» в чате."
    local pageError = not unsigned(page, "10000") and "Укажите страницу от 1 до 10000."
    local write = ui.blocked
    available(ui.info, source or not decor and not unsigned(id, "4294967295") and "Для длинного номера откройте «Дерево».")
    available(ui.tree, source)
    available(ui.check, source)
    available(ui.copy, write or source)
    available(ui.store, write or source or not decor and "Сначала переведите группу объектов в декор.")
    available(ui.convert, write or conversionBlock() or source or decor and not unsigned(safe(ui.revision:GetText()))
        and "Нажмите «Сведения», затем «Группа» в чате для получения версии предмета.")
    available(ui.suggest, source or safe(ui.name:GetText()) ~= "" and "Очистите название, чтобы подставить номер группы.")
    available(ui.save, write or source or not validName(safe(ui.name:GetText())) and "Введите название до 64 символов без разметки и пробелов по краям.")
    available(ui.list, pageError)
    available(ui.prev, pageError or page == "1" and "Это первая страница.")
    available(ui.next, pageError or page == "10000" and "Это последняя доступная страница.")
    available(ui.contents, plan)
    available(ui.stock, plan)
    available(ui.spawn, write or plan)
    available(ui.erase, write or plan)
end

local function modeChanged()
    if not ui or not ui.shell:IsShown() then return end
    local serial, mode, busy, groups, active = P.GroupToolsContext()
    if not serial or serial ~= ui.serial or mode ~= ui.mode or not groups then
        ui.shell:Hide()
        return
    end
    local combat = InCombatLockdown and InCombatLockdown()
    local wait = combat and "Дождитесь окончания боя." or busy and "Дождитесь сохранения."
    ui.blocked = wait or active and "Закройте редактор для изменения всей группы."
    if ui.blocked and (pending or popup or ui.conversion) then clearRequest() end
    if not active or combat then ui.support = nil end
    local stock = mode == "service" and "Служебная библиотека ГМ" or "Личный склад"
    ui.status:SetText(stock .. " - " .. (combat and "в бою" or busy and "сохранение" or active and "редактор открыт" or "редактор закрыт"))
    ui.editor:SetText(active and "Закрыть редактор" or "Открыть редактор")
    available(ui.editor, wait)
    local current = active and selection() or nil
    local needItem = wait or not active and "Откройте редактор, чтобы связать предметы."
        or not current and "Выберите размещённый предмет в редакторе."
    ui.current = current
    ui.selection:SetText("В редакторе - " .. (current or "нет выбора") .. "     Опора - " .. (ui.support or "не выбрана"))
    available(ui.pick, needItem)
    available(ui.supportButton, needItem)
    available(ui.attach, needItem or not ui.support and "Сначала выберите опору."
        or current == ui.support and "Теперь выберите другой предмет.")
    available(ui.detach, needItem)
    refreshFields()
end

-- The server may resolve an opaque editor selection after the native event.
P.RefreshGroupSelection = modeChanged

local function ready(write)
    if not ui or not ui.shell:IsShown() then return false end
    local serial, mode, busy, groups, active = P.GroupToolsContext()
    if not serial or serial ~= ui.serial or mode ~= ui.mode or not groups then
        ui.shell:Hide()
        ns.PrintError("Участок или режим склада изменился. Откройте группы заново.")
        return false
    end
    if write then
        if InCombatLockdown and InCombatLockdown() then ns.PrintError("Дождитесь окончания боя.") return false end
        if busy then ns.PrintError("Дождитесь сохранения предыдущего действия.") return false end
        if active then ns.PrintError("Нажмите «Закрыть редактор». Участок останется открыт.") return false end
    end
    return true
end

local function send(command)
    if #command > 240 then ns.PrintError("Команда слишком длинная. Сократите название.") return false end
    if not ns.RunGmCommand or not ns.RunGmCommand(command) then
        ns.PrintError("Не удалось отправить запрос. Проверьте подключение.")
        return false
    end
    return true
end

-- A confirm dialog can remain queued across selection, mode and map changes.
-- Do not replay a queued callback against a new plot or a changed field.
local function confirm(command, question, expires)
    if popup then return end
    local request = {}
    popup = request
    Lib.Confirm.Show({
        text = question .. "\n" .. command, acceptLabel = "Подтвердить", cancelLabel = "Отмена",
        onCancel = function() if popup == request then popup = nil end end,
        onAccept = function()
            if popup ~= request then return end
            popup = nil
            if not ready(true) then return end
            clearRequest()
            if expires and GetTime() >= expires then
                return ns.PrintError("Срок подтверждения истёк. Запросите проверку действия заново.")
            end
            if send(command) then ui.note:SetText("Запрос отправлен. Дождитесь сообщения сервера в чате.") end
        end,
    })
end

local function applyPreview()
    if not ready(true) or not pending then return end
    if GetTime() >= pending.expires then
        clearRequest()
        return ns.PrintError("Срок подтверждения истёк. Запросите проверку действия заново.")
    end
    local code = safe(ui.token:GetText())
    if not unsigned(code) then return ns.PrintError("Введите число из последнего ответа сервера.") end
    if pending.code and pending.code ~= code then
        ui.token:SetText(pending.code)
        return ns.PrintError("Код не совпадает с ответом на вашу заявку. Проверьте действие.")
    end
    confirm(".gdecor bp confirm " .. code, pending.question .. "\nСверьте действие и код с последним ответом сервера.", pending.expires)
end

-- Only fill the field for the request made in this panel. Another panel, a
-- hand-typed command or an old area packet must never authorize a different action.
function P.AcceptGroupPreview(serial, code, action, kind, id)
    if not pending or pending.code or safe(serial) ~= ui.serial or GetTime() >= pending.expires
        or safe(action) ~= pending.action or safe(kind) ~= pending.kind or safe(id) ~= pending.id
        or not unsigned(safe(code)) or not ready(true) then return end
    pending.code = code
    if safe(ui.token:GetText()) ~= code then ui.token:SetText(code) end
    updateConfirm()
    ui.note:SetText("Код получен. Перед подтверждением сверьте состав группы и условия в чате.")
end

local function preview(command, question, action, kind, id)
    if pending and pending.command == command and GetTime() < pending.sent + 1 then return end
    clearRequest()
    local now = GetTime()
    pending = {
        command = command, sent = now, expires = now + 60, question = question,
        action = action, kind = kind, id = kind == "plan" and id:sub(2) or id,
    }
    ui.note:SetText("Сверьте условия в чате. Код заполнится автоматически. Если его нет, введите код из ответа сервера в течение 60 секунд.")
    ui.token:SetEnabled(true)
    if not send(command) then return clearRequest() end
    local request = pending
    C_Timer.After(60, function()
        if request and pending == request then
            clearRequest()
            ui.note:SetText("Срок подтверждения истёк. Запросите действие заново.")
        end
    end)
end

local function run(action, plan)
    local read = action == "tree" or action == "check" or action == "list" or action == "info"
    if not ready(not read) or popup then return end
    local prefix = ".gdecor bp " .. action .. " "
    if action == "list" then
        local page = safe(ui.page:GetText())
        if not unsigned(page, "10000") then return ns.PrintError("Укажите страницу от 1 до 10000.") end
        return send(prefix .. page)
    end
    local kind = plan and "plan" or ui.kind
    local id = safe((plan and ui.key or ui.id):GetText())
    if plan then
        if not validKey(id) then return ns.PrintError("Нужен ключ шаблона декора из списка, например D123.") end
    elseif not unsigned(id, kind == "decor" and maxDecor or maxId) then
        return ns.PrintError(kind == "decor" and "Нажмите «Ближайший» и выберите группу в чате." or "Укажите номер постоянного объекта из панели ГМ.")
    end
    local source = kind .. " " .. id
    if action == "info" then
        if kind == "decor" then return send(".gdecor info " .. id) end
        if not unsigned(id, "4294967295") then return ns.PrintError("Для длинного GUID используйте кнопку «Дерево».") end
        return send(".gobject info guid " .. id)
    end
    if read then return send(prefix .. source) end
    if action == "convert" then
        local reason = conversionBlock()
        if reason then return ns.PrintError(reason) end
        local args = "fromgo " .. id .. " group"
        if kind == "decor" then
            local revision = safe(ui.revision:GetText())
            if not unsigned(revision) then return ns.PrintError("Нажмите «Сведения», затем «Группа» в чате.") end
            args = "convert " .. id .. " go " .. revision .. " group"
        end
        clearRequest()
        local request = {}
        ui.conversion = request
        return P.WorldDecorCommand(args, true, function()
            return ui.conversion == request and ready(true) and not conversionBlock()
        end)
    end
    if action == "save" then
        local name = safe(ui.name:GetText())
        if not validName(name) then
            return ns.PrintError("Введите до 64 символов без разметки и пробелов по краям.")
        end
        local command = prefix .. source .. " " .. name
        if #command > 240 then return ns.PrintError("Сократите название шаблона.") end
        clearRequest()
        return confirm(command, "Сохранить расстановку и покраску группы в шаблон «" .. name .. "»?")
    end
    local service = ui.mode == "service"
    if action == "store" then
        if kind ~= "decor" then return ns.PrintError("Сначала переведите всю группу GO в декор.") end
        return preview(prefix .. id, service and "Списать всю служебную группу без возврата на склад?"
            or "Снять всю группу и вернуть предметы с покраской на личный склад?", action, kind, id)
    end
    if action == "erase" then
        return preview(prefix .. id, "Удалить шаблон " .. id .. "? Установленные группы останутся в мире.", action, kind, id)
    end
    local cost = service and "Будет создан служебный декор без зачисления на личный склад."
        or "Из личного склада понадобятся свободные экземпляры с подходящей покраской."
    if action == "copy" then return preview(prefix .. source, "Поставить копию группы " .. id .. " у персонажа? " .. cost, action, kind, id) end
    if action == "spawn" then return preview(prefix .. id, "Поставить шаблон " .. id .. " у персонажа? " .. cost, action, kind, id) end
end

local function choose(kind)
    ui.kind = kind
    ui.decor:SetEnabled(kind ~= "decor")
    ui.go:SetEnabled(kind ~= "go")
    ui.idLabel:SetText(kind == "decor" and "Номер размещения" or "Номер объекта (GUID)")
    ui.revisionLabel:SetText(kind == "decor" and "Версия для перевода в GO" or "Версия не нужна")
    ui.convert:SetText(kind == "decor" and "В группу GO" or "В группу декора")
    ui.store:SetText(ui.mode == "service" and "Списать" or "На склад")
    ui.revision:SetEnabled(kind == "decor")
    ui.sourceId = ""
    ui.id:SetText("")
    ui.revision:SetText("")
    clearRequest()
    modeChanged()
end

local function link(action)
    if not ready(false) then return end
    local _, _, busy, _, active = P.GroupToolsContext()
    local id = selection()
    if not active or busy or (InCombatLockdown and InCombatLockdown()) or not id or id ~= ui.current then
        modeChanged()
        return ns.PrintError("Выберите предмет в редакторе и проверьте его номер.")
    end
    if action == "pick" or action == "support" then
        if action == "support" then ui.support = id end
        choose("decor")
        ui.id:SetText(id)
        return
    end
    if action == "attach" and (not ui.support or ui.support == id) then return end
    -- Bind the items shown above the buttons, never the editable group ID.
    ui.revision:SetText("")
    P.WorldDecorCommand(action .. " " .. id .. (action == "attach" and " " .. ui.support or ""))
end

local function pageBy(delta)
    if not ready(false) or popup then return end
    local value = safe(ui.page:GetText())
    if not unsigned(value, "10000") then return end
    local nextPage = tonumber(value) + delta
    if nextPage < 1 or nextPage > 10000 then return end
    ui.page:SetText(tostring(nextPage))
    run("list")
end

local function toggleEditor()
    if not ready(false) or (InCombatLockdown and InCombatLockdown()) then return end
    local _, _, busy, _, active = P.GroupToolsContext()
    if busy then return end
    clearRequest()
    if active then P.CloseWorldEditor() else P.OpenWorldEditor() end
end

local function help()
    ns.Print("Нажмите «Рядом», выберите предмет и откройте «Группы и шаблоны». Для постоянных объектов (GO) откройте «Группы декора» в панели ГМ.")
    ns.Print("В редакторе выделите опору и нажмите «Выбрать опору». Затем выделите другой предмет и нажмите «Прикрепить». Предмет будет двигаться вместе с опорой.")
    ns.Print("Нажмите «Выбрать группу», чтобы работать со всей группой выделенного предмета. Закройте редактор, проверьте дерево связей и сохраните шаблон.")
    ns.Print("В списке «Мои шаблоны» нажмите «Открыть» в чате, затем «Наличие». Копия появится у персонажа после подтверждения.")
    ns.Print(ui.mode == "service" and "Служебные предметы при снятии списываются без возврата на личный склад."
        or "Для копии потребуются свободные предметы с такой же окраской. Перед снятием сохраните шаблон, чтобы не потерять связи.")
end

local function build()
    local shell = Lib.Window.Create({
        name = "NobleNextGroupTools", title = "Группы и шаблоны декора",
        width = 646, height = 620, resizable = false, strata = "DIALOG",
    })
    if ns.BindWorldEditorPanel then ns.BindWorldEditorPanel(shell) end
    local host = shell:GetContent()
    ui = { shell = shell }
    local function panel(y, height)
        local card = CreateFrame("Frame", nil, host, "BackdropTemplate")
        card:SetPoint("TOPLEFT", 5, -y)
        card:SetSize(610, height)
        Lib.Theme.Apply(card, "card")
        return card
    end
    local function label(parent, caption, x, y, width, font)
        local text = parent:CreateFontString(nil, "OVERLAY", font or "GameFontNormal")
        text:SetPoint("TOPLEFT", x, -y)
        text:SetWidth(width)
        text:SetJustifyH("LEFT")
        text:SetText(caption)
        return text
    end
    local function field(parent, x, y, width, token)
        local box = Lib.Widgets.CreateEditBox(parent, { width = width, height = 26 })
        box:SetPoint("TOPLEFT", x, -y)
        box:HookScript("OnTextChanged", function(self, userInput)
            if self == ui.id and ui.revision then
                -- WoW may deliver this after both SetText calls. An echo for
                -- the same source must not erase the supplied revision.
                local id = safe(self:GetText())
                if not userInput and ui.sourceId == id then return end
                ui.sourceId = id
                ui.revision:SetText("")
                if ui.suggestion and safe(ui.name:GetText()) == ui.suggestion then ui.name:SetText("") end
            elseif self == ui.name then
                ui.suggestion = nil
            end
            if token then
                popup = nil
                if ui.confirm then updateConfirm() end
            elseif ui.confirm then
                clearRequest()
                refreshFields()
            end
        end)
        return box
    end
    local function button(parent, caption, x, y, width, tip, click, variant)
        local b = Lib.Widgets.CreateButton(parent, {
            text = caption, width = width, height = 27, variant = variant or "secondary", onClick = click,
        })
        b:SetPoint("TOPLEFT", x, -y)
        Lib.Widgets.SetTooltip(b, function() return b:GetText(), tip end)
        return b
    end
    ui.status = label(host, "", 14, 7, 340)
    ui.editor = button(host, "Редактор", 354, 0, 157, "Закрытие редактора оставит участок открытым.", toggleEditor)
    button(host, "Помощь", 518, 0, 83, "Показать порядок работы в чате.", help)

    local links = panel(33, 75)
    ui.selection = label(links, "", 14, 10, 582)
    ui.pick = button(links, "Выбрать группу", 14, 34, 128, "Подставить номер выделенного в редакторе предмета в поле группы.",
        function() link("pick") end)
    ui.supportButton = button(links, "Выбрать опору", 149, 34, 151, "Запомнить выделенный предмет. Затем выберите другой и нажмите «Прикрепить».",
        function() link("support") end)
    ui.attach = button(links, "Прикрепить", 307, 34, 141, "Связать выбранный предмет с опорой. Предмет будет двигаться вместе с ней.",
        function() link("attach") end)
    ui.detach = button(links, "Открепить", 455, 34, 141, "Отделить выбранный в редакторе предмет от его опоры.",
        function() link("detach") end)

    local group = panel(115, 201)
    label(group, "Исходная группа", 14, 12, 176)
    ui.decor = button(group, "Декор", 14, 34, 82, "Выбрать размещённый декор.", function() choose("decor") end)
    ui.go = button(group, "Объект", 102, 34, 82, "Работать с постоянным игровым объектом (GO). Нужны права ГМ.", function() choose("go") end)
    ui.idLabel = label(group, "", 198, 12, 193)
    ui.id = field(group, 198, 34, 198)
    ui.revisionLabel = label(group, "", 410, 12, 186)
    ui.revision = field(group, 410, 34, 186)
    local function browse(action)
        if not ready(false) then return end
        if action == "target" and ui.kind == "go" then return send(".gobject target") end
        if ns.OpenWorldWorkshop and ns.BuildWorldWorkshop then
            if ns.OpenWorldWorkshop(nil, action) then ui.shell:Hide() end
        elseif action == "near" then P.WorldDecorCommand("near")
        else send(".gdecor target") end
    end
    button(group, "Рядом", 14, 68, 96, "Выберите декор в списке и нажмите «Группы и шаблоны».",
        function() browse("near") end)
    button(group, "Ближайший", 115, 68, 108, "Осмотреть ближайший декор или запросить игровой объект в чате.",
        function() browse("target") end)
    ui.info = button(group, "Сведения", 228, 68, 140, "Для актуальной версии декора нажмите «Группа» в ответе сервера.",
        function() run("info") end)
    ui.tree = button(group, "Дерево", 373, 68, 117, "Показать связи внутри группы в чате.", function() run("tree") end)
    ui.check = button(group, "Проверить", 495, 68, 101, "Проверить модели и доступные экземпляры.", function() run("check") end)
    ui.convert = button(group, "Сменить форму", 14, 102, 209, "Перевести всю группу между декором и постоянными объектами (GO). Требуются права ГМ.",
        function() run("convert") end)
    ui.copy = button(group, "Дублировать", 228, 102, 178, "Проверить стоимость установки копии группы рядом с персонажем.",
        function() run("copy") end)
    ui.store = button(group, "Снять", 414, 102, 182, "Снять всю группу декора. Служебные предметы списываются. Сначала сохраните связи в шаблон.",
        function() run("store") end, "danger")
    label(group, "Название нового шаблона", 14, 137, 360)
    ui.name = field(group, 14, 158, 270)
    ui.suggest = button(group, "По номеру", 291, 158, 115, "Предложить название по номеру предмета. Вы сможете изменить его.",
        function()
            local id = safe(ui.id:GetText())
            if ready(false) and unsigned(id, ui.kind == "decor" and maxDecor or maxId) and safe(ui.name:GetText()) == "" then
                local name = (ui.kind == "decor" and "Декор " or "Объект ") .. id
                ui.name:SetText(name)
                ui.suggestion = name
            end
        end)
    ui.save = button(group, "Сохранить шаблон", 414, 158, 182, "Сохранить расположение, связи и цвета. Сами предметы останутся в мире.",
        function() run("save") end, "primary")

    local plans = panel(323, 113)
    label(plans, "Страница", 14, 10, 130)
    ui.page = field(plans, 14, 31, 65)
    ui.prev = button(plans, "Назад", 85, 31, 74, "Показать предыдущую страницу в чате.", function() pageBy(-1) end)
    ui.next = button(plans, "Далее", 165, 31, 74, "Показать следующую страницу в чате.", function() pageBy(1) end)
    ui.list = button(plans, "Мои шаблоны", 245, 31, 143, "Выберите «Открыть» в чате, чтобы подставить ключ.", function() run("list") end)
    label(plans, "Ключ шаблона (D123)", 397, 10, 199)
    ui.key = field(plans, 397, 31, 199)
    ui.contents = button(plans, "Состав", 14, 70, 112, "Показать предметы и связи сохранённого шаблона.", function() run("tree", true) end)
    ui.stock = button(plans, "Наличие", 133, 70, 109, "Проверить запас с учётом красителей.", function() run("check", true) end)
    ui.spawn = button(plans, "Поставить", 249, 70, 157, "Запросить условия установки у персонажа.", function() run("spawn", true) end, "primary")
    ui.erase = button(plans, "Удалить шаблон", 414, 70, 182, "Поставленные группы останутся на месте.", function() run("erase", true) end, "danger")

    local receipt = panel(443, 105)
    label(receipt, "Код сервера", 14, 18, 123)
    ui.token = field(receipt, 139, 12, 267, true)
    ui.confirm = button(receipt, "Подтвердить", 414, 12, 182, "Подтвердить последнее действие одноразовым кодом.", applyPreview, "primary")
    ui.note = label(receipt, "", 14, 52, 582, "GameFontHighlight")
    shell.frame:HookScript("OnHide", function()
        ui.support, ui.current = nil, nil
        clearRequest()
    end)
    local events = CreateFrame("Frame")
    events:RegisterEvent("PLAYER_REGEN_DISABLED")
    events:RegisterEvent("PLAYER_REGEN_ENABLED")
    events:RegisterEvent("HOUSING_BASIC_MODE_SELECTED_TARGET_CHANGED")
    events:RegisterEvent("HOUSING_EXPERT_MODE_SELECTED_TARGET_CHANGED")
    events:RegisterEvent("HOUSING_DECOR_PRECISION_MANIPULATION_EVENT")
    events:SetScript("OnEvent", function(_, event)
        if not shell:IsShown() then return end
        if event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then return modeChanged() end
        -- Let Editor process native selection and drag events first.
        C_Timer.After(0, modeChanged)
    end)
end

function P.OpenGroupTools(kind, id, revision, key)
    if not P.GroupToolsContext then return ns.PrintError("Обновите модуль редактора декора.") end
    local serial, mode, _, groups = P.GroupToolsContext()
    if not serial or not groups or (mode ~= "personal" and mode ~= "service") then
        return ns.PrintError("Группы и шаблоны недоступны. Откройте участок и проверьте режим склада.")
    end
    if kind == nil and id == nil and key == nil then id = selection() end
    kind, id, revision, key = safe(kind or "decor"), safe(id), safe(revision), safe(key)
    if (kind ~= "decor" and kind ~= "go") or (id ~= "" and not unsigned(id, kind == "decor" and maxDecor or maxId))
        or (revision ~= "" and (kind ~= "decor" or id == "" or not unsigned(revision)))
        or (key ~= "" and not validKey(key)) then return ns.PrintError("Проверьте тип объекта, его номер, ревизию и ключ.") end
    if not ui then build() end
    if serial ~= ui.serial or mode ~= ui.mode then ui.support = nil end
    ui.serial, ui.mode = serial, mode
    choose(kind)
    ui.sourceId = id
    ui.id:SetText(id)
    ui.revision:SetText(revision)
    ui.name:SetText("")
    ui.page:SetText("1")
    ui.key:SetText(key)
    ui.shell:SetMinimized(false)
    ui.shell:Show()
    modeChanged()
    return true
end

if P.OnGroupToolsContextChanged then P.OnGroupToolsContextChanged(modeChanged) end
ns.RegisterSlashCommand("NNGROUP", function(text)
    local input = safe(text):match("^%s*(.-)%s*$")
    if input == "" then return P.OpenGroupTools() end
    local id, revision = input:match("^decor +(%d+) +(%d+)$")
    if id then return P.OpenGroupTools("decor", id, revision) end
    local kind, number = input:match("^(%l+) +(%d+)$")
    if kind then return P.OpenGroupTools(kind, number) end
    if validKey(input) then return P.OpenGroupTools("decor", nil, nil, input) end
    ns.PrintError("Введите /nngroup, /nngroup decor <ID> [ревизия], /nngroup go <GUID> или /nngroup D123.")
end, "nngroup")
