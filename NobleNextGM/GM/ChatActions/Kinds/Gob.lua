-- Loaded through the NobleNextGM private extension namespace.
-- GM/ChatActions/Kinds/Gob.lua - GO chat buttons (payload совместим с прежним GobChat)

local _, ns = ...

local R = ns.ChatActions
if not R or not R.RegisterKind then
    return
end

local BTN = {
    sel      = { label = "Выбрать", color = "info", path = "movego", tip = "Выбрать объект для правки, не открывая пульт." },
    move     = { label = "Пульт GO", color = "editor", path = "movego", tip = "Открыть пульт для перемещения, поворота и изменения размера этого объекта." },
    info     = { label = "Сведения", color = "info", path = "gobject.check", tip = "Показать координаты, фазу и ограничения на удаление." },
    layers   = { label = "Слои", color = "editor", path = "rps.phase.layer", tip = "Открыть редактор слоёв видимости объекта." },
    go       = { label = "Телепорт", color = "move", path = "go.gameobject", tip = "Перенести вашего персонажа к объекту." },
    add      = { label = "Создать", color = "create", path = "gobject.add", tip = "После подтверждения создать постоянный объект по этому шаблону на месте персонажа." },
    activate = { label = "Активировать", color = "danger", path = "gobject.activate", tip = "Привести в действие дверь или кнопку после подтверждения." },
    del      = { label = "Удалить", color = "danger", path = "gobject.delete", tip = "После подтверждения навсегда удалить этот объект из мира." },
    group    = { label = "Группа GO", color = "convert", path = "gobject.group.use", tip = "Проверить и выбрать группу в панели групп GO." },
}
local BUTTON_ORDER = { "sel", "move", "info", "layers", "go", "add", "activate", "del" }
local LOOKUP_ORDER, GROUP_ORDER = { "add" }, { "group" }

-- Older servers do not include single-object permissions in NN_GOBGROUP CAPS.
-- An explicit denial applies to existing links and open prompts as well.
local function Available(action)
    local packets = ns.GobGroupPackets
    local caps = packets and packets.GetCapsMap and packets.GetCapsMap()
    return BTN[action] and (not caps or (caps[BTN[action].path] ~= false
        and (action ~= "group" or caps["gobject.group.info"] ~= false)))
end

local function TemplateId(entry)
    local id = ns.Util.SpawnId(entry)
    if type(id) == "number" and id <= 4294967295 then return tostring(id) end
end

-- Server commands are canonical GM commands: .gobject add, .gobject delete,
-- .go gameobject, .gobject activate, .gobject check. The transport
-- (CommandQueue -> normalizeGmCommand) keeps exactly one leading dot, so send
-- the dotted form explicitly to make the wire contract unambiguous.
local function CanonicalCommand(cmd)
    cmd = tostring(cmd or ""):match("^%s*(.-)%s*$")
    if cmd == "" then return nil end
    cmd = cmd:gsub("^[%./]+", "")
    if cmd == "" then return nil end
    return "." .. cmd
end

local function SendCmd(cmd)
    if not R.IsAllowed or not R.IsAllowed() then return end
    cmd = CanonicalCommand(cmd)
    if not cmd then return end
    if ns.EnqueueCommand then
        ns.EnqueueCommand(cmd, { tag = "gobchat", requiredLevel = 2 })
    elseif ns.RunGmCommand then
        ns.RunGmCommand(cmd)
    else
        ns.PrintError("RunGmCommand недоступен.")
    end
end

local function SetGobMoverTarget(guid, name, entry)
    if not R.IsAllowed or not R.IsAllowed() then return end
    guid = ns.Util.SpawnId(guid)
    if not guid then
        return
    end
    name = name or ("GO " .. tostring(guid))
    local mover = _G.NobleNextGobMover
    if mover and mover.SetTarget and mover.SetTarget(guid, name, nil, entry) == false then return end
    if ns.SelectionContext and ns.SelectionContext.SetGo then
        ns.SelectionContext.SetGo(guid, entry, name)
    end
    -- GobGroup consumes the SelectionContext event above; do not notify it twice.
