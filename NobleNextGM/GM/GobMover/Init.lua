-- Loaded through the NobleNextGM private extension namespace.
-- GM/GobMover/Init.lua - редактирование GameObject (встроенная панель + модульные мини-окна в стиле Epsilon)

local _, ns = ...
local NNL = LibStub("NobleNextLib-1.0")

local AIO_HANDLER = "NN_GobMover"
local function CompactMapper()
    local prefs = NNL.Window and NNL.Window.GetPreferences and NNL.Window.GetPreferences() or {}
    return prefs.mapperMiniCompact ~= false
end

local activeGuid = 0
local activeName = "?"
local activeServerPhaseId = 0
local activeEntry = nil
local selectionSequence, pendingSelection = 0, nil
local editMode = "object" -- "object" | "group"

-- Collection mode: the collection panel hands one object here (OpenForCollection)
-- instead of building a second panel with the same nudge/rotate/scale buttons.
-- The fields are read-only for this file; the caller owns the spec table.
local collectionTarget = nil
local collectionPrevName = nil
local collectionStatusText = ""
local collectionStatusError = false
local collectionBarShown = false
local ClearCollectionTarget -- assigned with the rest of the collection API below

local stepValueText = "1"
local rotValueText = "15"
local scaleValueText = "1"
local entryValueText, entryName = "", nil
local searchValueText = ""

local Ui = {
    stepBoxes = {},
    rotBoxes = {},
    scaleBoxes = {},
    entryBoxes = {},
    searchBoxes = {},
    modeButtons = {},
    scaleLabels = {},
    targetLabels = {},
    subTargetLabels = {},
    worldGuidButtons = {},
    worldActions = {},
    transformButtons = {},
    resetButtons = {},
    templateActions = {},
    decorGroupButtons = {},
    duplicateButtons = {},
    historyRows = {},
    mineRows = {},
    historyMode = "recent", -- "recent" | "mine"
    selectedHistoryRow = nil,
}

local SyncTargetPresentation, RefreshTemplateActions
local RefreshHistoryView, RefreshHistoryActions

-- Defined before its first caller: every use resolves this local upvalue, and the
-- file must never create a _G.SetGobIcon global.
local gobIcons = {
    Nearest = "Select", ReadEntry = "Inspect", Object = "Settings", Group = "ObjectGroup",
}
local function SetGobIcon(button, icon, title, size, detail)
    NNL.Widgets.SetActionIcon(button, gobIcons[icon] or icon, { title = title, size = size or 32, detail = detail })
end

local SpawnId = ns.Util.SpawnId

local function PushRecentRecord(record)
    if type(record) ~= "table" then return end
    local guid = SpawnId(record.guid) or 0
    local entry = tonumber(record.entry)
    if guid == 0 and (not entry or entry <= 0) then
        return
    end
    local name = tostring(record.name or "")
    if name == "" or name == "?" then
        name = guid ~= 0 and ("GO #" .. tostring(guid)) or ("Entry #" .. tostring(entry))
    end
    for i = #Ui.historyRows, 1, -1 do
        local existing = Ui.historyRows[i]
        if (guid ~= 0 and existing.guid == guid) or (guid == 0 and entry and existing.guid == 0 and existing.entry == entry) then
            entry = entry or existing.entry
            if name:match("^GO #") and existing.name and not existing.name:match("^GO #") then
                name = existing.name
            end
            table.remove(Ui.historyRows, i)
        end
    end
    table.insert(Ui.historyRows, 1, {
        guid = guid,
        entry = entry,
        name = name,
        phaseId = SpawnId(record.phaseId) or 0,
        kind = record.kind or (guid ~= 0 and "world" or "lookup"),
    })
    while #Ui.historyRows > 60 do
        table.remove(Ui.historyRows)
    end
    if RefreshHistoryView then
        RefreshHistoryView()
    end
end

_G.NobleNextGobMover = _G.NobleNextGobMover or {}

function _G.NobleNextGobMover.SetTarget(guid, name, serverPhaseId, entry, requestId)
    guid = SpawnId(guid)
    if not guid then return false end
    if requestId and requestId ~= 0 then
        if not pendingSelection or requestId ~= pendingSelection.id
            or (pendingSelection.guid and guid ~= pendingSelection.guid) then return false end
        pendingSelection = nil
    elseif pendingSelection then
        return false
    end
    -- A normal world object replaces whatever the collection panel was editing.
    if collectionTarget then ClearCollectionTarget() end
    Ui.worldConfirmation = nil
    activeGuid = guid
    activeName = name or "?"
    activeServerPhaseId = SpawnId(serverPhaseId) or 0
    activeEntry = tonumber(entry)
    if requestId and requestId ~= 0 and ns.SelectionContext and ns.SelectionContext.SetGo then
        ns.SelectionContext.SetGo(activeGuid, activeEntry, activeName)
    end
    if _G.NobleNextGobMover._nameLabel then
        _G.NobleNextGobMover._nameLabel:SetText("Цель: " .. activeName
            .. " [GUID: " .. tostring(activeGuid) .. " | Фаза: " .. tostring(activeServerPhaseId) .. "]")
    end
    if tonumber(activeGuid) and tonumber(activeGuid) > 0 then
        PushRecentRecord({
            guid = activeGuid,
            entry = activeEntry,
            name = activeName,
            phaseId = activeServerPhaseId,
            kind = "selected",
        })
    end
    if SyncTargetPresentation then
        SyncTargetPresentation()
    end
    return true
end

--- Alias for chat / GobGroup / external callers.
function _G.NobleNextGobMover.SelectGuid(guid, name, entry)
    return _G.NobleNextGobMover.RequestTarget(guid)
end

function _G.NobleNextGobMover.GetTarget()
    return activeGuid, activeName, activeServerPhaseId, activeEntry
end

function _G.NobleNextGobMover.ForgetSpawn(guid)
    if pendingSelection and pendingSelection.guid == guid then pendingSelection = nil
    elseif activeGuid ~= guid then return end
    activeGuid, activeName, activeEntry, activeServerPhaseId = 0, "?", nil, 0
    local selected = ns.SelectionContext and ns.SelectionContext.GetGo()
    if selected and selected.guid == guid then ns.SelectionContext.ClearGo() end
    SyncTargetPresentation()
end

function _G.NobleNextGobMover.OnChatRecord(record)
    PushRecentRecord(record)
end

-- Incoming AIO handlers (SetTarget, MineList) live only in
-- NobleNextLua GM/GobMover/NNGobMoverClient.lua.

local function RequireTarget()
    if not (ns.Access and ns.Access.Allows(2)) then return false end
    if activeGuid == 0 or collectionTarget then
        ns.PrintError("Сначала выберите объект кнопкой «Ближайший» или из списка личных объектов.")
        return false
    end
    return true
end

local function ParseBoxNumber(box)
    if not box or not box.GetText then return nil end
    return tonumber(((box:GetText() or ""):gsub(",", ".")))
end

-- Same input as ParseBoxNumber, but NaN and infinity count as invalid input.
local function ParseFiniteNumber(box)
    local value = ParseBoxNumber(box)
    if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then
        return nil
    end
    return value
end

local function SyncBoxGroup(list, text, skipBox)
    for _, box in ipairs(list) do
        if box ~= skipBox and box.GetText and box:GetText() ~= text then
            box._nnSyncing = true
            box:SetText(text)
            box._nnSyncing = false
        end
    end
end

local function BindSyncedBox(list, box, initialValue, onChanged)
    if not box then return end
    box:SetText(initialValue or "")
    table.insert(list, box)
    if box.HookScript then
        box:HookScript("OnTextChanged", function(self)
            if self._nnSyncing then return end
            local val = self:GetText() or ""
            onChanged(val, self)
        end)
    end
end

local function SetStepText(val, sourceBox)
    stepValueText = tostring(val or "1")
    SyncBoxGroup(Ui.stepBoxes, stepValueText, sourceBox)
end

local function SetRotText(val, sourceBox)
    rotValueText = tostring(val or "15")
    SyncBoxGroup(Ui.rotBoxes, rotValueText, sourceBox)
end

local function SetScaleText(val, sourceBox)
    scaleValueText = tostring(val or "1")
    SyncBoxGroup(Ui.scaleBoxes, scaleValueText, sourceBox)
end

local function SetEntryText(val, sourceBox, name)
    entryValueText, entryName = tostring(val or ""), name
    SyncBoxGroup(Ui.entryBoxes, entryValueText, sourceBox)
    RefreshTemplateActions()
end

local function TemplateEntry(value)
    local entry = tonumber(value)
    if entry and entry > 0 and entry <= 4294967295 and entry == math.floor(entry) then return entry end
end

function _G.NobleNextGobMover.SelectTemplate(entry, name)
    entry = TemplateEntry(entry)
    if not entry then return false end
    SetEntryText(tostring(entry), nil, name)
    PushRecentRecord({ entry = entry, name = name, kind = "lookup" })
    return true
end

local function SetSearchText(value, sourceBox)
    searchValueText = tostring(value or "")
    SyncBoxGroup(Ui.searchBoxes, searchValueText, sourceBox)
end

local function SendWorldCommand(cmd, tag)
    -- Canonical server chat command: exactly one leading dot. Call sites below
    -- spell the dot explicitly; this guard keeps external/dynamic callers honest.
    cmd = tostring(cmd or ""):match("^%s*(.-)%s*$")
    if not cmd or cmd == "" then return false end
    cmd = cmd:gsub("^[%./]+", "")
    if cmd == "" then return false end
    cmd = "." .. cmd
    if ns.EnqueueCommand then
        return ns.EnqueueCommand(cmd, { tag = tag or "gobmover:cmd" }) ~= nil
    elseif ns.RunGmCommand then
        return ns.RunGmCommand(cmd)
    end
    ns.PrintError("RunGmCommand недоступен.")
    return false
end

-- A later response (even for the same GUID) cannot revive a superseded selection.
function _G.NobleNextGobMover.RequestTarget(guid)
    local expected = SpawnId(guid)
    if guid ~= nil and not expected then return false end
    if collectionTarget then ClearCollectionTarget() end
    selectionSequence = selectionSequence % 2147483647 + 1
    local request = { id = selectionSequence, guid = expected }
    pendingSelection = request
    activeGuid, activeName, activeEntry, activeServerPhaseId = 0, "?", nil, 0
    if ns.SelectionContext and ns.SelectionContext.ClearGo then ns.SelectionContext.ClearGo() end
    if _G.NobleNextGobMover._nameLabel then _G.NobleNextGobMover._nameLabel:SetText("Выбор объекта...") end
    SyncTargetPresentation()
    local function expire()
        if pendingSelection ~= request then return end
        pendingSelection = nil
        if _G.NobleNextGobMover._nameLabel then _G.NobleNextGobMover._nameLabel:SetText("Цель не выбрана") end
        SyncTargetPresentation()
        ns.PrintError("Выбор объекта не подтверждён. Выберите объект ещё раз.")
    end
    if not SendWorldCommand(string.format(".movego %s %d", tostring(expected or 0), request.id), "gobmover:select") then
        expire()
        return false
    end
    C_Timer.After(8, expire)
    return true
end

--- Relative movement and rotation: AIO for one object, native command for a group.
--- cs_gobject.cpp exposes only absolute .gobject move / .gobject turn; it has
--- no delta nudge/rotate for a single object, so the client cannot compute the
--- transform itself. Group mode has native nudge/rotate/scale commands.
local function CallEdit(objectMethod, groupBuilder, ...)
    if not RequireTarget() then return end
    for i = 1, select("#", ...) do
        local value = select(i, ...)
        if not (objectMethod == "Nudge" and i == 1) then
            if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then
                ns.PrintError("Введите число. Для дробной части можно использовать точку или запятую.")
                return
            end
        end
    end
    if editMode == "object" then
        ns.AIOHandle(AIO_HANDLER, objectMethod, activeGuid, ...)
        return
    end
    local cmd = groupBuilder(activeGuid, ...)
    if not cmd or cmd == "" then
        ns.PrintError("Group mode: команда не собрана.")
        return
    end
    SendWorldCommand(cmd, "gobmover:group")
end

local function TargetNearestGo()
    _G.NobleNextGobMover.RequestTarget(nil)
end

local function PickNearbyGo()
    return ns.GobObjectSearch.OpenNearby()
end

_G.NobleNextGobMover.OpenNearby = PickNearbyGo

local function SelectedWorldGuid(allowGroup)
    if collectionTarget or pendingSelection or (editMode ~= "object" and not allowGroup) then return nil end
    return SpawnId(activeGuid)
end

local function ResolveDesiredEntry(box)
    local raw = box and (box:GetText() or "") or ""
    local entry = activeEntry
    if raw:find("%S") then
        if not raw:match("^%s*%d+%s*$") then return nil end
        entry = tonumber(raw)
    elseif not SelectedWorldGuid() then
        return nil
    end
    return TemplateEntry(entry)
end

RefreshTemplateActions = function()
    for _, row in ipairs(Ui.templateActions) do
        local entry = ResolveDesiredEntry(row.box)
        local enabled = entry ~= nil
        row.spawn:SetEnabled(enabled)
        row.temp:SetEnabled(enabled)
        row.match:SetEnabled(enabled)
        if (row.box:GetText() or ""):find("%S") then
            local name = entryName and entryName ~= "" and entryName ~= "?" and entryName
            row.hint:SetText(entry and (name or "Поставить по указанному Entry") or "Нужен целый Entry от 1 до 4294967295")
        else
            row.hint:SetText(entry and ("Из цели - Entry " .. entry) or "Введите Entry или найдите шаблон")
        end
    end
end

local function SpawnEntryGo(entry, isTemp)
    if not (ns.Access and ns.Access.Allows(2)) then return end
    if not entry then
        ns.PrintError("Введите целый Entry GO от 1 до 4294967295 или очистите поле и выберите объект с известным Entry.")
        return
    end
    if isTemp then
        SendWorldCommand(".gobject add temp " .. tostring(entry), "gobmover:addtemp")
    else
        SendWorldCommand(".gobject add " .. tostring(entry), "gobmover:add")
    end
end

local function MatchDecorModel(box)
    if not (ns.Access and ns.Access.Allows(2)) then return end
    local entry = ResolveDesiredEntry(box)
    if not entry then
        ns.PrintError("Введите целый Entry GO от 1 до 4294967295 или очистите поле и выберите объект с известным Entry.")
        return
    end
    SendWorldCommand(string.format(".gdecor match %.0f", entry), "gobmover:match")
end

local function LookupObjectsByQuery(box)
    local raw = box and box.GetText and box:GetText() or entryValueText or ""
    raw = tostring(raw):match("^%s*(.-)%s*$") or ""
    return ns.GobObjectSearch.Open(raw)
end

