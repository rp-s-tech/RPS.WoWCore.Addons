-- One inspector for visible placements and individual copies. Read-only
-- commands populate the page. Mutations always use the editor's validator.
local _, ns = ...
local maxRows = 10
local function label(parent, left, top, right, font, height)
    local f = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
    f:SetPoint("TOPLEFT", parent, "TOPLEFT", left, -top)
    f:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -right, -top)
    f:SetJustifyH("LEFT")
    f:SetJustifyV("TOP")
    f:SetWordWrap(height ~= nil)
    f:SetHeight(height or 18)
    return f
end

local function shortName(row)
    return row.name:match("([^/\\]+)$") or row.name
end

local function dyeText(row)
    if row.dyes == "0 / 0 / 0" then return "Без окраски" end
    return row.dyes and ("Цвета  " .. row.dyes) or ""
end

local function context(s)
    return table.concat({s.mode or "-", s.serial or "-", s.enabled and "on" or "off",
        s.inside and "home" or "world", s.active and "editor" or "idle", s.busy and "busy" or "ready",
        s.groups and "groups" or "single", s.available or "-", s.used or "-"}, ":")
end

local actions = {
    {"add", "Поставить", "Поставить именно эту копию из личного склада у ног персонажа."},
    {"duplicate", "Повторить", "Поставить копию у ног с тем же поворотом и размером, без окраски и связей. В личном режиме нужна свободная неокрашенная копия."},
    {"bring", "К себе", "Перенести существующий объект к ногам персонажа. Копии не создаются."},
    {"convertgo", "В игровой объект", "Заменить декор постоянным игровым объектом на том же месте. У объекта появится свой GUID."},
    {"convertdecor", "В декор", "Заменить игровой объект декором на том же месте. Связанный постоянный объект будет удалён."},
    {"convertgogroup", "Группу в GO", "Заменить всю группу вместе с опорой постоянными игровыми объектами. Каждый получит свой GUID."},
    {"convertdecorgroup", "Группу в декор", "Заменить всю группу декором. Игровые объекты будут удалены, расстановка и связи сохранятся."},
    {"return", "На склад", "Снять один предмет. Снятие главной опоры разрывает связи всей группы."},
    {"store", "Списать", "Удалить один служебный предмет без возврата на склад. Остальные предметы останутся на месте."},
}

local function command(row, key)
    if key == "add" then return "add " .. row.entry .. " " .. row.id end
    local form = key:match("^convert(go)") or key:match("^convert(decor)")
    if form then
        return "convert " .. row.id .. " " .. form .. " " .. row.revision .. (key:match("group$") and " group" or "")
    end
    return key .. " " .. row.id .. " " .. row.revision
end

local function allowed(s, row, key)
    if not s.enabled or s.inside or s.busy or s.active or not row.actions[key] then return false end
    if s.groupPermissions then
        if key == "convertgogroup" and s.groupPermissions.go == false then return false end
        if key == "convertdecorgroup" and s.groupPermissions.decor == false then return false end
    end
    if s.mode == "personal" and s.available == "0" and (key == "add" or key == "duplicate") then return false end
    if key == "store" then
        return s.mode == "service" and not row.go and (row.source == "служебная модель" or row.source == "служебный каталог")
    end
    return s.mode == "personal" or (s.mode == "service" and key ~= "return" and key ~= "bring" and key ~= "add")
end

-- Both the mini panel and the full card use the same server grants and revision.
ns.WorldPlacementCommand = command
ns.WorldPlacementAllowed = allowed

