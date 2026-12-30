-- One movable palette for an exact spawn from Eluna or a world decor placement.
-- Opening or refreshing it never selects the nearest object and never writes.
local _, ns = ...
local ui, current, resume
local WIDTH, INNER = 352, 318

local function state()
    local s = ns.Properties.WorldWorkshopState()
    s.enabled = ns.WorldSettingsActive()
    s.mask = ns.WorldSelectionMask and ns.WorldSelectionMask() or 3
    s.inspect = ns.CanInspectWorldObjects and ns.CanInspectWorldObjects() or false
    return s
end

local function usable(s)
    return s.enabled and s.mask ~= 0 and not s.inside and s.serial and (s.mode == "personal" or s.mode == "service")
        and not (InCombatLockdown and InCombatLockdown())
end

local function matches(mask, model)
    if model == "M2" then return mask == 1 or mask == 3 end
    if model == "WMO" then return mask == 2 or mask == 3 end
    return mask ~= 0 -- Older replies omit the class. The server still checks the model.
end

local function currentState(target)
    if not target or target ~= current or (not target.loading and not ui.window:IsShown()) then return end
    local s = state()
    if usable(s) and target.serial == s.serial and target.mode == s.mode and target.map == s.map
        and target.mask == s.mask and target.inspect == s.inspect then return s end
end

local function staff(s, go)
    return ns.Access and ns.Access.Allows and ns.Access.Allows(2)
        and (s.mode == "service" or go.canConvertDecor == true)
end

-- SELECT also allows .gm world on. Only the service shelf confirms .gm on,
-- and the read-only command has its own grant, separate from movement.
local function canCheck(s, go)
    if not s.inspect or s.mode ~= "service" or not staff(s, go) or s.busy or not ns.RunGmCommand then return false end
    local packets = ns.GobGroupPackets
    local caps = packets and packets.IsCapsReady and packets.IsCapsReady() and packets.GetCapsMap and packets.GetCapsMap()
    return caps and caps["gobject.check"] == true or false
end

local function allowedGo(s, go, command)
    if not go or not staff(s, go) or go.behavior ~= "none" then return false end
    if command:match("^editgo ") then
        return s.mode == "service" and go.canEditGo ~= false and not go.grouped
    end
    local group = command:match(" group$") ~= nil
    return go.canConvertDecor ~= false and (go.grouped == nil or go.grouped == group)
        and (not group or s.groupConversion)
end

local function forget()
    if current and current.offCaps then current.offCaps() end
    current = nil
    ns.CancelWorldQuery("context")
end

function ns.CloseWorldContext()
    resume = nil
    if current then
        forget()
        ui.window:Hide()
    end
end

-- A conversion may also finish through the radar or a chat link while the
-- old GO's palette is open. Do not disturb a new target or a decor ID.
function ns.ForgetWorldSpawn(guid)
    if current and current.go and current.id == guid then ns.CloseWorldContext() end
    if resume and resume.go and resume.id == guid then resume = nil end
end

function ns.ForgetWorldPlacement(id)
    if current and not current.go and current.id == id then ns.CloseWorldContext() end
    if resume and not resume.go and resume.id == id then resume = nil end
end

-- A native target may never send an OpenMenu (for example, out of range).
-- Retire only the old card, never an answer delivered during this click.
function ns.WorldContextDismissal()
    local before = current
    if before then
        return function() if current == before then ns.CloseWorldContext() end end
    end
end

-- Housing hides child windows during its own teardown. Reopen just the
-- explicitly requested card after the host and server flags have settled.
local function finishEditing(target)
    ns.CloseWorldContext()
    resume = target
    ns.Properties.CloseWorldEditor()
    local function reopen(last)
        if resume ~= target then return end
        local s = state()
        if usable(s) and not s.active and not s.busy and s.serial == target.serial
            and s.mode == target.mode and s.map == target.map then
            resume = nil
            if target.go then ns.OpenWorldObjectContext(target.go, target.behavior, target.move)
            else ns.OpenWorldDecorContext(target.id) end
        elseif last then resume = nil end
    end
    C_Timer.After(.25, function() reopen(false) end)
    C_Timer.After(1, function() reopen(true) end)
end

