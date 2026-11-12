-- Shared DM/GM editor for NobleNext route drafts and saved snapshots.
local _, ns = ...
local PAGE_SIZE = 50
local ACTION_NAMES = { [1] = "Бег", [2] = "Пауза", [3] = "Шаг", [4] = "Посадка", [5] = "Взлёт" }
local serial = 0

local function TargetGuid()
    if ns.RPSClient and ns.RPSClient.SafeGuid then return ns.RPSClient.SafeGuid("target") end
    local guid = UnitGUID and UnitGUID("target")
    if issecretvalue and issecretvalue(guid) then return nil end
    return guid
end

local function Integer(text, minimum, maximum)
    local n = tonumber(text)
    if n and n == math.floor(n) and n >= minimum and n <= maximum then return n end
end

local function InitEditor(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetAllPoints(parent)
    f:Hide()
    local snapshot, pending, selected
    local rows, actions = {}, {}
    local request, render

    local banner = CreateFrame("Frame", nil, f, "BackdropTemplate")
    banner:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -8)
    banner:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -8)
    banner:SetHeight(78)
    ns.NNL.Theme.Apply(banner, "card")
    local title = ns.CreateNGLabel(banner, "")
    title:SetPoint("TOPLEFT", banner, "TOPLEFT", 10, -6)
    title:SetPoint("TOPRIGHT", banner, "TOPRIGHT", -10, -6)
    title:SetJustifyH("LEFT")
    title:SetWordWrap(false)
    local guid = ns.CreateNGLabel(banner, "")
    guid:SetPoint("TOPLEFT", banner, "TOPLEFT", 10, -24)
    guid:SetPoint("TOPRIGHT", banner, "TOPRIGHT", -10, -24)
    guid:SetJustifyH("LEFT")
    local status = ns.CreateNGLabel(banner, "Выберите НИП и обновите список.")
    status:SetPoint("TOPLEFT", banner, "TOPLEFT", 10, -41)
    status:SetPoint("TOPRIGHT", banner, "TOPRIGHT", -10, -41)
    status:SetHeight(32)
    status:SetWordWrap(true)
    status:SetJustifyH("LEFT")

    local function Button(text, width, anchor, point, x, y, variant, caption)
        local b = ns.CreateNGButton(f, text, width, 24, { variant = variant or "secondary" })
        if caption and b:GetFontString() then b:GetFontString():SetText(caption) end
        b:SetPoint("TOPLEFT", anchor, point, x, y)
        return b
    end
    local refresh = Button("Обновить", 96, banner, "BOTTOMLEFT", 0, -6)
    local start = Button("Запустить", 98, refresh, "TOPRIGHT", 6, 0)
    local bake = Button("Запечь", 76, start, "TOPRIGHT", 6, 0)
    local add = Button("Добавить точку здесь", 162, bake, "TOPRIGHT", 6, 0, "primary")
    ns.NNL.Widgets.SetActionIcon(refresh, "Reset", {size = 20, keepText = true})
    ns.NNL.Widgets.SetActionIcon(start, "Play", {size = 20, keepText = true})
    ns.NNL.Widgets.SetActionIcon(bake, "BakeRoute", {size = 20, keepText = true})
    local section = ns.CreateNGSection(f, "Действия маршрута")
    local previous = Button("Назад", 58, section, "TOPRIGHT", -180, -4)
    local pageBox = ns.CreateNGEditBox(f, nil, 38, 24)
    pageBox:SetPoint("LEFT", previous, "RIGHT", 6, 0)
    pageBox:SetNumeric(true)
    pageBox:SetText("1")
    local nextPage = Button("Далее", 58, pageBox, "TOPRIGHT", 6, 0)

    local list = ns.NNL.Scroll.CreateList(section, {
        rowHeight = 44,
        onClick = function(p)
            if snapshot and not pending and snapshot.Status ~= "saving" then selected = p.Index; render() end
        end,
        renderRow = function(row, p)
            if not row.title then
                row.current = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                row.current:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -6)
                row.current:SetWidth(72)
                row.current:SetJustifyH("RIGHT")
                row.current:SetTextColor(0.45, 0.9, 0.6)
                row.title = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                row.title:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -5)
                row.title:SetPoint("RIGHT", row.current, "LEFT", -6, 0)
                row.title:SetJustifyH("LEFT")
                row.title:SetWordWrap(false)
                row.meta = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
                row.meta:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 8, 6)
                row.meta:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -8, 6)
                row.meta:SetJustifyH("LEFT")
                row.meta:SetWordWrap(false)
                row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
                row:SetScript("OnEnter", function(self)
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:AddLine(self.title:GetText(), 1, 0.82, 0)
                    GameTooltip:AddLine(self.meta:GetText(), 0.8, 0.8, 0.8, true)
                    GameTooltip:Show()
                end)
                row:SetScript("OnLeave", function() GameTooltip:Hide() end)
            end
            local isSelected = selected == p.Index
            ns.NNL.Theme.Apply(row, isSelected and "rowSelected" or "row")
            row:SetEnabled(not pending and snapshot.Status ~= "saving")
            row.title:SetText(string.format("%d. %s", p.Index, ACTION_NAMES[p.Kind]))
            row.title:SetTextColor(isSelected and 1 or 0.92, isSelected and 0.82 or 0.92, isSelected and 0 or 0.92)
            row.current:SetText(snapshot.Current == p.Index and "Текущая" or "")
            local text = p.Kind == 2 and string.format("Пауза %.3g с", p.Wait / 1000)
                or string.format("X %.2f, Y %.2f, Z %.2f", p.X, p.Y, p.Z)
            if p.Kind ~= 2 and p.Wait > 0 then text = text .. string.format(", пауза %.3g с", p.Wait / 1000) end
            if p.Emote > 0 then text = text .. string.format(", эмоция %d", p.Emote) end
            row.meta:SetText(text)
        end,
    })
    list:SetPoint("TOPLEFT", section, "TOPLEFT", 6, -33)
    list:SetPoint("BOTTOMRIGHT", section, "BOTTOMRIGHT", -8, 8)
    -- Keep the list's data array: SetRows resets the native scroll position.
    list:SetRows(rows)
    local empty
    if ns.NNL.Widgets.CreateStateView then
        empty = ns.NNL.Widgets.CreateStateView(section, {
            level = "empty", title = "Точки маршрута", icon = ns.NNL.Icons.Get("Route"),
        })
        empty:SetPoint("TOPLEFT", list, "TOPLEFT", 8, 0)
        empty:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -24, 0)
    else
        empty = ns.CreateNGLabel(section, "")
        empty:SetPoint("LEFT", list, "LEFT", 14, 0)
        empty:SetPoint("RIGHT", list, "RIGHT", -24, 0)
        empty:SetJustifyH("CENTER")
        empty:SetWordWrap(true)
    end

    local up = Button("Выше", 72, f, "BOTTOMLEFT", 12, 66, "secondary", "Вверх")
    local down = Button("Ниже", 72, up, "TOPRIGHT", 6, 0, "secondary", "Вниз")
    local remove = Button("Удалить", 114, down, "TOPRIGHT", 6, 0, "danger", "Удалить точку")
    local swapLabel = ns.CreateNGLabel(f, "Поменять местами с номером:")
    local swapBox = ns.CreateNGEditBox(f, nil, 42, 24)
    swapBox:SetPoint("LEFT", swapLabel, "RIGHT", 6, 0)
    swapBox:SetNumeric(true)
    local swap = Button("Обменять", 90, swapBox, "TOPRIGHT", 6, 0, "secondary", "Поменять")
    actions = { up, down, remove, swap }
    local function LayoutPointActions(_, width)
        local wide = width >= 660
        section:ClearAllPoints()
        section:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -123)
        section:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, wide and 44 or 74)
        up:ClearAllPoints()
        up:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 12, wide and 36 or 66)
        swapLabel:ClearAllPoints()
        if wide then swapLabel:SetPoint("LEFT", remove, "RIGHT", 18, 0)
        else swapLabel:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 15) end
    end
    f:HookScript("OnSizeChanged", LayoutPointActions)
    LayoutPointActions(f, f:GetWidth())

    render = function()
        local ready = snapshot and not pending and snapshot.Status ~= "saving"
        local editable = ready and not snapshot.Native and snapshot.Revision > 0
        local target = TargetGuid()
        local creature = target and target:match("^Creature%-")
        local name = creature and UnitName and UnitName("target")
        if issecretvalue and issecretvalue(name) then name = nil end
        title:SetText(creature and (name or "Выбранный НИП") or "НИП не выбран")
        guid:SetText(creature and ("GUID: " .. target) or "")
        for i = #rows, 1, -1 do rows[i] = nil end
        if snapshot then
            for index = (snapshot.Page - 1) * PAGE_SIZE + 1, math.min(snapshot.Page * PAGE_SIZE, snapshot.Total) do
                rows[#rows + 1] = snapshot.Points[index]
            end
        end
        list:Refresh()
        empty:SetShown(#rows == 0)
        if #rows == 0 then
            local heading, message
            if pending then heading, message = "Загрузка маршрута", "Ожидание списка точек от сервера."
            elseif snapshot then
                heading = "Маршрут пуст"
                message = snapshot.Native and "В штатном маршруте нет точек." or "В маршруте пока нет действий. Встаньте на место первой точки и нажмите «Добавить точку здесь»."
            elseif creature then heading, message = "Точки не загружены", "Нажмите «Обновить», чтобы загрузить точки маршрута."
            else heading, message = "НИП не выбран", "Возьмите НИП в цель, чтобы увидеть его маршрут." end
            if empty.SetState then empty:SetState(pending and "loading" or "empty", message, heading)
            else empty:SetText(message) end
        end
        for _, b in ipairs(actions) do b:SetEnabled(editable and selected ~= nil or false) end
        up:SetEnabled(editable and selected and selected > 1 or false)
        down:SetEnabled(editable and selected and selected < snapshot.Total or false)
        start:SetEnabled(editable and snapshot.Total > 0 or false)
        bake:SetEnabled(editable and true or false)
        add:SetEnabled(ready and not snapshot.Native or false)
        previous:SetEnabled(ready and snapshot.Page > 1 or false)
        nextPage:SetEnabled(ready and snapshot.Page * PAGE_SIZE < snapshot.Total or false)
    end

    request = function(page, verb, first, second)
        local target = TargetGuid()
        if not target or not target:match("^Creature%-") then
            snapshot, pending, selected = nil, nil, nil
            status:SetText("Выберите НИП и обновите список.")
            render()
            return
        end
        serial = serial + 1
        local samePage = snapshot and snapshot.Guid:lower() == target:lower() and snapshot.Page == page
        local command
        if verb and snapshot then
            command = string.format(".%s %d%s %d %s %d %d %d", verb, first,
                second and (" " .. second) or "", snapshot.Revision, snapshot.Guid, page, serial, PAGE_SIZE)
        else
            command = string.format(".wplist %d %d %s %d", page, serial, target, PAGE_SIZE)
        end
        local token = { Id = serial, Target = target, Page = page,
            Selected = samePage and not verb and selected, Revision = snapshot and snapshot.Revision }
        pending = token
        if not samePage then snapshot, selected = nil, nil end
        status:SetText("Ожидание списка от сервера...")
        render()
        if not samePage then list.Scroll:SetVerticalScroll(0) end
        if not ns.RunGmCommand(command) then
            pending, snapshot, selected = nil, nil, nil
            status:SetText("Не удалось отправить запрос. Обновите список.")
            render()
            return
        end
        C_Timer.After(12, function()
            if pending == token then
                pending, snapshot, selected = nil, nil, nil
                status:SetText("Ответ не получен. Обновите список; изменения автоматически не повторяются.")
                render()
            end
        end)
    end

    local function SwapWith(index)
        if snapshot and selected and index and index >= 1 and index <= snapshot.Total then
            request(snapshot.Page, "wpswap", selected, index)
        end
    end
    up:SetScript("OnClick", function() if selected then SwapWith(selected - 1) end end)
    down:SetScript("OnClick", function() if selected then SwapWith(selected + 1) end end)
    swap:SetScript("OnClick", function() SwapWith(Integer(swapBox:GetText(), 1, snapshot and snapshot.Total or 0)) end)
    remove:SetScript("OnClick", function()
        if snapshot and selected then request(snapshot.Page, "wpremove", selected) end
    end)
    refresh:SetScript("OnClick", function() request(snapshot and snapshot.Page or 1) end)
    add:SetScript("OnClick", function()
        if not snapshot or pending or snapshot.Native or snapshot.Status == "saving" then return end
        if (TargetGuid() or ""):lower() ~= snapshot.Guid:lower() then request(1);return end
        if ns.RunGmCommand(".wpwalk") then request(snapshot.Page) end
    end)
    previous:SetScript("OnClick", function() if snapshot then request(snapshot.Page - 1) end end)
    nextPage:SetScript("OnClick", function() if snapshot then request(snapshot.Page + 1) end end)
    pageBox:SetScript("OnEnterPressed", function(self)
        local page = Integer(self:GetText(), 1, snapshot and math.max(1, math.ceil(snapshot.Total / PAGE_SIZE)) or 1)
        if page then request(page) end
        self:ClearFocus()
    end)
    start:SetScript("OnClick", function()
        if not snapshot or (TargetGuid() or ""):lower() ~= snapshot.Guid:lower() then request(1);return end
        if ns.RunGmCommand(".wpgo") then request(snapshot.Page) end
    end)
    bake:SetScript("OnClick", function()
        if not snapshot or (TargetGuid() or ""):lower() ~= snapshot.Guid:lower() then request(1);return end
        if ns.RunGmCommand(".rps persist wp-bake") then
            snapshot, selected = nil, nil
            status:SetText("Дождитесь подтверждения сохранения в чате, затем обновите список.")
            render()
        end
    end)

    ns.RegisterAddonPrefix("NN_WAYPOINTS", function(_, message, _, sender)
        if not pending or not ns.Util.IsSelfSender(sender) or TargetGuid() ~= pending.Target then return end
        local fields = {}
        for part in (message .. "|"):gmatch("([^|]*)|") do fields[#fields + 1] = part end
        if tonumber(fields[2]) ~= pending.Id then return end
        if fields[1] == "ERROR" then
            pending, snapshot, selected = nil, nil, nil
            status:SetText("Список изменился или НИП недоступен. Проверьте выделение и обновите список.")
            render()
        elseif fields[1] == "PAGE" and #fields == 8 then
            local revision = Integer(fields[4], 0, 4294967295)
            local total = Integer(fields[5], 0, 4294967295)
            local page = Integer(fields[6], 1, 536870912)
            local current = Integer(fields[7], 0, 4294967295)
            if revision and total and page and current and page <= math.max(1, math.ceil(total / PAGE_SIZE))
                and fields[3]:lower() == pending.Target:lower()
                and ({ saving = true, blocked = true, running = true, stopped = true })[fields[8]] then
                pending.Data = { Guid = fields[3], Revision = revision, Total = total, Page = page,
                    Current = current, Status = fields[8], Points = {} }
            end
        elseif fields[1] == "SOURCE" and #fields == 5 and pending.Data then
            local data = pending.Data
            local path = Integer(fields[5], 0, 4294967295)
            if tonumber(fields[3]) == data.Revision and path and (fields[4] == "native" or fields[4] == "draft") then
                data.Native, data.PathId = fields[4] == "native", path
            end
        elseif fields[1] == "POINT" and #fields == 10 and pending.Data then
            local data = pending.Data
            local index = Integer(fields[4], (data.Page - 1) * PAGE_SIZE + 1, math.min(data.Page * PAGE_SIZE, data.Total))
            local kind = Integer(fields[5], 1, 5)
            local x, y, z = tonumber(fields[6]), tonumber(fields[7]), tonumber(fields[8])
            local wait, emote = Integer(fields[9], 0, 4294967295), Integer(fields[10], 0, 4294967295)
            if tonumber(fields[3]) == data.Revision and index and kind and x and y and z and wait and emote
                and math.abs(x) < math.huge and math.abs(y) < math.huge and math.abs(z) < math.huge then
                data.Points[index] = { Index = index, Kind = kind, X = x, Y = y, Z = z, Wait = wait, Emote = emote }
            end
        elseif fields[1] == "END" and pending.Data and tonumber(fields[3]) == pending.Data.Revision then
            local data = pending.Data
            local token = pending
            pending = nil
            for index = (data.Page - 1) * PAGE_SIZE + 1, math.min(data.Page * PAGE_SIZE, data.Total) do
                if not data.Points[index] then
                    snapshot, selected = nil, nil
                    status:SetText("Получен неполный список. Обновите страницу.")
                    render()
                    return
                end
            end
            snapshot = data
            selected = data.Page == token.Page and data.Revision == token.Revision and token.Selected or nil
            pageBox:SetText(tostring(data.Page))
            local state = data.Status == "blocked" and ("Недостижимо действие " .. data.Current)
                or data.Status == "saving" and "Сохранение" or data.Status == "running" and "Выполняется" or "Остановлен"
            if data.Native then
                status:SetText(string.format("Штатный маршрут %d. %s. Точек: %d. Страница %d/%d. Только просмотр.",
                    data.PathId, state, data.Total, data.Page, math.max(1, math.ceil(data.Total / PAGE_SIZE))))
            else
                status:SetText(string.format("%s. Действий: %d. Страница %d/%d. Правки временные до «Запечь».",
                    state, data.Total, data.Page, math.max(1, math.ceil(data.Total / PAGE_SIZE))))
            end
            render()
            if data.Page ~= token.Page then list.Scroll:SetVerticalScroll(0) end
        end
    end, { key = "waypoint_editor" })

    f:RegisterEvent("PLAYER_TARGET_CHANGED")
    f:SetScript("OnEvent", function() if f:IsShown() then request(1) end end)
    f:SetScript("OnShow", function() request(1) end)
    f:SetScript("OnHide", function() pending, snapshot, selected = nil, nil, nil; render() end)
    render()
    return f
end

ns.RegisterModule("Точки маршрута", InitEditor, "Все точки, паузы и эмоции НИП: просмотр, удаление и обмен местами")