-- This only starts the native cursor. The next click and PLACE validation
-- belong to Blizzard and the server. Never dispatch a privileged add here.
local function startVariant(p, view, row)
    local basic, decor = C_HousingBasicMode, C_HousingDecor
    if (IsMouseButtonDown and IsMouseButtonDown()) or not C_HouseEditor.IsHouseEditorActive()
        or C_HouseEditor.GetActiveHouseEditorMode() ~= Enum.HouseEditorMode.BasicDecor
        or decor.IsPreviewState() or basic.IsPlacingNewDecor() or basic.IsDecorSelected()
        or basic.IsHouseExteriorSelected() then return nil, "Редактор занят. Выберите декор в каталоге." end
    local used, limit = decor.GetSpentPlacementBudget(), decor.GetMaxPlacementBudget()
    if not used or not limit then return nil, "Лимит декора ещё не получен." end
    if decor.HasMaxPlacementBudget() and used >= limit then return nil, "Достигнут лимит декора." end
    local id, reason = p.WorldStockVariant(view, row.entry, row.dyes)
    if not id then return nil, reason or "Не удалось подтвердить окраску и количество в каталоге." end
    if decor.GetDecorCanAttachPet(id.recordID) then return nil, "Выберите декор для питомца в каталоге." end
    basic.StartPlacingNewDecor(id)
    return true
end

