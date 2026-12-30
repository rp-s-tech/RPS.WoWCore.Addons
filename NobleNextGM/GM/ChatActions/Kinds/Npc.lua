-- Loaded through the NobleNextGM private extension namespace.
-- GM/ChatActions/Kinds/Npc.lua - кнопки для .npc near / .lookup creature / spawn GUID

local _, ns = ...

local R = ns.ChatActions
if not R or not R.RegisterKind then
    return
end

local create = { label = "Создать", tone = "create", tip = "После подтверждения создать постоянного НИП у ног персонажа." }
local BTN = {
    sel = { label = "Выбрать", tone = "info", tip = "Выбрать НИП в панели управления." },
    move = { label = "К себе", tone = "move", tip = "Переместить НИП на место персонажа и сохранить новую позицию." },
    go = { label = "Телепорт", tone = "move", tip = "Перенести вашего персонажа к НИП." },
    del = { label = "Удалить", tone = "danger", tip = "После подтверждения навсегда удалить НИП из мира." },
    info = { label = "Сведения", tone = "info", tip = "Показать сведения о НИП, его шаблон и модель." },
    layers = { label = "Слои", tone = "editor", tip = "Открыть редактор слоёв видимости НИП." },
    morph = { label = "Морф", tone = "convert", tip = "Применить модель к выделенной цели или к себе. Проверьте получателя перед подтверждением." },
    add = create, spawn = create,
}
local INSTANCE = { "sel", "move", "go", "del", "info", "layers" }
local INFO_PATTERN = "^NN_NPC_INFO:([1-9]%d*):([1-9]%d*):(%d+)$"

local function Available(action)
    if action ~= "layers" then return BTN[action] ~= nil end
    local packets = ns.GobGroupPackets
    local caps = packets and packets.GetCapsMap and packets.GetCapsMap()
    return not caps or caps["rps.phase.layer"] ~= false
end

local function SendCmd(cmd, tag)
    -- Chat-action callbacks send the same canonical dotted server commands as
    -- the NPC panel. Never trim the dot here: a caller may dispatch through
    -- EnqueueCommand directly and must not rely on transport normalization.
    cmd = tostring(cmd or "")
    if cmd == "" or not R.IsAllowed() then
        return
    end
    if ns.EnqueueCommand then
        ns.EnqueueCommand(cmd, { tag = tag or "npcchat", requiredLevel = 2 })
    elseif ns.RunGmCommand then
        ns.RunGmCommand(cmd)
    else
        ns.PrintError("RunGmCommand недоступен.")
    end
end

local function FormatCmd(path, argValues, fallback)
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
    return fallback
end

local function ExtractNpcName(msg)
    local created = msg:match("^Creature name: (.+) %[[Gg]UID: %d+")
    if created then return created end
    local name = msg:match("|Hcreature:%d+|h%[(.-)%s+X:")
    if name and name ~= "" then
        return name
    end
    name = msg:match("|Hcreature:%d+|h%[(.-)%]|h")
    if name and name ~= "" then
        return name
    end
end

local function ExtractCreatureGuid(msg)
    -- Names can contain literal GUID tokens. Only the server's trailing
    -- bracket identifies a new spawn, including custom NPC variations.
    if msg:match("^Creature name:") then
        return msg:match("%[[Gg]UID: (%d+)%]$") or msg:match("%[[Gg]UID: (%d+), variation: %d+%]$")
    end
    local guid = msg:match("|Hcreature:(%d+)|h")
    if guid then
        local listed = msg:match("^%s*(%d+)%s*%(Entry:")
        if listed and listed ~= guid then return nil end
        for id in msg:gmatch("|Hcreature:(%d+)|h") do if id ~= guid then return nil end end
        return guid
    end
    -- raw add success: Creature ... [GUID: N] / GUID: N
    if msg:lower():find("creature", 1, true) or msg:find("NPC", 1, true) then
        guid = msg:match("[Gg]UID:%s*(%d+)")
    end
    return guid
end

local function ExtractCreatureEntry(msg)
    if msg:match("^Creature name:") then return nil end
    local entry = msg:match("|Hcreature_entry:(%d+)|h")
    if entry then
        return entry
    end
    entry = msg:match("%(Entry:%s*(%d+)%)")
        or msg:match("entry%s*[:=]%s*(%d+)")
    return entry
end

