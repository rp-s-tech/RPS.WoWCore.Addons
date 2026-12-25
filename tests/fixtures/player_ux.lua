local function source(path)
    local f=assert(io.open(ROOT.."/"..path,"rb")); local value=f:read("*a"); f:close(); return value
end
if SCENARIO=="aliases" then
    local ns={modules={},modulesByTitle={},PrintError=error}
    local code=source("Addons/NobleNext/NobleNext_Core.lua"):gsub("\r\n", "\n")
    code=assert(code:match("(local MODULE_DEFAULTS.-)\n%-%- %-%-+\n%-%- Shell"))
    assert(load("local ns=...; "..code))(ns)
    for old,label in pairs({POI="Точки интереса",Tele="Телепорты",["Gob Mover"]="Объекты",GobGroup="Группы объектов",["Custom NPC"]="Шаблоны NPC",["Вейпоинты"]="Маршруты"}) do
        local mod=assert(ns.RegisterModule(old,function() end))
        assert(mod.title==label and ns.modulesByTitle[old]==mod.id and ns.modulesByTitle[label]==mod.id)
    end
    assert(ns.modules.poi and ns.modules.tele and ns.modules.gobmover)
    return
end
local frames = {}
local noop=function() end
local wornLook = {
    [1]={appearanceID=50123},
    [3]={appearanceID=50456, secondaryAppearanceID=50789},
}
local robeSource = 307286
local legsSource = 225971
local legsVisual = 96910
local newSources = {
    [robeSource] = {itemID=271531,itemModID=1,visualID=133844},
    [legsSource] = {itemID=229297,itemModID=1,visualID=legsVisual},
    [224837] = {itemID=228854,itemModID=1,visualID=legsVisual},
}
local equipTypes = {
    [271531]="INVTYPE_ROBE", [229288]="INVTYPE_LEGS", [229297]="INVTYPE_LEGS",
    [228854]="INVTYPE_LEGS", [6004]="INVTYPE_BODY", [6007]="INVTYPE_LEGS",
    [6019]="INVTYPE_TABARD", [6005]="INVTYPE_CHEST", [6006]="INVTYPE_WAIST",
}
local function frame(frameType)
    local f={scripts={},shown=true,kind=frameType,look={},writes={},events={}}
    function f:SetScript(event,callback) self.scripts[event]=callback end
    function f:HookScript(event, callback)
        local old=self.scripts[event]
        self.scripts[event]=function(...) if old then old(...) end; callback(...) end
    end
    function f:GetScript(key) return self.scripts[key] end
    function f:GetText() return self.text end
    function f:SetText(value)
        self.text=value
        if self.scripts.OnTextChanged then self.scripts.OnTextChanged(self,false) end
    end
    function f:TypeText(value)
        self.text=value
        if self.scripts.OnTextChanged then self.scripts.OnTextChanged(self,true) end
    end
    function f:Show() self.shown=true end
    function f:SetShown(shown) self.shown=shown end
    function f:IsVisible() return self.shown end
    function f:SetEnabled(enabled) self.enabled=enabled end
    function f:GetWidth() return 700 end
    function f:GetHeight() return 550 end
    function f:GetFrameLevel() return 2 end
    function f:RegisterUnitEvent(_, unit) assert(unit == "player") end
    function f:RegisterEvent(event) self.events[event]=true end
    function f:UnregisterEvent(event) self.events[event]=nil end
    function f:GetFacing() return 0 end
    function f:SetUnit(unit) self.unit=unit; self.look={} end
    function f:RefreshUnit()
        self.refreshes=(self.refreshes or 0)+1
        self.look={}
        if self.kind=="DressUpModel" and wornLook[7] and wornLook[7].appearanceID==robeSource then
            -- The model automatically re-dresses this robe on the chest (video 5:29).
            self.look[5]=wornLook[7]
        end
    end
    function f:Dress() self.dressCalls=(self.dressCalls or 0)+1; self.look={} end
    function f:GetItemTransmogInfo(slot)
        return self.look[slot] or wornLook[slot] or {appearanceID=100}
    end
    function f:UndressSlot(slot) self.look[slot]={appearanceID=0} end
    function f:Undress()
        for id=1,19 do self:UndressSlot(id) end
    end
    function f:SetItemTransmogInfo(info,slot,ignoreChildItems)
        self.writes[#self.writes+1]=slot
        if self.tryOnOverride then
            local result=self:tryOnOverride(info,slot,ignoreChildItems)
            if result~=nil then return result end
        end
        if info.appearanceID == robeSource and slot == 7 then
            self.ignoreRobeChildren=ignoreChildItems
            if self.rejectRobe then
                self.look[5]=info
                self.look[slot]=info
                return 2
            end
            if self.redirectRobe then slot=5 end
        end
        self.look[slot]=info
        return 0
    end
    function f:CreateTexture() return frame() end
    function f:CreateFontString() return frame() end
    function f:Hide() self.shown=false end
    function f:IsShown() return self.shown end
    function f:SetEnabledEx(value,reason) self.enabled=value; self.reason=reason end
    for _,method in ipairs({"SetAllPoints","SetJustifyH","SetWordWrap","SetSpacing","SetTextColor","SetTexture","SetMaxLetters","GenerateMenu","SetTexCoord","SetColorTexture",
        "SetVertexColor","SetBackdrop","SetBackdropColor","SetBackdropBorderColor","RegisterForClicks",
        "SetHighlightTexture","SetNormalTexture","SetPushedTexture","SetAtlas","SetAlpha","SetFrameLevel",
        "SetAutoDress","SetDesaturated","SetHeight","SetWidth","ClearFocus","SetDrawLayer","SetBlendMode","EnableMouse",
        "EnableMouseWheel","RegisterForDrag","SetFacing","SetPortraitZoom"}) do f[method]=function() end end
    function f:SetPoint(point, ...)
        self.anchors = self.anchors or {}
        self.anchors[point] = {...}
    end
    function f:ClearAllPoints() self.anchors = nil end
    function f:SetSize(w,h) self.width,self.height=w,h end
    frames[#frames+1]=f
    return f
end
CreateFrame=function(frameType) return frame(frameType) end
local drawPreview, nextTimer
local function runNextTimer()
    local timer=nextTimer
    assert(timer, "expected a queued redraw")
    nextTimer=nil
    timer.fn()
end
C_Timer={
    After=function(delay,fn) if delay==0 then fn() end end,
    NewTimer=function(delay,fn)
        local timer={fn=fn,delay=delay}
        function timer:Cancel() if nextTimer==self then nextTimer=nil end end
        drawPreview,nextTimer=fn,timer
        return timer
    end,
}
local slotIDs={HeadSlot=1, ShoulderSlot=3, ShirtSlot=4, ChestSlot=5, WaistSlot=6, LegsSlot=7,
    FeetSlot=8, WristSlot=9, HandsSlot=10, BackSlot=15, MainHandSlot=16, SecondaryHandSlot=17, TabardSlot=19}
GetInventorySlotInfo=function(slot) return assert(slotIDs[slot]), "empty" end
ItemUtil={CreateItemTransmogInfo=function(primary,secondary,illusion)
    return {appearanceID=primary,secondaryAppearanceID=secondary,illusionID=illusion}
end}
local ns={Print=noop, NNL={Widgets={}}}
ns.CreateNGSection=function() return frame() end
ns.NNL.Widgets.CreateButton=function(parent,options) local f=frame(); f.parent,f.options=parent,options; return f end
ns.NNL.Runtime={Util={SafeString=function(value) return tostring(value or "") end}}
local previousLibStub,createButton=LibStub,ns.NNL.Widgets.CreateButton
LibStub=function() return ns.NNL end
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/Button.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/Model.lua"))()
ns.NNL.Widgets.CreateButton=createButton
LibStub=previousLibStub

local edits, buttons, sent = {}, {}, {}
ns.NNL.Widgets.CreateEditBox=function() local f=frame(); edits[#edits+1]=f; return f end
local picker
ns.CreateDisplayOutfitPicker=function(_,outfits,selectOutfit,drawOutfit)
    picker={outfits=outfits, selectOutfit=selectOutfit, draw=drawOutfit, shown=false,
        Toggle=function(self) self.shown=not self.shown end,
        Repaint=noop,
        Refresh=function(self,name) self.selected=name end}
    return picker
end
ns.RegisterAddonPrefix=function(_,cb) ns.receive=cb end
ns.Util={IsSelfSender=function(sender) return sender=="Test" end}
UnitName=function() return "Test" end
C_ChatInfo={SendAddonMessage=function(_,msg) sent[#sent+1]=msg; return 0 end}
strtrim=function(s) return s:match("^%s*(.-)%s*$") end
ns.RegisterSlashCommand=function(_,callback) ns.slash=callback end
ns.RegisterModule=function(title,init) ns.title=title; ns.init=init end
Enum={ItemTryOnReason={Success=0,WrongRace=1,NotEquippable=2,DataPending=3}}
ItemLocation={CreateFromEquipmentSlot=function(_,id) return {slot=id, IsValid=function() return true end} end}
C_Item={GetItemIconByID=function(id) return id end,
    GetAppliedItemTransmogInfo=function(location) return wornLook[location.slot] end,
    GetItemInfoInstant=function(id)
        return id, nil, nil, equipTypes[id]
    end,
    GetBaseItemTransmogInfo=function() return {appearanceID=100} end}
C_TransmogCollection={
    GetItemInfo=function(id) return id, id+100000 end,
    GetSourceInfo=function(id)
        if id == 50123 then return {itemID=123, itemModID=2} end
        if id == 50456 then return {itemID=456, itemModID=2} end
        if id == 50789 then return {itemID=789, itemModID=1} end
        if newSources[id] then return newSources[id] end
        if id == 601288 then return {itemID=229288, itemModID=3, categoryID=7} end
        if id and id<8000000 then return {itemID=id-100000, itemModID=0} end
    end,
}
assert(loadfile(ROOT.."/Addons/NobleNext/Modules/Transmog/Wardrobe.lua"))("NobleNext",ns)
if SCENARIO=="wear_unbuilt" then
    assert(ns.WearDisplayItem("head",321,4))
    assert(sent[#sent]:sub(6)=="display head 321 v4")
    local count=#sent
    assert(not ns.WearDisplayItem("head",322,0) and #sent==count,"a pending direct wear cannot be duplicated")
    local echo=sent[#sent]:sub(2,5)
    ns.receive("TrinityCore","a"..echo,"WHISPER","Test")
    ns.receive("TrinityCore","o"..echo,"WHISPER","Test")
    assert(ns.WearDisplayItem("head",322,0) and #sent==count+1)
    for _,f in ipairs(frames) do assert(f.kind~="DressUpModel","direct wear must not build the wardrobe") end
    return
end
assert(loadfile(ROOT.."/Addons/NobleNext/Modules/Transmog/Init.lua"))("NobleNext",ns)
assert(ns.title=="Трансмог", "mojibake must not break module registration")
local picked, pickedSlot, pickerActive, drawCard
if SCENARIO=="mogit" or SCENARIO=="family" or SCENARIO=="wear" or SCENARIO=="robe" or SCENARIO=="cards" or SCENARIO=="projection" or SCENARIO=="projection_stability" then
    ns.MogItBridge={
        IsAvailable=function() return true end,
        Open=function(_,slot,callback,draw)
            pickedSlot,picked,pickerActive=slot,callback,true
            drawCard=function(target,source,overrides)
                target._testDraw,target._testSource,target._testOverrides=draw,source,overrides
                return draw(target,source,overrides)
            end
            return true
        end,
        Refresh=function(_,_,models)
            if pickerActive and models then
                for target in pairs(models) do
                    if target._testDraw then target._testDraw(target,target._testSource,target._testOverrides) end
                end
            end
        end,
        Close=function() pickerActive=false end,
        GetSourceID=function(_,id,variant)
            if id==321 and variant==4 then return 123456 end
            if id==271531 and variant==1 then return robeSource end
            if id==229297 and variant==1 then return legsSource end
        end,
    }
end
local panel=ns.init(frame()); panel:Show(); panel.scripts.OnShow(panel)
local slotButtons, model, liveModel = {}
for _,f in ipairs(frames) do
    if f.options then buttons[f.options.text]=f.options.onClick end
    if f.kind=="DressUpModel" then model=f end
    if f.kind=="PlayerModel" then liveModel=f end
    if f.icon and f.changed and f.scripts.OnClick then slotButtons[#slotButtons+1]=f end
end
assert(model and #slotButtons==14)
assert(not buttons["Скопировать экипировку"] and ns.slash==nil)
local function reply(op, body, sender)
    ns.receive("TrinityCore",op..sent[#sent]:sub(2,5)..(body or ""),"WHISPER",sender or "Test")
end
local function command() return sent[#sent]:sub(6) end
local function snapshot(values)
    assert(command()=="display info",command())
    reply("a"); reply("m","{")
    for key in ("head shoulders lshoulder back chest shirt tabard wrists hands waist legs feet mainhand offhand"):gmatch("%a+") do
        reply("m",'"'..key..'":'..(values[key] or 'null')..',')
    end
    reply("m","}"); reply("o")
end
local function finish()
    reply("a"); reply("o")
end
local function slot(index) slotButtons[index].scripts.OnClick() end
local function click(name) assert(buttons[name],name)() end
reply("f", "", "Other")
local gear={head="[123,2]", chest="[230,0]"}
snapshot(gear)
assert(edits[1]:GetText()=="123:2", "selected slot shows the server variant")

if SCENARIO=="mogit" or SCENARIO=="family" then
    local before=#sent
    if SCENARIO=="family" then slot(5) end
    click("Каталог MogIt")
    local target=SCENARIO=="family" and "chest" or "head"
    assert(pickedSlot==target)
    picked(111,0); picked(321,4)
    assert(edits[1]:GetText()=="321:4" and #sent==before, "repeated previews only edit the draft")
    drawPreview()
    local targetID=slotIDs[target=="chest" and "ChestSlot" or "HeadSlot"]
    assert(model:GetItemTransmogInfo(targetID).appearanceID==123456)
    slot(2); assert(not pickerActive, "switching destination invalidates the MogIt picker"); picked(444,1)
    assert(edits[1]:GetText()=="" and #sent==before, "a stale picker must not edit a different slot")
    slot(target=="head" and 1 or 5)
    assert(edits[1]:GetText()=="321:4")
    click("Применить"); snapshot(gear)
    assert(command()=="display "..target.." 321 v4")
elseif SCENARIO=="cards" then
    gear.shirt,gear.legs,gear.tabard,gear.waist="[4,0]","[7,0]","[19,0]","[6,0]"
    gear.shoulders,gear.lshoulder="[456,2]","[456,2]"
    wornLook[3]={appearanceID=50456, secondaryAppearanceID=50456}
    click("Обновить"); snapshot(gear)
    slot(6); edits[1]:TypeText("6004:0")
    slot(11); edits[1]:TypeText("6007:0")
    slot(7); edits[1]:TypeText("6019:0")
    slot(10); edits[1]:TypeText("6006:0")
    slot(1); edits[1]:TypeText("322:0")
    slot(5); click("Каталог MogIt")
    local card=frame("DressUpModel")
    local previous=#sent
    local function appearanceAt(id) return card:GetItemTransmogInfo(id).appearanceID end
    local function latestWrite(id)
        for i=#card.writes,1,-1 do if card.writes[i]==id then return i end end
        error("missing slot "..id)
    end
    assert(drawCard(card,106005)==true, "a native chest candidate must use the wardrobe draft too")
    assert(appearanceAt(4)==106004 and appearanceAt(7)==106007 and appearanceAt(6)==106006 and appearanceAt(19)==106019,
        "the card must render the entire draft, not the live equipment or its own preview")
    assert(appearanceAt(1)==100322 and appearanceAt(5)==106005)
    assert(latestWrite(4)<latestWrite(5) and latestWrite(7)<latestWrite(5) and latestWrite(5)<latestWrite(19),
        "underlayers first, then chest, then tabard")
    assert(drawCard(card,nil,{head=50123,chest=legsSource})==true, "a separate MogIt preview can contain several changes")
    assert(appearanceAt(1)==50123 and appearanceAt(5)==legsSource and appearanceAt(19)==106019)
    assert(drawCard(card,106005)==true and appearanceAt(1)==100322,
        "catalog rows must not inherit a previous full-preview override")
    -- Reuse a card for a different item. A hidden tabard in the current draft
    -- must not reappear from the previous card's outfit or the equipped player.
    slot(7); click("Скрыть"); slot(5); click("Каталог MogIt")
    assert(drawCard(card,legsSource)==true)
    assert(appearanceAt(5)==legsSource and appearanceAt(19)==0 and appearanceAt(7)==106007)
    assert(edits[1]:GetText()=="230:0" and #sent==previous, "drawing cards does not mutate the draft or send commands")
    local oldDraw=drawCard
    slot(2); click("Каталог MogIt")
    assert(oldDraw(card,legsSource)==false, "a delayed callback for a closed slot must not paint the next catalog")
    assert(drawCard(card,50789)==true)
    assert(appearanceAt(3)==50789 and card:GetItemTransmogInfo(3).secondaryAppearanceID==50789,
        "replacing linked shoulders dresses both sides")
    slot(3); click("Каталог MogIt")
    assert(drawCard(card,50789)==true)
    assert(appearanceAt(3)==50456 and card:GetItemTransmogInfo(3).secondaryAppearanceID==50789,
        "the left shoulder candidate does not replace the right shoulder")
    assert(appearanceAt(19)==0 and #sent==previous)
    local outfitDraw,outfitPick=drawCard,picked
    picker.outfits["Второй наряд"]={head="321:4", chest="6005:0"}
    picker.selectOutfit("Второй наряд")
    assert(pickerActive and outfitDraw(card,50789)==true, "choosing an outfit preserves the current MogIt catalog")
    assert(appearanceAt(1)==123456 and appearanceAt(5)==106005, "both outfit changes are immediately used by the open catalog")
    outfitPick(789,1)
    assert(edits[1]:GetText()=="789:1" and #sent==previous)
elseif SCENARIO=="projection" then
    for _,visual in ipairs({200000,209999}) do
        local original, alternate = 400018, 400019
        local alias=500000+visual*5+1
        local carrier=1850000+math.floor(visual/128)*5+1
        newSources[original]={itemID=900018,itemModID=4,visualID=visual}
        newSources[alias]={itemID=carrier,itemModID=1+visual%128,visualID=visual}
        equipTypes[900018],equipTypes[carrier]="INVTYPE_LEGS","INVTYPE_CHEST"
        local card=frame("DressUpModel")
        local info=ItemUtil.CreateItemTransmogInfo(original)
        assert(ns.PreviewDisplaySlot(card,info,5,7) and card.look[5].appearanceID==alias)
        newSources[alias]=nil
        newSources[alternate]={itemID=900019,itemModID=1,visualID=visual}
        equipTypes[900019]="INVTYPE_ROBE"
        C_TransmogCollection.GetAllAppearanceSources=function() return {original,alternate} end
        assert(ns.PreviewDisplaySlot(card,info,5,7) and card.look[5].appearanceID==alternate)
        assert(info.appearanceID==original)
        C_TransmogCollection.GetAllAppearanceSources=nil
    end
    local card=frame("DressUpModel")
    local info=ItemUtil.CreateItemTransmogInfo(legsSource)
    card.tryOnOverride=function(self,attempt,slotID)
        if attempt.appearanceID==legsSource and slotID==5 then
            self.look[5]={appearanceID=224837}
            return Enum.ItemTryOnReason.Success
        end
    end
    assert(ns.PreviewDisplaySlot(card,info,5,7)==true,"canonical source with identical visualID is the requested look")
    card.tryOnOverride=function(self,attempt,slotID)
        if attempt.appearanceID==legsSource and slotID==5 then return Enum.ItemTryOnReason.DataPending end
    end
    assert(ns.PreviewDisplaySlot(card,info,5,7)==nil,"pending item data must permit a later retry")
    card.tryOnOverride=function(self,attempt,slotID)
        if attempt.appearanceID==legsSource and slotID==5 then return Enum.ItemTryOnReason.NotEquippable end
    end
    assert(ns.PreviewDisplaySlot(card,info,5,7)==false,"permanent unavailability must not cause an endless retry")
    local chestIndex=1
    local alias=500000+legsVisual*5+chestIndex
    local carrier=1850000+math.floor(legsVisual/128)*5+chestIndex
    equipTypes[carrier]="INVTYPE_CHEST"
    slot(5); click("Каталог MogIt")
    local previous=#sent
    newSources[alias]={itemID=carrier+1,itemModID=1+legsVisual%128,visualID=legsVisual}
    assert(drawCard(card,legsSource)==false, "a colliding source cannot be used just because its id fits")
    newSources[alias].itemID=carrier
    newSources[alias].visualID=legsVisual+1
    card._nnDressSignature=nil
    assert(drawCard(card,legsSource)==false, "a carrier for a different visual cannot be used")
    newSources[alias].visualID=legsVisual
    newSources[alias].itemModID=0
    card._nnDressSignature=nil
    assert(drawCard(card,legsSource)==false, "a carrier with the wrong modifier cannot be used")
    newSources[alias].itemModID=1+legsVisual%128
    card._nnDressSignature=nil
    assert(drawCard(card,legsSource)==true)
    assert(card:GetItemTransmogInfo(5).appearanceID==alias and #sent==previous, "use the fitted source only on the preview")
    model.tryOnOverride=function(_,attempt,slotID)
        if attempt.appearanceID==alias and slotID==5 then return Enum.ItemTryOnReason.DataPending end
    end
    picked(229297,1)
    runNextTimer()
    if model.scripts.OnModelLoaded then model.scripts.OnModelLoaded(model) end
    assert(model:GetItemTransmogInfo(5).appearanceID==100230, "keep the previously worn look while waiting for item data")
    local retries = 0
    while nextTimer do
        retries = retries + 1
        assert(retries <= 3, "pending draft projections must stop their bounded readiness retries")
        runNextTimer()
        assert(model:GetItemTransmogInfo(5).appearanceID==100230,
            "readiness retries preserve the worn look while item data is pending")
    end
    model.tryOnOverride=nil
    for _,f in ipairs(frames) do
        if f.events.ITEM_DATA_LOAD_RESULT and f.scripts.OnEvent then
            f.scripts.OnEvent(f,"ITEM_DATA_LOAD_RESULT",229297,true)
        end
    end
    if nextTimer then runNextTimer() end
    assert(model:GetItemTransmogInfo(5).appearanceID==alias and #sent==previous,
        "the visible wardrobe redraws when an item finishes loading without a fresh user selection")
    click("Применить"); snapshot(gear)
    assert(command()=="display chest 229297 v1","the original item and color are sent, never the fitted carrier")
elseif SCENARIO=="projection_stability" then
    slot(5); click("Каталог MogIt")
elseif SCENARIO=="robe" then
    gear.chest,gear.legs="[168659,0]","[229288,3]"
    wornLook[5],wornLook[7]={appearanceID=0},{appearanceID=601288}
    click("Обновить"); snapshot(gear); drawPreview()
    assert(liveModel and liveModel:IsShown() and liveModel.unit=="player" and not model:IsShown(),
        "unmodified wardrobe must display the actual equipped player")
    slot(11); click("Каталог MogIt"); assert(pickedSlot=="legs" and pickerActive)
    picked(271531,1); drawPreview()
    assert(model:IsShown() and not liveModel:IsShown(), "the edited robe uses the dress-up preview")
    assert(model:GetItemTransmogInfo(7).appearanceID==robeSource and model:GetItemTransmogInfo(5).appearanceID==0,
        "only the legs should show the robe; the hidden chest stays hidden")
    assert(model.ignoreRobeChildren, "child visuals of a cross-slot robe must not cover the torso")
    model.redirectRobe=true
    picked(271531,1); drawPreview()
    assert(model:GetItemTransmogInfo(7).appearanceID==601288 and model:GetItemTransmogInfo(5).appearanceID==0,
        "redirecting a leg preview to the chest must restore both slots")
    model.redirectRobe=false; model.rejectRobe=true
    picked(271531,1); drawPreview()
    assert(model:GetItemTransmogInfo(7).appearanceID==601288 and model:GetItemTransmogInfo(5).appearanceID==0,
        "a rejected preview must restore both partially modified slots")
    click("Применить"); snapshot(gear)
    assert(command()=="display legs 271531 v1"); finish()
    gear.legs="[271531,1]"; wornLook[7]={appearanceID=robeSource}
    snapshot(gear); drawPreview()
    assert(liveModel:IsShown() and not model:IsShown(), "after applying, show the world's clipped appearance")
    model.rejectRobe=false
    slot(1); edits[1]:TypeText("222:0"); drawPreview()
    assert(model:IsShown() and model:GetItemTransmogInfo(1).appearanceID==100222)
    assert(model:GetItemTransmogInfo(7).appearanceID==robeSource and model:GetItemTransmogInfo(5).appearanceID==0,
        "previewing a head must not resurrect the native torso of an equipped robe on legs")
    click("Каталог MogIt"); assert(pickerActive)
    panel:Hide(); panel.scripts.OnHide(panel); assert(not pickerActive)
elseif SCENARIO=="wear" then
    click("Каталог MogIt")
    edits[1]:TypeText("321:4")
    local confirmed
    ns.WearDisplayItem("chest",432,6,function(value) confirmed=value end)
    assert(command()=="display chest 432 v6", "one direct write to the item's native slot")
    finish()
    gear.chest="[432,6]"
    assert(not confirmed,"wait for the actual equipment snapshot")
    snapshot(gear)
    assert(confirmed=="432:6","the card gets the server-confirmed pair")
    assert(edits[1]:GetText()=="321:4","direct equip must preserve the unrelated draft")
    local before=#sent
    picked(322,5)
    assert(edits[1]:GetText()=="322:5" and #sent==before,"an open picker remains usable after equipping")
    slot(5); assert(edits[1]:GetText()=="432:6","server-confirmed native slot")
    edits[1]:TypeText("433:7")
    ns.WearDisplayItem("chest",777,2,function() error("rejected item cannot replace the card") end)
    reply("a"); reply("m","Permission denied"); reply("f")
    snapshot(gear)
    assert(edits[1]:GetText()=="433:7","a rejected equip keeps the target draft")
elseif SCENARIO=="hidden" then
    gear.shoulders,gear.lshoulder="[456,0]","[789,0]"
    click("Обновить"); snapshot(gear)
    slot(3); click("Скрыть")
    assert(edits[1]:GetText()=="-1")
    click("Применить"); snapshot(gear)
    assert(command()=="display lshoulder -1")
    finish(); gear.lshoulder="[134112,0]"; snapshot(gear)
    assert(edits[1]:GetText()=="-1","show canonical hidden sentinel after server readback")
    -- Earlier versions stored the DB2 hidden look as an ordinary item/variant pair.
    picker.outfits["Старый наряд"]={head="134110:0", shoulders="134112:0"}
    click("Выберите наряд")
    picker.selectOutfit("Старый наряд")
    slot(1); assert(edits[1]:GetText()=="-1","old outfits restore as hidden")
    click("Применить"); snapshot(gear)
    assert(command()=="display head -1")
    finish(); assert(command()=="display shoulders -1")
    finish()
    assert(command()=="display info","native primary hide already mirrored to the left shoulder")
    gear.head,gear.shoulders="[134110,0]","[134112,0]"
    snapshot(gear)
    slot(3); edits[1]:TypeText("789:1")
    slot(2); edits[1]:TypeText("456:2")
    click("Применить"); snapshot(gear)
    assert(command()=="display shoulders 456 v2")
    finish(); assert(command()=="display lshoulder 789 v1")
    finish(); gear.shoulders,gear.lshoulder="[456,2]","[789,1]"; snapshot(gear)
    edits[2]:SetText("Наплечники")
    click("Сохранить надетое"); snapshot(gear)
    local saved=picker.outfits["Наплечники"]
    assert(saved.previewSources.shoulders==50456 and saved.previewSources.lshoulder==50789)
    -- Thumbnails for exact non-default colors should work after the equipment changes.
    gear.shoulders,gear.lshoulder="[456,0]","[789,0]"
    wornLook[3]={appearanceID=100456,secondaryAppearanceID=100789}
    click("Обновить"); snapshot(gear)
    local thumbnail=frame("DressUpModel")
    picker.draw(thumbnail,saved)
    local shoulderLook=thumbnail:GetItemTransmogInfo(3)
    assert(shoulderLook.appearanceID==50456 and shoulderLook.secondaryAppearanceID==50789)
    local invalid = frame("DressUpModel")
    assert(not picker.draw(invalid, {shoulders="456:2", previewSources={shoulders=50789}}))
    assert(invalid:GetItemTransmogInfo(3).appearanceID==100456, "invalid saved source restores the actual shoulder")
    picker.draw(thumbnail,{head=false})
    assert(thumbnail:GetItemTransmogInfo(1).appearanceID==0,"a saved empty head slot must be empty on the outfit thumbnail")
else
    assert(SCENARIO=="wardrobe")
    local before=#sent
    click("Каталог MogIt"); assert(#sent==before)
    edits[2]:SetText("Страж")
    click("Сохранить надетое"); snapshot(gear)
    assert(NobleNextCharDB.displayOutfits["Страж"].head=="123:2")
    edits[1]:TypeText("321:4")
    click("Применить"); snapshot(gear)
    assert(command()=="display head 321 v4")
    finish(); gear.head="[321,4]"; snapshot(gear)
    click("Выберите наряд")
    assert(picker.shown and picker.outfits["Страж"])
    picker.selectOutfit("Страж")
    assert(picker.shown and edits[1]:GetText()=="123:2")
    click("Применить"); snapshot(gear)
    assert(command()=="display head 123 v2")
    reply("a"); reply("m","Permission denied"); reply("f"); snapshot(gear)
    assert(edits[1]:GetText()=="321:4")
    click("Удалить наряд"); assert(not next(NobleNextCharDB.displayOutfits))
end
