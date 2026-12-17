local widgets, actions, tabs, timers, events, requests = {}, {}, {}, {}, {}, {}
local handlers, sequence, combat = nil, 0, false
local guids = { player = "Player-1-01", target = "Player-1-0A", party1 = "Player-1-0B" }
local function noop() end
local function node(name)
    local f = { scripts = {}, shown = true }
    if name then _G[name] = f end
    widgets[#widgets + 1] = f
    for _, method in ipairs({ "SetPoint", "SetWidth", "SetHeight", "SetSize", "ClearAllPoints",
        "SetJustifyH", "SetNonSpaceWrap", "SetWordWrap", "SetSpacing", "SetAllPoints", "SetColorTexture",
        "SetHighlightTexture", "SetScrollChild", "SetVerticalScroll", "SetFrameStrata", "SetFrameLevel",
        "EnableMouse", "SetClampedToScreen", "SetMovable", "RegisterForDrag" }) do f[method] = noop end
    function f:SetPoint(...) self.anchor = { ... } end
    function f:SetupMenu(callback) self.menu = callback end
    function f:GetFrameLevel() return 1 end
    function f:GetName() return name end
    function f:GetStringHeight() return 80 end
    function f:SetText(text) self.text = text end
    function f:GetText() return self.text end
    function f:CreateTexture() return node() end
    function f:CreateFontString() return node() end
    function f:SetScript(key, fn) self.scripts[key] = fn end
    f.HookScript = f.SetScript
    function f:RegisterEvent(event) events[event] = self end
    function f:IsVisible() return self.shown end
    function f:SetShown(value)
        if self.shown == value then return end
        self.shown = value
        local fn = self.scripts[value and "OnShow" or "OnHide"]
        if fn then fn(self) end
    end
    function f:Show() self:SetShown(true) end
    function f:Hide() self:SetShown(false) end
    return f
end
local function emit(event)
    events[event].scripts.OnEvent(events[event], event)
end
local function contains(value)
    for _, w in ipairs(widgets) do
        if w.text and w.text:find(value, 1, true) then return true end
    end
    return false
end
function CreateFrame(_, name) return node(name) end
function InCombatLockdown() return combat end
function ToggleCharacter(name) assert(name == "ReputationFrame"); ReputationFrame:Show() end
UIParent, UISpecialFrames = node(), {}
CharacterFrame = { Inset = node(), InsetRight = node() }
ReputationFrame = node()
ReputationFrame.ScrollBox = { alpha = 0.85, GetAlpha = function(f) return f.alpha end,
    SetAlpha = function(f, value) f.alpha = value end }
ReputationFrame:Hide()
C_Timer = { After = noop, NewTimer = function(delay, fn)
    assert(delay == 0.2 or (delay >= 5 and delay <= 10))
    local t = { delay = delay, fn = fn, Cancel = function(self) self.cancelled = true end }
    timers[#timers + 1] = t
    return t
end }
function LibStub()
    return { Scroll = { CreateFrame = function() return node() end }, Theme = { Apply = noop } }
end
local ns = {
    CharacterSheet = { installed = true },
    RPSClient = {
        SafeGuid = function(unit) return guids[unit] end,
        RequestId = function() sequence = sequence + 1; return "id-" .. sequence end,
    },
    RegisterQuickAction = function(a) actions[a.id] = a.onClick end,
    RegisterSlashCommand = noop,
    CreateNGTab = function(parent, name, _, fn)
        local anchor = parent.anchor
        assert(anchor[2] == CharacterFrame.Inset and anchor[4] > 66 and anchor[4] + 174 < 260)
        tabs[name] = fn
        return node()
    end,
    SetNGTabSelected = noop,
}
local dir = ROOT .. "/Addons/NobleNext/Modules/Reputation/"
assert(loadfile(dir .. "State.lua"))("NobleNext", ns)
local menus = {}
Menu = { ModifyMenu = function(tag,fn) menus[tag]=fn end }
local post
GameTooltip = node()
function GameTooltip:GetUnit() return "Имя", "party1" end
function GameTooltip:AddLine(line) self.line = line end
Enum = { TooltipDataType = { Unit = 1 } }
TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) post = fn end }
assert(loadfile(dir .. "Frame.lua"))("NobleNext", ns)
local R = ns.Reputation
assert(R.DisplayText("ШРУ — отдел – звено · чин") == "ШРУ - отдел - звено / чин")
assert(R.DisplayText("«Ёж» • цель → роль…") == "«Ёж» / цель -> роль...")
emit("PLAYER_LOGIN")
assert(not R.Send("Request", {op="self", requestId="id"}))
assert(R.TargetGuid("party1") == "11" and not R.TargetGuid("focus"))
guids.focus = "Player-1-FFFFFFFFFFFFFFFF"
assert(R.TargetGuid("focus") == "18446744073709551615")
guids.focus = "Player-2-00000001"
assert(not R.TargetGuid("focus"))
guids.focus = "Creature-0-0-0-0-123-1234"
assert(not R.TargetGuid("focus"))
assert(R.RatingName(8) == "Превознесение" and R.RatingName(0) == "Без оценки")
AIO = {
    AddHandlers = function(channel, h) assert(not handlers and channel == "NN_Reputation"); handlers = h end,
    Handle = function(channel, method, p)
        assert(channel == "NN_Reputation" and method == "Request" and #p.requestId <= 64)
        requests[#requests + 1] = p
        return {}, true
    end,
}
local function reply(p, rows, extra)
    local data = { op = p.op, requestId = p.requestId, targetGuid = p.targetGuid, ok = true, rows = rows }
    for k, v in pairs(extra or {}) do data[k] = v end
    handlers.Result(nil, data)
end
assert(actions.reputation())
assert(#requests == 1 and requests[1].op == "self" and requests[1].targetGuid == nil)
reply(requests[1], { { org = "guard", orgName = "Стража", rating = 7, scope = 2,
    title = "Капитан", story = "Победитель", member = true, roleName = "Офицер" } })
assert(contains("Офицер") and contains("Почтение") and contains("Осведомлённым") and contains("Победитель"))
timers[1].fn()
assert(#requests == 2 and requests[2].requestId ~= requests[1].requestId)
assert(ReputationFrame.ScrollBox.alpha == 0)
tabs["Игровая"]()
assert(ReputationFrame.ScrollBox.alpha == 0.85)
assert(timers[2].cancelled and not contains("Победитель"))
reply(requests[2], { { orgName = "Старые сведения" } })
assert(not contains("Старые сведения"))
tabs["Ролевая"]()
reply(requests[3], {})
assert(contains("пока нет"))
ReputationFrame:Hide()
assert(timers[3].cancelled)

-- A server change clears the old projection before a replacement is ready.
local invalidated = {}
R.On("Invalidate", function(op) invalidated[#invalidated + 1] = op end)
handlers.Invalidate(nil, "case")
handlers.Invalidate(nil, "history")
handlers.Invalidate(nil, "unknown")
handlers.Invalidate(nil, "self")
assert(table.concat(invalidated, ",") == "case,history,self" and #requests == 3)
assert(actions.reputation())
reply(requests[4], { { org = "org", orgName = "Круг", rating = 0, source = "knowledge" } })
assert(contains("Известная организация") and contains("Круг"))
assert(not contains("Не состоите") and not contains("Без оценки"))
local oldTimer = timers[#timers]
handlers.Invalidate(nil, "self")
local debounce = timers[#timers]
assert(oldTimer.cancelled and debounce.delay == 0.2 and not contains("Круг"))
handlers.Invalidate(nil, "self")
assert(debounce == timers[#timers])
debounce.fn()
assert(#requests == 5 and requests[5].op == "self")
handlers.Invalidate(nil, "self")
reply(requests[5], { { orgName = "Устаревшее знание" } })
assert(not contains("Устаревшее знание"))
ReputationFrame:Hide()
assert(timers[#timers].cancelled)

-- Native inspect can refer to a party unit other than the current target.
InspectFrame = node()
InspectFrame:Hide()
InspectFrame.unit = "party1"
emit("ADDON_LOADED")
InspectFrame:Show()
local native = requests[#requests]
assert(native.op == "inspect" and native.targetGuid == "11" and NobleNextReputationInspect:IsVisible())
reply(native, { { orgName = "Королевство", title = "Командир", story = "Защитник", reason = "Закрыто" } })
assert(contains("Защитник") and not contains("Закрыто"))
emit("PLAYER_TARGET_CHANGED")
assert(contains("Защитник"))
local periodic = timers[#timers]
handlers.Invalidate(nil, "case")
assert(not periodic.cancelled and contains("Защитник"))
handlers.Invalidate(nil, "inspect")
assert(periodic.cancelled and not contains("Защитник"))
timers[#timers].fn()
assert(requests[#requests].op == "inspect" and requests[#requests].targetGuid == "11")
reply(requests[#requests], {})
assert(contains("ничего не известно") and not contains("Защитник"))
InspectFrame:Hide()
assert(not NobleNextReputationInspect:IsVisible() and timers[#timers].cancelled)
assert(actions.reputationInspect())
local previous = requests[#requests]
assert(previous.targetGuid == "10")
guids.target = "Player-1-CC"
emit("PLAYER_TARGET_CHANGED")
reply(previous, { { orgName = "Старая цель" } })
assert(not contains("Старая цель") and not NobleNextReputationInspect:IsVisible())
assert(actions.reputationInspect())
reply(requests[#requests], { { orgName = "Не та цель" } }, { targetGuid = "10" })
assert(not contains("Не та цель") and contains("недоступны"))
timers[#timers].fn()
local missed = requests[#requests]
timers[#timers].fn()
reply(missed, { { orgName = "Поздний ответ" } })
assert(not contains("Поздний ответ") and contains("не ответил"))
reply(requests[#requests], { { orgName = "Союз" } })
assert(contains("Союз"))
timers[#timers].fn()
reply(requests[#requests], nil, {ok = false, code = "forbidden"})
assert(not contains("Союз") and contains("Недостаточно прав"))
emit("PLAYER_LEAVING_WORLD")
assert(timers[#timers].cancelled)
combat = true
assert(not actions.reputationInspect() and not actions.reputation())
combat = false

local received
R.On("Result", function(p) received = p end)
local gm = { op = "case", requestId = R.RequestId() }
assert(R.Send("Request", gm))
reply(gm, { { id = "b" } }, {part = 2, parts = 2})
reply(gm, { { id = "c" } }, {part = 2, parts = 2})
assert(not received)
reply(gm, { { id = "a" } }, {part = 1, parts = 2})
assert(received.rows[1].id == "a" and received.rows[2].id == "b")
received = nil
assert(R.Send("Request", gm))
reply(gm, { { id = "a" } }, {part = 1, parts = 2})
R.Cancel(gm.requestId)
reply(gm, { { id = "b" } }, {part = 2, parts = 2})
assert(not received)

-- A malformed fragment must not consume space reserved for the real one.
gm.requestId = R.RequestId()
assert(R.Send("Request", gm))
local oversized = {}
for i = 1, 1025 do oversized[i] = { org = "o" .. i } end
reply(gm, oversized)
assert(not received)
reply(gm, { oversized[1] }, { part = 1, parts = 1025 })
reply(gm, {}, { part = 1, parts = 1024 })
for i = 1024, 2, -1 do reply(gm, { oversized[i] }, { part = i, parts = 1024 }) end
reply(gm, { oversized[1] })
reply(gm, { oversized[1], oversized[1025] }, { part = 1, parts = 1024 })
assert(not received)
reply(gm, { oversized[1] }, { part = 1, parts = 1024 })
assert(received and #received.rows == 1024 and not received.part and not received.parts)
for i, row in ipairs(received.rows) do assert(row.org == "o" .. i) end
local workingHandle = AIO.Handle
AIO.Handle = function() return {}, false end
assert(not R.Send("Request", gm))

local original, inspected = ns.Reputation.OpenInspect
ns.Reputation.OpenInspect = function(unit) inspected=unit; return true end
local selectPlayer
local popup={CreateButton=function(_,title,cb) assert(title=="Осмотреть репутацию");selectPlayer=cb end}
menus.MENU_UNIT_PLAYER(nil,popup,{unit="player"})
assert(not selectPlayer)
combat=false
menus.MENU_UNIT_PARTY(nil,popup,{unit="party1"})
selectPlayer()
assert(inspected=="party1")
inspected=nil
guids.party1="Player-1-FF"
selectPlayer()
assert(not inspected)
ns.Reputation.OpenInspect=original

AIO.Handle = workingHandle
local delayed
GetTime = function() return 100 end
C_Timer.After = function(delay, callback) if delay < 2 then delayed = callback end end
for i, expected in ipairs({"Ничего не известно", "Что-то слышно", "Известен в нескольких организациях"}) do
    GameTooltip.scripts.OnTooltipCleared()
    post(GameTooltip)
    delayed()
    local p = requests[#requests]
    assert(p.summary and p.targetGuid == "255")
    reply(p, {}, { familiarity = i-1 })
    assert(GameTooltip.line == "Репутация: " .. expected)
end
GameTooltip.scripts.OnTooltipCleared()
GameTooltip.line = nil
post(GameTooltip)
delayed()
guids.party1 = "Player-1-02"
reply(requests[#requests], {}, { familiarity = 1 })
assert(not GameTooltip.line)
