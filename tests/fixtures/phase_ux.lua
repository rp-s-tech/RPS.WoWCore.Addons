local frames, named, buttons, lists, events, calls = {}, {}, {}, {}, {}, {}
local noop = function() end
local anchors = { TOPLEFT={0,1},TOP={.5,1},TOPRIGHT={1,1},LEFT={0,.5},CENTER={.5,.5},RIGHT={1,.5},BOTTOMLEFT={0,0},BOTTOM={.5,0},BOTTOMRIGHT={1,0} }
local function axis(f, index)
    local size = index == 1 and f.width or f.height
    if f.allPoints then return axis(f.allPoints, index) end
    if #f.points == 0 then return 0, size end
    local first, second
    for _, p in ipairs(f.points) do
        local at = anchors[p[1]][index]
        if not first then first={p=p,at=at} elseif at ~= first.at then second={p=p,at=at};break end
    end
    local function target(a)
        local p=a.p
        local origin, length=axis(p[2],index)
        return origin + length*anchors[p[3]][index] + p[index+3]
    end
    local start=target(first)
    if second then size=(target(second)-start)/(second.at-first.at) end
    return start-size*first.at,size
end
local function node(kind,name,parent)
    local f={kind=kind,parent=parent,width=100,height=kind=='FontString' and 14 or 24,points={},scripts={},shown=true,enabled=true,text='',scroll=0}
    function f:SetPoint(point,relative,relativePoint,x,y)
        if type(relative)=='number' then x,y,relative,relativePoint=relative,relativePoint,self.parent,point end
        self.points[#self.points+1]={point,relative or self.parent,relativePoint or point,x or 0,y or 0}
    end
    function f:ClearAllPoints() self.points={} end
    function f:SetAllPoints(relative) self.allPoints=relative or self.parent end
    function f:SetSize(w,h) self.width,self.height=w,h end
    function f:SetWidth(w) self.width=w end
    function f:SetHeight(h) self.height=h end
    function f:GetWidth() local _,size=axis(self,1);return size end
    function f:GetHeight() local _,size=axis(self,2);return size end
    function f:GetLeft() return axis(self,1) end
    function f:GetBottom() return axis(self,2) end
    function f:GetTop() return self:GetBottom()+self:GetHeight() end
    function f:GetRight() return self:GetLeft()+self:GetWidth() end
    function f:GetParent() return self.parent end
    function f:GetObjectType() return self.kind end
    function f:SetScript(event,fn) self.scripts[event]=fn end
    function f:GetScript(event) return self.scripts[event] end
    function f:HookScript(event,fn) local old=self.scripts[event];self.scripts[event]=function(...) if old then old(...) end;fn(...) end end
    function f:Show() self.shown=true end
    function f:Hide() self.shown=false end
    function f:IsShown() return self.shown end
    function f:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
    function f:SetShown(value) self.shown=not not value end
    function f:SetEnabled(value) self.enabled=not not value end
    function f:SetText(value) self.text=value or '';if self.scripts.OnTextChanged then self.scripts.OnTextChanged(self) end end
    function f:GetText() return self.text end
    function f:GetStringHeight() return 14 * math.max(1, math.ceil(#self.text*4/math.max(1,self:GetWidth()))) end
    function f:SetWordWrap(value) self.wrap=value end
    function f:SetScrollChild(child) self.child=child end
    function f:GetScrollChild() return self.child end
    function f:SetVerticalScroll(value) self.scroll=value end
    function f:GetVerticalScroll() return self.scroll end
    function f:GetVerticalScrollRange() return math.max(0,(self.child and self.child:GetHeight() or 0)-self:GetHeight()) end
    function f:CreateFontString() return node('FontString',nil,self) end
    function f:CreateTexture() return node('Texture',nil,self) end
    for _,method in ipairs({'SetJustifyH','SetJustifyV','SetTextColor','SetBackdrop','SetBackdropColor','SetBackdropBorderColor',
        'SetTexture','SetTexCoord','SetVertexColor','SetAtlas','UpdateScrollChildRect','SetNumeric','ClearFocus','SetColorTexture',
        'SetFrameStrata','EnableMouse','EnableMouseWheel','SetMovable','RegisterForDrag'}) do f[method]=noop end
    frames[#frames+1]=f
    if name then named[name]=f end
    return f
end
-- Native DropdownButton stub: mirrors WowStyle1DropdownTemplate's generator API.
-- Selection state is owned by the panel callbacks, exactly like the real widget.
local function createFrame(kind,name,parent,template)
    local f=node(kind,name,parent)
    f.template=template
    if kind=='DropdownButton' then
        function f:SetDefaultText(value) self.defaultText=value or '' end
        function f:SetupMenu(generator) self.generator=generator end
        function f:GenerateMenu()
            self.items={}
            if not self.generator then return end
            local items=self.items
            self.generator(self,{SetMinimumWidth=noop,SetScrollMode=noop,
                CreateRadio=function(_,label,selected,onSelect,data)
                    items[#items+1]={label=label,selected=selected,onSelect=onSelect,data=data}
                end})
            self.text=self.defaultText or ''
            for _,item in ipairs(items) do
                if item.selected(item.data) then self.text=item.label end
            end
        end
    end
    return f
end
CreateFrame=createFrame;UIParent=node('Frame');UIParent:SetSize(780,620)
ScrollUtil={InitScrollFrameWithScrollBar=noop}
GameTooltip={SetOwner=noop,AddLine=noop,Show=noop,Hide=noop};GameTooltip_Hide=noop
StaticPopupDialogs={};local popup
local popupData
StaticPopup_Show=function(key,_,_,data) popup=key;popupData=data end
local ns={COLORS={goldRaw={r=1,g=.8,b=0}},ShowModule=noop,Util={SafeString=function(v) return tostring(v or '') end}}
local lib={Runtime=ns,Scroll={},Theme={Apply=noop},Widgets={}}
LibStub=function() return lib end
assert(loadfile(ROOT..'/Addons/NobleNextLib/Scroll/List.lua'))()
ns.NNL=lib
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/Button.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/Dropdown.lua"))()
GameTooltip.SetText=noop
lib.Widgets.CreateButton=function(parent,options)
    local f=node('Button',nil,parent);f:SetText(options.text);f:SetSize(options.width or 80,options.height or 22)
    f:SetScript('OnClick',options.onClick);buttons[#buttons+1]=f;return f
end
ns.CreateNGButton=function(parent,text,w,h) return lib.Widgets.CreateButton(parent,{text=text,width=w,height=h}) end
ns.CreateNGLabel=function(parent,text) local f=node('FontString',nil,parent);f:SetText(text);return f end
ns.CreateNGEditBox=function(parent,name,w,h) local f=node('EditBox',name,parent);f:SetSize(w,h);return f end
ns.CreateNGSection=function(parent,text) local f=node('Section',nil,parent);f.text=text;return f end
ns.CreateNGTab=function(parent,text,id,fn) return lib.Widgets.CreateButton(parent,{text=text,width=100,onClick=fn}) end
ns.SetNGTabSelected=function(button,value) button.selected=value end
ns.VirtualList={Create=function(child,options)
    local list=lib.Scroll.CreateVirtualList(child,options);lists[#lists+1]=list;return list
end}
local P={State={list={},details={},caps={can_create='1'},current={phase='0'}},On=function(event,fn) events[event]=fn end}
ns.Phases=P
P.Get=function(_,callback) callback(true,{}) end
P.Sync=function(callback) callback(true,{}) end
for _,method in ipairs({'Rename','SetPublic','SetOwner','Invite','Revoke','SetRole','Archive','Unarchive','Enter','Goto','Leave'}) do
    P[method]=function(...) calls[#calls+1]={method,...} end
end
local owner={name='Сценарий',description=string.rep('Описание ',18),public='1',enabled='1',role='owner',can_enter='1',can_goto='1',
    can_rename='1',can_set_public='1',can_set_owner='1',can_archive='1',can_manage='1',can_invite='1',can_set_role='1',can_revoke='1',can_grant_manager='1'}
local manager={name='Вторая',description='Только чтение',public='0',enabled='1',role='manager',can_enter='1',can_manage='1',can_invite='1',can_set_role='1',can_revoke='1'}
P.State.details['42']={info=owner,members={{name='Игрок',role='manager',acl_role='manager'}}}
P.State.details['43']={info=manager,members={{name='Гость',role='viewer'}}}
assert(loadfile(ROOT..'/Addons/NobleNextDM/GM/Phase/Panel.lua'))('NobleNextDM',ns)
local panel=ns.PhasePanel.Init(UIParent);panel:Show()
local function find(text)
    for _,button in ipairs(buttons) do if button.text==text then return button end end
    error('missing button '..text)
end
local function click(text)
    local button=find(text);assert(button.enabled,'disabled '..text);assert(button:GetScript('OnClick'))(button);return button
end
local function resizeAll()
    for _=1,2 do
        local count=#frames
        for i=1,count do local f=frames[i];if f.scripts.OnSizeChanged then f.scripts.OnSizeChanged(f,f:GetWidth(),f:GetHeight()) end end
    end
end
local function choose(dropdown,value)
    dropdown:GenerateMenu()
    for _,entry in ipairs(dropdown.items) do
        if entry.data==value then entry.onSelect(entry.data);dropdown:GenerateMenu();return end
    end
    error('missing dropdown value '..tostring(value))
end
ns.PhasePanel.OpenPhase('42');resizeAll()
local overview=named.PhaseTags.parent
local right=find('Обзор').parent
assert(overview:IsVisible() and find('Обзор').selected)
assert(#calls==0,'opening/refreshing a view must not mutate the phase')
assert(find('Войти'):GetHeight()==22 and math.abs(find('Телепорт'):GetLeft()-find('Войти'):GetRight()-4)<.01)
assert(math.abs(find('Покинуть'):GetTop()-find('Войти'):GetBottom()+4)<.01)
local card=find('Войти').points[1][2]
assert(card:GetHeight()==112)
local last=find('Права');assert(last:GetRight()<=right:GetRight()-10,'header buttons must fit right panel')
local overviewList=lists[2]
assert(overviewList.scrollFrame.parent.points[2][1]=='BOTTOMRIGHT' and overviewList.scrollFrame.parent.points[2][5]==10)
assert(overviewList.scrollFrame:GetHeight()>42,'overview uses remaining height')
UIParent:SetWidth(920);resizeAll()
assert(overviewList.child:GetWidth()==overviewList.scrollFrame:GetWidth(),'child follows viewport width')
assert(overviewList.buttons[1]:GetWidth()==math.floor(overviewList.scrollFrame:GetWidth()-4),'row follows viewport width')
UIParent:SetSize(606,446);resizeAll()
assert(right.parent:GetVerticalScrollRange()>0,'minimum shell height scrolls the summary and actions')
assert(overviewList.scrollFrame:GetHeight()>=50,'minimum shell retains usable member viewport')
assert(find('Права'):GetRight()<=right:GetRight()-10 and find('Права'):GetWidth()>=80,'three compact header tabs fit minimum width')

click('Настройки');resizeAll()
local settings=named.NobleNextPhaseOwn.parent.parent
assert(settings:IsVisible() and not overview:IsVisible())
assert(named.NobleNextPhaseOwn.parent.kind=='ScrollFrame','settings are embedded and scrollable')
assert(named.PhaseOwnName.enabled and named.PhaseOwnOwner.enabled)
assert(named.PhaseOwnName:GetWidth()>100 and find('Сохранить'):GetRight()<named.NobleNextPhaseOwn:GetRight())
assert(#calls==0,'switching tabs must not save anything')
named.PhaseOwnName:SetText('Новое имя');click('Сохранить')
assert(calls[#calls][1]=='Rename' and calls[#calls][2]=='42' and calls[#calls][3]=='Новое имя')
choose(named.NobleNextPhasePublicDD,'0');click('Применить')
assert(calls[#calls][1]=='SetPublic' and calls[#calls][3]==false)
named.PhaseOwnOwner:SetText('Новыйвладелец');local before=#calls;click('Передать')
assert(#calls==before and popup=='NOBLENEXT_PHASE_SET_OWNER','ownership remains confirmed')
do
    local def=StaticPopupDialogs[popup]
    local box,button,dialog={},{},{}
    function dialog:GetEditBox() return box end
    function dialog:GetButton1() return button end
    function button:Disable() self.enabled=false end
    function button:SetEnabled(value) self.enabled=value end
    function box:GetParent() return dialog end
    function box:SetText(value) self.text=value;def.EditBoxOnTextChanged(self) end
    function box:GetText() return self.text end
    function box:SetFocus() end
    def.OnShow(dialog)
    for _,value in ipairs({'','for','Force','force '}) do
        box:SetText(value)
        assert(not button.enabled and def.OnAccept(dialog,popupData) and #calls==before)
    end
    box:SetText('force');assert(button.enabled)
    named.PhaseOwnOwner:SetText('0');def.OnAccept(dialog,popupData);assert(#calls==before)
    named.PhaseOwnOwner:SetText('Новыйвладелец');def.OnAccept(dialog,popupData)
    assert(calls[#calls][1]=='SetOwner' and calls[#calls][3]=='Новыйвладелец' and calls[#calls][4]=='force')
end
local readonly=false
for _,f in ipairs(frames) do if f.text:find('только для просмотра',1,true) then readonly=true end end
assert(readonly and P.SetDescription==nil,'description is explicit read-only without invented API')

click('Права');resizeAll()
local rights=named.NobleNextPhaseMembers.parent.parent
assert(rights:IsVisible() and not settings:IsVisible() and not overview:IsVisible())
choose(named.NobleNextPhaseRoleDD,'manager');named.PhaseMemberName:SetText('Друг')
click('Выдать');assert(calls[#calls][1]=='Invite' and calls[#calls][2]=='42' and calls[#calls][3]=='Друг' and calls[#calls][4]=='manager')
click('Сменить роль');assert(calls[#calls][1]=='SetRole' and calls[#calls][4]=='manager')
local rightsList=lists[3];rightsList.onClick(P.State.details['42'].members[1])
assert(named.PhaseMemberName:GetText()=='Игрок' and named.NobleNextPhaseRoleDD.text=='Управляющий')
before=#calls;click('Отозвать');assert(#calls==before and popup=='NOBLENEXT_PHASE_REVOKE')
StaticPopupDialogs[popup].OnAccept();assert(calls[#calls][1]=='Revoke' and calls[#calls][3]=='Игрок')
assert(rightsList.scrollFrame.parent.points[2][5]==10)
assert(rightsList.child:GetWidth()==rightsList.scrollFrame:GetWidth())
assert(rightsList.scrollFrame:GetHeight()>=50,'rights list remains usable below wrapped help')
assert(find('Сменить роль'):GetWidth()>180,'long action has its own row in narrow panel')

NobleNextCharDB.PhaseFavorites['43']={tags='вторая'}
ns.PhasePanel.OpenPhase('43');resizeAll()
assert(named.PhaseTags:GetText()=='вторая','external phase selection refreshes local tags')
assert(rights:IsVisible() and not find('Настройки').enabled,'manager retains only server-authorized views')
assert(named.NobleNextPhaseRoleDD.text=='Гость','manager role selection cannot leak between phases')
assert(named.PhaseMemberName:GetText()=='','target character clears when changing phase')
assert(not named.PhaseOwnName.enabled and not named.PhaseOwnOwner.enabled,'hidden previous settings lose stale permissions')
named.NobleNextPhaseRoleDD:GenerateMenu()
for _,entry in ipairs(named.NobleNextPhaseRoleDD.items) do assert(entry.data~='manager') end
P.State.details['43']=nil;events.NOBLENEXT_PHASE_CHANGED()
assert(not rights:IsVisible() and not settings:IsVisible() and not overview:IsVisible())
assert(not find('Выдать').enabled and not find('Сменить роль').enabled and not find('Сохранить').enabled,'loading removes stale permissions')
P.State.details['43']={info={name='Гостевая',role='viewer',can_enter='1'},members={}}
events.NOBLENEXT_PHASE_CHANGED()
assert(overview:IsVisible() and not rights:IsVisible() and find('Обзор').selected,'revoked management returns to overview')

-- Reuse the compact 606x446 panel. Filters must work without another server sync.
P.State.list={{phase='42',role='owner',name='First'},{phase='43',role='viewer',name='Second'}}
panel.scripts.OnShow()
local function countRows(expected)
    assert(#lists[1].rows==expected)
    for _,f in ipairs(frames) do
        if f:IsVisible() and f.text=='Список: получено 2 / показано '..expected..'.' then return end
    end
    error('catalog count did not follow filter: '..expected)
end
countRows(2)
click('Личные');countRows(1)
assert(not find('Войти'):IsVisible() and not overview:IsVisible(),'hidden row must not leave stale actions')
lists[1].onClick(lists[1].rows[1])
click('Управляемые');countRows(0)
assert(not find('Архивировать'):IsVisible())
click('Избранное');countRows(1)
lists[1].onClick(lists[1].rows[1]);click('Убрать');countRows(0)
assert(not find('Войти'):IsVisible())
local empty
for _,f in ipairs(frames) do if f.text:find('Нет избранных фаз',1,true) then empty=f end end
assert(empty and empty:IsVisible())
click('Доступные');countRows(2)
assert(not empty:IsVisible())
local get=P.Get
local reply
P.Get=function(_,callback) reply=callback end
lists[1].onClick(lists[1].rows[1]);named.PhaseSearch:SetText('Second');countRows(1)
reply(true,{});countRows(1)
assert(not find('Войти'):IsVisible(),'a late reply must not reopen filtered actions')
P.Get=get
named.PhaseSearch:SetText('missing');countRows(0)
assert(empty:IsVisible() and empty.text:find('Ничего не найдено',1,true))
click('X');countRows(2)
ns.PhasePanel.OpenPhase('42');click('Настройки');assert(settings:IsVisible() and named.PhaseOwnName.enabled,'management can reopen for an authorized phase')
