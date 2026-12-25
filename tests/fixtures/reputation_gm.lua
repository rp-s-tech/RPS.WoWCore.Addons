local frames, fields, timers, messages, hooks = {}, {}, {}, {}, {}
local spec, confirmation, target, requestNo, available = nil, nil, nil, 0, true
local function noop() end
local function widget(parent, name)
    local f = { parent=parent, scripts={}, text="", shown=true, enabled=true }
    frames[#frames+1] = f
    if name then fields[name] = f end
    for _, k in ipairs({ "SetAllPoints", "ClearAllPoints", "SetPoint", "SetWidth", "SetHeight", "SetSize",
        "SetJustifyH", "SetJustifyV", "SetWordWrap", "SetTextColor", "SetMaxLetters",
        "ClearFocus", "RegisterEvent", "SetScrollChild", "SetVerticalScroll", "SetAutoFocus", "SetTexture", "SetAlpha",
        "SetCursorPosition", "SetMaxLines", "SetTextInsets", "SetMultiLine" }) do f[k] = noop end
    function f:GetWidth() return 580 end
    function f:GetStringHeight() return 80 end
    function f:CreateFontString() return widget(self) end
    function f:CreateTexture() return widget(self) end
    function f:SetText(s) self.text = s end
    function f:SetDefaultText(s) self.text = s end
    function f:GetText() return self.text end
    function f:SetScript(key, fn) self.scripts[key] = fn end
    function f:HookScript(key, fn) self.scripts[key] = fn end
    function f:SetEnabled(v) self.enabled = v end
    function f:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
    function f:IsShown() return self.shown end
    function f:SetShown(v)
        if self.shown == v then return end
        self.shown = v
        local fn = self.scripts[v and "OnShow" or "OnHide"]
        if fn then fn(self) end
    end
    function f:Hide() self:SetShown(false) end
    function f:Show() self:SetShown(true) end
    function f:SetupMenu(gen) self.generator=gen; self:GenerateMenu() end
    function f:GenerateMenu()
        self.choices = {}
        local options = self.choices
        self.generator(self, { SetMinimumWidth=noop, SetScrollMode=noop,
            CreateRadio=function(_, text, selected, pick) options[text] = pick end })
    end
    return f
end
function CreateFrame(_, name, parent) return widget(parent, name) end
C_Timer = { After=function(seconds, callback) timers[#timers+1]={seconds,callback} end }
date, time = os.date, os.time
function GetServerTime() return 1800000000 end
local shared = {}
assert(loadfile(ROOT.."/Addons/NobleNext/Modules/Reputation/State.lua"))("NobleNext", shared)
local R = {
    DisplayText=shared.Reputation.DisplayText,
    RequestId=function() requestNo=requestNo+1; return "req"..requestNo end,
    TargetGuid=function(unit) assert(unit=="target"); return target end,
    On=function(event, fn) assert(event=="Result" or event=="Invalidate"); hooks[event]=fn end,
    Send=function(method, payload)
        assert(method=="Request")
        if available then messages[#messages+1]=payload end
        return available
    end,
    ErrorText=function(code) return code end,
    RatingName=function(n) return "Ранг "..n end,
}
local ns = {
    Reputation=R,
    RegisterModule=function(s) spec=s end,
    RegisterSlashCommand=noop, ShowModule=noop,
    CreateNGLabel=function(p,s) local x=widget(p); x:SetText(s); return x end,
    CreateNGButton=function(p,s) local x=widget(p); x:SetText(s); return x end,
    CreateNGEditBox=function(p,n) return widget(p,n) end,
    CreateNGSection=function(p) return widget(p) end,
    Confirm={Show=function(opts) confirmation=opts end},
    NNL={
        StateView={}, Theme={ FONT={}, COLORS={ goldRaw={r=1,g=.82,b=0} } },
        Widgets={CreateDropdown=function(p,opts) return widget(p,opts.name) end, SetTooltip=noop},
        Scroll={CreateFrame=function(p) return widget(p) end},
    },
}
function LibStub() return ns.NNL end
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/StateView.lua"))()
NobleNextAPI = ns
local function visible(text)
    for _,f in ipairs(frames) do
        if f:IsVisible() and f.text:find(text,1,true) then return true end
    end
    return false
end
local function click(label)
    for _,f in ipairs(frames) do
        if f.text==label and f:IsVisible() and f.scripts.OnClick and f.enabled then
            return f.scripts.OnClick(f)
        end
    end
    error("No active button "..label)
end
local function put(name,text)
    local f=assert(fields[name],name)
    assert(f.enabled and f:IsVisible(),name)
    f:SetText(text)
    if f.scripts.OnTextChanged then f.scripts.OnTextChanged(f,true) end
end
local function choose(name,item)
    local f=assert(fields[name],name)
    assert(f.enabled and f:IsVisible(),name)
    assert(f.choices[item],item)()
end
local function accept()
    if not confirmation then return click("Подтвердить") end
    local confirm=assert(confirmation)
    confirmation=nil
    confirm.onAccept()
end
local function poll()
    for i=#timers,1,-1 do
        if timers[i][1]==9 then timers[i][2](); return end
    end
    error("poll timer not found")
end
local function last(op) local x=messages[#messages];assert(x and x.op==op,op);return x end
local function reply(req, data)
    data.requestId=req.requestId
    data.op=req.op
    hooks.Result(data)
end
local guid="9007199254740993"
local function case(revision, edit)
    return {ok=true, targetGuid=guid, name="Аделина", revision=revision, catalogRevision=3, canEdit=edit,
        masked=false,maskExpires=0,
        rows={{org="guard",orgName="Стража",role="recruit",roles={{id="recruit",name="Новобранец"},{id="officer",name="Офицер"}},
            title="Патрульная",story="На службе",customTitle="Патрульная",customStory="На службе",
            scope=2,customScope=2,rating=4,game=4,manual=0,member=true,knowledge=1}}}
end
assert(loadfile(ROOT.."/Addons/NobleNextGM/GM/Reputation/Init.lua"))("NobleNextGM",ns)
assert(spec.id=="reputation")
local panel=spec.init(widget())
panel:Show()
assert(#messages==0)
assert(visible("Репутация персонажа") and visible("Введите имя") and not visible("Узнавание"))
click("Из цели")
assert(#messages==0 and visible("Цель не выбрана"))
click("Открыть")
assert(#messages==0 and visible("Введите имя персонажа."))
put("ReputationName","Аллен")
target=guid;click("Из цели")
assert(visible("Загрузка") and not visible("Цель не выбрана"))
reply(last("case"),case(6,true))
assert(not visible("Репутация персонажа") and visible("Узнавание"))
assert(fields.ReputationName.text=="Аделина")
click("Открыть")
assert(last("case").name=="Аделина")
reply(last("case"),case(6,true))
target="17";click("Из цели")
local stale=last("case")
assert(stale.targetGuid=="17")
target=nil;panel.scripts.OnEvent(panel,"PLAYER_TARGET_CHANGED")
assert(visible("Цель изменилась.") and not visible("Узнавание"))
strlower = string.lower
GetRealmName = function() return "NG-Dev" end
GetNormalizedRealmName = function() return "NGDev" end
put("ReputationName","Аделина-NGDev");click("Открыть")
assert(last("case").name=="Аделина" and not last("case").targetGuid)
reply(stale,case(200,true))
assert(not visible("Патрульная"))
local own = case(7,true)
own.ownAccount = true
reply(last("case"),own)
assert(fields.ReputationName.text=="Аделина")
put("ReputationName","Другой")
put("ReputationReason","Проверка имени")
click("Сохранить");assert(not confirmation)
put("ReputationName","Аделина")
put("ReputationReason","")
assert(visible("Патрульная"))
put("ReputationTitle","Капитан")
click("Сохранить");assert(not confirmation)
put("ReputationReason","Решение руководства")
click("Сохранить");accept()
local first=last("standing")
assert(first.title=="Капитан" and first.story=="На службе" and first.targetGuid==guid)
assert(first.revision==7 and first.catalogRevision==3 and first.org=="guard" and first.scope==2)
local n=#messages
reply(first,{ok=false,code="conflict"})
assert(#messages==n+1)
reply(last("case"),case(8,true))
assert(fields.ReputationTitle.text=="Капитан","conflict lost draft")
click("Сохранить");accept()
local retried=last("standing")
assert(retried.requestId~=first.requestId and retried.revision==8)
for _,timer in ipairs(timers) do if timer[1]==15 then timer[2]() end end
click("Повторить")
assert(last("standing").requestId==retried.requestId,"timeout must retry the same operation")
reply(retried,{ok=true,revision=9});reply(last("case"),case(9,true))
assert(fields.ReputationReason.text=="")
click("Состав")
choose("NobleNextRepRole","Офицер")
put("ReputationReason","Назначение")
click("Сохранить");accept()
assert(last("member").role=="officer")
reply(last("member"),{ok=true});reply(last("case"),case(10,true))
click("Знания")
choose("NobleNextRepKnowledge","Узнаёт представителей")
put("ReputationReason","Допуск");click("Сохранить");accept()
assert(last("knowledge").knowledge==2)
reply(last("knowledge"),{ok=true});reply(last("case"),case(11,true))
click("Отношение")
choose("NobleNextRepRating","Ранг 8")
put("ReputationReason","Награда");click("Сохранить");accept()
assert(last("override").rating==8)
reply(last("override"),{ok=true});reply(last("case"),case(12,true))
put("ReputationReason","Событие");click("Понизить");accept()
assert(last("event").delta==-1)
reply(last("event"),{ok=true});reply(last("case"),case(13,true))
click("История")
reply(last("history"),{ok=true,targetGuid=guid,rows={{op="standing",reason="Служебное основание",actor="48",at=1800000000,revision=13,orgName="Стража"}}})
assert(visible("Служебное основание"))
panel:Hide();panel:Show()
assert(not visible("Служебное основание"))
available=false;put("ReputationName","Аделина");click("Открыть")
assert(not visible("Патрульная"))
available=true;click("Открыть");local denied = case(14,false)
denied.ownAccount = true
reply(last("case"),denied)
assert(not fields.ReputationTitle.enabled)
poll();reply(last("case"),case(15,true))
put("ReputationTitle","Начальник")
put("ReputationReason","Переаттестация")
choose("NobleNextRepScope","Все очевидцы")
put("ReputationDays","-1");click("Сохранить")
assert(not visible("Подтвердить"))
put("ReputationDays","2")
poll()
assert(fields.ReputationTitle.enabled, "background refresh interrupted typing")
reply(last("case"),case(15,true))
assert(fields.ReputationTitle.text=="Начальник")
click("Сохранить")
assert(visible("Все очевидцы") and visible("Переаттестация") and visible("Патрульная"))
click("Назад")
assert(fields.ReputationTitle.text=="Начальник")
click("Сохранить");accept()
assert(last("standing").expires==1800000000+2*86400)
reply(last("standing"),{ok=false,code="invalid"})
assert(fields.ReputationTitle.enabled)
click("Сохранить")
poll()
local secret=case(16,true)
secret.rows[1].secret=true
reply(last("case"),secret)
assert(not visible("Подтвердить") and not fields.NobleNextRepScope.choices["Все очевидцы"])
click("Сохранить")
assert(not visible("Подтвердить"),"invalid draft audience")
choose("NobleNextRepScope","Члены организации")
click("Снять статус");accept()
assert(last("revoke").org=="guard")
reply(last("revoke"),{ok=true});reply(last("case"),case(17,true))
click("Состав")
choose("NobleNextRepRole","Офицер")
put("ReputationReason","Перевод")
poll()
local removed=case(17,true)
removed.catalogRevision=4
table.remove(removed.rows[1].roles,2)
reply(last("case"),removed)
assert(not fields.NobleNextRepRole.choices["Офицер"])
click("Сохранить");assert(not visible("Подтвердить"),"removed role became a dismissal")
choose("NobleNextRepRole","Без прямого назначения")
click("Сохранить");accept()
assert(last("member").role=="")
reply(last("member"),{ok=true});reply(last("case"),case(18,true))
click("История")
local rows={}
for i=1,20 do rows[i]={op="event",actor="9",at=1800000000,revision=51-i,reason="Причина "..i} end
reply(last("history"),{ok=true,targetGuid=guid,rows=rows})
click("Ранее")
assert(last("history").before==31)
reply(last("history"),{ok=true,targetGuid=guid,rows={}})
click("Новее")
assert(not last("history").before)
reply(last("history"),{ok=true,targetGuid=guid,rows=rows})
poll()
reply(last("history"),{ok=false,code="forbidden"})
assert(not visible("Причина 1") and not visible("Патрульная"))
click("Открыть");reply(last("case"),case(19,true))
put("ReputationReason","Проверка скрытия")
click("Сохранить");panel:Hide();panel:Show()
assert(not visible("Проверка скрытия") and not visible("Подтвердить"))
put("ReputationName","Аделина")
fields.ReputationName.scripts.OnEnterPressed()
local old=case(20,true)
old.rows[1].manualExpires=1799999999
reply(last("case"),old)
click("Отношение")
choose("NobleNextRepRating","Ранг 6")
put("ReputationReason","Заслуги")
click("Сохранить");accept()
assert(last("override").expires==0,"expired manual deadline reused")
reply(last("override"),{ok=true})
local future=case(21,true)
future.rows[1].knowledgeExpires=1800100000
reply(last("case"),future)
click("Знания")
choose("NobleNextRepKnowledge","Узнаёт представителей")
put("ReputationReason","Допуск на прежний срок")
click("Сохранить");accept()
assert(last("knowledge").expires==1800100000)
reply(last("knowledge"),{ok=false,code="forbidden"})
assert(not visible("Патрульная"))
click("Открыть");reply(last("case"),case(22,true))
panel.scripts.OnEvent(panel,"PLAYER_LEAVING_WORLD")
assert(not visible("Патрульная") and fields.ReputationName.text=="")
local count=#messages
hooks.Invalidate("case")
assert(#messages==count,"a closed case was refreshed")
put("ReputationName","Аделина");click("Открыть");reply(last("case"),case(23,true))
click("Узнавание")
choose("NobleNextRepMask","Скрыть при осмотре")
put("ReputationDays","3")
put("ReputationReason","Прикрытие")
count=#messages
hooks.Invalidate("history");hooks.Invalidate("inspect")
assert(#messages==count,"unrelated views were refreshed")
hooks.Invalidate("case")
assert(#messages==count+1 and last("case").targetGuid==guid)
reply(last("case"),case(24,true))
assert(fields.ReputationReason.text=="Прикрытие" and fields.NobleNextRepMask.value==1)
click("Сохранить")
assert(visible("всех организаций") and visible("Прикрытие"))
accept()
local masking=last("mask")
assert(masking.masked==1 and masking.expires==1800000000+3*86400)
assert(masking.reason=="Прикрытие" and masking.org=="guard" and masking.revision==24)
count=#messages
hooks.Invalidate("case")
assert(#messages==count,"a reload must not displace a pending write")
reply(masking,{ok=false,code="busy"})
assert(last("case")~=masking)
reply(last("case"),case(24,true))
click("Повторить");assert(last("mask").requestId==masking.requestId)
reply(last("mask"),{ok=true})
local hidden=case(25,true)
hidden.masked=true;hidden.maskExpires=masking.expires
reply(last("case"),hidden)
assert(fields.NobleNextRepMask.value==1)
choose("NobleNextRepMask","Разрешить узнавание")
put("ReputationReason","Операция завершена")
click("Сохранить");accept()
assert(last("mask").masked==0 and last("mask").expires==0)
reply(last("mask"),{ok=true});reply(last("case"),case(26,true))
put("ReputationReason","Черновик")
hooks.Invalidate("case")
reply(last("case"),{ok=false,code="unavailable"})
assert(not visible("Черновик") and not visible("Патрульная"))
click("Обновить");reply(last("case"),case(26,true))
assert(fields.ReputationReason.text=="Черновик")
hooks.Invalidate("case")
reply(last("case"),case(26,false))
assert(not visible("Черновик") and not fields.ReputationReason.enabled)
click("История");reply(last("history"),{ok=true,targetGuid=guid,rows=rows})
count=#messages
hooks.Invalidate("case");hooks.Invalidate("history")
assert(#messages==count+1 and last("history").targetGuid==guid)
reply(last("history"),{ok=false,code="forbidden"})
assert(not visible("Причина 1") and not visible("Патрульная"))
panel:Hide()
count=#messages
hooks.Invalidate("case");hooks.Invalidate("history")
assert(#messages==count)
panel:Show()
put("ReputationName","Аделина");click("Открыть");reply(last("case"),case(27,true))
put("ReputationReason","Закрытая запись")
click("Сохранить")
poll()
local previous=last("case")
hooks.Invalidate("case")
local fresh=last("case")
assert(previous.requestId~=fresh.requestId)
local replaced=case(27,true)
replaced.rows[1].org="army"
replaced.rows[1].orgName="Армия"
replaced.rows[1].title="Солдат"
replaced.rows[1].customTitle="Солдат"
reply(fresh,replaced)
reply(previous,case(27,true))
assert(visible("Армия") and not visible("Патрульная"))
assert(not visible("Закрытая запись") and not visible("Подтвердить"))
assert(fields.ReputationReason.text=="")

poll()
local full=case(28,true)
for i=2,1024 do
    full.rows[i]={org="o"..i,orgName="Группа "..i,roles={{id="r"..i,name="Роль "..i}}}
end
full.rows[2].parent="guard"
full.rows[2].orgName="Силы Альянса · воинские звания"
reply(last("case"),full)
click("Выбрать  /  Стража  >")
click("Ветви (1) >")
assert(visible("Силы Альянса / воинские звания") and not visible("Группа 3"))
click("К разделам")
put("ReputationSearch","1024")
poll()
reply(last("case"),full)
assert(visible("Группа 1024"))
click("Группа 1024")
click("Состав")
choose("NobleNextRepRole","Роль 1024")
put("ReputationReason","Назначение")
click("Сохранить");accept()
assert(last("member").org=="o1024" and last("member").role=="r1024")