local function build()
    local lib = ns.NNL or NobleNextLib
    local window = lib.Window.CreateMini({
        name="NNWorldContext", title="Декорации", width=WIDTH, height=243, closeOnEscape=true,
        point="RIGHT", relativePoint="RIGHT", x=-90, y=20,
    })
    ns.BindWorldEditorPanel(window)
    local body = window:GetContent()
    local function line(x, y, height, font)
        local text = body:CreateFontString(nil, "OVERLAY", font)
        text:SetPoint("TOPLEFT", body, "TOPLEFT", x, -y)
        text:SetPoint("TOPRIGHT", body, "TOPRIGHT", -12, -y)
        text:SetJustifyH("LEFT")
        text:SetJustifyV("TOP")
        text:SetHeight(height)
        text:SetWordWrap(height > 20)
        return text
    end
    local icon = body:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", body, "TOPLEFT", 12, -12)
    icon:SetSize(36, 36)
    icon:SetTexCoord(.07, .93, .07, .93)
    local rule = body:CreateTexture(nil, "ARTWORK")
    rule:SetPoint("TOPLEFT", body, "TOPLEFT", 12, -58)
    rule:SetSize(INNER, 1)
    rule:SetColorTexture(.74, .55, .25, .48)
    window.frame:HookScript("OnHide", function()
        -- Changing the native editor host can briefly hide its children.
        if not window:IsShown() then forget() end
    end)
    local title = line(59,6,29,"GameFontNormalSmall")
    if title.SetNonSpaceWrap then title:SetNonSpaceWrap(true) end
    return {window=window, body=body, widgets=lib.Widgets, icon=icon, buttons={},
        title=title, identity=line(59,36,18,"GameFontHighlightSmall"),
        details=line(12,68,35,"GameFontHighlight"), hint=line(12,104,34,"GameFontNormalSmall")}
end

local function button(target, key, label, tip, run, primary)
    local b = ui.buttons[key]
    if not b then
        b = ui.widgets.CreateButton(ui.body, {
            text=label, width=156, height=26, tooltip=tip,
            variant=key == "store" and "danger" or primary and "primary" or "secondary",
            onClick=function()
                local entry = ui.buttons[key]
                if not entry or not entry:IsShown() or not entry.target then return end
                local s = currentState(entry.target)
                if not s then return ns.CloseWorldContext() end
                if s.busy or s.active ~= entry.active then return ns.RefreshWorldContext() end
                entry.run(s)
            end,
        })
        ns.SetActionTone(b, ns.WorldActionTones[key])
        ui.buttons[key] = b
    end
    b.target, b.run, b.active = target, run, target.active
    b:Show()
    return b
end

local function layout(main, items)
    local y = 141
    if main then
        main:ClearAllPoints()
        main:SetPoint("TOPLEFT", ui.body, "TOPLEFT", 12, -y)
        main:SetSize(INNER, 29)
        y = y + 36
    end
    for i, b in ipairs(items) do
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", ui.body, "TOPLEFT", i % 2 == 1 and 12 or 174, -y)
        local wide = i == #items and i % 2 == 1
        b:SetSize(wide and INNER or 156, 26)
        if wide or i % 2 == 0 then y = y + 32 end
    end
    ui.window:SetContentHeight(y + 7)
end

local function change(target, command, key)
    local function valid()
        local s = currentState(target)
        if not s or s.active or s.busy then return false end
        if key then return ns.WorldPlacementAllowed(s, target.row, key) end
        return allowedGo(s, target.go, command)
    end
    if not valid() then return end
    ns.Properties.WorldDecorCommand(command, true, function()
        if not valid() then return false end
        ns.CloseWorldContext()
        return true
    end)
end

