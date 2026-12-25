local frames, named, buttons, commands, errors, aio = {}, {}, {}, {}, {}, {}
local noop = function() end
local function object(kind, name, parent)
    local f = { kind=kind, name=name, parent=parent, text='', scripts={}, points={}, width=400, height=500, shown=true, enabled=true }
    for _, method in ipairs({'SetAllPoints','SetJustifyH','SetJustifyV','SetTextColor','SetWordWrap','SetBackdrop','SetBackdropColor',
        'SetBackdropBorderColor','SetTexture','SetTexCoord','SetVertexColor','SetAtlas','UpdateScrollChildRect','SetVerticalScroll',
        'SetNumeric','ClearFocus','SetColorTexture','SetFrameStrata','EnableMouse','SetMovable','RegisterForDrag','SetShadowColor','SetShadowOffset'}) do f[method]=noop end
    function f:SetPoint(...) self.points[#self.points+1]={...} end
    function f:ClearAllPoints() self.points={} end
    function f:SetSize(w,h) self.width=w;self.height=h end
    function f:SetWidth(w) self.width=w end
    function f:SetHeight(h) self.height=h end
    function f:GetWidth() return self.width end
    function f:GetHeight() return self.height end
    function f:SetText(text) self.text=text; if self.scripts.OnTextChanged then self.scripts.OnTextChanged(self) end end
    function f:GetText() return self.text end
    function f:GetStringHeight() return 72 end
    function f:SetEnabled(value) self.enabled=value end
    function f:SetEnabledEx(value,reason) self.enabled=value;self.reason=reason end
    function f:SetScript(event,fn) self.scripts[event]=fn end
    function f:HookScript(event,fn) local old=self.scripts[event];self.scripts[event]=function(...) if old then old(...) end;fn(...) end end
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
local allow=true
local now,target,targetPlayer=10,true,false
GetTime=function() return now end
UnitExists=function() return target end
UnitIsPlayer=function() return targetPlayer end
local systemFilter,filterCount
ChatFrameUtil={AddMessageEventFilter=function(event,callback)
    assert(event=='CHAT_MSG_SYSTEM');systemFilter=callback;filterCount=(filterCount or 0)+1
end}
local ns={COLORS={goldRaw={r=1,g=.8,b=0}},modules={},modulesByTitle={},RegisterSlashCommand=noop,ShowModule=noop}
ns.RunGmCommand=function(cmd) if not allow then return false end;commands[#commands+1]=cmd;return true end
ns.PrintError=function(text) errors[#errors+1]=text end
ns.AIOHandle=function(...) aio[#aio+1]={...};return true end
-- Mirror NobleNext_Core: modules are stored by stable id, titles are aliases in
-- modulesByTitle. A title-keyed shortcut here would hide the production bug.
local MODULE_IDS={["RP Фазы"]="phase",["Армия"]="army",["Спутник"]="pet",
    ["Точки маршрута"]="Точки_маршрута",["Мастер"]="master",
    ["Бой 3d6"]="Бой_3d6",["Предметы RP"]="Предметы_rp",["Команды"]="commands"}
ns.RegisterModule=function(nameOrSpec,init)
    local title,id
    if type(nameOrSpec)=="table" then
        id,title=nameOrSpec.id,nameOrSpec.title or nameOrSpec.id
    else
        title=nameOrSpec
        id=MODULE_IDS[title] or tostring(title):gsub("%s+","_"):lower()
    end
    local module={id=id,title=title,init=init}
    ns.modules[id]=module
    ns.modulesByTitle[title]=id
    if type(nameOrSpec)=="string" then ns.modulesByTitle[nameOrSpec]=id end
    return module
end
local function module(title)
    local id=assert(ns.modulesByTitle[title],"module is not registered: "..title)
    return assert(ns.modules[id],"module storage must be keyed by id: "..title)
end
ns.NNL={Widgets={},Scroll={CreateFrame=function(parent) return object('ScrollFrame',nil,parent) end}}
ns.NNL.Widgets.SetTooltip=function(button,title,body) button.tooltip={title,body} end
ns.NNL.Widgets.CreateButton=function(parent,options)
    local f=object('Button',nil,parent);f.text=options.text;f.options=options;f.scripts.OnClick=options.onClick
    buttons[#buttons+1]=f;return f
end
ns.NNL.Widgets.CreateDropdown=function(parent,options)
    local f=object('DropdownButton',options.name,parent);f:SetWidth(options.width)
    function f:GenerateMenu()
        self.entries={}
        local root={CreateTitle=noop}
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
            assert(#commands==beforeCommands and #aio==beforeAio,'selecting a preset must not send a command')
            return
        end
    end
    error('missing preset '..text)
end
local function selectedPreset(name,text)
    local dropdown=assert(named[name]);dropdown:GenerateMenu()
    for _,entry in ipairs(dropdown.entries) do
        if entry.text==text then return entry.isSelected(entry.data) end
    end
end
load('GM/Army/Init.lua')
assert(ns.modules.army and ns.modulesByTitle['Армия']=='army' and ns.modules['Армия']==nil,
    'modules are keyed by id, never by title')
local army=module('Армия');army.frame=army.init(UIParent)
NobleNextArmy.NPCTable={{guid=1,entry=2}}
army.frame.UpdateCounter(1)
for _,preset in ipairs({{'Сидеть',13},{'Мёртв',65},{'Спать',12},{'Сброс',0}}) do
    selectPreset('NobleNextArmyEmoteDropdown',preset[1]);assert(named.EmoteBox:GetText()==tostring(preset[2]))
    click('Применить','Постоянная анимация группы')
    assert(aio[#aio][2]=='SetEmoteToNPC' and aio[#aio][4]==preset[2],'Army must use EmoteState, not StandState')
end
local beforeRefresh=#aio;named.NobleNextArmyEmoteDropdown:GenerateMenu();assert(#aio==beforeRefresh)
named.EmoteBox:SetText('378');click('Применить','Постоянная анимация группы');assert(aio[#aio][4]==378,'manual IDs remain supported')
local before=#aio
named.EmoteBox:SetText('1.5');click('Применить');assert(#aio==before)
click('Убрать из мира');assert(#aio==before and confirm)
confirm.onAccept();assert(aio[#aio][2]=='CallTableToDel' and aio[#aio][3][1].guid==1)
assert(army.frame.counter:GetText()=='Выделено NPC: 1','do not report success before server acknowledgement')
NobleNextArmy.OnUnselectAll();assert(army.frame.counter:GetText()=='Выделено NPC: 0')

load('GM/Pet/Init.lua')
local pet=module('Спутник');pet.frame=pet.init(UIParent)
local petHost=pet.frame
local petSection=named.PetEmoteBox.parent
assert(petSection.height>=106+72+14,'hint gets measured space and a bottom margin')
local petBody=petSection.parent
assert(petBody.parent.scrollChild==petBody,'small windows must scroll the expanded form')
petBody.parent.scripts.OnSizeChanged(petBody.parent,560);assert(petBody.width==560)
for _,preset in ipairs({{'Говорить',1,false},{'Поклон',2,false},{'Салют',66,false},{'Атака без оружия',35,false},
    {'Разговор',378,true},{'Танец',10,true},{'Работа',173,true},{'Сброс',0,true}}) do
    selectPreset('NobleNextPetEmoteDropdown',preset[1])
    assert(named.PetEmoteBox:GetText()==tostring(preset[2]))
    assert(selectedPreset('NobleNextPetEmoteModeDropdown',preset[3] and 'Постоянно' or 'Однократно'))
    click('Применить','Анимация');assert(commands[#commands]=='.pet play '..preset[2]..(preset[3] and ' 1' or ''))
end
for _,preset in ipairs({{'Стоять',0},{'Сидеть',1},{'Спать',3},{'Мёртв',7}}) do
    selectPreset('NobleNextPetPoseDropdown',preset[1]);click('Применить позу');assert(commands[#commands]=='.pet pos '..preset[2])
end
selectPreset('NobleNextPetEmoteModeDropdown','Однократно');named.PetEmoteBox:SetText('33')
click('Применить','Анимация');assert(commands[#commands]=='.pet play 33','manual IDs retain selected family')
assert(not selectedPreset('NobleNextPetEmoteDropdown','Говорить'),'manual input must clear stale preset selection')
before=#commands;named.NobleNextPetEmoteDropdown:GenerateMenu();named.NobleNextPetEmoteModeDropdown:GenerateMenu();assert(#commands==before)
allow=false;click('Применить','Анимация');assert(#commands==before and named.PetEmoteBox:GetText()=='33','send rejection preserves the draft ID');allow=true
named.PetDistBox:SetText('2,5');click('Следовать');assert(commands[#commands]=='.pet follow 2.5')
before=#commands;named.PetDistBox:SetText('-1');click('Следовать');assert(#commands==before)
named.PetDistBox:SetText('bad');click('Следовать');assert(#commands==before)
named.PetEmoteBox:SetText('1.5');click('Применить','Анимация');assert(#commands==before)
named.PetTextBox:SetText('  Привет!  ');click('Сказать');assert(commands[#commands]=='.pet say Привет!' and named.PetTextBox:GetText()=='')
allow=false;named.PetTextBox:SetText('Сохранить при ошибке');click('Сказать');assert(named.PetTextBox:GetText()=='Сохранить при ошибке');allow=true
before=#commands;target=false;click('Стоять','Речь и движение');assert(#commands==before and errors[#errors]:find('спутника',1,true))
target=true;targetPlayer=true;click('Ко мне');assert(#commands==before);targetPlayer=false
-- The generic server-help pair is translated only for this panel's pending command.
local detail="If this is a custom command, use 'trinity_string' to define help."
local stay="There is no detailed usage information associated with 'pet stay'."
local tele="There is no detailed usage information associated with 'pet tele'."
local function system(message,line)
    return systemFilter(nil, 'CHAT_MSG_SYSTEM', message, '', '', '', '', '', '', '', '', '', line)
end
assert(system(detail,20)==false,'unrelated trinity_string stays visible without pending command')
click('Стоять','Речь и движение');assert(filterCount==1)
assert(system(tele,20)==false,'other subcommand cannot match pending stay')
assert(system(detail,21)==false,'detail alone is never hidden')
local hidden,text=system(stay,30);assert(hidden==false and text:find('спутник призван',1,true))
local again,againText=system(stay,30);assert(again==false and againText==text,'all chat windows get the same translation')
assert(system(detail,31)==true,'only following correlated help detail is hidden')
assert(system(detail,32)==false,'non-adjacent system line is unrelated')
click('Стоять','Речь и движение');system(stay,40)
assert(system('Другое системное сообщение',41)==false)
assert(system(detail,42)==false,'intervening message breaks correlation')
click('Ко мне');now=now+3
hidden,text=system(tele,50);assert(hidden==false and text==nil,'expired command cannot translate later messages')
assert(system(detail,51)==false)
click('Ко мне');system(tele,60);now=now+0.6;assert(system(detail,61)==false,'helper correlation window is short')
click('Ко мне');allow=false;click('Ко мне');allow=true
hidden,text=system(tele,70);assert(hidden==false and text==nil,'failed local send must not arm the filter')
click('Ко мне');hidden,text=system("|cffff0000"..tele.."|r",80);assert(hidden==false and text)
assert(system(detail,81)==true,'color codes do not break exact command correlation')
assert(system('Спутник заблокирован.',82)==false,'specific server rejection stays visible')

local createArgs
ns.Phases={State={list={},details={},caps={can_create='1'},current={phase='0'}},On=noop,
    Create=function(...) createArgs={...} end, Sync=function(callback) callback(true,{}) end,
    Get=function(id,callback) callback(true,{}) end}
load('GM/Phase/Panel.lua');local phase=ns.PhasePanel.Init(UIParent)
assert(find('Слои').tooltip[2]:find('.help rps phase layer',1,true))
phase.scripts.OnShow()
assert(not find('Настройки').enabled and not find('Права').enabled and not find('Войти').enabled)
for _,name in ipairs({'PhaseCreateName','PhaseCreateMap','PhaseCreateDesc'}) do
    assert(named[name].points[1][1]=='TOPLEFT' and named[name].points[1][4]==80,'shared form alignment')
end
named.PhaseCreateName:SetText('Сценарий');named.PhaseCreateMap:SetText('bad');click('Создать');assert(not createArgs)
named.PhaseCreateMap:SetText('0');named.PhaseCreateDesc:SetText('Описание');click('Создать')
assert(createArgs[1]=='Сценарий' and createArgs[3]=='map' and createArgs[4]=='0','map zero is valid')
createArgs=nil;named.PhaseCreateMap:SetText('');click('Создать');assert(createArgs[3]=='global' and createArgs[4]==nil)
createArgs=nil;named.PhaseCreateName:SetText(string.rep('я',49));click('Создать');assert(not createArgs,'server limit is bytes, not characters')
ns.Phases.State.details['42']={info={name='Сценарий',public='1',enabled='1',role='viewer',can_enter='1',can_goto='0'},members={}}
ns.PhasePanel.OpenPhase('42');assert(find('Войти').enabled and not find('Телепорт').enabled)
print('DM UX: silent dropdown selection, command families, validation, permissions and form layout passed')
