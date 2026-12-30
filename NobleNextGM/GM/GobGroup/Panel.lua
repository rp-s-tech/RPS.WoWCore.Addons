-- Loaded through the NobleNextGM private extension namespace.
-- GM/GobGroup/Panel.lua - UI панели GobGroup

local _, ns = ...
local NNL = LibStub("NobleNextLib-1.0")

ns.GobGroupPanel = ns.GobGroupPanel or {}
local Panel = ns.GobGroupPanel
local Packets = ns.GobGroupPackets

local ADDON_PREFIX = Packets and Packets.PREFIX or "NN_GOBGROUP"

local Ui = {
    buttons = {},
    verbButtons = {},
    commandButtons = {},
}

local ActiveGroup = nil
local CurrentObjectGuid = nil
local PendingCreate = nil
local PendingSelectionGuid = nil
local MAX_BLUEPRINT_OBJECTS = 128
local UpdateActionAvailability
local UpdateContextHeader

local GROUP_REQUIRED_VERBS = {
    add = true,
    remove = true,
    addnear = true,
    capture = true,
    recalc = true,
    sync = true,
    move = true,
    turn = true,
    relocate = true,
    dissolve = true,
    delete = true,
}

local ACTIVE_CONTEXT_VERBS = {
    scan = true,
    status = true,
    check = true,
    target = true,
}

local VERB_LABELS = {
    capabilities = "Доступность команд",
    info = "Инспектор",
    list = "Список групп",
    near = "Поиск групп рядом",
    status = "Состояние",
    check = "Проверка",
    create = "Создание",
    use = "Выбор группы",
    target = "Выбор главного объекта",
    add = "Добавление",
    remove = "Удаление из группы",
    scan = "Поиск рядом",
    addnear = "Добавление рядом",
    capture = "Сохранение позиции",
    recalc = "Пересчёт",
    sync = "Синхронизация",
    move = "Перемещение",
    turn = "Поворот",
    relocate = "Перенос",
    dissolve = "Роспуск группы",
    delete = "Удаление группы",
    cleanup = "Очистка метаданных",
    reload = "Перезагрузка кеша",
}

local Trim = ns.Util.Trim

local VERB_HINTS = {
    info = "Показать состав группы выбранного объекта. Если он входит в группу, она станет активной.",
    use = "Введите номер корня или любого объекта группы. Номер объекта в мире также называется GUID.",
    target = "Сделать корень активной группы целью команд управления объектами.",
    create = "Создать группу с выбранным объектом в качестве корня. Имя можно оставить пустым.",
    add = "Присоединить указанный объект к активной группе. Объект останется на месте.",
    remove = "Отсоединить указанный объект от группы и оставить его в мире.",
    scan = "Показать в чате список кандидатов в указанном радиусе от корня группы.",
    addnear = "После подтверждения добавить все объекты из последнего поиска. Список действует минуту.",
    relocate = "Проверьте карту и координаты. После подтверждения переместится вся активная группа.",
    dissolve = "После подтверждения распустить активную группу. Все объекты останутся в мире.",
    delete = "После подтверждения навсегда удалить корень и все объекты активной группы.",
    cleanup = "Проверить связи на всех картах. Для удаления записей без объектов потребуется подтверждение.",
    reload = "После подтверждения перечитать группы на всех картах из базы данных.",
    capture = "Сохранить изменение положения объекта из верхней строки относительно корня его группы.",
    near = "Найти группы вокруг персонажа. Нажмите строку в списке, чтобы выбрать группу.",
    list = "Укажите номер карты или оставьте поле пустым для поиска на всех картах.",
}

local function PositiveGuid(v)
    return ns.Util.SpawnId(type(v) == "string" and Trim(v) or v)
end

local function GroupDisplayName(group)
    if not group then
        return "-"
    end
    local name = Trim(group.name)
    return name ~= "" and name or "без имени"
end

local function SetStatus(text, level)
    if not Ui.statusText then
        return
    end
    local color = { 0.7, 0.9, 0.7 }
    if level == "error" then
        color = { 1, 0.4, 0.4 }
    elseif level == "warning" then
        color = { 1, 0.8, 0.3 }
    elseif level == "info" then
        color = { 0.7, 0.8, 1 }
    end
    Ui.statusText:SetTextColor(color[1], color[2], color[3], 1)
    Ui.statusText:SetText(text or "-")
end

local function TryGobMoverGuid()
    local mover = _G.NobleNextGobMover
    if mover and type(mover.GetTarget) == "function" then
        return PositiveGuid(mover.GetTarget())
    end
    if mover and mover._nameLabel then
        local text = mover._nameLabel:GetText() or ""
        local guid = text:match("GUID:%s*(%d+)")
        if guid then
            return PositiveGuid(guid)
        end
    end
    return nil
end

local function ResolveObjectGuid()
    local typed = PositiveGuid(Ui.objectGuidBox and Ui.objectGuidBox:GetText())
    if typed then
        return typed
    end
    if CurrentObjectGuid then
        return CurrentObjectGuid
    end
    return TryGobMoverGuid()
end

local function ResolveGroupGuid()
    return ActiveGroup and ActiveGroup.root or nil
end

local function CancelChatSelection()
    local request = Ui.chatSelection
    if not request then return end
    if request.acknowledged then Ui.expiredChatRoot = request.root end
    Ui.chatSelection, PendingSelectionGuid = nil, nil
end

local function ResolveTypedGroupGuid()
    return PositiveGuid(Ui.groupGuidBox and Ui.groupGuidBox:GetText())
end

-- The inspector may select a member of a different group. Keep its GUID
-- separate from the confirmed source on the blueprints tab.
local function DecorSource(fromGroup)
    local editor = ns.Properties
    if not editor or type(editor.OpenGroupTools) ~= "function" or not editor.GroupToolsContext
        or not ns.Access or not ns.Access.Allows(2) then return end
    local serial, _, busy, groups = editor.GroupToolsContext()
    if not serial or not groups then return end
    if busy or PendingSelectionGuid or Ui.blueprintPending then return editor end
    if not fromGroup then return editor, CurrentObjectGuid end
    if not ActiveGroup or ActiveGroup.busy or ActiveGroup.dirty then return editor end
    return editor, ActiveGroup.root
end

local function RefreshDecorButtons()
    local editor, guid = DecorSource(false)
    if Ui.buttons.decor_object then
        Ui.buttons.decor_object:SetShown(editor ~= nil)
        Ui.buttons.decor_object:SetEnabled(guid ~= nil)
    end
    if Ui.buttons.decor_blueprint then
        local _, root = DecorSource(true)
        Ui.buttons.decor_blueprint:SetShown(editor ~= nil)
        Ui.buttons.decor_blueprint:SetEnabled(root ~= nil)
    end
end

local function OpenDecorTools(fromGroup)
    local editor, guid = DecorSource(fromGroup)
    if guid then editor.OpenGroupTools("go", tostring(guid)) end
end

local function RequireActiveGroup(action)
    local root = ResolveGroupGuid()
    if root then
        return root
    end
    ns.PrintError(string.format(
        "Сначала сделайте группу активной%s.",
        action and (" для действия \"" .. action .. "\"") or ""
    ))
    SetStatus("Действие отменено: группа не выбрана.", "error")
    return nil
end

