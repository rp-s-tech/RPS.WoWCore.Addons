local frames, named, buttons, commands, errors, aio = {}, {}, {}, {}, {}, {}
local noop = function() end
local function object(kind, name, parent, template)
    local f = { kind=kind, name=name, parent=parent, template=template, text='', scripts={}, points={}, width=400, height=500, shown=true, enabled=true }
    for _, method in ipairs({'SetAllPoints','SetJustifyH','SetJustifyV','SetTextColor','SetWordWrap','SetBackdrop','SetBackdropColor',
        'SetBackdropBorderColor','SetTexture','SetTexCoord','SetVertexColor','SetAtlas','UpdateScrollChildRect','SetVerticalScroll',
        'SetNumeric','SetMultiLine','SetMaxLetters','SetAutoFocus','SetAltArrowKeyMode','SetFontObject','ClearFocus','SetColorTexture','SetFrameStrata','EnableMouse','SetMovable','RegisterForDrag','SetShadowColor','SetShadowOffset'}) do f[method]=noop end
    function f:SetFocus() self.focused=true end
    function f:SetPoint(...) self.points[#self.points+1]={...} end
    function f:ClearAllPoints() self.points={} end
    function f:SetSize(w,h) self.width=w;self.height=h end
    function f:SetWidth(w) self.width=w end
    function f:SetHeight(h) self.height=h end
    function f:GetWidth() return self.width end
    function f:GetHeight() return self.height end
    function f:SetText(text) self.text=text end
    function f:GetText() return self.text end
    function f:GetStringHeight() return 72 end
    function f:SetEnabled(value) self.enabled=value end
    function f:SetEnabledEx(value,reason) self.enabled=value;self.reason=reason end
    function f:SetScript(event,fn) self.scripts[event]=fn end
    function f:HookScript(event,fn) local old=self.scripts[event]; self.scripts[event]=function(...) if old then old(...) end; fn(...) end end
    function f:GetScript(event) return self.scripts[event] end
    function f:GetFontString() return self end
    function f:SetScrollChild(child) self.scrollChild=child end
    function f:GetScrollChild() return self.scrollChild end
    function f:Show() self.shown=true end
    function f:Hide() self.shown=false end
    function f:SetShown(shown) self.shown=shown end
    function f:IsShown() return self.shown end
    function f:CreateFontString() return object('FontString',nil,self) end
    function f:CreateTexture() return object('Texture',nil,self) end
    frames[#frames+1]=f
    if name then named[name]=f end
    return f
end
CreateFrame=object;UIParent=object('Frame');C_Timer={After=noop}
local allow,allowAio=true,true
local ns={COLORS={goldRaw={r=1,g=.8,b=0}},modules={},RegisterSlashCommand=noop,ShowModule=noop}
ns.RunGmCommand=function(cmd) if not allow then return false end;commands[#commands+1]=cmd;return true end
ns.PrintError=function(text) errors[#errors+1]=text end
ns.AIOHandle=function(...) if not allowAio then return false end;aio[#aio+1]={...};return true end
ns.RegisterModule=function(name,init) ns.modules[name]={init=init} end
ns.NNL={Widgets={},Scroll={CreateFrame=function(parent) return object('ScrollFrame',nil,parent) end}}
ns.NNL.Theme={Apply=function(frame,preset) frame.theme=preset end}
ns.NNL.Widgets.CreateButton=function(parent,options)
    local f=object('Button',nil,parent);f.text=options.text;f.options=options;f.scripts.OnClick=options.onClick
    buttons[#buttons+1]=f;return f
end
ns.NNL.Widgets.CreateDropdown=function(parent,options)
    local f=object('DropdownButton',options.name,parent);f:SetWidth(options.width)
    function f:GenerateMenu()
        self.entries={}
        local root={}
        function root:CreateRadio(text,isSelected,onSelect,data)
            f.entries[#f.entries+1]={text=text,isSelected=isSelected,onSelect=onSelect,data=data}
        end
        options.menu(self,root)
    end
    f:GenerateMenu();return f
end
ns.CreateNGButton=function(parent,text,w,h) return ns.NNL.Widgets.CreateButton(parent,{text=text,width=w,height=h}) end
ns.CreateNGSection=function(parent,text,w,h) local f=object('Section',nil,parent);f.text=text;f.height=h or 400;return f end
ns.CreateNGEditBox=function(parent,name,w,h) local f=object('EditBox',name,parent);f:SetSize(w,h);return f end
ns.CreateNGLabel=function(parent,text) local f=object('FontString',nil,parent);f.text=text;return f end
ns.CreateNGTab=function(parent,text,id,click) return ns.NNL.Widgets.CreateButton(parent,{text=text,onClick=click}) end
ns.SetNGTabSelected=noop
ns.VirtualList={Create=function() return {SetRows=noop,Refresh=noop} end}
local confirm
ns.Confirm={Show=function(data) confirm=data end}
local function find(text,section)
    for _,button in ipairs(buttons) do
        if button.text==text and (not section or button.parent.text==section) then return button end
    end
    error('missing button '..text)
end
local function click(text,section)
    local button=find(text,section);assert(button.enabled,'disabled: '..text);assert(button.scripts.OnClick,'missing action: '..text)
    button.scripts.OnClick(button)
end
local function load(path) assert(loadfile(ROOT..'/Addons/NobleNextDM/'..path))('NobleNextDM',ns) end
local function selectPreset(name,text)
    local dropdown=assert(named[name]);dropdown:GenerateMenu()
    local beforeCommands,beforeAio=#commands,#aio
    for _,entry in ipairs(dropdown.entries) do
        if entry.text==text then
            entry.onSelect(entry.data);dropdown:GenerateMenu()
            assert(#commands==beforeCommands and #aio==beforeAio,'preset selection must not send a command')
            assert(entry.isSelected(entry.data),'chosen preset is selected')
            return
        end
    end
    error('missing preset '..text)
end
local now, target, grouped = 10, true, true
local listeners = {}
ns.Subscribe=function(event, key, fn) listeners[event]=fn end
GetTime=function() return now end
UnitExists=function() return target end
UnitIsPlayer=function() return false end
UnitName=function() return 'Test NPC' end
IsInGroup=function() return grouped end
ScrollingEdit_OnCursorChanged=noop
local scrollingUpdate
ScrollingEdit_OnUpdate=function(edit,elapsed,scroll) scrollingUpdate={edit=edit,scroll=scroll} end
load('GM/Master/Init.lua')
ns.modules['Мастер'].frame=ns.modules['Мастер'].init(UIParent)
named.ChatBox=named.NobleNext_Edit_ChatBox
local chatScroll,chatHost=named.ChatBox.parent,named.ChatBox.parent.parent
assert(chatScroll.scrollChild==named.ChatBox and chatHost.height==60 and chatHost.theme=='input')
assert(named.ChatBox.template==nil,'multiline edit must not draw its own shrinking backdrop')
named.ChatBox:SetHeight(10);assert(chatHost.height==60,'empty edit cannot shrink its viewport')
chatScroll.scripts.OnSizeChanged(chatScroll,320);assert(named.ChatBox.width==320)
chatHost.scripts.OnMouseDown();assert(named.ChatBox.focused)
named.ChatBox.scripts.OnUpdate(named.ChatBox,0.1);assert(scrollingUpdate.scroll==chatScroll)
-- The same panel is reparented between its normal and compact hosts.
do
    local speech=chatHost.parent.parent
    local time=named.NobleNextMasterTimeDropdown.parent
    local weather=named.NobleNextMasterWeatherDropdown.parent
    local page=time.parent
    local function resize(body,width)
        body:SetWidth(width)
        body.scripts.OnSizeChanged(body,width,body.height)
    end
    named.ChatBox:SetText('Draft')
    for _,width in ipairs({780,580,420,780}) do
        resize(speech,width)
        resize(page,width)
        assert(named.ChatBox:GetText()=='Draft' and #commands==0 and #aio==0)
        local last=find('Диалог').points[1]
        assert((last[5]==find('Реплика').points[1][5])==(width>=740))
        if width==580 then assert(speech.height<=386,'empty history should fit in the mini window') end
        local anchor=weather.points[1]
        if width==420 then
            assert(anchor[3]=='BOTTOMLEFT' and page.height>=time.height+weather.height)
        else
            assert(anchor[3]=='TOPRIGHT' and time.width+weather.width+anchor[4]<=width)
        end
        assert(anchor[2]==time and named.WeatherStrengthBox:GetText()=='5')
    end
    named.ChatBox:SetText('')
end
-- Existing missing aliases must use registered selected-unit commands.
named.AuraBox:SetText('123');click('Добавить');assert(commands[#commands]=='.aura 123')
click('Снять');assert(commands[#commands]=='.unaura 123')
named.MorphBox:SetText('456');click('Морф');assert(commands[#commands]=='.morph 456')
click('Сброс');assert(commands[#commands]=='.demorph')
local before=#commands;target=false;click('Сброс');click('Добавить');assert(#commands==before,'never fall back to self in NPC panel');target=true
assert(not find('Визуал').enabled and not find('Стоп').enabled,'unsupported commands cannot be sent')
named.ScaleBox:SetText('1,5');click('Применить');assert(commands[#commands]=='.npc set scale 1.5')
named.ScaleBox:SetText('20');before=#commands;click('Применить');assert(#commands==before)
named.PhaseBox:SetText('123');click('Переключить');assert(commands[#commands]=='.modify phase 123')
do
    local opened
    ns.Util={Trim=function(value) return value:match('^%s*(.-)%s*$') end}
    ns.PhaseLayers={Open=function(kind,id) opened={kind,id} end}
    click('Слои НИП');assert(opened[1]=='creature' and opened[2]=='target')
    named.SummonBox:SetText(' Player ');click('Слои игрока')
    assert(opened[1]=='player' and opened[2]=='Player' and commands[#commands]=='.modify phase 123')
end
-- Group summon must really target the named player's group, with explicit confirmation.
named.SummonBox:SetText('Player');before=#commands;click('Призвать группу');assert(#commands==before and confirm)
confirm.onAccept();assert(commands[#commands]=='.group summon Player')
click('ТП к игроку');assert(commands[#commands]=='.appear Player')
click('Захватить NPC');assert(commands[#commands]=='.possess')
click('Отпустить');assert(commands[#commands]=='.rps release')
-- Deletion UI must not promise restoration; invalid radius must never reach AIO.
named.UndoRadiusBox:SetText('16');before=#aio;confirm=nil;click('Удалить объекты рядом в той же фазе');assert(#aio==before and not confirm)
named.UndoRadiusBox:SetText('5');click('Удалить объекты рядом в той же фазе');assert(confirm.text:find('Удалить',1,true));confirm.onAccept();assert(aio[#aio][2]=='UndoPhaseGobjects' and aio[#aio][3]==5)
-- Undo stack survives cooldown and send rejection. No repeated fallback deletion.
listeners.GO_SPAWNED({guid=100});listeners.GO_SPAWNED({guid=101})
click('Удалить последний созданный объект');assert(commands[#commands]=='.gobject delete 101')
before=#commands;click('Удалить последний созданный объект');assert(#commands==before)
now=12;allow=false;click('Удалить последний созданный объект');assert(#commands==before)
allow=true;click('Удалить последний созданный объект');assert(commands[#commands]=='.gobject delete 100')
now=14;before=#commands;click('Удалить последний созданный объект');assert(#commands==before)
-- Waypoint emote takes emoteId first, seconds second.
local openedModule
ns.ShowModule=function(name) openedModule=name end
click('Точки маршрута');assert(openedModule=='Точки маршрута')
click('Запечь НИП');assert(commands[#commands]=='.rps persist npc-bake')
click('Запечь маршрут');assert(commands[#commands]=='.rps persist wp-bake')
click('Запечь объект');assert(commands[#commands]=='.rps persist go-bake')
named.WpWaitBox:SetText('2,5');named.WpEmoteBox:SetText('66');click('+ Анимация');assert(commands[#commands]=='.wpemote 66 2.5')
named.WpWaitBox:SetText('0.1');before=#commands;click('+ Пауза');assert(#commands==before)
-- Weather/time use preset indexes, not raw values from the display tables.
for id,name in ipairs({'Солнце','Дождь','Снег','Буря'}) do
    selectPreset('NobleNextMasterWeatherDropdown',name);click('Применить погоду');assert(commands[#commands]=='.weather '..id..' 5')
end
named.WeatherStrengthBox:SetText('11');before=#commands;click('Применить погоду');assert(#commands==before)
named.WeatherStrengthBox:SetText('2.5');click('Применить погоду');assert(#commands==before,'intensity must remain an integer')
named.WeatherStrengthBox:SetText('0');click('Применить погоду');assert(commands[#commands]=='.weather 4 0')
for id,name in ipairs({'Раннее утро','Утро','Полдень','Вечер','Поздний вечер','Ночь'}) do
    selectPreset('NobleNextMasterTimeDropdown',name);click('Применить время');assert(commands[#commands]=='.setgrouptime '..id)
end
before=#commands;named.NobleNextMasterTimeDropdown:GenerateMenu();named.NobleNextMasterWeatherDropdown:GenerateMenu();assert(#commands==before)
allow=false;click('Применить время');click('Применить погоду');assert(#commands==before,'apply must still respect transport denial');allow=true
click('Применить время');assert(commands[#commands]=='.setgrouptime 6','send rejection retains selected preset')
click('Серверное время');assert(commands[#commands]=='.setgrouptime server')
click('Сбросить погоду у себя');assert(commands[#commands]=='.weather cancel')
-- A rejected local send must preserve the user's draft.
named.ChatBox:SetText('Draft');allow=false;click('Отправить');assert(named.ChatBox:GetText()=='Draft');allow=true
click('Отправить');assert(commands[#commands]=='.nnsay Draft' and named.ChatBox:GetText()=='')
-- Only show and validate options actually consumed by the selected transport.
named.ChatBox:SetText('Keep when switching')
selectPreset('NobleNextMasterChatDropdown','Сообщение от NPC')
assert(named.ChatBox:GetText()=='Keep when switching','mode changes retain the draft')
assert(named.RadiusBox:IsShown() and not named.ColorBox:IsShown())
named.ColorBox:SetText('not a color');named.ChatBox:SetText('Portrait');click('Отправить')
assert(aio[#aio][2]=='TalkingHeadRetranslator' and aio[#aio][4]=='Test NPC' and aio[#aio][6]==0)
grouped=false;named.ChatBox:SetText('Keep draft');before=#aio;click('Отправить')
assert(#aio==before and named.ChatBox:GetText()=='Keep draft','radius zero requires a group')
named.RadiusBox:SetText('5');click('Отправить');assert(aio[#aio][6]==5)
allowAio=false;named.ChatBox:SetText('Keep AIO draft');click('Отправить')
assert(named.ChatBox:GetText()=='Keep AIO draft');allowAio=true
named.RadiusBox:SetText('bad');named.ColorBox:SetText('bad')
for _,mode in ipairs({{'Реплика NPC','.nnsay '},{'Реплика NPC с жестом','.nnsayemote '},
    {'Действие NPC','.nnemote '},{'Крик NPC','.nnyell '}}) do
    selectPreset('NobleNextMasterChatDropdown',mode[1])
    assert(not named.RadiusBox:IsShown() and not named.ColorBox:IsShown())
    assert(not named.RadiusBox.parent:IsShown())
    assert(find('Отправить').points[1][2]==named.ChatBox.parent.parent.parent,'no blank options gap')
    named.ChatBox:SetText('  кивает\nсоседу  ');click('Отправить')
    assert(commands[#commands]==mode[2]..'кивает соседу','current handlers take text, no radius or numeric textemote')
end
target=false;named.ChatBox:SetText('Keep no target');before=#commands;click('Отправить')
assert(#commands==before and named.ChatBox:GetText()=='Keep no target')
selectPreset('NobleNextMasterChatDropdown','Объявление')
assert(named.RadiusBox:IsShown() and named.ColorBox:IsShown())
named.RadiusBox:SetText('30');named.ColorBox:SetText('7');click('Отправить')
assert(aio[#aio][2]=='NPCChatRetranslator' and aio[#aio][3]=='Keep no target' and aio[#aio][4]==5
    and aio[#aio][5]==30 and aio[#aio][6]==7,'AIO announcement needs radius and color, no NPC')
before=#aio;named.ChatBox:SetText('Keep invalid');named.ColorBox:SetText('8');click('Отправить');assert(#aio==before)
named.ColorBox:SetText('1');named.RadiusBox:SetText('91');click('Отправить');assert(#aio==before)
named.RadiusBox:SetText('0');click('Отправить');assert(#aio==before,'ungrouped zero radius must not silently become 30')
grouped=true;click('Отправить');assert(aio[#aio][5]==0,'zero keeps existing group semantics')
before=#aio;selectPreset('NobleNextMasterChatDropdown','Сообщение от NPC');named.ChatBox:SetText('Keep NPC message')
click('Отправить');assert(#aio==before,'NPC message still requires selected NPC');target=true
before=#errors;named.ChatBox:SetText(' ');click('Отправить');assert(#errors==before+1)
print('Master UX: dynamic speech fields, text command contracts, grouped/radius AIO, presets and drafts passed')

click('Убрать оружие');assert(commands[#commands]=='.weapon 0')
click('В руку');assert(commands[#commands]=='.weapon 1')
click('Дальний бой');assert(commands[#commands]=='.weapon 2')
click('Колено');assert(commands[#commands]=='.npcsetstate 8')
click('Сохранить позу и оружие');assert(commands[#commands]=='.npcsave')
