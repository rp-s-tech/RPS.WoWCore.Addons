-- Reuse the phase panel frame model and the real entry button.
local sent, timers, handlers, hooks = {}, {}, {}, {}
local player, target, targetIsPlayer = "Аллен", "Башня", false
UnitName=function(unit) if unit=="player" then return player end return target end
UnitExists=function() return target~=nil end
UnitIsPlayer=function() return targetIsPlayer end
UnitGUID=function(unit) if unit=="player" then return "Player-1-FF" end return target end
ns.Access={Allows=function(level) return level==1 end}
ns.RegisterAddonPrefix=function(key,fn) handlers[key]=fn end
ns.RegisterSlashCommand=function(key,fn) handlers[key]=fn end
ns.Subscribe=function(key,_,fn) hooks[key]=fn end
ns.Emit=function(key,...) hooks[key]={...} end
ns.RegisterQuickAction=function(spec) hooks.quick=spec.onClick end
ns.PrintError=function(msg) hooks.error=msg end
assert(loadfile(ROOT..'/Addons/NobleNextLib/Core/Util.lua'))()
ns.Util.IsSelfSender=function(name) return name==player end
local mini
local createButton=ns.CreateNGButton
ns.CreateNGButton=function(...)
    local b=createButton(...)
    function b:SetActiveState(enabled) self.active=enabled end
    function b:RegisterForClicks(...) self.clicks={...} end
    return b