function ns.BuildWorldWorkshop(frame, state, section, button)
    local body = section(frame, nil, 330, 110)
    body:SetPoint("BOTTOM", frame, "BOTTOM", 0, 0)
    local browse, inspect, redraw, refresh, clear
    local pageSize = 5
    local generation, stamp, radius = 0, nil, 15
    local rows, selected, offset, stock, sheet, sheets = {}, nil, 0, false, 1, 1
    local listButtons, controls = {}, {}
    local function current(token)
        return token == generation and frame:IsVisible() and stamp == context(state())
    end

    local function control(title, width, x, hint, fn)
        local b = button(body, title, width, hint, fn)
        b:SetPoint("TOPLEFT", body, "TOPLEFT", x, -10)
        return b
    end
    local nearby = body:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    nearby:SetPoint("TOPLEFT", body, "TOPLEFT", 12, -16)
    nearby:SetText("Рядом")
    local sources = {}
    for i, meters in ipairs({15, 50, 100}) do
        sources["near " .. meters] = control(meters .. " м", meters == 100 and 50 or 44, 64 + (i-1)*48,
            "Показать декор в радиусе " .. meters .. " м от персонажа. Нажмите ещё раз, чтобы обновить список.",
            function()
                radius = meters
                browse(false)
            end)
    end
    sources.target = control("Ближайший", 96, 218, "Открыть карточку ближайшего предмета в пределах 100 м независимо от выбранного радиуса.", function() inspect() end)
    local shelf = control("Мой склад", 102, 320, "Посмотреть свободные экземпляры и выбрать конкретную копию по окраске.", function() browse(true) end)
    sources.stock = shelf
    local function highlight(source)
        for id, b in pairs(sources) do
            if b.SetActiveState then b:SetActiveState(source == id) end
        end
    end
    local mover = control("Объекты GO", 102, 320, "Открыть редактор игровых объектов. Сначала закройте редактор декора.", function()
        local s = state()
        if s.enabled and s.mode == "service" and not s.active then ns.ShowModule("gobmover") end
    end)
    local groups = control("Группы и шаблоны", 152, 428, "Настроить связи или открыть шаблоны. Выберите декор слева, чтобы сразу подставить его в поле группы.", function()
        if not current(generation) or not state().groups then return end
        local row = selected
        -- Prefilling the source is navigation only. A single item may be
        -- the start of a new group and therefore has no server 'tools' link.
        if row and row.revision and not row.go then
            ns.Properties.OpenGroupTools("decor", row.id, row.revision)
        else
            ns.Properties.WorldDecorCommand("tools")
        end
    end)

    for key, b in pairs(sources) do ns.SetActionTone(b, key == "stock" and "editor" or "info") end
    ns.SetActionTone(mover, "editor")
    ns.SetActionTone(groups, "convert")

    local list = CreateFrame("Frame", nil, body)
    list:SetPoint("TOPLEFT", body, "TOPLEFT", 10, -48)
    list:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 10, 10)
    list:SetWidth(243)
    local heading = label(list, 0, 0, 0, "GameFontNormal")
    local empty = label(list, 6, 32, 6, nil, 144)
    local page = label(list, 73, 235, 73, "GameFontNormalSmall")
    page:SetJustifyH("CENTER")
    local function turn(step)
        local at = offset + step * pageSize
        if at >= 0 and at < #rows then
            generation = generation + 1
            ns.CancelWorldQuery()
            offset = at
            clear()
            redraw()
        elseif stock and sheet + step >= 1 and sheet + step <= sheets then
            browse(true, sheet + step, step < 0)
        end
    end
    local prev = button(list, "Назад", 70, "Предыдущие предметы.", function() turn(-1) end)
    local nextPage = button(list, "Далее", 70, "Следующие предметы.", function() turn(1) end)
    local function layout()
        prev:ClearAllPoints()
        nextPage:ClearAllPoints()
        page:ClearAllPoints()
        local top = 28 + pageSize * 40
        prev:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -top)
        nextPage:SetPoint("TOPRIGHT", list, "TOPRIGHT", 0, -top)
        page:SetPoint("TOPLEFT", list, "TOPLEFT", 73, -top-7)
        page:SetPoint("TOPRIGHT", list, "TOPRIGHT", -73, -top-7)
    end
    layout()

    local card = CreateFrame("Frame", nil, body)
    card:SetPoint("TOPLEFT", body, "TOPLEFT", 264, -48)
    card:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -10, 10)
    local bg = card:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(card)
    bg:SetColorTexture(0.06, 0.045, 0.027, 0.62)
    local icon = card:CreateTexture(nil, "ARTWORK")
    icon:SetSize(32,32)
    icon:SetPoint("TOPLEFT", card, "TOPLEFT", 12,-10)
    icon:SetTexCoord(0.08,0.92,0.08,0.92)
    local title = label(card, 53, 6, 10, "GameFontNormalSmall", 29)
    if title.SetNonSpaceWrap then title:SetNonSpaceWrap(true) end
    local caption = label(card, 53, 35, 10, "GameFontHighlightSmall", 27)
    local details = label(card, 12, 62, 12, nil, 88)
    local note = label(card, 12, 151, 12, "GameFontNormalSmall", 52)
    clear = function()
        selected = nil
        for _, b in pairs(controls) do b:Hide() end
        icon:SetTexture("Interface\\Icons\\INV_Misc_Spyglass_03")
        title:SetText("Осмотр декора")
        caption:SetText("Список и карточка предмета")
        details:SetText(#rows > 0 and "Выберите предмет в списке слева."
            or "Нажмите 15 м, 50 м или 100 м, чтобы увидеть предметы вокруг.\n\n«Ближайший» сразу откроет карточку предмета в пределах 100 м.")
        note:SetText("Из чата сюда ведёт ссылка «Карточка».")
    end

    local function apply(key)
        local row, token = selected, generation
        local function valid()
            return row and row == selected and current(token) and allowed(state(), row, key)
        end
        if not valid() then return ns.PrintError("Обновите карточку предмета.") end
        ns.Properties.WorldDecorCommand(command(row, key), true, valid)
    end
    for _, spec in ipairs(actions) do
        local key = spec[1]
        controls[key] = button(card, spec[2], 138, spec[3], function() apply(key) end)
        ns.SetActionTone(controls[key], ns.WorldActionTones[key])
    end
    local function canTrade(s, row)
        return stock and row and not row.revision and s.mode == "personal" and allowed(s, row, "trade")
    end
    local function nativeAction(s, row)
        local p = ns.Properties
        if not stock or not row or row.revision or row.actions.add or not s.enabled or s.inside or s.busy
            or s.active or s.mode ~= "personal" or not s.serial or not p or not p.OpenWorldEditor then return end
        local count = p.WorldStockStack and p.WorldStockVariant and C_HousingCatalog
            and C_HousingCatalog.GetAllVariantInfosForEntry and C_HousingBasicMode
            and C_HousingBasicMode.StartPlacingNewDecor and p.WorldStockStack(s.stock, row.entry, row.dyes)
        if not count then return "В каталог" end
        return count == 1 and "Поставить" or "Поставить такую же"
    end
    local function pickVariant()
        local s, row, number, p = state(), selected, sheet, ns.Properties
        local action = current(generation) and nativeAction(s, row)
        if not action or action ~= controls.native:GetText() then return ns.PrintError("Обновите карточку предмета.") end
        if action == "В каталог" then return p.OpenWorldEditor() end
        local count, client = p.WorldStockStack(s.stock, row.entry, row.dyes)
        p.OpenWorldEditor(function()
            -- A late reply must not arm a cursor in the middle of a new gesture.
            local editor, deadline = state().editor, GetTime() + 2
            local function live()
                local now = state()
                if editor and now.editor == editor and now.active and now.serial == s.serial and now.enabled
                    and not now.inside and not now.busy and now.mode == "personal"
                    and not (InCombatLockdown and InCombatLockdown()) then return now end
            end
            -- Opening the fullscreen editor hides the card and refreshes the
            -- plot. Re-read the same stock page after that transition.
            C_Timer.After(0, function()
                if not live() then return end
                ns.QueryWorldDecor("stock 0 " .. number, function(result, hint)
                    local now = live()
                    if not now then return end
                    if not result then return ns.Print(hint or "Не удалось обновить склад.") end
                    if GetTime() >= deadline then return ns.Print("Ответ склада задержался. Выберите декор в каталоге.") end
                    local free, alias = p.WorldStockStack(now.stock, row.entry, row.dyes)
                    if free == count and alias == client then
                        for _, item in ipairs(result) do
                            if item.id == row.id and item.entry == row.entry and item.dyes == row.dyes then
                                local ok, started, reason = pcall(startVariant, p, now.stock, row)
                                if not ok then return ns.Print("Не удалось начать установку. Выберите декор в каталоге.") end
                                if not started then ns.Print(reason) end
                                return
                            end
                        end
                    end
                    ns.Print("Склад изменился. Откройте карточку предмета заново.")
                end)
            end)
        end)
    end
    local duplicates = "Будет выбран один из одинаковых экземпляров этого цвета, его номер определит сервер."
    controls.native = button(card, "Поставить такую же", 138, "Открыть редактор. Для установки нажмите ЛКМ.", pickVariant)
    ns.SetActionTone(controls.native, "create")
    local widgets = ns.NNL and ns.NNL.Widgets
    if widgets and widgets.SetTooltip then
        widgets.SetTooltip(controls.native, function(b)
            local text = b:GetText()
            return text, text == "Поставить такую же" and duplicates
                or text == "В каталог" and "Выбрать декор и окраску вручную в штатном каталоге."
                or "Открыть редактор с выбранной окраской. Для установки нажмите ЛКМ."
        end)
    end
    if ns.DecorTrade then
        controls.trade = button(card, "Передать", 138, "Подарить или продать выбранную копию. Выберите игрока или торговца рядом.", function()
            if not current(generation) or not canTrade(state(), selected) then
                return ns.PrintError("Откройте личный склад и выберите свободный экземпляр.")
            end
            ns.DecorTrade.Open(selected.id)
        end)
        ns.SetActionTone(controls.trade, "transfer")
    end

    local selectedHint, groupPermissions
    local function show(row, hint)
        clear()
        local s = state()
        selected, selectedHint, groupPermissions = row, hint, s.groupPermissions
        icon:SetTexture(row.revision and "Interface\\Icons\\INV_Misc_Map_01" or "Interface\\Icons\\INV_Box_01")
        title:SetText(shortName(row))
        caption:SetText((row.revision and "Размещение " or "Экземпляр ") .. row.id .. "   /   Модель " .. row.entry)
        local text = ""
        if row.revision then
            text = "Владелец   |cffffd36b" .. row.owner .. "|r   /   " .. row.distance .. " м\n"
                .. (row.go and ("Объект GO " .. row.go) or row.source) .. "   /   Версия " .. row.revision .. "\n"
                .. (row.phase and "Фаза " .. row.phase .. "   /   " or "") .. "Слои " .. row.layers
                .. (row.scale and "   /   Размер " .. row.scale or "") .. "\n"
            if row.parent then text = text .. "Опора " .. row.parent .. "   /   Прикреплено " .. row.children .. "\n" end
        end
        details:SetText(text .. dyeText(row))
        local count = 0
        for _, spec in ipairs(actions) do
            local key = spec[1]
            if allowed(s, row, key) then
                local b = controls[key]
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", card, "TOPLEFT", 10 + (count % 2) * 144, -206 - math.floor(count / 2) * 32)
                b:Show()
                count = count + 1
            end
        end
        local native = nativeAction(s, row)
        if native then
            controls.native:SetText(native)
            controls.native:ClearAllPoints()
            controls.native:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -206)
            controls.native:Show()
            count = count + 1
        end
        if controls.trade and canTrade(s, row) then
            controls.trade:ClearAllPoints()
            controls.trade:SetPoint("TOPLEFT", card, "TOPLEFT", 10 + (count % 2) * 144, -206 - math.floor(count / 2) * 32)
            controls.trade:Show()
            count = count + 1
        end
        if hint and hint ~= "" then note:SetText(hint)
        elseif s.inside then note:SetText("Для работы в доме откройте «Мои дома».")
        elseif not s.enabled then note:SetText("Включите настройку мира для работы со своим декором.")
        elseif s.active then note:SetText("Для действий в карточке закройте редактор. Участок сохранится.")
        elseif s.busy then note:SetText("Дождитесь завершения операции.")
        elseif native == "В каталог" then note:SetText("Выберите декор и окраску в штатном каталоге.")
        elseif native then note:SetText("В редакторе нажмите ЛКМ, чтобы поставить декор. Esc - отменить.")
        elseif count > 0 then note:SetText("Наведите курсор на действие для подсказки. Перед изменением появится подтверждение.")
        elseif not row.revision then note:SetText("Для размещения откройте «Редактор декора».")
        else note:SetText("Только осмотр. Доступные предметы можно выбрать в редакторе.") end
    end

    for i = 1, maxRows do
        local b = CreateFrame("Button", nil, list)
        b:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -22 - (i-1)*40)
        b:SetSize(243, 38)
        b.bg = b:CreateTexture(nil, "BACKGROUND")
        b.bg:SetAllPoints(b)
        local hover = b:CreateTexture(nil, "HIGHLIGHT")
        hover:SetAllPoints(b)
        hover:SetColorTexture(1, 0.82, 0.4, 0.15)
        b.name = label(b, 7, 4, 6)
        b.detail = label(b, 7, 21, 6, "GameFontNormalSmall")
        if widgets and widgets.SetTooltip then
            widgets.SetTooltip(b, function()
                local row = i <= pageSize and rows[offset+i]
                if not row then return end
                local hint = stock and ("Экземпляр " .. row.id .. ". Выбрать эту копию со склада.")
                    or ("Размещение " .. row.id .. ". Запросить актуальную карточку предмета.")
                return shortName(row), row.name == shortName(row) and hint or (row.name .. "\n" .. hint)
            end)
        end
        b:SetScript("OnClick", function()
            if not current(generation) then return end
            local row = i <= pageSize and rows[offset+i]
            if not row then return end
            if stock then
                generation = generation + 1
                show(row)
                redraw()
            else inspect(row.id, true) end
        end)
        listButtons[i] = b
    end
    redraw = function()
        for i,b in ipairs(listButtons) do
            local row = i <= pageSize and rows[offset+i]
            b:SetShown(not not row)
            if row then
                b.name:SetText(shortName(row))
                b.detail:SetText("#" .. row.id .. "   /   " .. (stock and dyeText(row) or row.distance .. " м   " .. row.owner))
                local chosen = selected and selected.id == row.id
                b.bg:SetColorTexture(0.65, 0.47, 0.16, chosen and 0.48 or 0.09)
            else
                b.name:SetText("")
                b.detail:SetText("")
                if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(b) then GameTooltip:Hide() end
            end
        end
        prev:SetShown(#rows > pageSize or sheets > 1)
        nextPage:SetShown(#rows > pageSize or sheets > 1)
        prev:SetEnabled(offset > 0 or sheet > 1)
        nextPage:SetEnabled(offset + pageSize < #rows or sheet < sheets)
        local start = (sheet-1)*20 + offset
        page:SetText((#rows > pageSize or sheets > 1) and (start+1 .. " - " .. (start + math.min(pageSize,#rows-offset))) or "")
    end
    list:SetScript("OnSizeChanged", function(_, _, height)
        local size = math.max(5, math.min(maxRows, math.floor((height-54)/40)))
        if pageSize == size then return end
        pageSize = size
        offset = math.floor(offset/size)*size
        layout()
        redraw()
    end)
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta) turn(delta < 0 and 1 or -1) end)
    local function reset()
        generation, stamp = generation + 1, nil
        ns.CancelWorldQuery()
        rows, stock, offset, sheet, sheets = {}, false, 0, 1, 1
        heading:SetText("Предметы вокруг")
        empty:SetText("Выберите радиус вверху. Повторное нажатие обновит список.")
        highlight(nil)
        clear()
        redraw()
    end
    refresh = function(s)
        if stamp ~= context(s) then
            reset()
            stamp = context(s)
            if s.mode == "personal" then
                empty:SetText("«Мой склад» покажет свободные вещи, их цвета и доступные действия.")
            elseif s.mode == "service" then
                empty:SetText("Для поиска выберите радиус вверху. Для установки откройте «Редактор декора» и выберите модель из библиотеки ГМ.")
            end
        elseif selected and selected.revision and groupPermissions ~= s.groupPermissions then
            show(selected, selectedHint)
        end
        local ready = s.enabled and not s.busy and not s.inside
        shelf:SetShown(s.enabled and s.mode == "personal")
        shelf:SetEnabled(ready)
        mover:SetShown(not not (s.enabled and s.mode == "service" and ns.modules and ns.modules.gobmover))
        mover:SetEnabled(not s.active)
        groups:SetShown(ready and s.groups == true)
    end

    -- Nearby summaries can include other owners without a foreign flag.
    -- Retire the whole world query, including any late detail reply.
    function ns.ForgetWorldInspection()
        if stock or not stamp then return end
        stamp = nil
        refresh(state())
    end

    local function request(query, keep, callback)
        refresh(state())
        if not keep then
            rows, offset, stock, sheet, sheets = {}, 0, query:match("^stock ") ~= nil, 1, 1
            highlight(stock and "stock" or query)
            empty:SetText("Запрашиваем предметы...")
        end
        generation = generation + 1
        local token = generation
        clear()
        redraw()
        details:SetText("Ждём ответ сервера...")
        note:SetText("")
        ns.QueryWorldDecor(query, function(result, hint)
            if not current(token) then return end
            if not result or #result == 0 then
                if not keep then empty:SetText(result and "Здесь пока нет предметов." or "Запрос не выполнен.") end
                details:SetText(hint or "Обновите список.")
                return
            end
            empty:SetText("")
            callback(result, hint or "")
            redraw()
        end)
    end
    inspect = function(id, keep)
        if not keep then heading:SetText("Выбранный предмет") end
        request(id and "info " .. id or "target", keep, function(result, hint)
            if not keep then rows = result end
            show(result[1], hint)
        end)
    end
    browse = function(personal, number, last)
        if personal and state().mode ~= "personal" then return end
        number = number or 1
        heading:SetText(personal and "Личный склад" or "Декор в радиусе " .. radius .. " м")
        request(personal and "stock 0 " .. number or "near " .. radius, false, function(result, hint)
            rows, sheet = result, number
            sheets = personal and tonumber(hint:match(" из (%d+)%.$")) or 1
            offset = last and math.floor((#rows-1)/pageSize)*pageSize or 0
            details:SetText(hint)
            note:SetText("Выберите предмет слева для осмотра.")
        end)
    end
    return {reset=reset, refresh=refresh, inspect=inspect, near=function() browse(false) end}
end
