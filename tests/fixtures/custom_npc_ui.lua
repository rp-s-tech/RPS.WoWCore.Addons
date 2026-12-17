local frames, calls, timers, modules = {}, {}, {}, {}
local noop = function() end
local function object(kind, name, parent)
    local f = {kind=kind, name=name, parent=parent, scripts={}, text="", points={}}
    frames[#frames+1]=f
    if name then _G[name]=f end
    function f:SetSize(w,h) self.width=w;self.height=h end
    function f:SetWidth(w) self.width=w end
    function f:SetHeight(h) self.height=h end
    function f:GetWidth() return self.width or 620 end
    function f:GetHeight() return self.height or 400 end
    function f:SetPoint(...) self.points[#self.points+1]={...} end
    function f:ClearAllPoints() self.points={} end
    function f:SetAllPoints(other) self.fill=other end
    function f:SetText(text) self.text=text end
    function f:GetText() return self.text end
    function f:SetShown(value) self.shown=value end
    function f:Show() self.shown=true end
    function f:Hide() self.shown=false end
    function f:IsShown() return self.shown~=false end
    function f:SetEnabled(value) self.enabled=value end
    function f:SetDefaultText(value) self.defaultText=value end
    function f:SetupMenu(generator) self.generator=generator;self:GenerateMenu() end
    function f:GenerateMenu()
        self.items={}
        local owner=self
        self.generator(self,{
            SetMinimumWidth=function(_,width) owner.menuWidth=width end,
            SetScrollMode=function(_,height) owner.menuHeight=height end,
            CreateRadio=function(_,text,selected,callback)
                local item={text=text,selected=selected,callback=callback}
                function item:SetEnabled(value) self.enabled=value end
                function item:SetTooltip(value) self.tooltip=value end
                owner.items[#owner.items+1]=item;return item
            end,
        })
    end
    f.SetEnabledEx=f.SetEnabled
    function f:SetScript(event,callback) self.scripts[event]=callback end
    function f:HookScript(event,callback)
        local old=self.scripts[event]
        self.scripts[event]=function(...) if old then old(...) end;callback(...) end
    end
    function f:CreateFontString() return object("FontString",nil,self) end
    function f:SetFontString(fs) self.fontString=fs end
    function f:GetFontString() return self.fontString end
    function f:EnableMouse(enabled) self.mouseEnabled=enabled end
    function f:RegisterForClicks(...) self.clickEvents={...} end
    function f:CreateTexture() return object("Texture",nil,self) end
    function f:SetColorTexture(...) self.color={...} end
    function f:SetFont(path,size) self.fontSize=size end
    function f:SetWordWrap(value) self.wrap=value end
    function f:SetScrollChild(child) self.child=child end
    f.SetTextColor=noop;f.SetJustifyH=noop;f.SetBackdropBorderColor=noop;f.RegisterEvent=noop;f.UnregisterEvent=noop
    return f
end
CreateFrame=object
C_Timer={After=function(delay,callback) timers[#timers+1]={delay,callback} end}
local function button(parent,text,w,h)
    local b=object("Button",nil,parent);b:SetText(text);b:SetSize(w,h);return b
end
local ns={COLORS={goldRaw={r=1,g=.8,b=0}},VirtualList={}}
ns.CreateNGButton=button
ns.CreateNGTab=function(parent,text,key,callback)
    local b=button(parent,text,90,24);b:SetScript("OnClick",callback);return b
end
ns.SetNGTabSelected=function(b,selected) b.selected=selected end
ns.CreateNGSection=function(parent,text,w,h)
    local f=object("Frame",nil,parent);f:SetText(text);f:SetSize(w,h);return f
end
ns.CreateNGLabel=function(parent,text) local f=object("FontString",nil,parent);f:SetText(text);return f end
ns.CreateNGEditBox=function(parent,name,w,h) local f=object("EditBox",name,parent);f:SetSize(w,h);return f end
ns.AIOHandle=function(...) calls[#calls+1]={...};return true end
ns.RunGmCommand=function(command) calls[#calls+1]={"command",command};return true end
ns.PrintError=noop
ns.Confirm={Show=function(options) ns.pendingConfirm=options end}
ns.RegisterModule=function(key,callback) modules[key]=callback end
local lib={Widgets={},Tabs={},Theme={FONT={small="GameFontNormalSmall"},Apply=noop},Runtime={Util={SafeString=function(v) return tostring(v or "") end}},Scroll={CreateFrame=function(parent) return object("ScrollFrame",nil,parent) end}}
LibStub=function() return lib end
assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/Util.lua"))()
ns.Util=lib.Runtime.Util
lib.Layout={}
assert(loadfile(ROOT.."/Addons/NobleNextLib/Layout/Layout.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/Button.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/Section.lua"))()

assert(loadfile(ROOT.."/Addons/NobleNextLib/Navigation/Tabs.lua"))()
ns.CreateNGTab=lib.Tabs.Create
ns.SetNGTabSelected=lib.Tabs.SetSelected
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/Dropdown.lua"))()
ns.VirtualList.Create=function(parent,opts)
    local list={parent=parent,opts=opts,rows={}}
    function list:Refresh()
        self.rendered={}
        for _,row in ipairs(self.rows) do
            local b=object("Button",nil,parent)
            opts.renderRow(b,row);self.rendered[#self.rendered+1]=b
        end
    end
    function list:SetRows(rows) self.resets=(self.resets or 0)+1;self.rows=rows;self:Refresh() end
    return list
end
UIDropDownMenu_SetWidth=noop
UIDropDownMenu_Initialize=function(frame,callback) frame.initialize=callback end
UIDropDownMenu_CreateInfo=function() return {} end
UIDropDownMenu_AddButton=noop
UIDropDownMenu_SetSelectedValue=function(frame,value) frame.value=value end
UIDropDownMenu_SetText=function(frame,text) frame.text=text end
assert(loadfile(ROOT.."/Addons/NobleNextGM/GM/CustomNPC/Init.lua"))("NobleNextGM",ns)
local f=modules["Custom NPC"](object("Frame"))
local bridge=NobleNextCustomNpc
local handlers
AIO={AddAddon=function() return false end,AddHandlers=function(_,value) handlers=value;return value end}
assert(loadfile(ROOT.."/NobleNextLua/GM/CustomNPC/NNCustomNpcClient.lua"))()
local function find(text)
    for _,frame in ipairs(frames) do
        if frame.kind=="Button" and frame.text==text then return frame end
    end
    error("button missing: "..text)
end
local function click(text)
    local b=find(text)
    if b.enabled~=false then b.scripts.OnClick(b) end
end
local function detail(key,variation,count,canEdit)
    bridge.OnNpcDetail({key=key,name="Страж",entry=900001,variation=variation,models=count or 1,
        displayId=100+variation,scale=1,isOutfit=true,race=1,gender=0,canEdit=canEdit~=false})
end
local function choose(key,count,canEdit)
    local row={key=key,name="Страж",entry=900001,models=count or 1}
    bridge.OnNpcList({row},{offset=0,hasMore=false,canIncludeAll=false})
    f.NpcList.opts.onClick(row)
    detail(key,1,count,canEdit)
    local models={}
    for i=1,count or 1 do models[i]={variation=i,displayId=100+i,scale=1,isOutfit=true} end
    bridge.OnModelList({key=key,models=models})
    return models
end
local function last() return calls[#calls] end
local function lastCall(method)
    for index=#calls,1,-1 do if calls[index][2]==method then return calls[index] end end
    error("call missing: "..method)
end
local function fireWorldCooldown()
    -- Native world actions use a short anti-double-click fence instead of a
    -- structured AIO EditorResult wait.
    for index=#timers,1,-1 do
        if timers[index][1]==1.5 then timers[index][2]();return end
    end
    error("world action cooldown missing")
end
local function sendFaceOptions(options)
    local request=lastCall("GetFaceOptions")
    handlers.FaceOptions(nil,{key=request[3],variation=request[4],requestId=request[5],supportsChoiceIds=true,isOutfit=true,options=options})
end
local function sendFaceChoices(rows, request, total, hasMore)
    request=request or lastCall("GetFaceChoicesById")
    handlers.FaceChoices(nil,{key=request[3],optionId=request[4],variation=request[5],offset=request[6],requestId=request[8],
        currentChoiceId=9001,optionAvailable=true,total=total or #rows,hasMore=hasMore or false,choices=rows})
end
local function pickFaceOption(row)
    for _,item in ipairs(f.FaceOptionDropdown.items) do
        if item.text:find("ID "..tostring(row.optionId),1,true) then item.callback();return end
    end
    error("Face option missing")
end
local cases={}
function cases.copy()
    click("Скопировать образ");assert(#calls==0,"no selection must not mutate")
    local models=choose("owner_guard")
    assert(last()[2]=="GetModelList", "single appearance must request model list")
    assert(#f.ModelList.rows==1 and not f.ModelEmpty:IsShown())
    assert(f.ModelList.rendered[1].fs.wrap==false and f.ModelList.rendered[1].sub.wrap==false)
    click("Скопировать образ")
    assert(last()[2]=="CopyModel" and last()[3]=="owner_guard" and last()[4]==1)
    local n=#calls;click("Скопировать образ");assert(#calls==n,"pending request must disable duplicate send")
    models[2]={variation=2,displayId=101,scale=1,isOutfit=true}
    handlers.ModelChanged(nil,{key="owner_guard",variation=2,models=models,operation="copy",requestId=lastCall("CopyModel")[5]})
    assert(f.VariationDropdown.value==2 and find("Скопировать образ").enabled==false)
    detail("owner_guard",2,2)
    click("От цели")
    assert(last()[2]=="AddModel" and last()[3]=="owner_guard" and last()[4]=="target" and last()[5]==2)
end
function cases.stale()
    local models=choose("guard",2)
    local resets=f.ModelList.resets
    f.ModelList.opts.onClick(models[2])
    assert(last()[2]=="GetNpcDetail" and last()[4]==2)
    detail("guard",1,2)
    assert(f.VariationDropdown.value==2 and find("Скопировать образ").enabled==false)
    detail("guard",2,2)
    assert(f.ModelList.resets==resets,"selecting an appearance must preserve the list scroll position")
    bridge.OnFaceOptions({key="guard",variation=1,isOutfit=true,options={{index=7,name="stale"}}})
    assert(#f.FaceOptionDropdown.items==0,"old appearance must not hydrate face options")
    f.NpcList.opts.onClick({key="other",name="Другой",models=1})
    detail("guard",2,2)
    assert(f.ContextText.text:find("Другой",1,true),"old NPC must not replace context")
end
function cases.catalog()
    f.scripts.OnShow(f)
    assert(calls[1][2]=="GetNpcList" and calls[1][4]==0 and calls[1][5]==50)
    bridge.OnNpcList({{key="a",name="Alpha",models=1}},{offset=0,hasMore=true,canIncludeAll=true})
    assert(f.AllNpcButton:IsShown() and f.NextPage.enabled==true)
    local n=#calls
    f.SearchBox:SetText("missing");f.SearchBox.scripts.OnTextChanged(f.SearchBox)
    assert(#calls==n and f.CatalogEmpty:IsShown(),"search must not reselect or refetch an NPC")
    click("Далее");assert(last()[2]=="GetNpcList" and last()[4]==50)
    bridge.OnNpcList({{key="late",name="Late"}},{offset=0,hasMore=true})
    assert(f.NpcList.rows[1]==nil,"stale page must not replace search")
    bridge.OnNpcList({{key="b",name="Beta"}},{offset=50,hasMore=false,canIncludeAll=false})
    assert(f.PreviousPage.enabled==true and f.NextPage.enabled==false and not f.AllNpcButton:IsShown())
    click("Назад");assert(last()[4]==0)
end
function cases.creation()
    CustomNpc_DisplayName:SetText("Страж")
    f.CreateBtn.scripts.OnClick(f.CreateBtn)
    assert(last()[2]=="CloneSelf" and last()[3]=="Страж")
    local n=#calls;f.CreateBtn.scripts.OnClick(f.CreateBtn);assert(#calls==n)
    detail("old_guard",1)
    assert(find("Скопировать образ").enabled==false, "late detail must not select the previous NPC during creation")
    bridge.OnStatus(false,"Ошибка старого запроса.")
    assert(f.CreateBtn.enabled==false,"unscoped error must not unlock a pending NPC creation")
    bridge.OnNpcList({{key="old_guard",name="Страж",models=1}},{offset=0})
    assert(not f.ContextText.text:find("old_guard",1,true))
    handlers.NpcCreated(nil,{key="new_guard",name="Страж",entry=900002,variation=1})
    detail("new_guard",1)
    click("Скопировать образ")
    assert(last()[3]=="new_guard","created key must come from server, not duplicate display name")
end
function cases.external_remove()
    local models=choose("guard",3,true)
    f.ModelList.opts.onClick(models[3]);detail("guard",3,3)
    models[3]=nil
    handlers.ModelList(nil,{key="guard",models=models})
    assert(last()[2]=="GetNpcDetail" and last()[4]==2,"external removal must request a remaining model")
    assert(f.VariationDropdown.value==2 and find("Надеть броню").enabled==false)
    detail("guard",2,2)
    assert(find("Надеть броню").enabled==true)
end
function cases.failure()
    choose("readonly",1,false)
    local n=#calls;click("Скопировать образ");assert(#calls==n)
    for _,name in ipairs({"Надеть броню","Гильдия из себя","Временный спавн"}) do
        local b=find(name)
        assert(b.enabled==false,"read-only controls must be visibly disabled")
        b.scripts.OnClick(b)
    end
    assert(#calls==n,"mutation callbacks must also reject read-only selection")
    choose("editable",1,true)
    click("Пустой образ");assert(last()[2]=="AddModel" and last()[4]=="blank")
    bridge.OnStatus(false,"Ошибка другого запроса.")
    assert(find("Скопировать образ").enabled==false,"unscoped error must not unlock a pending mutation")
    handlers.ModelChangeFailed(nil,{key="other",operation="blank",requestId=lastCall("AddModel")[6],message="Не удалось создать образ."})
    assert(find("Скопировать образ").enabled==false,"failure for another NPC must not unlock this mutation")
    handlers.ModelChangeFailed(nil,{key="editable",operation="blank",requestId=lastCall("AddModel")[6],message="Не удалось создать образ."})
    assert(find("Скопировать образ").enabled==true)
    assert(f.VariationDropdown.value==1 and #f.ModelList.rows==1,"failure must preserve confirmed model")
    assert(f.StatusText.text:find("Не удалось",1,true))
end
function cases.remove()
    local models=choose("guard",3,true)
    f.ModelList.opts.onClick(models[3]);detail("guard",3,3)
    click("Удалить образ")
    assert(ns.pendingConfirm and last()[2]~="RemoveModel","deletion requires confirmation")
    ns.pendingConfirm.onAccept()
    assert(last()[2]=="RemoveModel" and last()[3]=="guard" and last()[4]==3)
    assert(find("Надеть броню").enabled==false,"all edits must wait while indices may change")
    local n=#calls;find("Надеть броню").scripts.OnClick();assert(#calls==n)
    models[3]=nil
    handlers.ModelChanged(nil,{key="guard",operation="remove",variation=2,models=models,requestId=lastCall("RemoveModel")[5]})
    assert(f.VariationDropdown.value==2 and find("Надеть броню").enabled==false)
    detail("guard",2,2)
    click("Надеть броню")
    assert(last()[2]=="SetEquipment" and last()[3]=="guard" and last()[4]==2 and last()[6]=="equip" and last()[7]=="head" and last()[8]=="self",
        "edits must use the remaining confirmed model index")
end
function cases.timeout()
    choose("guard",1,true)
    click("Скопировать образ")
    local pendingTimer=timers[#timers]
    assert(pendingTimer[1]==15)
    pendingTimer[2]()
    assert(last()[2]=="GetModelList" and not find("Скопировать образ").enabled)
    local copies=0
    for _,call in ipairs(calls) do if call[2]=="CopyModel" then copies=copies+1 end end
    assert(copies==1,"timeout must never retry a non-idempotent mutation")
    assert(f.StatusText.text:find("Проверьте список",1,true))
end
function cases.face_ids()
    choose("guard",1,true)
    click("Внешность")
    local options={{index=1,optionId=812,name="Глаза",available=true,currentChoiceId=9001},
        {index=2,optionId=824,name="Зависимая настройка",available=true}}
    sendFaceOptions(options)
    assert(last()[2]=="GetFaceChoicesById" and last()[4]==812 and last()[7]==100)
    local choices={{index=2,choiceId=9001,name="Первый",available=true},{index=3,choiceId=912001,name="Закрытый",available=false,reason="choice_prerequisites"},
        {index=4,choiceId=912009,name="Новый",available=true}}
    sendFaceChoices(choices)
    assert(#f.FaceChoiceList.rows==2,"unavailable choices must be hidden")
    assert(f.FaceChoiceList.rendered[2].sub.text:find("ID 912009",1,true))
    local n=#calls;f.FaceChoiceList.opts.onClick(choices[2]);assert(#calls==n,"locked choice must not send mutation")
    f.FaceChoiceList.opts.onClick(choices[3])
    local mutation=last()
    assert(mutation[2]=="SetFaceById" and mutation[4]==812 and mutation[5]==912009 and mutation[6]==1)
    assert(not f.FaceChoiceList.rendered[2].fs.text:find("[x]",1,true),"selection must wait for canonical server response")
    assert(find("Применить расу").enabled==false)
    options[1].currentChoiceId=912009;options[2].available=false;options[2].reason="option_prerequisites"
    handlers.FaceChanged(nil,{key="guard",variation=1,optionId=812,choiceId=912009,requestId=mutation[7],
        detail={key="guard",variation=1,models=1,name="Страж",isOutfit=true,race=1,gender=0,canEdit=true},
        options={key="guard",variation=1,isOutfit=true,supportsChoiceIds=true,requestId=mutation[7],options=options}})
    assert(#f.FaceOptionDropdown.items==1,"canonical dependent locks must be hidden")
    assert(last()[2]=="GetFaceChoicesById" and find("Применить расу").enabled==true)
end
function cases.face_stale()
    choose("guard",1,true)
    click("Внешность")
    local options={{index=1,optionId=812,name="A",available=true},{index=2,optionId=824,name="B",available=true}}
    sendFaceOptions(options)
    local oldA=last()
    pickFaceOption(options[2])
    pickFaceOption(options[1])
    local newA=last()
    assert(newA[8]~=oldA[8])
    sendFaceChoices({{choiceId=1,name="old"}},oldA)
    assert(#f.FaceChoiceList.rows==0,"A->B->A must reject the first A reply")
    sendFaceChoices({{choiceId=9001,name="current",available=true}},newA,250,true)
    assert(f.FaceNext.enabled==true)
    f.FaceNext.scripts.OnClick()
    local page=last();assert(page[6]==100 and page[8]~=newA[8])
    sendFaceChoices({{choiceId=2,name="wrong page"}},newA)
    assert(#f.FaceChoiceList.rows==0)
    sendFaceChoices({{choiceId=9002,name="page two",available=true}},page,250,true)
    assert(f.FacePrevious.enabled and f.FaceChoiceList.rows[1].choiceId==9002)
    f.scripts.OnHide(f)
    sendFaceChoices({{choiceId=9999,name="after close"}},page,250,true)
    assert(#f.FaceChoiceList.rows==0,"closed editor must not retain response data")
end
function cases.face_legacy()
    choose("guard",1,true)
    click("Внешность")
    handlers.FaceOptions(nil,{key="guard",variation=1,isOutfit=true,options={{index=7,optionId=812,name="Legacy",currentChoiceIndex=2}}})
    assert(last()[2]=="GetFaceChoices" and last()[4]==7)
    handlers.FaceChoices(nil,{key="guard",variation=1,optionIndex=7,currentChoiceIndex=2,choices={{index=3,choiceId=912009,name="Choice"}}})
    assert(f.FaceChoiceList.rendered[1].sub.text:find("Номер 3",1,true))
    assert(f.FaceModeHint.text:find("не ID DB2",1,true))
    f.FaceChoiceList.opts.onClick(f.FaceChoiceList.rows[1])
    assert(last()[2]=="SetFace" and last()[4]==7 and last()[5]==3,"legacy indices must never be sent to ById")
end
function cases.face_catalog()
    local leases={}
    NobleNextData={AcquireModel=function(race,sex,callback)
        local lease={race=race,sex=sex,callback=callback}
        function lease:Release() self.released=true end
        leases[#leases+1]=lease;return lease
    end}
    choose("guard",1,true)
    assert(#leases==0,"catalog and appearance listing must not decode face data")
    click("Внешность")
    local first=leases[1]
    assert(first and first.race==1)
    local option={option_id=812,option_name="Локальные глаза",choices={{choice_id=912009,name="Локальный вариант"}}}
    local model={options={option},optionsById={[812]=option},choicesById={[912009]=option.choices[1]}}
    first.callback({models={[0]=model}})
    sendFaceOptions({{index=1,optionId=812,name="Server eyes",available=true}})
    assert(f.FaceOptionDropdown.items[1].text:find("Локальные глаза",1,true))
    f.GenderDropdown:GenerateMenu()
    local menu=f.GenderDropdown.items
    local before=#calls
    menu[2].callback()
    assert(first.released and leases[2].race==1 and leases[2].sex==1 and #calls==before,"gender preview must acquire only the chosen sex without server mutation")
    leases[2].callback({models={[1]=model}})
    f.FaceOptionDropdown.items[1].callback()
    assert(f.FaceChoiceList.rows[1].choiceId==912009)
    f.FaceChoiceList.opts.onClick(f.FaceChoiceList.rows[1])
    assert(#calls==before,"preview choices must wait for confirmed race/gender")
    f.scripts.OnHide(f)
    assert(leases[2].released)
    leases[2].callback({models={[1]=model}})
    assert(#f.FaceOptionDropdown.items==0,"cancelled decode must not repopulate the hidden editor")
end
function cases.face_projection()
    local dataNs={}
    assert(loadfile(ROOT.."/Addons/NobleNextDB/creature_templates/Manifest.lua"))("NobleNextDB",dataNs)
    assert(loadfile(ROOT.."/Addons/NobleNextDB/Init.lua"))("NobleNextDB",dataNs)
    local leases={}
    NobleNextData.AcquireModel=function(race,sex,callback)
        local lease={race=race,sex=sex,callback=callback,Release=function(self) self.released=true end}
        leases[#leases+1]=lease;return lease
    end
    choose("guard",1,true)
    bridge.OnNpcDetail({key="guard",variation=1,models=1,isOutfit=true,race=1,gender=0,classId=2,canEdit=true,
        customizations={{optionId=812,choiceId=9001},{optionId=999,choiceId=9999}}})
    click("Внешность")
    local model={playable_race_bit=0,options={},optionsById={},choicesById={}}
    local function option(id,req,count)
        local row={option_id=id,name="Параметр "..id,requirement_id=req,choices={},choicesById={}}
        for index=1,count do
            local choice={option_id=id,choice_id=id==812 and 9000+index or 10000+index,name="Вариант "..index,requirement_id=0}
            row.choices[index]=choice;row.choicesById[choice.choice_id]=choice;model.choicesById[choice.choice_id]=choice
        end
        model.options[#model.options+1]=row;model.optionsById[id]=row
        return row
    end
    option(812,1,2);option(824,2,201);option(836,999,1)
    local data={build_id=NobleNextData.GetMetadata().build_id,race_id=1,models={[0]=model,[1]=model},
        requirementsById={[1]={requirement_type=1,class_mask=1,race_mask_0="0",race_mask_1="0"},
            [2]={requirement_type=1,class_mask=0,race_mask_0="0",race_mask_1="0"}},requiredChoicesByRequirement={[2]={9002}}}
    local evaluator=NobleNextData.EvaluateOption
    NobleNextData.EvaluateOption=function(d,sex,id,classId,selected)
        assert(classId==2,"projection must use the canonical NPC class")
        assert(selected[812]==9002,"fresh server option reads must replace stale detail selections")
        assert(selected[999]==nil,"foreign-model choices must not satisfy dependencies")
        return evaluator(d,sex,id,classId,selected)
    end
    leases[1].callback(data)
    -- Local class locks must never overwrite authoritative server availability.
    sendFaceOptions({{optionId=812,available=true,name="Server",currentChoiceId=9002},
        {optionId=999,available=true,name="Foreign option",currentChoiceId=9999}})
    assert(not f.FaceOptionDropdown.items[1].text:find("недоступно",1,true))
    f.GenderDropdown:GenerateMenu();local menu=f.GenderDropdown.items;local before=#calls;menu[2].callback();leases[2].callback(data)
    assert(#f.FaceOptionDropdown.items==2,"preview locks must be hidden")
    assert(f.FaceOptionDropdown.items[1].text:find(" | доступно",1,true),"retained canonical selections must satisfy preview dependencies")
    assert(f.FaceOptionDropdown.items[2].text:find("проверит сервер",1,true))
    f.FaceOptionDropdown.items[1].callback()
    assert(#f.FaceChoiceList.rows==100 and f.FaceNext.enabled)
    f.FaceNext.scripts.OnClick();assert(f.FaceChoiceList.rows[1].choiceId==10101)
    assert(f.FacePageText.text:find("101",1,true) and f.FacePageText.text:find("201",1,true))
    f.FaceChoiceList.opts.onClick(f.FaceChoiceList.rows[1]);assert(#calls==before,"projected availability never authorizes mutation")
    click("Образы");assert(leases[2].released,"leaving the face tab must release decoded data")
    leases[2].callback(data);assert(#f.FaceOptionDropdown.items==0)
end
function cases.face_catalog_failure()
    C_AddOns={LoadAddOn=function() error("Disabled catalog") end}
    choose("guard",1,true);click("Внешность")
    sendFaceOptions({{optionId=812,name="Server",available=true}})
    assert(last()[2]=="GetFaceChoicesById","optional catalog failure must not break server browsing")
    f.GenderDropdown:GenerateMenu();local menu=f.GenderDropdown.items;menu[2].callback()
    assert(f.FaceModeHint.text:find("Каталог недоступен",1,true) and not f.FaceNext.enabled)
    local callback
    NobleNextData={AcquireModel=function(_,_,cb) callback=cb;return {Release=noop} end}
    f.FaceRefresh.scripts.OnClick();callback(nil,"MISSING")
    assert(f.FaceModeHint.text:find("Каталог недоступен",1,true))
    assert(#f.FaceOptionDropdown.items==0 and #f.FaceChoiceList.rows==0)
end
function cases.face_swatches()
    choose("guard",1,true);click("Внешность")
    sendFaceOptions({{optionId=10,name="Лицо",available=true},
        {optionId=9,name="Цвет кожи",available=true}, {optionId=11,name="Скрыто",available=false}})
    assert(#f.FaceOptionDropdown.items==2 and f.FaceOptionDropdown.items[1].text:find("Цвет кожи",1,true))
    assert(last()[4]==9,"skin must be the initial parameter, not just visually sorted")
    sendFaceChoices({{index=1,choiceId=1,name="Choice 1",available=true,swatch0=0xFFE6C09E},
        {index=2,choiceId=2,name="Choice 2",available=true,swatch0=0xFF000000,swatch1=0xFFFFFFFF},
        {index=3,choiceId=3,name="Choice 3",available=true,swatch0=0}})
    local first,black,empty=table.unpack(f.FaceChoiceList.rendered)
    assert(first.fs.text:find("Цвет кожи - вариант 1",1,true) and not first.fs.text:find("Choice",1,true))
    assert(first.sub.text:find("#E6C09E",1,true) and first.swatches[1].color[1]==230/255)
    assert(black.swatches[1].color[1]==0 and black.swatches[1].shown and black.swatches[2].shown,"opaque black and second color must survive")
    assert(not empty.swatchBorder.shown and not empty.swatches[1].shown,"no swatch must not invent a color")
    assert(first.fs.fontSize==14 and first.sub.fontSize==12 and first.fs.points[1][4]==42)
    -- A recycled row must clear both textures when the next choice has no color.
    f.FaceChoiceList.opts.renderRow(first,{choiceId=3,available=true,swatch0=0})
    assert(not first.swatchBorder.shown and not first.swatches[1].shown and not first.swatches[2].shown)
end
function cases.equipment_tabs()
    choose("guard",2,true)
    local hosts={}
    for _,name in ipairs({"Каталог","Создать","Образы","Внешность","Снаряжение","В мире"}) do
        local tab=find(name)
        assert(tab.mouseEnabled and tab.clickEvents[1]=="LeftButtonUp","real library tabs must receive clicks")
        click(name);assert(tab._nnSelected,"clicked tab must select its own native content")
        local shown={}
        for _,frame in ipairs(frames) do
            if frame.kind=="Frame" and frame.parent==f and frame.shown==true then shown[#shown+1]=frame end
        end
        assert(#shown==1,"one tab host must be visible at a time")
        assert(not hosts[shown[1]],"each tab must open a different host");hosts[shown[1]]=true
    end
    click("Снаряжение")
    assert(f.SourceSelfButton._nnSelected and not f.ItemLabel.shown and not f.ItemBox.shown and f.ItemSourceHint.shown)
    f.SourceItemButton.scripts.OnClick(f.SourceItemButton)
    assert(f.SourceItemButton._nnSelected and not f.SourceSelfButton._nnSelected and f.ItemLabel.shown and f.ItemBox.shown)
    local before=#calls
    click("В правую руку");assert(#calls==before,"blank item mode must not silently copy self")
    f.ItemBox:SetText("123.5");click("Надеть броню");assert(#calls==before)
    f.ItemBox:SetText("|cffffffff|Hitem:40389:0|h[Шлем]|h|r")
    click("Надеть броню")
    local request=last()
    assert(request[2]=="SetEquipment" and request[3]=="guard" and request[4]==1 and request[6]=="equip" and request[7]=="head" and request[8]=="40389")
    assert(not find("Надеть броню").enabled and not f.RefreshAppearance.enabled)
    handlers.EditorResult(nil,{key="guard",variation=1,requestId=request[5]+1,operation="equip",ok=true,message="Wrong"})
    assert(not find("Надеть броню").enabled,"stale reply cannot unlock mutation")
    handlers.EditorResult(nil,{key="guard",variation=1,requestId=request[5],operation="equip",ok=false,message="Отказ"})
    assert(not find("Надеть броню").enabled and f.StatusText.text:find("Отказ",1,true))
    detail("guard",1,2)
    assert(find("Надеть броню").enabled,"canonical read must unlock after a failed command")
    bridge.OnNpcDetail({key="guard",variation=1,models=2,isOutfit=false,canEdit=true})
    assert(not find("Надеть броню").enabled and find("В правую руку").enabled and f.GearMakeOutfit.shown)
    assert(f.GearGateHint.text:find("Готовая модель",1,true))
    before=#calls;find("Надеть броню").scripts.OnClick();local rejected=last()
    -- Server guard remains authoritative even if a caller bypasses the disabled button.
    assert(rejected[2]=="SetEquipment" and #calls==before+1)
    handlers.EditorResult(nil,{key="guard",variation=1,requestId=rejected[5],operation="equip",ok=false,message="Готовая модель"})
    bridge.OnNpcDetail({key="guard",variation=1,models=2,isOutfit=false,canEdit=true})
    f.SourceSelfButton.scripts.OnClick(f.SourceSelfButton)
    click("В правую руку");request=last()
    assert(request[7]=="right" and request[8]=="self")
end
function cases.world_actions()
    local models=choose("guard",2,true)
    f.ModelList.opts.onClick(models[2]);detail("guard",2,2)
    -- World actions are native `.cnpc` commands; only read requests stay on AIO.
    click("Обновить образ в мире");local request=last()
    assert(request[1]=="command" and request[2]==".cnpc refresh guard 2")
    local before=#calls;click("Обновить образ в мире");assert(#calls==before,"duplicate click must not execute again")
    fireWorldCooldown()
    click("В мире");click("Обновить все образы");request=last()
    assert(request[1]=="command" and request[2]==".cnpc refresh guard")
    fireWorldCooldown()
    click("Перечитать из базы");request=calls[#calls-1]
    assert(request[1]=="command" and request[2]==".cnpc reload guard")
    assert(last()[2]=="GetModelList","reload must reconcile the model list through the AIO read path")
    handlers.ModelList(nil,{key="guard",models={models[1]}})
    assert(last()[2]=="GetNpcDetail" and last()[4]==1,"reload must reread the clamped appearance")
    detail("guard",1,1)
    fireWorldCooldown()
    click("Временный спавн");request=last()
    assert(request[1]=="command" and request[2]==".cnpc spawn temp guard")
    fireWorldCooldown()
    click("Постоянный спавн")
    assert(ns.pendingConfirm,"permanent spawn must ask for confirmation")
    local count=#calls
    ns.pendingConfirm.onAccept();request=last()
    assert(#calls==count+1 and request[2]==".cnpc spawn guard")
    fireWorldCooldown()
    click("Применить к выбранному в мире");request=last()
    assert(request[1]=="command" and request[2]==".cnpc apply 1 guard")
    fireWorldCooldown()
    click("Удалить NPC")
    assert(ns.pendingConfirm,"deleting a custom NPC must ask for confirmation")
    count=#calls
    ns.pendingConfirm.onAccept()
    assert(calls[count+1] and calls[count+1][2]==".cnpc delete guard")
    assert(calls[count+2] and calls[count+2][2]=="GetNpcList","delete must refresh the catalog after sending the command")
    assert(f.ContextText.text:find("Выберите",1,true),"deleted NPC must be cleared from the context")
    f.scripts.OnHide(f)
    assert(not f.StatusText.text:find("Ответ не получен",1,true),"native world actions have no AIO timeout")
end
function cases.face_failure()
    choose("guard",1,true);click("Внешность")
    local options={{optionId=812,name="Eyes",available=true}}
    sendFaceOptions(options)
    sendFaceChoices({{choiceId=9002,available=true},{choiceId=9003}})
    assert(#f.FaceChoiceList.rows==1,"unknown native availability must not offer a choice")
    local before=#calls
    f.FaceChoiceList.opts.onClick(f.FaceChoiceList.rows[2]);assert(#calls==before,"missing ById availability must fail closed")
    f.FaceChoiceList.opts.onClick(f.FaceChoiceList.rows[1]);local request=last()
    handlers.FaceChangeFailed(nil,{key="guard",variation=1,optionId=812,requestId=request[7]+1,message="Stale"})
    assert(find("Применить расу").enabled==false)
    handlers.FaceChangeFailed(nil,{key="guard",variation=1,optionId=812,requestId=request[7],message="Недоступно"})
    assert(find("Применить расу").enabled==true and last()[2]=="GetFaceOptions")
    sendFaceOptions(options);sendFaceChoices({{choiceId=9002,available=true}})
    f.FaceChoiceList.opts.onClick(f.FaceChoiceList.rows[1]);request=last()
    local timeout=timers[#timers];assert(timeout[1]==15);timeout[2]()
    assert(last()[2]=="GetFaceOptions" and find("Применить расу").enabled)
    local count=0;for _,call in ipairs(calls) do if call[2]=="SetFaceById" then count=count+1 end end
    assert(count==2,"timeout must not retry a mutation")
    handlers.FaceChanged(nil,{key="guard",variation=1,optionId=812,requestId=request[7],
        detail={key="guard",variation=1,models=1,name="Late mutation",isOutfit=true,race=1,gender=0,canEdit=true}})
    assert(f.NameBox.text~="Late mutation","a timed out mutation must not overwrite newer reads")
end
function cases.compact_selectors()
    local loaded,leases=0,{}
    C_AddOns={LoadAddOn=function(name)
        assert(name=="NobleNextDB");loaded=loaded+1
        NobleNextData={GetRaceList=function() return {{race_id=1},{race_id=70},{race_id=84}} end,
            AcquireModel=function(race,sex,callback)
                local lease={race=race,sex=sex,callback=callback,Release=function(self) self.released=true end}
                leases[#leases+1]=lease;return lease
            end}
        return true
    end}
    choose("guard",1,true)
    bridge.OnCatalog({races={{raceId=1,name="Human",available=true},{raceId=70,name="Dracthyr",available=true},
        {raceId=84,name="Unavailable",available=false},{raceId=86,name="Hidden NPC race",available=true}}})
    bridge.OnNpcDetail({key="guard",variation=1,models=1,isOutfit=true,race=0,gender=0,classId=1,canEdit=true})
    assert(loaded==0,"catalog and appearance lists must not load customization data")
    click("Внешность")
    assert(loaded==1,"opening appearance must load the lightweight manifest even for an unsupported race")
    f.RaceDropdown:GenerateMenu()
    assert(#f.RaceDropdown.items==2,"race menu must intersect native availability and the site snapshot")
    for _,dropdown in ipairs({f.RaceDropdown,f.GenderDropdown,f.VariationDropdown,f.SlotDropdown,f.FaceOptionDropdown}) do
        assert(dropdown.kind=="DropdownButton" and dropdown.menuHeight==220,"every selector must use bounded native menus")
    end
    assert(f.FaceChoiceList.opts.rowHeight==44 and f.FaceOptionDropdown.parent.height==340)
    f.RaceDropdown.items[2].callback()
    assert(leases[#leases].race==70 and leases[#leases].sex==0)
    click("Применить расу")
    local request=last()
    assert(request[2]=="SetAppearance" and request[3]=="guard" and request[4]==1 and request[6]=="race" and request[7]==70)
    handlers.EditorResult(nil,{key="guard",variation=1,requestId=request[5],operation="race",ok=true,
        detail={key="guard",variation=1,models=1,isOutfit=true,race=86,gender=1,classId=1,canEdit=true}})
    f.RaceDropdown:GenerateMenu()
    assert(#f.RaceDropdown.items==3 and f.RaceDropdown.items[3].text:find("текущая",1,true))
    assert(find("Применить расу").enabled,"existing outside-policy races must retain server editing")
    sendFaceOptions({{optionId=812,name="Server only",available=true,currentChoiceId=9001}})
    sendFaceChoices({{choiceId=9002,name="Server choice",available=true}})
    f.FaceChoiceList.opts.onClick(f.FaceChoiceList.rows[1])
    assert(last()[2]=="SetFaceById" and last()[4]==812 and last()[5]==9002,"missing local race data must not disable native face editing")
    request=last()
    handlers.FaceChanged(nil,{key="guard",variation=1,optionId=812,requestId=request[7],
        detail={key="guard",variation=1,models=1,isOutfit=true,race=86,gender=1,classId=1,canEdit=true}})
    local models={}
    for i=1,255 do models[i]={variation=i,displayId=i,isOutfit=true} end
    bridge.OnModelList({key="guard",models=models})
    f.VariationDropdown:GenerateMenu()
    assert(#f.VariationDropdown.items==255 and f.VariationDropdown.menuHeight==220,"many appearances must not grow the popup beyond its fixed viewport")
    assert(f.NpcList.opts.rowHeight==44 and f.ModelList.opts.rowHeight==46)
end
function cases.appearance_actions()
    choose("guard",1,true)
    f.NameBox:SetText("Новая стража")
    click("Применить имя")
    local request=last()
    assert(request[2]=="SetAppearance" and request[6]=="name" and request[7]=="Новая стража")
    assert(not f.ContextText.text:find("Новая стража",1,true),"name must not change before the server accepts it")
    local count=#calls;click("Гильдия из себя");click("Применить пол");assert(#calls==count)
    detail("guard",1,1)
    assert(not find("Применить имя").enabled,"a read response must not unlock a running mutation")
    handlers.EditorResult(nil,{key="guard",variation=1,requestId=request[5],operation="name",ok=false,message="Отказ"})
    detail("guard",1,1)
    assert(f.NameBox:GetText()=="Страж")
    click("Применить к выбранному в мире");request=last()
    assert(request[1]=="command" and request[2]==".cnpc apply 1 guard")
    -- The native command answers in chat; the next detail read reports the result.
    bridge.OnNpcDetail({key="guard",variation=1,models=1,isOutfit=false,canEdit=true})
    for _,name in ipairs({"Применить расу","Применить пол","Лицо из себя","Гильдия из себя"}) do
        assert(find(name).enabled==false,"ready models must not offer player-only changes")
    end
    assert(find("Применить имя").enabled)
    bridge.OnNpcDetail({key="guard",variation=1,models=1,isOutfit=true,canEdit=false})
    fireWorldCooldown()
    count=#calls;click("Применить имя");click("Применить к выбранному в мире");assert(#calls==count)
end
function cases.detail_requests()
    choose("guard",1,true)
    click("Обновить данные");local first=lastCall("GetNpcDetail")
    click("Обновить данные");local second=lastCall("GetNpcDetail")
    assert(first[5]~=second[5])
    bridge.OnNpcDetail({key="guard",variation=1,requestId=first[5],name="Старое",models=1,isOutfit=true,canEdit=true})
    assert(not f.ContextText.text:find("Старое",1,true) and not find("Применить имя").enabled)
    bridge.OnNpcDetail({key="guard",variation=1,requestId=second[5],name="Актуальное",models=1,isOutfit=true,canEdit=true})
    assert(f.ContextText.text:find("Актуальное",1,true) and find("Применить имя").enabled)
    f.NameBox:SetText("Изменение");click("Применить имя");local request=last()
    bridge.OnNpcDetail({key="guard",variation=1,requestId=second[5],name="До изменения",models=1,isOutfit=true,canEdit=true})
    assert(not f.ContextText.text:find("До изменения",1,true) and not find("Применить имя").enabled)
    handlers.EditorResult(nil,{key="guard",variation=1,requestId=request[5],operation="name",ok=true,
        detail={key="guard",variation=1,name="Изменение",models=1,isOutfit=true,canEdit=true}})
    assert(f.ContextText.text:find("Изменение",1,true))
end
function cases.model_late()
    local models=choose("guard",2,true)
    click("Скопировать образ");local old=lastCall("CopyModel")[5]
    timers[#timers][2]()
    assert(not find("Скопировать образ").enabled,"uncertain model changes must reconcile before another mutation")
    models[3]={variation=3,isOutfit=true}
    handlers.ModelList(nil,{key="guard",models=models})
    detail("guard",1,3)
    click("Скопировать образ");local current=lastCall("CopyModel")[5]
    assert(current~=old)
    local count=#calls;f.ModelList.opts.onClick(models[2]);assert(#calls==count,"selection cannot change during a model mutation")
    handlers.ModelChangeFailed(nil,{key="guard",requestId=old,operation="copy",message="Old failure"})
    handlers.ModelChanged(nil,{key="guard",requestId=old,variation=3,models={models[1]},operation="copy"})
    assert(not find("Скопировать образ").enabled and #f.ModelList.rows==3 and f.VariationDropdown.value==1)
    models[4]={variation=4,isOutfit=true}
    handlers.ModelChanged(nil,{key="guard",requestId=current,variation=4,models=models,operation="copy"})
    assert(f.VariationDropdown.value==4 and #f.ModelList.rows==4)
    bridge.OnNpcDetail({key="guard",variation=4,modelRequestId=old,models=4,isOutfit=true,canEdit=true})
    assert(not find("Скопировать образ").enabled,"old mutation detail cannot hydrate a new selection")
    bridge.OnNpcDetail({key="guard",variation=4,modelRequestId=current,models=4,isOutfit=true,canEdit=true})
    assert(find("Скопировать образ").enabled)
    click("Скопировать образ");current=lastCall("CopyModel")[5]
    f.scripts.OnHide(f)
    handlers.ModelChanged(nil,{key="guard",requestId=current,variation=5,models={},operation="copy"})
    assert(f.VariationDropdown.value==4 and #f.ModelList.rows==4)
    f.scripts.OnShow(f)
    assert(last()[2]=="GetModelList","reopening must reconcile a model operation interrupted by closing")
end
return cases
