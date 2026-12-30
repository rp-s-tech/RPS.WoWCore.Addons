local frames, commands, calls, errors, modules, lists = {}, {}, {}, {}, {}, {}
local accessLevel, subscriptions = 2, {}
local noop = function() end
local geometry
local function object(kind, name, parent, template)
    local f = {kind=kind, name=name, parent=parent, template=template, scripts={}, text="", points={}}
    if kind=="DropdownButton" then f.height=26 end
    if name then _G[name] = f end
    frames[#frames+1] = f
    for _, key in ipairs({"SetJustifyH", "SetVertexColor",
        "SetMaxLetters", "SetAutoFocus", "SetFont", "SetFontObject", "SetMultiLine", "SetNumeric", "SetBackdrop",
        "SetBackdropColor", "SetBackdropBorderColor", "ClearFocus", "EnableMouseWheel"}) do f[key] = noop end
    function f:SetAllPoints(other) self.fill=other or self.parent end
    function f:ClearAllPoints() self.points={};self.fill=nil end
    function f:SetWordWrap(wrap) self.wordWrap=wrap end
    function f:SetPoint(...) self.points[#self.points+1] = {...} end
    function f:SetSize(w,h) self.width=w; self.height=h end
    function f:SetWidth(w) self.width=w end
    function f:SetHeight(h) self.height=h end
    function f:GetWidth() return geometry(self)[3] end
    function f:GetHeight() return geometry(self)[4] end
    function f:GetParent() return self.parent end
    function f:SetText(text) self.text=text end
    function f:SetTextColor(...) self.textColor={...} end
    function f:GetUnboundedStringWidth()
        -- Exercise the long/short label choice without assuming a real font renderer.
        local widths={["Декор"]=36,["Активир."]=54,["Удалить"]=49,["К объекту"]=58,["В группу"]=52,["Ближайший"]=70,
            ["Поставить"]=65,["Дубль"]=38}
        return widths[self.text] or 36
    end
    function f:SetEnabled(enabled) self.enabled=enabled end
    function f:SetAlpha(alpha) self.alpha=alpha end
    function f:GetText() return self.text end
    function f:SetDefaultText(text) self.defaultText=text end
    function f:GetName() return self.name end
    function f:SetScript(key,fn) self.scripts[key]=fn end
    function f:HookScript(key,fn)
        local old=self.scripts[key]
        self.scripts[key]=function(...) if old then old(...) end;fn(...) end
    end
    function f:GetScript(key) return self.scripts[key] end
    function f:SetVertexColor(...) self.tint={...} end
    function f:SetColorTexture(...) self.color={...} end
    function f:SetTexture(path,horizontal,vertical,filter) self.texture=path;self.atlas=nil;self.filter=filter;self.wrap={horizontal,vertical};return true end
    function f:SetAtlas(atlas) self.atlas=atlas;self.texture=nil;self.coords={.1,.2,.3,.4} end
    function f:SetRotation(angle) self.rotation=angle end
    function f:SetVertexOffset(index,x,y)
        self.vertices=self.vertices or {}
        self.vertices[index]={x,y}
    end
    function f:SetTexCoord(...) self.coords={...} end
    function f:SetDesaturated(value) self.desaturated=value end
    function f:SetBlendMode(mode) self.blendMode=mode end
    function f:IsEnabled() return self.enabled~=false end
    function f:Disable() self.enabled=false end
    function f:Enable() self.enabled=true end
    function f:SetNormalTexture(path) self.normalTexture=path end
    function f:GetNormalTexture()
        if not self.normalRegion then self.normalRegion=object("Texture",nil,self) end
        return self.normalRegion
    end
    function f:SetPushedTexture(path) self.pushedTexture=path end
    function f:SetHighlightTexture(path) self.highlightTexture=path end
    function f:GetHighlightTexture() return {SetTexCoord=function(_,...) self.highlightCoords={...} end} end
    function f:GetFontString() return self.fontString end
    function f:Hide() self.shown=false end
    function f:Show() self.shown=true end
    function f:IsShown() return self.shown~=false end
    function f:IsVisible() return self:IsShown() and (not self.parent or self.parent:IsVisible()) end
    function f:SetShown(shown) self.shown=shown end
    function f:GetChecked() return self.checked end
    function f:SetChecked(value) self.checked=value end
    function f:SetScrollChild(child) self.child=child end
    function f:CreateTexture() return object("Texture", nil, self) end
    function f:CreateFontString() return object("FontString", nil, self) end
    function f:SetupMenu(generator) self.generator=generator; self:GenerateMenu() end
    function f:GenerateMenu()
        self.items={}
        local items=self.items
        self.generator(self, {SetMinimumWidth=noop,SetScrollMode=function(_,height) self.menuHeight=height end,
            CreateRadio=function(_, text, selected, callback, data)
            local item={text=text, selected=selected, callback=callback, data=data,SetTooltip=noop}
            function item:SetEnabled(value) self.enabled=value end
            items[#items+1]=item;return item
        end})
    end
    return f
end
-- Evaluate the actual recorded anchors at the shell's supported minimum size.
-- This catches overlap/overflow independently of any preferred pixel positions.
local factors={TOPLEFT={0,0},TOP={.5,0},TOPRIGHT={1,0},LEFT={0,.5},CENTER={.5,.5},
    RIGHT={1,.5},BOTTOMLEFT={0,1},BOTTOM={.5,1},BOTTOMRIGHT={1,1}}
geometry=function(f)
    if f.bounds then return f.bounds end
    if f.fill then return geometry(f.fill) end
    local axes={{},{}}
    for _,p in ipairs(f.points) do
        local relative=p[2] or f.parent
        local r=relative and geometry(relative) or {0,0,0,0}
        local own,anchor=factors[p[1]],factors[p[3]]
        if own and anchor then
            axes[1][#axes[1]+1]={own[1],r[1]+anchor[1]*r[3]+(p[4] or 0)}
            axes[2][#axes[2]+1]={own[2],r[2]+anchor[2]*r[4]-(p[5] or 0)}
        end
    end
    local result={0,0,f.width or 0,f.height or (f.kind=="FontString" and 14 or 0)}
    for axis=1,2 do
        local first=axes[axis][1]
        if first then
            for _,other in ipairs(axes[axis]) do
                if other[1]~=first[1] then
                    result[axis+2]=(other[2]-first[2])/(other[1]-first[1]);break
                end
            end
            result[axis]=first[2]-first[1]*result[axis+2]
        end
    end
    return result
end
local function contains(parent,child)
    local a,b=geometry(parent),geometry(child)
    assert(b[1]>=a[1] and b[2]>=a[2] and b[1]+b[3]<=a[1]+a[3] and b[2]+b[4]<=a[2]+a[4],
        "control outside section: "..tostring(child.name or child.text))
end
local function above(first,second)
    local a,b=geometry(first),geometry(second)
    assert(a[2]+a[4]<=b[2], "controls overlap: "..tostring(first.name or first.text).." / "..tostring(second.name or second.text))
end
unpack=unpack or table.unpack
CreateFrame=object
C_Timer={After=noop}
StaticPopupDialogs={}
StaticPopup_Show=function(key) assert(StaticPopupDialogs[key]) end
local ns={COLORS={goldRaw={r=1,g=.8,b=0}}, VirtualList={}}
assert(loadfile(ROOT.."/Addons/NobleNext/Core/ActionColors.lua"))("NobleNext",ns)
local objectSearches={}
ns.GobObjectSearch={Open=function(query) objectSearches[#objectSearches+1]=query;return true end,
    OpenNearby=function() objectSearches[#objectSearches+1]="nearby";return true end}
ns.Access={Allows=function(minimum) return accessLevel and accessLevel >= minimum or false end}
ns.Subscribe=function(event,key,fn) subscriptions[event..key]=fn end
local function button(parent,text,w,h)
    local f=object("Button",nil,parent);f:SetText(text);f:SetSize(w,h);return f
end
ns.CreateNGButton=button
ns.CreateNGTab=function(parent,text,key,fn) local b=button(parent,text,100,24);b:SetScript("OnClick",fn);return b end
ns.SetNGTabSelected=noop
ns.CreateNGSection=function(parent,text,w,h) local f=object("Frame",nil,parent);f.text=text;f:SetSize(w,h);return f end
ns.CreateNGLabel=function(parent,text) local f=object("FontString",nil,parent);f:SetText(text);return f end
ns.CreateNGEditBox=function(parent,name,w,h) local f=object("EditBox",name,parent);f:SetSize(w,h);return f end
ns.RegisterModule=function(key,fn) modules[key]=fn end
ns.RunGmCommand=function(command) commands[#commands+1]=command;return true end
ns.AIOHandle=function(...) calls[#calls+1]={...};return true end
ns.PrintError=function(text) errors[#errors+1]=text end
ns.Print=noop
ns.VirtualList.Create=function(parent,opts)
    local list={parent=parent, opts=opts,SetFilter=noop,Refresh=noop}
    function list:SetRows(rows) self.rows=rows end
    lists[#lists+1]=list;return list
end
local lib={Runtime={Util={}},Scroll={CreateFrame=function(parent) return object("ScrollFrame",nil,parent,"ScrollFrameTemplate") end}, Widgets={}}
lib.Widgets.CreateButton=function(parent,opts)
    local b=button(parent,opts.text,opts.width,opts.height);b.options=opts;return b
end
LibStub=function(name) assert(name=="NobleNextLib-1.0");return lib end
lib.Theme=lib.Theme or {}
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/Section.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/Util.lua"))()
ns.Util=lib.Runtime.Util
local createButton=lib.Widgets.CreateButton
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/Button.lua"))()
lib.Widgets.CreateButton=createButton
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/Dropdown.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/ActionIcon.lua"))()
local function load(path) assert(loadfile(ROOT.."/Addons/NobleNextGM/"..path))("NobleNextGM",ns) end
local function click(text)
    for _,f in ipairs(frames) do
        if f.kind=="Button" and f.text==text and f.scripts.OnClick then return f.scripts.OnClick(f) end
    end
    error("button missing: "..text)
end
local imports,groupImports={},{}
ns.Properties={WorldDecorCommand=function(text,confirm)
    assert(confirm==true,"replacing a permanent spawn always requires confirmation")
    local requests=text:match(" group$") and groupImports or imports
    requests[#requests+1]=text
end}
load("GM/GobMover/Init.lua")
assert(rawget(_G, "SetGobIcon") == nil, "GobMover helper must stay a local upvalue, not a _G global")
modules["Gob Mover"](object("Frame"))
click("Вперёд");assert(#calls==0 and #errors==1, "missing selection must not mutate")
do
    local sent,failed=#commands,#errors
    click("Правка GO");click("В декор")
    assert(#imports==0,"a template is not a permanent spawn")
    assert(#commands==sent,"an edit requires a confirmed spawn")
    click("Декор")
    assert(#commands==sent and #errors==failed+1,"missing Entry should explain how to choose a model")
    GobMover_Entry:SetText(" 185519 ")
    click("Декор")
    assert(#commands==sent+1 and commands[#commands]==".gdecor match 185519" and #calls==0,
        "a template alone must suffice for a read-only model check")
    GobMover_Entry:SetText("4294967295")
    click("Декор")
    assert(commands[#commands]==".gdecor match 4294967295","preserve unsigned GO Entry on Lua 5.1")
    GobMover_Entry:SetText("")
end
click("Ближайший объект");assert(commands[#commands]:match("^%.movego 0 %d+$"))
click("Выбрать");assert(commands[#commands]:match("^%.movego 0 %d+$"))
NobleNextGobMover.SetTarget(17,"Object",8,nil,tonumber(commands[#commands]:match("(%d+)$")))
ns.PhaseLayers={Open=function(kind,id) ns.layerRequest={kind,id} end}
click("Слои объекта");assert(ns.layerRequest[1]=="gameobject" and ns.layerRequest[2]==17)
click("Правка GO");assert(commands[#commands]==".gdecor editgo 17")
do
    local sent=#commands
    click("В декор")
    assert(#imports==1 and imports[1]=="fromgo 17" and #commands==sent,"delegate to the plot's confirmation flow")
    local editor=ns.Properties
    ns.Properties=nil
    click("В декор")
    assert(#imports==1 and #commands==sent,"never send a direct replacement when the plot module is missing")
    ns.Properties=editor
end
GobMover_Step:SetText("oops");click("Вперёд");assert(#calls==0)
GobMover_Step:SetText("0,25");click("Вперёд")
assert(calls[1][2]=="Nudge" and calls[1][3]==17 and calls[1][4]=="F" and calls[1][5]==.25)
click("Сброс поворота");assert(commands[#commands]==".gobject turn 17 0 0 0" and #calls==1)
local commandCount=#commands
for _,value in ipairs({"", "oops", "0", "-1", "1e999"}) do
    GobMover_Scale:SetText(value);click("Применить")
    assert(#commands==commandCount and #calls==1, "invalid scale sent: "..value)
end
GobMover_Scale:SetText("0,75");click("Применить")
assert(#commands==commandCount+1 and commands[#commands]==".gobject set scale 17 0.75" and #calls==1)
GobMover_RotStep:SetText("x");click("По часовой");assert(#calls==1, "invalid negative angle must not throw/send")
click("Группа");GobMover_Scale:SetText("1,1");click("Применить")
ns.layerRequest=nil;click("Слои объекта");assert(not ns.layerRequest,"cannot assign a group by its root")
click("Правка GO");click("Дубль");click("В декор")
assert(#imports==1 and #groupImports==1 and groupImports[1]=="fromgo 17 group",
    "group mode requests confirmation for the whole group, never for a single spawn")
for _,button in ipairs(frames) do
    if button.kind=="Button" and button.text=="В декор" then assert(button:IsEnabled()) end
    if button.kind=="Button" and button.text=="Правка GO" then assert(not button:IsEnabled()) end
end
assert(#commands==commandCount+2 and commands[#commands]==".gobject group scale 17 1.1" and #calls==1)
click("Сброс поворота");assert(#commands==commandCount+2 and #calls==1, "group reset must not turn a single object")
GobMover_RotStep:SetText("15");click("По часовой");assert(commands[#commands]==".gobject group rotate 17 -15")
local scrollCount=0;for _,f in ipairs(frames) do if f.kind=="ScrollFrame" then scrollCount=scrollCount+1 end end
assert(scrollCount==2, "personal objects must have only their list scroll, no outer nested scroll")
assert(_G.NobleNextGobMiniToolbox==nil and _G.NobleNextGobMiniInspector==nil and _G.NobleNextGobMiniHistory==nil,
    "floating mini-windows must stay lazy until opened")
click("Радар рядом");assert(objectSearches[#objectSearches]=="nearby")
click("0.05");assert(GobMover_Step:GetText()=="0.05")
click("45°");assert(GobMover_RotStep:GetText()=="45")
GobMover_Entry:SetText("185519")
click("Поставить");assert(commands[#commands]==".gobject add 185519")
click("Врем. спавн");assert(commands[#commands]==".gobject add temp 185519")
click("Декор");assert(commands[#commands]==".gdecor match 185519" and NobleNextGobMover.GetTarget()==17)
GobMover_Search:SetText("chest")
local beforeSearch=#commands
click("Поиск объектов");assert(objectSearches[#objectSearches]=="chest" and #commands==beforeSearch)
GobMover_Search:SetText("stormwind chair")
click("Поиск объектов");assert(objectSearches[#objectSearches]=="stormwind chair" and #commands==beforeSearch)
assert(NobleNextGobMover.SelectTemplate(185519,"Template"))
assert(GobMover_Entry:GetText()=="185519", "template selection populates the existing spawn field")
click("Поиск объектов");assert(objectSearches[#objectSearches]=="stormwind chair", "selecting an Entry must preserve the name query")
click("К объекту");assert(commands[#commands]==".go gameobject 17")
click("Перенести к себе");assert(commands[#commands]==".gobject move 17")
local beforeActivate=#commands
click("Активировать");assert(#commands==beforeActivate)
local firstActivate=StaticPopupDialogs.NOBLENEXT_GOBMOVER_ACTIVATE
firstActivate.OnCancel()
firstActivate.OnAccept()
assert(#commands==beforeActivate)
click("Активировать")
local activate=StaticPopupDialogs.NOBLENEXT_GOBMOVER_ACTIVATE.OnAccept
activate();activate()
assert(#commands==beforeActivate+1 and commands[#commands]==".gobject activate 17")
click("Инфо в чат");assert(commands[#commands]==".gobject check 17")
local beforeDel=#commands
click("Удалить GO");assert(#commands==beforeDel, "delete waits for confirmation")
StaticPopupDialogs.NOBLENEXT_GOBMOVER_DELETE.OnAccept()
StaticPopupDialogs.NOBLENEXT_GOBMOVER_DELETE.OnAccept()
assert(#commands==beforeDel+1 and commands[#commands]==".gobject delete 17")

-- Exercise the Epsilon-style floating mini-windows suite (Toolbox + Inspector + History)
lib.Theme={COLORS={goldRaw={r=1,g=.82,b=0}},FONT={normal="GameFontNormal",title="GameFontNormalLarge"},PAD={shell=12,gap=10,titleY=-16},
    Apply=noop,DecorateWindow=noop}
lib.Layout={};lib.Resize={Attach=noop,UpdateLimits=noop};lib.Window={}
assert(loadfile(ROOT.."/Addons/NobleNextLib/Layout/Layout.lua"))()
lib.HasPanelDragBar=function() return false end
lib.Widgets.CreateSection=function(parent,opts)
    local f=object("Frame",opts and opts.name,parent);if opts and opts.height then f:SetHeight(opts.height) end;return f
end
UIParent=object("Frame","UIParent");UIParent:SetSize(1280,720)
UISpecialFrames={};tinsert=table.insert
assert(loadfile(ROOT.."/Addons/NobleNextLib/Window/Window.lua"))()
click("Окна маппера (Мини-режим)")
assert(_G.NobleNextGobMiniToolbox and _G.NobleNextGobMiniToolbox:IsShown(), "mini toolbox must open")
assert(_G.NobleNextGobMiniInspector and _G.NobleNextGobMiniInspector:IsShown(), "mini inspector must open alongside toolbox")
local applyButton
for _,button in ipairs(frames) do
    if button.text=="Применить" and button.parent==GobMover_MiniScale.parent then applyButton=button;break end
end
assert(applyButton and math.abs((geometry(applyButton)[2]+applyButton:GetHeight()/2)
    -(geometry(GobMover_MiniScale)[2]+GobMover_MiniScale:GetHeight()/2))<.001,
    "scale input and apply action must share a vertically centered row")
-- Two-way sync between embedded and mini-window inputs
GobMover_MiniStep:SetText("2,5");GobMover_MiniStep.scripts.OnTextChanged(GobMover_MiniStep)
assert(GobMover_Step:GetText()=="2,5", "mini step syncs back to embedded step")
GobMover_MiniScale:SetText("1,5");GobMover_MiniScale.scripts.OnTextChanged(GobMover_MiniScale)
assert(GobMover_Scale:GetText()=="1,5", "mini scale syncs back to embedded scale")
-- Search is a separate optional palette; its visibility never controls the editor.
assert(_G.NobleNextGobMiniSearch==nil,"opening the suite must not create the optional search palette")
GobMover_Search.scripts.OnTextChanged(GobMover_Search)
assert(NobleNextGobMover.ToggleMiniSearch())
assert(_G.NobleNextGobMiniSearch and _G.NobleNextGobMiniSearch:IsShown())
assert(GobMover_MiniSearch.parent~=GobMover_MiniEntry.parent,"search must leave the inspector")
assert(GobMover_MiniSearch:GetText()==GobMover_Search:GetText())
GobMover_MiniSearch:SetText("wood chair")
GobMover_MiniSearch.scripts.OnTextChanged(GobMover_MiniSearch)
assert(GobMover_Search:GetText()=="wood chair","the separate palette keeps the shared name query")
GobMover_MiniSearch.scripts.OnEnterPressed(GobMover_MiniSearch)
assert(objectSearches[#objectSearches]=="wood chair")
assert(not NobleNextGobMover.ToggleMiniSearch())
assert(not NobleNextGobMiniSearch:IsShown() and NobleNextGobMiniInspector:IsShown() and NobleNextGobMiniToolbox:IsShown())
assert(NobleNextGobMover.OpenMiniSuite())
assert(not NobleNextGobMiniSearch:IsShown(),"opening the editor must not reopen optional search")
assert(NobleNextGobMover.ToggleMiniSearch())
-- History / Lookup mini-window
assert(NobleNextGobMover.ToggleMiniHistory())
assert(_G.NobleNextGobMiniHistory and _G.NobleNextGobMiniHistory:IsShown())
-- Check real anchors, including the inspector's last section and toolbox footer.
local function miniBounds(root)
    local function isVisible(node)
        while node and node~=root do
            if node.shown==false then return false end
            node=node.parent
        end
        return true
    end
    local controls={}
    for _,control in ipairs(frames) do
        local parent=control.parent
        local owner=parent
        while owner and owner~=root do owner=owner.parent end
        if owner==root and control.kind=="Button" and isVisible(control) then
            contains(parent,control)
            if control.captionLabel then
                local label=control.captionLabel
                assert(label:GetUnboundedStringWidth()<=label:GetWidth(),"truncated mapper action: "..label:GetText())
                contains(control.captionFrame,label)
            end
            if control.actionIconKey=="Delete" or control.actionIconKey=="Activate" then
                local label=assert(control.captionLabel,"destructive actions need a visible label")
                local tint=assert(label.textColor,"destructive actions need a distinct caption")
                if control:IsEnabled() then
                    assert(tint[1]==1 and tint[2]==101/255 and tint[3]==101/255)
                end
                if label:GetWidth()>=60 then
                    assert(label:GetText()==control.captionText,"restore full caption when space allows")
                end
            elseif control.text=="Декор" then
                local label=control.captionLabel
                assert(label:GetText()=="Декор")
                if control:IsEnabled() then
                    assert(label.textColor[1]==87/255 and label.textColor[2]==216/255 and label.textColor[3]==1)
                end
            end
            controls[#controls+1]=control
        end
        if parent and parent.parent==root and control.kind=="Frame" and isVisible(control) then
            contains(parent,control)
        end
    end
    for i,first in ipairs(controls) do
        for j=i+1,#controls do
            local second=controls[j]
            local a,b=geometry(first),geometry(second)
            assert(a[1]+a[3]<=b[1] or b[1]+b[3]<=a[1] or a[2]+a[4]<=b[2] or b[2]+b[4]<=a[2],
                "mini buttons overlap: "..first.text.." / "..second.text)
        end
    end
end
for _,root in ipairs({NobleNextGobMiniToolbox,NobleNextGobMiniInspector,NobleNextGobMiniSearch,NobleNextGobMiniHistory}) do
    miniBounds(root)
    for _,width in ipairs({260,300,304}) do
        root:SetWidth(width)
        local body
        for _,child in ipairs(frames) do if child.parent==root and child.scripts.OnSizeChanged then body=child;break end end
        assert(body,"mini palette must relayout from its content width")
        body.scripts.OnSizeChanged(body)
        miniBounds(root)
    end
end
-- Reflow while minimized changes the restore height without opening the palette.
local toolbox=NobleNextGobMiniToolbox
local toggle,body
for _,child in ipairs(frames) do
    if child.parent==toolbox and child.text=="-" then toggle=child end
    if child.parent==toolbox and child.scripts.OnSizeChanged then body=child end
end
toggle.scripts.OnClick()
assert(toolbox:GetHeight()==30 and not body:IsShown())
toolbox:SetWidth(260);body.scripts.OnSizeChanged(body)
assert(toolbox:GetHeight()==30,"resize must not expand a minimized palette")
toggle.scripts.OnClick()
assert(body:IsShown() and toolbox:GetHeight()>300)
miniBounds(toolbox)
local dockOwner=object("Frame")
function dockOwner:GetRight() return 1000 end
local resizedMini=lib.Window.CreateMini({width=100,height=100})
resizedMini.frame:SetWidth(400)
resizedMini:DockTo(dockOwner,"RIGHT",6,0)
assert(resizedMini.frame.points[1][1]=="TOPRIGHT","docking must use the current width and open to the left at the screen edge")
NobleNextGobMover.OnChatRecord({guid=555,entry=190001,name="Tavern Table",kind="world"})
local histList=lists[#lists]
assert(#histList.rows>=1 and histList.rows[1].guid==555 and histList.rows[1].entry==190001)
histList.opts.onClick(histList.rows[1])
local r=tonumber(commands[#commands]:match("^%.movego 555 (%d+)$"))
assert(r and NobleNextGobMover.GetTarget()==0,"history must not reuse the previous GO before acknowledgement")
NobleNextGobMover.SetTarget("555","Tavern Table","0",190001,r)
assert(NobleNextGobMover.GetTarget()==555 and GobMover_Entry:GetText()=="190001")
local function miniClick(root,text)
    for _,control in ipairs(frames) do
        local owner=control.parent
        while owner and owner~=root do owner=owner.parent end
        if owner==root and control.kind=="Button" and control.text==text then
            return assert(control.scripts.OnClick)(control)
        end
    end
    error("mini action missing: "..text)
end
click("Объект")
do
    local sent,requests=#commands,#calls
    GobMover_MiniEntry:SetText("")
    miniClick(NobleNextGobMiniInspector,"Декор")
    assert(commands[#commands]==".gdecor match 190001","empty field should use the current GO Entry")
    GobMover_MiniEntry:SetText("185519")
    miniClick(NobleNextGobMiniInspector,"Декор")
    assert(commands[#commands]==".gdecor match 185519","typed Entry must override the active GO")
    miniClick(NobleNextGobMiniInspector,"Поставить")
    assert(commands[#commands]==".gobject add 185519")
    click("Дубль");assert(commands[#commands]==".gobject add 190001","use selected GO, not the input box")
    miniClick(NobleNextGobMiniInspector,"Правка GO")
    assert(commands[#commands]==".gdecor editgo 555","edit by spawn GUID, never by Entry or placement ID")
    miniClick(NobleNextGobMiniInspector,"В декор")
    assert(#imports==2 and imports[2]=="fromgo 555","the typed Entry never overrides the spawn GUID")
    for _,bad in ipairs({"0","-1","1.5","oops","4294967296","1e999"}) do
        GobMover_MiniEntry:SetText(bad)
        miniClick(NobleNextGobMiniInspector,"Декор")
        miniClick(NobleNextGobMiniInspector,"Поставить")
    end
    assert(#commands==sent+5 and #calls==requests and NobleNextGobMover.GetTarget()==555,
        "model lookup must not spawn, change selection or fall back on invalid input")
    GobMover_MiniEntry:SetText("190001")
end
miniClick(toolbox,"Вперёд")
assert(calls[#calls][2]=="Nudge" and calls[#calls][3]==555 and calls[#calls][4]=="F" and calls[#calls][5]==2.5)
-- A click on another personal spawn must immediately disarm both panels. Late/missing
-- ACKs cannot revive A; a new confirmation is authoritative for both the GUID and Entry.
local timers={}
local after=C_Timer.After
C_Timer.After=function(_,fn) timers[#timers+1]=fn end
local maxId="18446744073709551615"
assert(NobleNextGobMover.RequestTarget(maxId))
local req=tonumber(commands[#commands]:match("(%d+)$"))
local before=#commands
miniClick(NobleNextGobMiniInspector,"Применить");miniClick(NobleNextGobMiniInspector,"Дубль")
miniClick(NobleNextGobMiniInspector,"Правка GO");click("Правка GO")
miniClick(NobleNextGobMiniInspector,"В декор");click("В декор")
assert(#imports==2,"an unconfirmed target must not open either replacement dialog")
click("Группа");miniClick(NobleNextGobMiniInspector,"В декор");click("В декор");click("Объект")
assert(#groupImports==1,"group conversion also requires a confirmed spawn")
assert(NobleNextGobMover.GetTarget()==0 and #commands==before)
assert(not NobleNextGobMover.SetTarget(555,"Old",0,190001,req-1))
assert(not NobleNextGobMover.SetTarget(555,"Wrong",0,190001,req))
assert(NobleNextGobMover.SetTarget(maxId,"Confirmed","0",200001,req))
miniClick(NobleNextGobMiniInspector,"Применить")
assert(commands[#commands]:match("^%.gobject set scale "..maxId.." "))
miniClick(NobleNextGobMiniInspector,"Дубль");assert(commands[#commands]==".gobject add 200001")
miniClick(NobleNextGobMiniInspector,"Правка GO");assert(commands[#commands]==".gdecor editgo "..maxId)
miniClick(NobleNextGobMiniInspector,"В декор")
assert(#imports==3 and imports[3]=="fromgo "..maxId,"preserve the spawn GUID as text")
click("Группа")
miniClick(NobleNextGobMiniInspector,"В декор")
assert(#groupImports==2 and groupImports[2]=="fromgo "..maxId.." group","the mini panel preserves a group member's GUID")
click("Объект")
assert(NobleNextGobMover.RequestTarget(555))
req=tonumber(commands[#commands]:match("(%d+)$"));timers[#timers]()
assert(NobleNextGobMover.GetTarget()==0 and not NobleNextGobMover.SetTarget(555,"Late",0,1,req))
do
    local sent=#commands
    click("Правка GO");click("Дубль");assert(#commands==sent,"an expired selection must stay disarmed")
    click("В декор");assert(#imports==3,"an expired selection cannot authorize a replacement")
end
assert(not NobleNextGobMover.RequestTarget("18446744073709551616"))
assert(not NobleNextGobMover.SetTarget("12 junk","Invalid",0,1))
C_Timer.After=after
assert(NobleNextGobMover.SetTarget(555,"Tavern Table",0))
local _,_,_,entry=NobleNextGobMover.GetTarget();assert(entry==nil)
assert(NobleNextGobMover.SetTarget(555,"Tavern Table",0,190001))
local priorCalls,priorCommands=#calls,#commands
miniClick(NobleNextGobMiniInspector,"Применить")
assert(#commands==priorCommands+1 and commands[#commands]==".gobject set scale 555 1.5" and #calls==priorCalls)
click("Группа");miniClick(NobleNextGobMiniInspector,"Применить")
assert(#commands==priorCommands+2 and commands[#commands]==".gobject group scale 555 1.5" and #calls==priorCalls)
click("Объект")
miniClick(NobleNextGobMiniInspector,"Дубль")
assert(commands[#commands]==".gobject add 190001")
GobMover_MiniFilter:SetText("Tavern Table")
miniClick(NobleNextGobMiniHistory,"Найти")
assert(objectSearches[#objectSearches]=="Tavern Table")
miniClick(NobleNextGobMiniInspector,"Поиск шаблонов")
assert(objectSearches[#objectSearches]=="wood chair")
miniClick(NobleNextGobMiniInspector,"Радар объектов")
assert(objectSearches[#objectSearches]=="nearby")
-- Access revocation closes all mini-windows and blocks reopening
accessLevel=1
subscriptions["ACCESS_CHANGEDgm.gobmover-mini"]()
do
    local sent=#commands
    click("Правка GO");click("Дубль");assert(#commands==sent,"recheck access at click time")
    click("В декор");assert(#imports==3,"recheck conversion rights at click time")
    click("Группа");click("В декор");click("Объект")
    assert(#groupImports==2,"recheck group conversion rights at click time")
end
assert(not _G.NobleNextGobMiniToolbox:IsShown() and not _G.NobleNextGobMiniInspector:IsShown() and not _G.NobleNextGobMiniHistory:IsShown())
assert(not NobleNextGobMover.OpenMiniSuite())
assert(not NobleNextGobMiniSearch:IsShown() and not NobleNextGobMover.ToggleMiniSearch())
accessLevel=2

-- The new supplied sheet is used at full UVs without runtime composition.
local hovered, hidden, used, artwork = nil, false, {}, {}
GameTooltip={SetOwner=noop,AddLine=function(_, text) hovered=text end,Show=noop,Hide=function() hidden=true end}
for _,button in ipairs(frames) do
    if button.actionIconSize then
        assert(button:GetWidth()==button:GetHeight(), "mapper button must not stretch")
        local content=assert(button.ActionIcon)
        local texture=assert(content.texture)
        local asset=texture:match("Assets\\Icons\\(.+)$")
        if asset then
            assert(asset==button.actionIconKey,"button must use its matching artwork")
            assert(table.concat(content.coords,",")=="0,1,0,1","new artwork must not be cropped at runtime")
            artwork[asset]=true
        else
            assert(texture:match("^Interface\\Icons\\"),"only unmapped utility actions use native icons")
        end
        assert(content:GetWidth()==button:GetWidth()-4 and content:GetHeight()==button:GetHeight()-4,
            "the new image must fill the square button without extra shrink")
        assert(content.filter==nil and #content.wrap==0,"use the client's default texture sampling")
        assert(not content.rotation and not content.vertices,"new artwork must retain baked proportions")
        assert(not button.GobExtra and not button.GobAxis and not button.GobBadge,
            "the sheet already contains the complete action artwork")
        assert(button.normalTexture=="Interface\\Buttons\\UI-Quickslot2")
        assert(button.pushedTexture=="Interface\\Buttons\\UI-Quickslot-Depress")
        assert(table.concat(button.highlightCoords,",")=="0,1,0,1")
        used[button.actionIconKey]=true
        button.scripts.OnMouseDown(button)
        assert(content.texture==texture and content.tint[1]<1,"press feedback must preserve the image")
        button.scripts.OnMouseUp(button)
        assert(content.tint[1]==1)
        button.enabled=false;button.scripts.OnDisable(button)
        assert(content.desaturated and content.alpha==.45)
        button.enabled=true;button.scripts.OnEnable(button)
        assert(content.desaturated==(button.actionModeActive==false) and content.alpha==(button.actionModeActive==false and .35 or 1))
        hovered=nil;hidden=false
        assert(button.scripts.OnEnter)(button)
        assert(type(hovered)=="string" and #hovered>0,"icon needs an action tooltip")
        assert(button.scripts.OnLeave)()
        assert(hidden,"tooltip must close on leave")
    end
end
local artworkCount=0;for _ in pairs(artwork) do artworkCount=artworkCount+1 end
assert(artworkCount>=29,"mapper actions must use the shared catalog")

assert(not used.Replace,"neither panel should advertise the absent replace command")
do
    local matches=0
    for _,button in ipairs(frames) do
        if button.kind=="Button" and button.text=="Декор" then
            assert(button.actionIconKey=="Inspect" or button.actionIconKey=="Search")
            assert(button.actionIconTitle:find("Проверить модель",1,true))
            assert(button.actionIconDetail:find(".collection",1,true) and button.actionIconDetail:find("файл",1,true))
            matches=matches+1
        end
    end
    assert(matches==2,"both mapper surfaces must expose model matching")
end
for _,key in ipairs({"Select","Inspect","Search","Radar","Settings","ObjectGroup","Apply","Duplicate","Pull","ScaleUp","ScaleDown"}) do
    assert(used[key],"missing native mapper action: "..key)
end
-- Mode changes replace the mini toggle icon and select the matching main button.
click("Группа")
miniClick(toolbox,"Режим: Группа")
local modeToggle
for _,button in ipairs(frames) do
    if button.text=="Режим: Объект" then modeToggle=button end
    if button.text=="Объект" and button.ActionActive then assert(button.ActionActive:IsShown()) end
    if button.text=="Группа" and button.ActionActive then assert(not button.ActionActive:IsShown()) end
end
assert(modeToggle and modeToggle.actionIconKey=="Settings")
miniClick(toolbox,"Режим: Объект")
assert(modeToggle.actionIconKey=="ObjectGroup")
modeToggle.scripts.OnEnter(modeToggle)
assert(hovered:find("групп"),"mode tooltip must follow the current icon")
click("Объект")
local beforeScale,beforeScaleCommands=#calls,#commands
GobMover_Scale:SetText("1.50")
click("Масштаб +");assert(GobMover_Scale:GetText()=="1.60")
click("Масштаб -");assert(GobMover_Scale:GetText()=="1.50")
assert(#calls==beforeScale and #commands==beforeScaleCommands,"scale icons edit the field without applying")
GobMover_Scale:SetText("oops");click("Масштаб +")
assert(GobMover_Scale:GetText()=="oops" and #calls==beforeScale)

-- Collection mode: the collection panel hands one object to this same palette instead
-- of building a second panel with identical nudge/rotate/scale buttons.
local collectionCalls={}
local function collectionSpec()
    return {
        name="Sitting Skeleton", scale=1.25, yaw=0, pitch=0, roll=0,
        onNudge=function(dir,step) collectionCalls[#collectionCalls+1]={"nudge",dir,step} end,
        onRotate=function(yaw,pitch,roll) collectionCalls[#collectionCalls+1]={"rotate",yaw,pitch,roll} end,
        onResetRotation=function() collectionCalls[#collectionCalls+1]={"reset"} end,
        onScale=function(value) collectionCalls[#collectionCalls+1]={"scale",value} end,
        onPickUp=function() collectionCalls[#collectionCalls+1]={"pickup"} end,
        onPrepareMove=function() collectionCalls[#collectionCalls+1]={"prepare"} end,
        onShowModel=function() collectionCalls[#collectionCalls+1]={"model"} end,
    }
end
local function collectionLast(...)
    local entry=collectionCalls[#collectionCalls]
    for index,value in ipairs({...}) do
        assert(entry and entry[index]==value,"collection callback mismatch at "..index)
    end
    return entry
end
local function paletteText(text)
    for _,frame in ipairs(frames) do if frame.text==text then return frame end end
end
local baseHeight=toolbox:GetHeight()
assert(not NobleNextGobMover.IsCollectionMode())
assert(NobleNextGobMover.OpenForCollection(collectionSpec()))
assert(NobleNextGobMover.IsCollectionMode() and toolbox:IsShown(),"collection mode must reuse the open palette")
do
    local sent=#commands
    miniClick(NobleNextGobMiniInspector,"Правка GO")
    miniClick(NobleNextGobMiniInspector,"Дубль")
    click("Правка GO");click("Дубль")
    miniClick(NobleNextGobMiniInspector,"В декор");click("В декор")
    assert(#imports==3 and #groupImports==2,"collection mode cannot replace a world GO")
    assert(#commands==sent,"collection mode cannot reuse a previously selected world GO")
    for _,button in ipairs(frames) do
        if button.kind=="Button" and (button.text=="Правка GO" or button.text=="Дубль" or button.text=="В декор") then
            assert(not button:IsEnabled(),"world GO actions must be disabled in collection mode")
        end
    end
end
assert(paletteText("Коллекция: Sitting Skeleton"),"the header must name the collection object")
assert(paletteText("Поворот: 0 / 0 / 0"),"the header must show the current rotation")
assert(GobMover_Scale:GetText()=="1.25","the existing scale field must show the collection size")
assert(toolbox:GetHeight()~=baseHeight,"collection mode must relayout the palette height")
local moveButton
for _,frame in ipairs(frames) do
    if frame.text=="Переставить" then moveButton=frame end
end
assert(moveButton and moveButton.template and moveButton.template:find("SecureActionButtonTemplate",1,true),
    "the reticle action must stay a protected spell button")
-- The palette's own movement, rotation and size controls drive the collection object.
miniClick(toolbox,"Вперёд")
collectionLast("nudge","F",2.5)
local forwardLeft
for _,frame in ipairs(frames) do
    if frame.actionIconKey=="ForwardLeft" then forwardLeft=frame end
end
assert(forwardLeft,"the palette must keep its diagonal buttons")
forwardLeft.scripts.OnClick(forwardLeft)
assert(collectionCalls[#collectionCalls][1]=="nudge" and collectionCalls[#collectionCalls][2]=="L"
    and collectionCalls[#collectionCalls-1][2]=="F","a diagonal step must be split into two axial nudges")
local rotStep=tonumber(((GobMover_MiniRotStep:GetText() or "0"):gsub(",",".")))
miniClick(toolbox,"По час.")
collectionLast("rotate",-rotStep,0,0)
miniClick(toolbox,"Накл.+")
collectionLast("rotate",0,rotStep,0)
miniClick(toolbox,"Сброс 0°")
collectionLast("reset")
GobMover_Scale:SetText("2")
click("Применить")
collectionLast("scale",2)
local collectionWorldCalls,collectionWorldCommands=#calls,#commands
-- Status line and in-place updates never rebuild or reopen the palette.
NobleNextGobMover.SetCollectionStatus("Объект сдвинут.",false)
assert(paletteText("Объект сдвинут."),"the strip must show the server answer")
local nextSpec=collectionSpec()
nextSpec.scale=0.75;nextSpec.yaw=90
assert(NobleNextGobMover.UpdateCollectionTarget(nextSpec))
assert(GobMover_Scale:GetText()=="0.75","an update must refresh the scale field")
assert(paletteText("Поворот: 90 / 0 / 0"),"an update must refresh the rotation line")
do
    local pickup=assert(paletteText("В коллекцию"))
    assert(pickup:IsShown())
    assert(NobleNextGobMover.UpdateCollectionTarget({onPickUp=false}))
    assert(not pickup:IsShown(),"disabling legacy pickup must hide it on an open palette")
    local before=#collectionCalls
    miniClick(toolbox,"В коллекцию")
    assert(#collectionCalls==before,"a stale click must not use the previous pickup callback")
    assert(moveButton:IsShown())
    moveButton.scripts.PreClick(moveButton,"LeftButton",true)
    collectionLast("prepare")
    miniClick(toolbox,"Вперёд")
    collectionLast("nudge","F",2.5)
    assert(NobleNextGobMover.UpdateCollectionTarget(nextSpec))
    assert(pickup:IsShown(),"restoring the pickup callback must show the button again")
end
-- Strip actions: reticle prepare/preview, pick up and done.
moveButton.scripts.PreClick(moveButton,"LeftButton",true)
collectionLast("prepare")
moveButton.scripts.OnEnter(moveButton)
collectionLast("model")
miniClick(toolbox,"В коллекцию")
collectionLast("pickup")
assert(#calls==collectionWorldCalls and #commands==collectionWorldCommands,
    "collection actions must not send world commands or AIO requests")
miniBounds(toolbox)
miniClick(toolbox,"Готово")
assert(not NobleNextGobMover.IsCollectionMode(),"Готово must leave collection mode")
assert(not toolbox:IsShown(),"Готово must close the palette")
assert(math.abs(toolbox:GetHeight()-baseHeight)<0.001,"hiding the strip must restore the palette height")
assert(NobleNextGobMover.GetTarget()==555 and paletteText("Tavern Table"),
    "the previous world target must come back after the collection mode")
-- A confirmed world object or group mode leaves collection mode by itself.
assert(NobleNextGobMover.OpenForCollection(collectionSpec()))
assert(NobleNextGobMover.SetTarget(555,"Tavern Table",0,190001))
assert(not NobleNextGobMover.IsCollectionMode(),"a confirmed world object must leave collection mode")
assert(NobleNextGobMover.OpenForCollection(collectionSpec()))
click("Группа")
assert(not NobleNextGobMover.IsCollectionMode(),"group mode must leave collection mode")
click("Объект")

frames={}
load("GM/Tele/Init.lua")
modules.Tele(object("Frame"))
TeleNameBox:SetText("Лагерь у реки")
local before=#commands
click("Телепорт");click("Создать здесь");click("Удалить с сервера")
assert(#commands==before, "server tokenizer consumes one space-delimited token; do not send invalid names")
TeleNameBox:SetText("Лагерь_у_реки");click("Телепорт");assert(commands[#commands]==".tele Лагерь_у_реки")
click("Создать здесь");assert(commands[#commands]==".tele add Лагерь_у_реки")
click("Удалить с сервера");assert(commands[#commands]==".tele add Лагерь_у_реки", "delete waits for confirmation")
StaticPopupDialogs.NOBLENEXT_TELE_DEL_DB.OnAccept();assert(commands[#commands]==".tele del Лагерь_у_реки")
local note=string.rep("я",60)
local row=object("Button");lists[#lists].opts.renderRow(row,{name="test",note=note})
assert(row.sub:GetText()==note, "notes must not be truncated mid UTF-8 sequence")

frames={}
load("GM/POI/Types.lua")
assert(loadfile(ROOT.."/Addons/NobleNextLib/Theme/Tokens.lua"))()
ns.PoiIconForKey=function() return "icon" end
ns.PoiFallbackIconForKey=ns.PoiIconForKey
load("GM/POI/Editor.lua")
local beforePoiInit=#commands
local poiParent=object("Frame");poiParent.bounds={0,0,606,446}
ns.PoiEditor.Init(poiParent)
local poiList=lists[#lists]
local poiRow=object("Button",nil,poiList.parent)
local poiHelp
for _,f in ipairs(frames) do
    if type(f.text)=="string" and f.text:find("Выберите точку в списке",1,true) then poiHelp=f end
end
assert(poiHelp)
local oldApply=lib.Theme.Apply
lib.Theme.Apply=function(frame,preset) frame.preset=preset end
function poiList:Refresh() self.opts.renderRow(poiRow,{id=42,name="Название",iconKey="Tavern",colorKey=5}) end
ns.PoiEditor.OnSelectPoi(42,"Название","old description",3,2,"Организация","Tavern",5)
assert(poiRow.preset=="rowSelected" and poiHelp.text:find("#42",1,true))
poiList.opts.renderRow(poiRow,{id=41,name="Другая",iconKey="Misc",colorKey=0})
assert(poiRow.preset=="row","recycled row must not inherit POI selection")
poiList:Refresh()
assert(poiRow.preset=="rowSelected")
assert(#commands==beforePoiInit,'creating dropdowns and selecting a server row must not send changes')
local dropdowns={};for _,f in ipairs(frames) do if f.kind=="DropdownButton" then dropdowns[#dropdowns+1]=f end end
assert(#dropdowns==3)
local selected={}
for _,d in ipairs(dropdowns) do
    assert(d.template=="WowStyle1DropdownTemplate" and d.width==210 and d.defaultText=='')
    for _,item in ipairs(d.items) do if item.selected(item.data) then selected[#selected+1]=item.text end end
end
assert(selected[1]=="Таверна" and selected[2]=="Другое" and selected[3]=="Организация")
local poiApply,poiPosition,ownerLabel,descriptionShell
for _,f in ipairs(frames) do
    if f.kind=="Button" and f.text=="Применить все изменения" then poiApply=f end
    if f.kind=="CheckButton" then poiPosition=f end
    if f.kind=="FontString" and f.text=="Имя владельца" then ownerLabel=f end
    if f.kind=="EditBox" and f.name and f.name:find("PoiDesc",1,true) then descriptionShell=f.parent.parent end
    assert(f.kind~="FontString" or f.text~="Таверна", "icon type is already shown in its dropdown")
end
assert(ownerLabel.width==98 and ownerLabel.wordWrap==false)
above(ownerLabel,poiPosition);above(PoiOwner,poiPosition);above(poiPosition,poiApply)
above(descriptionShell,dropdowns[1]);above(dropdowns[1],dropdowns[2]);above(dropdowns[2],dropdowns[3]);above(dropdowns[3],PoiOwner)
for _,f in ipairs({PoiOwner,PoiName,PoiId,poiApply,poiPosition,descriptionShell,ownerLabel,dropdowns[1],dropdowns[2],dropdowns[3]}) do contains(poiApply.parent,f) end
for _,d in ipairs(dropdowns) do d:GenerateMenu() end
assert(#commands==beforePoiInit,'native refresh must not apply POI changes')
-- Exercise real dropdown callbacks, including color refresh after icon changes.
local iconItem=dropdowns[1].items[7];iconItem.callback(iconItem.data)
local colorItem=dropdowns[2].items[2];colorItem.callback(colorItem.data)
local description
for _,f in ipairs(frames) do if f.name and f.name:find("PoiDesc",1,true) then description=f end end
description:SetText("")
before=#commands
click("Применить все изменения")
assert(commands[before+1]=='.poi set apply 42 4 Skull 1 2 0 Организация')
assert(commands[before+2]=='.poi set name 42 Название')
assert(commands[before+3]=='.poi set des 42 ""', "blank description must clear previous value on server")
PoiName:SetText('Дом "Синий дуб"');click("Применить все изменения")
assert(commands[#commands-1]=='.poi set name 42 Дом "Синий дуб"', "Tail must preserve quotes without artificial backslashes")
click("Создать здесь")
assert(commands[#commands]=='.poi create "Дом \\"Синий дуб\\"" 3 " " 1', "create color must not shift into empty description slot")
assert(PoiId:GetText()=="" and PoiId.enabled==false, "creation must clear the previous selected ID; the new ID comes from server list")
assert(poiRow.preset=="row" and poiHelp.text:find("Выберите точку в списке",1,true))
lib.Theme.Apply=oldApply
before=#commands;click("Применить все изменения");assert(#commands==before, "creation must not leave Apply addressing the previous POI")
ns.PoiEditor.OnSelectPoi(43,"New","",1,3,"System","Misc",0)
assert(PoiOwner.enabled==false)
local ownerDropdown=dropdowns[3]
ownerDropdown.items[2].callback(ownerDropdown.items[2].data)
assert(PoiOwner.enabled==true and PoiOwner:GetText()=="System", "re-enabling must not discard the text")
PoiOwner:SetText("Орден");ownerDropdown.items[3].callback(ownerDropdown.items[3].data)
assert(PoiOwner.enabled==false and PoiOwner:GetText()=="Орден")
accessLevel=1;subscriptions["ACCESS_CHANGEDgm.poi-editor"]()
ownerDropdown.items[2].callback(ownerDropdown.items[2].data)
assert(PoiOwner.enabled==false, "changing owner mode must never override revoked access")
accessLevel=2;subscriptions["ACCESS_CHANGEDgm.poi-editor"]();assert(PoiOwner.enabled==true)
ownerDropdown.items[3].callback(ownerDropdown.items[3].data)
subscriptions["ACCESS_CHANGEDgm.poi-editor"]();assert(PoiOwner.enabled==false, "access regain must respect System mode")
for _,f in ipairs(frames) do
    if f.text=="Создать здесь" then
        assert(f.options.tooltipLines[1]:find("текущий персонаж",1,true))
        assert(f.options.tooltipLines[2]:find("выберите новую точку",1,true))
    end
end
local savedSender=ns.RunGmCommand
ns.RunGmCommand=function() return false end
click("Создать здесь");assert(PoiId:GetText()=="43", "failed send must preserve current selection")
ns.RunGmCommand=savedSender
PoiId:SetText("-1");before=#commands;click("Применить все изменения");assert(#commands==before)

-- Route durations are floats in seconds, IDs are uint32, stand state is 0..9.
frames={}
ns.Confirm={Show=function() end}
load("GM/Waypoints/Init.lua")
modules["Вейпоинты"](object("Frame"))
local openedModule
ns.ShowModule=function(name) openedModule=name end
click("Точки маршрута");assert(openedModule=="Точки маршрута")
click("Запечь НИП");assert(commands[#commands]==".rps persist npc-bake")
click("Запечь маршрут");assert(commands[#commands]==".rps persist wp-bake")
click("Запечь объект");assert(commands[#commands]==".rps persist go-bake")
WpWaitBox:SetText("0,5");click("Добавить паузу");assert(commands[#commands]==".wpwait 0.5")
for _,value in ipairs({"", "abc", "0.49", "-1", "1e309", "4294968"}) do
    WpWaitBox:SetText(value);before=#commands;click("Добавить паузу")
    assert(#commands==before, "invalid route duration must not use default: "..value)
end
WpEmoteBox:SetText("1");WpEmoteTimeBox:SetText("1,25");click("Добавить")
assert(commands[#commands]==".wpemote 1 1.25")
for _,value in ipairs({"", "-1", "1.5", "4294967296"}) do
    WpEmoteBox:SetText(value);before=#commands;click("Добавить");assert(#commands==before)
end
WpEmoteBox:SetText("4294967295");click("Добавить")
assert(commands[#commands]==".wpemote 4294967295 1.25")
WpEmoteTimeBox:SetText("");before=#commands;click("Добавить");assert(#commands==before)
WpStateBox:SetText("9");click("Применить");assert(commands[#commands]==".npcsetstate 9")
for _,value in ipairs({"", "10", "-1", "1.5"}) do
    WpStateBox:SetText(value);before=#commands;click("Применить");assert(#commands==before)
end

-- Exercise the formatter first, then drive the panel with real addon messages.
load("GM/GobGroup/Packets.lua")
load("GM/GobGroup/Panel.lua")
local function upvalue(fn, target)
    for index=1,100 do
        local name,value=debug.getupvalue(fn,index)
        if name==target then return value end
        if not name then break end
    end
    error("missing upvalue "..target)
end
local sendBlueprint=upvalue(ns.GobGroupPanel.Init,"SendBlueprintCmd")
local groupUi=upvalue(sendBlueprint,"Ui")
assert(sendBlueprint("new",{name="Camp silent",[1]="Camp silent"}))
assert(commands[#commands]==".gobject blueprint new Camp silent silent")
assert(sendBlueprint("new",{name='Camp "Blue"', [1]='Camp "Blue"'}))
assert(commands[#commands]=='.gobject blueprint new Camp "Blue" silent')
before=#commands
assert(not sendBlueprint("rename",{oldName="Camp Blue", newName="New",[1]="Camp Blue",[2]="New"}))
assert(not sendBlueprint("set-public",{[1]="Camp Blue",[2]="1"}))
assert(not sendBlueprint("member add",{[1]="object",[2]="Camp Blue",[3]=17,[4]=19}))
assert(#commands==before, "multi-token names must not be interpreted as a different blueprint")
groupUi.selectedBlueprint={key="1-42",name="Camp Blue"}
assert(sendBlueprint("rename",{oldName="1-42",newName="Camp silent",[1]="1-42",[2]="Camp silent"}))
assert(commands[#commands]==".gobject blueprint rename 1-42 Camp silent silent")
assert(sendBlueprint("set-public",{[1]="1-42",[2]="1"}))
assert(commands[#commands]==".gobject blueprint set-public 1-42 1 silent")
assert(sendBlueprint("member add",{[1]="object",[2]="1-42",[3]=17,[4]=19}))
assert(commands[#commands]==".gobject blueprint member add object 1-42 17 19 silent")
before=#commands
assert(not sendBlueprint("member setroot",{[1]="1-77",[2]=2}) and #commands==before,
    "stale different key must not use current selection")

-- A saved spawn or a missing reply needs a visible check of nearby groups.
do
    local gp=object("Frame"); gp.bounds={0,0,606,446}
    ns.GobGroupPanel.Init(gp):Show()
    ns.GobGroupPanel.ShowTab("blueprint")
    local send=ns.GobGroupPackets.HandleMessage
    local spawn=groupUi.buttons.blueprint_spawn
    local function choose(id)
        groupUi.blueprintList.opts.onClick({key="1-"..id, name="Test "..id, members=1})
        assert(commands[#commands]==".gobject blueprint info 1-"..id.." silent")
        assert(not spawn:IsEnabled())
    end
    local function info(id, enabled)
        send("BLUEPRINT_INFO|1-"..id.."|"..id.."|1|Test "..id.."|1|1|0|0|0|")
        send("BLUEPRINT_INFO_MEMBER|1|1|0|1|4711|0.5")
        send("BLUEPRINT_INFO_END|1-"..id.."|2|"..enabled)
    end
    choose(42)
    choose(43)
    info(42,1)
    assert(not spawn:IsEnabled(), "stale snapshot unlocked another blueprint")
    info(43,0)
    assert(not spawn:IsEnabled())
    info(43,1)
    assert(spawn:IsEnabled() and not groupUi.buttons.blueprint_delete:IsEnabled())
    spawn.scripts.OnClick()
    local confirm=StaticPopupDialogs.NN_GOBGROUP_CONFIRM.OnAccept
    choose(44)
    before=#commands
    confirm()
    assert(#commands==before,"confirmation must not follow a changed selection")
    info(44,1)
    local savedAfter, timer=C_Timer.After
    C_Timer.After=function(delay, callback) assert(delay==30);timer=callback end
    spawn.scripts.OnClick()
    assert(#commands==before)
    StaticPopupDialogs.NN_GOBGROUP_CONFIRM.OnAccept()
    assert(#commands==before+1 and commands[#commands]==".gobject blueprint spawn 1-44 silent")
    assert(not spawn:IsEnabled())
    send("BLUEPRINT_RESULT|spawn|queued|1-44")
    send("BLUEPRINT_RESULT|update|error|old request")
    assert(not spawn:IsEnabled() and not sendBlueprint("spawn", {"1-44"}))
    assert(#commands==before+1)
    local startErrors=#errors
    send("BLUEPRINT_RESULT|spawn|saved|1-44:199")
    assert(not spawn:IsEnabled() and #commands==before+1 and #errors==startErrors+1)
    local function near()
        send("NEAR_BEGIN|0|20|0")
        send("NEAR_END")
    end
    near()
    assert(not spawn:IsEnabled())
    ns.GobGroupPanel.ShowTab("service")
    near()
    assert(spawn:IsEnabled())
    ns.GobGroupPanel.ShowTab("blueprint")
    local expired=timer
    spawn.scripts.OnClick()
    StaticPopupDialogs.NN_GOBGROUP_CONFIRM.OnAccept()
    expired()
    assert(not spawn:IsEnabled())
    timer()
    assert(not spawn:IsEnabled() and #commands==before+2 and #errors==startErrors+2)
    C_Timer.After=savedAfter

    -- A preview is read-only even when the user clicks twice. Never offer an
    -- unsolicited confirmation or reuse one after an empty report.
    ns.GobGroupPanel.ShowTab("service")
    StaticPopupDialogs.NN_GOBGROUP_CONFIRM=nil
    send("RESULT|cleanup|ok|preview:1:2")
    assert(not StaticPopupDialogs.NN_GOBGROUP_CONFIRM)
    before=#commands
    click("Проверить связи")
    click("Проверить связи")
    assert(#commands==before+1 and commands[#commands]==".gobject group cleanup")
    send("RESULT|cleanup|ok|preview:0:0")
    assert(not StaticPopupDialogs.NN_GOBGROUP_CONFIRM)
    click("Проверить связи")
    send("RESULT|cleanup|ok|preview:1:2")
    assert(#commands==before+2 and commands[#commands]==".gobject group cleanup")
    StaticPopupDialogs.NN_GOBGROUP_CONFIRM.OnAccept()
    assert(#commands==before+3 and commands[#commands]==".gobject group cleanup confirm")
end

-- Adding nearby objects requires a recent scan for exactly this group and radius.
do
    local panel, send = ns.GobGroupPanel, ns.GobGroupPackets.HandleMessage
    local scan, add = groupUi.verbButtons.scan, groupUi.verbButtons.addnear
    local radius, savedAfter, expire = groupUi.radiusBox, C_Timer.After
    C_Timer.After=function(delay, callback) assert(delay==60); expire=callback end
    panel.ShowTab("members")
    panel.SetActiveGroup("111", {members=3})
    local function search()
        local n=#commands
        scan.scripts.OnClick()
        assert(#commands==n+1 and commands[#commands]==".gobject group scan 111 10")
        assert(not add:IsEnabled() and expire)
        return expire
    end
    local function preview()
        local timer=search()
        send("RESULT|scan|ok|2:111:10")
        assert(add:IsEnabled())
        StaticPopupDialogs.NN_GOBGROUP_CONFIRM=nil
        local n=#commands
        add.scripts.OnClick()
        assert(#commands==n)
        return StaticPopupDialogs.NN_GOBGROUP_CONFIRM.OnAccept, timer
    end
    local function editRadius(value)
        radius:SetText(value)
        radius.scripts.OnTextChanged(radius, true)
    end
    send("RESULT|scan|ok|2:111:10")
    assert(not add:IsEnabled(), "unsolicited scan")
    for _, reply in ipairs({"ok|2", "ok|0:111:10", "error|busy"}) do
        search()
        send("RESULT|scan|"..reply)
        assert(not add:IsEnabled(), reply)
    end
    search()
    send("RESULT|scan|ok|2:222:10")
    send("RESULT|scan|ok|2:111:12")
    assert(not add:IsEnabled())
    send("RESULT|scan|ok|2:111:10")
    assert(add:IsEnabled(), "late replies must not discard the current request")
    local confirm, timeout=preview()
    before=#commands
    timeout()
    confirm()
    assert(not add:IsEnabled() and #commands==before)
    confirm=preview()
    before=#commands
    editRadius("12")
    editRadius("10")
    confirm()
    assert(not add:IsEnabled() and #commands==before, "changed radius reused a scan")
    confirm=preview()
    before=#commands
    panel.SetActiveGroup("222", {members=3})
    confirm()
    assert(not add:IsEnabled() and #commands==before, "old confirmation used on another group")
    panel.SetActiveGroup("111", {members=3})
    local stale, oldTimer=preview()
    confirm=preview()
    before=#commands
    oldTimer()
    stale()
    assert(#commands==before, "another scan invalidates the first confirmation")
    confirm()
    confirm()
    assert(not add:IsEnabled() and #commands==before+1)
    assert(commands[#commands]==".gobject group addnear 111 10 confirm")
    C_Timer.After=savedAfter
end

-- Custom NPC keeps the appearance list separate from the scrollable editor.
-- Exercise both sections at minimum and normal widths.
frames={}
UIDropDownMenu_SetWidth=function(dropdown,width) dropdown:SetSize(width+32,32) end
UIDropDownMenu_Initialize=function(dropdown,generator) dropdown.legacyGenerator=generator end
UIDropDownMenu_SetSelectedValue=function(dropdown,value) dropdown.selectedValue=value end
UIDropDownMenu_SetText=function(dropdown,text) dropdown.text=text end
load("GM/CustomNPC/Init.lua")
local customParent=object("Frame");customParent.bounds={0,0,606,446}
before=#commands;local beforeCalls=#calls
local custom=modules["Custom NPC"](customParent)
assert(#commands==before and #calls==beforeCalls, "constructing the editor must not send commands or AIO requests")
local identity=CustomNpc_Name.parent
local lookBody=identity.parent
local lookScroll=lookBody.parent
local advanced=CustomNpc_Scale.parent
local service
for _,frame in ipairs(frames) do if frame.text=="Спавн и сервис" then service=frame end end
local function resizeAndCheckCustom(width,height)
    customParent.bounds={0,0,width,height}
    for _,frame in ipairs(frames) do
        if frame.scripts.OnSizeChanged then
            frame.scripts.OnSizeChanged(frame,frame:GetWidth(),frame:GetHeight())
        end
    end
    assert(lookBody:GetWidth()==lookScroll:GetWidth(), "look content must track the viewport width")
    for _,field in ipairs({CustomNpc_Name,CustomNpc_SubName,NobleNextCnpcVariationDD}) do contains(identity,field) end
    above(CustomNpc_Name,CustomNpc_SubName);above(CustomNpc_SubName,NobleNextCnpcVariationDD)
    contains(advanced,CustomNpc_Display);contains(advanced,CustomNpc_Scale)
    above(CustomNpc_Display,CustomNpc_Scale)
    contains(lookBody,advanced)
    assert(geometry(lookBody)[4]>=geometry(advanced)[2]+geometry(advanced)[4], "scroll height must expose the final row")
    for _,frame in ipairs(frames) do
        if frame.kind=="Button" and (frame.parent==identity or frame.parent==advanced or frame.parent==service) then
            contains(frame.parent,frame)
        end
    end
    contains(service.parent,service)
    contains(custom,custom.RefreshAppearance)
    contains(custom,custom.RefreshDetails)
    local gear=custom.ItemBox.parent
    contains(gear.parent,gear)
    for _,frame in ipairs(frames) do
        if frame.kind=="Button" and frame.parent==gear then contains(gear,frame) end
    end
    local models=custom.ModelScroll.parent
    contains(models,custom.ModelScroll)
    for _,frame in ipairs(frames) do
        if frame.kind=="Button" and frame.parent==models then contains(models,frame) end
    end
    local choices=custom.FaceChoiceList.parent.parent
    assert(choices:GetWidth()==custom.FaceChoiceList.parent:GetWidth())
    contains(custom.FaceOptionDropdown.parent,custom.FaceOptionDropdown)
    above(custom.FaceOptionDropdown,choices)
    assert(custom.FaceChoiceList.opts.rowHeight==44 and custom.FaceOptionDropdown.menuHeight==220)
    contains(choices.parent.parent,choices.parent)
end
resizeAndCheckCustom(606,446)
local compactLookHeight=lookBody:GetHeight()
custom.NpcList.opts.onClick({key="1-4",name="Actor",entry=7,models=2})
NobleNextCustomNpc.OnNpcDetail({key="1-4",name="Actor",entry=7,models=2,variation=1,isOutfit=true,race=1,gender=0,scale=1,displayId=22,canEdit=true})
NobleNextCustomNpc.OnModelList({key="1-4",models={{variation=1,displayId=22,isOutfit=true},{variation=2,displayId=23,isOutfit=true}}})
assert(lookBody:GetHeight()==compactLookHeight, "separate appearance list must not change the look editor scroll range")
assert(#custom.ModelList.rows==2 and custom.ModelList.opts.rowHeight==46)
resizeAndCheckCustom(606,446)
resizeAndCheckCustom(746,566)
resizeAndCheckCustom(606,446)
CustomNpc_Name:SetText("Actor Two");click("Применить имя")
local request=calls[#calls]
assert(request[2]=="SetAppearance" and request[3]=="1-4" and request[4]==1 and request[6]=="name" and request[7]=="Actor Two")
NobleNextCustomNpc.OnEditorResult({key="1-4",variation=1,requestId=request[5],operation="name",ok=true,
    detail={key="1-4",name="Actor Two",models=2,variation=1,isOutfit=true,canEdit=true}})
CustomNpc_Scale:SetText("1.25")
for _,frame in ipairs(frames) do
    if frame.kind=="Button" and frame.parent==advanced and frame.points[1][2]==CustomNpc_Scale then frame.scripts.OnClick(frame) end
end
request=calls[#calls]
assert(request[2]=="SetAppearance" and request[3]=="1-4" and request[4]==1 and request[6]=="scale" and request[7]==1.25,
    "layout must preserve the selected NPC/variation command")

do
    load("GM/Npc/Init.lua")
    local first=#frames+1
    modules["NPC"](object("Frame"))
    local function npcClick(text)
        for i=first,#frames do
            local f=frames[i]
            if f.kind=="Button" and f.text==text then
                assert(f.textColor,"NPC action is missing a tone")
                return f.scripts.OnClick(f)
            end
        end
        error("missing NPC action "..text)
    end
    NpcPanel_Guid:SetText("18446744073709551615")
    npcClick("Слои")
    assert(ns.layerRequest[1]=="creature" and ns.layerRequest[2]=="18446744073709551615")
    npcClick("Сведения")
    assert(commands[#commands]==".npc info 18446744073709551615")
    local before=#commands
    npcClick("Удалить")
    NpcPanel_Guid:SetText("18446744073709551616")
    StaticPopupDialogs.NOBLENEXT_NPC_PANEL_DELETE.OnAccept()
    npcClick("Сведения")
    assert(#commands==before,"invalid spawn IDs must not fall through to the current target")
    NpcPanel_Guid:SetText("1723")
    npcClick("Удалить")
    local remove=StaticPopupDialogs.NOBLENEXT_NPC_PANEL_DELETE.OnAccept
    remove();remove()
    assert(#commands==before+1 and commands[#commands]==".npc delete 1723")
end