local function IsCreatureEntryLookup(msg)
    return msg:find("|Hcreature_entry:", 1, true) ~= nil
end

local function IsCreatureInstanceMessage(msg)
    if msg:find("|Hcreature:", 1, true) then
        return true
    end
    if msg:match("[Gg]UID:%s*%d+") and (
        msg:lower():find("creature", 1, true)
        or msg:find("NPC", 1, true)
        or msg:find("Spawned", 1, true)
    ) then
        return true
    end
    return false
end

local function TemplateId(value)
    local id = ns.Util.SpawnId(value)
    if type(id) == "number" and id <= 4294967295 then return tostring(id) end
end

local function Buttons(key, guid, entry, actions, display)
    local row = { ids = {} }
    local links = {}
    for _, action in ipairs(actions) do
        if Available(action) and (action ~= "layers" or guid ~= "0") then
            local def = BTN[action]
            local id = action == "morph" and display or entry
            row.ids[action] = id or ""
            links[#links + 1] = R.MakeLink("npc", action, guid, id, def.label, ns.ActionColors[def.tone])
        end
    end
    R.RememberRow("npc", key, row)
    return " " .. table.concat(links, " ")
end

local function CurrentRow(action, guid, entry)
    if not Available(action) then return end
    local key = action == "add" and "lookup:" .. (entry or "")
        or (action == "spawn" or action == "morph") and "info:" .. guid or "npc:" .. guid
    local row = R.RecentRow("npc", key)
    if row and row.ids[action] == (entry or "") then return row end
    if action == "layers" then
        row = R.RecentRow("npc", "info:" .. guid)
        if row and row.ids.layers == entry and entry then return row end
    end
end

-- .morph is the only command here that targets the current unit instead of
-- accepting an explicit spawn GUID. Do not enqueue it behind another command.
local function MorphTarget()
    if not UnitExists or not UnitGUID then return end
    local exists = UnitExists("target")
    if issecretvalue and issecretvalue(exists) then return end
    if not exists then return "self", "свой персонаж" end
    local guid = UnitGUID("target")
    if (issecretvalue and issecretvalue(guid)) or not guid then return end
    local name = UnitName and UnitName("target")
    if (issecretvalue and issecretvalue(name)) or not name then return end
    return guid, name
end

local pending
local function CancelConfirmation()
    local request = pending
    pending = nil
    if request and StaticPopup_Hide then StaticPopup_Hide(request.key) end
end

local function Confirm(action, guid, entry, row)
    local key, question, target
    if action == "del" then
        key = "NOBLENEXT_NPCCHAT_DELETE"
        question = "Навсегда удалить НИП с GUID " .. guid .. " из мира?"
    elseif action == "morph" then
        local name
        target, name = MorphTarget()
        if not target then return ns.PrintError("Выберите видимую цель или снимите выделение для морфа на себя.") end
        key = "NOBLENEXT_NPCCHAT_MORPH"
        question = "Применить модель " .. entry .. "? Получатель - " .. name .. "."
    else
        key = "NOBLENEXT_NPCCHAT_SPAWN"
        question = "Создать постоянного НИП по шаблону " .. entry .. " на месте персонажа?"
    end
    CancelConfirmation()
    local request = { key = key, expires = GetTime() + 30 }
    pending = request
    local function clear()
        if pending == request then pending = nil end
    end
    StaticPopupDialogs[key] = {
        text = "%s", button1 = BTN[action].label, button2 = "Отмена",
        OnAccept = function()
            if pending ~= request then return end
            clear()
            if not R.IsAllowed() or GetTime() >= request.expires or CurrentRow(action, guid, entry) ~= row then
                return ns.PrintError("Действие устарело или недоступно. Запросите сведения ещё раз.")
            end
            if action == "del" then
                SendCmd(FormatCmd("npc delete", { guid = guid, [1] = guid }, ".npc delete " .. guid), "npcchat:del")
            elseif action == "morph" then
                if MorphTarget() ~= target then return ns.PrintError("Получатель изменился. Проверьте цель.") end
                local queue = ns.CommandQueue
                if queue and queue.GetPendingCount and queue.GetPendingCount() > 0 then
                    return ns.PrintError("Дождитесь выполнения предыдущей команды и проверьте цель.")
                end
                SendCmd(".morph " .. entry, "npcchat:morph")
            else
                SendCmd(FormatCmd("npc add", { entry = entry, [1] = entry }, ".npc add " .. entry), "npcchat:" .. action)
                if action == "add" and ns.SelectionContext then ns.SelectionContext.SetNpc(nil, entry, nil) end
            end
        end,
        OnCancel = clear, OnHide = clear,
        timeout = 30, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    StaticPopup_Show(key, question)
end

local function HandleNpcAction(action, guid, entry, context)
    if not R.IsAllowed() then return end
    if context and ((issecretvalue and issecretvalue(context.button)) or context.button ~= "LeftButton"
        or (IsModifiedClick and IsModifiedClick("CHATLINK"))) then return end
    if (issecretvalue and (issecretvalue(guid) or issecretvalue(entry))) or type(guid) ~= "string" then return end
    local row = CurrentRow(action, guid, entry)
    if not row then return ns.PrintError("Ссылка устарела. Запросите сведения ещё раз.") end
    if action == "spawn" or action == "add" or action == "del" or action == "morph" then
        return Confirm(action, guid, entry, row)
    end

    if action == "layers" then
        ns.PhaseLayers.Open("creature", guid)
        return
    end
    if action == "sel" then
        if ns.SelectionContext then
            ns.SelectionContext.SetNpc(guid, entry, nil)
        end
        if ns.Print then
            ns.Print("Выбран НИП с GUID " .. tostring(guid))
        end
        return
    end

    if action == "move" then
        local cmd = FormatCmd("npc move", { guid = guid, [1] = guid }, ".npc move " .. guid)
        SendCmd(cmd, "npcchat:move")
        if ns.SelectionContext then
            ns.SelectionContext.SetNpc(guid, entry, nil)
        end
        return
    end

    if action == "go" then
        local cmd = FormatCmd("go creature", { creature = guid, [1] = guid }, ".go creature " .. guid)
        SendCmd(cmd, "npcchat:go")
        return
    end

    if action == "del" then
        ConfirmNpcDelete(guid)
        return
    end

    if action == "info" then
        if ns.SelectionContext then
            ns.SelectionContext.SetNpc(guid, entry, nil)
        end
        SendCmd(".npc info " .. guid, "npcchat:info")
        return
    end
end

local function Rewrite(msg)
    local template, display, spawn = msg:match(INFO_PATTERN)
    if template then
        if not TemplateId(template) or not TemplateId(display) or (spawn ~= "0" and not ns.Util.SpawnId(spawn)) then return msg end
        return ("НИП %s (Entry %s, DisplayID %s)"):format(spawn, template, display)
            .. Buttons("info:" .. spawn, spawn, template, { "spawn", "morph", "layers" }, display)
    end
    if IsCreatureEntryLookup(msg) then
        local entry = TemplateId(ExtractCreatureEntry(msg))
        local listed = msg:match("^%s*(%d+)%s*%-")
        if entry and (not listed or listed == entry) and not msg:find("|Hcreature:", 1, true) then
            return msg .. Buttons("lookup:" .. entry, "0", entry, { "add" })
        end
        return msg
    end
    if IsCreatureInstanceMessage(msg) then
        local guid = ExtractCreatureGuid(msg)
        local entry = TemplateId(ExtractCreatureEntry(msg))
        local name = ExtractNpcName(msg)
        if ns.Util.SpawnId(guid) then
            if ns.SelectionContext then
                ns.SelectionContext.RememberNearNpc({ guid = guid, entry = entry, name = name,
                    layers = msg:match("%[RP phase: %d+%]%s+%[RP Layers: ([%d+]+)%]") })
            end
            return msg .. Buttons("npc:" .. guid, guid, entry, INSTANCE)
        end
    end
    return msg
end

R.RegisterKind("npc", {
    match = function(msg)
        if msg:find("|Hgameobject:", 1, true) or msg:find("|Hgameobject_entry:", 1, true) then return false end
        return msg:match(INFO_PATTERN) ~= nil or IsCreatureEntryLookup(msg) or IsCreatureInstanceMessage(msg)
    end,
    rewrite = Rewrite,
    handle = HandleNpcAction,
    reset = CancelConfirmation,
    tooltip = function(action, guid, entry)
        local def = BTN[action]
        if not def then return end
        local target = action == "morph" and entry and "DisplayID " .. entry
            or def == create and entry and "Шаблон " .. entry or "GUID " .. guid
        return def.label .. " (" .. target .. ")", CurrentRow(action, guid, entry) and def.tip
    end,
})