end

local function OpenGobMover()
    if ns.ShowModule then
        ns.ShowModule("Gob Mover")
        return
    end
    if SlashCmdList and SlashCmdList["NNGOBMOVER"] then
        SlashCmdList["NNGOBMOVER"]()
    end
end

local function MakeGobLink(action, guid, entry, label, color)
    return R.MakeLink("gob", action, guid, entry, label, color)
end

-- Bind chat actions to a recent system reply without changing the existing
-- wire format. Keep lookup entries, group roots and spawns in separate spaces.
local CONFIRM_AGE = 30
local function RowKey(group, guid, entry)
    if group then return "group:" .. guid end
    return guid == "0" and "entry:" .. entry or guid
end

local function Current(row, action)
    return row and R.RecentRow("gob", row.key) == row and row.actions[action] and Available(action)
end

local function BuildButtons(order, guid, entry)
    local parts, actions = {}, {}
    for _, key in ipairs(order) do
        if (key ~= "add" or entry) and Available(key) then
            local def = BTN[key]
            parts[#parts + 1] = MakeGobLink(key, guid, entry, def.label, ns.ActionColors[def.color])
            actions[key] = true
        end
    end
    local key = RowKey(order == GROUP_ORDER, guid, entry)
    R.RememberRow("gob", key, #parts > 0 and { entry = entry, actions = actions } or nil)
    if #parts == 0 then return "" end
    return " " .. table.concat(parts, " ")
end

local function BuildGobButtons(guid, entry)
    guid = ns.Util.SpawnId(guid)
    if not guid then return "" end
    return BuildButtons(BUTTON_ORDER, tostring(guid), TemplateId(entry))
end

local function BuildEntrySpawnButtons(entry)
    entry = TemplateId(entry)
    if not entry then return "" end
    return BuildButtons(LOOKUP_ORDER, "0", entry)
end

-- A newer prompt or access change must invalidate the previous callback, even
-- when the same GUID is clicked again or access is subsequently restored.
local pendingConfirmation
local function CancelConfirmation()
    local request = pendingConfirmation
    pendingConfirmation = nil
    if request and StaticPopup_Hide then StaticPopup_Hide(request.key) end
end

local CONFIRM = {
    add = { key = "NOBLENEXT_GOBCHAT_ADD", command = "gobject add ",
        text = "Создать постоянный объект по шаблону %s на месте персонажа?" },
    del = { key = "NOBLENEXT_GOBCHAT_DELETE", command = "gobject delete ",
        text = "Навсегда удалить объект с GUID %s из мира?" },
    activate = { key = "NOBLENEXT_GOBCHAT_ACTIVATE", command = "gobject activate ",
        text = "Активировать объект с GUID %s?" },
}

local function ConfirmAction(action, id, row, guid)
    CancelConfirmation()
    local def = CONFIRM[action]
    local request = { key = def.key, expires = GetTime() + CONFIRM_AGE }
    pendingConfirmation = request
    local function clear()
        if pendingConfirmation == request then pendingConfirmation = nil end
    end
    local text = string.format(def.text, id)
    if action == "add" and guid ~= "0" then
        text = text .. "\nИсходный объект (GUID " .. guid .. ") останется на месте."
    end
    StaticPopupDialogs[def.key] = {
        text = text,
        button1 = BTN[action].label,
        button2 = "Отмена",
        OnAccept = function()
            if pendingConfirmation ~= request then return end
            clear()
            if GetTime() >= request.expires or not Current(row, action) then
                ns.PrintError("Действие устарело или недоступно. Запросите сведения ещё раз.")
                return
            end
            SendCmd(def.command .. id)
        end,
        OnCancel = clear,
        OnHide = clear,
        timeout = CONFIRM_AGE,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
    StaticPopup_Show(def.key)
end

if ns.Subscribe then ns.Subscribe("SELECTION_GO_CHANGED", "gob-chat-confirm", CancelConfirmation) end

local function ExtractStandaloneTemplateId(msg)
    -- Never take the suffix of GUID:, MapID: or PhaseID: for a template.
    return msg:match("%f[%a]ID:%s*(%d+)")
end

local function ExtractGoIdentity(msg)
    -- Names are display text, even when they contain literal ID: or GUID: tokens.
    msg = msg:gsub("%[[^%]\r\n]+%]", "")
    local link = msg:match("|Hgameobject:(%d+)|h")
    local listed = msg:match("(%d+)%s*%(Entry:") or msg:match("^%s*(%d+)%s*%-")
    local guid = msg:match("GUID:%s*(%d+)") or link or listed
    local template = msg:match("Add%s+Game%s+Object%s+'?(%d+)'?") or msg:match("%(Entry:%s*(%d+)%)")
    local entry = ExtractStandaloneTemplateId(msg) or template
    -- Never offer a world action if the visible row disagrees with its link.
    if (link and link ~= guid) or (listed and listed ~= guid) or (template and template ~= entry) then
        return nil
    end
    for value in msg:gmatch("GUID:%s*(%d+)") do if value ~= guid then return nil end end
    for value in msg:gmatch("%f[%a]ID:%s*(%d+)") do if value ~= entry then return nil end end
    for value in msg:gmatch("|Hgameobject:(%d+)|h") do if value ~= guid then return nil end end
    return guid, entry
end

local function ExtractGoTemplateEntry(msg)
    local entry = msg:match("|Hgameobject_entry:(%d+)|h")
    if entry then
        local listed = msg:match("^%s*(%d+)%s*%-")
        if (listed and listed ~= entry) or msg:find("|Hgameobject:", 1, true) then return nil end
        for value in msg:gmatch("|Hgameobject_entry:(%d+)|h") do if value ~= entry then return nil end end
        return entry
    end
    if not msg:find("|Hgameobject:", 1, true) and not msg:find("(Entry:", 1, true) then
        entry = msg:match("^%s*(%d+)%s*%-%s*%[")
    end
    return entry
end

local function IsGoEntryLookupMessage(msg)
    if msg:find("|Hgameobject_entry:", 1, true) then
        return true
    end
    if msg:match("^%s*%d+%s*%-%s*%[")
        and not msg:find("|Hgameobject:", 1, true)
        and not msg:find("(Entry:", 1, true)
    then
        return true
    end
    return false
end

local function IsActionableGoMessage(msg)
    if msg:match("^%s*Selected object%s*:") then
        return true
    end
    -- .gobject check / target detail lines also carry GUID:/ID:
    if msg:find("|Hgameobject:", 1, true)
        and msg:match("GUID:%s*%d+")
        and ExtractStandaloneTemplateId(msg)
    then
        return true
    end
    if msg:find("Add Game Object", 1, true) then
        return true
    end
    -- near / list rows: "guid (Entry: entry) - |Hgameobject:..."
    if msg:match("%d+%s*%(Entry:%s*%d+%)") then
        return true
    end
    if msg:find("|Hgameobject:", 1, true) and msg:match("^%s*%d+%s*%-") then
        return true
    end
    return false
end

local function HandleGobAction(action, guid, entry, context)
    if not R.IsAllowed or not R.IsAllowed() or not Available(action) then return end
    if context then
        local button = context.button
        if (issecretvalue and issecretvalue(button)) or button ~= "LeftButton"
            or (IsModifiedClick and IsModifiedClick("CHATLINK")) then return end
    end
    if issecretvalue and (issecretvalue(guid) or issecretvalue(entry)) then return end
    local spawn = ns.Util.SpawnId(guid)
    if not spawn and not (action == "add" and (guid == "0" or guid == 0)) then return end
    guid = tostring(spawn or 0)
    local requiresEntry = entry ~= nil or action == "add"
    entry = TemplateId(entry)
    if requiresEntry and not entry then return end
    local row
    -- Keep direct selection available to the mapper. Chat clicks and every
    -- mutation require the exact GUID/entry pair that produced the link.
    if context or action ~= "sel" then
        row = R.RecentRow("gob", RowKey(action == "group", guid, entry))
        if not Current(row, action) or row.entry ~= entry then
            ns.PrintError("Ссылка устарела. Запросите сведения ещё раз.")
            return
        end
    end
    if CONFIRM[action] then
        ConfirmAction(action, action == "add" and entry or guid, row, guid)
        return
    end
    if action == "group" then
        local panel = ns.GobGroupPanel
        if panel and panel.OpenForGuid then return panel.OpenForGuid(guid) end
        ns.PrintError("Панель групп GO недоступна.")
        return
    end

    if action == "layers" then
        ns.PhaseLayers.Open("gameobject", guid)
        return
    end
    if action == "sel" or action == "move" then
        -- Both paths clear the current target before requesting a new one.
        -- Ordinary mapper use outside a plot does not require a service shelf.
        if InCombatLockdown and InCombatLockdown() then return ns.PrintError("Дождитесь окончания боя.") end
        local editor = ns.Properties
        local state = editor and editor.WorldWorkshopState and editor.WorldWorkshopState()
        if state and state.active then
            return ns.PrintError("Перед выбором GO закройте редактор через /nnplot off.")
        end
        if state and (state.busy or state.pending) then
            return ns.PrintError("Дождитесь подтверждения сервера.")
        end
        local mover = _G.NobleNextGobMover
        if action == "move" and mover and mover.OpenForGuid then
            mover.OpenForGuid(guid)
            return
        end
        if not mover or not mover.RequestTarget then
            ns.PrintError("Пульт маппера недоступен.")
            return
        end
        if mover.RequestTarget(guid) and action == "move" then OpenGobMover() end
        return
    end

    if action == "go" then
        SendCmd("go gameobject " .. guid)
        return
    end

    if action == "info" then
        SendCmd("gobject check " .. guid)
        return
    end
end

local function ExtractGoName(msg)
    return msg:match("|Hgameobject:%d+|h%[(.-)%]|h")
        or msg:match("%[([^%]]+)%]%s*GUID:")
end

-- LANG_GAMEOBJECT_DETAIL wraps the hyperlink in |cffffffff...|r. Parse the
-- visible record without color escapes, but keep the original chat text intact.
local function parseText(msg)
    return (msg:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- .gobject target часто шлёт заголовок "Selected object:" и GUID-строку
-- отдельными CHAT_MSG_SYSTEM; связываем их для авто-SetTarget.
local pendingTargetSelect
local function isSelectedHeader(msg) return msg:match("^%s*Selected object%s*:") ~= nil end
local function isPlainSelectedRecord(msg)
    return msg:match("^%s*%[[^%]\r\n]+%]%s*GUID:%s*%d+%s+ID:%s*%d+") ~= nil
        or msg:match("^%s*GUID:%s*%d+%s+ID:%s*%d+") ~= nil
end
local function isSelectedRecord(msg)
    return isPlainSelectedRecord(msg)
        or msg:match("^%s*|Hgameobject:%d+|h%[[^%]\r\n]+%]|h%s*GUID:%s*%d+%s+ID:%s*%d+") ~= nil
end
local function isOtherEntity(msg)
    return msg:find("|Hcreature:", 1, true) or msg:find("|Hcreature_entry:", 1, true)
        or msg:match("^Creature name:")
        or msg:find("|Hunit:", 1, true) or msg:match("^%s*Selected creature")
        or msg:match("^%s*Selected unit")
end

-- A blueprint receipt repeats the same root in text, link, label and command.
-- Do not infer the root from arbitrary gameobject hyperlinks or blueprint names.
local function GroupRoot(msg)
    return msg:match("^%.gobject group create: root (%d+) активен%.$")
        or msg:match("^Активная группа: root (%d+)%.$")
        or msg:match("^Поставлен шаблон «[^|\r\n]+» как группа (%d+) " .. string.char(226, 128, 148) .. " |Hgameobject:%1|h%[%1%]|h%. Возьмите группу: %.gobject group use %1$")
end

local function Match(msg)
    msg = parseText(msg)
    local now = GetTime and GetTime() or 0
    if pendingTargetSelect and now >= pendingTargetSelect.expires then pendingTargetSelect = nil end
    -- Blueprint names are arbitrary display text, never a fallback GO record.
    if msg:match("^Поставлен шаблон") then
        pendingTargetSelect = nil
        return GroupRoot(msg)
    end
    if isOtherEntity(msg) then pendingTargetSelect = nil; return false end
    if isSelectedHeader(msg) then return true end
    if pendingTargetSelect then
        if isSelectedRecord(msg) then return true end
        -- Some LANG_GAMEOBJECT_DETAIL layouts put [name] on its own line.
        -- Permit that one optional line, never an arbitrary unbounded context.
        local name = msg:match("^%s*%[([^%]\r\n]+)%]%s*$")
        if name and not pendingTargetSelect.name then pendingTargetSelect.name = name; return false end
        pendingTargetSelect = nil
    end
    -- Near/list/add output still gets its own buttons, but cannot consume a
    -- preceding target header as permission to select a different object.
    return GroupRoot(msg) or IsGoEntryLookupMessage(msg) or IsActionableGoMessage(msg)
end

local function NotifyChatRecord(record)
    local mover = _G.NobleNextGobMover
    if mover and type(mover.OnChatRecord) == "function" then
        pcall(mover.OnChatRecord, record)
    end
end

local function Rewrite(msg)
    local original = msg
    msg = parseText(msg)
    local root = GroupRoot(msg)
    if root then
        pendingTargetSelect = nil
        if not ns.Util.SpawnId(root) then return original end
        return original .. BuildButtons(GROUP_ORDER, root)
    end
    local selectedBody = msg:match("^%s*Selected object%s*:%s*(.-)%s*$")
    if selectedBody then
        pendingTargetSelect = { expires=(GetTime and GetTime() or 0) + 1 }
        if selectedBody ~= "" and not isSelectedRecord(selectedBody) then
            pendingTargetSelect.name = selectedBody:match("^%[([^%]\r\n]+)%]$")
            if not pendingTargetSelect.name then pendingTargetSelect = nil end
        end
        if pendingTargetSelect and (selectedBody == "" or pendingTargetSelect.name) then
            return original
        end
    end

    if IsGoEntryLookupMessage(msg) then
        pendingTargetSelect = nil
        local entry = TemplateId(ExtractGoTemplateEntry(msg))
        if entry then
            local name = msg:match("|Hgameobject_entry:%d+|h%[(.-)%]|h") or msg:match("%[([^%]]+)%]")
            NotifyChatRecord({ entry = tonumber(entry), name = name, kind = "lookup" })
            return original .. BuildEntrySpawnButtons(entry)
        end
        return original
    end
    if IsActionableGoMessage(msg) or (pendingTargetSelect and isPlainSelectedRecord(msg)) then
        local guid, entry = ExtractGoIdentity(msg)
        entry = TemplateId(entry)
        local spawn = ns.Util.SpawnId(guid)
        if not spawn then
            pendingTargetSelect = nil
            return original
        end
        local goName = ExtractGoName(msg) or (pendingTargetSelect and pendingTargetSelect.name)
        NotifyChatRecord({ guid = spawn, entry = tonumber(entry), name = goName, kind = "world" })
        if pendingTargetSelect and (isSelectedRecord(msg) or (selectedBody and isSelectedRecord(selectedBody))) then
            SetGobMoverTarget(guid, goName, entry)
            pendingTargetSelect = nil
        end
        return original .. BuildGobButtons(guid, entry)
    end
    return original
end

local function GobTooltip(action, guid, entry)
    local def = BTN[action]
    if not def then return end
    local target
    if action == "add" then
        if not TemplateId(entry) then return end
        target = "Шаблон " .. entry
    else
        if not ns.Util.SpawnId(guid) then return end
        target = "GUID " .. guid
    end
    local row = R.RecentRow("gob", RowKey(action == "group", guid, entry))
    return def.label .. " (" .. target .. ")", Current(row, action) and row.entry == entry and def.tip
end

R.RegisterKind("gob", {
    match = Match,
    rewrite = Rewrite,
    handle = HandleGobAction,
    tooltip = GobTooltip,
    reset = function()
        pendingTargetSelect = nil
        CancelConfirmation()
    end,
})

-- Share the existing hover hook across kinds. On 12.1.5 ChatFrameMixin
-- triggers EventRegistry callbacks with the registered owner first.
local TOOLTIP_OWNER = "NobleNextChatActionsGob"

local function showTip(link)
    if not GameTooltip or not R.IsAllowed or not R.IsAllowed() then return end
    local kind, action, guid, entry = R.Parse(link)
    local tooltip = R.kinds[kind] and R.kinds[kind].tooltip
    if not tooltip then return end
    local title, tip = tooltip(action, guid, entry)
    if not title then return end
    GameTooltip:SetOwner(UIParent, "ANCHOR_CURSOR")
    GameTooltip:ClearLines()
    GameTooltip:AddLine(title, 1, 0.82, 0)
    GameTooltip:AddLine(tip or "Действие устарело или недоступно. Запросите сведения ещё раз.", 1, 1, 1, true)
    R._gobTooltipShown = true
    GameTooltip:Show()
end

local function hideTip()
    if R._gobTooltipShown and GameTooltip then
        GameTooltip:Hide()
    end
    R._gobTooltipShown = nil
end

local function RegisterTooltipEvents()
    if R._gobTooltipHooked then
        return true
    end
    if EventRegistry and type(EventRegistry.RegisterCallback) == "function" then
        if type(EventRegistry.UnregisterCallback) == "function" then
            pcall(function()
                EventRegistry:UnregisterCallback("ChatFrame.OnHyperlinkEnter", TOOLTIP_OWNER)
                EventRegistry:UnregisterCallback("ChatFrame.OnHyperlinkLeave", TOOLTIP_OWNER)
            end)
        end
        EventRegistry:RegisterCallback("ChatFrame.OnHyperlinkEnter", function(_, _chatFrame, link)
            showTip(link)
        end, TOOLTIP_OWNER)
        EventRegistry:RegisterCallback("ChatFrame.OnHyperlinkLeave", function()
            hideTip()
        end, TOOLTIP_OWNER)
        R._gobTooltipHooked = true
        return true
    end
    -- Legacy clients (before 12.1.5) only expose the global handlers.
    if type(hooksecurefunc) == "function" and type(ChatFrame_OnHyperlinkEnter) == "function" then
        hooksecurefunc("ChatFrame_OnHyperlinkEnter", function(_, link)
            showTip(link)
        end)
        if type(ChatFrame_OnHyperlinkLeave) == "function" then
            hooksecurefunc("ChatFrame_OnHyperlinkLeave", function()
                hideTip()
            end)
        end
        R._gobTooltipHooked = true
        return true
    end
    return false
end

if not RegisterTooltipEvents() then
    -- ChatFrame/EventRegistry may not exist yet when the extension loads.
    if type(CreateFrame) == "function" and not R._gobTooltipFrame then
        local frame = CreateFrame("Frame")
        R._gobTooltipFrame = frame
        frame:RegisterEvent("ADDON_LOADED")
        frame:RegisterEvent("PLAYER_LOGIN")
        frame:SetScript("OnEvent", function()
            if RegisterTooltipEvents() then
                frame:UnregisterAllEvents()
            end
        end)
    end
end
if ns.Subscribe then ns.Subscribe("ACCESS_CHANGED", "gob-chat-tooltip", hideTip) end

-- Back-compat surface for GobChat callers / Docs
ns.GobChat = ns.GobChat or {}
ns.GobChat.MakeGobLink = function(action, guid, entry, label, color)
    return MakeGobLink(action, guid, entry, label, color)
end
ns.GobChat.BuildGobButtons = BuildGobButtons
ns.GobChat.BuildEntrySpawnButtons = BuildEntrySpawnButtons
ns.GobChat.HandleGobAction = HandleGobAction
