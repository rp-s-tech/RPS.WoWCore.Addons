local scenario = ...
local nodes, boxes, requests, checks = {}, {}, {}, {}
local spec, confirmation, receive, timer
local function noop() end
local function widget(parent, text)
    local f = { parent=parent, text=text or "", shown=true, enabled=true, scripts={} }
    nodes[#nodes+1] = f
    for _, key in ipairs({ "ClearAllPoints", "ClearFocus", "RegisterEvent", "SetAllPoints", "SetFocus",
        "SetHeight", "SetJustifyH", "SetMaxLetters", "SetPoint", "SetScrollChild", "SetSize",
        "SetVerticalScroll", "SetWidth", "SetWordWrap" }) do f[key] = noop end
    function f:SetScript(k, cb) self.scripts[k] = cb end
    f.HookScript = f.SetScript
    function f:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
    function f:SetShown(v)
        if self.shown == v then return end
        self.shown = v
        local fn = self.scripts[v and "OnShow" or "OnHide"]
        if fn then fn(self) end
    end
    function f:Show() self:SetShown(true) end
    function f:Hide() self:SetShown(false) end
    function f:SetText(s) self.text = s end
    function f:GetText() return self.text end
    function f:GetFontString() return self end
    function f:CreateFontString() return widget(self) end
    function f:SetDefaultText(s) self.text = s end
    function f:SetEnabled(v) self.enabled = v end
    function f:SetChecked(v) self.checked = v end
    function f:GetChecked() return self.checked end
    function f:SetupMenu(callback) self.generator=callback; self:GenerateMenu() end
    function f:GenerateMenu()
        local options = {}
        self.generator(self, { CreateRadio=function(_, title, _, fn) options[title] = fn end })
        self.options = options
    end
    return f
end
function CreateFrame(kind, _, parent)
    local f = widget(parent)
    if kind == "CheckButton" then checks[#checks+1] = f end
    return f
end
C_Timer = { After=function(_, fn) timer=fn end }
AIO = {
    AddHandlers=function(name, h) assert(name == "NN_Properties"); receive=h.Result end,
    Handle=function(_, method, request)
        assert(method == "Request")
        requests[#requests+1] = request
    end,
}
local lib = { Runtime={ Util={} }, Widgets={ SetTooltip=noop, CreateDropdown=function(p) return widget(p) end } }
LibStub = function() return lib end
assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/Util.lua"))()
local spawn = "18446744073709551614"
local ns = {
    Print=noop, SetNGTabSelected=noop, CreateNGLabel=widget, CreateNGButton=widget, CreateNGSection=widget,
    CreateNGEditBox=function(p, k) boxes[k]=widget(p); return boxes[k] end,
    CreateNGTab=function(p, text, _, fn) local b=widget(p, text); b:SetScript("OnClick",fn); return b end,
    RegisterModule=function(s) spec=s end, RegisterQuickAction=noop, RegisterSlashCommand=noop,
    Util=lib.Runtime.Util, Confirm={Show=function(opts) confirmation=opts end},
    RPSClient={ RequestId=function() return tostring(#requests+1) end },
    SelectionContext={GetNpc=function() return { guid=spawn } end},
}
-- The first LoadAddOn can synchronously evaluate the staff TOC inside
-- Core/Extensions.lua, before the public Properties module is reached.
local staff = setmetatable({}, {__index=ns, __newindex=ns})
assert(loadfile(ROOT.."/Addons/NobleNextGM/GM/Home/Init.lua"))("NobleNextGM",staff)
local earlyCommand = assert(ns.Properties.StaffHomeCommand)
assert(loadfile(ROOT.."/Addons/NobleNext/Modules/Properties/State.lua"))("NobleNext",ns)
assert(ns.Properties.StaffHomeCommand == earlyCommand)
local marker = {}
ns.Properties.OpenPilotEditor = function() return marker end
assert(ns.Properties.StaffHomeCommand("editor") == marker)
assert(#requests == 0)
assert(loadfile(ROOT.."/Addons/NobleNextGM/GM/Home/Management.lua"))("NobleNextGM",ns)
local panel = spec.init(widget())
local function find(text)
    for _, node in ipairs(nodes) do
        if node:IsVisible() and node.text:find(text, 1, true) then return node end
    end
end
local function click(text)
    for _, b in ipairs(nodes) do
        if b:IsVisible() and b.enabled and b.scripts.OnClick and (b.text==text or b.record and b.text:find(text,1,true)) then
            return b.scripts.OnClick(b)
        end
    end
    error(text)
end
local function choose(text)
    for _, node in ipairs(nodes) do
        if node:IsVisible() and node.enabled and node.options and node.options[text] then return node.options[text]() end
    end
    error(text)
end
local function accept()
    local c = assert(confirmation)
    confirmation=nil
    c.onAccept()
end
local function reply(data)
    local req = requests[#requests]
    data.op, data.requestId = req.op, req.requestId
    data.unitId = data.unitId or req.unitId
    data.ok = data.ok or "1"
    receive(nil, data)
end

panel:Show()
assert(requests[1].op=="staff" and requests[1].unitId=="0")
if scenario and scenario ~= "legacy" then
    local row = { unitId="95", templateId="42", revision="8", mapId="2783", name="Квартира 3",
        kind="2", spawn=spawn, flags="31", sort="1", map="0", entry="555", status="2",
        contract="0", price="15", rent="3", refund="8", days="14", maxDays="28", graceDays="7" }
    if scenario=="owned" then row.status="3" end
    if scenario=="parked" then row.status="4" end
    if scenario=="unknown" then row.status="99" end
    local disabled=scenario=="disabled" or scenario=="disabled_address"
    if scenario=="disabled" or scenario=="parked" then
        row.contract,row.rent,row.refund,row.days,row.maxDays,row.graceDays="1","0","0","0","0","0"
    end
    local function refresh()
        reply({canFinance=scenario=="no_finance" and "0" or "1",
            interiors=disabled and "0" or "1",rows={row}})
        click("#95")
        click("Условия")
    end
    refresh()
    if scenario=="one_time" then
        local function publish(title, code, price)
            choose(title)
            if code=="1" then
                boxes.PropertyAdminprice:SetText("0")
                click("Сохранить")
                assert(not confirmation)
                boxes.PropertyAdminprice:SetText(price)
            end
            local count=#requests
            click("Сохранить")
            assert(confirmation and #requests==count)
            accept()
            local req=requests[count+1]
            assert(req.op=="publish" and req.unitId=="95" and req.status=="2")
            assert(req.contract==code and req.price==price)
            for _,k in ipairs({"rent","refund","days","maxDays","graceDays"}) do
                assert(req[k]=="0",k)
            end
        end
        publish("Квартира","1","90")
        reply({revision="9"})
        row.revision="9"
        refresh()
        publish("Стартовая","2","0")
        assert(requests[#requests].revision=="9")
    elseif scenario=="maintenance" then
        for field,bad in pairs({refund="13",graceDays="14",maxDays="14",rent="0",price="0"}) do
            local box=boxes["PropertyAdmin"..field]
            box:SetText(bad)
            click("Сохранить")
            assert(not confirmation and #requests==1,field)
            box:SetText(row[field])
        end
        boxes.PropertyAdminrefund:SetText("12")
        click("Сохранить")
        assert(confirmation and #requests==1)
        accept()
        local req=requests[2]
        assert(req.op=="publish" and req.contract=="0" and req.refund=="12" and req.revision=="8")
    elseif scenario=="another" then
        click("Ещё адрес")
        assert(boxes.PropertyAdminTemplate.text=="42" and boxes.PropertyAdminName.text=="")
        boxes.PropertyAdminName:SetText("Квартира 4")
        click("Сохранить")
        accept()
        local req=requests[2]
        assert(req.op=="publish" and req.templateId=="42" and req.unitId=="0")
        assert(req.name=="Квартира 4" and req.status=="0" and req.revision=="0")
        reply({unitId="96",revision="1"})
        assert(requests[3].op=="staff" and requests[3].unitId=="96")
    elseif scenario=="no_finance" then
        assert(not find("Новое помещение").enabled and not boxes.PropertyAdminprice.enabled)
        assert(not pcall(click,"Сохранить") and not pcall(click,"Ещё адрес"))
        assert(not confirmation and #requests==1)
    elseif disabled or scenario=="owned" or scenario=="parked" or scenario=="unknown" then
        assert(not boxes.PropertyAdminName.enabled)
        assert(not pcall(choose,"С содержанием") and not pcall(click,"Сохранить"))
        if disabled then assert(not pcall(click,"Ещё адрес")) end
        assert(not confirmation and #requests==1)
        click("Вход")
        if disabled or scenario=="unknown" then
            assert(not pcall(click,"Сохранить") and not pcall(click,"Отвязать"))
            assert(not confirmation and #requests==1)
        elseif scenario=="parked" then
            assert(find("На хранении") and find("для восстановления"))
            assert(not pcall(click,"Ключи"))
            local replacement="9007199254740995"
            boxes.PropertyAdminSpawn:SetText(replacement)
            click("Дверь")
            click("Сохранить")
            accept()
            local req=requests[2]
            assert(req.op=="bind" and req.unitId=="95" and req.revision=="8")
            assert(req.flags=="1" and req.spawn==replacement and req.kind=="2")
            assert(not req.status and not req.contract and not req.price)
        end
    elseif scenario=="stale" then
        click("Сохранить")
        local old=assert(confirmation)
        panel:Hide()
        panel:Show()
        row.revision="9"
        refresh()
        old.onAccept()
        assert(#requests==2 and requests[2].op=="staff")
        click("Сохранить")
        accept()
        assert(#requests==3 and requests[3].op=="publish" and requests[3].revision=="9")
    else error(scenario) end
    return
end
reply({ canFinance="1", rows={}, page="1", hasMore="0" })
click("Новое помещение")
boxes.PropertyAdminName:SetText("Мансарда")
boxes.PropertyAdminTemplate:SetText("42")
click("Сохранить")
accept()
assert(requests[2].op=="publish" and requests[2].status=="0" and requests[2].templateId=="42")
reply({unitId="42", revision="1"})
assert(requests[3].op=="staff" and requests[3].unitId=="42")
local row = { unitId="42", templateId="42", revision="1", mapId="2783", name="Мансарда", kind="0", status="0" }
reply({ canFinance="1", rows={row} })
click("#42")
choose("НИП")
click("Из выбора")
assert(boxes.PropertyAdminSpawn.text==spawn)
click("Распорядитель")
assert(not checks[1].checked and checks[3].checked and checks[4].checked and checks[5].checked)
click("Дверь")
assert(checks[1].checked and not checks[3].checked and not checks[4].checked and not checks[5].checked)
checks[3]:SetChecked(true)
checks[4]:SetChecked(true)
click("Сохранить")
accept()
assert(requests[4].op=="bind" and requests[4].kind=="2" and requests[4].spawn==spawn and requests[4].flags=="13")
reply({revision="2"})
row.revision, row.kind, row.spawn, row.flags, row.sort, row.map, row.entry = "2", "2", spawn, "13", "0", "0", "555"
reply({ canFinance="1", rows={row} })
click("#42")
click("Условия")
choose("Продаётся")
click("Сохранить")
assert(not confirmation and find("положительные"))
boxes.PropertyAdminprice:SetText("15")
boxes.PropertyAdminrent:SetText("1")
click("Сохранить")
accept()
assert(requests[6].op=="publish" and requests[6].price=="15" and requests[6].status=="2" and requests[6].revision=="2")
reply({ok="0", error="Устаревшая версия"})
assert(find("Устаревшая версия"))
click("К списку")
click("Найти")
reply({ canFinance="0", rows={row} })
assert(not find("Новое помещение").enabled)
click("#42")
click("Отвязать")
panel:Hide()
accept()
assert(#requests==7)
panel:Show()
timer()
assert(find("не ответил"))
