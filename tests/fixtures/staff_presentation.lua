local frames,timers,listeners={},{},{}
local level=2
local noop=function() end
local function object(kind,name,parent)
    local f={kind=kind,parent=parent,shown=false,text="",scripts={},events={},width=300,height=100}
    if name then _G[name]=f end
    for _,method in ipairs({"SetPoint","SetFrameStrata","SetClampedToScreen","SetBackdrop","SetBackdropColor","SetBackdropBorderColor",
        "SetJustifyH","SetJustifyV","SetTextColor","SetCursorPosition","EnableMouse","SetMovable","RegisterForDrag","StartMoving",
        "StopMovingOrSizing","SetTexture","SetVertexColor","SetAlpha","SetHighlightTexture","RegisterForClicks","SetShadowColor",
        "SetShadowOffset","ClearAllPoints","EnableMouseWheel","SetScrollChild","SetVerticalScroll","SetOwner","AddLine","AddDoubleLine"}) do f[method]=noop end
    function f:SetScript(event,fn) self.scripts[event]=fn end
    function f:HookScript(event,fn) self.scripts[event]=fn end
    function f:GetScript(event) return self.scripts[event] end
    function f:RegisterEvent(event) self.events[event]=true end
    function f:UnregisterEvent(event) self.events[event]=nil end
    function f:SetText(text) self.text=text end
    function f:GetText() return self.text end
    function f:SetSize(w,h) self.width=w;self.height=h end
    function f:SetWidth(w) self.width=w end
    function f:SetHeight(h) self.height=h end
    function f:GetWidth() return self.width end
    function f:GetHeight() return self.height end
    function f:GetStringHeight() return 16 end
    function f:GetStringWidth() return #self.text*8 end
    function f:Show() self.shown=true end
    function f:Hide() self.shown=false end
    function f:IsShown() return self.shown end
    function f:CreateFontString() return object("FontString",nil,self) end
    function f:CreateTexture() return object("Texture",nil,self) end
    frames[#frames+1]=f;return f
end
CreateFrame=object;UIParent=object("Frame");GameTooltip=object("Tooltip")
C_Timer={After=function(_,fn) timers[#timers+1]=fn end,NewTimer=function() return {Cancel=noop} end}
local function drain() local queued=timers;timers={};for _,fn in ipairs(queued) do fn() end end
local ns={Access={Allows=function(min) return level~=nil and level>=min end},PrintDebug=noop}
ns.Subscribe=function(event,key,fn)
    assert(event=="ACCESS_CHANGED" or event=="SELECTION_GO_CHANGED" or event=="RP_LAYERS_READ")
    listeners[event..key]=fn
end
local function access(value)
    local previous=level;level=value
    for key,fn in pairs(listeners) do if key:find("ACCESS_CHANGED",1,true)==1 then fn(level,previous) end end
end
local function load(path) assert(loadfile(ROOT.."/Addons/"..path))("NobleNextGM",ns) end
if SCENARIO=="completion" then
    local completions,previous=0,0
    ns.CommandDefinitions={Complete=function() completions=completions+1;return {".gobject add 1",".gobject add 2"} end,
        GetRoots=function() return {"gobject"} end}
    ChatFrame1EditBox=object("EditBox");ChatFrame1EditBox:SetText(".gobject a")
    ChatEdit_CustomTabPressed=function() previous=previous+1;return "original" end
    load("NobleNextGM/Core/ChatCompletion.lua")
    assert(ChatEdit_CustomTabPressed(ChatFrame1EditBox)==true and completions==1)
    assert(NobleNextChatCompletionPopup:IsShown())
    access(1);assert(not NobleNextChatCompletionPopup:IsShown())
    ChatFrame1EditBox:SetText(".gobject a")
    assert(ChatEdit_CustomTabPressed(ChatFrame1EditBox)=="original" and completions==1 and previous==1)
    ChatFrame1EditBox.scripts.OnTextChanged(ChatFrame1EditBox,true)
    assert(not NobleNextChatCompletionPopup:IsShown())
    access(nil);assert(ChatEdit_CustomTabPressed(ChatFrame1EditBox)=="original")
    access(2);assert(ChatEdit_CustomTabPressed(ChatFrame1EditBox)==true and completions==2)
elseif SCENARIO=="poi" then
    local world,mini={},{ }
    local pins={AddWorldMapIconWorld=function(_,_,button) world[button]=true end,
        AddMinimapIconWorld=function(_,_,button) mini[button]=true end,
        RemoveWorldMapIcon=function(_,_,button) world[button]=nil end,
        RemoveMinimapIcon=function(_,_,button) mini[button]=nil end}
    LibStub=function() return pins end
    ns.PoiApplyColoredIcon=noop;ns.PoiTypeLabel=function() return "Type" end
    ns.PoiOwnerDisplay=function() return "Owner" end;ns.PoiFormatDescription=function(text) return text end
    POI_Cache={["1"]={id=1,map=0,x=10,y=20,name="POI",desc="Description"}}
    load("NobleNextGM/GM/POI/MapPins.lua")
    ns.PoiMapPins.RedrawAll();local button=next(world);assert(button and next(mini))
    button.scripts.OnClick();assert(NNPoiDetailFrame:IsShown())
    access(nil);assert(next(world)==nil and next(mini)==nil and not NNPoiDetailFrame:IsShown())
    button.scripts.OnClick();button.scripts.OnEnter();assert(not NNPoiDetailFrame:IsShown() and not GameTooltip:IsShown())
    ns.PoiMapPins.RedrawAll();assert(next(world)==nil)
    access(0);assert(next(world) and next(mini), "public POIs must be visible to players")
    local calls,sends,allowSend=0,0,false
    ns.PoiEditor={}
    ns.PoiSync={ApplyDelta=function() calls=calls+1 end};ns.PoiParsePacket=function() return {} end
    ns.RunGmCommand=function() sends=sends+1;return allowSend end
    local onPacket
    ns.RegisterAddonPrefix=function(prefix, callback) assert(prefix=="RPC_POI_INFO");onPacket=callback end
    ns.RegisterSlashCommand=noop;ns.RegisterModule=noop
    UnitGUID=function() return "player" end
    load("NobleNextGM/GM/POI/Init.lua");drain();assert(sends==1)
    allowSend=true;assert(ns.PoiRequestSyncFromAddon()==true and sends==2,"denied first send must not latch sync")
    assert(ns.PoiRequestSyncFromAddon()==false and sends==2)
    onPacket("RPC_POI_INFO","row");assert(calls==1)
    access(nil);onPacket("RPC_POI_INFO","row");assert(calls==1)
    access(0);drain();assert(sends==3,"access regain requests one fresh sync")
    -- Repeat ACCESS_CHANGED while already allowed must not re-spam .poi sync.
    access(2);drain();assert(sends==3,"redundant access confirmation must not re-run .poi sync")
    -- Coalesced POI delta burst: 50 packets in a burst must flush RedrawAll/UpdateListFromCache only once.
    load("NobleNextGM/GM/POI/Cache.lua")
    load("NobleNextGM/GM/POI/Sync.lua")
    local redraws,listUpdates=0,0
    local origRedraw=ns.PoiMapPins.RedrawAll
    ns.PoiMapPins.RedrawAll=function() redraws=redraws+1; origRedraw() end
    ns.PoiEditor.UpdateListFromCache=function() listUpdates=listUpdates+1 end
    local framesBefore=#frames
    for i=1,50 do
        ns.PoiSync.ApplyDelta({id=i,map=0,x=i*20,y=i*20,name="POI "..i,desc="Desc"})
    end
    assert(redraws==0 and listUpdates==0,"burst packets must coalesce before timer flush")
    drain()
    assert(redraws==1 and listUpdates==1 and ns.PoiCache.Count()==50,"entire 50-POI burst flushes in a single pass")
    local framesAfterFirst=#frames
    ns.PoiMapPins.RedrawAll()
    assert(#frames==framesAfterFirst,"MapPins must pool and reuse pin Button frames across redraws")
elseif SCENARIO=="selection" then
    local groupUpdates,commands,kind={},0,nil
    LibStub=function(name) assert(name=="NobleNextLib-1.0");return {Runtime=ns} end
    ns.Emit=function(event,...)
        for key,fn in pairs(listeners) do if key:find(event,1,true)==1 then fn(...) end end
    end
    ns.GobGroupPanel={SetObjectGuid=function(id) groupUpdates[#groupUpdates+1]={id=id} end}
    ns.RegisterAddonPrefix=noop;ns.RegisterSlashCommand=noop;ns.RegisterModule=noop
    ns.Util={IsSelfSender=function() return true end}
    ns.ChatActions={RegisterKind=function(name,definition) assert(name=="gob");kind=definition end,
        IsAllowed=function() return ns.Access.Allows(2) end}
    ns.EnqueueCommand=function() commands=commands+1;return 1 end
    ns.RunGmCommand=function() commands=commands+1;return true end
    ns.AIOHandle=function() commands=commands+1;return true end
    load("NobleNextLib/Core/Util.lua")
    load("NobleNextLib/Core/SelectionContext.lua")
    load("NobleNextGM/GM/GobGroup/Init.lua")
    load("NobleNextGM/GM/GobMover/Init.lua")
    load("NobleNextGM/GM/ChatActions/Kinds/Gob.lua")
    ns.SelectionContext.RememberNearNpc({guid="42",layers="1"})
    ns.Emit("RP_LAYERS_READ","creature","42","0","2+3")
    assert(ns.SelectionContext.GetNearNpcLayers(ns.SelectionContext.GetNearNpcs()[1])=="2+3")
    assert(#groupUpdates==0 and commands==0,"layer updates must not select or move a GO with the same spawn id")
    kind.handle("sel","42","123")
    assert(commands==1 and NobleNextGobMover.GetTarget()==0 and ns.SelectionContext.GetGo()==nil)
    assert(NobleNextGobMover.SetTarget("42","Gate","0",123,1))
    assert(groupUpdates[#groupUpdates].id==42 and ns.SelectionContext.GetGo().guid==42)
    kind.handle("sel","43","456")
    kind.handle("sel","44","789")
    assert(not NobleNextGobMover.SetTarget("43","Late","0",456,2))
    assert(NobleNextGobMover.GetTarget()==0 and ns.SelectionContext.GetGo()==nil)
    assert(NobleNextGobMover.SetTarget("44","New","0",789,3))
    assert(groupUpdates[#groupUpdates].id==44 and ns.SelectionContext.GetGo().guid==44 and commands==3)
    ns.SelectionContext.ClearGo()
    assert(groupUpdates[#groupUpdates].id==nil)
    local n=#groupUpdates
    access(1);ns.SelectionContext.SetGo(55,123,"DM")
    assert(#groupUpdates==n,"a demoted GM must not update the hidden GM group panel")
elseif SCENARIO=="lod" then
    local phase,group,selected=0,0,false
    ns.Phases={GetCurrent=function() phase=phase+1 end}
    ns.GobGroupPanel={RequestAvailability=function() group=group+1 end,SetObjectGuid=function(id) selected=id end}
    ns.RegisterAddonPrefix=noop;ns.RegisterSlashCommand=noop;ns.RegisterModule=noop
    ns.Util={IsSelfSender=function() return true end}
    IsLoggedIn=function() return true end
    load("NobleNextDM/GM/Phase/Init.lua");load("NobleNextGM/GM/GobGroup/Init.lua")
    drain();assert(phase==1 and group==1,"LoD initialization does not depend on a future login event")
    listeners["SELECTION_GO_CHANGEDgm.gobgroup-selection"]({guid=42});assert(selected==42)
    listeners["SELECTION_GO_CHANGEDgm.gobgroup-selection"](nil);assert(selected==nil)
else error("unknown scenario") end
