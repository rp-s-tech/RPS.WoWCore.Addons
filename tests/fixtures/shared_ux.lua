local function node(kind,parent)
    local f={kind=kind,parent=parent,width=200,height=100,scroll=0,points={},scripts={},shown=true}
    function f:SetPoint(...) self.points[#self.points+1]={...} end
    function f:ClearAllPoints() self.points={} end
    function f:SetSize(w,h) self.width,self.height=w,h end
    function f:SetWidth(w) self.width=w end
    function f:SetHeight(h) self.height=h end
    function f:GetWidth() return self.width end
    function f:GetHeight() return self.height end
    function f:GetParent() return self.parent end
    function f:SetParent(parent) self.parent=parent end
    function f:GetObjectType() return self.kind end
    function f:SetScrollChild(c) self.child=c end
    function f:GetVerticalScroll() return self.scroll end
    function f:SetVerticalScroll(n) self.scroll=n end
    function f:GetVerticalScrollRange() return math.max(0,self.child.height-self.height) end
    function f:SetScript(e,fn) self.scripts[e]=fn end
    function f:GetScript(e) return self.scripts[e] end
    function f:EnableMouseWheel(enabled) self.mouseWheelEnabled=enabled end
    function f:HookScript(e,fn)
        local previous=self.scripts[e]
        self.scripts[e]=function(...) if previous then previous(...) end;fn(...) end
    end
    function f:SetShown(b) self.shown=b end
    function f:Show() self.shown=true end
    function f:Hide() self.shown=false end
    function f:CreateFontString() return node('FontString',self) end
    function f:CreateTexture() return node('Texture',self) end
    function f:SetFontString(fs) self.fs=fs end
    function f:GetFontString() return self.fs end
    function f:SetText(t) self.text=t end
    function f:SetEnabled(enabled) self.enabled=enabled end
    for _,method in ipairs({'EnableMouse','RegisterForClicks','SetJustifyH','SetWordWrap','SetTextColor','SetTexture','SetColorTexture','SetVertexColor'}) do
        f[method]=function() end
    end
    return f
end
local nativeRangeCalls=0
local nativeWheelCalls={}
local barWheelCalls={}
local constructed=0
CreateFrame=function(kind,name,parent,template)
    constructed=constructed+1
    local f=node(kind,parent); f.template=template
    if kind=='DropdownButton' then
        f.name=name
        function f:SetDefaultText(text) self.defaultText=text end
        function f:SetupMenu(generator) self.generator=generator;self:GenerateMenu() end
        function f:GenerateMenu()
            self.items={}
            if not self.generator then return end
            local items=self.items
            self.generator(self,{CreateRadio=function(_,label,selected,onSelect,data)
                items[#items+1]={label=label,selected=selected,onSelect=onSelect,data=data}
            end})
            self.text=self.defaultText
            for _,item in ipairs(items) do
                if item.selected(item.data) then self.text=item.label end
            end
        end
    end
    if kind=='ScrollFrame' then
        f.ScrollBar=node('Frame',f)
        f.scripts.OnScrollRangeChanged=function() nativeRangeCalls=nativeRangeCalls+1 end
        f.scripts.OnMouseWheel=function(self,delta)
            nativeWheelCalls[#nativeWheelCalls+1]={frame=self,delta=delta}
        end
        if template=='ScrollFrameTemplate' then
            function f.ScrollBar:SetHideIfUnscrollable(value) self.autoHide=value end
            function f.ScrollBar:OnMouseWheel(delta)
                barWheelCalls[#barWheelCalls+1]={bar=self,delta=delta}
            end
        end
    end
    return f
end
local lib={Runtime={Util={}},Scroll={},Navigation={},Widgets={},Theme={Apply=function() end,FONT={normal='font'},PAD={},COLORS={goldRaw={r=1,g=0.82,b=0}}}}
LibStub=function() return lib end
wipe=function(t) for k in pairs(t) do t[k]=nil end end
for _,path in ipairs({'Core/Util.lua','Scroll/List.lua','Navigation/Sidebar.lua','Widgets/Section.lua','Widgets/Button.lua','Widgets/Dropdown.lua'}) do
    assert(loadfile(ROOT..'/Addons/NobleNextLib/'..path))()
end
assert(constructed==0,'loading helpers and widget factories must not construct presentation')
local edit={shown=false,alpha=0}
function edit:Show() self.shown=true end
function edit:SetAlpha(value) self.alpha=value end
function edit:SetText(value) self.text=value end
function edit:SetFocus() self.focus=true end
function edit:HighlightText(a,b) self.selection={a,b} end
function edit:SetCursorPosition(value) self.cursor=value end
local activations=0
ChatFrameUtil={ChooseBoxForSend=function() return edit end,ActivateChat=function(box)
    assert(box==edit);activations=activations+1;box:Show();box:SetAlpha(1)
end}
assert(lib.Runtime.Util.InsertTextIntoChat('.rps phase enter 12'))
assert(activations==1 and edit.shown and edit.alpha==1 and edit.focus)
assert(edit.text=='.rps phase enter 12' and edit.cursor==#edit.text and edit.selection[2]==0)
ChatFrameUtil=nil
ChatEdit_ChooseBoxForSend=function() return edit end
ChatEdit_ActivateChat=function(box) activations=activations+1;box:Show() end
assert(lib.Runtime.Util.InsertTextIntoChat('Кириллица') and activations==2)
ChatEdit_ChooseBoxForSend=nil;ChatEdit_ActivateChat=nil;ChatFrame1EditBox=edit
edit.alpha=0;edit.shown=false
assert(lib.Runtime.Util.InsertTextIntoChat('.help') and edit.shown and edit.alpha==1)
edit.disableActivate=true
assert(not lib.Runtime.Util.InsertTextIntoChat('.help') and not lib.Runtime.Util.InsertTextIntoChat(''))
ChatFrame1EditBox=nil
assert(not lib.Runtime.Util.InsertTextIntoChat('.help'))
local legacy=lib.Scroll.CreateFrame(node('Frame'))
assert(legacy.mouseWheelEnabled,'legacy scroll frame must receive wheel input over empty content')
legacy.child=node('Frame');legacy.scroll=50;legacy.child.height=50
legacy.scripts.OnScrollRangeChanged(legacy,0,0)
assert(nativeRangeCalls==1 and not legacy.ScrollBar.shown and legacy.scroll==0)
legacy:GetScript('OnMouseWheel')(legacy,-1)
assert(#nativeWheelCalls==1 and nativeWheelCalls[1].frame==legacy and nativeWheelCalls[1].delta==-1,
    'legacy frame must use its captured template wheel exactly once')
ScrollUtil={InitScrollFrameWithScrollBar=function() end}
local modern=lib.Scroll.CreateFrame(node('Frame'))
assert(modern.template=='ScrollFrameTemplate' and modern.ScrollBar.autoHide)
assert(modern.mouseWheelEnabled,'modern scroll frame must receive wheel input over empty content')
modern:GetScript('OnMouseWheel')(modern,-1)
assert(#barWheelCalls==1 and barWheelCalls[1].bar==modern.ScrollBar and barWheelCalls[1].delta==-1,
    'empty content must use the same controller as the native bar')
assert(#nativeWheelCalls==1,'modern wheel must not also invoke the template handler')
local child=node('Frame',modern);modern.child=child
local clicked
local list=lib.Scroll.CreateVirtualList(child,{rowHeight=20,scrollFrame=modern,onClick=function(row) clicked=row.id end})
local rows={};for i=1,100 do rows[i]={id=i} end
list:SetRows(rows)
local offset=child.height-modern.height;modern.scroll=offset
modern.scripts.OnVerticalScroll(modern,offset)
local last
for _,button in ipairs(list.buttons) do if button.shown then last=button end end
assert(last and -last.points[1][5]+last.height<=child.height,'last row must fit including top padding')
last.scripts.OnClick(last,'LeftButton');assert(clicked==100,'last row must remain clickable after scrolling')
list:SetRows({});assert(modern.scroll==0 and child.height==24)
local sidebar=lib.Navigation.CreateSidebar(node('Frame'),{width=180,items={{id='one',title='Один'},{id='two',title='Два'}}})
local lastButton=sidebar.buttons[2]
assert(sidebar.Child.height-(-lastButton.points[1][5]+lastButton.height)==12,'sidebar needs bottom breathing room')
sidebar.scripts.OnSizeChanged(sidebar,220)
assert(sidebar.Child.width==196 and lastButton.width==188)
-- Exercise the installed child button handler, not a reconstructed forwarder.
-- Input must reach the native bar controller with its own self, unchanged.
local frameWheelHandler=sidebar.Scroll:GetScript('OnMouseWheel')
for index,delta in ipairs({-1,1}) do
    local button=sidebar.buttons[index]
    assert(button.mouseWheelEnabled,'sidebar buttons must accept wheel input')
    button:GetScript('OnMouseWheel')(button,delta)
    local call=barWheelCalls[#barWheelCalls]
    assert(call.bar==sidebar.Scroll.ScrollBar and call.delta==delta,'wheel must reach native bar unchanged')
end
assert(#barWheelCalls==3 and #nativeWheelCalls==1 and sidebar.Scroll:GetScript('OnMouseWheel')==frameWheelHandler,
    'exactly one bar call per input; no duplicate template dispatch')
sidebar.buttons[1]:GetScript('OnMouseWheel')(sidebar.buttons[1],0)
assert(#barWheelCalls==3,'zero wheel input must not become an upward step')
local section=lib.Widgets.CreateSection(node('Frame'),{title='Раздел'})
assert(section.Title.points[1][1]=='TOPLEFT' and section.Divider)
assert(not lib.Widgets.CreateSectionLegacy(node('Frame'),'Старый раздел',200,80).Divider,
    'legacy controls at y=-22 must not be crossed by a divider at y=-26')

-- Stock Lua has no secret values. The sentinel proves that the presentation
-- boundary checks the predicate before attempting conversion or object access.
local forbidden={__tostring=function() error('opaque value converted') end,
    __index=function() error('opaque value inspected') end}
local secret=setmetatable({},forbidden)
local unsupported=setmetatable({},forbidden)
local safe=lib.Runtime.Util.SafeString
assert(safe(nil)=='')
assert(safe(false)=='false' and safe(0)=='0' and safe('Кириллица')=='Кириллица')
assert(safe(unsupported,'Недоступно')=='Недоступно')
assert(safe(function() end,'Функция')=='Функция')
issecretvalue=function(value) return rawequal(value,secret) end
assert(safe(secret,'Недоступно')=='Недоступно')
assert(safe(secret,secret)=='' and safe(nil,secret)=='' and safe(nil,42)=='')
assert(safe(12,secret)=='12','a valid value must not depend on its unused fallback')

local original={id=71,name=secret,desc='visible description',owner='owner',phase=secret,guid=9}
local rendered,clickedOriginal
local search=lib.Scroll.CreateVirtualList(node('Frame'),{
    renderRow=function(_,row) rendered=row end,
    onClick=function(row) clickedOriginal=row end,
})
search:SetRows({original})
search:SetFilter('description')
assert(search:GetFiltered()[1]==original and rendered==original)
search.buttons[1]:GetScript('OnClick')(search.buttons[1],'LeftButton')
assert(clickedOriginal==original and original.id==71 and original.name==secret and original.phase==secret,
    'safe search must never rewrite data passed to renderers and command callbacks')
search:SetFilter(secret);assert(search.filter=='' and search:GetFiltered()[1]==original)

local lines={}
GameTooltip={SetOwner=function() end,Show=function() end,Hide=function() end,
    SetText=function(_,line) assert(type(line)=='string');lines[#lines+1]=line end,
    AddLine=function(_,line) assert(type(line)=='string');lines[#lines+1]=line end}
local button=lib.Widgets.CreateButton(node('Frame'),{
    text=secret,tooltip='Заголовок',tooltipLines={secret,false,12,'Описание'},
})
assert(button.text=='')
button:GetScript('OnEnter')(button)
assert(lines[1]=='Заголовок' and lines[2]=='' and lines[3]=='false' and lines[4]=='12' and lines[5]=='Описание')
local originalEnter=button:GetScript('OnEnter')
button:SetEnabledEx(false,'Нет доступа');lines={};button:GetScript('OnEnter')(button)
assert(not button.enabled and lines[1]=='Нет доступа')
button:SetEnabledEx(true);assert(button.enabled and button:GetScript('OnEnter')==originalEnter)
button:SetEnabledEx(false,secret);assert(button:GetScript('OnEnter')==originalEnter and not button._disabledReason)
assert(lib.Widgets.CreateLabel(node('Frame'),{text=secret}).text=='')
local selectedID,secondaryID
local safeSidebar=lib.Navigation.CreateSidebar(node('Frame'),{
    items={{id='stable-id',title=secret,label='Подпись',tooltip=secret,slash='/nn',group='world',groupLabel='Мир'}},
    onSelect=function(id) selectedID=id end,
    onSecondarySelect=function(id) secondaryID=id end,
})
local safeButton=safeSidebar.buttons[1]
assert(safeButton.text=='Подпись')
assert(safeSidebar.headers[1] and safeSidebar.headers[1].text=='Мир' and safeSidebar.headers[1].shown)
lines={};safeButton:GetScript('OnEnter')(safeButton)
assert(lines[1]=='stable-id' and lines[2]=='/nn' and #lines==2)
safeButton:GetScript('OnClick')(safeButton,'LeftButton');assert(selectedID=='stable-id' and secondaryID==nil)
safeButton:GetScript('OnClick')(safeButton,'RightButton');assert(secondaryID=='stable-id')
button:SetActiveState(true);assert(button._nnActive==true)
button:SetActiveState(false);assert(button._nnActive==false)

-- The shared factory returns the native frame and never owns selection or sends
-- actions. Use its real generator/callback with string and numeric data (0).
local selectedValue,actions='letter',0
local choices={{label='Буква',value='letter'},{label='Ноль',value=0}}
local dropdown=lib.Widgets.CreateDropdown(node('Frame'),{
    name='SharedDropdown',width=174,defaultText='Выберите',
    menu=function(_,root)
        for _,choice in ipairs(choices) do
            root:CreateRadio(choice.label,function(value) return selectedValue==value end,
                function(value) selectedValue=value;actions=actions+1 end,choice.value)
        end
    end,
})
assert(dropdown.kind=='DropdownButton' and dropdown.template=='WowStyle1DropdownTemplate')
assert(dropdown.name=='SharedDropdown' and dropdown.width==174 and dropdown.defaultText=='Выберите')
assert(dropdown.text=='Буква' and actions==0)
local nativeSetup,nativeGenerate,nativeEnable=dropdown.SetupMenu,dropdown.GenerateMenu,dropdown.SetEnabled
local choice=dropdown.items[2];choice.onSelect(choice.data);dropdown:GenerateMenu()
assert(selectedValue==0 and type(selectedValue)=='number' and dropdown.text=='Ноль' and actions==1)
selectedValue='missing';dropdown:GenerateMenu()
assert(dropdown.text=='Выберите' and actions==1,'programmatic refresh must be silent')
dropdown:SetEnabled(false)
assert(dropdown.enabled==false and dropdown.SetupMenu==nativeSetup and dropdown.GenerateMenu==nativeGenerate and dropdown.SetEnabled==nativeEnable)
local late=lib.Widgets.CreateDropdown(node('Frame'))
assert(late.width==190 and late.defaultText=='')
late:SetupMenu(dropdown.generator);assert(actions==1,'late native SetupMenu must not trigger selection')
