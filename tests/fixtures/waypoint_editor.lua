local noop=function() end
local buttons, edits, frames, commands, timers = {}, {}, {}, {}, {}
local target="Creature-0-1-0-0-400030-0000000005"
local factors={TOPLEFT={0,0},TOPRIGHT={1,0},TOP={.5,0},LEFT={0,.5},RIGHT={1,.5},BOTTOMLEFT={0,1},BOTTOMRIGHT={1,1},BOTTOM={.5,1},CENTER={.5,.5}}
local function bounds(f)
    if f.fill then return bounds(f.fill) end
    local axes={{},{}}
    for _,p in ipairs(f.points) do
        local r=bounds(p[2]);local a,b=factors[p[1]],factors[p[3]]
        for axis=1,2 do axes[axis][#axes[axis]+1]={a[axis],r[axis]+b[axis]*r[axis+2]+(axis==1 and (p[4] or 0) or -(p[5] or 0))} end
    end
    local r={0,0,f.width,f.height}
    for axis=1,2 do
        local a=axes[axis][1]
        if a then
            for _,b in ipairs(axes[axis]) do if a[1]~=b[1] then r[axis+2]=(b[2]-a[2])/(b[1]-a[1]) end end
            r[axis]=a[2]-a[1]*r[axis+2]
        end
    end
    return r
end
local function frame(kind,parent)
    local f={kind=kind,parent=parent,width=0,height=0,text="",points={},scripts={},shown=true,enabled=true}
    function f:GetObjectType() return self.kind end
    function f:GetParent() return self.parent end
    function f:ClearAllPoints() self.points={} end
    function f:SetPoint(...) self.points[#self.points+1]={...} end
    function f:SetAllPoints(p) self.fill=p end
    function f:SetSize(w,h) self.width=w;self.height=h end
    function f:GetWidth() return bounds(self)[3] end
    function f:GetHeight() return bounds(self)[4] end
    function f:UpdateRange()
        local range=self:GetVerticalScrollRange()
        if range~=self.range then
            self.range=range
            if self.scripts.OnScrollRangeChanged then self.scripts.OnScrollRangeChanged(self,0,range) end
        end
    end
    function f:SetHeight(h) self.height=h;if self.parent and self.parent.child==self then self.parent:UpdateRange() end end
    function f:SetWidth(w) self.width=w end
    function f:SetText(text) self.text=text end
    function f:GetText() return self.text end
    function f:SetScript(event,fn) self.scripts[event]=fn end
    function f:GetScript(event) return self.scripts[event] end
    function f:HookScript(event,fn)
        local previous=self.scripts[event]
        self.scripts[event]=function(...) if previous then previous(...) end;fn(...) end
    end
    function f:SetEnabled(enabled) self.enabled=not not enabled end
    function f:SetShown(shown) self.shown=shown end
    function f:IsShown() return self.shown end
    function f:Hide() self.shown=false end
    function f:Show() self.shown=true;if self.scripts.OnShow then self.scripts.OnShow(self) end end
    function f:GetFontString() return nil end
    function f:CreateTexture() return frame("Texture",self) end
    function f:IsEnabled() return self.enabled end
    function f:SetTexture(path) self.texture=path end
    f.SetTexCoord=noop;f.SetVertexColor=noop;f.SetDesaturated=noop;f.SetAlpha=noop;f.SetBlendMode=noop
    function f:CreateFontString() return frame("Label",self) end
    function f:SetScrollChild(child) self.child=child;child:SetPoint("TOPLEFT",self,"TOPLEFT",0,0) end
    function f:GetVerticalScrollRange() return math.max(0,(self.child and self.child:GetHeight() or 0)-self:GetHeight()) end
    function f:GetVerticalScroll() return self.offset or 0 end
    function f:SetVerticalScroll(offset)
        self.offset=math.max(0,math.min(offset,self:GetVerticalScrollRange()))
        if self.scripts.OnVerticalScroll then self.scripts.OnVerticalScroll(self,self.offset) end
    end
    function f:SetBackdropColor(...) self.background={...} end
    function f:SetBackdropBorderColor(...) self.border={...} end
    f.SetJustifyH=noop;f.SetNumeric=noop;f.SetWordWrap=noop;f.ClearFocus=noop;f.RegisterEvent=noop
    f.SetTextColor=noop;f.SetHighlightTexture=noop;f.SetBackdrop=noop;f.EnableMouseWheel=noop
    frames[#frames+1]=f
    if kind=="Button" then buttons[#buttons+1]=f end
    if kind=="ScrollFrame" then
        f.ScrollBar=frame("Frame",f)
        function f.ScrollBar:SetHideIfUnscrollable() end
        function f.ScrollBar:OnMouseWheel(delta) f:SetVerticalScroll(f:GetVerticalScroll()-delta*44) end
    end
    return f
end
CreateFrame=function(kind,_,parent) return frame(kind,parent) end
UnitGUID=function() return target end
C_Timer={After=function(_,fn) timers[#timers+1]=fn end}
local init,receive
local lib={Widgets={},Scroll={},Theme={},Runtime={Util={SafeString=function(text) return tostring(text or "") end}}}
unpack=table.unpack or unpack
LibStub=function() return lib end
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/Section.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNextLib/Theme/Backdrop.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/ActionIcon.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNextLib/Scroll/List.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/Util.lua"))()
local ns={NNL=lib,Util=lib.Runtime.Util}
ns.Util.IsSelfSender=function(sender) return sender=="Tester" end
ns.CreateNGSection=function(parent) return frame("Frame",parent) end
ns.CreateNGButton=function(parent,text,w,h) local f=frame("Button",parent);f:SetText(text);f:SetSize(w,h);return f end
ns.CreateNGEditBox=function(parent,_,w,h) local f=frame("EditBox",parent);f:SetSize(w,h);edits[#edits+1]=f;return f end
ns.CreateNGLabel=function(parent,text)
    local f=frame("Label",parent);f:SetText(text);f:SetSize(#text:gsub("[\128-\191]","")*6,14);return f
end
ns.RegisterModule=function(name,fn) assert(name=="Точки маршрута");init=fn end
ns.RegisterAddonPrefix=function(prefix,fn) assert(prefix=="NN_WAYPOINTS");receive=fn end
ns.RunGmCommand=function(command) commands[#commands+1]=command;return true end
assert(loadfile(ROOT.."/Addons/NobleNextDM/GM/Waypoints/Editor.lua"))("NobleNextDM",ns)
local parent=frame("Frame");parent:SetSize(700,590)
local ui=init(parent)
local function resize(w,h)
    parent:SetSize(w,h)
    for _,f in ipairs(frames) do
        if f.scripts.OnSizeChanged then f.scripts.OnSizeChanged(f,f:GetWidth(),f:GetHeight()) end
        if f.kind=="ScrollFrame" then f:UpdateRange() end
    end
end
resize(700,590);ui:Show()
local scroll
for _,f in ipairs(frames) do if f.kind=="ScrollFrame" then assert(not scroll);scroll=f end end
local function button(text)
    for _,b in ipairs(buttons) do if b.text==text then return b end end
    error("button missing: "..text)
end
local function click(text) local b=button(text);assert(b.enabled,text.." disabled");b.scripts.OnClick(b) end
local function row(index)
    local function find()
        for _,b in ipairs(buttons) do if b.shown and b.title and b.title:GetText():match("^"..index.."%. ") then return b end end
    end
    local found=find()
    if found then return found end
    scroll:SetVerticalScroll(((index-1)%50)*44)
    found=find()
    if found then return found end
    error("row missing: "..index)
end
local function id() return tonumber(commands[#commands]:match("^%.wplist %d+ (%d+)") or commands[#commands]:match(" (%d+) 50$")) end
local function send(body,sender) receive("NN_WAYPOINTS",body,"WHISPER",sender or "Tester") end
local function page(total,number,revision,status,token,missing,source,path)
    token=token or id()
    send(string.format("PAGE|%d|%s|%d|%d|%d|6|%s",token,target,revision,total,number,status or "stopped"))
    if source then send(string.format("SOURCE|%d|%d|%s|%d",token,revision,source,path or 0)) end
    for i=(number-1)*50+1,math.min(number*50,total) do
        if i~=missing then send(string.format("POINT|%d|%d|%d|%d|1|2|3|750|66",token,revision,i,i%3+1)) end
    end
    send(string.format("END|%d|%d",token,revision))
end
local function hasText(pattern)
    for _,f in ipairs(frames) do if f.text:find(pattern,1,true) then return true end end
    return false
end
local cases={}
function cases.pages()
    assert(commands[1]==".wplist 1 1 "..target.." 50")
    page(118,1,7);assert(row(2).title:GetText():find("Шаг",1,true));assert(row(1).title:GetText():find("Пауза",1,true))
    assert(row(2).meta:GetText():find("пауза 0.75 с",1,true));row(50)
    click("Далее");assert(commands[#commands]:match("^%.wplist 2 "));page(118,2,7);row(51);row(100)
    edits[1]:SetText("3");edits[1].scripts.OnEnterPressed(edits[1]);page(118,3,7);row(118)
    assert(not button("Далее").enabled and button("Назад").enabled)
end
function cases.editing()
    page(10,1,7);row(3).scripts.OnClick();click("Выше")
    assert(commands[#commands]==".wpswap 3 2 7 "..target.." 1 "..id().." 50")
    assert(not button("Удалить").enabled);page(10,1,8)
    row(2).scripts.OnClick();click("Удалить")
    assert(commands[#commands]==".wpremove 2 8 "..target.." 1 "..id().." 50");page(9,1,9)
    row(4).scripts.OnClick();edits[2]:SetText("9");click("Обменять")
    assert(commands[#commands]==".wpswap 4 9 9 "..target.." 1 "..id().." 50")
end
function cases.identity()
    local old=id()
    send("PAGE|1|"..target.."|7|1|1|0|stopped","Stranger")
    assert(not button("Запечь").enabled)
    target="Creature-0-1-0-0-400030-0000000006";ui.scripts.OnEvent()
    page(1,1,7,"stopped",old);assert(not button("Запечь").enabled)
    page(1,1,8);assert(button("Запечь").enabled)
    ui.scripts.OnHide();page(1,1,9);assert(not button("Запечь").enabled)
end
function cases.failures()
    page(8,1,7,"stopped",nil,4);assert(hasText("неполный список"));assert(not button("Запустить").enabled)
    click("Обновить");local count=#commands;timers[#timers]()
    assert(#commands==count and hasText("Ответ не получен"));assert(not button("Удалить").enabled)
    page(8,1,7);assert(not button("Запечь").enabled)
end
function cases.status()
    page(8,1,7,"blocked");assert(hasText("Недостижимо действие 6"));row(6)
    click("Обновить");page(8,1,7,"saving")
    assert(not row(2).enabled and not button("Запечь").enabled)
end
function cases.native_paths()
    page(177,1,0,"running",nil,nil,"native",25113360)
    assert(hasText("Штатный маршрут 25113360") and hasText("Только просмотр"))
    assert(not button("Запустить").enabled and not button("Запечь").enabled)
    row(1).scripts.OnClick()
    assert(not button("Удалить").enabled and not button("Ниже").enabled and not button("Обменять").enabled)
    click("Далее");page(177,2,0,"running",nil,nil,"native",25113360);row(100)
    edits[1]:SetText("4");edits[1].scripts.OnEnterPressed(edits[1])
    page(177,4,0,"running",nil,nil,"native",25113360);row(177)
    assert(hasText("Страница 4/4"))
    assert(not button("Далее").enabled and button("Назад").enabled)
end
function cases.large_native_path()
    local token=id()
    send(string.format("PAGE|%d|%s|0|1025|21|1025|running",token,target))
    send(string.format("SOURCE|%d|0|native|0",token))
    for index=1001,1025 do send(string.format("POINT|%d|0|%d|5|1|2|3|750|0",token,index)) end
    send(string.format("END|%d|0",token))
    assert(row(1025).title:GetText():find("Взлёт",1,true))
    assert(hasText("Страница 21/21") and not button("Запечь").enabled)
end
function cases.layout()
    resize(500,360);page(50,1,7);row(1).scripts.OnClick()
    for _,f in ipairs(buttons) do
        if f.shown and not f.title then local r=bounds(f);assert(r[1]>=0 and r[2]>=0 and r[1]+r[3]<=500 and r[2]+r[4]<=360,f.text.." outside panel") end
    end
    local r=bounds(scroll);assert(r[1]>0 and r[2]>100 and r[1]+r[3]<500 and r[2]+r[4]<=312)
    row(50)
end
function cases.scroll_preserved()
    page(177,1,7);scroll:SetVerticalScroll(467)
    local selected=row(12);selected.scripts.OnClick()
    assert(scroll:GetVerticalScroll()==467 and row(12).border[1]==0.95)
    click("Обновить");assert(scroll:GetVerticalScroll()==467 and not row(12).enabled)
    page(177,1,7);assert(scroll:GetVerticalScroll()==467 and button("Удалить").enabled)
    click("Выше");assert(scroll:GetVerticalScroll()==467)
    page(177,1,8);assert(scroll:GetVerticalScroll()==467 and not button("Удалить").enabled)
    resize(600,450);assert(scroll:GetVerticalScroll()==467)
end
function cases.scroll_resets_and_clamps()
    page(177,1,7);row(50)
    click("Далее");assert(scroll:GetVerticalScroll()==0)
    page(177,2,7);row(100)
    click("Обновить");page(52,2,8)
    assert(scroll:GetVerticalScroll()==0);row(52)
    click("Назад");page(51,1,9);row(50)
    target="Creature-0-1-0-0-400030-0000000006";ui.scripts.OnEvent()
    assert(scroll:GetVerticalScroll()==0)
    page(51,1,10);row(50)
    click("Далее");page(50,1,11)
    assert(scroll:GetVerticalScroll()==0 and hasText("Страница 1/1"))
end
function cases.wheel_drag_and_resize()
    page(50,1,7)
    scroll.scripts.OnMouseWheel(scroll,-3);assert(scroll:GetVerticalScroll()==132);row(4)
    scroll.ScrollBar:OnMouseWheel(1);assert(scroll:GetVerticalScroll()==88)
    scroll:SetVerticalScroll(100000);assert(scroll:GetVerticalScroll()==scroll:GetVerticalScrollRange());row(50)
    resize(700,2000);assert(scroll:GetVerticalScroll()<=scroll:GetVerticalScrollRange());row(50)
    local count=0
    for _,b in ipairs(buttons) do if b.title then count=count+1 end end
    assert(count<50,"only viewport rows should be allocated")
end
function cases.page_completeness()
    page(50,1,7,"stopped",nil,50)
    assert(hasText("неполный список") and not button("Запечь").enabled)
    click("Обновить");page(0,1,8)
    assert(hasText("пока нет действий") and not button("Далее").enabled and not button("Запустить").enabled)
end
return cases