end
lib.Window={CreateMini=function(opts)
    mini=node('Frame',opts.name,UIParent); mini.frame=mini
    mini:SetSize(opts.width-10,opts.height-36)
    function mini:GetContent() return self end
    function mini:SetMinimized() end
    function mini:RegisterEvent() end
    return mini
end}
C_Timer={After=function(t,fn) timers[#timers+1]={t,fn} end}
C_ChatInfo={SendAddonMessage=function(key,msg,channel,to)
    assert(key=='TrinityCore' and channel=='WHISPER' and to==player and #msg<=255)
    assert(msg:match('^i~...rps phase layer '))
    sent[#sent+1]=msg;return 0
end}
local function command() return sent[#sent]:sub(6) end
local function packet(op,body,echo,sender)
    handlers.TrinityCore('TrinityCore',op..(echo or sent[#sent]:sub(2,5))..(body or ''),'WHISPER',sender or player)
end
local function reply(body,op)
    packet('a');if body then packet('m',body) end;packet(op or 'o')
end
local function nextTimer()
    table.sort(timers,function(a,b) return a[1]<b[1] end)
    assert(table.remove(timers,1))[2]()
end
local function button(text)
    for _,b in ipairs(buttons) do
        if b.text==text and b.parent==mini then return b end
    end
    error('missing layer button '..text)
end
local function press(text)
    local b=button(text);assert(b.enabled,'disabled '..text);b.scripts.OnClick(b)
end
local function hasText(text)
    for _,f in ipairs(frames) do
        if f.parent==mini and f:IsVisible() and f.text:find(text,1,true) then return true end
    end
end
assert(loadfile(ROOT..'/Addons/NobleNextDM/GM/Phase/Layers.lua'))('NobleNextDM',ns)
click('Слои')
assert(button('Проверить')._nnTooltipBody:find('3100',1,true))
assert(button('Игрок')._nnTooltipBody:find('3101',1,true))
assert(button('Объект')._nnTooltipBody:find('3102',1,true))
assert(button('32')._nnTooltipBody:find('ПКМ',1,true))
assert(command()=='rps phase layer player self info')
local old=sent[1]:sub(2,5)
packet('a',nil,old,'Подмена');packet('m','L1 player 0:17:1 1');packet('o')
assert(not button('Применить').enabled)
reply(NATIVE[1] or 'L1 player 0:17:1 1')
assert(hasText('Сейчас: 1') and hasText('Общий мир'))
press('2');assert(hasText('Будет: 1+2'))
press('1');press('Применить')
assert(command()=='rps phase layer player self set 2 0:17:1')
local count=#sent
button('Применить').scripts.OnClick()
assert(#sent==count and not button('Применить').enabled)
reply();assert(hasText('Сейчас: 1'))
nextTimer();assert(command()=='rps phase layer player self info')
reply('L1 player 0:17:1 1')
nextTimer();reply('L1 player 0:17:2 2')
assert(hasText('Сейчас: 2') and not button('Применить').enabled)
press('2');assert(not button('Применить').enabled)
press('Слой 1');press('32');assert(hasText('Будет: 1+32'))
press('Цель');assert(command()=='rps phase layer creature target info')
local guid='18446744073709551615'
reply(NATIVE[2] or 'L1 creature 0:'..guid..':4 3')
assert(named.PhaseLayerSubject:GetText()==guid)
target=nil
press('Слой 1');press('Применить')
assert(command()=='rps phase layer creature '..guid..' set 1 0:'..guid..':4')
reply('Слои изменились. Обновите данные.','f')
assert(hasText('Слои изменились') and not button('Применить').enabled)
press('Проверить');reply('L1 creature 0:'..guid..':1 1')
press('3');named.PhaseLayerSubject:SetText('17')
assert(not button('Применить').enabled)
press('Проверить');reply('L1 creature 0:18:2 2')
assert(not button('2').enabled)
ns.PhaseLayers.Open('gameobject',guid)
assert(command()=='rps phase layer gameobject '..guid..' info')
packet('a',nil,old);packet('m','L1 player 0:17:1 1',old);packet('o',nil,old)
assert(not button('1').enabled)
reply(NATIVE[3] or 'L1 gameobject 0:'..guid..':2147483648 32')
assert(hasText('Сейчас: 32'))
assert(hooks.RP_LAYERS_READ[1]=='gameobject' and hooks.RP_LAYERS_READ[2]==guid and hooks.RP_LAYERS_READ[4]=='32')
button('2').scripts.OnClick(button('2'),'RightButton')
assert(button('2').active and not button('32').active and hasText('Будет: 2'))
press('Отменить выбор');assert(button('32').active and not button('2').active)
local history=named.NobleNextLayerRecent
assert(#history.items==2 and history.items[2].data.kind=='creature')
choose(history,history.items[2].data)
assert(command()=='rps phase layer creature '..guid..' info' and not button('Применить').enabled)
reply('L1 creature 0:'..guid..':3 1+2')
assert(hasText('Сейчас: 1+2'))
local previous=#sent
events.context({phase='7'},{phase='0'})
assert(not history.enabled and #history.items==0)
assert(not button('1').enabled and #sent==previous)
target,targetIsPlayer="Друг",true
press('Цель');assert(command()=='rps phase layer player Друг info')
reply('L1 player 7:111:3 1+2')
press('2');press('Применить')
assert(command()=='rps phase layer player Друг set 1 7:111:3')
local writes=#sent
for _,timer in ipairs(timers) do timer[2]() end
assert(#sent==writes and not button('Применить').enabled)
named.PhaseLayerSubject:SetText('Имя set 2');press('Проверить');assert(#sent==writes)
ns.PhaseLayers.Open('player','Друг')
reply('Нет прав на управление слоями.','f');assert(hasText('Нет прав') and not button('1').enabled)
press('Проверить');reply('L1 player 7:111:3 1+2 view')
assert(hasText('Сейчас: 1+2') and hasText('Только просмотр') and hasText('3101'))
assert(not button('1').enabled and not button('Применить').enabled)
for _,b in ipairs(buttons) do
    if b.parent==mini then assert(b:GetLeft()>=mini:GetLeft() and b:GetRight()<=mini:GetRight() and b:GetBottom()>=mini:GetBottom(),b.text) end
end
ns.Access.Allows=function() return false end;hooks.ACCESS_CHANGED()
assert(not mini:IsShown())