local function FormatBlueprintCmd(verb, argValues)
    local path = "gobject blueprint " .. verb
    local CD = ns.CommandDefinitions
    if CD and CD.Find and CD.Format then
        local def = CD.Find(path)
        if def then
            local cmd = CD.Format(def, argValues)
            if cmd and cmd ~= "" then
                return cmd
            end
        end
    end

    local parts = { ".gobject blueprint", verb }
    if type(argValues) == "table" then
        if #argValues > 0 then
            for i = 1, #argValues do
                if argValues[i] ~= nil and argValues[i] ~= "" then
                    parts[#parts + 1] = tostring(argValues[i])
                end
            end
        else
            for _, key in ipairs({ "name", "oldName", "newName", "filter" }) do
                local v = argValues[key]
                if v ~= nil and v ~= "" then
                    parts[#parts + 1] = tostring(v)
                end
            end
        end
    end
    return table.concat(parts, " ")
end

local function SendBlueprintCmd(verb, argValues, tag)
    local writing = verb ~= "info" and verb ~= "list" and verb ~= "status"
    if writing and Ui.blueprintPending then
        SetStatus("Дождитесь результата предыдущей операции с шаблоном.", "warning")
        return false
    end
    -- Multi-argument handlers tokenize the key separately; a typed display name
    -- containing spaces could otherwise address a different template.
    if verb == "rename" or verb == "set-public" or verb:find("^member ") then
        local selectedKey = Trim(Ui.selectedBlueprint and Ui.selectedBlueprint.key)
        local keyIndex = (verb == "member add" or verb == "member remove") and 2 or 1
        local requestedKey = Trim(argValues and (argValues.oldName or argValues.name or argValues[keyIndex]))
        if selectedKey == "" or selectedKey:find("%s") or requestedKey ~= selectedKey then
            ns.PrintError("Сначала выберите шаблон в серверном списке, затем повторите действие.")
            SetStatus("Действие не отправлено: выберите шаблон в списке.", "warning")
            return false
        end
    end
    local cmd = FormatBlueprintCmd(verb, argValues)
    -- Always append our own flag: a name may itself end with the word "silent".
    -- The server removes exactly one trailing flag, preserving the user's name.
    cmd = cmd .. " silent"
    if ns.PrintDebug then
        ns.PrintDebug("GobBlueprint -> " .. cmd)
    end
    if writing and Ui.refreshBlueprintActions then
        local pending = { verb = verb:gsub(" ", "-"), selected = Ui.selectedBlueprint }
        Ui.blueprintPending = pending
        Ui.refreshBlueprintActions()
        C_Timer.After(30, function()
            if Ui.blueprintPending ~= pending then return end
            Ui.blueprintPending = nil
            if verb == "spawn" then Ui.verifySpawn = true end
            Ui.refreshBlueprintActions()
            local reason = verb == "spawn" and "Проверьте группы через «Сервис» -> «Найти рядом»."
                or "Обновите список и проверьте состав перед повтором."
            SetStatus("Нет подтверждения. " .. reason, "warning")
            ns.PrintError("Нет подтверждения. " .. reason)
        end)
    end
    SetStatus("Отправка...", "info")
    if ns.EnqueueCommand then
        ns.EnqueueCommand(cmd, { tag = tag or ("gobblueprint:" .. verb) })
    elseif ns.RunGmCommand then
        ns.RunGmCommand(cmd)
    else
        Ui.blueprintPending = nil
        if Ui.refreshBlueprintActions then Ui.refreshBlueprintActions() end
        ns.PrintError("Нет API отправки GM-команд.")
        return false
    end
    return true
end

local function FormatGroupCmd(verb, argValues)
    -- Older command catalogs require confirm. Preview must never inherit it.
    if verb == "cleanup" and not (argValues and argValues.confirm == "confirm") then
        return ".gobject group cleanup"
    end
    local path = "gobject group " .. verb
    local CD = ns.CommandDefinitions
    if CD and CD.Find and CD.Format then
        local def = CD.Find(path)
        if def then
            local cmd = CD.Format(def, argValues)
            if cmd and cmd ~= "" then
                return cmd
            end
        end
    end

    local parts = { ".gobject group", verb }
    if type(argValues) == "table" then
        if #argValues > 0 then
            for i = 1, #argValues do
                if argValues[i] ~= nil and argValues[i] ~= "" then
                    parts[#parts + 1] = tostring(argValues[i])
                end
            end
        else
            -- named map: preserve common order for fallback
            local order = {
                "objectGuid", "rootGuid", "groupGuid", "memberGuid", "guid",
                "radius", "name", "x", "y", "z", "orientation", "o", "mapId",
                "silent", "confirm", "fullForce",
            }
            local seen = {}
            for i = 1, #order do
                local key = order[i]
                local v = argValues[key]
                if v ~= nil and v ~= "" then
                    parts[#parts + 1] = tostring(v)
                    seen[key] = true
                end
            end
            for k, v in pairs(argValues) do
                if type(k) == "string" and not seen[k] and v ~= nil and v ~= "" then
                    parts[#parts + 1] = tostring(v)
                end
            end
        end
    end
    return table.concat(parts, " ")
end

local MAX_SCAN_RADIUS = 100
local MAX_NEAR_RADIUS = 1000
local SCAN_LIFETIME = 60

local function ClearScan(message)
    Ui.scan = nil
    if Ui.scanSummary then Ui.scanSummary:SetText(message or "Сначала нажмите «Найти рядом».") end
    if UpdateActionAvailability then UpdateActionAvailability() end
end

local function ScanMatches(scan)
    return scan and scan == Ui.scan and scan.root == ResolveGroupGuid()
        and scan.radius == tonumber(Trim(Ui.radiusBox:GetText()))
        and not ActiveGroup.busy
end

local function ReceiveScan(result)
    local scan = Ui.scan
    if result.status == "queued" then return end
    if not ScanMatches(scan) or scan.count then return ClearScan() end
    if result.status ~= "ok" then
        ClearScan("Поиск не выполнен. Повторите поиск.")
        return SetStatus(result.detail, "error")
    end
    -- A count alone from a legacy server cannot identify the confirmed search.
    local count, guid, radius = result.detail:match("^(%d+):(%d+):([^:]+)$")
    radius = tonumber(radius)
    if not radius or not PositiveGuid(guid) then
        return ClearScan("Поиск не подтверждён. Нажмите «Найти рядом».")
    end
    -- A late reply for another search must not consume the current request.
    if PositiveGuid(guid) ~= scan.root or math.abs(radius - scan.radius) > scan.radius * 0.000001 then return end
    scan.count = tonumber(count)
    if scan.count == 0 then return ClearScan("Нет подходящих объектов. Измените радиус.") end
    Ui.scanSummary:SetText(("Найдено объектов - %d. Сверьте список в чате."):format(scan.count))
    UpdateActionAvailability()
    SetStatus("Для добавления подтвердите список в течение минуты после поиска.", "info")
end

local function SendGroupCmd(verb, argValues, tag)
    if verb == "info" and Ui.expiredChatRoot and argValues.objectGuid == Ui.expiredChatRoot then
        Ui.expiredChatRoot = nil
    end
    local cmd = FormatGroupCmd(verb, argValues)
    if ns.PrintDebug then
        ns.PrintDebug("GobGroup -> " .. cmd)
    end
    SetStatus((VERB_LABELS[verb] or verb) .. "...", "info")
    if ns.EnqueueCommand then
        -- Fire-and-forget: structured replies arrive via Packets.On(NN_GOBGROUP).
        ns.EnqueueCommand(cmd, { tag = tag or ("gobgroup:" .. verb) })
    elseif ns.RunGmCommand then
        ns.RunGmCommand(cmd)
    else
        ns.PrintError("Нет API отправки GM-команд.")
        return false
    end
    return true
end

UpdateContextHeader = function()
    if not Ui.contextGroupText then
        return
    end

    if ActiveGroup then
        local stateParts = {}
        if ActiveGroup.busy == nil then
            stateParts[#stateParts + 1] = "задача: -"
        elseif ActiveGroup.busy then
            stateParts[#stateParts + 1] = "|cffff8040занята|r"
        else
            stateParts[#stateParts + 1] = "|cff75d98bготова|r"
        end
        if ActiveGroup.dirty == nil then
            stateParts[#stateParts + 1] = "изменения: -"
        elseif ActiveGroup.dirty then
            stateParts[#stateParts + 1] = "|cffffd25eесть изменения|r"
        else
            stateParts[#stateParts + 1] = "сохранена"
        end
        Ui.contextGroupText:SetText(string.format(
            "|cff7fe39aГруппа #%s|r  /  Объектов: %s  /  %s  /  %s",
            ActiveGroup.root,
            tostring(ActiveGroup.members and ActiveGroup.members + 1 or "-"),
            table.concat(stateParts, ", "),
            GroupDisplayName(ActiveGroup)
        ))
        if Ui.contextFrame and Ui.contextFrame.SetBackdrop then
            Ui.contextFrame:SetBackdropColor(0.06, 0.16, 0.09, 0.96)
            Ui.contextFrame:SetBackdropBorderColor(0.82, 0.66, 0.18, 0.95)
        end
    else
        Ui.contextGroupText:SetText("Выберите группу рядом или создайте новую на вкладке «Состав».")
        if Ui.contextFrame and Ui.contextFrame.SetBackdrop then
            Ui.contextFrame:SetBackdropColor(0.07, 0.09, 0.12, 0.96)
            Ui.contextFrame:SetBackdropBorderColor(0.4, 0.42, 0.46, 0.9)
        end
    end

    local object = CurrentObjectGuid and ("Объект |cffffffff#%s|r"):format(CurrentObjectGuid) or "Объект не выбран"
    local location = ActiveGroup and ("   Карта %s   Фаза %s"):format(ActiveGroup.map or "-", ActiveGroup.serverPhaseId or "-") or ""
    Ui.contextObjectText:SetText(object .. location)

    if Ui.refreshBlueprintSource then
        Ui.refreshBlueprintSource()
    end
end

function Panel.SetActiveGroup(root, metadata)
    root = PositiveGuid(root)
    if not root then
        Panel.ClearActiveGroup()
        return false
    end

    CancelChatSelection()
    metadata = type(metadata) == "table" and metadata or {}
    local previous = ActiveGroup and ActiveGroup.root == root and ActiveGroup or {}
    ActiveGroup = {
        root = root,
        name = metadata.name ~= nil and metadata.name or previous.name,
        members = metadata.members ~= nil and metadata.members
            or metadata.memberCount ~= nil and metadata.memberCount
            or previous.members,
        map = metadata.map ~= nil and metadata.map or previous.map,
        serverPhaseId = metadata.serverPhaseId ~= nil and metadata.serverPhaseId or previous.serverPhaseId,
        dirty = metadata.dirty,
        busy = metadata.busy,
    }
    if metadata.dirty == nil then ActiveGroup.dirty = previous.dirty end
    if metadata.busy == nil then ActiveGroup.busy = previous.busy end
    if Ui.scan and (not ScanMatches(Ui.scan) or previous.members ~= ActiveGroup.members
        or previous.map ~= ActiveGroup.map or previous.serverPhaseId ~= ActiveGroup.serverPhaseId) then
        ClearScan()
    end
    if Ui.groupGuidBox then
        Ui.groupGuidBox:SetText(tostring(root))
    end
    UpdateContextHeader()
    if UpdateActionAvailability then
        UpdateActionAvailability()
    end
    if Ui.updateAddPreview then
        Ui.updateAddPreview()
    end
    if Ui.groupList then
        Ui.groupList:Refresh()
    end
    if NobleNextCharDB then
        NobleNextCharDB.GobGroupActiveRoot = root
    end
    return true
end

function Panel.ClearActiveGroup()
    ActiveGroup = nil
    if Ui.scan then ClearScan() end
    if Ui.groupGuidBox then
        Ui.groupGuidBox:SetText("")
    end
    UpdateContextHeader()
    if UpdateActionAvailability then
        UpdateActionAvailability()
    end
    if Ui.updateAddPreview then
        Ui.updateAddPreview()
    end
    if Ui.groupList then
        Ui.groupList:Refresh()
    end
    if NobleNextCharDB then
        NobleNextCharDB.GobGroupActiveRoot = nil
    end
end

function Panel.SetObjectGuid(guid)
    guid = PositiveGuid(guid)
    if Ui.chatSelection and guid ~= Ui.chatSelection.root then CancelChatSelection() end
    CurrentObjectGuid = guid
    if Ui.objectGuidBox then
        Ui.objectGuidBox:SetText(guid and tostring(guid) or "")
    end
    UpdateContextHeader()
    if UpdateActionAvailability then
        UpdateActionAvailability()
    end
    return guid ~= nil
end

function Panel.RefreshActive()
    local root = ResolveGroupGuid()
    if not root then
        ns.PrintError("Сначала сделайте группу активной.")
        return false
    end
    local objectGuid = CurrentObjectGuid or root
    SendGroupCmd("info", { objectGuid = objectGuid, [1] = objectGuid }, "gobgroup:refresh-info")
    SendGroupCmd("status", { groupGuid = root, [1] = root }, "gobgroup:refresh-status")
    return true
end

function Panel.ShowTab(name)
    if Ui.showTab then
        return Ui.showTab(name)
    end
    return false
end

local function PollStatusUntilIdle(groupGuid, attempt)
    attempt = attempt or 1
    if not groupGuid or attempt > 12 then
        return
    end

    SendGroupCmd("status", { groupGuid = groupGuid, [1] = groupGuid }, "gobgroup:poll-status")
    C_Timer.After(math.min(0.4 * attempt, 2.0), function()
        local st = Packets and Packets.State and Packets.State.status
        if st and st.groupGuid == groupGuid and st.busy then
            PollStatusUntilIdle(groupGuid, attempt + 1)
            return
        end

        local objectGuid = ResolveObjectGuid() or groupGuid
        SendGroupCmd("info", { objectGuid = objectGuid, [1] = objectGuid }, "gobgroup:refresh-info")
    end)
end

local function RefreshInspector()
    local guid = ResolveObjectGuid()
    if not guid then
        SetStatus("Нажмите «Объекты рядом» или введите номер объекта.", "warning")
        return
    end
    Panel.SetObjectGuid(guid)
    SendGroupCmd("info", { objectGuid = guid, [1] = guid }, "gobgroup:info")
end

local function RefreshStatus()
    local guid = RequireActiveGroup("обновить состояние")
    if not guid then
        return
    end
    SendGroupCmd("status", { groupGuid = guid, [1] = guid }, "gobgroup:status")
end

UpdateActionAvailability = function()
    local ready = Packets and Packets.IsCapsReady and Packets.IsCapsReady()
    local member = PositiveGuid(Ui.memberGuidBox and Ui.memberGuidBox:GetText())
    for _, btn in ipairs(Ui.commandButtons) do
        local verb = btn.groupVerb
        local allowed = true
        if ready and Packets.CanVerb then
            allowed = Packets.CanVerb(verb)
        end
        local groupMissing = (GROUP_REQUIRED_VERBS[verb] or ACTIVE_CONTEXT_VERBS[verb]) and not ActiveGroup
        local memberMissing = (verb == "add" or verb == "remove") and (not member or member == ResolveGroupGuid())
        local scanMissing = verb == "addnear" and (not ScanMatches(Ui.scan) or not Ui.scan.count)
        if allowed and not groupMissing and not memberMissing and not scanMissing then
            btn:Enable()
            btn:SetAlpha(1)
            btn:Show()
            btn.disabledReason = nil
        else
            btn:Disable()
            btn:SetAlpha(0.35)
            if not allowed then
                btn.disabledReason = "Сервер не разрешил выполнение этой команды."
            elseif groupMissing then
                btn.disabledReason = "Выберите «Группы рядом» или создайте группу на вкладке «Состав»."
            elseif memberMissing then
                btn.disabledReason = member and "Корень уже входит в группу. Выберите другой объект."
                    or "Укажите номер объекта или нажмите «Выбранный»."
            elseif scanMissing then
                btn.disabledReason = "Нажмите «Найти рядом» и проверьте список объектов в чате."
            end
        end
    end
end

local function ApplyCapsToButtons()
    UpdateActionAvailability()
end

local function UpdateInspectorLabels()
    local info = Packets and Packets.State and Packets.State.info
    if not info then
        if Ui.groupLabel then
            Ui.groupLabel:SetText("Номер группы можно узнать по любому её объекту.")
        end
        if Ui.flagsLabel then
            Ui.flagsLabel:SetText("")
        end
        if Ui.memberList then
            Ui.memberList:SetRows({})
            Ui.emptyMembers:Show()
        end
        return
    end

    Panel.SetObjectGuid(info.objectGuid)
    if info.groupRoot and info.groupRoot ~= 0 then
        local map = info.object and info.object.map
        Panel.SetActiveGroup(info.groupRoot, {
            name = info.name,
            members = info.memberCount,
            map = map,
            serverPhaseId = info.object and info.object.serverPhaseId,
            dirty = info.dirty,
            busy = info.busy,
        })
        if PendingSelectionGuid == info.objectGuid then
            PendingSelectionGuid = nil
        end
    elseif PendingSelectionGuid and PendingSelectionGuid == info.objectGuid then
        Panel.ClearActiveGroup()
        PendingSelectionGuid = nil
        SetStatus("Указанный объект не входит в группу.", "warning")
    end
    RefreshDecorButtons()

    local groupText
    if not info.groupRoot or info.groupRoot == 0 then
        groupText = "Объект вне группы. На вкладке «Состав» можно создать новую группу."
    else
        groupText = string.format("Корень %s  |  Всего объектов %d  |  %s",
            info.groupRoot, (info.memberCount or 0) + 1, info.name ~= "" and info.name or "без имени")
    end
    if Ui.groupLabel then
        Ui.groupLabel:SetText(groupText)
    end
    if Ui.flagsLabel and (not info.groupRoot or info.groupRoot == 0) then
        Ui.flagsLabel:SetText("")
    elseif Ui.flagsLabel then
        Ui.flagsLabel:SetText(string.format("Изменения: %s  |  Задача: %s",
            info.dirty and "да" or "нет",
            info.busy and "да" or "нет"))
    end
    local rows = {}
    local function AddRow(m, role, isRoot)
        local selected = m.guid == info.objectGuid and "  |cffffd100выбран|r" or ""
        rows[#rows + 1] = {
            id = m.guid,
            guid = m.guid,
            entry = m.entry,
            name = string.format("%s%s  /  Шаблон #%d", role, selected, m.entry or 0),
            desc = string.format("Карта %d  /  Фаза %d  /  (%.1f %.1f %.1f)",
                m.map or 0, m.serverPhaseId or 0, m.x or 0, m.y or 0, m.z or 0),
            isRoot = isRoot,
        }
    end
    if not info.groupRoot or info.groupRoot == 0 then
        if info.object then AddRow(info.object, "Вне группы", false) end
    elseif info.object and info.object.isRoot then
        AddRow(info.object, "Корень", true)
    else
        rows[1] = { id = info.groupRoot, guid = info.groupRoot, entry = 0, name = "Корень", desc = "Главный объект группы", isRoot = true }
    end
    for _, member in ipairs(info.members or {}) do
        AddRow(member, "Объект", false)
    end
    if Ui.memberList then
        Ui.memberList:SetRows(rows)
        Ui.emptyMembers:SetShown(#rows == 0)
    end
end

local function UpdateStatusLabels()
    local st = Packets and Packets.State and Packets.State.status
    if not st or not Ui.flagsLabel then
        return
    end
    local jobLabels = {
        None = "нет",
        Queued = "в очереди",
        Calculated = "рассчитана",
        DbPending = "запись в БД",
        RuntimePending = "применение в мире",
        Completed = "завершена",
        Failed = "ошибка",
    }
    Ui.flagsLabel:SetText(string.format("Изменения: %s  |  Задача: %s  |  %s",
        st.dirty and "да" or "нет",
        st.busy and "да" or "нет",
        jobLabels[st.jobState] or (st.jobState ~= "" and st.jobState or "-")))
    if ActiveGroup and (st.groupGuid == ActiveGroup.root or st.groupGuid == 0) then
        Panel.SetActiveGroup(ActiveGroup.root, {
            dirty = st.dirty,
            busy = st.busy,
        })
    end
end

local function UpdateListRows()
    local list = Packets and Packets.State and Packets.State.list
    if not Ui.groupList then
        return
    end
    Ui.groupListMode = "list"
    Ui.groupList:SetRows((list and list.items) or {})
    if Ui.groupListHint then
        local count = list and #(list.items or {}) or 0
        Ui.groupListHint:SetText(count == 0 and "Групп не найдено. Проверьте номер карты или создайте группу на вкладке «Состав»."
            or string.format("Групп%s: %d. Нажмите строку, чтобы выбрать группу.",
                list.mapFilter and list.mapFilter ~= "all" and (" на карте " .. tostring(list.mapFilter)) or "", count))
    end
end

local function UpdateNearRows()
    local near = Packets and Packets.State and Packets.State.near
    if not Ui.groupList then
        return
    end
    Ui.groupListMode = "near"
    Ui.groupList:SetRows((near and near.items) or {})
    if Ui.groupListHint then
        Ui.groupListHint:SetText((not near or #(near.items or {}) == 0) and "Групп рядом нет. Увеличьте радиус или нажмите «Все / карта»."
            or string.format("Карта %s, радиус %.1f. Групп рядом: %d. Нажмите строку, чтобы выбрать группу.",
            near and near.map or "-",
            near and near.radius or 0,
            near and #(near.items or {}) or 0))
    end
end

local function RemoveListedRoot(snapshot, root)
    if not snapshot then return end
    for i = #snapshot.items, 1, -1 do
        if snapshot.items[i].root == root then table.remove(snapshot.items, i) end
    end
    snapshot.count = #snapshot.items
end

local function RefreshAfterRemoval(verb, detail)
    -- Both successful commands return the canonical root. The user may have
    -- selected another group or edited the filter while waiting for the reply.
    local root = PositiveGuid(detail)
    if not root then return SetStatus("Не получен номер группы. Обновите список.", "warning") end
    local state = Packets.State
    local active = ResolveGroupGuid() == root
    local allowed = ns.Access and ns.Access.Allows(2)
    local selected = CurrentObjectGuid
    local affected = selected == root
    if state.info and state.info.groupRoot == root then
        for _, member in ipairs(state.info.members) do
            if member.guid == selected then affected = true end
        end
        state.info = nil
        UpdateInspectorLabels()
    end
    if state.status and state.status.groupGuid == root then state.status = nil end
    if PendingSelectionGuid == root then
        CancelChatSelection()
        PendingSelectionGuid = nil
    end
    if active then Panel.ClearActiveGroup() end
    if affected and verb == "delete" then
        Panel.SetObjectGuid(nil)
    elseif affected and active and allowed and Packets.CanVerb("info") then
        SendGroupCmd("info", { objectGuid = selected, [1] = selected }, "gobgroup:refresh-info")
    end

    -- Drop the stale row immediately, even when requerying is no longer allowed.
    RemoveListedRoot(state.list, root)
    RemoveListedRoot(state.near, root)
    if Ui.groupListMode == "near" and state.near then
        UpdateNearRows()
        local radius = state.near.radius
        if allowed and Packets.CanVerb("near") and radius > 0 and radius <= MAX_NEAR_RADIUS then
            SendGroupCmd("near", { radius = radius, [1] = radius }, "gobgroup:refresh-near")
        end
    elseif Ui.groupListMode == "list" or verb == "delete" then
        UpdateListRows()
        local map = state.list and state.list.mapFilter or "all"
        local mapId = tonumber(map)
        if allowed and Packets.CanVerb("list") and (map == "all" or mapId) then
            SendGroupCmd("list", { mapId = mapId, [1] = mapId }, "gobgroup:refresh-list")
        end
    end
end

local function Confirm(title, text, onAccept)
    if StaticPopup_Visible and StaticPopup_Visible("NN_GOBGROUP_CONFIRM") then
        return ns.PrintError("Завершите предыдущее подтверждение.")
    end
    local targeted = title == "delete" or title == "dissolve" or title == "relocate" or title == "addnear"
    local request = { root = targeted and ResolveGroupGuid() }
    Ui.confirmation = request
    local function clear()
        if Ui.confirmation == request then Ui.confirmation = nil end
    end
    StaticPopupDialogs["NN_GOBGROUP_CONFIRM"] = {
        text = "%s",
        button1 = YES,
        button2 = NO,
        OnAccept = function()
            if Ui.confirmation ~= request then return end
            clear()
            if not ns.Access or not ns.Access.Allows(2)
                or (Ui.verbButtons[title] and Packets and Packets.CanVerb and not Packets.CanVerb(title)) then
                return ns.PrintError("Нет доступа к действию с группой.")
            end
            if targeted and (not request.root or request.root ~= ResolveGroupGuid()) then
                return ns.PrintError("Активная группа изменилась. Проверьте выбор.")
            end
            onAccept()
        end,
        OnCancel = clear,
        OnHide = clear,
        timeout = 30,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
    StaticPopup_Show("NN_GOBGROUP_CONFIRM", text)
    if title and ns.PrintDebug then
        ns.PrintDebug("Confirm: " .. title)
    end
end

local function BindVerb(btn, verb)
    -- One permission can control several entry points, e.g. nearby groups.
    btn.groupVerb = verb
    Ui.commandButtons[#Ui.commandButtons + 1] = btn
    Ui.verbButtons[verb] = btn
end

local verbTones = {
    create = "create", move = "move", turn = "move", relocate = "move",
    add = "convert", remove = "convert", addnear = "convert", capture = "convert",
    recalc = "convert", sync = "convert", delete = "danger", dissolve = "danger",
    cleanup = "danger", reload = "danger",
}

local function MakeBtn(parent, text, width, verb, onClick)
    local style = (verb == "delete" or verb == "cleanup" or verb == "dissolve") and "danger"
        or (verb == "create" or verb == "use") and "primary" or nil
    local btn = NNL.Widgets.CreateButton(parent, {text = text, width = width or 90, height = 22, style = style})
    if verb then
        if ns.SetActionTone then ns.SetActionTone(btn, verbTones[verb] or "info") end
        BindVerb(btn, verb)
        if btn.SetMotionScriptsWhileDisabled then
            btn:SetMotionScriptsWhileDisabled(true)
        end
        NNL.Widgets.SetTooltip(btn, function(self)
            if not self:IsEnabled() then return "Действие недоступно", self.disabledReason or "Проверьте активный контекст." end
            if VERB_HINTS[verb] then return text, VERB_HINTS[verb] end
        end)
    end
    btn:SetScript("OnClick", onClick)
    return btn
end

function Panel.RequestAvailability()
    SendGroupCmd("capabilities", {}, "gobgroup:caps")
end

local function InspectGroup(root)
    SendGroupCmd("info", { objectGuid = root, [1] = root }, "gobgroup:use-info")
    if not Packets or not Packets.CanVerb or Packets.CanVerb("status") then
        SendGroupCmd("status", { groupGuid = root, [1] = root }, "gobgroup:use-status")
    end
end

local function SelectGroup(root, fromChat)
    CancelChatSelection()
    Panel.ClearActiveGroup()
    Ui.groupGuidBox:SetText(tostring(root))
    PendingSelectionGuid = root
    Ui.chatSelection = fromChat and { root = root } or nil
    Panel.SetObjectGuid(root)
    SendGroupCmd("use", { groupGuid = root, [1] = root }, "gobgroup:use")
    if not fromChat then InspectGroup(root) end
    SetStatus(string.format("Проверяю группу объекта #%s...", root), "warning")
    if fromChat then
        local request = Ui.chatSelection
        C_Timer.After(10, function()
            if Ui.chatSelection ~= request then return end
            CancelChatSelection()
            SetStatus("Группа не подтверждена. Запросите сведения ещё раз.", "warning")
        end)
    end
end

function Panel.OpenForGuid(guid)
    local root = PositiveGuid(guid)
    if not root or not ns.Access or not ns.Access.Allows(2) or not ns.ShowModule then return false end
    if Packets and Packets.CanVerb and (not Packets.CanVerb("use") or not Packets.CanVerb("info")) then return false end
    -- OnShow must not enqueue the saved group's commands ahead of this click.
    Ui.openingGroup = true
    local shown = ns.ShowModule("GobGroup")
    Ui.openingGroup = nil
    if shown == false or not Panel.ShowTab("inspect") then return false end
    SelectGroup(root, true)
    return true
end

function Panel.OnShow()
    Panel.RequestAvailability()
    if not Ui.openingGroup and not ActiveGroup and NobleNextCharDB then
        local savedRoot = PositiveGuid(NobleNextCharDB.GobGroupActiveRoot)
        if savedRoot then
            PendingSelectionGuid = savedRoot
            if Ui.groupGuidBox then
                Ui.groupGuidBox:SetText(tostring(savedRoot))
            end
            Panel.SetObjectGuid(savedRoot)
            SetStatus(string.format("Проверяю сохранённую группу #%s...", savedRoot), "warning")
            SendGroupCmd("use", { groupGuid = savedRoot, [1] = savedRoot }, "gobgroup:restore-use")
            SendGroupCmd("info", { objectGuid = savedRoot, [1] = savedRoot }, "gobgroup:restore-info")
            SendGroupCmd("status", { groupGuid = savedRoot, [1] = savedRoot }, "gobgroup:restore-status")
        end
    end
    local guid = ResolveObjectGuid()
    if guid then
        Panel.SetObjectGuid(guid)
    end
    UpdateContextHeader()
    UpdateActionAvailability()
end

function Panel.Init(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetAllPoints(parent)
    f:Hide()
    Ui.root = f

    f:SetScript("OnShow", function()
        Panel.OnShow()
    end)

    local Tabs = {}
    local TabButtons = {}

    local function ShowTab(name)
        if not Tabs[name] then
            return false
        end
        for tabName, tab in pairs(Tabs) do
            tab:SetShown(tabName == name)
        end
        for _, btn in ipairs(TabButtons) do
            ns.SetNGTabSelected(btn, btn.tabName == name)
        end
        Ui.activeTab = name
        return true
    end
    Ui.showTab = ShowTab

    local function CreateTabButton(text, tabName)
        local btn = ns.CreateNGTab(f, text, tabName, function() ShowTab(tabName) end)
        if #TabButtons == 0 then
            btn:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -78)
        else
            btn:SetPoint("LEFT", TabButtons[#TabButtons], "RIGHT", 6, 0)
        end
        btn.tabName = tabName
        TabButtons[#TabButtons + 1] = btn
        return btn
    end

    local function CreateTabFrame(name)
        local tf = CreateFrame("Frame", nil, f)
        tf:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -108)
        tf:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 28)
        tf:Hide()
        Tabs[name] = tf
        return tf
    end

    Ui.contextFrame = NNL.Widgets.CreateTargetBanner(f, {height=66})
    Ui.contextFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -6)
    Ui.contextFrame:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -6)
    Ui.contextFrame:SetHeight(66)

    Ui.contextGroupText = Ui.contextFrame.Title
    Ui.contextGroupText:ClearAllPoints()
    Ui.contextGroupText:SetPoint("TOPLEFT", Ui.contextFrame, "TOPLEFT", 12, -14)
    Ui.contextGroupText:SetPoint("TOPRIGHT", Ui.contextFrame, "TOPRIGHT", -12, -14)
    Ui.contextGroupText:SetJustifyH("LEFT")

    Ui.contextObjectText = Ui.contextFrame.Subtitle
    Ui.contextObjectText:ClearAllPoints()
    Ui.contextObjectText:SetPoint("TOPLEFT", Ui.contextFrame, "TOPLEFT", 12, -40)
    Ui.contextObjectText:SetPoint("TOPRIGHT", Ui.contextFrame, "TOPRIGHT", -278, -40)
    Ui.contextObjectText:SetJustifyH("LEFT")
    Ui.contextObjectText:SetTextColor(0.75, 0.78, 0.8, 1)
    Ui.buttons.decor_object = MakeBtn(Ui.contextFrame, "Группы декора", 130, nil, function()
        OpenDecorTools(false)
    end)
    NNL.Widgets.SetTooltip(Ui.buttons.decor_object, "Группа текущего объекта", {
        "Открыть инструменты декора для объекта из инспектора.",
        "Можно выбрать любой объект группы. Сверьте его номер перед действием.",
    })
    local function FindGroups(forBlueprint)
        Ui.pendingBlueprintPick = forBlueprint
        ShowTab("service")
        local radius = tonumber(Trim(Ui.nearRadiusBox:GetText()))
        if not radius or radius <= 0 or radius > MAX_NEAR_RADIUS then
            return SetStatus(("Введите радиус больше нуля и не более %d."):format(MAX_NEAR_RADIUS), "warning")
        end
        SendGroupCmd("near", { radius = radius, [1] = radius }, forBlueprint and "gobblueprint:pick-near" or "gobgroup:near")
    end
    local groupsBtn = MakeBtn(Ui.contextFrame, "Группы рядом", 120, "near", function() FindGroups(false) end)
    groupsBtn:SetPoint("BOTTOMRIGHT", Ui.contextFrame, "BOTTOMRIGHT", -12, 6)
    Ui.buttons.decor_object:SetPoint("RIGHT", groupsBtn, "LEFT", -6, 0)
    UpdateContextHeader()

    CreateTabButton("Инспектор", "inspect")
    CreateTabButton("Состав", "members")
    CreateTabButton("Перемещение", "xform")
    CreateTabButton("Сервис", "service")
    CreateTabButton("Шаблоны", "blueprint")

    Ui.statusText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    Ui.statusText:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 8)
    Ui.statusText:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 8)
    Ui.statusText:SetJustifyH("LEFT")
    SetStatus("Выберите объект в списке «Объекты рядом» и нажмите «Показать».", "info")

    -----------------------------------------------------------------------
    -- Tab: Inspector
    -----------------------------------------------------------------------
    local inspect = CreateTabFrame("inspect")

    local inspSection = ns.CreateNGSection(inspect, "Инспектор объекта", nil, 122)
    inspSection:SetPoint("TOPLEFT", inspect, "TOPLEFT", 0, 0)
    inspSection:SetPoint("TOPRIGHT", inspect, "TOPRIGHT", 0, 0)
    inspSection:SetHeight(122)

    local function NearbyButton(section, forMember)
        local btn = MakeBtn(section, "Объекты рядом", 116, nil, function()
            local search = ns.GobObjectSearch
            if not search or not search.OpenNearby or not search.OpenNearby() then
                return SetStatus("Поиск недоступен. Введите номер объекта вручную.", "warning")
            end
            SetStatus(forMember and "Выберите объект в списке. Сверьте номер вверху и нажмите «Выбранный»."
                or "Выберите объект в списке. Сверьте номер вверху и нажмите «Показать».", "info")
        end)
        NNL.Widgets.SetTooltip(btn, "Радар объектов", "Выберите строку в списке объектов вашей фазы и закройте радар. Сверьте номер объекта вверху окна.")
        return btn
    end
    local guidLbl = ns.CreateNGLabel(inspSection, "Объект #")
    guidLbl:SetPoint("TOPLEFT", inspSection, "TOPLEFT", 12, -33)
    Ui.objectGuidBox = ns.CreateNGEditBox(inspSection, "GobGroup_ObjectGuid", 94, 22)
    Ui.objectGuidBox:SetPoint("TOPLEFT", inspSection, "TOPLEFT", 86, -28)
    Ui.objectGuidBox:SetNumeric(true)
    NNL.Widgets.SetTooltip(Ui.objectGuidBox, "Номер объекта", "GUID конкретного объекта в мире. Для выбора из списка нажмите «Объекты рядом».")
    Ui.objectGuidBox:SetScript("OnTextChanged", function(self)
        CurrentObjectGuid = PositiveGuid(self:GetText())
        UpdateContextHeader()
    end)

    local nearby = NearbyButton(inspSection, false)
    nearby:SetPoint("LEFT", Ui.objectGuidBox, "RIGHT", 6, 0)
    local fillLast = MakeBtn(inspSection, "Последний", 86, nil, function()
        if PositiveGuid(ns.LastSpawnedGoGuid) then
            Panel.SetObjectGuid(ns.LastSpawnedGoGuid)
        else
            SetStatus("Последний созданный объект не найден. Нажмите «Объекты рядом».", "warning")
        end
    end)
    fillLast:SetPoint("LEFT", nearby, "RIGHT", 6, 0)
    NNL.Widgets.SetTooltip(fillLast, "Последний объект", "Подставить номер последнего созданного объекта.")

    local fillMover = MakeBtn(inspSection, "Из редактора", 96, nil, function()
        local g = TryGobMoverGuid()
        if g then
            Panel.SetObjectGuid(g)
        else
            SetStatus("В редакторе нет выбранного объекта. Нажмите «Объекты рядом».", "warning")
        end
    end)
    fillMover:SetPoint("LEFT", fillLast, "RIGHT", 6, 0)
    NNL.Widgets.SetTooltip(fillMover, "Из редактора", "Подставить номер объекта, выбранного в разделе «Объекты».")

    local infoBtn = MakeBtn(inspSection, "Показать", 70, "info", RefreshInspector)
    infoBtn:SetPoint("LEFT", fillMover, "RIGHT", 6, 0)

    local groupGuidLbl = ns.CreateNGLabel(inspSection, "Группа #")
    groupGuidLbl:SetPoint("TOPLEFT", inspSection, "TOPLEFT", 12, -63)
    Ui.groupGuidBox = ns.CreateNGEditBox(inspSection, "GobGroup_GroupGuid", 94, 22)
    Ui.groupGuidBox:SetPoint("TOPLEFT", inspSection, "TOPLEFT", 86, -58)
    Ui.groupGuidBox:SetNumeric(true)
    NNL.Widgets.SetTooltip(Ui.groupGuidBox, "Номер группы", VERB_HINTS.use)

    local activateBtn = MakeBtn(inspSection, "Сделать активной", 130, "use", function()
        local root = ResolveTypedGroupGuid()
        if not root then
            SetStatus("Введите номер любого объекта группы или нажмите «Группы рядом».", "warning")
            return
        end
        SelectGroup(root)
    end)
    activateBtn:SetPoint("LEFT", Ui.groupGuidBox, "RIGHT", 8, 0)

    local statusBtn = MakeBtn(inspSection, "Состояние", 90, "status", RefreshStatus)
    statusBtn:SetPoint("LEFT", activateBtn, "RIGHT", 6, 0)

    local checkBtn = MakeBtn(inspSection, "Проверить", 90, "check", function()
        local g = RequireActiveGroup("проверить группу")
        if not g then return end
        SendGroupCmd("check", { groupGuid = g, [1] = g })
    end)
    checkBtn:SetPoint("LEFT", statusBtn, "RIGHT", 6, 0)

    Ui.groupLabel = inspSection:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    Ui.groupLabel:SetPoint("TOPLEFT", inspSection, "TOPLEFT", 12, -88)
    Ui.groupLabel:SetPoint("TOPRIGHT", inspSection, "TOPRIGHT", -12, -88)
    Ui.groupLabel:SetWordWrap(false)
    Ui.groupLabel:SetJustifyH("LEFT")
    Ui.groupLabel:SetText("Номер группы можно узнать по любому её объекту.")

    Ui.flagsLabel = inspSection:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    Ui.flagsLabel:SetPoint("TOPLEFT", inspSection, "TOPLEFT", 12, -104)
    Ui.flagsLabel:SetPoint("TOPRIGHT", inspSection, "TOPRIGHT", -12, -104)
    Ui.flagsLabel:SetJustifyH("LEFT")
    Ui.flagsLabel:SetTextColor(0.75, 0.75, 0.75, 1)
    Ui.flagsLabel:SetText("")

    local memSection = ns.CreateNGSection(inspect, "Состав группы")
    memSection:SetPoint("TOPLEFT", inspSection, "BOTTOMLEFT", 0, -8)
    memSection:SetPoint("BOTTOMRIGHT", inspect, "BOTTOMRIGHT", 0, 0)

    Ui.emptyMembers = memSection:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    Ui.emptyMembers:SetPoint("TOPLEFT", memSection, "TOPLEFT", 12, -36)
    Ui.emptyMembers:SetPoint("TOPRIGHT", memSection, "TOPRIGHT", -12, -36)
    Ui.emptyMembers:SetJustifyH("LEFT")
    Ui.emptyMembers:SetText("Нажмите «Группы рядом» и выберите строку или укажите объект и нажмите «Показать».")

    local scroll = NNL.Scroll.CreateFrame(memSection)
    scroll:SetPoint("TOPLEFT", memSection, "TOPLEFT", 8, -28)
    scroll:SetPoint("BOTTOMRIGHT", memSection, "BOTTOMRIGHT", -28, 8)
    local scrollChild = CreateFrame("Frame", nil, scroll)
    scrollChild:SetWidth(560)
    scrollChild:SetHeight(24)
    scroll:SetScrollChild(scrollChild)

    Ui.memberList = ns.VirtualList.Create(scrollChild, {
        width = 550,
        visibleCount = 8,
        rowHeight = 22,
        scrollFrame = scroll,
        onClick = function(row)
            if row and row.guid then
                Panel.SetObjectGuid(row.guid)
                if not row.isRoot and Ui.memberGuidBox then
                    Ui.memberGuidBox:SetText(tostring(row.guid))
                    UpdateActionAvailability()
                end
            end
        end,
        renderRow = function(btn, row)
            local fs = btn.fs or btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            btn.fs = fs
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", btn, "LEFT", 6, 0)
            fs:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
            fs:SetJustifyH("LEFT")
            fs:SetWordWrap(false)
            fs:SetText(string.format("#%s  %s  %s", row.guid or row.id or 0, row.name or "", row.desc or ""))
        end,
    })

    -----------------------------------------------------------------------
    -- Tab: Members / create
    -----------------------------------------------------------------------
    local members = CreateTabFrame("members")

    local createSec = ns.CreateNGSection(members, "Группа и шаблон", nil, 78)
    createSec:SetPoint("TOPLEFT", members, "TOPLEFT", 0, 0)
    createSec:SetPoint("TOPRIGHT", members, "TOPRIGHT", 0, 0)

    local nameLbl = ns.CreateNGLabel(createSec, "Имя:")
    nameLbl:SetPoint("TOPLEFT", createSec, "TOPLEFT", 12, -33)
    Ui.nameBox = ns.CreateNGEditBox(createSec, "GobGroup_Name", 132, 22)
    Ui.nameBox:SetPoint("TOPLEFT", createSec, "TOPLEFT", 54, -28)

    local createBtn = MakeBtn(createSec, "Создать", 80, "create", function()
        local g = ResolveObjectGuid()
        if not g then
            SetStatus("Выберите главный объект через «Объекты рядом» или в инспекторе.", "warning")
            return
        end
        local name = Trim(Ui.nameBox:GetText())
        local args = { rootGuid = g, [1] = g }
        if name ~= "" then
            args.name = name
            args[2] = name
        end
        if SendGroupCmd("create", args) then
            PendingCreate = { root = g, name = name }
            SetStatus(string.format("Создаётся группа с корнем #%s...", g), "info")
        end
    end)
    createBtn:SetPoint("LEFT", Ui.nameBox, "RIGHT", 10, 0)

    local targetBtn = MakeBtn(createSec, "Выбрать корень", 116, "target", function()
        local g = RequireActiveGroup("выбрать корень")
        if not g then return end
        SendGroupCmd("target", { groupGuid = g, [1] = g })
    end)
    targetBtn:SetPoint("LEFT", createBtn, "RIGHT", 6, 0)

    local hint = createSec:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hint:SetPoint("TOPLEFT", createSec, "TOPLEFT", 12, -57)
    hint:SetPoint("TOPRIGHT", createSec, "TOPRIGHT", -12, -57)
    hint:SetJustifyH("LEFT")
    hint:SetTextColor(0.65, 0.65, 0.65, 1)
    hint:SetText("Выбранный объект станет корнем новой группы. Имя можно оставить пустым.")

    local editSec = ns.CreateNGSection(members, "Один объект", nil, 108)
    editSec:SetPoint("TOPLEFT", createSec, "BOTTOMLEFT", 0, -8)
    editSec:SetPoint("TOPRIGHT", createSec, "BOTTOMRIGHT", 0, -8)

    local memLbl = ns.CreateNGLabel(editSec, "Объект #")
    memLbl:SetPoint("TOPLEFT", editSec, "TOPLEFT", 12, -33)
    Ui.memberGuidBox = ns.CreateNGEditBox(editSec, "GobGroup_MemberGuid", 94, 22)
    Ui.memberGuidBox:SetPoint("TOPLEFT", editSec, "TOPLEFT", 86, -28)
    Ui.memberGuidBox:SetNumeric(true)

    local nearbyMember = NearbyButton(editSec, true)
    nearbyMember:SetPoint("LEFT", Ui.memberGuidBox, "RIGHT", 6, 0)
    local currentMemberBtn = MakeBtn(editSec, "Выбранный", 100, nil, function()
        local guid = ResolveObjectGuid()
        if not guid then
            SetStatus("Нажмите «Объекты рядом» и выберите строку.", "warning")
            return
        end
        Ui.memberGuidBox:SetText(tostring(guid))
        Panel.SetObjectGuid(guid)
        UpdateActionAvailability()
    end)
    currentMemberBtn:SetPoint("LEFT", nearbyMember, "RIGHT", 6, 0)
    NNL.Widgets.SetTooltip(currentMemberBtn, "Выбранный объект", "Скопировать номер объекта из верхней строки. Состав группы пока не изменится.")

    local lastMemberBtn = MakeBtn(editSec, "Последний", 90, nil, function()
        local guid = PositiveGuid(ns.LastSpawnedGoGuid)
        if not guid then
            SetStatus("Последний созданный объект не найден. Нажмите «Объекты рядом».", "warning")
            return
        end
        Ui.memberGuidBox:SetText(tostring(guid))
        Panel.SetObjectGuid(guid)
        UpdateActionAvailability()
    end)
    lastMemberBtn:SetPoint("LEFT", currentMemberBtn, "RIGHT", 6, 0)
    NNL.Widgets.SetTooltip(lastMemberBtn, "Последний объект", "Подставить номер последнего созданного объекта.")

    local addBtn = MakeBtn(editSec, "Добавить", 80, "add", function()
        local group = RequireActiveGroup("добавить объект")
        local member = PositiveGuid(Ui.memberGuidBox:GetText())
        if not group or not member or member == 0 then
            ns.PrintError("Выберите группу и укажите номер объекта.")
            return
        end
        SendGroupCmd("add", { groupGuid = group, memberGuid = member, [1] = group, [2] = member })
    end)
    addBtn:SetPoint("TOPLEFT", editSec, "TOPLEFT", 12, -56)
    Ui.addButton = addBtn

    local removeBtn = MakeBtn(editSec, "Убрать", 80, "remove", function()
        local group = RequireActiveGroup("убрать объект")
        local member = PositiveGuid(Ui.memberGuidBox:GetText())
        if not group or not member or member == 0 then
            ns.PrintError("Выберите группу и укажите номер объекта.")
            return
        end
        if member == group then
            return ns.PrintError("Корень нельзя убрать из группы. «Распустить» на вкладке «Сервис» сохранит все объекты в мире.")
        end
        SendGroupCmd("remove", { groupGuid = group, memberGuid = member, [1] = group, [2] = member })
    end)
    removeBtn:SetPoint("LEFT", addBtn, "RIGHT", 6, 0)

    local saveAsTplBtn = MakeBtn(createSec, "Сохранить как шаблон...", 166, nil, function()
        Panel.ShowTab("blueprint")
        if Ui.blueprintNameBox then
            Ui.blueprintNameBox:SetFocus()
        end
        SetStatus("Введите имя шаблона и нажмите «Сохранить группу как шаблон».", "info")
    end)
    saveAsTplBtn:SetPoint("LEFT", targetBtn, "RIGHT", 6, 0)
    NNL.Widgets.SetTooltip(saveAsTplBtn, "Открыть шаблоны", "Сохраните до 128 объектов активной группы вместе с корнем на вкладке «Шаблоны».")
    Ui.buttons.blueprint_bridge = saveAsTplBtn

    Ui.addPreview = editSec:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    Ui.addPreview:SetPoint("TOPLEFT", editSec, "TOPLEFT", 12, -85)
    Ui.addPreview:SetPoint("TOPRIGHT", editSec, "TOPRIGHT", -12, -85)
    Ui.addPreview:SetWordWrap(false)
    Ui.addPreview:SetJustifyH("LEFT")
    Ui.addPreview:SetTextColor(0.82, 0.75, 0.5, 1)

    local function UpdateAddPreview()
        local member = PositiveGuid(Ui.memberGuidBox:GetText())
        if not ActiveGroup then
            Ui.addPreview:SetText("Нажмите «Группы рядом» для выбора группы или создайте новую.")
        elseif not member then
            Ui.addPreview:SetText("Нажмите «Объекты рядом», выберите строку, затем нажмите «Выбранный» и «Добавить».")
        elseif member == ActiveGroup.root then
            Ui.addPreview:SetText("Это корень активной группы. Для изменения состава выберите другой объект.")
        else
            Ui.addPreview:SetText(string.format(
                "Объект #%s   /   Группа #%s (%s)",
                member, ActiveGroup.root, GroupDisplayName(ActiveGroup)
            ))
        end
        UpdateActionAvailability()
    end
    Ui.updateAddPreview = UpdateAddPreview
    Ui.memberGuidBox:SetScript("OnTextChanged", UpdateAddPreview)

    local scanSec = ns.CreateNGSection(members, "Несколько объектов вокруг корня", nil, 108)
    scanSec:SetPoint("TOPLEFT", editSec, "BOTTOMLEFT", 0, -8)
    scanSec:SetPoint("TOPRIGHT", editSec, "BOTTOMRIGHT", 0, -8)
    local radLbl = ns.CreateNGLabel(scanSec, "Радиус:")
    radLbl:SetPoint("TOPLEFT", scanSec, "TOPLEFT", 12, -33)
    Ui.radiusBox = ns.CreateNGEditBox(scanSec, "GobGroup_Radius", 60, 22)
    Ui.radiusBox:SetPoint("TOPLEFT", scanSec, "TOPLEFT", 86, -28)
    Ui.radiusBox:SetText("10")
    Ui.radiusBox:SetScript("OnTextChanged", function() ClearScan() end)
    members:SetScript("OnHide", function() ClearScan() end)

    local scanBtn = MakeBtn(scanSec, "Найти рядом", 105, "scan", function()
        local group = RequireActiveGroup("найти рядом")
        local radius = tonumber(Trim(Ui.radiusBox:GetText()))
        if not group or not radius or radius <= 0 or radius > MAX_SCAN_RADIUS then
            ns.PrintError(string.format("Нужны активная группа и радиус в диапазоне (0, %d].", MAX_SCAN_RADIUS))
            return
        end
        if ActiveGroup.busy then return ns.PrintError("Дождитесь завершения операции с группой.") end
        local scan = { root = group, radius = radius }
        Ui.scan = scan
        UpdateActionAvailability()
        Ui.scanSummary:SetText("Ожидаем список от сервера...")
        if not SendGroupCmd("scan", { groupGuid = group, radius = radius, [1] = group, [2] = radius }) then
            return ClearScan("Запрос не отправлен. Повторите поиск.")
        end
        C_Timer.After(SCAN_LIFETIME, function()
            if Ui.scan == scan then ClearScan("Время истекло. Нажмите «Найти рядом» ещё раз.") end
        end)
    end)
    scanBtn:SetPoint("LEFT", Ui.radiusBox, "RIGHT", 8, 0)

    local addNearBtn = MakeBtn(scanSec, "Добавить рядом", 120, "addnear", function()
        local scan = Ui.scan
        if not ScanMatches(scan) or not scan.count then
            return ns.PrintError("Нажмите «Найти рядом» и проверьте список объектов в чате.")
        end
        Confirm("addnear",
            ("Добавить в группу %s объекты из списка в чате?\nКоличество - %d, радиус от корня - %s.\nДля повторного добавления потребуется новый поиск."):format(
                scan.root, scan.count, tostring(scan.radius)),
            function()
                if not ScanMatches(scan) then return ns.PrintError("Список устарел. Повторите поиск.") end
                local group, radius = scan.root, scan.radius
                ClearScan("Для следующего добавления повторите поиск.")
                SendGroupCmd("addnear", {
                    groupGuid = group, radius = radius, confirm = "confirm",
                    [1] = group, [2] = radius, [3] = "confirm",
                })
            end)
    end)
    addNearBtn:SetPoint("LEFT", scanBtn, "RIGHT", 6, 0)

    local captureBtn = MakeBtn(editSec, "Сохранить позицию выбранного", 228, "capture", function()
        local group = RequireActiveGroup("сохранить позицию")
        local g = ResolveObjectGuid()
        if not group or not g then
            ns.PrintError("Выберите активную группу и текущий объект.")
            return
        end
        SendGroupCmd("capture", { guid = g, [1] = g })
    end)
    captureBtn:SetPoint("LEFT", removeBtn, "RIGHT", 6, 0)
    Ui.scanSummary = scanSec:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    Ui.scanSummary:SetPoint("TOPLEFT", scanSec, "TOPLEFT", 12, -58)
    Ui.scanSummary:SetPoint("TOPRIGHT", scanSec, "TOPRIGHT", -12, -58)
    Ui.scanSummary:SetJustifyH("LEFT")
    Ui.scanSummary:SetText("Задайте радиус поиска и нажмите «Найти рядом».")

    local scanHelp = scanSec:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    scanHelp:SetPoint("TOPLEFT", scanSec, "TOPLEFT", 12, -78)
    scanHelp:SetPoint("TOPRIGHT", scanSec, "TOPRIGHT", -12, -78)
    scanHelp:SetJustifyH("LEFT")
    scanHelp:SetTextColor(0.7, 0.72, 0.75, 1)
    scanHelp:SetText("Сверьте список в чате и подтвердите «Добавить рядом» в течение минуты после поиска.")
    UpdateAddPreview()

    -----------------------------------------------------------------------
    -- Tab: Transform
    -----------------------------------------------------------------------
    local xform = CreateTabFrame("xform")

    local syncSec = ns.CreateNGSection(xform, "Относительные позиции", nil, 70)
    syncSec:SetPoint("TOPLEFT", xform, "TOPLEFT", 0, 0)
    syncSec:SetPoint("TOPRIGHT", xform, "TOPRIGHT", 0, 0)
    syncSec:SetHeight(70)

    local recalcBtn = MakeBtn(syncSec, "Пересчитать", 110, "recalc", function()
        local g = RequireActiveGroup("пересчитать относительные позиции")
        if not g then return end
        SendGroupCmd("recalc", { groupGuid = g, [1] = g })
    end)
    recalcBtn:SetPoint("TOPLEFT", syncSec, "TOPLEFT", 12, -30)

    local syncBtn = MakeBtn(syncSec, "Синхронизировать", 150, "sync", function()
        local g = RequireActiveGroup("синхронизировать группу")
        if not g then return end
        SendGroupCmd("sync", { groupGuid = g, [1] = g })
    end)
    syncBtn:SetPoint("LEFT", recalcBtn, "RIGHT", 6, 0)

    local moveSec = ns.CreateNGSection(xform, "Перемещение и поворот")
    moveSec:SetPoint("TOPLEFT", syncSec, "BOTTOMLEFT", 0, -8)
    moveSec:SetPoint("BOTTOMRIGHT", xform, "BOTTOMRIGHT", 0, 0)

    local function coordBox(parent, name, label, x, y, w, default)
        local lbl = ns.CreateNGLabel(parent, label)
        lbl:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
        local box = ns.CreateNGEditBox(parent, name, w or 70, 22)
        box:SetPoint("LEFT", lbl, "RIGHT", 6, 0)
        if default then
            box:SetText(default)
        end
        return box
    end

    Ui.xBox = coordBox(moveSec, "GobGroup_X", "X:", 12, -30, 70)
    Ui.yBox = coordBox(moveSec, "GobGroup_Y", "Y:", 140, -30, 70)
    Ui.zBox = coordBox(moveSec, "GobGroup_Z", "Z:", 268, -30, 70)
    Ui.oBox = coordBox(moveSec, "GobGroup_O", "O:", 396, -30, 70)
    Ui.mapBox = coordBox(moveSec, "GobGroup_Map", "Карта:", 12, -66, 70)

    local moveBtn = MakeBtn(moveSec, "Переместить", 110, "move", function()
        local g = RequireActiveGroup("переместить группу")
        if not g then return end
        local xText, yText, zText = Trim(Ui.xBox:GetText()), Trim(Ui.yBox:GetText()), Trim(Ui.zBox:GetText())
        if xText ~= "" or yText ~= "" or zText ~= "" then
            local x, y, z = tonumber(xText), tonumber(yText), tonumber(zText)
            if not x or not y or not z then
                ns.PrintError("Для перемещения заполните все координаты X, Y, Z числами.")
                return
            end
            SendGroupCmd("move", {
                groupGuid = g, x = x, y = y, z = z,
                [1] = g, [2] = x, [3] = y, [4] = z,
            })
        else
            SendGroupCmd("move", { groupGuid = g, [1] = g })
        end
    end)
    moveBtn:SetPoint("TOPLEFT", moveSec, "TOPLEFT", 12, -110)

    local turnBtn = MakeBtn(moveSec, "Повернуть", 100, "turn", function()
        local g = RequireActiveGroup("повернуть группу")
        if not g then return end
        local oText = Trim(Ui.oBox:GetText())
        if oText ~= "" then
            local o = tonumber(oText)
            if not o then
                ns.PrintError("Ориентация должна быть числом.")
                return
            end
            SendGroupCmd("turn", { groupGuid = g, orientation = o, [1] = g, [2] = o })
        else
            SendGroupCmd("turn", { groupGuid = g, [1] = g })
        end
    end)
    turnBtn:SetPoint("LEFT", moveBtn, "RIGHT", 6, 0)

    local relocBtn = MakeBtn(moveSec, "На другую карту", 140, "relocate", function()
        local g = RequireActiveGroup("перенести группу")
        local mapId = tonumber(Trim(Ui.mapBox:GetText()))
        local x = tonumber(Trim(Ui.xBox:GetText()))
        local y = tonumber(Trim(Ui.yBox:GetText()))
        local z = tonumber(Trim(Ui.zBox:GetText()))
        local o = tonumber(Trim(Ui.oBox:GetText()))
        if not g or not mapId or not x or not y or not z or not o then
            ns.PrintError("Выберите группу и укажите номер карты, X, Y, Z и направление O.")
            return
        end
        Confirm("relocate",
            string.format("Перенести группу %s на карту %d (%.2f %.2f %.2f o=%.2f)?\nТребуется подтверждение.",
                g, mapId, x, y, z, o),
            function()
                SendGroupCmd("relocate", {
                    groupGuid = g, mapId = mapId, x = x, y = y, z = z, o = o, confirm = "confirm",
                    [1] = g, [2] = mapId, [3] = x, [4] = y, [5] = z, [6] = o, [7] = "confirm",
                })
            end)
    end)
    relocBtn:SetPoint("LEFT", turnBtn, "RIGHT", 6, 0)

    local helpX = moveSec:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    helpX:SetPoint("TOPLEFT", moveSec, "TOPLEFT", 12, -150)
    helpX:SetPoint("TOPRIGHT", moveSec, "TOPRIGHT", -12, -150)
    helpX:SetJustifyH("LEFT")
    helpX:SetTextColor(0.65, 0.65, 0.65, 1)
    helpX:SetText("Без координат используются позиция и ориентация игрока. Перенос на другую карту требует подтверждения.")

    -----------------------------------------------------------------------
    -- Tab: Service
    -----------------------------------------------------------------------
    local service = CreateTabFrame("service")

    local listSec = ns.CreateNGSection(service, "Выбор группы")
    listSec:SetPoint("TOPLEFT", service, "TOPLEFT", 0, 0)
    listSec:SetPoint("BOTTOMRIGHT", service, "BOTTOMRIGHT", 0, 128)

    local nearRadiusLbl = ns.CreateNGLabel(listSec, "Радиус:")
    nearRadiusLbl:SetPoint("TOPLEFT", listSec, "TOPLEFT", 12, -33)
    Ui.nearRadiusBox = ns.CreateNGEditBox(listSec, "GobGroup_NearRadius", 52, 22)
    Ui.nearRadiusBox:SetPoint("TOPLEFT", listSec, "TOPLEFT", 74, -28)
    Ui.nearRadiusBox:SetText("50")

    local nearBtn = MakeBtn(listSec, "Найти рядом", 100, "near", function() FindGroups(Ui.pendingBlueprintPick) end)
    nearBtn:SetPoint("LEFT", Ui.nearRadiusBox, "RIGHT", 6, 0)

    local mapFilterLbl = ns.CreateNGLabel(listSec, "Карта:")
    mapFilterLbl:SetPoint("LEFT", nearBtn, "RIGHT", 12, 0)
    Ui.listMapBox = ns.CreateNGEditBox(listSec, "GobGroup_ListMap", 52, 22)
    Ui.listMapBox:SetPoint("TOPLEFT", listSec, "TOPLEFT", 300, -28)
    Ui.listMapBox:SetNumeric(true)

    local listBtn = MakeBtn(listSec, "Все / карта", 95, "list", function()
        local mapId = Trim(Ui.listMapBox:GetText())
        if mapId ~= "" then
            local numericMapId = tonumber(mapId)
            if not numericMapId then
                ns.PrintError("Фильтр карты должен быть числом.")
                return
            end
            SendGroupCmd("list", { mapId = numericMapId, [1] = numericMapId })
        else
            SendGroupCmd("list", {})
        end
    end)
    listBtn:SetPoint("LEFT", Ui.listMapBox, "RIGHT", 6, 0)

    local toTplBtn = MakeBtn(listSec, "В шаблон...", 100, nil, function()
        if not RequireActiveGroup("сохранить как шаблон") then
            return
        end
        Ui.pendingBlueprintPick = nil
        Panel.ShowTab("blueprint")
        if Ui.blueprintNameBox then
            Ui.blueprintNameBox:SetFocus()
        end
        if Ui.refreshBlueprintSource then
            Ui.refreshBlueprintSource()
        end
        SetStatus("Активная группа - источник. Введите имя и сохраните / перезапишите шаблон.", "info")
    end)
    toTplBtn:SetPoint("LEFT", listBtn, "RIGHT", 6, 0)
    Ui.buttons.service_to_blueprint = toTplBtn

    Ui.groupListHint = listSec:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    Ui.groupListHint:SetPoint("TOPLEFT", listSec, "TOPLEFT", 12, -55)
    Ui.groupListHint:SetPoint("TOPRIGHT", listSec, "TOPRIGHT", -12, -55)
    Ui.groupListHint:SetJustifyH("LEFT")
    Ui.groupListHint:SetTextColor(0.7, 0.72, 0.75, 1)
    Ui.groupListHint:SetText("Нажмите «Найти рядом» или «Все / карта», затем выберите строку в списке.")

    local listScroll = NNL.Scroll.CreateFrame(listSec)
    listScroll:SetPoint("TOPLEFT", listSec, "TOPLEFT", 8, -76)
    listScroll:SetPoint("BOTTOMRIGHT", listSec, "BOTTOMRIGHT", -28, 8)
    local listChild = CreateFrame("Frame", nil, listScroll)
    listChild:SetWidth(560)
    listChild:SetHeight(24)
    listScroll:SetScrollChild(listChild)

    Ui.groupList = ns.VirtualList.Create(listChild, {
        width = 550,
        visibleCount = 6,
        rowHeight = 22,
        scrollFrame = listScroll,
        onClick = function(row)
            if row and row.root then
                Panel.SetActiveGroup(row.root, {
                    name = row.name,
                    members = row.members,
                    map = row.map,
                    serverPhaseId = row.serverPhaseId,
                })
                Panel.SetObjectGuid(row.root)
                SendGroupCmd("use", { groupGuid = row.root, [1] = row.root }, "gobgroup:list-use")
                SendGroupCmd("info", { objectGuid = row.root, [1] = row.root }, "gobgroup:list-info")
                SendGroupCmd("status", { groupGuid = row.root, [1] = row.root }, "gobgroup:list-status")
                if Ui.pendingBlueprintPick then
                    Ui.pendingBlueprintPick = nil
                    Panel.ShowTab("blueprint")
                    SetStatus(string.format(
                        "Группа #%s выбрана. Введите имя шаблона или выберите существующий для замены.",
                        row.root
                    ), "info")
                else
                    Panel.ShowTab("inspect")
                    SetStatus(string.format("Выбрана группа #%s.", row.root), "info")
                end
            end
        end,
        renderRow = function(btn, row)
            local fs = btn.fs or btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            btn.fs = fs
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", btn, "LEFT", 6, 0)
            fs:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
            fs:SetJustifyH("LEFT")
            local selected = ActiveGroup and ActiveGroup.root == row.root
            if btn.SetBackdropColor then
                btn:SetBackdropColor(
                    selected and 0.22 or 0.08,
                    selected and 0.17 or 0.08,
                    selected and 0.04 or 0.08,
                    0.92)
            end
            if row.distance then
                fs:SetText(string.format("Корень %s  %s  | %.1f ярд  | Фаза %d  | Всего %d  | (%.1f %.1f %.1f)",
                    row.root or 0, row.name ~= "" and row.name or "без имени",
                    row.distance or 0, row.serverPhaseId or 0, (row.members or 0) + 1, row.x or 0, row.y or 0, row.z or 0))
            else
                fs:SetText(string.format("Корень %s  %s  | Всего %d  | Карта %d | Фаза %d",
                    row.root or 0, row.name ~= "" and row.name or "без имени",
                    (row.members or 0) + 1, row.map or 0, row.serverPhaseId or 0))
            end
        end,
    })
    local danger = ns.CreateNGSection(service, "Опасные операции", nil, 120)
    danger:SetPoint("BOTTOMLEFT", service, "BOTTOMLEFT", 0, 0)
    danger:SetPoint("BOTTOMRIGHT", service, "BOTTOMRIGHT", 0, 0)
    danger:SetHeight(120)

    local dissolveBtn = MakeBtn(danger, "Распустить", 110, "dissolve", function()
        local g = RequireActiveGroup("распустить группу")
        if not g then return end
        Confirm("dissolve",
            string.format("Распустить группу %s?\nУдалятся связи между объектами. Все объекты останутся в мире.", g),
            function()
                SendGroupCmd("dissolve", { groupGuid = g, [1] = g })
            end)
    end)
    dissolveBtn:SetPoint("TOPLEFT", danger, "TOPLEFT", 12, -32)

    local cleanupBtn = MakeBtn(danger, "Проверить связи", 160, "cleanup", function()
        if Ui.cleanupCheck then return end
        local check = {}
        Ui.cleanupCheck = check
        SendGroupCmd("cleanup", {})
        C_Timer.After(30, function()
            if Ui.cleanupCheck ~= check then return end
            Ui.cleanupCheck = nil
            SetStatus("Нет отчёта о связях. Очистка не запрошена.", "warning")
        end)
    end)
    cleanupBtn:SetPoint("LEFT", dissolveBtn, "RIGHT", 8, 0)

    local deleteBtn = MakeBtn(danger, "Удалить всю группу", 160, "delete", function()
        local g = RequireActiveGroup("удалить всю группу")
        if not g then return end
        Confirm("delete",
            string.format("Удалить из мира группу %s вместе с корнем и всеми объектами?\nЭто необратимо. Чтобы оставить объекты в мире, выберите «Распустить».", g),
            function()
                SendGroupCmd("delete", {
                    groupGuid = g, fullForce = "full-force",
                    [1] = g, [2] = "full-force",
                })
            end)
    end)
    deleteBtn:SetPoint("LEFT", cleanupBtn, "RIGHT", 8, 0)

    local reloadBtn = MakeBtn(danger, "Обновить кеш", 108, "reload", function()
        Confirm("reload", "Перечитать группы на всех картах из базы данных?\nДля обычного обновления списка выберите «Все / карта».",
            function() SendGroupCmd("reload", {}) end)
    end)
    reloadBtn:SetPoint("LEFT", deleteBtn, "RIGHT", 8, 0)

    local dangerHint = danger:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    dangerHint:SetPoint("TOPLEFT", danger, "TOPLEFT", 12, -70)
    dangerHint:SetPoint("TOPRIGHT", danger, "TOPRIGHT", -12, -70)
    dangerHint:SetJustifyH("LEFT")
    dangerHint:SetTextColor(1, 0.5, 0.4, 1)
    dangerHint:SetText("«Распустить» оставит объекты в мире. Проверка связей охватывает все карты. Очистка требует отдельного подтверждения.")

    -----------------------------------------------------------------------
    -- Tab: Шаблоны (Blueprint library - snapshot of active GobGroup)
    -----------------------------------------------------------------------
    local blueprint = CreateTabFrame("blueprint")

    local srcSec = ns.CreateNGSection(blueprint, "Источник для снимка", nil, 92)
    srcSec:SetPoint("TOPLEFT", blueprint, "TOPLEFT", 0, 0)
    srcSec:SetPoint("TOPRIGHT", blueprint, "TOPRIGHT", 0, 0)
    srcSec:SetHeight(92)

    Ui.blueprintSourceText = srcSec:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    Ui.blueprintSourceText:SetPoint("TOPLEFT", srcSec, "TOPLEFT", 12, -28)
    Ui.blueprintSourceText:SetPoint("TOPRIGHT", srcSec, "TOPRIGHT", -12, -28)
    Ui.blueprintSourceText:SetJustifyH("LEFT")

    Ui.blueprintHint = srcSec:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    Ui.blueprintHint:SetPoint("TOPLEFT", srcSec, "TOPLEFT", 12, -48)
    Ui.blueprintHint:SetPoint("TOPRIGHT", srcSec, "TOPRIGHT", -12, -48)
    Ui.blueprintHint:SetJustifyH("LEFT")
    Ui.blueprintHint:SetTextColor(0.7, 0.72, 0.75, 1)
    Ui.blueprintHint:SetText("До 128 физических объектов вместе с корнем. Виртуальный центр места не занимает.")

    local pickGroupBtn = MakeBtn(srcSec, "Выбрать группу...", 140, "list", function()
        Ui.pendingBlueprintPick = true
        Panel.ShowTab("service")
        SetStatus("Выберите строку в списке групп. Вкладка «Шаблоны» откроется автоматически.", "info")
    end)
    pickGroupBtn:SetPoint("TOPLEFT", srcSec, "TOPLEFT", 12, -66)
    Ui.buttons.blueprint_pick_group = pickGroupBtn

    local pickNearBtn = MakeBtn(srcSec, "Найти рядом", 110, "near", function() FindGroups(true) end)
    pickNearBtn:SetPoint("LEFT", pickGroupBtn, "RIGHT", 8, 0)
    Ui.buttons.blueprint_pick_near = pickNearBtn

    Ui.buttons.decor_blueprint = MakeBtn(srcSec, "Шаблон декора", 130, nil, function()
        OpenDecorTools(true)
    end)
    Ui.buttons.decor_blueprint:SetPoint("LEFT", pickNearBtn, "RIGHT", 8, 0)
    NNL.Widgets.SetTooltip(Ui.buttons.decor_blueprint, "Группы и шаблоны декора", {
        "Открыть инструменты для активной группы объектов после сохранения изменений.",
        "Для вложенных связей и цветов используйте шаблон декора с ключом D.",
        "Список шаблонов декора и проверка запаса доступны через /nngroup.",
    })

    local function ActiveGroupGoCount()
        local members = ActiveGroup and tonumber(ActiveGroup.members)
        return members and members + 1
    end

    Ui.refreshBlueprintSource = function()
        if not Ui.blueprintSourceText then
            return
        end
        if ActiveGroup and ActiveGroup.root then
            local n = ActiveGroupGoCount()
            Ui.blueprintSourceText:SetText(string.format(
                "|cff7fe39aИсточник|r  %s «%s»  |  %s",
                ActiveGroup.root, GroupDisplayName(ActiveGroup),
                not n and "Проверьте состав в инспекторе" or n > MAX_BLUEPRINT_OBJECTS and
                    ("|cffff6b6b%d / 128 - превышен лимит|r"):format(n) or ("%d / 128"):format(n)
            ))
        else
            Ui.blueprintSourceText:SetText("Чтобы сохранить новый шаблон, выберите группу.")
        end
        if Ui.refreshBlueprintActions then
            Ui.refreshBlueprintActions()
        end
    end

    local saveSec = ns.CreateNGSection(blueprint, "Создать / перезаписать шаблон", nil, 54)
    saveSec:SetPoint("TOPLEFT", srcSec, "BOTTOMLEFT", 0, -8)
    saveSec:SetPoint("TOPRIGHT", srcSec, "BOTTOMRIGHT", 0, -8)
    saveSec:SetHeight(54)

    local bpNameLbl = ns.CreateNGLabel(saveSec, "Имя:")
    bpNameLbl:SetPoint("TOPLEFT", saveSec, "TOPLEFT", 12, -30)
    Ui.blueprintNameBox = ns.CreateNGEditBox(saveSec, "GobGroup_BlueprintName", 132, 22)
    Ui.blueprintNameBox:SetPoint("LEFT", bpNameLbl, "RIGHT", 8, 0)
    Ui.blueprintNameBox:SetScript("OnTextChanged", function(_, userInput)
        if userInput and Ui.selectedBlueprint then
            Ui.selectedBlueprint, Ui.blueprintInfo = nil, nil
            if Ui.blueprintManagerDlg then Ui.blueprintManagerDlg:Hide() end
            Ui.blueprintInfoText:SetText("Новое имя. Выберите строку для замены.")
        end
        if Ui.refreshBlueprintActions then
            Ui.refreshBlueprintActions()
        end
    end)

    -- Prefer Account-Id key for mutate/spawn/info; typed name for `new`.
    local function SelectedBlueprintName()
        if Ui.selectedBlueprint then
            local key = Trim(Ui.selectedBlueprint.key or "")
            if key ~= "" then
                return key
            end
        end
        local typed = Trim(Ui.blueprintNameBox:GetText())
        if typed ~= "" then
            return typed
        end
        if Ui.selectedBlueprint then
            local name = Trim(Ui.selectedBlueprint.name or "")
            if name ~= "" then
                return name
            end
        end
        return nil
    end

    local function SelectedBlueprintTypedName()
        local typed = Trim(Ui.blueprintNameBox:GetText())
        if typed ~= "" then
            return typed
        end
        return nil
    end

    local function SelectedBlueprintDisplayName()
        if Ui.selectedBlueprint and Trim(Ui.selectedBlueprint.name or "") ~= "" then
            return Trim(Ui.selectedBlueprint.name)
        end
        return SelectedBlueprintTypedName() or SelectedBlueprintName() or "?"
    end

    local function ReloadBlueprintInfo()
        local key = SelectedBlueprintName()
        if not key then
            return
        end
        SendBlueprintCmd("info", { name = key, [1] = key }, "gobblueprint:info")
    end

    local function FormatBlueprintMemberLabel(m)
        if m.entry == 0 then return "Виртуальный центр * при установке объект не создаётся" end
        local size = not m.size and "не указан" or m.size == -1 and "по модели" or ("%.4g"):format(m.size)
        return ("%s #%d   *   модель %d   *   размер %s   *   часть %d"):format(
            m.isRoot and "Корень" or "Объект", m.id, m.entry, size, m.partId)
    end

    -----------------------------------------------------------------------
    -- BlueprintManagerDlg (состав шаблона)
    -----------------------------------------------------------------------
    local function styleBlueprintDialog(f)
        f:SetFrameStrata("DIALOG")
        f:SetToplevel(true)
        f:SetClampedToScreen(true)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        if f.SetBackdrop then
            f:SetBackdrop({
                bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true, tileSize = 16, edgeSize = 14,
                insets = { left = 4, right = 4, top = 4, bottom = 4 },
            })
            f:SetBackdropColor(0.05, 0.05, 0.06, 0.96)
            f:SetBackdropBorderColor(0.85, 0.7, 0.25, 0.95)
        end
    end

    local function RefreshBlueprintManagerMembers(info)
        local dlg = Ui.blueprintManagerDlg
        if not dlg or not dlg.memberList then
            return
        end
        dlg.selectedMember = nil
        dlg.memberList:SetRows((info and info.entries) or {})
        if dlg.title then
            local key = (info and info.key) or (Ui.selectedBlueprint and Ui.selectedBlueprint.key) or "?"
            local name = (info and info.name) or (Ui.selectedBlueprint and Ui.selectedBlueprint.name) or ""
            dlg.title:SetText(("«%s» * %s"):format(name, key))
        end
        if dlg.publicDD and info then
            dlg.publicValue = info.isPublic and "1" or "0"
            dlg.publicDD:GenerateMenu()
        end
    end

    local function EnsureBlueprintManagerDlg()
        if Ui.blueprintManagerDlg then
            return Ui.blueprintManagerDlg
        end

        local f = CreateFrame("Frame", "NobleNextGobBlueprintManager", UIParent, "BackdropTemplate")
        f:SetSize(558, 456)
        f:SetPoint("CENTER", 0, 30)
        styleBlueprintDialog(f)
        f:Hide()
        Ui.blueprintManagerDlg = f
        f.publicValue = "0"
        f.selectedMember = nil

        f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        f.title:SetPoint("TOPLEFT", 14, -12)
        f.title:SetPoint("TOPRIGHT", -44, -12)
        f.title:SetWordWrap(false)
        f.title:SetTextColor(1, 0.82, 0)
        f.title:SetText("Состав шаблона")

        local close = ns.CreateNGButton(f, "X", 24, 22)
        close:SetPoint("TOPRIGHT", -10, -10)
        close:SetScript("OnClick", function() f:Hide() end)

        local pubLbl = ns.CreateNGLabel(f, "Доступ:")
        pubLbl:SetPoint("TOPLEFT", 14, -42)
        f.publicDD = NNL.Widgets.CreateDropdown(f, {
            name = "NobleNextGobBlueprintPublicDD",
            width = 130,
            defaultText = "Приватный",
            menu = function(_, rootDescription)
                for _, entry in ipairs({
                    { value = "0", label = "Приватный" },
                    { value = "1", label = "Публичный" },
                }) do
                    rootDescription:CreateRadio(entry.label,
                        function(value) return f.publicValue == value end,
                        function(value) f.publicValue = value end,
                        entry.value)
                end
            end,
        })
        f.publicDD:SetPoint("TOPLEFT", 70, -38)
        local applyPublic = MakeBtn(f, "Применить", 90, nil, function()
            local key = SelectedBlueprintName()
            if not key then
                ns.PrintError("Шаблон не выбран.")
                return
            end
            local flag = f.publicValue == "1" and "1" or "0"
            SendBlueprintCmd("set-public", { [1] = key, [2] = flag }, "gobblueprint:set-public")
        end)
        applyPublic:SetPoint("LEFT", f.publicDD, "RIGHT", 8, 2)
        f.applyPublicBtn = applyPublic

        local listHost = CreateFrame("Frame", nil, f)
        listHost:SetPoint("TOPLEFT", 12, -78)
        listHost:SetPoint("TOPRIGHT", -28, -78)
        listHost:SetHeight(180)
        local scroll = NNL.Scroll.CreateFrame(listHost)
        scroll:SetPoint("TOPLEFT", 0, 0)
        scroll:SetPoint("BOTTOMRIGHT", 0, 0)
        local child = CreateFrame("Frame", nil, scroll)
        child:SetWidth(460)
        child:SetHeight(24)
        scroll:SetScrollChild(child)

        f.memberList = ns.VirtualList.Create(child, {
            width = 450,
            visibleCount = 7,
            rowHeight = 22,
            scrollFrame = scroll,
            onClick = function(row)
                f.selectedMember = row
                SetStatus(FormatBlueprintMemberLabel(row), "info")
                Ui.refreshBlueprintActions()
            end,
            renderRow = function(btn, row)
                local fs = btn.fs or btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                btn.fs = fs
                fs:ClearAllPoints()
                fs:SetPoint("LEFT", btn, "LEFT", 6, 0)
                fs:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
                fs:SetJustifyH("LEFT")
                fs:SetText(FormatBlueprintMemberLabel(row or {}))
            end,
        })

        local y = -270
        local function place(btn, x)
            btn:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
        end

        local addGoBtn = MakeBtn(f, "Добавить объект", 112, nil, function()
            local key = SelectedBlueprintName()
            local anchor = RequireActiveGroup("добавить объект в шаблон")
            local guid = ResolveObjectGuid()
            if not key or not anchor then
                return
            end
            if not guid then
                ns.PrintError("Выберите объект в инспекторе.")
                return
            end
            SendBlueprintCmd("member add", {
                [1] = "object", [2] = key, [3] = anchor, [4] = guid,
            }, "gobblueprint:member-add")
        end)
        place(addGoBtn, 14)

        local addGrpBtn = MakeBtn(f, "Добавить группу", 130, nil, function()
            local key = SelectedBlueprintName()
            local root = RequireActiveGroup("добавить группу в шаблон")
            if not key or not root then
                return
            end
            SendBlueprintCmd("member add", {
                [1] = "group", [2] = key, [3] = root, [4] = root,
            }, "gobblueprint:member-add")
        end)
        place(addGrpBtn, 132)

        local rmObjBtn = MakeBtn(f, "Убрать объект", 120, nil, function()
            local key, m = SelectedBlueprintName(), f.selectedMember
            if not key or not m or m.entry == 0 then return ns.PrintError("Выберите физический объект.") end
            local message = m.isRoot and ("Исключить корневой объект #%d из шаблона? На его месте останется виртуальный центр. При следующей установке этот объект не появится."):format(m.id)
                or ("Убрать объект #%d из шаблона?"):format(m.id)
            if Ui.blueprintInfo.members == 1 then
                message = message .. "\nШаблон останется без объектов. Разместить его будет нельзя."
            end
            Confirm("member-remove", message .. "\nОбъекты в мире останутся на месте.", function()
                if f.selectedMember ~= m then return ns.PrintError("Состав изменился. Выберите объект ещё раз.") end
                SendBlueprintCmd("member remove", { "object", key, m.id }, "gobblueprint:member-remove")
            end)
        end)
        place(rmObjBtn, 270)

        local rmGrpBtn = MakeBtn(f, "Убрать группу", 120, nil, function()
            local key = SelectedBlueprintName()
            local m = f.selectedMember
            if not key or not m then return ns.PrintError("Выберите объект из добавленной группы.") end
            local grouped = false
            for _, part in ipairs(Ui.blueprintInfo.parts) do
                if part.id == m.partId and part.type == "group" then grouped = true end
            end
            if not grouped then return ns.PrintError("Можно убрать только группу, добавленную целиком.") end
            local count = 0
            for _, row in ipairs(Ui.blueprintInfo.entries) do
                if row.partId == m.partId then
                    if row.isRoot then return ns.PrintError("В этой группе центр шаблона. Выберите корень в другой части.") end
                    count = count + 1
                end
            end
            Confirm("member-group-remove", ("Убрать из шаблона всю добавленную группу? Объектов - %d. Мир не изменится."):format(count), function()
                if f.selectedMember ~= m then return ns.PrintError("Состав изменился. Выберите объект ещё раз.") end
                SendBlueprintCmd("member remove", { "group", key, m.partId }, "gobblueprint:member-remove")
            end)
        end)
        place(rmGrpBtn, 398)

        y = -300
        local entryLbl = ns.CreateNGLabel(f, "Entry:")
        entryLbl:SetPoint("TOPLEFT", 14, y)
        f.entryBox = ns.CreateNGEditBox(f, "GobGroup_BlueprintEntry", 80, 22)
        f.entryBox:SetPoint("LEFT", entryLbl, "RIGHT", 8, 0)

        local replaceBtn = MakeBtn(f, "Заменить entry", 120, nil, function()
            local key = SelectedBlueprintName()
            local m = f.selectedMember
            local entry = tonumber(Trim(f.entryBox:GetText()))
            if not key or not m or m.entry == 0 then return ns.PrintError("Выберите физический объект.") end
            if not entry or entry < 1 or entry > 4294967295 or entry % 1 ~= 0 then
                ns.PrintError("Укажите положительный целый номер модели.")
                return
            end
            SendBlueprintCmd("member replace", {
                [1] = key, [2] = m.id, [3] = entry,
            }, "gobblueprint:member-replace")
        end)
        replaceBtn:SetPoint("LEFT", f.entryBox, "RIGHT", 8, 0)

        local setRootBtn = MakeBtn(f, "Сделать корнем", 132, nil, function()
            local key, m = SelectedBlueprintName(), f.selectedMember
            if not key or not m or m.entry == 0 or m.isRoot then return ns.PrintError("Выберите другой физический объект.") end
            Confirm("member-setroot", ("Назначить объект #%d корнем? При установке он окажется в точке размещения."):format(m.id), function()
                if f.selectedMember ~= m then return ns.PrintError("Состав изменился. Выберите объект ещё раз.") end
                SendBlueprintCmd("member setroot", { key, m.id }, "gobblueprint:member-setroot")
            end)
        end)
        setRootBtn:SetPoint("LEFT", replaceBtn, "RIGHT", 8, 0)

        y = -332
        local setCenterBtn = MakeBtn(f, "Центр у меня", 120, nil, function()
            local key, info = SelectedBlueprintName(), Ui.blueprintInfo
            local anchor = RequireActiveGroup("задать центр шаблона")
            if not key or not anchor then return end
            local rootNotice = info and not info.virtualRoot and "\nПрежний корень останется в шаблоне как обычный объект." or ""
            Confirm("member-setcenter", ("Использовать позицию и направление персонажа как виртуальный центр?\nИсходная точка - корень активной группы %s.%s"):format(anchor, rootNotice), function()
                if anchor ~= ResolveGroupGuid() or info ~= Ui.blueprintInfo then return ns.PrintError("Источник изменился. Проверьте выбор.") end
                SendBlueprintCmd("member setcenter", { key, "player" }, "gobblueprint:member-setcenter")
            end)
        end)
        setCenterBtn:SetPoint("TOPLEFT", 14, y)

        local virtualBtn = MakeBtn(f, "Центр на корне", 140, nil, function()
            local key, info = SelectedBlueprintName(), Ui.blueprintInfo
            if not info or not info.hierarchyEnabled or info.virtualRoot then return end
            Confirm("member-center-root", "Создать виртуальный центр в точке корня? Сам объект останется в шаблоне.", function()
                if info ~= Ui.blueprintInfo then return ns.PrintError("Состав изменился. Проверьте выбор.") end
                SendBlueprintCmd("member setcenter", { key, "root" }, "gobblueprint:member-setcenter")
            end)
        end)
        virtualBtn:SetPoint("LEFT", setCenterBtn, "RIGHT", 8, 0)
        if virtualBtn.SetMotionScriptsWhileDisabled then virtualBtn:SetMotionScriptsWhileDisabled(true) end
        NNL.Widgets.SetTooltip(virtualBtn, function()
            if not Ui.blueprintInfo or not Ui.blueprintInfo.hierarchyEnabled then
                return "Центр на корне недоступен", "Сервер не поддерживает создание центра на корневом объекте. «Центр у меня» сохраняет прежний корень."
            end
            return "Центр на корне", "На месте корня появится виртуальный центр. Сам объект останется в шаблоне."
        end)
        local refreshBtn = MakeBtn(f, "Обновить", 90, nil, ReloadBlueprintInfo)
        refreshBtn:SetPoint("LEFT", virtualBtn, "RIGHT", 8, 0)

        local hint = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        hint:SetPoint("TOPLEFT", 14, -370)
        hint:SetPoint("TOPRIGHT", -14, -370)
        hint:SetJustifyH("LEFT")
        hint:SetTextColor(0.7, 0.72, 0.75, 1)
        hint:SetText("Корень ставится в точку размещения. Виртуальный центр задаёт точку без создания объекта. Корнем новой группы станет первый физический объект.\n«Убрать объект» исключает выбранную модель из шаблона. Для корня сохраняется только его точка.")
        function f.RefreshActions(info, canEdit, canPublish)
            local m = f.selectedMember
            local physical = m and m.entry ~= 0
            local canAdd = canEdit and info.members < MAX_BLUEPRINT_OBJECTS and ActiveGroup ~= nil
            applyPublic:SetEnabled(not not canPublish)
            addGoBtn:SetEnabled(not not canAdd)
            addGrpBtn:SetEnabled(not not canAdd)
            rmObjBtn:SetText(physical and m.isRoot and "Исключить корень" or "Убрать объект")
            rmObjBtn:SetEnabled(not not (canEdit and physical))
            rmGrpBtn:SetEnabled(not not (canEdit and physical and not m.isRoot))
            replaceBtn:SetEnabled(not not (canEdit and physical))
            setRootBtn:SetEnabled(not not (canEdit and physical and not m.isRoot))
            setCenterBtn:SetEnabled(not not (canEdit and ActiveGroup))
            virtualBtn:SetEnabled(not not (canEdit and info.hierarchyEnabled and not info.virtualRoot))
        end
        return f
    end

    local function OpenBlueprintManager()
        local key = SelectedBlueprintName()
        if not key then
            ns.PrintError("Выберите шаблон в списке.")
            return
        end
        local dlg = EnsureBlueprintManagerDlg()
        RefreshBlueprintManagerMembers(Ui.blueprintInfo)
        Ui.refreshBlueprintActions()
        Ui.blueprintNameBox:ClearFocus()
        Ui.blueprintFilterBox:ClearFocus()
        Ui.blueprintRenameBox:ClearFocus()
        -- The active main window and popouts are also raised to DIALOG.
        -- Show alone does nothing when this window is already behind one.
        dlg:SetFrameLevel(math.max(200, Ui.root:GetFrameLevel() + 10))
        dlg:Show()
        dlg:Raise()
        ReloadBlueprintInfo()
    end

    local bpNewBtn = MakeBtn(saveSec, "Сохранить группу как шаблон", 200, nil, function()
        local name = SelectedBlueprintTypedName()
        if not name then
            ns.PrintError("Укажите имя шаблона.")
            return
        end
        if not RequireActiveGroup("сохранить шаблон") then
            return
        end
        SendBlueprintCmd("new", { name = name, [1] = name }, "gobblueprint:new")
    end)
    bpNewBtn:SetPoint("LEFT", Ui.blueprintNameBox, "RIGHT", 10, 0)
    Ui.buttons.blueprint_new = bpNewBtn

    local bpUpdateBtn = MakeBtn(saveSec, "Перезаписать шаблон", 150, nil, function()
        local key = SelectedBlueprintName()
        if not key then
            ns.PrintError("Укажите/выберите шаблон для перезаписи.")
            return
        end
        if not RequireActiveGroup("перезаписать шаблон") then
            return
        end
        local n, root = ActiveGroupGoCount(), ResolveGroupGuid()
        if not n or n > MAX_BLUEPRINT_OBJECTS then return ns.PrintError("Проверьте состав группы. Лимит шаблона - 128 объектов.") end
        local display = SelectedBlueprintDisplayName()
        Confirm("blueprint-update",
            string.format(
                "Перезаписать шаблон «%s» (%s) составом активной группы (объектов: %d)?\nЭкземпляры в мире не изменятся.",
                display, key, n
            ),
            function()
                if root ~= ResolveGroupGuid() or key ~= SelectedBlueprintName() or n ~= ActiveGroupGoCount() then
                    return ns.PrintError("Источник или шаблон изменился. Проверьте выбор.")
                end
                SendBlueprintCmd("update", { name = key, [1] = key }, "gobblueprint:update")
            end)
    end)
    bpUpdateBtn:SetPoint("LEFT", bpNewBtn, "RIGHT", 8, 0)
    Ui.buttons.blueprint_update = bpUpdateBtn

    local libSec = ns.CreateNGSection(blueprint, "Библиотека шаблонов")
    libSec:SetPoint("TOPLEFT", saveSec, "BOTTOMLEFT", 0, -8)
    libSec:SetPoint("BOTTOMRIGHT", blueprint, "BOTTOMRIGHT", 0, 0)

    Ui.blueprintListScope = Ui.blueprintListScope or "mine"

    local scopeMineBtn = MakeBtn(libSec, "Мои", 55, nil, function()
        Ui.blueprintListScope = "mine"
        if Ui.refreshBlueprintScopeButtons then Ui.refreshBlueprintScopeButtons() end
        if Ui.RefreshBlueprintListCmd then Ui.RefreshBlueprintListCmd() end
    end)
    scopeMineBtn:SetPoint("TOPLEFT", libSec, "TOPLEFT", 12, -28)
    Ui.buttons.blueprint_scope_mine = scopeMineBtn

    local scopePublicBtn = MakeBtn(libSec, "Публичные", 90, nil, function()
        Ui.blueprintListScope = "public"
        if Ui.refreshBlueprintScopeButtons then Ui.refreshBlueprintScopeButtons() end
        if Ui.RefreshBlueprintListCmd then Ui.RefreshBlueprintListCmd() end
    end)
    scopePublicBtn:SetPoint("LEFT", scopeMineBtn, "RIGHT", 4, 0)
    Ui.buttons.blueprint_scope_public = scopePublicBtn

    local scopeAllBtn = MakeBtn(libSec, "Все", 50, nil, function()
        Ui.blueprintListScope = "all"
        if Ui.refreshBlueprintScopeButtons then Ui.refreshBlueprintScopeButtons() end
        if Ui.RefreshBlueprintListCmd then Ui.RefreshBlueprintListCmd() end
    end)
    scopeAllBtn:SetPoint("LEFT", scopePublicBtn, "RIGHT", 4, 0)
    Ui.buttons.blueprint_scope_all = scopeAllBtn

    Ui.refreshBlueprintScopeButtons = function()
        local scope = Ui.blueprintListScope or "mine"
        scopeMineBtn:SetText(scope == "mine" and "* Мои" or "Мои")
        scopePublicBtn:SetText(scope == "public" and "* Публичные" or "Публичные")
        scopeAllBtn:SetText(scope == "all" and "* Все" or "Все")
    end
    Ui.refreshBlueprintScopeButtons()

    local bpFilterLbl = ns.CreateNGLabel(libSec, "Поиск:")
    bpFilterLbl:SetPoint("LEFT", scopeAllBtn, "RIGHT", 10, 0)
    Ui.blueprintFilterBox = ns.CreateNGEditBox(libSec, "GobGroup_BlueprintFilter", 100, 22)
    Ui.blueprintFilterBox:SetPoint("LEFT", bpFilterLbl, "RIGHT", 6, 0)

    local function RefreshBlueprintListCmd()
        local scope = Ui.blueprintListScope or "mine"
        local filter = Trim(Ui.blueprintFilterBox:GetText())
        if filter ~= "" then
            SendBlueprintCmd("list", { [1] = scope, [2] = filter }, "gobblueprint:list")
        else
            SendBlueprintCmd("list", { [1] = scope }, "gobblueprint:list")
        end
    end
    Ui.RefreshBlueprintListCmd = RefreshBlueprintListCmd

    local bpListBtn = MakeBtn(libSec, "Обновить", 80, nil, RefreshBlueprintListCmd)
    bpListBtn:SetPoint("LEFT", Ui.blueprintFilterBox, "RIGHT", 6, 0)
    Ui.buttons.blueprint_list = bpListBtn

    local bpSpawnBtn = MakeBtn(libSec, "Поставить здесь", 120, nil, function()
        if Ui.verifySpawn then return ns.PrintError("Сначала проверьте группы через «Сервис» -> «Найти рядом».") end
        local key, info = SelectedBlueprintName(), Ui.blueprintInfo
        if not info or info.key ~= key then return ns.PrintError("Выберите шаблон и дождитесь состава.") end
        if info.members < 1 or info.members > MAX_BLUEPRINT_OBJECTS then
            return ns.PrintError("Для установки требуется от 1 до 128 физических объектов.")
        end
        local center = info.virtualRoot and "Виртуальный центр не создаёт объект. Корнем станет первый физический объект."
            or "Корневой объект окажется у ваших ног."
        local size = info.format == 1 and "\nСтарый формат. Проверьте размеры моделей после установки." or ""
        Confirm("blueprint-spawn", ("Создать постоянную группу «%s» из %d объектов в позиции и направлении персонажа?\n%s%s\nПовторная установка создаст ещё одну группу."):format(info.name, info.members, center, size), function()
            if Ui.blueprintInfo ~= info or key ~= SelectedBlueprintName() then return ns.PrintError("Состав изменился. Проверьте выбор.") end
            SendBlueprintCmd("spawn", { name = key, [1] = key }, "gobblueprint:spawn")
        end)
    end)
    bpSpawnBtn:SetPoint("TOPLEFT", libSec, "TOPLEFT", 12, -56)
    Ui.buttons.blueprint_spawn = bpSpawnBtn

    local bpMembersBtn = MakeBtn(libSec, "Состав...", 90, nil, OpenBlueprintManager)
    bpMembersBtn:SetPoint("LEFT", bpSpawnBtn, "RIGHT", 6, 0)
    Ui.buttons.blueprint_members = bpMembersBtn

    local bpPublicBtn = MakeBtn(libSec, "Публичный/Приватный", 150, nil, function()
        local key = SelectedBlueprintName()
        if not key then
            ns.PrintError("Выберите шаблон.")
            return
        end
        local info = Ui.blueprintInfo
        local cur = false
        if info and info.key == key then
            cur = info.isPublic and true or false
        elseif Ui.selectedBlueprint then
            cur = Ui.selectedBlueprint.isPublic and true or false
        end
        local flag = cur and "0" or "1"
        SendBlueprintCmd("set-public", { [1] = key, [2] = flag }, "gobblueprint:set-public")
    end)
    bpPublicBtn:SetPoint("LEFT", bpMembersBtn, "RIGHT", 6, 0)
    Ui.buttons.blueprint_set_public = bpPublicBtn

    local bpInfoBtn = MakeBtn(libSec, "Подробнее", 90, nil, function()
        local key = SelectedBlueprintName()
        if not key then
            ns.PrintError("Выберите шаблон.")
            return
        end
        SendBlueprintCmd("info", { name = key, [1] = key }, "gobblueprint:info")
    end)
    bpInfoBtn:SetPoint("LEFT", bpPublicBtn, "RIGHT", 6, 0)
    Ui.buttons.blueprint_info = bpInfoBtn

    local bpDeleteBtn = MakeBtn(libSec, "Удалить", 80, nil, function()
        local key = SelectedBlueprintName()
        if not key then
            ns.PrintError("Выберите шаблон.")
            return
        end
        Confirm("blueprint-delete",
            string.format("Удалить шаблон «%s» (%s)?\nУже размещённые группы останутся в мире.",
                SelectedBlueprintDisplayName(), key),
            function()
                if key ~= SelectedBlueprintName() then return ns.PrintError("Выбран другой шаблон. Проверьте выбор.") end
                SendBlueprintCmd("delete", { name = key, [1] = key }, "gobblueprint:delete")
            end)
    end)
    bpDeleteBtn:SetPoint("LEFT", bpInfoBtn, "RIGHT", 6, 0)
    Ui.buttons.blueprint_delete = bpDeleteBtn

    local bpRenameLbl = ns.CreateNGLabel(libSec, "Новое имя:")
    bpRenameLbl:SetPoint("TOPLEFT", libSec, "TOPLEFT", 12, -84)
    Ui.blueprintRenameBox = ns.CreateNGEditBox(libSec, "GobGroup_BlueprintRename", 140, 22)
    Ui.blueprintRenameBox:SetPoint("LEFT", bpRenameLbl, "RIGHT", 8, 0)

    local bpRenameBtn = MakeBtn(libSec, "Переименовать", 110, nil, function()
        local oldKey = SelectedBlueprintName()
        local newName = Trim(Ui.blueprintRenameBox:GetText())
        if not oldKey or newName == "" then
            ns.PrintError("Укажите шаблон и новое имя.")
            return
        end
        SendBlueprintCmd("rename", {
            oldName = oldKey,
            newName = newName,
            [1] = oldKey,
            [2] = newName,
        }, "gobblueprint:rename")
    end)
    bpRenameBtn:SetPoint("LEFT", Ui.blueprintRenameBox, "RIGHT", 8, 0)
    Ui.buttons.blueprint_rename = bpRenameBtn
    local renameTracker = NNL.Layout.CreateFormTracker({submitButton=bpRenameBtn})
    renameTracker:Register("name", Ui.blueprintRenameBox, Trim)
    renameTracker:SetSnapshot({name=""})
    Ui.blueprintRenameBox:HookScript("OnTextChanged", function() renameTracker:SyncVisuals() end)

    Ui.blueprintInfoText = libSec:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    Ui.blueprintInfoText:SetPoint("LEFT", bpRenameBtn, "RIGHT", 12, 0)
    Ui.blueprintInfoText:SetJustifyH("LEFT")
    Ui.blueprintInfoText:SetText("Выберите шаблон в списке.")

    local bpScroll = NNL.Scroll.CreateFrame(libSec)
    bpScroll:SetPoint("TOPLEFT", libSec, "TOPLEFT", 8, -114)
    bpScroll:SetPoint("BOTTOMRIGHT", libSec, "BOTTOMRIGHT", -28, 8)
    local bpChild = CreateFrame("Frame", nil, bpScroll)
    bpChild:SetWidth(560)
    bpChild:SetHeight(24)
    bpScroll:SetScrollChild(bpChild)

    local function RefreshBlueprintList(payload)
        if not Ui.blueprintList then
            return
        end
        Ui.blueprintList:SetRows((payload and payload.items) or {})
    end

    local function SetBlueprintButtonEnabled(btn, allowed)
        if not btn then
            return
        end
        if btn.SetEnabled then
            btn:SetEnabled(allowed and true or false)
        elseif btn.Enable and btn.Disable then
            if allowed then btn:Enable() else btn:Disable() end
        end
    end

    if ns.SetActionTone then
        local tones = {
            decor_object = "convert", decor_blueprint = "convert", blueprint_bridge = "convert",
            service_to_blueprint = "convert", blueprint_new = "convert", blueprint_members = "convert",
            blueprint_rename = "convert", blueprint_set_public = "convert", blueprint_spawn = "create",
            blueprint_info = "info", blueprint_list = "info", blueprint_update = "danger", blueprint_delete = "danger",
        }
        for key, tone in pairs(tones) do ns.SetActionTone(Ui.buttons[key], tone) end
    end

    Ui.refreshBlueprintActions = function()
        RefreshDecorButtons()
        local count = ActiveGroupGoCount()
        local free = not Ui.blueprintPending
        local hasGroup = free and count and count <= MAX_BLUEPRINT_OBJECTS and not ActiveGroup.busy
        local hasTyped = SelectedBlueprintTypedName() ~= nil
        local key = SelectedBlueprintName()
        local info = Ui.blueprintInfo
        if not info or info.key ~= key then info = nil end
        local canSpawn = free and not Ui.verifySpawn and info and info.members > 0 and info.members <= MAX_BLUEPRINT_OBJECTS
            and (info.format == 1 or info.hierarchyEnabled)
        local canMutate = free and info and info.canMutate
        local canSetPublic = free and info and info.canSetPublic

        local function cap(verb)
            if Packets and Packets.CanBlueprintVerb then
                return Packets.CanBlueprintVerb(verb)
            end
            return true
        end

        SetBlueprintButtonEnabled(Ui.buttons.blueprint_new, hasGroup and hasTyped and cap("new"))
        SetBlueprintButtonEnabled(Ui.buttons.blueprint_update, hasGroup and canMutate and cap("update"))
        SetBlueprintButtonEnabled(Ui.buttons.blueprint_spawn, canSpawn and cap("spawn"))
        Ui.buttons.blueprint_spawn:SetText(Ui.verifySpawn and "Проверьте группы" or "Поставить здесь")
        SetBlueprintButtonEnabled(Ui.buttons.blueprint_info, key and cap("info"))
        SetBlueprintButtonEnabled(Ui.buttons.blueprint_delete, canMutate and cap("delete"))
        SetBlueprintButtonEnabled(Ui.buttons.blueprint_rename, canMutate and cap("rename"))
        SetBlueprintButtonEnabled(Ui.buttons.blueprint_list, cap("list"))
        SetBlueprintButtonEnabled(Ui.buttons.blueprint_members, info and cap("info"))
        SetBlueprintButtonEnabled(Ui.buttons.blueprint_set_public, canSetPublic)
        local dlg = Ui.blueprintManagerDlg
        if dlg and dlg.RefreshActions then dlg.RefreshActions(info, canMutate and cap("member"), canSetPublic) end
    end

    Ui.blueprintList = ns.VirtualList.Create(bpChild, {
        width = 550,
        visibleCount = 6,
        rowHeight = 22,
        scrollFrame = bpScroll,
        onClick = function(row)
            if not row then
                return
            end
            Ui.selectedBlueprint = row
            Ui.blueprintInfo = nil
            Ui.blueprintInfoText:SetText("Загружаем состав...")
            RefreshBlueprintManagerMembers(nil)
            -- keep key on selection; fill name into editbox
            if Ui.blueprintNameBox then
                Ui.blueprintNameBox:SetText(row.name or "")
            end
            local n = tonumber(row.members) or 0
            local vis = row.isPublic and "публичный" or "личный"
            if n == 0 then
                SetStatus(string.format(
                    "Шаблон %s «%s» пуст. Удалите или перезапишите его.",
                    row.key or "?", row.name or "?"
                ), "warning")
            else
                SetStatus(string.format("Выбран %s «%s». Объектов: %d [%s].",
                    row.key or "?", row.name or "?", n, vis), "info")
            end
            if Ui.refreshBlueprintActions then
                Ui.refreshBlueprintActions()
            end
            if row.key and row.key ~= "" then
                SendBlueprintCmd("info", { name = row.key, [1] = row.key }, "gobblueprint:select-info")
            end
        end,
        renderRow = function(btn, row)
            local fs = btn.fs or btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            btn.fs = fs
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", btn, "LEFT", 6, 0)
            fs:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
            fs:SetJustifyH("LEFT")
            local n = tonumber(row.members) or 0
            local key = (row.key and row.key ~= "") and row.key or "?"
            local label = (row.name and row.name ~= "") and row.name or "без имени"
            local vis = row.isPublic and "публичный" or "личный"
            if n == 0 then
                fs:SetText(string.format("|cffffd25e%s %s / пустой [%s]|r", key, label, vis))
            else
                fs:SetText(string.format("%s %s / объектов: %d [%s]", key, label, n, vis))
            end
        end,
    })

    local function ApplyBlueprintCaps()
        if Ui.refreshBlueprintActions then
            Ui.refreshBlueprintActions()
        end
    end

    local function ApplyAllCaps()
        ApplyCapsToButtons()
        ApplyBlueprintCaps()
    end

    if ns.Properties and ns.Properties.OnGroupToolsContextChanged then
        ns.Properties.OnGroupToolsContextChanged(RefreshDecorButtons)
    end
    Ui.refreshBlueprintSource()

    if Packets and Packets.On then
        Packets.On("caps", function()
            ApplyAllCaps()
        end)
        Packets.On("blueprint_list", function(payload)
            RefreshBlueprintList(payload)
            SetStatus("Список шаблонов обновлён.", "info")
            if Ui.refreshBlueprintActions then
                Ui.refreshBlueprintActions()
            end
        end)
        Packets.On("blueprint_incomplete", function(key)
            if not Ui.selectedBlueprint or key ~= Ui.selectedBlueprint.key then return end
            Ui.blueprintInfo = nil
            RefreshBlueprintManagerMembers(nil)
            Ui.refreshBlueprintActions()
            Ui.blueprintInfoText:SetText("Неполный состав")
            SetStatus("Неполный состав. Запросите «Подробнее» ещё раз.", "warning")
        end)
        Packets.On("blueprint_info", function(info)
            local selected = Ui.selectedBlueprint
            if not info then return end
            if selected and selected.key ~= info.key then return end
            if not selected and SelectedBlueprintName() ~= info.key and SelectedBlueprintName() ~= info.name then return end
            Ui.selectedBlueprint = info
            Ui.blueprintInfo = info
            local center = info.virtualRoot and "вирт. центр" or "корень"
            Ui.blueprintInfoText:SetText(("%d / 128 * %s * v%d"):format(info.members, center, info.format))
            RefreshBlueprintManagerMembers(info)
            if Ui.refreshBlueprintActions then
                Ui.refreshBlueprintActions()
            end
            local visible = Ui.blueprintManagerDlg and Ui.blueprintManagerDlg:IsVisible()
            SetStatus(info.format == 1 and "Прежний формат. Проверьте размер моделей перед повторной установкой."
                or visible and "Состав обновлён. В списке указан размер каждого объекта."
                or "Шаблон загружен. Нажмите «Состав...», чтобы посмотреть объекты.", "info")
        end)
        Packets.On("blueprint_status", function(status)
            -- BuildStatus already returns RU lines - show as-is.
            SetStatus((status and status.line) or "Нет задачи", "info")
        end)
        Packets.On("blueprint_result", function(result)
            if not result then
                return
            end
            local detail, verb = result.detail or "", result.verb or ""
            local pending = Ui.blueprintPending
            if result.status == "queued" then
                SetStatus(verb == "spawn" and "Устанавливаем группу. Дождитесь ответа сервера."
                    or "Сервер принял запрос. Дождитесь подтверждения записи.", "warning")
                return
            end
            local matched = pending and pending.verb == verb
            if matched then
                Ui.blueprintPending = nil
                Ui.refreshBlueprintActions()
            end
            if result.status == "decor" then
                -- A decor save is asynchronous and returns a D key in chat.
                -- Do not select or refresh an unrelated GO blueprint.
                SetStatus(detail ~= "" and detail or "Проверьте результат записи шаблона декора в чате.", "info")
                return
            end
            if result.status ~= "ok" then
                local message = detail ~= "" and detail or "Результат операции не подтверждён."
                if result.status == "saved" or result.status == "check" then
                    Ui.verifySpawn = true
                    Ui.refreshBlueprintActions()
                    message = message .. " Проверьте «Сервис» -> «Найти рядом». Повтор может создать копию."
                    ns.PrintError(message)
                end
                SetStatus(message, result.status == "error" and "error" or "warning")
                return
            end
            if verb == "new" or verb == "update" then
                local key, count = detail:match("^([1-9]%d*%-[1-9]%d*):(%d+)$")
                if not key then
                    SetStatus("Сервер не вернул ключ. Обновите список перед повтором.", "warning")
                    return
                end
                if matched and Ui.selectedBlueprint == pending.selected then
                    Ui.selectedBlueprint = { key = key, members = tonumber(count) }
                    Ui.blueprintInfo = nil
                    RefreshBlueprintManagerMembers(nil)
                    Ui.refreshBlueprintActions()
                end
                ns.Print(("Шаблон %s сохранён. Объектов - %s. Проверьте состав перед установкой."):format(key, count))
            elseif verb == "spawn" then
                local root = detail:match(":(%d+)$")
                SetStatus(root and ("Создана группа %s. Откройте «Сервис» -> «Найти рядом»."):format(root)
                    or "Группа создана. Проверьте список на вкладке «Сервис».", "info")
            elseif verb == "delete" then
                SetStatus("Шаблон удалён. Группы в мире сохранены.", "info")
                if Ui.selectedBlueprint and Ui.selectedBlueprint.key == detail then
                    Ui.selectedBlueprint, Ui.blueprintInfo = nil, nil
                    Ui.blueprintInfoText:SetText("Выберите шаблон в списке.")
                    if Ui.blueprintManagerDlg then Ui.blueprintManagerDlg:Hide() end
                    Ui.refreshBlueprintActions()
                end
            elseif verb == "set-public" then
                SetStatus("Публичность шаблона обновлена.", "info")
            elseif verb:find("member", 1, true) then
                SetStatus("Состав шаблона изменён.", "info")
            elseif verb == "rename" then
                SetStatus("Шаблон переименован.", "info")
            end
            if verb == "new" or verb == "update"
                or verb == "delete" or verb == "rename" or verb == "set-public" then
                RefreshBlueprintListCmd()
            end
            if (verb == "set-public" or verb == "rename" or verb:find("member", 1, true))
                and Ui.blueprintInfo and not Ui.blueprintInfo.hierarchyEnabled then
                ReloadBlueprintInfo()
            end
        end)
        Packets.On("info", function(info)
            -- INFO has no request ID. Ignore a late reply once, unless an
            -- explicit inspection of the same object has superseded it.
            if info and Ui.expiredChatRoot == info.objectGuid then
                Ui.expiredChatRoot = nil
                return
            end
            local request = Ui.chatSelection
            if request then
                if not request.acknowledged or not info or info.objectGuid ~= request.root then return end
                Ui.chatSelection = nil
                -- A chat receipt identifies the root, not an arbitrary member.
                -- The previous root may since have joined a different group.
                if info.groupRoot ~= request.root or CurrentObjectGuid ~= request.root then
                    PendingSelectionGuid = nil
                    Panel.ClearActiveGroup()
                    SetStatus("Группа или выбранный объект изменились. Проверьте состав ещё раз.", "warning")
                    return
                end
            end
            UpdateInspectorLabels()
            if info and (not info.groupRoot or info.groupRoot == 0) then
                SetStatus("Объект не входит в группу.", "warning")
            else
                SetStatus("Данные объекта и активной группы обновлены.", "info")
            end
        end)
        Packets.On("status", function()
            UpdateStatusLabels()
            SetStatus("Состояние задачи обновлено.", "info")
        end)
        Packets.On("list", function()
            UpdateListRows()
            SetStatus("Список групп обновлён.", "info")
        end)
        Packets.On("near", function()
            UpdateNearRows()
            if Ui.verifySpawn and service:IsVisible() then
                Ui.verifySpawn = nil
                Ui.refreshBlueprintActions()
                return SetStatus("Проверьте список. Повторная установка создаст ещё одну группу.", "warning")
            end
            SetStatus("Поиск групп завершён.", "info")
        end)
        Packets.On("result", function(result)
            if not result then
                return
            end
            local st = result.status
            if result.verb == "use" and st == "ok" and Ui.chatSelection then
                local request = Ui.chatSelection
                if request.acknowledged then return end
                if PositiveGuid(result.detail) ~= request.root or CurrentObjectGuid ~= request.root
                    or not ns.Access.Allows(2) or not Packets.CanVerb("info") then
                    Ui.chatSelection, PendingSelectionGuid = nil, nil
                    Panel.ClearActiveGroup()
                    return SetStatus("Выбор группы не подтверждён. Проверьте номер корня.", "warning")
                end
                request.acknowledged = true
                return InspectGroup(request.root)
            end
            if result.verb == "scan" then return ReceiveScan(result) end
            local removal = result.verb == "delete" or result.verb == "dissolve"
            if Ui.scan and not removal and Packets.IsMutationVerb(result.verb) then ClearScan() end
            if result.verb == "cleanup" and st ~= "queued" then
                local requested = Ui.cleanupCheck
                Ui.cleanupCheck = nil
                if st == "ok" and result.detail ~= "confirmed" then
                    if not requested or not service:IsVisible() then return end
                    local roots, links = (result.detail or ""):match("^preview:(%d+):(%d+)$")
                    if not roots then return SetStatus("Сервер не прислал отчёт. Очистка не запрошена.", "warning") end
                    if roots == "0" and links == "0" then return SetStatus("Все связи проверены. Очистка не нужна.") end
                    Confirm("cleanup", ("На всех картах обнаружены записи без объектов.\nКорней - %s, связей - %s.\nУдалить такие записи? Сами объекты останутся в мире."):format(roots, links),
                        function() SendGroupCmd("cleanup", { confirm = "confirm", [1] = "confirm" }) end)
                    return
                end
            end
            if st == "error" then
                SetStatus(string.format("%s: ошибка - %s",
                    VERB_LABELS[result.verb] or result.verb, result.detail or ""), "error")
                if result.verb == "create" then
                    PendingCreate = nil
                elseif result.verb == "use" or (result.verb == "info" and Ui.chatSelection) then
                    Ui.chatSelection, PendingSelectionGuid = nil, nil
                    Panel.ClearActiveGroup()
                end
                return
            end
            if st == "ok" or st == "queued" then
                if st == "ok" and result.verb == "near" then
                    SetStatus("Поиск групп завершён.", "info")
                    return
                elseif st == "ok" and result.verb == "list" then
                    SetStatus("Список групп обновлён.", "info")
                    return
                end
                local message = st == "queued"
                    and string.format("%s: задача поставлена.", VERB_LABELS[result.verb] or result.verb)
                    or string.format("%s: готово.", VERB_LABELS[result.verb] or result.verb)
                SetStatus(message, st == "queued" and "warning" or "info")
                local verb = result.verb
                if removal then
                    if st == "ok" then RefreshAfterRemoval(verb, result.detail) end
                    return
                end
                local objectGuid = ResolveObjectGuid()
                local groupGuid = ResolveGroupGuid()

                if st == "queued" and (verb == "reload" or verb == "cleanup" or verb == "addnear") then return end
                if verb == "cleanup" or verb == "reload" then
                    C_Timer.After(0.15, function()
                        SendGroupCmd("list", {}, "gobgroup:refresh-list")
                    end)
                elseif verb == "create" then
                    local created = PendingCreate
                    PendingCreate = nil
                    if created and created.root then
                        Panel.SetActiveGroup(created.root, { name = created.name })
                        Panel.SetObjectGuid(created.root)
                        Panel.ShowTab("inspect")
                        if Ui.updateAddPreview then Ui.updateAddPreview() end
                        C_Timer.After(0.15, function()
                            SendGroupCmd("info", { objectGuid = created.root, [1] = created.root }, "gobgroup:create-info")
                            SendGroupCmd("status", { groupGuid = created.root, [1] = created.root }, "gobgroup:create-status")
                            SendGroupCmd("list", {}, "gobgroup:create-list")
                        end)
                    end
                elseif verb == "add" or verb == "addnear" or
                       verb == "remove" or verb == "capture" or verb == "recalc" or
                       verb == "sync" or verb == "move" or verb == "turn" or verb == "relocate" then
                    if st == "queued" and groupGuid then
                        PollStatusUntilIdle(groupGuid, 1)
                    else
                        if objectGuid then
                            C_Timer.After(0.15, function()
                                SendGroupCmd("info", { objectGuid = objectGuid, [1] = objectGuid }, "gobgroup:refresh-info")
                            end)
                        end
                        if groupGuid then
                            C_Timer.After(0.25, function()
                                SendGroupCmd("status", { groupGuid = groupGuid, [1] = groupGuid }, "gobgroup:refresh-status")
                            end)
                        end
                    end
                end
            else
                SetStatus(string.format("%s: неизвестный результат %s", result.verb, st or "?"), "warning")
            end
        end)
    end

    ShowTab("inspect")
    ApplyAllCaps()
    return f
end
