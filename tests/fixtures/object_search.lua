local noop=function() end
local frames,buttons,edits,timers,sent,commands,selected,subscribers={},{},{},{},{},{},{},{}
local level,character,resultCode,commandOK=2,"Player-1-00000001",0,true
local function frame(kind,parent)
    local f={kind=kind,parent=parent,points={},scripts={},text="",shown=true,enabled=true,width=0,height=0}
    function f:SetPoint(...) self.points[#self.points+1]={...} end
    function f:ClearAllPoints() self.points={} end
    function f:SetSize(w,h) self.width=w;self.height=h end
    function f:SetWidth(w) self.width=w end
    function f:SetHeight(h) self.height=h end
    function f:SetAllPoints(p) self.fill=p end
    function f:SetText(s)
        assert(type(s)=="string" or type(s)=="number")
        self.text=tostring(s)
        if self.scripts.OnTextChanged then self.scripts.OnTextChanged(self) end
    end
    function f:GetText() return self.text end
    function f:SetScript(event,fn) assert(self.kind~="FontString","FontStrings do not have frame scripts");self.scripts[event]=fn end
    function f:RegisterEvent(event) self.event=event end
    function f:GetScript(event) return self.scripts[event] end
    function f:HookScript(event,fn)
        local prior=self.scripts[event]
        self.scripts[event]=function(...) if prior then prior(...) end;fn(...) end
    end
    function f:SetEnabled(value) self.enabled=not not value end
    function f:SetShown(value) self.shown=not not value end
    function f:IsShown() return self.shown end
    function f:Hide() self.shown=false;if self.scripts.OnHide then self.scripts.OnHide(self) end end
    function f:Show() self.shown=true end
    function f:GetParent() return self.parent end
    function f:GetObjectType() return self.kind end
    function f:CreateFontString() return frame("FontString",self) end
    function f:SetScrollChild(child) self.child=child;child:SetPoint("TOPLEFT",self,"TOPLEFT",0,0) end
    function f:GetVerticalScrollRange() return math.max(0,(self.child and self.child:GetHeight() or 0)-self:GetHeight()) end
    function f:GetVerticalScroll() return self.offset or 0 end
    function f:SetVerticalScroll(value)
        self.offset=math.max(0,math.min(value,self:GetVerticalScrollRange()))
        if self.scripts.OnVerticalScroll then self.scripts.OnVerticalScroll(self,self.offset) end
    end
    f.SetJustifyH=noop;f.SetWordWrap=noop;f.SetTextColor=noop;f.SetHighlightTexture=noop
    f.SetNumeric=noop;f.SetFocus=noop;f.ClearFocus=noop;f.EnableMouseWheel=noop
    f.SetBackdrop=noop;f.SetBackdropColor=noop;f.SetBackdropBorderColor=noop
    frames[#frames+1]=f
    if kind=="Button" then buttons[#buttons+1]=f end
    if kind=="EditBox" then edits[#edits+1]=f end
    if kind=="ScrollFrame" then
        f.ScrollBar=frame("Frame",f)
        f.ScrollBar.SetHideIfUnscrollable=noop
        function f.ScrollBar:OnMouseWheel(delta) f:SetVerticalScroll(f:GetVerticalScroll()-delta*40) end
    end
    return f
end
local factors={TOPLEFT={0,0},TOPRIGHT={1,0},BOTTOMLEFT={0,1},BOTTOMRIGHT={1,1},LEFT={0,.5},RIGHT={1,.5},CENTER={.5,.5}}
local function bounds(f)
    if f.fill then return bounds(f.fill) end
    local axes={{},{}};local r={0,0,f.width,f.height}
    for _,p in ipairs(f.points) do
        local b=bounds(p[2]);local own,other=factors[p[1]],factors[p[3]]
        for axis=1,2 do axes[axis][#axes[axis]+1]={own[axis],b[axis]+other[axis]*b[axis+2]+(axis==1 and (p[4] or 0) or -(p[5] or 0))} end
    end
    for axis=1,2 do
        local a=axes[axis][1]
        if a then
            for _,b in ipairs(axes[axis]) do if a[1]~=b[1] then r[axis+2]=(b[2]-a[2])/(b[1]-a[1]) end end
            r[axis]=a[2]-a[1]*r[axis+2]
        end
    end
    return r
end
local win,body,receive
CreateFrame=function(kind,_,parent) return frame(kind,parent) end
-- Real layout/scroll code runs against the fake engine boundary.
local lib={Scroll={},Theme={},Window={},Widgets={},Runtime={Util={SafeString=function(value) return tostring(value or "") end}}}
LibStub=function() return lib end
unpack=table.unpack or unpack
for _,name in ipairs({"Theme/Backdrop.lua","Scroll/List.lua"}) do assert(loadfile(ROOT.."/Addons/NobleNextLib/"..name))() end
function lib.Window.CreateMini(options)
    win={frame=frame("Frame")};win.frame:SetSize(options.width,options.height)
    body=frame("Frame",win.frame);body:SetPoint("TOPLEFT",win.frame,"TOPLEFT",5,-31);body:SetPoint("BOTTOMRIGHT",win.frame,"BOTTOMRIGHT",-5,5)
    win.GetContent=function() return body end
    win.SetMinimized=noop
    win.Show=function() win.frame:Show() end
    win.Hide=function() win.frame:Hide() end
    return win
end
local ns={Access={Allows=function(required) return level~=nil and level>=required end},
    Util={IsSelfSender=function(sender) return sender=="Tester" end}}
ns.CreateNGButton=function(parent,text,w,h) local f=frame("Button",parent);f:SetText(text);f:SetSize(w,h);return f end
lib.Widgets.CreateButton=function(parent,opts) local b=ns.CreateNGButton(parent,opts.text,opts.width,opts.height);b:SetScript("OnClick",opts.onClick);return b end
ns.CreateNGEditBox=function(parent,_,w,h) local f=frame("EditBox",parent);f:SetSize(w,h);return f end
ns.CreateNGLabel=function(parent,text) local f=frame("FontString",parent);f:SetText(text);f:SetHeight(14);return f end
ns.CreateNGSection=function(parent) return frame("Frame",parent) end
ns.RegisterAddonPrefix=function(prefix,handler) assert(prefix=="TrinityCore");receive=handler end
ns.RegisterSlashCommand=function() end
ns.RegisterQuickAction=function() end
ns.Subscribe=function(event,key,fn) subscribers[event..":"..key]=fn end
ns.RegisterModule=function() end
ns.RunGmCommand=function(command) commands[#commands+1]=command;return commandOK end
ns.PrintError=noop
UnitGUID=function() return character end
UnitName=function() return "Tester" end
Enum={SendAddonMessageResult={Success=0}}
C_ChatInfo={SendAddonMessage=function(...) sent[#sent+1]={...};return resultCode end}
C_Timer={After=function(delay,fn) timers[#timers+1]={delay,fn} end}
math.random=function() return 0 end
lib.Runtime.Util=ns.Util
assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/Util.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/ActionIcon.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNextGM/GM/GobMover/ObjectSearch.lua"))("NobleNextGM",ns)
assert(loadfile(ROOT.."/Addons/NobleNextGM/GM/GobMover/Init.lua"))("NobleNextGM",ns)
local originalSelect=NobleNextGobMover.SelectTemplate
NobleNextGobMover.SelectTemplate=function(entry,name) selected[#selected+1]={entry,name};return originalSelect(entry,name) end
local function reflow()
    for _,f in ipairs(frames) do
        f.GetWidth=function(self) return bounds(self)[3] end
        f.GetHeight=function(self) return bounds(self)[4] end
    end
    for _,f in ipairs(frames) do if f.scripts.OnSizeChanged then f.scripts.OnSizeChanged(f,f:GetWidth(),f:GetHeight()) end end
end
-- New pooled row buttons need the same geometry methods.
local oldFrame=frame
CreateFrame=function(kind,_,parent)
    local f=oldFrame(kind,parent)
    f.GetWidth=function(self) return bounds(self)[3] end
    f.GetHeight=function(self) return bounds(self)[4] end
    return f
end
local function open(query) assert(ns.GobObjectSearch.Open(query));reflow() end
local function button(label)
    for _,b in ipairs(buttons) do if b.text==label then return b end end
    error("button missing: "..label)
end
local function click(label) local b=button(label);assert(b.enabled,label.." disabled");b.scripts.OnClick(b) end
local function echo() return sent[#sent][2]:sub(2,5) end
local function packet(opcode,content,id,sender,channel) receive("TrinityCore",opcode..(id or echo())..(content or ""),channel or "WHISPER",sender or "Tester") end
local function rowPacket(entry,name,id)
    packet("m",string.format("%d - |cffffffff|Hgameobject_entry:%d|h[%s]|h|r ",entry,entry,name or ("WMO house "..entry)),id)
end
local function row(entry)
    local function find()
        for _,b in ipairs(buttons) do if b.shown and b.meta and b.meta:GetText()=="Entry: "..entry then return b end end
    end
    local found=find()
    if found then return found end
    for _,f in ipairs(frames) do if f.kind=="ScrollFrame" then f:SetVerticalScroll(f:GetVerticalScrollRange()) end end
    return assert(find(),"row missing: "..entry)
end
local function hasText(value)
    for _,f in ipairs(frames) do if f.text:find(value,1,true) then return true end end
    return false
end
local cases={}
function cases.native_wire()
    open("WMO HOUSE")
    assert(sent[1][1]=="TrinityCore" and sent[1][2]=="i!001lookup object like WMO HOUSE" and sent[1][3]=="WHISPER" and sent[1][4]=="Tester")
    assert(not button("Поставить здесь").enabled and #commands==0)
    for _,wire in ipairs(NATIVE_PACKETS) do receive("TrinityCore",wire,"WHISPER","Tester") end
    assert(hasText("Найдено: 2") and hasText("Страница 1/1"))
    row(100);row(300)
    assert(not pcall(row,200),"AND lookup must exclude a name without house")
end
function cases.select_and_spawn()
    NobleNextGobMover.SetTarget(42,"Original world GO",7,999)
    open("house");packet("a");rowPacket(300);rowPacket(100);rowPacket(100);packet("o")
    assert(hasText("Найдено: 2") and #commands==0)
    row(300).scripts.OnClick()
    assert(selected[1][1]==300 and button("Поставить здесь").enabled and #commands==0)
    local guid,name,phase,entry=NobleNextGobMover.GetTarget()
    assert(guid==42 and entry==999 and phase==7 and name=="Original world GO","choosing a template must not select a world spawn")
    click("Поставить здесь");assert(commands[1]==".gobject add 300")
    click("Поставить временно");assert(commands[2]==".gobject add temp 300")
end
function cases.collection_grant()
    open("house");packet("a");rowPacket(300);packet("o")
    local grant=button("В коллекцию цели")
    assert(not grant.enabled and #commands==0)
    grant.scripts.OnClick(grant)
    assert(#commands==0,"a grant without a selected template must not send a command")
    row(300).scripts.OnClick()
    assert(grant.enabled)
    local serverStorage=true
    _G.NobleNextCollection={UsesServerStorage=function() return serverStorage end}
    grant.scripts.OnClick(grant)
    assert(#commands==0,"a stale grant must recheck the current storage mode")
    row(300).scripts.OnClick()
    assert(not grant:IsShown(),"the old grant must be hidden in server storage mode")
    grant.scripts.OnClick(grant)
    assert(#commands==0,"directly invoking a hidden grant must not send a command")
    serverStorage=false
    row(300).scripts.OnClick()
    assert(grant:IsShown() and grant.enabled)
    click("В коллекцию цели")
    assert(#commands==1 and commands[1]==".collection add 300 1","the grant must use the selected entry only")
    commandOK=false
    click("В коллекцию цели")
    assert(hasText("Не удалось отправить команду выдачи в коллекцию"))
    commandOK=true
    edits[1]:SetText("door")
    assert(not button("В коллекцию цели").enabled and hasText("Запрос изменён"))
    button("В коллекцию цели").scripts.OnClick(button("В коллекцию цели"))
    assert(#commands==2,"a changed query must not grant the old selection")
end
function cases.pages_scroll()
    open("house");packet("a")
    for i=120,1,-1 do rowPacket(i) end
    packet("o");assert(hasText("Результаты: 1-50"));row(50)
    local scroll
    for _,f in ipairs(frames) do if f.kind=="ScrollFrame" then scroll=f end end
    local offset=scroll:GetVerticalScroll();row(50).scripts.OnClick()
    assert(scroll:GetVerticalScroll()==offset)
    click("Далее");assert(scroll:GetVerticalScroll()==0);row(100)
    edits[2]:SetText("3");edits[2].scripts.OnEnterPressed(edits[2]);row(120)
    assert(hasText("Результаты: 101-120") and not button("Далее").enabled)
    assert(#sent==1,"paging is local and cannot rerun a lookup or spawn")
end
function cases.identity_and_late()
    open("house");local old=echo()
    packet("a",nil,nil,"Other");rowPacket(100);packet("o");assert(not button("Поставить здесь").enabled)
    edits[1]:SetText("new house");click("Найти");assert(echo()~=old)
    packet("a",nil,old);rowPacket(100,nil,old);packet("o",nil,old)
    packet("a");rowPacket(300);character="Player-1-00000002";packet("o")
    assert(not button("Поставить здесь").enabled)
end
function cases.close_and_timeout()
    open("house");local count=#sent
    win:Hide();packet("a");rowPacket(100);packet("o")
    open();assert(not button("Поставить здесь").enabled)
    click("Найти");local timer=timers[#timers][2];packet("a");rowPacket(100);timer();packet("o")
    assert(hasText("Ответ не получен") and #sent==count+1 and #commands==0)
end
function cases.errors_and_notices()
    open("house");packet("a");packet("m","You do not have permission.");packet("f")
    assert(hasText("отклонил поиск") and hasText("You do not have permission.") and not button("Поставить здесь").enabled)
    click("Найти");packet("a");packet("m","No gameobjects found!");packet("o")
    assert(hasText("Объекты не найдены") and not button("Поставить здесь").enabled)
    click("Найти");packet("a");rowPacket(100);packet("m","Maximum 100 results.");packet("o")
    assert(hasText("Maximum 100 results."));row(100)
end
function cases.validation_and_send_failure()
    open("я");assert(#sent==0)
    open("дом");assert(#sent==1);edits[1]:SetText("bad\nquery");click("Найти");assert(#sent==1)
    edits[1]:SetText("|Hgameobject_entry:5|h[bad]|h");click("Найти");assert(#sent==1)
    edits[1]:SetText(string.rep("x",250));click("Найти");assert(#sent==1 and hasText("Сократите"))
    resultCode=3;edits[1]:SetText("house");click("Найти");assert(hasText("Не удалось отправить поиск"))
end
function cases.access_revocation()
    open("house");packet("a");rowPacket(100);packet("o");row(100).scripts.OnClick()
    level=1;button("Поставить здесь").scripts.OnClick();assert(#commands==0)
    button("В коллекцию цели").scripts.OnClick(button("В коллекцию цели"));assert(#commands==0)
    subscribers["ACCESS_CHANGED:gm-object-search"]()
    assert(not win.frame:IsShown() and not ns.GobObjectSearch.Open("house"))
    level=2;open("house");packet("a");rowPacket(300);packet("o");assert(not button("Поставить здесь").enabled)
end
function cases.bounds()
    open("house");packet("a");for i=1,100 do rowPacket(i) end;packet("o")
    for _,f in ipairs(buttons) do
        if f.shown and not f.meta then local r=bounds(f);assert(r[1]>=0 and r[2]>=31 and r[1]+r[3]<=660 and r[2]+r[4]<=560,f.text.." outside window") end
    end
    -- The three selection actions share the bottom row with the pager: no overlap.
    local row={}
    for _,label in ipairs({"Поставить здесь","Поставить временно","В коллекцию цели","Назад","Далее"}) do
        row[#row+1]={label,bounds(button(label))}
    end
    table.sort(row,function(a,b) return a[2][1]<b[2][1] end)
    for i=2,#row do
        assert(row[i-1][2][1]+row[i-1][2][3]<=row[i][2][1],row[i-1][1].." overlaps "..row[i][1])
    end
    local count=0
    for _,f in ipairs(buttons) do if f.meta then count=count+1 end end
    assert(count<50,"render only viewport rows")
end
function cases.bounded_results()
    open("house");packet("a");for i=1,1005 do rowPacket(i) end;packet("o")
    assert(hasText("Показаны первые 1000"))
    edits[2]:SetText("20");edits[2].scripts.OnEnterPressed(edits[2]);row(1000)
    assert(not button("Далее").enabled and hasText("Показаны первые 1000"))
end
function cases.query_edit_invalidates_selection()
    open("house");packet("a");rowPacket(100);packet("o");row(100).scripts.OnClick()
    edits[1]:SetText("door")
    assert(not button("Поставить здесь").enabled and hasText("Запрос изменён"))
    button("Поставить здесь").scripts.OnClick();assert(#commands==0)
    click("Найти");packet("a");rowPacket(300);packet("o")
    assert(not button("Поставить здесь").enabled);row(300)
end
function cases.nearby_selection()
    assert(ns.GobObjectSearch.OpenNearby());reflow()
    assert(sent[#sent][2]:sub(6)=="gobject near 50")
    packet("a")
    for _,guid in ipairs({17,18}) do
        local suffix=guid==18 and " [RP Layers: 1+2+32]|r" or ""
        packet("m",guid.." (Entry: 100) - |cffffffff|Hgameobject:"..guid.."|h[Chest X:1.0 Y:2.0 Z:3.0 MapId:0]|h|r [RP phase: 7]"..suffix)
    end
    packet("o")
    local count=0
    for _,b in ipairs(buttons) do
        if b.meta and b.shown and b.meta:GetText():find("GUID:") then
            count=count+1
            if b.meta:GetText():find("GUID: 18",1,true) then
                assert(b.meta:GetText():find("Слои: 1+2+32",1,true))
                b.scripts.OnClick()
            else
                assert(not b.meta:GetText():find("Слои:",1,true), "legacy replies have no known layers")
            end
        end
    end
    assert(count==2,"same template must retain distinct nearby spawns")
    local opened
    ns.PhaseLayers={Open=function(kind,id) opened={kind,id} end}
    click("Слои");assert(opened[1]=="gameobject" and opened[2]==18)
    local update=subscribers["RP_LAYERS_READ:gm-object-search"]
    update("gameobject","18","7","2+3")
    update("gameobject","18","8","4")
    for _,b in ipairs(buttons) do
        if b.meta and b.shown and b.meta:GetText():find("GUID: 18",1,true) then
            assert(b.meta:GetText():find("Слои: 2+3",1,true))
        end
    end
    local token=tonumber(commands[#commands]:match("^%.movego 18 (%d+)$"))
    assert(token and NobleNextGobMover.GetTarget()==0)
    NobleNextGobMover.SetTarget("18","Test","7",100,token)
    local guid,_,phase,entry=NobleNextGobMover.GetTarget()
    assert(guid==18 and phase==7 and entry==100 and #commands==1,"radar selects spawn and Entry without spawning")
    open("house");packet("a");rowPacket(200);packet("o");row(200)
end
function cases.radar_cancels_old_lookup()
    open("house");local old=echo();packet("a")
    assert(ns.GobObjectSearch.OpenNearby())
    rowPacket(999,"old",old);packet("o","",old)
    packet("a");packet("o")
    assert(not button("Поставить здесь").enabled)
end
function cases.radar_wmo_conversion()
    local guid="9007199254740993"
    local enabled,state,checks=true,{serial=3,mode="service"},{}
    ns.WorldSettingsActive=function() return enabled end
    ns.Properties={
        WorldWorkshopState=function() return state end,
        WorldDecorCommand=function(command,confirm,valid)
            assert(command=="fromgo "..guid and confirm and type(valid)=="function")
            checks[#checks+1]=valid
        end,
    }
    open()
    local convert=button("В декор")
    local function refresh() win.frame.scripts.OnUpdate(win.frame,.3) end
    assert(not convert.shown)
    click("Радар")
    assert(convert.shown and not convert.enabled)
    local box=bounds(convert)
    assert(box[1]+box[3]<bounds(button("Слои"))[1])
    packet("a")
    packet("m",guid.." (Entry: 9154068) - |Hgameobject:"..guid.."|h[wall.wmo X:1 Y:2 Z:3 MapId:0]|h [RP phase: 7]")
    packet("o")
    local function pick()
        for _,b in ipairs(buttons) do
            if b.shown and b.meta and b.meta:GetText():find(guid,1,true) then b.scripts.OnClick();break end
        end
        local token=tonumber(commands[#commands]:match("^%.movego "..guid.." (%d+)$"))
        assert(token and not convert.enabled)
        assert(NobleNextGobMover.SetTarget(guid,"wall.wmo","7",9154068,token))
        refresh()
        assert(convert.enabled)
    end
    pick()
    click("Как декор")
    assert(commands[2]==".gdecor match 9154068" and #checks==0)
    click("В декор")
    assert(#checks==1 and #commands==2)
    state.serial=4
    assert(not checks[1]())
    click("В декор")
    NobleNextGobMover.SetTarget("19","wall.wmo","7",9154068)
    assert(not checks[2]())
    convert.scripts.OnClick()
    assert(not convert.enabled and #checks==2)
    pick()
    enabled=false;refresh()
    assert(not convert.shown)
    enabled=true;state.mode="personal";refresh()
    assert(not convert.shown)
    state.mode="service";state.active=true;refresh()
    assert(convert.shown and not convert.enabled)
    state.active=false;refresh()
    click("В декор")
    assert(checks[3]() and not checks[3]() and not convert.enabled)
    pick()
    click("В декор")
    click("Обновить")
    assert(not checks[4]() and not convert.enabled)
end
function cases.radar_conversion_receipts()
    local function receipt(msg)
        for _,f in ipairs(frames) do
            if f.event=="CHAT_MSG_SYSTEM" then return f.scripts.OnEvent(f,f.event,msg) end
        end
        error("system event missing")
    end
    local function spawn(id)
        packet("m",id.." (Entry: 9154068) - |Hgameobject:"..id.."|h[wall.wmo X:1 Y:2 Z:3 MapId:0]|h [RP phase: 7]")
    end
    local msg="GO 50004913 переведён в декор ID 60374, ревизия 5. Проверить "..string.char(226,128,148).." .gdecor info 60374."
    assert(ns.GobObjectSearch.OpenNearby());reflow()
    packet("a");spawn(50004913);spawn(50004914);packet("o")
    local context={guid=50004913}
    ns.SelectionContext={GetGo=function() return context end,ClearGo=function() context=nil end}
    NobleNextGobMover.SetTarget(50004913,"wall.wmo","7",9154068)
    receipt(msg.." extra");receipt(msg:gsub("info 60374","info 60375"));receipt(msg:gsub("ревизия 5","ревизия 0"))
    assert(context and NobleNextGobMover.GetTarget()==50004913 and hasText("Найдено: 2"))
    receipt(msg)
    assert(not context and NobleNextGobMover.GetTarget()==0 and hasText("Найдено: 1"))
    NobleNextGobMover.SetTarget(50004914,"wall.wmo","7",9154068)
    receipt(msg)
    assert(NobleNextGobMover.GetTarget()==50004914 and hasText("Найдено: 1"))
    click("Обновить");packet("a");receipt(msg);spawn(50004913);spawn(50004914);packet("o")
    assert(hasText("Найдено: 1") and #commands==0)
    NobleNextGobMover.RequestTarget(50004913)
    local token=tonumber(commands[#commands]:match(" (%d+)$"))
    receipt(msg)
    assert(not NobleNextGobMover.SetTarget(50004913,"wall.wmo","7",9154068,token))
end
return cases