local function ConfirmWorldAction(action, guid)
    guid = SpawnId(guid)
    local function available()
        local packets = ns.GobGroupPackets
        local caps = packets and packets.GetCapsMap and packets.GetCapsMap()
        return ns.Access and ns.Access.Allows(2) and (not caps or caps["gobject." .. action] ~= false)
    end
    if not available() then return ns.PrintError("Нет доступа к действию с объектом.") end
    if not guid or SelectedWorldGuid(true) ~= guid then
        ns.PrintError("Сначала выберите объект в мире.")
        return
    end
    local deleting = action == "delete"
    local popup = deleting and "NOBLENEXT_GOBMOVER_DELETE" or "NOBLENEXT_GOBMOVER_ACTIVATE"
    if StaticPopup_Visible and (StaticPopup_Visible("NOBLENEXT_GOBMOVER_DELETE") or StaticPopup_Visible("NOBLENEXT_GOBMOVER_ACTIVATE")) then
        return ns.PrintError("Завершите предыдущее подтверждение.")
    end
    local request = { mode = editMode }
    Ui.worldConfirmation = request
    local function clear()
        if Ui.worldConfirmation == request then Ui.worldConfirmation = nil end
    end
    StaticPopupDialogs[popup] = {
        text = "%s",
        button1 = deleting and (DELETE or "Удалить") or "Активировать",
        button2 = CANCEL or NO,
        OnAccept = function()
            if Ui.worldConfirmation ~= request then return end
            clear()
            if not available() or SelectedWorldGuid(true) ~= guid or editMode ~= request.mode then
                return ns.PrintError("Цель, режим или права изменились. Проверьте выбор.")
            end
            SendWorldCommand(".gobject " .. action .. " " .. tostring(guid), "gobmover:" .. action)
        end,
        OnCancel = clear,
        OnHide = clear,
        timeout = 30,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
    local question = deleting and "Навсегда удалить объект %s (GUID %s) из мира?" or "Активировать объект %s (GUID %s)?"
    StaticPopup_Show(popup, question:format(activeName, tostring(guid)))
end

local function OpenInGobGroup()
    if not RequireTarget() then return end
    if ns.GobGroupPanel and ns.GobGroupPanel.SetObjectGuid then
        ns.GobGroupPanel.SetObjectGuid(activeGuid)
    end
    if ns.ShowModule then
        ns.ShowModule("GobGroup")
    end
end

local function SetEditMode(mode)
    editMode = (mode == "group") and "group" or "object"
    -- Group editing is a world-GO mode; the collection panel edits single objects.
    if editMode == "group" and collectionTarget then ClearCollectionTarget() end
    for _, pair in ipairs(Ui.modeButtons) do
        if pair.objectBtn and pair.objectBtn.SetActiveState then
            pair.objectBtn:SetActiveState(editMode == "object")
        end
        if pair.groupBtn and pair.groupBtn.SetActiveState then
            pair.groupBtn:SetActiveState(editMode == "group")
        end
        if pair.toggleBtn then
            pair.toggleBtn:SetText(editMode == "group" and "Режим: Группа" or "Режим: Объект")
            SetGobIcon(pair.toggleBtn, editMode == "group" and "Group" or "Object",
                editMode == "group" and "Режим: группа" or "Режим: объект", pair.toggleBtn.actionIconSize,
                "Переключить редактирование одиночного объекта или всей группы.")
            if pair.toggleBtn.SetActiveState then
                pair.toggleBtn:SetActiveState(true)
            end
        end
        if pair.hint then
            if editMode == "object" then
                pair.hint:SetText("Шаг зависит от направления взгляда персонажа. Размер 1 - исходный.")
            else
                pair.hint:SetText("Сдвиг и поворот всей группы. Размер 1,1 увеличит группу на 10%.")
            end
        end
    end
    for _, lbl in ipairs(Ui.scaleLabels) do
        lbl:SetText(editMode == "group" and "Множитель:" or "Размер:")
    end
    if SyncTargetPresentation then
        SyncTargetPresentation()
    end
end

-- A member GUID is enough. Never substitute the typed entry, the previous
-- selection or an object from the legacy collection for a world spawn.
local function DecorGroupTarget()
    local editor = ns.Properties
    if not editor or type(editor.OpenGroupTools) ~= "function" or not editor.GroupToolsContext
        or not ns.Access or not ns.Access.Allows(2) then return end
    local serial, _, busy, groups = editor.GroupToolsContext()
    if not serial or not groups then return end
    if busy then return editor end
    return editor, SelectedWorldGuid(true)
end

local function RefreshDecorGroupButtons()
    local editor, guid = DecorGroupTarget()
    for _, button in ipairs(Ui.decorGroupButtons) do
        button:SetShown(editor ~= nil)
        button:SetEnabled(guid ~= nil)
    end
end

SyncTargetPresentation = function()
    local world = SelectedWorldGuid(true) ~= nil
    local editable = world or collectionTarget ~= nil
    for _, button in ipairs(Ui.worldGuidButtons) do
        button:SetEnabled(world and editMode == "object")
    end
    for _, button in ipairs(Ui.worldActions) do
        button:SetEnabled(world)
    end
    for _, button in ipairs(Ui.transformButtons) do
        button:SetEnabled(editable)
    end
    for _, button in ipairs(Ui.resetButtons) do
        button:SetEnabled(editable and editMode == "object")
    end
    RefreshDecorGroupButtons()
    RefreshTemplateActions()
    RefreshHistoryActions()
    for _, button in ipairs(Ui.duplicateButtons) do
        button:SetEnabled(world and ResolveDesiredEntry(nil) ~= nil)
    end
    -- Collection mode uses the same header slot: "Коллекция: <name>" plus the
    -- current rotation, because a collection object is not a world GO yet.
    if collectionTarget then
        local function cleanDeg(v)
            v = tonumber(v) or 0
            return math.abs(v) < 0.5 and 0 or v
        end
        local name = tostring(collectionTarget.name or "?")
        local subInfo = string.format("Поворот: %.0f / %.0f / %.0f",
            cleanDeg(collectionTarget.yaw),
            cleanDeg(collectionTarget.pitch),
            cleanDeg(collectionTarget.roll))
        local shortTitle = "Коллекция: " .. name
        if _G.NobleNextGobMover._nameLabel then
            _G.NobleNextGobMover._nameLabel:SetText(shortTitle)
            if _G.NobleNextGobMover._detailLabel then _G.NobleNextGobMover._detailLabel:SetText(subInfo) end
            if _G.NobleNextGobMover._nameLabel.SetTextColor then
                _G.NobleNextGobMover._nameLabel:SetTextColor(0.55, 0.85, 1)
            end
        end
        for _, lbl in ipairs(Ui.targetLabels) do
            lbl:SetText(shortTitle)
        end
        for _, lbl in ipairs(Ui.subTargetLabels) do
            lbl:SetText(subInfo)
        end
        return
    end

    local hasTarget = tonumber(activeGuid) and tonumber(activeGuid) > 0
    local model = tostring(activeName or "?")
    local shortTitle = hasTarget
        and (model:match("([^/\\]+)$") or model)
        or (pendingSelection and "Выбор объекта..." or "Цель не выбрана")
    local subInfo = hasTarget
        and string.format("GUID: %s%s  |  Фаза: %s  |  %s",
            tostring(activeGuid),
            activeEntry and ("  |  Entry: " .. tostring(activeEntry)) or "",
            tostring(activeServerPhaseId or 0),
            editMode == "group" and "ГРУППА" or "ОБЪЕКТ")
        or (pendingSelection and "Ждём подтверждения от сервера." or "Выберите ближайший объект или найдите его на радаре.")

    if _G.NobleNextGobMover._nameLabel then
        local text = hasTarget and ("GUID " .. activeGuid .. "   /   " .. shortTitle)
            or shortTitle
        _G.NobleNextGobMover._nameLabel:SetText(text)
        if _G.NobleNextGobMover._detailLabel then
            _G.NobleNextGobMover._detailLabel:SetText(hasTarget and model or subInfo)
        end
        if _G.NobleNextGobMover._nameLabel.SetTextColor then
            _G.NobleNextGobMover._nameLabel:SetTextColor(hasTarget and 0.72 or 1, hasTarget and 0.88 or 0.68, hasTarget and 0.67 or 0.30)
        end
    end

    for _, lbl in ipairs(Ui.targetLabels) do
        lbl:SetText(shortTitle)
    end
    for _, lbl in ipairs(Ui.subTargetLabels) do
        lbl:SetText(subInfo)
    end
end

-- Diagonal steps are sent as two cardinal nudges: the collection server handler
-- only knows the six axial directions.
local collectionDiagonalSplit = {
    FL = { "F", "L" }, FR = { "F", "R" },
    BL = { "B", "L" }, BR = { "B", "R" },
}

local function TriggerNudge(dir, stepBox)
    if collectionTarget then
        local step = ParseFiniteNumber(stepBox)
        if not step then
            ns.PrintError("Введите число. Для дробной части можно использовать точку или запятую.")
            return
        end
        local send = collectionTarget.onNudge
        if not send then return end
        local split = collectionDiagonalSplit[dir]
        if split then
            send(split[1], step)
            send(split[2], step)
        else
            send(dir, step)
        end
        return
    end
    CallEdit("Nudge", function(guid, d, step)
        return string.format(".gobject group nudge %s %s %s", tostring(guid), d, tostring(step))
    end, dir, ParseBoxNumber(stepBox))
end

local function TriggerYaw(sign, rotBox)
    local step = ParseFiniteNumber(rotBox)
    if collectionTarget then
        if not step then
            ns.PrintError("Введите число. Для дробной части можно использовать точку или запятую.")
            return
        end
        if collectionTarget.onRotate then
            collectionTarget.onRotate(sign * step, 0, 0)
        end
        return
    end
    CallEdit("RotateYaw", function(guid, deg)
        return string.format(".gobject group rotate %s %s", tostring(guid), tostring(deg))
    end, step and (sign * step))
end

local function TriggerTilt(dPitchSign, dRollSign, rotBox)
    local step = ParseFiniteNumber(rotBox)
    local pitch = (dPitchSign ~= 0) and (step and (dPitchSign * step)) or 0
    local roll = (dRollSign ~= 0) and (step and (dRollSign * step)) or 0
    if collectionTarget then
        if not step then
            ns.PrintError("Введите число. Для дробной части можно использовать точку или запятую.")
            return
        end
        if collectionTarget.onRotate then
            collectionTarget.onRotate(0, pitch, roll)
        end
        return
    end
    CallEdit("Tilt", function(guid, p, r)
        return string.format(".gobject group rotate %s 0 %s %s", tostring(guid), tostring(p), tostring(r))
    end, pitch, roll)
end

local function TriggerScale(scaleBox)
    local size = ParseBoxNumber(scaleBox)
    if collectionTarget then
        if not (size and size > 0 and size < math.huge) then
            ns.PrintError("Введите положительный размер. Для дробной части можно использовать точку или запятую.")
            return
        end
        if collectionTarget.onScale then collectionTarget.onScale(size) end
        return
    end
    if not RequireTarget() then return end
    if not (size and size > 0 and size < math.huge) then
        ns.PrintError("Введите положительный размер. Для дробной части можно использовать точку или запятую.")
        return
    end
    if editMode == "object" and size > 1000000 then
        ns.PrintError("Размер объекта не может превышать 1000000.")
        return
    end
    local command = editMode == "object" and ".gobject set scale" or ".gobject group scale"
    SendWorldCommand(string.format("%s %s %.9g", command, tostring(activeGuid), size), "gobmover:scale")
end

local function TriggerResetRotation()
    if collectionTarget then
        if collectionTarget.onResetRotation then collectionTarget.onResetRotation() end
        return
    end
    if not RequireTarget() then return end
    if editMode ~= "object" then
        ns.PrintError("Сброс поворота доступен только в режиме «Объект».")
        return
    end
    SendWorldCommand(".gobject turn " .. tostring(activeGuid) .. " 0 0 0", "gobmover:turn")
end

local directionIcons = {
    F = "Forward", B = "Backward", L = "Left", R = "Right",
    FL = "ForwardLeft", FR = "ForwardRight", BL = "BackLeft", BR = "BackRight",
}
local directionHints = {
    F = "От себя", B = "К себе", L = "Влево", R = "Вправо",
    FL = "От себя влево", FR = "От себя вправо", BL = "К себе влево", BR = "К себе вправо",
}

local captionTones = {
    Select = "info", Info = "info", Inspect = "info", Search = "info", Radar = "editor",
    Spawn = "create", SpawnTemporary = "create", Duplicate = "create",
    Teleport = "move", Pull = "move", ObjectGroup = "convert", Delete = "danger", Activate = "danger",
}

local function GobCaption(button, text, width, envelope, shortText)
    local caption = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    caption:SetPoint("TOP", button, "BOTTOM", 0, -2)
    caption:SetWidth(width)
    caption:SetHeight(12)
    caption:SetWordWrap(false)
    caption:SetJustifyH("CENTER")
    caption:SetText(text)
    local tone = captionTones[button.actionIconKey]
    if tone and ns.SetActionTone then
        local function paint()
            if button:IsEnabled() then
                ns.SetActionTone(caption, tone)
            else
                caption:SetTextColor(0.6, 0.6, 0.6)
            end
        end
        button:HookScript("OnEnable", paint)
        button:HookScript("OnDisable", paint)
        paint()
    end
    if envelope then
        local frame = CreateFrame("Frame", nil, button:GetParent())
        frame:SetSize(width, (button.actionIconSize or button:GetHeight()) + 16)
        button:ClearAllPoints()
        button:SetPoint("TOP", frame, "TOP", 0, 0)
        button.captionFrame = frame
        button.captionLabel, button.captionText, button.captionShort = caption, text, shortText
        button.captionWidth, button.captionIconSize = width, button.actionIconSize
    end
    return caption
end

local function HeightBadge(parent, above, offset)
    local badge = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    badge:SetSize(34, 20)
    badge:SetPoint("CENTER", above, "BOTTOM", 0, offset)
    if NNL.Theme and NNL.Theme.Apply then NNL.Theme.Apply(badge, "input") end
    local text = ns.CreateNGLabel(badge, "Ось Z")
    text:SetPoint("CENTER", badge, "CENTER", 0, 0)
    return badge
end

local function CreateScaleIcon(parent, scaleBox, direction, size)
    local title = direction > 0 and "Масштаб +" or "Масштаб -"
    local button = NNL.Widgets.CreateButton(parent, { text = title })
    SetGobIcon(button, direction > 0 and "ScaleUp" or "ScaleDown", title, size,
        "Изменить поле размера на 0.1. Для применения нажмите «Применить».")
    button:SetScript("OnClick", function()
        local value = ParseBoxNumber(scaleBox)
        if not value or value <= 0 then return end
        SetScaleText(string.format("%.2f", math.max(0.01, value + direction * 0.1)))
    end)
    return button
end

local function MakeGobBtn(parent, text, width, height, style, onClick, tooltip, tone)
    local btn = NNL.Widgets.CreateButton(parent, {
        text = text,
        width = width or 90,
        height = height or 22,
        style = style,
        tooltip = tooltip,
        onClick = onClick,
    })
    if tone and ns.SetActionTone then ns.SetActionTone(btn, tone) end
    if onClick and btn and btn.SetScript then
        btn:SetScript("OnClick", onClick)
    end
    return btn
end

local function MakeWorkshopButton(parent)
    return MakeGobBtn(parent, "Декорации", 126, 26, "primary", function()
        if type(ns.OpenWorldWorkshop) == "function" then
            return ns.OpenWorldWorkshop()
        end
        ns.PrintError("Раздел «Декорации» недоступен. Обновите NobleNext и перезагрузите интерфейс.")
    end, "Открыть инструменты декора без замены выбранного объекта.", "editor")
end

local function MakeLayersButton(parent, compact)
    local button = MakeGobBtn(parent, compact and "Слои" or "Слои объекта", compact and 76 or 116, 24, nil, function()
        local guid = SelectedWorldGuid()
        if not guid or not (ns.Access and ns.Access.Allows(2)) then return end
        if ns.PhaseLayers and ns.PhaseLayers.Open then return ns.PhaseLayers.Open("gameobject", guid) end
        ns.PrintError("Окно слоёв недоступно.")
    end, "Выберите объект в мире и откройте его слои видимости в режиме «Объект».", "editor")
    table.insert(Ui.worldGuidButtons, button)
    return button
end

local function MakeFillEntryButton(parent)
    local button = MakeGobBtn(parent, "Из цели", 72, 24, nil, function()
        local entry = ResolveDesiredEntry(nil)
        if entry then SetEntryText(tostring(entry), nil, activeName) end
    end, "Скопировать Entry выбранного объекта в поле шаблона без установки.", "info")
    table.insert(Ui.duplicateButtons, button)
    return button
end

local function MakeDecorMatchButton(parent, box, size)
    local button = MakeGobBtn(parent, "Декор", size, size, nil, function()
        MatchDecorModel(box)
    end)
    SetGobIcon(button, "Inspect", "Проверить модель GO в каталоге декора", size,
        "Поиск по файлу модели указанного Entry или выбранного GO. Для замены нажмите «В декор». У объектов .collection свой редактор.")
    return button
end

local function MakeEditGoButton(parent)
    local button = MakeGobBtn(parent, "Правка GO", 90, 20, nil, function()
        local guid = SelectedWorldGuid()
        if guid and ns.Access and ns.Access.Allows(2) then
            SendWorldCommand(".gdecor editgo " .. tostring(guid), "gobmover:editgo")
        end
    end)
    if ns.SetActionTone then ns.SetActionTone(button, "move") end
    NNL.Widgets.SetTooltip(button, "Правка своего постоянного GO", {
        "Включите .gm on и .worldsettings. Если редактор открыт, закройте его через /nnplot off.",
        "После подтверждения откройте «Декорации» и нажмите «Редактор декора» для одной правки.",
        "GO сохранит свой GUID. Отмена через .gdecor endgo.",
    })
    table.insert(Ui.worldGuidButtons, button)
    return button
end

local function MakeFromGoButton(parent)
    local button = MakeGobBtn(parent, "В декор", 84, 20, nil, function()
        local guid = SelectedWorldGuid(true)
        if not guid or not ns.Access or not ns.Access.Allows(2) then return end
        local editor = ns.Properties
        if not editor or type(editor.WorldDecorCommand) ~= "function" then
            ns.PrintError("Обновите NobleNext для перевода GO в декор.")
            return
        end
        -- Freeze the selected GUID and scope before opening the plot confirmation.
        local scope = editMode == "group" and " group" or ""
        editor.WorldDecorCommand("fromgo " .. tostring(guid) .. scope, true)
    end)
    if ns.SetActionTone then ns.SetActionTone(button, "convert") end
    NNL.Widgets.SetTooltip(button, "Заменить свои объекты декором", {
        "«Объект» заменит одиночный GO. «Группа» заменит всю группу выбранного GO.",
        "Включите .worldsettings и закройте редактор через /nnplot off.",
        "Для служебного GO включите .gm on. Для возврата личного декора используйте .gm off.",
        "Подходят модели M2 без действий. В режиме ГМ также доступны пассивные WMO.",
        "Перед подтверждением проверьте GUID и режим.",
        "Спавны будут удалены. Положение, поворот и размер сохранятся.",
        "У декора восстановятся прежние связи. В обычной группе GO предметы прикрепятся к корню.",
    })
    table.insert(Ui.worldActions, button)
    return button
end

local function MakeDecorGroupButton(parent, compact)
    local button = MakeGobBtn(parent, compact and "Связи" or "Группы декора", compact and 58 or 126, 22, nil, function()
        local editor, guid = DecorGroupTarget()
        if guid then editor.OpenGroupTools("go", tostring(guid)) end
    end)
    if ns.SetActionTone then ns.SetActionTone(button, "convert") end
    NNL.Widgets.SetTooltip(button, "Группы и шаблоны декора", {
        "Открыть инструменты всей группы выбранного GO по GUID спавна.",
        "Проверьте состав и связи перед преобразованием или созданием шаблона.",
    })
    table.insert(Ui.decorGroupButtons, button)
    if #Ui.decorGroupButtons == 1 and ns.Properties and ns.Properties.OnGroupToolsContextChanged then
        ns.Properties.OnGroupToolsContextChanged(RefreshDecorGroupButtons)
    end
    RefreshDecorGroupButtons()
    return button
end

local function MakeDuplicateGoButton(parent, size)
    local button = MakeGobBtn(parent, "Дубль", size, size, nil, function()
        SpawnEntryGo(ResolveDesiredEntry(nil), false)
    end)
    SetGobIcon(button, "Duplicate", "Поставить ещё один GO у ног", size,
        "Используется шаблон выбранного объекта. Поле Entry, поворот и масштаб исходного GO не учитываются.")
    table.insert(Ui.duplicateButtons, button)
    return button
end

local function BuildPresetChips(parent, presets, x, y, chipW, chipH, onSelect)
    local prev, buttons = nil, {}
    for _, item in ipairs(presets) do
        local label = type(item) == "table" and item[1] or tostring(item)
        local val = type(item) == "table" and item[2] or tostring(item)
        local btn = MakeGobBtn(parent, label, chipW or 36, chipH or 20, "ghost", function()
            onSelect(val)
        end)
        if not prev then
            btn:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
        else
            btn:SetPoint("LEFT", prev, "RIGHT", 3, 0)
        end
        prev = btn
        buttons[#buttons + 1] = btn
    end
    return buttons
end

-- ---------------------------------------------------------------------------
-- Epsilon-style Floating Mini-Windows Suite (Lazy Creation)
-- ---------------------------------------------------------------------------
local MiniSuite = {
    toolbox = nil,
    inspector = nil,
    search = nil,
    history = nil,
}

-- Reuse the common row layout: narrow palettes wrap instead of clipping.
local function MiniRow(parent, controls, y, inset)
    inset = inset or 8
    local row, compact = {}, CompactMapper()
    local captionRow = controls[1] and controls[1].captionFrame
    local gap, cellWidth = 4, nil
    if captionRow and compact then
        inset, gap = 4, 2
        -- Keep the two six-button strips aligned. Narrower palettes wrap at 40.
        cellWidth = math.max(40, math.floor((parent:GetWidth() - 2 * inset - (#controls - 1) * gap) / #controls))
    end
    for _, control in ipairs(controls) do
        if control.captionFrame then
            local size = compact and (cellWidth >= 43 and 32 or 24) or control.captionIconSize
            NNL.Widgets.SetActionIcon(control, control.actionIconKey,
                {size=size, title=control.actionIconTitle, detail=control.actionIconDetail})
            local width = cellWidth and math.min(cellWidth, control.captionWidth) or control.captionWidth
            control.captionFrame:SetSize(width, size + 16)
            local label = control.captionLabel
            label:SetWidth(width)
            label:SetText(control.captionText)
            if control.captionShort and label:GetUnboundedStringWidth() > width - 2 then
                label:SetText(control.captionShort)
            end
        end
        control:SetHeight(control.actionIconSize or 22)
        row[#row+1] = control.captionFrame or control
    end
    return -NNL.Layout.PlaceRow(row, parent, inset, -y, gap, parent:GetWidth() - inset, "center") + 6
end

local function FitMiniSections(win, sections, footer, footerVisible)
    local body = win:GetContent()
    local lastWidth, arranging
    function win:Relayout(force)
        local width = body:GetWidth()
        if arranging or width <= 0 or (not force and width == lastWidth) then return end
        arranging, lastWidth = true, width
        local y = 6
        for _, section in ipairs(sections) do
            -- Optional sections (the collection action strip) are created on first
            -- use and stay out of the flow while hidden, so the palette keeps its
            -- usual height until a collection object is actually edited.
            local visible = (not section.visible) or section.visible()
            local frame = section.frame
            if visible and not frame and section.getFrame then
                frame = section.getFrame()
                section.frame = frame
            end
            if frame then frame:SetShown(visible) end
            if visible and frame then
                frame:ClearAllPoints()
                frame:SetPoint("TOPLEFT", body, "TOPLEFT", 6, -y)
                frame:SetPoint("TOPRIGHT", body, "TOPRIGHT", -6, -y)
                if section.layout then frame:SetHeight(section.layout(frame)) end
                y = y + frame:GetHeight() + 6
            end
        end
        if footer then
            local showFooter = (not footerVisible) or footerVisible()
            for _, btn in ipairs(footer) do
                if btn and btn.SetShown then btn:SetShown(showFooter) end
            end
            if showFooter then y = MiniRow(body, footer, y, 6) end
        end
        self:SetContentHeight(y)
        arranging = false
    end
    body:HookScript("OnSizeChanged", function() win:Relayout() end)
    win:Relayout()
end

-- Collection action strip status line. It is only refreshed when the strip exists,
-- so a collection response never builds the palette on its own.
local function RefreshCollectionBar()
    local tb = MiniSuite.toolbox
    if not tb or not tb.collectionStatusLabel then return end
    tb.collectionBar.collectionPickUp:SetShown(collectionTarget ~= nil and type(collectionTarget.onPickUp) == "function")
    tb.collectionStatusLabel:SetText(collectionStatusText)
    if tb.collectionStatusLabel.SetTextColor then
        if collectionStatusText == "" then
            tb.collectionStatusLabel:SetTextColor(0.8, 0.8, 0.8)
        elseif collectionStatusError then
            tb.collectionStatusLabel:SetTextColor(1, 0.35, 0.35)
        else
            tb.collectionStatusLabel:SetTextColor(0.4, 1, 0.4)
        end
    end
end

-- Compact strip under the movement sections: «Переставить», «В коллекцию», «Готово».
-- It is built the first time a collection object reaches the panel; the reticle
-- button must stay a protected spell button, so a plain button is the fallback when
-- the template cannot be created (combat or a minimal test stub).
local function EnsureCollectionBar()
    local tb = MiniSuite.toolbox
    if not tb then return nil end
    if tb.collectionBar then return tb.collectionBar end
    local body = tb:GetContent()
    if not body then return nil end

    local section = CreateFrame("Frame", nil, body, "BackdropTemplate")
    if NNL.Theme and NNL.Theme.Apply then NNL.Theme.Apply(section, "card") end
    section:SetWidth(math.max(240, (body.GetWidth and body:GetWidth() or 280) - 12))
    section:Hide()

    local status = ns.CreateNGLabel(section, "")
    status:SetJustifyH("LEFT")
    if status.SetWordWrap then status:SetWordWrap(false) end
    status:SetTextColor(0.8, 0.8, 0.8)

    local moveButton
    -- The protected reticle button (and its spell attributes) can only be built
    -- outside combat; style it with NobleNextLib instead of red UIPanelButtonTemplate.
    local inCombat = type(InCombatLockdown) == "function" and InCombatLockdown()
    if not inCombat and type(CreateFrame) == "function" then
        local ok, created = pcall(CreateFrame, "Button", nil, section, "SecureActionButtonTemplate,BackdropTemplate")
        if ok and created then moveButton = created end
    end
    if moveButton then
        if moveButton.SetSize then moveButton:SetSize(88, 22) end
        if NNL.Theme and NNL.Theme.Apply then NNL.Theme.Apply(moveButton, "button") end
        if moveButton.SetNormalFontObject then moveButton:SetNormalFontObject("GameFontHighlightSmall") end
        if moveButton.SetText then moveButton:SetText("Переставить") end
        if moveButton.RegisterForClicks then moveButton:RegisterForClicks("AnyUp", "AnyDown") end
        if moveButton.SetAttribute then
            moveButton:SetAttribute("type", "spell")
            moveButton:SetAttribute("spell", 1500021)
        end
        moveButton:SetScript("PreClick", function(_, _, down)
            if down ~= false and collectionTarget and collectionTarget.onPrepareMove then
                collectionTarget.onPrepareMove()
            end
        end)
        moveButton:SetScript("OnEnter", function(self)
            if collectionTarget and collectionTarget.onShowModel then
                collectionTarget.onShowModel()
            end
            if GameTooltip and GameTooltip.SetOwner then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine("Прицел по земле: объект переедет в указанное место", 1, 0.82, 0, true)
                GameTooltip:Show()
            end
        end)
        moveButton:SetScript("OnLeave", function()
            if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
        end)
    else
        moveButton = MakeGobBtn(section, "Переставить", 88, 22, nil, function()
            if collectionTarget and collectionTarget.onPrepareMove then
                collectionTarget.onPrepareMove()
            end
        end, "Прицел по земле: объект переедет в указанное место")
    end

    local pickUpButton = MakeGobBtn(section, "В коллекцию", 88, 22, nil, function()
        if collectionTarget and collectionTarget.onPickUp then collectionTarget.onPickUp() end
    end, "Убрать объект из мира и вернуть его в коллекцию")

    local doneButton = MakeGobBtn(section, "Готово", 58, 22, "ghost", function()
        ClearCollectionTarget()
        if MiniSuite.toolbox then MiniSuite.toolbox:Hide() end
    end, "Закрыть режим коллекции")

    section.collectionStatus = status
    section.collectionMove = moveButton
    section.collectionPickUp = pickUpButton
    section.collectionDone = doneButton
    tb.collectionBar = section
    tb.collectionStatusLabel = status
    return section
end

local function ConfirmedHistoryGuid()
    local row = Ui.selectedHistoryRow
    local guid = SelectedWorldGuid(true)
    if guid and row and guid == SpawnId(row.guid) then return guid end
end

RefreshHistoryActions = function()
    local history = MiniSuite.history
    if not history then return end
    local row = Ui.selectedHistoryRow
    local hasGuid = SpawnId(row and row.guid) ~= nil
    history.selectButton:SetEnabled(hasGuid)
    history.spawnButton:SetEnabled(TemplateEntry(row and row.entry) ~= nil)
    history.goButton:SetEnabled(hasGuid)
    history.deleteButton:SetEnabled(ConfirmedHistoryGuid() ~= nil)
end

RefreshHistoryView = function()
    if not MiniSuite.history or not MiniSuite.history.list then
        return
    end
    local rows = (Ui.historyMode == "mine") and Ui.mineRows or Ui.historyRows
    local filter = ""
    if MiniSuite.history.filterBox and MiniSuite.history.filterBox.GetText then
        filter = (MiniSuite.history.filterBox:GetText() or ""):lower():match("^%s*(.-)%s*$") or ""
    end
    local out, visibleSelection = {}, nil
    local selected = Ui.selectedHistoryRow
    local selectedGuid = SpawnId(selected and selected.guid)
    for _, row in ipairs(rows or {}) do
        local name = tostring(row.name or "?")
        local guidStr = tostring(row.guid or 0)
        local entryStr = tostring(row.entry or "")
        if filter == ""
            or name:lower():find(filter, 1, true)
            or guidStr:find(filter, 1, true)
            or entryStr:find(filter, 1, true)
        then
            out[#out + 1] = row
            if selected == row or (selectedGuid and selectedGuid == SpawnId(row.guid)) then
                visibleSelection = row
            end
        end
    end
    Ui.selectedHistoryRow = visibleSelection
    RefreshHistoryActions()
    MiniSuite.history.list:SetRows(out)
    if MiniSuite.history.emptyText then
        if #out == 0 then
            MiniSuite.history.emptyText:SetText(
                Ui.historyMode == "mine"
                    and "Личных объектов не найдено. Нажмите «Мои» для обновления."
                    or "История пуста. Нажмите «Рядом» или выберите объект в мире."
            )
            MiniSuite.history.emptyText:Show()
        else
            MiniSuite.history.emptyText:Hide()
        end
    end
    if MiniSuite.history.modeRecentBtn and MiniSuite.history.modeRecentBtn.SetActiveState then
        MiniSuite.history.modeRecentBtn:SetActiveState(Ui.historyMode == "recent")
    end
    if MiniSuite.history.modeMineBtn and MiniSuite.history.modeMineBtn.SetActiveState then
        MiniSuite.history.modeMineBtn:SetActiveState(Ui.historyMode == "mine")
    end
end

-- The floating editor can receive this reply before the main module is built.
function _G.NobleNextGobMover.OnMineList(rows)
    Ui.mineRows = rows or {}
    if Ui.renderMine then Ui.renderMine(Ui.mineRows) end
    RefreshHistoryView()
end

local function EnsureMiniInspector()
    if MiniSuite.inspector then
        return MiniSuite.inspector
    end
    if not NNL.Window or not NNL.Window.CreateMini then
        return nil
    end

    local win = NNL.Window.CreateMini({
        name = "NobleNextGobMiniInspector",
        mapper = true,
        title = "Объект и шаблон",
        icon = "Interface\\Icons\\inv_misc_enggizmos_swissarmy",
        width = 300,
        height = 318,
        strata = "HIGH",
    })
    local body = win:GetContent()

    local infoCard = NNL.Widgets.CreateSection(body, { height = 84, divider = false })
    infoCard:SetPoint("TOPLEFT", body, "TOPLEFT", 6, -6)
    infoCard:SetPoint("TOPRIGHT", body, "TOPRIGHT", -6, -6)
    NNL.Theme.Apply(infoCard, "card")

    local editGo = MakeEditGoButton(infoCard)
    local fromGo = MakeFromGoButton(infoCard)
    local groups = MakeDecorGroupButton(infoCard, true)
    local layers = MakeLayersButton(infoCard, true)
    local workshop = MakeWorkshopButton(infoCard)
    local nameLbl = infoCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    nameLbl:SetPoint("TOPLEFT", infoCard, "TOPLEFT", 8, -7)
    nameLbl:SetPoint("TOPRIGHT", infoCard, "TOPRIGHT", -8, -7)
    nameLbl:SetJustifyH("LEFT")
    nameLbl:SetHeight(14)
    if nameLbl.SetWordWrap then nameLbl:SetWordWrap(false) end
    nameLbl:SetTextColor(1, 0.82, 0)
    table.insert(Ui.targetLabels, nameLbl)

    local subLbl = infoCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    subLbl:SetPoint("TOPLEFT", infoCard, "TOPLEFT", 8, -25)
    subLbl:SetPoint("TOPRIGHT", infoCard, "TOPRIGHT", -8, -25)
    subLbl:SetHeight(28)
    subLbl:SetJustifyH("LEFT")
    if subLbl.SetWordWrap then subLbl:SetWordWrap(true) end
    subLbl:SetTextColor(0.75, 0.78, 0.84)
    table.insert(Ui.subTargetLabels, subLbl)

    -- Scale Card
    local scaleSec = NNL.Widgets.CreateSection(body, { title = "Масштаб", height = 78 })
    scaleSec:SetPoint("TOPLEFT", infoCard, "BOTTOMLEFT", 0, -6)
    scaleSec:SetPoint("TOPRIGHT", infoCard, "BOTTOMRIGHT", 0, -6)

    local scLbl = ns.CreateNGLabel(scaleSec, "Размер:")
    scLbl:SetSize(72, 20)
    scLbl:SetPoint("TOPLEFT", scaleSec, "TOPLEFT", 8, -32)
    table.insert(Ui.scaleLabels, scLbl)

    local scBox = ns.CreateNGEditBox(scaleSec, "GobMover_MiniScale", 58, 20)
    scBox:SetPoint("LEFT", scLbl, "RIGHT", 6, 0)
    BindSyncedBox(Ui.scaleBoxes, scBox, scaleValueText, SetScaleText)

    local scBtn = MakeGobBtn(scaleSec, "Применить", 88, 20, "primary", function()
        TriggerScale(scBox)
    end)
    scBtn:SetPoint("LEFT", scBox, "RIGHT", 6, 0)
    SetGobIcon(scBtn, "Apply", "Применить масштаб", 36, "Применить указанное значение к объекту или группе.")

    local scaleDown = CreateScaleIcon(scaleSec, scBox, -1, 36)
    local scaleUp = CreateScaleIcon(scaleSec, scBox, 1, 36)

    local scaleChips = BuildPresetChips(scaleSec, { "0.5", "0.75", "1", "1.25", "1.5", "2" }, 8, -54, 38, 20, function(v)
        SetScaleText(v)
    end)

    local spawnSec = NNL.Widgets.CreateSection(body, { title = "Установка по шаблону", height = 76 })
    spawnSec:SetPoint("TOPLEFT", scaleSec, "BOTTOMLEFT", 0, -6)
    spawnSec:SetPoint("TOPRIGHT", scaleSec, "BOTTOMRIGHT", 0, -6)

    local enLbl = ns.CreateNGLabel(spawnSec, "Entry:")
    enLbl:SetSize(40, 20)
    enLbl:SetPoint("TOPLEFT", spawnSec, "TOPLEFT", 8, -30)
    local enBox = ns.CreateNGEditBox(spawnSec, "GobMover_MiniEntry", 92, 22)
    enBox:SetPoint("LEFT", enLbl, "RIGHT", 6, 0)
    BindSyncedBox(Ui.entryBoxes, enBox, entryValueText, SetEntryText)

    local fillActiveBtn = MakeFillEntryButton(spawnSec)
    local hint = spawnSec:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hint:SetPoint("BOTTOMLEFT", spawnSec, "BOTTOMLEFT", 8, 6)
    hint:SetPoint("BOTTOMRIGHT", spawnSec, "BOTTOMRIGHT", -8, 6)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(false)

    local spBtn = MakeGobBtn(spawnSec, "Поставить", 60, 20, "primary", function()
        SpawnEntryGo(ResolveDesiredEntry(enBox), false)
    end, "Создать постоянный объект (.gobject add)")
    spBtn:SetPoint("TOPLEFT", spawnSec, "TOPLEFT", 8, -52)

    local tmpBtn = MakeGobBtn(spawnSec, "Врем.", 52, 20, nil, function()
        SpawnEntryGo(ResolveDesiredEntry(enBox), true)
    end, "Временный спавн на 5 мин (.gobject add temp)")
    tmpBtn:SetPoint("LEFT", spBtn, "RIGHT", 4, 0)

    local dupBtn = MakeDuplicateGoButton(spawnSec, 40)
    dupBtn:SetPoint("LEFT", tmpBtn, "RIGHT", 4, 0)

    local decorBtn = MakeDecorMatchButton(spawnSec, enBox, 40)
    decorBtn:SetPoint("LEFT", dupBtn, "RIGHT", 4, 0)

    -- Quick World Operations
    local actSec = NNL.Widgets.CreateSection(body, { title = "Только выбранный объект", height = 74 })
    actSec:SetPoint("TOPLEFT", spawnSec, "BOTTOMLEFT", 0, -6)
    actSec:SetPoint("TOPRIGHT", spawnSec, "BOTTOMRIGHT", 0, -6)

    local goToBtn = MakeGobBtn(actSec, "Тп к GO", 76, 20, nil, function()
        if RequireTarget() then SendWorldCommand(".go gameobject " .. tostring(activeGuid), "gobmover:go") end
    end)
    goToBtn:SetPoint("TOPLEFT", actSec, "TOPLEFT", 8, -28)

    local pullBtn = MakeGobBtn(actSec, "К себе", 76, 20, nil, function()
        if RequireTarget() then SendWorldCommand(".gobject move " .. tostring(activeGuid), "gobmover:movehere") end
    end, "Переместить выбранный объект в координаты персонажа (.gobject move)")
    pullBtn:SetPoint("LEFT", goToBtn, "RIGHT", 4, 0)

    local useBtn = MakeGobBtn(actSec, "Актив.", 80, 20, nil, function()
        if RequireTarget() then ConfirmWorldAction("activate", activeGuid) end
    end, "После подтверждения активировать выбранную дверь или кнопку.")
    useBtn:SetPoint("LEFT", pullBtn, "RIGHT", 4, 0)

    local chkBtn = MakeGobBtn(actSec, "Инфо", 76, 20, nil, function()
        if RequireTarget() then SendWorldCommand(".gobject check " .. tostring(activeGuid), "gobmover:check") end
    end, "Подробности объекта в чат (.gobject check)")
    chkBtn:SetPoint("TOPLEFT", actSec, "TOPLEFT", 8, -50)

    local grpBtn = MakeGobBtn(actSec, "В группу", 76, 20, nil, OpenInGobGroup)
    grpBtn:SetPoint("LEFT", chkBtn, "RIGHT", 4, 0)

    local delBtn = MakeGobBtn(actSec, "Удалить", 80, 20, "danger", function()
        ConfirmWorldAction("delete", activeGuid)
    end)
    delBtn:SetPoint("LEFT", grpBtn, "RIGHT", 4, 0)

    table.insert(Ui.templateActions, { box = enBox, spawn = spBtn, temp = tmpBtn, match = decorBtn, hint = hint })
    table.insert(Ui.transformButtons, scBtn)
    for _, button in ipairs({ goToBtn, pullBtn, useBtn, chkBtn, grpBtn, delBtn }) do
        table.insert(Ui.worldActions, button)
    end
    SetGobIcon(spBtn, "Spawn", "Поставить постоянный GO", 40, "Введите Entry или оставьте поле пустым для шаблона выбранного объекта.")
    SetGobIcon(tmpBtn, "SpawnTemporary", "Поставить временно у ног", 40, "Шаблон из поля Entry или выбранного объекта. Временный объект исчезнет.")
    SetGobIcon(goToBtn, "Teleport", "Телепортироваться к объекту", 40)
    SetGobIcon(pullBtn, "Pull", "Перенести объект к персонажу", 40)
    SetGobIcon(useBtn, "Activate", "Активировать объект", 40, "Проверьте GUID и подтвердите действие.")
    SetGobIcon(chkBtn, "Info", "Информация об объекте в чат", 40)
    SetGobIcon(grpBtn, "Group", "Открыть управление группами", 40, "Подставить GUID выбранного объекта в окно групп.")
    SetGobIcon(delBtn, "Delete", "Удалить объект", 40, "Потребуется подтверждение.")

    local lookupBtn = MakeGobBtn(spawnSec, "Поиск шаблонов", 40, 40, nil, function()
        ns.GobObjectSearch.Open(searchValueText)
    end)
    SetGobIcon(lookupBtn, "Search", "Поиск шаблонов по названию", 40,
        "Найти шаблон для установки. Выбор заполняет поле Entry.")
    local radarBtn = MakeGobBtn(spawnSec, "Радар объектов", 40, 40, nil, PickNearbyGo)
    SetGobIcon(radarBtn, "Radar", "Радар объектов рядом", 40,
        "Объекты текущей фазы в радиусе 50 метров. Выбор меняет текущую цель.")
    for _, entry in ipairs({{spBtn,"Поставить","Спавн"}, {tmpBtn,"Временно","Врем."}, {dupBtn,"Дубль"},
        {decorBtn,"Декор"}, {lookupBtn,"Поиск"}, {radarBtn,"Радар"},
        {goToBtn,"К объекту","К GO"}, {pullBtn,"К себе"}, {useBtn,"Активир.","Акт."},
        {chkBtn,"Инфо"}, {grpBtn,"В группу","Груп."}, {delBtn,"Удалить","Удал."}}) do
        GobCaption(entry[1], entry[2], 70, true, entry[3])
    end

    FitMiniSections(win, {
        {frame = infoCard, layout = function(section)
            local width = section:GetWidth() - 24
            editGo:SetWidth(math.floor(width * 0.37))
            fromGo:SetWidth(math.floor(width * 0.34))
            groups:SetWidth(math.floor(width * 0.29))
            local y = MiniRow(section, {editGo, fromGo, groups}, 56)
            layers:SetWidth(width - workshop:GetWidth() + 4)
            return MiniRow(section, {layers, workshop}, y)
        end},
        {frame = spawnSec, layout = function(section)
            local y = MiniRow(section, {enLbl, enBox, fillActiveBtn}, 32)
            return MiniRow(section, {spBtn, tmpBtn, dupBtn, decorBtn, lookupBtn, radarBtn}, y) + 18
        end},
        {frame = scaleSec, layout = function(section)
            local y = MiniRow(section, {scLbl, scBox, scaleDown, scaleUp, scBtn}, 32)
            return MiniRow(section, scaleChips, y) + 2
        end},
        {frame = actSec, layout = function(section)
            return MiniRow(section, {goToBtn, pullBtn, useBtn, chkBtn, grpBtn, delBtn}, 32) + 2
        end},
    })

    MiniSuite.inspector = win
    SyncTargetPresentation()
    return win
end

local function EnsureMiniSearch()
    if MiniSuite.search then return MiniSuite.search end
    if not NNL.Window or not NNL.Window.CreateMini then return nil end
    local win = NNL.Window.CreateMini({
        name = "NobleNextGobMiniSearch",
        mapper = true, title = "Поиск объектов",
        icon = "Interface\\Icons\\inv_misc_spyglass_03",
        width = 300, height = 120, strata = "HIGH", closeOnEscape = true,
    })
    local section = NNL.Widgets.CreateSection(win:GetContent(), { title = "Название объекта" })
    local searchBox = ns.CreateNGEditBox(section, "GobMover_MiniSearch", 180, 22)
    BindSyncedBox(Ui.searchBoxes, searchBox, searchValueText, SetSearchText)
    local searchButton = MakeGobBtn(section, "Поиск объектов", 32, 32, nil, function()
        LookupObjectsByQuery(searchBox)
    end)
    SetGobIcon(searchButton, "Search", "Поиск объектов по названию", 32)
    searchBox:SetScript("OnEnterPressed", function(self) self:ClearFocus(); LookupObjectsByQuery(self) end)
    local radarButton = MakeGobBtn(section, "Радар рядом", 32, 32, nil, PickNearbyGo)
    SetGobIcon(radarButton, "Radar", "Радар ближайших объектов", 32, "Объекты текущей фазы в радиусе 50 метров.")
    FitMiniSections(win, {
        { frame = section, layout = function(frame)
            return MiniRow(frame, {searchBox, searchButton, radarButton}, 32) + 2
        end },
    })
    MiniSuite.search = win
    return win
end

local function EnsureMiniHistory()
    if MiniSuite.history then
        return MiniSuite.history
    end
    if not NNL.Window or not NNL.Window.CreateMini then
        return nil
    end

    local win = NNL.Window.CreateMini({
        name = "NobleNextGobMiniHistory",
        mapper = true,
        title = "История и поиск GO",
        icon = "Interface\\Icons\\inv_misc_spyglass_03",
        width = 352,
        height = 296,
        strata = "HIGH",
    })
    local body = win:GetContent()

    local toolbar = CreateFrame("Frame", nil, body)
    local filterBox = ns.CreateNGEditBox(toolbar, "GobMover_MiniFilter", 136, 20)
    filterBox:SetPoint("TOPLEFT", toolbar, "TOPLEFT", 6, -6)
    win.filterBox = filterBox
    filterBox:SetScript("OnTextChanged", function()
        RefreshHistoryView()
    end)
    filterBox:SetScript("OnEnterPressed", function(self)
        LookupObjectsByQuery(self)
        self:ClearFocus()
    end)

    local loBtn = MakeGobBtn(toolbar, "Найти", 50, 20, "primary", function()
        LookupObjectsByQuery(filterBox)
    end, "Открыть поиск объектов по всем словам названия - результаты появятся в отдельном окне")
    loBtn:SetPoint("LEFT", filterBox, "RIGHT", 4, 0)

    local nearBtn = MakeGobBtn(toolbar, "Рядом", 54, 20, nil, function()
        Ui.historyMode = "recent"
        SendWorldCommand(".gobject near 25", "gobmover:near")
        RefreshHistoryView()
    end, "Показать объекты в радиусе 25 ярдов (.gobject near 25)")
    nearBtn:SetPoint("LEFT", loBtn, "RIGHT", 4, 0)

    local mineFetchBtn = MakeGobBtn(toolbar, "Мои", 56, 20, nil, function()
        Ui.historyMode = "mine"
        ns.AIOHandle(AIO_HANDLER, "GetMineList", false, 0, 200)
        RefreshHistoryView()
    end, "Обновить список ваших объектов в текущей фазе")
    mineFetchBtn:SetPoint("LEFT", nearBtn, "RIGHT", 4, 0)

    local modeRecentBtn = MakeGobBtn(toolbar, "Недавние / Чат", 148, 20, nil, function()
        Ui.historyMode = "recent"
        RefreshHistoryView()
    end)
    modeRecentBtn:SetPoint("TOPLEFT", filterBox, "BOTTOMLEFT", 0, -4)
    win.modeRecentBtn = modeRecentBtn

    local modeMineBtn = MakeGobBtn(toolbar, "Мои объекты", 148, 20, nil, function()
        Ui.historyMode = "mine"
        if #Ui.mineRows == 0 then
            ns.AIOHandle(AIO_HANDLER, "GetMineList", false, 0, 200)
        end
        RefreshHistoryView()
    end)
    modeMineBtn:SetPoint("LEFT", modeRecentBtn, "RIGHT", 4, 0)
    win.modeMineBtn = modeMineBtn

    local listHost = CreateFrame("Frame", nil, body, "BackdropTemplate")
    listHost:SetHeight(176)
    listHost:SetPoint("TOPLEFT", modeRecentBtn, "BOTTOMLEFT", 0, -4)
    listHost:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -6, 30)
    NNL.Theme.Apply(listHost, "section")

    local scroll = NNL.Scroll.CreateFrame(listHost)
    scroll:SetPoint("TOPLEFT", listHost, "TOPLEFT", 4, -4)
    scroll:SetPoint("BOTTOMRIGHT", listHost, "BOTTOMRIGHT", -22, 4)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(276, 180)
    scroll:SetScrollChild(child)

    local emptyText = listHost:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    emptyText:SetPoint("TOPLEFT", listHost, "TOPLEFT", 10, -14)
    emptyText:SetPoint("RIGHT", listHost, "RIGHT", -24, 0)
    emptyText:SetJustifyH("LEFT")
    if emptyText.SetWordWrap then emptyText:SetWordWrap(true) end
    win.emptyText = emptyText

    win.list = ns.VirtualList.Create(child, {
        width = 272,
        rowHeight = 24,
        visibleCount = 7,
        scrollFrame = scroll,
        onClick = function(row)
            if not row then return end
            Ui.selectedHistoryRow = row
            if row.entry and tonumber(row.entry) and tonumber(row.entry) > 0 then
                SetEntryText(tostring(row.entry), nil, row.name)
            end
            if SpawnId(row.guid) then _G.NobleNextGobMover.RequestTarget(row.guid) end
            RefreshHistoryActions()
            win.list:Refresh()
        end,
        renderRow = function(btn, row)
            local fs = btn.fs or btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            btn.fs = fs
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", btn, "LEFT", 6, 0)
            fs:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
            fs:SetJustifyH("LEFT")
            if fs.SetWordWrap then fs:SetWordWrap(false) end

            local isSel = Ui.selectedHistoryRow == row or SpawnId(row.guid) == activeGuid
            local prefix = isSel and "|cffffd100* |r" or ""
            local guidTag = (row.guid and tonumber(row.guid) > 0) and string.format("|cff7fe39a[%s]|r", tostring(row.guid)) or "|cff66ccff[шаблон]|r"
            local entryTag = row.entry and string.format(" |cffaaaaaa#%s|r", tostring(row.entry)) or ""
            fs:SetText(string.format("%s%s %s%s", prefix, guidTag, tostring(row.name or "?"), entryTag))
        end,
    })

    -- Bottom action buttons (like EpsilonLibGobHistoryFrame)
    local selActionBtn = MakeGobBtn(body, "Выбрать", 70, 20, "primary", function()
        local r = Ui.selectedHistoryRow
        if not r or not r.guid or tonumber(r.guid) <= 0 then
            ns.PrintError("Выберите объект с GUID в списке.")
            return
        end
        _G.NobleNextGobMover.RequestTarget(r.guid)
    end)
    selActionBtn:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 6, 6)

    local gotoActionBtn = MakeGobBtn(body, "Тп к GO", 70, 20, nil, function()
        -- The object may be on another map and out of range for .movego.
        local row = Ui.selectedHistoryRow
        local guid = SpawnId(row and row.guid)
        if not guid or not (ns.Access and ns.Access.Allows(2)) then return end
        SendWorldCommand(".go gameobject " .. tostring(guid), "gobmover:hist-go")
    end)
    gotoActionBtn:SetPoint("LEFT", selActionBtn, "RIGHT", 4, 0)

    local spawnActionBtn = MakeGobBtn(body, "Спавн", 70, 20, nil, function()
        local r = Ui.selectedHistoryRow
        local entry = TemplateEntry(r and r.entry)
        if entry then
            SetEntryText(tostring(entry), nil, r.name)
            SpawnEntryGo(entry, false)
        else
            ns.PrintError("Выберите строку с Entry для спавна.")
        end
    end)
    spawnActionBtn:SetPoint("LEFT", gotoActionBtn, "RIGHT", 4, 0)

    local delActionBtn = MakeGobBtn(body, "Удалить", 74, 20, "danger", function()
        local guid = ConfirmedHistoryGuid()
        if guid then ConfirmWorldAction("delete", guid) end
    end)
    delActionBtn:SetPoint("LEFT", spawnActionBtn, "RIGHT", 4, 0)
    win.selectButton, win.goButton = selActionBtn, gotoActionBtn
    win.spawnButton, win.deleteButton = spawnActionBtn, delActionBtn

    SetGobIcon(selActionBtn, "Select", "Выбрать объект из истории", 28)
    SetGobIcon(gotoActionBtn, "Teleport", "Телепортироваться к объекту из истории", 28)
    SetGobIcon(spawnActionBtn, "Spawn", "Создать постоянный объект из истории", 28)
    SetGobIcon(delActionBtn, "Delete", "Удалить объект из мира", 28, "Потребуется подтверждение.")
    GobCaption(selActionBtn, "Выбрать", 70, true, "Цель")
    GobCaption(gotoActionBtn, "К объекту", 70, true, "К GO")
    GobCaption(spawnActionBtn, "Спавн", 70, true)
    GobCaption(delActionBtn, "Удалить", 70, true, "Удал.")

    FitMiniSections(win, {
        {frame = toolbar, layout = function(section)
            filterBox:SetWidth(math.max(100, section:GetWidth() - 188))
            local y = MiniRow(section, {filterBox, loBtn, nearBtn, mineFetchBtn}, 6)
            local tabWidth = math.floor((section:GetWidth() - 20) / 2)
            modeRecentBtn:SetWidth(tabWidth); modeMineBtn:SetWidth(tabWidth)
            return MiniRow(section, {modeRecentBtn, modeMineBtn}, y) + 2
        end},
        {frame = listHost, layout = function(section)
            child:SetWidth(section:GetWidth() - 30)
            if win.list.SetViewport then win.list:SetViewport(section:GetWidth() - 30, 168) end
            return 176
        end},
    }, {selActionBtn, gotoActionBtn, spawnActionBtn, delActionBtn})

    MiniSuite.history = win
    RefreshHistoryView()
    return win
end

local function EnsureMiniToolbox()
    if MiniSuite.toolbox then
        return MiniSuite.toolbox
    end
    if not NNL.Window or not NNL.Window.CreateMini then
        return nil
    end

    local win = NNL.Window.CreateMini({
        name = "NobleNextGobMiniToolbox",
        mapper = true,
        title = "Пульт GO",
        icon = "Interface\\Icons\\garrison_building_workshop",
        width = 300,
        height = 352,
        strata = "HIGH",
        point = "RIGHT",
        relativePoint = "RIGHT",
        x = -320,
        y = 40,
        headerButtonText = "В окно",
        headerButtonWidth = 56,
        headerButtonTooltip = "Вернуться в полное окно NobleNext",
        onHeaderButton = function()
            if ns.DockModule then
                ns.DockModule("gobmover")
            else
                _G.NobleNextGobMover.CloseMiniSuite()
                ns.ShowModule("Gob Mover")
            end
        end,
    })
    local body = win:GetContent()

    -- Target Header Strip
    local targetCard = NNL.Widgets.CreateSection(body, { height = 88, divider = false })
    targetCard:SetPoint("TOPLEFT", body, "TOPLEFT", 6, -6)
    targetCard:SetPoint("TOPRIGHT", body, "TOPRIGHT", -6, -6)
    NNL.Theme.Apply(targetCard, "card")

    local tgtName = targetCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    tgtName:SetPoint("TOPLEFT", targetCard, "TOPLEFT", 8, -6)
    tgtName:SetPoint("TOPRIGHT", targetCard, "TOPRIGHT", -8, -6)
    tgtName:SetJustifyH("LEFT")
    tgtName:SetHeight(14)
    if tgtName.SetWordWrap then tgtName:SetWordWrap(false) end
    tgtName:SetTextColor(1, 0.82, 0)
    table.insert(Ui.targetLabels, tgtName)

    local tgtSub = targetCard:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    tgtSub:SetPoint("TOPLEFT", targetCard, "TOPLEFT", 8, -24)
    tgtSub:SetPoint("TOPRIGHT", targetCard, "TOPRIGHT", -8, -24)
    tgtSub:SetHeight(28)
    tgtSub:SetJustifyH("LEFT")
    if tgtSub.SetWordWrap then tgtSub:SetWordWrap(true) end
    table.insert(Ui.subTargetLabels, tgtSub)

    local nearTargetBtn = MakeGobBtn(targetCard, "Ближайший", 84, 18, "primary", TargetNearestGo, "Выбрать ближайший объект в своей фазе")
    nearTargetBtn:SetPoint("BOTTOMLEFT", targetCard, "BOTTOMLEFT", 6, 4)

    local pickBtn = MakeGobBtn(targetCard, "Радар", 58, 18, nil, PickNearbyGo, "Выбрать объект из списка рядом")
    pickBtn:SetPoint("LEFT", nearTargetBtn, "RIGHT", 4, 0)

    local modeToggleBtn = MakeGobBtn(targetCard, "Режим: Объект", 108, 18, nil, function()
        SetEditMode(editMode == "object" and "group" or "object")
    end, "Переключить: одиночный объект или вся группа (.gobject group)")
    modeToggleBtn:SetPoint("LEFT", pickBtn, "RIGHT", 4, 0)
    SetGobIcon(nearTargetBtn, "Nearest", "Выбрать ближайший объект", 28)
    SetGobIcon(pickBtn, "Radar", "Радар ближайших объектов", 28, "Выберите объект текущей фазы из списка рядом.")
    SetGobIcon(modeToggleBtn, "Object", "Режим: объект", 28)
    GobCaption(nearTargetBtn, "Ближайший", 82, true, "Ближ.")
    GobCaption(pickBtn, "Радар", 64, true)
    GobCaption(modeToggleBtn, "Режим", 64, true)
    table.insert(Ui.modeButtons, { toggleBtn = modeToggleBtn })

    -- Movement Section
    local moveSec = NNL.Widgets.CreateSection(body, { height = 136, divider = false })
    moveSec:SetPoint("TOPLEFT", targetCard, "BOTTOMLEFT", 0, -6)
    moveSec:SetPoint("TOPRIGHT", targetCard, "BOTTOMRIGHT", 0, -6)

    local stepLbl = ns.CreateNGLabel(moveSec, "Шаг:")
    stepLbl:SetSize(32, 20)
    stepLbl:SetPoint("TOPLEFT", moveSec, "TOPLEFT", 8, -10)
    local miniStepBox = ns.CreateNGEditBox(moveSec, "GobMover_MiniStep", 48, 20)
    miniStepBox:SetPoint("LEFT", stepLbl, "RIGHT", 4, 0)
    BindSyncedBox(Ui.stepBoxes, miniStepBox, stepValueText, SetStepText)

    local stepChips = BuildPresetChips(moveSec, { "0.05", "0.25", "1", "5" }, 104, -10, 36, 20, function(v)
        SetStepText(v)
    end)

    local dpadGrid = {
        { "FL", "F", "FR" },
        { "L",  "",  "R"  },
        { "BL", "B", "BR" },
    }
    local dpadShort = {
        FL = "СЗ", F = "Вперёд", FR = "СВ",
        L = "Влево", R = "Вправо",
        BL = "ЮЗ", B = "Назад", BR = "ЮВ",
    }
    local cellW, cellH, gap = 44, 44, 6
    local origX, origY = 8, -36
    local dpadButtons = {}
    for r = 1, 3 do
        dpadButtons[r] = {}
        for c = 1, 3 do
            local dir = dpadGrid[r][c]
            local x = origX + (c - 1) * (cellW + gap)
            local y = origY - (r - 1) * (cellH + gap)
            if dir ~= "" then
                local b = MakeGobBtn(moveSec, dpadShort[dir], cellW, cellH,
                    (dir == "F" or dir == "B" or dir == "L" or dir == "R") and "primary" or nil,
                    function() TriggerNudge(dir, miniStepBox) end)
                b:SetPoint("TOPLEFT", moveSec, "TOPLEFT", x, y)
                SetGobIcon(b, directionIcons[dir], directionHints[dir], cellH, "Переместить на заданный шаг относительно взгляда персонажа.")
                table.insert(Ui.transformButtons, b)
                dpadButtons[r][c] = b
            else
                local centerBtn = MakeGobBtn(moveSec, "Цель", cellW, cellH, nil, TargetNearestGo, "Выбрать ближайший объект (.gobject target)")
                centerBtn:SetPoint("TOPLEFT", moveSec, "TOPLEFT", x, y)
                SetGobIcon(centerBtn, "Select", "Выбрать ближайший объект", cellH)
                dpadButtons[r][c] = centerBtn
            end
        end
    end

    local upBtn = MakeGobBtn(moveSec, "Вверх", 66, 38, "primary", function()
        TriggerNudge("UP", miniStepBox)
    end)
    upBtn:SetPoint("TOPLEFT", moveSec, "TOPLEFT", origX + 3 * (cellW + gap) + 6, origY)

    local downBtn = MakeGobBtn(moveSec, "Вниз", 66, 38, "primary", function()
        TriggerNudge("DOWN", miniStepBox)
    end)
    downBtn:SetPoint("TOPLEFT", upBtn, "BOTTOMLEFT", 0, -10)
    local heightTitle = ns.CreateNGLabel(moveSec, "Высота")
    heightTitle:SetPoint("BOTTOM", upBtn, "TOP", 0, 4)
    local heightBadge = HeightBadge(moveSec, upBtn, -gap - cellH / 2)

    -- Rotation & Tilt Section
    local rotSec = NNL.Widgets.CreateSection(body, { height = 84, divider = false })
    rotSec:SetPoint("TOPLEFT", moveSec, "BOTTOMLEFT", 0, -6)
    rotSec:SetPoint("TOPRIGHT", moveSec, "BOTTOMRIGHT", 0, -6)

    local rotLbl = ns.CreateNGLabel(rotSec, "Угол:")
    rotLbl:SetSize(36, 20)
    rotLbl:SetPoint("TOPLEFT", rotSec, "TOPLEFT", 8, -10)
    local miniRotBox = ns.CreateNGEditBox(rotSec, "GobMover_MiniRotStep", 44, 20)
    miniRotBox:SetPoint("LEFT", rotLbl, "RIGHT", 4, 0)
    BindSyncedBox(Ui.rotBoxes, miniRotBox, rotValueText, SetRotText)

    local rotChips = BuildPresetChips(rotSec, { { "5°", "5" }, { "15°", "15" }, { "45°", "45" }, { "90°", "90" } }, 100, -10, 36, 20, function(v)
        SetRotText(v)
    end)

    local cwBtn = MakeGobBtn(rotSec, "По час.", 80, 20, "primary", function()
        TriggerYaw(-1, miniRotBox)
    end)
    cwBtn:SetPoint("TOPLEFT", rotSec, "TOPLEFT", 8, -34)

    local ccwBtn = MakeGobBtn(rotSec, "Пр. час.", 80, 20, "primary", function()
        TriggerYaw(1, miniRotBox)
    end)
    ccwBtn:SetPoint("LEFT", cwBtn, "RIGHT", 4, 0)

    local rstRotBtn = MakeGobBtn(rotSec, "Сброс 0°", 84, 20, "ghost", TriggerResetRotation)
    rstRotBtn:SetPoint("LEFT", ccwBtn, "RIGHT", 4, 0)

    local pUp = MakeGobBtn(rotSec, "Накл.+", 60, 20, nil, function() TriggerTilt(1, 0, miniRotBox) end)
    pUp:SetPoint("TOPLEFT", rotSec, "TOPLEFT", 8, -58)

    local pDn = MakeGobBtn(rotSec, "Накл.-", 60, 20, nil, function() TriggerTilt(-1, 0, miniRotBox) end)
    pDn:SetPoint("LEFT", pUp, "RIGHT", 4, 0)

    local rL = MakeGobBtn(rotSec, "Крен Л", 60, 20, nil, function() TriggerTilt(0, 1, miniRotBox) end)
    rL:SetPoint("LEFT", pDn, "RIGHT", 4, 0)

    local rR = MakeGobBtn(rotSec, "Крен П", 60, 20, nil, function() TriggerTilt(0, -1, miniRotBox) end)
    rR:SetPoint("LEFT", rL, "RIGHT", 4, 0)

    SetGobIcon(upBtn, "Up", "Поднять объект", cellH)
    SetGobIcon(downBtn, "Down", "Опустить объект", cellH)
    SetGobIcon(cwBtn, "Clockwise", "Повернуть по часовой стрелке", 44)
    SetGobIcon(ccwBtn, "Counterclockwise", "Повернуть против часовой стрелки", 44)
    SetGobIcon(rstRotBtn, "Reset", "Сбросить поворот", 44)
    SetGobIcon(pUp, "PitchUp", "Увеличить наклон", 44)
    SetGobIcon(pDn, "PitchDown", "Уменьшить наклон", 44)
    SetGobIcon(rL, "RollLeft", "Крен влево", 44)
    SetGobIcon(rR, "RollRight", "Крен вправо", 44)

    for _, button in ipairs({ upBtn, downBtn, cwBtn, ccwBtn, pUp, pDn, rL, rR }) do
        table.insert(Ui.transformButtons, button)
    end
    table.insert(Ui.resetButtons, rstRotBtn)
    local pitchLabel = ns.CreateNGLabel(rotSec, "Наклон")
    local rollLabel = ns.CreateNGLabel(rotSec, "Крен")
    pitchLabel:SetSize(92, 18)
    rollLabel:SetSize(92, 18)

    -- Bottom Companion Windows Bar (like Epsilon Launcher / ObjectMover popouts)
    local openInspBtn = MakeGobBtn(body, "Инспектор", 78, 20, nil, function()
        _G.NobleNextGobMover.ToggleMiniInspector()
    end, "Показать/скрыть мини-окно инспектора, масштаба и спавна", "editor")
    openInspBtn:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 6, 6)

    local openHistBtn = MakeGobBtn(body, "История", 62, 20, nil, function()
        _G.NobleNextGobMover.ToggleMiniHistory()
    end, "Показать/скрыть мини-окно истории объектов и поиска .lo ob", "editor")
    local openSearchBtn = MakeGobBtn(body, "Поиск", 48, 20, nil, function()
        _G.NobleNextGobMover.ToggleMiniSearch()
    end, "Открыть или скрыть отдельное окно поиска и радара", "info")
    openSearchBtn:SetPoint("LEFT", openInspBtn, "RIGHT", 4, 0)
    openHistBtn:SetPoint("LEFT", openSearchBtn, "RIGHT", 4, 0)

    local openGrpBtn = MakeGobBtn(body, "Группы", 64, 20, nil, function()
        if ns.PopoutModule then
            if activeGuid ~= 0 and ns.GobGroupPanel and ns.GobGroupPanel.SetObjectGuid then
                ns.GobGroupPanel.SetObjectGuid(activeGuid)
            end
            ns.PopoutModule("gobgroup")
        else
            OpenInGobGroup()
        end
    end, "Открыть управление группами объектов (GobGroup)", "convert")
    openGrpBtn:SetPoint("LEFT", openHistBtn, "RIGHT", 4, 0)

    -- The collection strip is registered last: it only joins the layout while a
    -- collection object is being edited.
    MiniSuite.toolbox = win
    FitMiniSections(win, {
        {frame = targetCard, layout = function(section)
            local gmBtns = {nearTargetBtn, pickBtn, modeToggleBtn}
            local showGm = not collectionBarShown
            for idx, btn in ipairs(gmBtns) do
                if btn and btn.SetShown then btn:SetShown(showGm) end
                if btn and btn.captionFrame then
                    if btn.captionFrame.SetShown then btn.captionFrame:SetShown(showGm) end
                    if not showGm then
                        btn.captionFrame:ClearAllPoints()
                        btn.captionFrame:SetPoint("TOPLEFT", section, "TOPLEFT", 4 + (idx - 1) * 46, -4)
                    end
                end
            end
            if not showGm then return 54 end
            return MiniRow(section, gmBtns, 60, 6)
        end},
        {frame = moveSec, layout = function(section)
            local controls = {stepLbl, miniStepBox}
            for _, chip in ipairs(stepChips) do controls[#controls + 1] = chip end
            local y = MiniRow(section, controls, 10) + 18
            local column = CompactMapper() and 36 or cellH
            local rowGap = CompactMapper() and 4 or gap
            local left = math.floor((section:GetWidth() - 4 * column - 3 * rowGap - 18) / 2)
            for r, row in ipairs(dpadButtons) do
                for c, button in ipairs(row) do
                    NNL.Widgets.SetActionIcon(button, button.actionIconKey,
                        {size=column, title=button.actionIconTitle, detail=button.actionIconDetail})
                    button:ClearAllPoints()
                    button:SetPoint("TOPLEFT", section, "TOPLEFT", left + (c - 1) * (column + rowGap), -y - (r - 1) * (column + rowGap))
                end
            end
            for _, button in ipairs({upBtn, downBtn}) do
                NNL.Widgets.SetActionIcon(button, button.actionIconKey,
                    {size=column, title=button.actionIconTitle, detail=button.actionIconDetail})
            end
            upBtn:ClearAllPoints(); downBtn:ClearAllPoints()
            upBtn:SetPoint("TOPLEFT", section, "TOPLEFT", left + 3 * (column + rowGap) + 18, -y)
            downBtn:SetPoint("TOPLEFT", upBtn, "BOTTOMLEFT", 0, -column - 2 * rowGap)
            heightBadge:ClearAllPoints()
            heightBadge:SetPoint("CENTER", upBtn, "BOTTOM", 0, -rowGap - column/2)
            return y + 3 * column + 2 * rowGap + 8
        end},
        {frame = rotSec, layout = function(section)
            local controls = {rotLbl, miniRotBox}
            for _, chip in ipairs(rotChips) do controls[#controls + 1] = chip end
            local y = MiniRow(section, controls, 10)
            local btnSize = CompactMapper() and 36 or 44
            local btnGap = 4
            for _, button in ipairs({cwBtn, ccwBtn, rstRotBtn, pUp, pDn, rL, rR}) do
                NNL.Widgets.SetActionIcon(button, button.actionIconKey,
                    {size=btnSize, title=button.actionIconTitle, detail=button.actionIconDetail})
            end
            y = MiniRow(section, {cwBtn, ccwBtn, rstRotBtn}, y)
            local pairW = btnSize * 2 + btnGap
            local pairGap = CompactMapper() and 22 or 16
            local totalW = pairW * 2 + pairGap
            local left = math.max(8, math.floor((section:GetWidth() - totalW) / 2))
            pitchLabel:ClearAllPoints()
            pitchLabel:SetSize(pairW, 16)
            pitchLabel:SetPoint("TOPLEFT", section, "TOPLEFT", left, -y)
            rollLabel:ClearAllPoints()
            rollLabel:SetSize(pairW, 16)
            rollLabel:SetPoint("TOPLEFT", section, "TOPLEFT", left + pairW + pairGap, -y)
            local btnY = y + 18
            pUp:ClearAllPoints(); pUp:SetPoint("TOPLEFT", section, "TOPLEFT", left, -btnY)
            pDn:ClearAllPoints(); pDn:SetPoint("TOPLEFT", section, "TOPLEFT", left + btnSize + btnGap, -btnY)
            rL:ClearAllPoints(); rL:SetPoint("TOPLEFT", section, "TOPLEFT", left + pairW + pairGap, -btnY)
            rR:ClearAllPoints(); rR:SetPoint("TOPLEFT", section, "TOPLEFT", left + pairW + pairGap + btnSize + btnGap, -btnY)
            return btnY + btnSize + 10
        end},
        {getFrame = function() return EnsureCollectionBar() end,
         visible = function() return collectionBarShown end,
         layout = function(section)
            local status = section.collectionStatus
            status:ClearAllPoints()
            status:SetPoint("TOPLEFT", section, "TOPLEFT", 8, -3)
            status:SetPoint("TOPRIGHT", section, "TOPRIGHT", -8, -3)
            status:SetHeight(13)
            local y = 20
            return MiniRow(section, {
                section.collectionMove, section.collectionPickUp, section.collectionDone,
            }, y, 6) + 2
        end},
    }, {openInspBtn, openSearchBtn, openHistBtn, openGrpBtn}, function() return not collectionBarShown end)

    if win.frame and win.frame.HookScript then
        win.frame:HookScript("OnHide", function()
            if collectionTarget then ClearCollectionTarget() end
        end)
    end

    SetEditMode(editMode)
    SyncTargetPresentation()
    return win
end

-- ---------------------------------------------------------------------------
-- Collection mode (public API used by the collection panel)
--
-- The collection panel hands one object here and the panel's own buttons
-- (Вверх/Вниз/Поворот/Масштаб) drive it through the spec callbacks, so no second
-- panel with duplicate buttons is needed. The spec fields are:
--   name, scale, yaw, pitch, roll,
--   onNudge(dir, step), onRotate(dYaw, dPitch, dRoll), onResetRotation(),
--   onScale(value), onPickUp(), onPrepareMove(), onShowModel(), statusText.
-- ---------------------------------------------------------------------------

local function CollectionScaleBoxHasFocus()
    for _, box in ipairs(Ui.scaleBoxes) do
        if box.HasFocus and box:HasFocus() then return true end
    end
    return false
end

-- While the player types a size, the field keeps their input.
local function ApplyCollectionScale(spec)
    local scale = tonumber(spec and spec.scale)
    if scale and not CollectionScaleBoxHasFocus() then
        SetScaleText(string.format("%.2f", scale))
    end
end

local function SetCollectionBarShown(shown)
    collectionBarShown = shown and true or false
    local tb = MiniSuite.toolbox
    if tb then
        if tb.SetTitle then
            tb:SetTitle(collectionBarShown and "Правка объекта" or "Пульт маппера")
        end
        if tb.Relayout then tb:Relayout(true) end
    end
end

local collectionOpenedInspector = false

ClearCollectionTarget = function()
    collectionTarget = nil
    if collectionPrevName ~= nil then
        activeName = collectionPrevName
        collectionPrevName = nil
    end
    collectionStatusText, collectionStatusError = "", false
    SetCollectionBarShown(false)
    RefreshCollectionBar()
    if collectionOpenedInspector then
        collectionOpenedInspector = false
        if MiniSuite.inspector and MiniSuite.inspector.Hide then
            MiniSuite.inspector:Hide()
        end
    end
    if SyncTargetPresentation then SyncTargetPresentation() end
end

function _G.NobleNextGobMover.IsCollectionMode()
    return collectionTarget ~= nil
end

function _G.NobleNextGobMover.SetCollectionStatus(text, isError)
    collectionStatusText = tostring(text or "")
    collectionStatusError = isError and true or false
    RefreshCollectionBar()
    return true
end

function _G.NobleNextGobMover.OpenForCollection(spec)
    if type(spec) ~= "table" then return false end
    -- A protected reticle button cannot be created during combat.
    if not MiniSuite.toolbox and type(InCombatLockdown) == "function" and InCombatLockdown() then
        return false
    end
    -- Collection mode edits a single object; group mode would clear it again.
    if editMode ~= "object" then SetEditMode("object") end
    if not collectionTarget then collectionPrevName = activeName end
    collectionTarget = spec
    activeName = tostring(spec.name or "?")
    collectionStatusText = tostring(spec.statusText or "")
    collectionStatusError = false
    ApplyCollectionScale(spec)
    SyncTargetPresentation()
    local tb = EnsureMiniToolbox()
    if not tb then
        collectionTarget = nil
        if collectionPrevName ~= nil then
            activeName = collectionPrevName
            collectionPrevName = nil
        end
        collectionStatusText, collectionStatusError = "", false
        SyncTargetPresentation()
        return false
    end
    SetCollectionBarShown(true)
    RefreshCollectionBar()
    tb:Show()

    -- Open the companion inspector alongside the toolbox and populate its
    -- header/scale fields from the same collection spec right away.
    local insp = EnsureMiniInspector()
    if insp then
        if not insp:IsShown() then
            collectionOpenedInspector = true
            if tb.frame and insp.frame and insp.frame.ClearAllPoints and insp.frame.SetPoint then
                insp.frame:ClearAllPoints()
                insp.frame:SetPoint("TOPLEFT", tb.frame, "TOPRIGHT", 6, 0)
            end
        end
        ApplyCollectionScale(spec)
        SyncTargetPresentation()
        insp:Show()
    end
    return true
end

function _G.NobleNextGobMover.UpdateCollectionTarget(spec)
    if type(spec) ~= "table" or not collectionTarget then return false end
    for key, value in pairs(spec) do
        collectionTarget[key] = value
    end
    activeName = tostring(collectionTarget.name or "?")
    ApplyCollectionScale(collectionTarget)
    collectionStatusText = tostring(spec.statusText or "")
    collectionStatusError = false
    if SyncTargetPresentation then SyncTargetPresentation() end
    RefreshCollectionBar()
    return true
end

function _G.NobleNextGobMover.ToggleMiniInspector()
    if not ns.Access or not ns.Access.Allows(2) then
        ns.PrintError("Инструменты ГМ требуют подтверждённый уровень доступа 2+.")
        return false
    end
    local tb = EnsureMiniToolbox()
    local insp = EnsureMiniInspector()
    if not insp then return false end
    if insp:IsShown() then
        insp:Hide()
        return false
    end
    if tb then
        insp:DockTo(tb, "RIGHT", 6, 0)
    end
    insp:Show()
    return true
end

function _G.NobleNextGobMover.ToggleMiniSearch()
    if not ns.Access or not ns.Access.Allows(2) then
        ns.PrintError("Инструменты ГМ требуют подтверждённый уровень доступа 2+.")
        return false
    end
    local search = EnsureMiniSearch()
    if not search then return false end
    if search:IsShown() then
        search:Hide()
        return false
    end
    local anchor = MiniSuite.inspector
    if not anchor or not anchor:IsShown() then anchor = EnsureMiniToolbox() end
    search:DockTo(anchor, "BOTTOM", 0, 6)
    search:Show()
    return true
end

function _G.NobleNextGobMover.ToggleMiniHistory()
    if not ns.Access or not ns.Access.Allows(2) then
        ns.PrintError("Инструменты ГМ требуют подтверждённый уровень доступа 2+.")
        return false
    end
    local tb = EnsureMiniToolbox()
    local hist = EnsureMiniHistory()
    if not hist then return false end
    if hist:IsShown() then
        hist:Hide()
        return false
    end
    if tb then
        hist:DockTo(tb, "LEFT", 6, 0)
    end
    hist:Show()
    RefreshHistoryView()
    return true
end

function _G.NobleNextGobMover.ToggleMiniToolbox()
    if not ns.Access or not ns.Access.Allows(2) then
        ns.PrintError("Инструменты ГМ требуют подтверждённый уровень доступа 2+.")
        return false
    end
    local tb = EnsureMiniToolbox()
    if not tb then return false end
    return tb:Toggle()
end

function _G.NobleNextGobMover.OpenMiniSuite()
    if not ns.Access or not ns.Access.Allows(2) then
        ns.PrintError("Инструменты ГМ требуют подтверждённый уровень доступа 2+.")
        return false
    end
    if NobleNextDB and NobleNextDB.ui then
        NobleNextDB.ui.gobFloating = true
    end
    local tb = EnsureMiniToolbox()
    local insp = EnsureMiniInspector()
    if not tb then return false end
    tb:SetMinimized(false)
    if insp then insp:SetMinimized(false) end
    tb:Show()
    if insp then
        insp:DockTo(tb, "RIGHT", 6, 0)
        insp:Show()
    end
    if ns._shell and ns._shell:IsShown() then
        ns._shell:Hide()
    end
    return true
end

function _G.NobleNextGobMover.OpenForGuid(guid)
    guid = SpawnId(guid)
    if not guid or not (ns.Access and ns.Access.Allows(2)) then return false end
    if not _G.NobleNextGobMover.RequestTarget(guid) then return false end
    SetEditMode("object")
    return _G.NobleNextGobMover.OpenMiniSuite()
end

function _G.NobleNextGobMover.CloseMiniSuite()
    if MiniSuite.toolbox then MiniSuite.toolbox:Hide() end
    if MiniSuite.inspector then MiniSuite.inspector:Hide() end
    if MiniSuite.history then MiniSuite.history:Hide() end
    if MiniSuite.search then MiniSuite.search:Hide() end
end

-- ---------------------------------------------------------------------------
-- Embedded Module inside NobleNextFrame (Compact Two-Column Dashboard)
-- ---------------------------------------------------------------------------
local function InitGobMoverModule(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetAllPoints(parent)
    f:Hide()

    local Tabs = {}
    local TabButtons = {}

    local function ShowTab(name)
        for tabName, tab in pairs(Tabs) do
            tab:SetShown(tabName == name)
        end
        for _, btn in ipairs(TabButtons) do
            ns.SetNGTabSelected(btn, btn.tabName == name)
        end
    end

    local function CreateTabButton(text, tabName, x)
        local btn = ns.CreateNGTab(f, text, tabName, function() ShowTab(tabName) end)
        btn:SetPoint("TOPLEFT", f, "TOPLEFT", x, -8)
        btn.tabName = tabName
        table.insert(TabButtons, btn)
        return btn
    end

    local function CreateTabFrame(name, noOuterScroll)
        local host = CreateFrame("Frame", nil, f)
        host:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -40)
        host:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 8)
        host:Hide()
        Tabs[name] = host
        if noOuterScroll then return host end

        local scroll = NNL.Scroll.CreateFrame(host)
        scroll:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
        scroll:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -22, 0)
        local body = CreateFrame("Frame", nil, scroll)
        body:SetWidth(720)
        body:SetHeight(480)
        scroll:SetScrollChild(body)
        host:HookScript("OnSizeChanged", function(_, w)
            if w and w > 60 then
                body:SetWidth(math.max(558, w - 28))
            end
        end)

        Tabs[name] = host
        return body
    end

    CreateTabButton("Управление объектами", "manage", 10)
    CreateTabButton("Личные объекты", "mine", 200)

    local MiniModeTopBtn = MakeGobBtn(f, "Окна маппера (Мини-режим)", 196, 24, "primary", function()
        _G.NobleNextGobMover.OpenMiniSuite()
    end, "Открыть пульт и инспектор. Поиск и история открываются отдельно с пульта.")
    MiniModeTopBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -8)

    -- -----------------------------------------------------------------------
    -- Tab: Manage (Compact Two-Column Mapper Workspace)
    -- -----------------------------------------------------------------------
    local Manage = CreateTabFrame("manage")

    Manage:SetHeight(710)
    local HeaderCard = ns.CreateNGSection(Manage, nil, nil, 164)
    HeaderCard:SetPoint("TOPLEFT", Manage, "TOPLEFT", 0, 0)
    HeaderCard:SetPoint("TOPRIGHT", Manage, "TOPRIGHT", 0, 0)

    local Title = HeaderCard:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    Title:SetText("Объекты")
    local workshop = MakeWorkshopButton(HeaderCard)
    workshop:SetPoint("TOPRIGHT", HeaderCard, "TOPRIGHT", -10, -5)
    local layers = MakeLayersButton(HeaderCard)
    layers:SetPoint("RIGHT", workshop, "LEFT", -6, 0)
    local editGo = MakeEditGoButton(HeaderCard)
    editGo:SetPoint("RIGHT", layers, "LEFT", -6, 0)
    local fromGo = MakeFromGoButton(HeaderCard)
    fromGo:SetPoint("RIGHT", editGo, "LEFT", -6, 0)
    Title:SetTextColor(ns.COLORS.goldRaw.r, ns.COLORS.goldRaw.g, ns.COLORS.goldRaw.b)
    Title:SetPoint("TOPLEFT", HeaderCard, "TOPLEFT", 12, -8)
    Title:SetPoint("TOPRIGHT", fromGo, "TOPLEFT", -6, -2)
    Title:SetJustifyH("LEFT")
    Title:SetWordWrap(false)

    local targetBanner = NNL.Widgets.CreateTargetBanner(HeaderCard,
        {height=38, padding=8, titleY=5, subtitle=false, style="input", font="GameFontHighlightSmall"})
    targetBanner:SetPoint("TOPLEFT", HeaderCard, "TOPLEFT", 12, -36)
    targetBanner:SetPoint("TOPRIGHT", HeaderCard, "TOPRIGHT", -12, -36)
    targetBanner:SetHeight(38)
    local NameLabel = targetBanner.Title
    NameLabel:ClearAllPoints()
    NameLabel:SetText("Цель не выбрана. Нажмите «Ближайший» или «Радар».")
    NameLabel:SetPoint("TOPLEFT", targetBanner, "TOPLEFT", 8, -5)
    NameLabel:SetPoint("TOPRIGHT", targetBanner, "TOPRIGHT", -8, -5)
    NameLabel:SetHeight(14)
    -- Long model paths must not push the GUID line out of the fixed banner.
    NameLabel:SetWordWrap(false)
    NameLabel:SetJustifyH("LEFT")
    _G.NobleNextGobMover._nameLabel = NameLabel
    local modelPath = targetBanner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    modelPath:SetPoint("TOPLEFT", targetBanner, "TOPLEFT", 8, -20)
    modelPath:SetPoint("TOPRIGHT", targetBanner, "TOPRIGHT", -8, -20)
    modelPath:SetHeight(14)
    modelPath:SetJustifyH("LEFT")
    modelPath:SetWordWrap(false)
    _G.NobleNextGobMover._detailLabel = modelPath
    SyncTargetPresentation()

    local TargetBtn = MakeGobBtn(HeaderCard, "Ближайший объект", 150, 24, "primary", TargetNearestGo)
    TargetBtn:SetPoint("TOPLEFT", HeaderCard, "TOPLEFT", 38, -80)

    local PickRadarBtn = MakeGobBtn(HeaderCard, "Радар рядом", 110, 24, nil, PickNearbyGo, "Показать список ближайших объектов текущей фазы (.gobject near 50)")
    PickRadarBtn:SetPoint("LEFT", TargetBtn, "RIGHT", 50, 0)

    SetGobIcon(TargetBtn, "Nearest", "Выбрать ближайший объект", 36, "Дождитесь имени и GUID объекта вверху.")
    SetGobIcon(PickRadarBtn, "Radar", "Радар ближайших объектов", 36, "Выберите объект текущей фазы из списка рядом.")
    GobCaption(TargetBtn, "Ближайший", 80)
    GobCaption(PickRadarBtn, "Радар", 64)
    -- Mode toggle Object | Group
    local ModeLabel = ns.CreateNGLabel(HeaderCard, "Режим:")
    ModeLabel:SetSize(58, 20)
    ModeLabel:SetPoint("LEFT", PickRadarBtn, "RIGHT", 32, 0)

    local ModeObjectBtn = ns.CreateNGButton(HeaderCard, "Объект", 84, 22)
    ModeObjectBtn:SetPoint("LEFT", ModeLabel, "RIGHT", 6, 0)
    local ModeGroupBtn = ns.CreateNGButton(HeaderCard, "Группа", 84, 22)
    ModeGroupBtn:SetPoint("LEFT", ModeObjectBtn, "RIGHT", 30, 0)

    SetGobIcon(ModeObjectBtn, "Object", "Редактировать одиночный объект", 36)
    SetGobIcon(ModeGroupBtn, "Group", "Редактировать группу объектов", 36, "Перемещение, поворот, масштаб и замена декором затронут всю группу.")
    GobCaption(ModeObjectBtn, "Объект", 54)
    GobCaption(ModeGroupBtn, "Группа", 54)
    MakeDecorGroupButton(HeaderCard):SetPoint("RIGHT", HeaderCard, "TOPRIGHT", -12, -94)

    local ModeHint = HeaderCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    ModeHint:SetTextColor(0.72, 0.75, 0.80, 1)
    ModeHint:SetPoint("TOPLEFT", HeaderCard, "TOPLEFT", 12, -139)
    ModeHint:SetPoint("RIGHT", HeaderCard, "RIGHT", -12, 0)
    ModeHint:SetJustifyH("LEFT")
    ModeHint:SetWordWrap(true)

    table.insert(Ui.modeButtons, {
        objectBtn = ModeObjectBtn,
        groupBtn = ModeGroupBtn,
        hint = ModeHint,
    })

    ModeObjectBtn:SetScript("OnClick", function() SetEditMode("object") end)
    ModeGroupBtn:SetScript("OnClick", function() SetEditMode("group") end)

    local templates = ns.CreateNGSection(Manage, "Новый объект у ног персонажа", nil, 120)
    templates:SetPoint("TOPLEFT", HeaderCard, "BOTTOMLEFT", 0, -8)
    templates:SetPoint("TOPRIGHT", HeaderCard, "BOTTOMRIGHT", 0, -8)

    local searchLabel = ns.CreateNGLabel(templates, "Название")
    searchLabel:SetPoint("TOPLEFT", templates, "TOPLEFT", 12, -34)
    local search = ns.CreateNGEditBox(templates, "GobMover_Search", 200, 24, { clearable = true })
    local lookup = MakeGobBtn(templates, "Поиск объектов", 134, 26, "primary", function()
        LookupObjectsByQuery(search)
    end, "Найти шаблон по словам названия. Выбор заполнит Entry без установки.")
    lookup:SetPoint("TOPRIGHT", templates, "TOPRIGHT", -12, -28)
    search:SetPoint("TOPLEFT", templates, "TOPLEFT", 86, -29)
    search:SetPoint("RIGHT", lookup, "LEFT", -8, 0)
    BindSyncedBox(Ui.searchBoxes, search, searchValueText, SetSearchText)
    search:SetScript("OnEnterPressed", function(self) self:ClearFocus(); LookupObjectsByQuery(self) end)

    local entryLabel = ns.CreateNGLabel(templates, "Entry")
    entryLabel:SetPoint("TOPLEFT", templates, "TOPLEFT", 12, -70)
    local entry = ns.CreateNGEditBox(templates, "GobMover_Entry", 94, 24)
    entry:SetPoint("TOPLEFT", templates, "TOPLEFT", 86, -65)
    BindSyncedBox(Ui.entryBoxes, entry, entryValueText, SetEntryText)
    MakeFillEntryButton(templates):SetPoint("LEFT", entry, "RIGHT", 6, 0)
    local hint = templates:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hint:SetPoint("TOPLEFT", templates, "TOPLEFT", 12, -96)
    hint:SetWidth(248)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(false)

    local spawn = MakeGobBtn(templates, "Поставить", 40, 40, "primary", function()
        SpawnEntryGo(ResolveDesiredEntry(entry), false)
    end)
    local temp = MakeGobBtn(templates, "Врем. спавн", 40, 40, nil, function()
        SpawnEntryGo(ResolveDesiredEntry(entry), true)
    end)
    SetGobIcon(spawn, "Spawn", "Поставить постоянный объект", 40, "Используется введённый Entry. Если поле пустое, берётся шаблон выбранного объекта.")
    SetGobIcon(temp, "SpawnTemporary", "Поставить временно у ног", 40, "Шаблон из поля Entry или выбранного объекта. Временный объект исчезнет.")
    local duplicate = MakeDuplicateGoButton(templates, 40)
    local match = MakeDecorMatchButton(templates, entry, 40)
    table.insert(Ui.templateActions, { box = entry, spawn = spawn, temp = temp, match = match, hint = hint })
    for index, item in ipairs({ {spawn, "Поставить"}, {temp, "Временно"}, {duplicate, "Дубль"}, {match, "Декор"} }) do
        item[1]:SetPoint("TOP", templates, "TOPRIGHT", -252 + (index - 1) * 70, -59)
        GobCaption(item[1], item[2], 70)
    end

    -- Left Column: Move Section
    local MoveSection = ns.CreateNGSection(Manage, "Перемещение", 288, 294)
    MoveSection:SetPoint("TOPLEFT", templates, "BOTTOMLEFT", 0, -8)

    local StepLbl = ns.CreateNGLabel(MoveSection, "Шаг:")
    StepLbl:SetPoint("TOPLEFT", MoveSection, "TOPLEFT", 12, -30)
    local StepBox = ns.CreateNGEditBox(MoveSection, "GobMover_Step", 56, 22)
    StepBox:SetPoint("LEFT", StepLbl, "RIGHT", 6, 0)
    -- NOT SetNumeric: allow decimals and minus
    BindSyncedBox(Ui.stepBoxes, StepBox, stepValueText, SetStepText)

    BuildPresetChips(MoveSection, { "0.05", "0.25", "1", "5" }, 114, -31, 40, 20, function(v)
        SetStepText(v)
    end)

    local PAD = 40
    local PAD_GAP = 4
    local padOriginX = 36
    local padOriginY = -82

    local dirGrid = {
        { "FL", "F", "FR" },
        { "L",  "",  "R"  },
        { "BL", "B", "BR" },
    }
    local dirLabels = {
        FL = "Вперёд-Л", F = "Вперёд", FR = "Вперёд-П",
        L = "Влево", R = "Вправо",
        BL = "Назад-Л", B = "Назад", BR = "Назад-П",
    }

    for row = 1, 3 do
        for col = 1, 3 do
            local dir = dirGrid[row][col]
            local x = padOriginX + (col - 1) * (PAD + PAD_GAP)
            local y = padOriginY - (row - 1) * (PAD + PAD_GAP)
            if dir ~= "" then
                local btn = ns.CreateNGButton(MoveSection, dirLabels[dir], PAD, 32)
                table.insert(Ui.transformButtons, btn)
                SetGobIcon(btn, directionIcons[dir], directionHints[dir], PAD, "Переместить на заданный шаг относительно взгляда персонажа.")
                btn:SetPoint("TOPLEFT", MoveSection, "TOPLEFT", x, y)
                btn:SetScript("OnClick", function()
                    TriggerNudge(dir, StepBox)
                end)
            end
        end
    end
    local PickBtn = ns.CreateNGButton(MoveSection, "Выбрать", PAD, 32)
    PickBtn:SetPoint("TOPLEFT", MoveSection, "TOPLEFT", padOriginX + PAD + PAD_GAP, padOriginY - PAD - PAD_GAP)
    PickBtn:SetScript("OnClick", TargetNearestGo)

    local UpBtn = ns.CreateNGButton(MoveSection, "Вверх", 68, 44)
    UpBtn:SetPoint("TOPLEFT", MoveSection, "TOPLEFT", padOriginX + 3 * (PAD + PAD_GAP) + 18, padOriginY)
    UpBtn:SetScript("OnClick", function()
        TriggerNudge("UP", StepBox)
    end)

    local DownBtn = ns.CreateNGButton(MoveSection, "Вниз", 68, 44)
    DownBtn:SetPoint("TOPLEFT", UpBtn, "BOTTOMLEFT", 0, -PAD - 2 * PAD_GAP)
    DownBtn:SetScript("OnClick", function()
        TriggerNudge("DOWN", StepBox)
    end)

    SetGobIcon(PickBtn, "Select", "Выбрать ближайший объект", PAD)
    SetGobIcon(UpBtn, "Up", "Поднять объект", PAD)
    SetGobIcon(DownBtn, "Down", "Опустить объект", PAD)
    local HeightLabel = ns.CreateNGLabel(MoveSection, "Высота")
    HeightLabel:SetPoint("BOTTOM", UpBtn, "TOP", 0, 6)
    HeightBadge(MoveSection, UpBtn, -PAD_GAP - PAD / 2)
    local MoveHint = ns.CreateNGLabel(MoveSection, "Горизонталь - относительно взгляда персонажа.\nВысота - вверх и вниз.")
    MoveHint:SetPoint("TOPLEFT", 12, -238)
    MoveHint:SetPoint("TOPRIGHT", -12, -238)
    MoveHint:SetWordWrap(true)

    -- Right Column: Rotation + Scale Sections
    local RotSection = ns.CreateNGSection(Manage, "Поворот (курс) / наклон", nil, 208)
    RotSection:SetPoint("TOPLEFT", MoveSection, "TOPRIGHT", 8, 0)
    RotSection:SetPoint("TOPRIGHT", templates, "BOTTOMRIGHT", 0, -8)

    local RotLbl = ns.CreateNGLabel(RotSection, "Угол (град):")
    RotLbl:SetPoint("TOPLEFT", RotSection, "TOPLEFT", 12, -30)
    local RotBox = ns.CreateNGEditBox(RotSection, "GobMover_RotStep", 54, 22)
    RotBox:SetPoint("LEFT", RotLbl, "RIGHT", 6, 0)
    BindSyncedBox(Ui.rotBoxes, RotBox, rotValueText, SetRotText)

    BuildPresetChips(RotSection, { { "5°", "5" }, { "15°", "15" }, { "45°", "45" }, { "90°", "90" } }, 12, -58, 36, 20, function(v)
        SetRotText(v)
    end)

    local CwBtn = ns.CreateNGButton(RotSection, "По часовой", 104, 24)
    CwBtn:SetPoint("TOPLEFT", RotSection, "TOPLEFT", 12, -86)
    CwBtn:SetScript("OnClick", function()
        TriggerYaw(-1, RotBox)
    end)

    local CcwBtn = ns.CreateNGButton(RotSection, "Против часовой", 118, 24)
    CcwBtn:SetPoint("LEFT", CwBtn, "RIGHT", 6, 0)
    CcwBtn:SetScript("OnClick", function()
        TriggerYaw(1, RotBox)
    end)

    local ResetBtn = ns.CreateNGButton(RotSection, "Сброс поворота", 116, 24)
    ResetBtn:SetPoint("LEFT", CcwBtn, "RIGHT", 6, 0)
    ResetBtn:SetScript("OnClick", TriggerResetRotation)

    -- Tilt: pitch up/down, roll L/R, forward/back
    local PitchUpBtn = ns.CreateNGButton(RotSection, "Вперёд", 76, 24)
    PitchUpBtn:SetPoint("TOPLEFT", CwBtn, "BOTTOMLEFT", 0, -26)
    PitchUpBtn:SetScript("OnClick", function()
        TriggerTilt(1, 0, RotBox)
    end)

    local PitchDnBtn = ns.CreateNGButton(RotSection, "Назад", 76, 24)
    PitchDnBtn:SetPoint("LEFT", PitchUpBtn, "RIGHT", 6, 0)
    PitchDnBtn:SetScript("OnClick", function()
        TriggerTilt(-1, 0, RotBox)
    end)

    local RollLBtn = ns.CreateNGButton(RotSection, "Влево", 76, 24)
    RollLBtn:SetPoint("LEFT", PitchDnBtn, "RIGHT", 14, 0)
    RollLBtn:SetScript("OnClick", function()
        TriggerTilt(0, 1, RotBox)
    end)

    local RollRBtn = ns.CreateNGButton(RotSection, "Вправо", 76, 24)
    RollRBtn:SetPoint("LEFT", RollLBtn, "RIGHT", 6, 0)
    RollRBtn:SetScript("OnClick", function()
        TriggerTilt(0, -1, RotBox)
    end)

    SetGobIcon(CwBtn, "Clockwise", "Повернуть по часовой стрелке", 40)
    SetGobIcon(CcwBtn, "Counterclockwise", "Повернуть против часовой стрелки", 40)
    SetGobIcon(ResetBtn, "Reset", "Сброс углов", 40)
    SetGobIcon(PitchUpBtn, "PitchUp", "Увеличить наклон", 40)
    SetGobIcon(PitchDnBtn, "PitchDown", "Уменьшить наклон", 40)
    SetGobIcon(RollLBtn, "RollLeft", "Крен влево", 40)
    SetGobIcon(RollRBtn, "RollRight", "Крен вправо", 40)

    local PitchLabel = ns.CreateNGLabel(RotSection, "Наклон")
    PitchLabel:SetPoint("BOTTOMLEFT", PitchUpBtn, "TOPLEFT", 0, 4)
    local RollLabel = ns.CreateNGLabel(RotSection, "Крен")
    RollLabel:SetPoint("BOTTOMLEFT", RollLBtn, "TOPLEFT", 0, 4)

    -- Scale Section (Right Column bottom, aligned with MoveSection bottom)
    local ScaleSection = ns.CreateNGSection(Manage, "Масштаб", nil, 78)
    ScaleSection:SetPoint("TOPLEFT", RotSection, "BOTTOMLEFT", 0, -8)
    ScaleSection:SetPoint("TOPRIGHT", RotSection, "BOTTOMRIGHT", 0, -8)

    local ScaleLbl = ns.CreateNGLabel(ScaleSection, "Размер:")
    ScaleLbl:SetSize(72, 22)
    ScaleLbl:SetPoint("TOPLEFT", ScaleSection, "TOPLEFT", 8, -36)
    table.insert(Ui.scaleLabels, ScaleLbl)

    local ScaleBox = ns.CreateNGEditBox(ScaleSection, "GobMover_Scale", 50, 22)
    ScaleBox:SetPoint("LEFT", ScaleLbl, "RIGHT", 4, 0)
    BindSyncedBox(Ui.scaleBoxes, ScaleBox, scaleValueText, SetScaleText)

    local ScaleBtn = ns.CreateNGButton(ScaleSection, "Применить размер", 88, 24)
    ScaleBtn:SetPoint("LEFT", ScaleBox, "RIGHT", 8, 0)
    ScaleBtn:SetScript("OnClick", function()
        TriggerScale(ScaleBox)
    end)

    local ScaleDownBtn = CreateScaleIcon(ScaleSection, ScaleBox, -1, 32)
    ScaleDownBtn:SetPoint("LEFT", ScaleBox, "RIGHT", 4, 0)
    local ScaleUpBtn = CreateScaleIcon(ScaleSection, ScaleBox, 1, 32)
    ScaleUpBtn:SetPoint("LEFT", ScaleDownBtn, "RIGHT", 4, 0)
    ScaleBtn:ClearAllPoints()
    ScaleBtn:SetPoint("LEFT", ScaleUpBtn, "RIGHT", 4, 0)
    ScaleBtn:SetText("Применить")
    SetGobIcon(ScaleBtn, "Apply", "Применить масштаб", 32, "Применить указанное значение к объекту или группе.")
    for _, button in ipairs({ UpBtn, DownBtn, CwBtn, CcwBtn, PitchUpBtn, PitchDnBtn, RollLBtn, RollRBtn, ScaleBtn }) do
        table.insert(Ui.transformButtons, button)
    end
    table.insert(Ui.resetButtons, ResetBtn)

    local WorldSection = ns.CreateNGSection(Manage, "Действия только с выбранным объектом", nil, 98)
    WorldSection:SetPoint("TOPLEFT", MoveSection, "BOTTOMLEFT", 0, -8)
    WorldSection:SetPoint("TOPRIGHT", ScaleSection, "BOTTOMRIGHT", 0, -8)

    local GoToBtn = MakeGobBtn(WorldSection, "К объекту", 88, 22, nil, function()
        if RequireTarget() then SendWorldCommand(".go gameobject " .. tostring(activeGuid), "gobmover:go") end
    end)
    GoToBtn:SetPoint("TOPLEFT", WorldSection, "TOPLEFT", 12, -74)

    local MoveHereBtn = MakeGobBtn(WorldSection, "Перенести к себе", 122, 22, nil, function()
        if RequireTarget() then SendWorldCommand(".gobject move " .. tostring(activeGuid), "gobmover:movehere") end
    end)
    MoveHereBtn:SetPoint("LEFT", GoToBtn, "RIGHT", 6, 0)

    local ActivateBtn = MakeGobBtn(WorldSection, "Активировать", 100, 22, nil, function()
        if RequireTarget() then ConfirmWorldAction("activate", activeGuid) end
    end)
    ActivateBtn:SetPoint("LEFT", MoveHereBtn, "RIGHT", 6, 0)

    local CheckInfoBtn = MakeGobBtn(WorldSection, "Инфо в чат", 90, 22, nil, function()
        if RequireTarget() then SendWorldCommand(".gobject check " .. tostring(activeGuid), "gobmover:check") end
    end)
    CheckInfoBtn:SetPoint("LEFT", ActivateBtn, "RIGHT", 6, 0)

    local ToGroupBtn = MakeGobBtn(WorldSection, "В группу...", 86, 22, nil, OpenInGobGroup)
    ToGroupBtn:SetPoint("LEFT", CheckInfoBtn, "RIGHT", 6, 0)

    local DeleteGoBtn = MakeGobBtn(WorldSection, "Удалить GO", 96, 22, "danger", function()
        ConfirmWorldAction("delete", activeGuid)
    end)
    DeleteGoBtn:SetPoint("LEFT", ToGroupBtn, "RIGHT", 6, 0)

    SetGobIcon(GoToBtn, "Teleport", "Телепортироваться к объекту", 36)
    SetGobIcon(MoveHereBtn, "Pull", "Перенести объект к персонажу", 36)
    SetGobIcon(ActivateBtn, "Activate", "Активировать объект", 36, "Проверьте GUID и подтвердите действие.")
    SetGobIcon(CheckInfoBtn, "Info", "Информация об объекте в чат", 36)
    SetGobIcon(ToGroupBtn, "Group", "Открыть управление группами", 36, "Подставить GUID выбранного объекта в окно групп.")
    SetGobIcon(DeleteGoBtn, "Delete", "Удалить объект", 36, "Потребуется подтверждение.")
    local operations = {
        {GoToBtn, "К объекту"}, {MoveHereBtn, "К себе"}, {ActivateBtn, "Активировать"},
        {CheckInfoBtn, "Сведения"}, {ToGroupBtn, "В группу"}, {DeleteGoBtn, "Удалить"},
    }
    for i, operation in ipairs(operations) do
        local action, caption = operation[1], operation[2]
        table.insert(Ui.worldActions, action)
        action:ClearAllPoints()
        action:SetPoint("TOP", WorldSection, "TOP", (i - 3.5) * 90, -32)
        GobCaption(action, caption, 88)
    end
    local deleteOutline = CreateFrame("Frame", nil, DeleteGoBtn, "BackdropTemplate")
    deleteOutline:SetPoint("TOPLEFT", -1, 1)
    deleteOutline:SetPoint("BOTTOMRIGHT", 1, -1)
    deleteOutline:SetBackdrop({edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1})
    deleteOutline:SetBackdropBorderColor(0.8, 0.25, 0.25, 0.9)

    SetEditMode(editMode)

    -- -----------------------------------------------------------------------
    -- Tab: Personal objects (AIO GetMineList -> VirtualList)
    -- -----------------------------------------------------------------------
    local Mine = CreateTabFrame("mine", true)
    local mineShowAllPhases = false

    local MineTitle = Mine:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    MineTitle:SetText("Личные объекты")
    MineTitle:SetTextColor(ns.COLORS.goldRaw.r, ns.COLORS.goldRaw.g, ns.COLORS.goldRaw.b)
    MineTitle:SetPoint("TOPLEFT", Mine, "TOPLEFT", 4, -4)

    local MineCount = Mine:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    MineCount:SetPoint("LEFT", MineTitle, "RIGHT", 12, 0)
    MineCount:SetText("Показано: 0")

    local RefreshMineBtn = ns.CreateNGButton(Mine, "Обновить", 100, 24)
    RefreshMineBtn:SetPoint("TOPLEFT", MineTitle, "BOTTOMLEFT", 0, -10)
    RefreshMineBtn:SetScript("OnClick", function()
        if not ns.AIOHandle(AIO_HANDLER, "GetMineList", mineShowAllPhases, 0, 200) then
            ns.PrintError("AIO недоступен для списка личных GO.")
        end
    end)

    local PhaseMineBtn = ns.CreateNGButton(Mine, "Текущая фаза", 130, 24)
    PhaseMineBtn:SetPoint("LEFT", RefreshMineBtn, "RIGHT", 8, 0)
    PhaseMineBtn:SetScript("OnClick", function()
        mineShowAllPhases = not mineShowAllPhases
        PhaseMineBtn:SetText(mineShowAllPhases and "Все фазы" or "Текущая фаза")
        if not ns.AIOHandle(AIO_HANDLER, "GetMineList", mineShowAllPhases, 0, 200) then
            ns.PrintError("AIO недоступен для списка личных GO.")
        end
    end)

    local ChatDumpBtn = ns.CreateNGButton(Mine, "Список в чат", 130, 24)
    ChatDumpBtn:SetPoint("LEFT", PhaseMineBtn, "RIGHT", 8, 0)
    ChatDumpBtn:SetScript("OnClick", function()
        if ns.RunGmCommand then
            ns.RunGmCommand(".gobject list my")
        else
            ns.PrintError("RunGmCommand недоступен.")
        end
    end)

    local mineListHost = CreateFrame("Frame", nil, Mine)
    mineListHost:SetPoint("TOPLEFT", RefreshMineBtn, "BOTTOMLEFT", 0, -10)
    mineListHost:SetPoint("BOTTOMRIGHT", Mine, "BOTTOMRIGHT", -4, 4)
    local mineScroll = NNL.Scroll.CreateFrame(mineListHost)
    mineScroll:SetPoint("TOPLEFT", mineListHost, "TOPLEFT", 0, 0)
    mineScroll:SetPoint("BOTTOMRIGHT", mineListHost, "BOTTOMRIGHT", -22, 0)
    local mineChild = CreateFrame("Frame", nil, mineScroll)
    mineChild:SetSize(560, 400)
    mineScroll:SetScrollChild(mineChild)
    local MineEmpty = mineListHost:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    MineEmpty:SetPoint("TOPLEFT", mineListHost, "TOPLEFT", 10, -16)
    MineEmpty:SetPoint("RIGHT", mineListHost, "RIGHT", -26, 0)
    MineEmpty:SetJustifyH("LEFT")
    MineEmpty:SetText("Нажмите «Обновить», чтобы увидеть свои объекты.")

    local mineList = ns.VirtualList.Create(mineChild, {
        width = 540,
        rowHeight = 34,
        visibleCount = 12,
        onClick = function(row)
            if not row or not row.guid then return end
            if row.entry then
                SetEntryText(tostring(row.entry), nil, row.name)
            end
            _G.NobleNextGobMover.RequestTarget(row.guid)
            ShowTab("manage")
        end,
        renderRow = function(btn, row)
            local fs = btn.fs or btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            btn.fs = fs
            fs:ClearAllPoints()
            fs:SetPoint("TOPLEFT", btn, "TOPLEFT", 6, -3)
            fs:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
            fs:SetJustifyH("LEFT")
            fs:SetText(string.format("%s  |cffaaaaaa[%s]|r", row.name or "?", tostring(row.guid or "-")))

            local sub = btn.sub or btn:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            btn.sub = sub
            sub:ClearAllPoints()
            sub:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 6, 3)
            sub:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
            sub:SetJustifyH("LEFT")
            sub:SetText(string.format("entry %s | map %s | %.1f %.1f %.1f | RP %s",
                tostring(row.entry or "-"),
                tostring(row.map or "-"),
                tonumber(row.x) or 0, tonumber(row.y) or 0, tonumber(row.z) or 0,
                tostring(row.phaseId or 0)))
        end,
    })

    Ui.renderMine = function(mineRows)
        mineList:SetRows(mineRows)
        MineEmpty:SetText("Объектов в выбранных фазах пока нет.")
        MineEmpty:SetShown(#mineRows == 0)
        MineCount:SetText(string.format("Показано: %d%s", #mineRows,
            mineShowAllPhases and " (все фазы)" or " (текущая фаза)"))
    end
    if #Ui.mineRows > 0 then Ui.renderMine(Ui.mineRows) end

    ShowTab("manage")
    return f
end

local function ShowGobMover(msg)
    msg = tostring(msg or ""):lower():match("^%s*(.-)%s*$") or ""
    if msg == "mini" or msg == "float" or msg == "compact" then
        _G.NobleNextGobMover.OpenMiniSuite()
        return
    end
    ns.ShowModule("Gob Mover")
end

C_Timer.After(0, function()
    ns.RegisterSlashCommand("NNGOBMOVER", ShowGobMover, { "nngobmover", "nngomover" })
    ns.RegisterSlashCommand("NNGOBMINI", function()
        _G.NobleNextGobMover.OpenMiniSuite()
    end, { "nngobmini", "nngomini" })
end)

if ns.RegisterQuickAction then
    ns.RegisterQuickAction({
        id = "gobmini",
        title = "Мини-пульт объектов",
        icon = "Interface\\Icons\\garrison_building_workshop",
        order = 205,
        requiredLevel = 2,
        allowInCombat = true,
        onClick = function()
            return _G.NobleNextGobMover.OpenMiniSuite()
        end,
    })
end

if ns.Subscribe then
    if NNL.Window and NNL.Window.GetPreferences then
        ns.Subscribe("UI_LAYOUT_CHANGED", "gm.gobmover-layout", function(reset)
            for _, window in pairs(MiniSuite) do
                if type(window) == "table" and window.Relayout then window:Relayout(true) end
            end
            if reset and MiniSuite.toolbox and MiniSuite.inspector then
                MiniSuite.inspector:DockTo(MiniSuite.toolbox, "RIGHT", 6, 0)
                if MiniSuite.history then MiniSuite.history:DockTo(MiniSuite.toolbox, "LEFT", 6, 0) end
                if MiniSuite.search then MiniSuite.search:DockTo(MiniSuite.inspector, "BOTTOM", 0, 6) end
            end
        end)
    end
    ns.Subscribe("ACCESS_CHANGED", "gm.gobmover-mini", function()
        if not (ns.Access and ns.Access.Allows(2)) then
            _G.NobleNextGobMover.CloseMiniSuite()
        end
    end)
end

ns.RegisterModule("Gob Mover", InitGobMoverModule, "Редактирование GameObject (встроенный + модульный мини-режим)")