local function paint(target, s)
    local go, row = target.go, target.row
    target.active, target.groupPermissions = s.active, s.groupPermissions
    for _, b in pairs(ui.buttons) do
        b:Hide()
        b.target, b.run = nil, nil
    end
    local main, items = nil, {}
    local function add(key, label, tip, run, primary)
        local b = button(target, key, label, tip, run, primary)
        if primary then main = b else items[#items+1] = b end
    end
    local function open(fn)
        return function()
            ns.CloseWorldContext()
            fn()
        end
    end
    local function action(key, label, tip, text, grant, primary)
        add(key, label, tip, function() change(target, text, grant) end, primary)
    end
    local function decorAction(key, label, tip, primary)
        if ns.WorldPlacementAllowed(s, row, key) then
            action(key, label, tip, ns.WorldPlacementCommand(row, key), key, primary)
        end
    end
    local name = (go or row or {}).name or "Декорация"
    ui.title:SetText(name:match("([^/\\]+)$") or name)
    ui.identity:SetText((go and "GUID " or "ID ") .. target.id
        .. (go and ("    Модель " .. go.entry) or row and ("    Версия " .. row.revision) or ""))
    ui.icon:SetTexture(go and "Interface\\Icons\\INV_Box_01" or "Interface\\Icons\\INV_Misc_Spyglass_03")
    ui.window:SetTitle(go and "Игровой объект" or "Декор в мире")
    local hint = target.message
    if go then
        local behavior = go.behavior == "note" and "Записка" or go.behavior == "teleport" and "Телепорт" or "Без поведения"
        ui.details:SetText(behavior .. (go.grouped and "    /    В группе" or "") .. "\n"
            .. (s.mode == "service" and "Библиотека ГМ" or "Личный склад"))
    elseif row then
        ui.details:SetText(row.owner .. "   /   " .. row.distance .. " м   /   " .. row.source .. "\n"
            .. "Опора " .. (row.parent or "нет") .. "   /   Прикреплено " .. (row.children or "0"))
    else
        ui.details:SetText(target.loading and "Запрашиваем сведения о предмете..." or "Предмет недоступен")
    end
    if target.readOnly then
        if go then
            ui.details:SetText("Тип модели " .. go.modelType .. "    /    Осмотр ГМ")
            hint = s.mode == "service"
                and "Для переноса, поворота и смены размера\nнужны права на команды .gobject и на объект."
                or ".gm world on даёт только осмотр.\nДля правки GO из декора нужен .gm on."
            if canCheck(s, go) then
                add("info", "Сведения в чат", "Показать координаты, фазу и ограничения объекта (.gobject check).", function(now)
                    if not canCheck(now, go) then return ns.RefreshWorldContext() end
                    ns.RunGmCommand(".gobject check " .. target.id)
                end)
            end
            add("workshop", "Декорации", "Открыть мастерскую.", open(function() ns.OpenWorldWorkshop(nil, "near") end))
        else
            hint = "Только просмотр. Настройки и принадлежность предмета не меняются."
            add("details", "Карточка", "Открыть полную карточку предмета.", open(function() ns.OpenWorldWorkshop(target.id) end))
        end
    elseif s.busy then
        hint = "Дождитесь ответа сервера."
    elseif s.active then
        hint = "Для смены формы завершите правку. Участок останется включён."
        add("finish", "Завершить правку", "Закрыть редактор и обновить действия этого предмета.",
            function() finishEditing(target) end, true)
    elseif go then
        if go.behavior ~= "none" then
            hint = "Для конвертации сначала уберите записку или телепорт в настройках поведения."
        elseif staff(s, go) then
            local single = allowedGo(s, go, "fromgo " .. target.id)
            if single then
                hint = "Объект станет декором на том же месте. Сначала подтвердите замену."
                action("fromgo", "В декор", "Заменить этот спавн декором. Сервер проверит владельца и модель.",
                    "fromgo " .. target.id, nil, true)
            end
            if allowedGo(s, go, "fromgo " .. target.id .. " group") then
                hint = "Для связанной группы замена затронет все её объекты."
                action("fromgroup", "Группу в декор", "Заменить все спавны группы. Положение и связи сохранятся.",
                    "fromgo " .. target.id .. " group", nil, not single)
            end
            hint = hint or "Замена недоступна. Проверьте владельца, режим склада и совместимость модели."
        end
        if staff(s, go) and NobleNextGobMover and NobleNextGobMover.OpenForGuid then
            add("mover", "Пульт GO", "Открыть пульт для этого GUID.", open(function() NobleNextGobMover.OpenForGuid(target.id) end))
        elseif go.canMove then
            add("move", "Переместить", "Открыть управление этим объектом.", open(target.move))
        end
        if allowedGo(s, go, "editgo " .. target.id) then
            action("editgo", "Правка в Housing", "Выбрать GO для одной правки. После ответа откройте редактор.",
                "editgo " .. target.id)
        end
        if go.canSetBehavior or go.behavior ~= "none" then
            add("behavior", "Поведение", "Настроить записку или телепорт.", open(target.behavior))
        end
    elseif row then
        decorAction("convertgo", "В игровой объект", "Создать постоянный GO с собственным GUID спавна на этом месте.", true)
        decorAction("convertgogroup", "Группу в GO", "Преобразовать всю связанную группу в постоянные объекты.", true)
        decorAction("duplicate", "Повторить", "Поставить у ног с тем же размером и поворотом. Окраска и связи не копируются.")
        decorAction("return", "На склад", "Вернуть один экземпляр. Удаление опоры разрывает связи группы.")
        decorAction("store", "Списать", "Удалить один служебный предмет без возврата на склад. Сначала появится подтверждение.")
        hint = hint or (main and "Положение сохранится. Перед заменой появится подтверждение."
            or "Сервер не предложил смену формы для этого предмета. Подробности в карточке.")
    end
    if not s.busy and not target.readOnly then
        if s.groups and (row or (go and staff(s, go))) then
            add("group", "Группы и шаблоны", "Показать группу выбранного предмета.", open(function()
                ns.Properties.OpenGroupTools(go and "go" or "decor", target.id, row and row.revision)
            end))
        end
        if not go and not target.loading then
            add("details", "Карточка", "Открыть полную карточку предмета.", open(function() ns.OpenWorldWorkshop(target.id) end))
            add("refresh", "Обновить", "Заново проверить состояние и права.", function() ns.OpenWorldDecorContext(target.id) end)
        end
        if not s.active then
            add("editor", "Редактор декора", "Открыть штатный редактор на своём участке.", open(function() ns.Properties.OpenWorldEditor() end))
        end
        if go then add("workshop", "Декорации", "Посмотреть список предметов рядом.", open(function() ns.OpenWorldWorkshop(nil, "near") end)) end
    end
    ui.hint:SetText(hint or "Наведите курсор на действие для подсказки.")
    layout(main, items)
end

local function show(target, refresh)
    resume = nil
    local s = state()
    if not usable(s) then ns.CloseWorldContext() return false end
    if not refresh then ns.CloseWorldContext() end
    ui = ui or build()
    forget()
    current = target
    target.serial, target.mode, target.map, target.busy = s.serial, s.mode, s.map, s.busy
    target.mask, target.inspect, target.active = s.mask, s.inspect, s.active
    target.loading = not target.go
    if target.readOnly and target.go and s.mode == "service" and ns.GobGroupPackets and ns.GobGroupPackets.On then
        target.offCaps = ns.GobGroupPackets.On("caps", ns.RefreshWorldContext)
    end
    local function present(now)
        ui.window:SetMinimized(false)
        paint(target, now)
        ui.window:Show()
    end
    -- Keep only a previously authorized card visible during an editor state
    -- refresh. No action may use its old revision while a new reply is pending.
    if target.go or refresh then present(s) end
    if not target.go then
        ns.QueryWorldDecor("info " .. target.id, function(rows, note)
            if target ~= current then return end
            local now = currentState(target)
            local row = rows and rows[1]
            if not now or not row or row.id ~= target.id or not row.revision or row.go
                or not matches(now.mask, row.modelType) then return ns.CloseWorldContext() end
            local service = row.source == "служебная модель" or row.source == "служебный каталог"
            target.readOnly = row.foreign or (service and now.mode ~= "service")
            if target.readOnly and not now.inspect then return ns.CloseWorldContext() end
            if now.active ~= target.active or now.busy ~= target.busy then
                return ns.RefreshWorldContext()
            end
            target.loading, target.row = false, row
            target.message = note ~= "" and note or nil
            present(now)
        end, "context")
    end
    return true
end

local function validID(id)
    return type(id) == "string" and id:match("^[1-9]%d*$")
        and (#id < 20 or (#id == 20 and id <= "18446744073709551615"))
end

function ns.OpenWorldObjectContext(go, behavior, move)
    if ns.CancelWorldPick then ns.CancelWorldPick() end
    ns.CloseWorldContext()
    if not go or not go.serverStorage or not validID(go.guid) or not go.entry or type(go.name) ~= "string" then return false end
    -- A false return opens the legacy behavior menu via AIO. Consume filtered
    -- replies even when the selection changed in flight.
    local model = go.modelType or go.name:match("%.([%w]+)$")
    if matches(state().mask, model and tostring(model):upper()) then
        show({id=go.guid, go=go, behavior=behavior, move=move})
    end
    return true
end

function ns.OpenWorldInspection(guid, entry, model)
    local s = state()
    if not validID(guid) or not usable(s) or not s.inspect or not matches(s.mask, model) then return end
    if ns.CancelWorldPick then ns.CancelWorldPick() end
    show({id=guid, readOnly=true, go={guid=guid, entry=entry, modelType=model, name="Объект " .. model}})
end

function ns.OpenWorldDecorContext(id)
    return validID(id) and show({id=id}) or false
end

function ns.RefreshWorldContext()
    local target = current
    if not target then return end
    local s = currentState(target)
    if not s then return ns.CloseWorldContext() end
    if s.active ~= target.active or s.busy ~= target.busy then
        return show({id=target.id, go=target.go, behavior=target.behavior, move=target.move,
            readOnly=target.readOnly}, ui.window:IsShown())
    end
    if not target.loading and (target.groupPermissions ~= s.groupPermissions or (target.readOnly and target.go)) then
        paint(target, s)
    end
end
