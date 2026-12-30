-- Real CHAT_MSG_SYSTEM filter/dispatcher, GO parser and SelectionContext event.
local filters,callbacks,frames,hooks,listeners,commands,updates,linkCallbacks={},{},{},{},{},{},{},{}
local clock,level=10,2
local function noop() end
GetTime=function() return clock end
UIParent={}
CreateFrame=function()
    local f={events={}}
    function f:RegisterEvent(event) self.events[event]=true end
    function f:SetScript(event,fn) self[event]=fn end
    function f:UnregisterAllEvents() self.events={} end
    frames[#frames+1]=f;return f
end
C_Timer={After=noop}
local function installChatAPI()
    ChatFrameUtil={AddMessageEventFilter=function(event,fn)
        assert(event=="CHAT_MSG_SYSTEM");filters[#filters+1]=fn
    end}
    -- 12.1.5: hyperlink hover arrives through EventRegistry callbacks; the
    -- ChatFrame_OnHyperlinkEnter/Leave globals no longer exist.
    EventRegistry={RegisterCallback=function(_,event,fn,owner)
        linkCallbacks[event]=linkCallbacks[event] or {}
        linkCallbacks[event][owner]=fn
        if event=="SetItemRef" then callbacks[#callbacks+1]={fn=fn,owner=owner} end
        return owner
    end,UnregisterCallback=function(_,event,owner)
        local byOwner=linkCallbacks[event]
        if byOwner then byOwner[owner]=nil end
    end,TriggerEvent=function(_,event,...)
        for owner,fn in pairs(linkCallbacks[event] or {}) do fn(owner,...) end
    end}
end
if SCENARIO~="late_registration" then installChatAPI() end
hooksecurefunc=function(name,fn) hooks[name]=hooks[name] or {};table.insert(hooks[name],fn) end
GameTooltip={shown=false,SetOwner=noop,ClearLines=noop,AddLine=noop,
    Show=function(self) self.shown=true end,Hide=function(self) self.shown=false end}
StaticPopupDialogs={};StaticPopup_Show=function(name) assert(StaticPopupDialogs[name]) end
DELETE="Delete";CANCEL="Cancel"
local ns={Access={Allows=function(minimum) return level~=nil and level>=minimum end},
    RegisterAddonPrefix=noop,RegisterSlashCommand=noop,RegisterModule=noop,
    Util={IsSelfSender=function() return true end},Print=noop,PrintError=noop,
    EnqueueCommand=function(cmd)
        -- Mirror Core/CommandQueue -> normalizeGmCommand: the wire command is
        -- a canonical GM command with exactly one leading dot.
        cmd=tostring(cmd):match("^%s*(.-)%s*$"):gsub("^[%./]+","")
        commands[#commands+1]="."..cmd
        return #commands
    end,
    GobGroupPanel={SetObjectGuid=function(id) updates[#updates+1]=id end}}
ns.Subscribe=function(event,key,fn) listeners[event..":"..key]={event=event,fn=fn} end
ns.Emit=function(event,...)
    for _,record in pairs(listeners) do if record.event==event then record.fn(...) end end
end
local function access(value) local old=level;level=value;ns.Emit("ACCESS_CHANGED",value,old) end
LibStub=function(name) assert(name=="NobleNextLib-1.0");return {Runtime=ns} end
local function load(path) assert(loadfile(ROOT.."/Addons/"..path))("NobleNextGM",ns) end
load("NobleNextLib/Core/Util.lua")
load("NobleNext/Core/ActionColors.lua")
load("NobleNextLib/Core/SelectionContext.lua")
load("NobleNextGM/GM/GobGroup/Init.lua")
load("NobleNextGM/GM/GobMover/Init.lua")
local files={"Registry.lua","Kinds/Gob.lua","Kinds/Item.lua","Kinds/Npc.lua","Kinds/Phase.lua","Init.lua"}
local function loadActions() for _,name in ipairs(files) do load("NobleNextGM/GM/ChatActions/"..name) end end
loadActions()
local function message(text,lineID)
    assert(#filters==1)
    -- Real documented payload: text, playerName, languageName, channelName,
    -- playerName2, specialFlags, zoneChannelID, channelIndex, channelBaseName,
    -- languageID, lineID, guid, bnSenderID, ...
    local suppressed,rewritten=filters[1]({},"CHAT_MSG_SYSTEM",text,"","","","","",0,0,"",0,lineID,"",0,false,false,false,false)
    assert(suppressed==false);return rewritten
end
local function click(link)
    assert(#callbacks==1);callbacks[1].fn(callbacks[1].owner,link,"label","LeftButton",{})
end
local function enterHyperlink(link,text)
    assert(linkCallbacks["ChatFrame.OnHyperlinkEnter"],"hyperlink enter callback must be registered")
    EventRegistry:TriggerEvent("ChatFrame.OnHyperlinkEnter",{},link,text or link,{})
end
local function leaveHyperlink()
    EventRegistry:TriggerEvent("ChatFrame.OnHyperlinkLeave",{})
end
local row="[world/expansion06/doodads/6hu_barracks_prisondoor01.m2] GUID: 11801075 ID: 9360394"
local whole="Selected object:\n"..row.."\nPhase: 0"
local linked="|Hgameobject:11801075|h[Prison Door]|h GUID: 11801075 ID: 9360394"
local function actions(text) return text:find("addon:NobleNext:gob:sel:11801075:9360394",1,true) end
if SCENARIO=="native_color_target" then
    local label
    NobleNextGobMover._nameLabel={SetText=function(_,text) label=text end}
    local header="Selected object:"
    local nativeRow="|cffffffff|Hgameobject:220134|h[Weller's Arsenal]|h|r GUID: 220134 ID: 197121"
    local native=header.."\n"..nativeRow.."\nX: 1 Y: 2 Z: 3 MapId: 0\nOrientation: 0\nPhaseId 0\nPhaseGroup 0"
    local rewritten=message(native,200)
    assert(rewritten:sub(1,#native)==native,"native colors and hyperlink markup must remain unchanged")
    assert(rewritten:find("addon:NobleNext:gob:sel:220134:197121",1,true))
    local selected=ns.SelectionContext.GetGo()
    assert(selected.guid==220134 and selected.entry==197121 and selected.name=="Weller's Arsenal")
    assert(NobleNextGobMover.GetTarget()==220134 and label:find("Weller's Arsenal",1,true)
        and label:find("220134",1,true),"native target response must update the actual GobMover label")
    assert(#updates==1 and #commands==0)
    assert(message(native,200)==rewritten and #updates==1,"multiple chat frames cannot duplicate the selection")
    message(header,201);message(nativeRow,202)
    assert(#updates==2 and NobleNextGobMover.GetTarget()==220134,"split native colored hyperlink is a target record")
    message("|cff00ff00Selected object:|r",203)
    message("|cffffffff[Weller's Arsenal]|r",204)
    message("|cffffffffGUID: 220134 ID: 197121|r",205)
    assert(#updates==3 and ns.SelectionContext.GetGo().name=="Weller's Arsenal")
    local unrelated={
        "|cffffffff999 (Entry: 100) - |Hgameobject:999|h[Near object]|h|r",
        "|cffffffff|Hcreature:999|h[Guard]|h|r GUID: 999 ID: 100",
        "|cffffffffAdd Game Object '100' GUID: 999|r",
    }
    for i,other in ipairs(unrelated) do
        message(header,210+i*3);message(other,211+i*3)
        message(header.."\n"..other,212+i*3)
        assert(#updates==3 and NobleNextGobMover.GetTarget()==220134,
            "stripping colors must not let near/add/NPC output become an implicit GO selection")
    end
    assert(#commands==0,"parsing target output cannot send a world command")
elseif SCENARIO=="multiline" then
    local rewritten=message(whole,101)
    local layers
    ns.PhaseLayers={Open=function(kind,id) layers={kind,id} end}
    click(assert(rewritten:match("|H(addon:NobleNext:gob:layers:[^|]+)|h")))
    assert(layers[1]=="gameobject" and layers[2]=="11801075")
    assert(actions(rewritten) and rewritten:find("gob:add:11801075:9360394",1,true))
    assert(#updates==1 and updates[1]==11801075 and #commands==0)
    local selected=ns.SelectionContext.GetGo()
    assert(selected.guid==11801075 and selected.entry==9360394 and selected.name:find("prisondoor01.m2",1,true))
    assert(NobleNextGobMover.GetTarget()==11801075)
    assert(message(whole,101)==rewritten and #updates==1,"multiple chat frames cannot duplicate selection side effects")
    assert(message(rewritten,101)==rewritten and #updates==1,"already rewritten messages are idempotent")
    message(whole,102);assert(#updates==2 and #commands==0,"a separate identical target command remains usable")
    local withLink="Selected object:\n"..linked
    assert(actions(message(withLink,103)) and #updates==3)
    NobleNextGobMover.SetTarget(42,"AIO target",7)
    local id,name,phase=NobleNextGobMover.GetTarget()
    assert(id==42 and name=="AIO target" and phase==7 and #updates==3,"existing AIO SetTarget remains separate and working")
elseif SCENARIO=="split" then
    assert(message("Selected object:",1)=="Selected object:")
    message("Selected object:",1)
    assert(actions(message(row,2)) and #updates==1)
    message(row,2);assert(#updates==1)
    message("Selected object:",3)
    message("[Prison Door]",4)
    assert(actions(message("GUID: 11801075 ID: 9360394",5)) and #updates==2)
    assert(ns.SelectionContext.GetGo().name=="Prison Door")
    message("Selected object:",6)
    assert(actions(message(linked,7)) and #updates==3)
    assert(actions(message(linked,8)) and #updates==3,"unselected hyperlink details have buttons but no implicit selection")
elseif SCENARIO=="context_bounds" then
    assert(message(row,1)==row,"bare GUID/ID must not be mistaken for a GO without its selected-object header")
    message("Selected object:",2);clock=clock+1.01
    assert(message(row,3)==row and #updates==0,"split context expires")
    message("Selected object:",4);message("Other system notice",5)
    assert(message(row,6)==row,"unrelated output consumes the bounded context")
    message("Selected object:",7);message("[One name]",8);message("[Second name]",9)
    assert(message(row,10)==row,"only one optional name line is accepted")
    message("Selected object:",11)
    local npc="|Hcreature:11801075|h[Guard]|h GUID: 11801075 ID: 9360394"
    local npcResult=message(npc,12)
    assert(npcResult:find("addon:NobleNext:npc:",1,true) and not npcResult:find("addon:NobleNext:gob:",1,true))
    assert(message(row,13)==row and #updates==0)
    local nearNpc="11801075 (Entry: 9360394) - |Hcreature:11801075|h[Guard]|h"
    local nearResult=message(nearNpc,14)
    assert(nearResult:find("addon:NobleNext:npc:",1,true) and not nearResult:find("addon:NobleNext:gob:",1,true)
        and #updates==0,"NPC hyperlink rows retain NPC actions, never GO actions")
    issecretvalue=function(value) return value=="secret" or value==777 end
    assert(message("secret",15)=="secret" and #updates==0)
    local hiddenIDResult=message(whole,777)
    assert(actions(hiddenIDResult) and #updates==1)
    assert(message(whole,777)==hiddenIDResult and #updates==1,"opaque lineID falls back to a bounded message cache")
elseif SCENARIO=="npc_info" then
    local raw="Creature name: Stormwind Citizen [GUID: 17001]"
    local created=message(raw,100)
    assert(created:sub(1,#raw)==raw and message(raw,100)==created)
    local original=ns.SelectionContext.GetNearNpcs()[1]
    assert(original.name=="Stormwind Citizen" and original.guid==17001)
    local labels={sel="ff57d8ff[Выбрать]",move="ffffd166[К себе]",go="ffffd166[Телепорт]",
        del="ffff6565[Удалить]",info="ff57d8ff[Сведения]",layers="ff78afff[Слои]"}
    for action,label in pairs(labels) do
        assert(created:find("|Haddon:NobleNext:npc:"..action..":17001|h|c"..label.."|r|h",1,true), action)
    end
    enterHyperlink("addon:NobleNext:npc:info:17001")
    assert(GameTooltip.shown)
    leaveHyperlink()
    assert(not GameTooltip.shown)
    local other="Creature name: "..string.rep("Горожанин ",15).."[GUID: 18446744073709551615, variation: 2]"
    local wide=message(other,101)
    assert(wide:sub(1,#other)==other and wide:find("npc:info:18446744073709551615|h",1,true))
    local go="Add Game Object '12' |Hgameobject:41|h[Creature name: Guard]|h [GUID: 41]"
    local object=message(go,102)
    assert(object:find("gob:info:41:12|h|cff57d8ff[Сведения]",1,true) and not object:find("npc:",1,true))
    assert(#commands==0)
    local targetGUID
    UnitExists=function(unit) assert(unit=="target");return targetGUID~=nil end
    UnitGUID=function() return targetGUID end
    UnitName=function() return "Стражник" end
    local near=message("11801075 (Entry: 9360394) - |Hcreature:11801075|h[Guard]|h [RP phase: 7] [RP Layers: 1+2]",1)
    local cached=ns.SelectionContext.GetNearNpcs()[1]
    assert(ns.SelectionContext.GetNearNpcLayers(cached)=="1+2" and not cached.layers)
    ns.Emit("RP_LAYERS_READ","creature","11801075","7","32")
    assert(ns.SelectionContext.GetNearNpcLayers(cached)=="32")
    ns.SelectionContext.SetNpc("18446744073709551615",1,"Guard")
    assert(ns.SelectionContext.GetNpc().guid=="18446744073709551615")
    click(assert(near:match("|H(addon:NobleNext:npc:info:[^|]+)|h")))
    assert(commands[1]==".npc info 11801075")
    local info=message("NN_NPC_INFO:9360394:12345:11801075",2)
    assert(info:find("|cff66e58b[Создать]",1,true) and info:find("|cffc59aff[Морф]",1,true)
        and info:find("|cff78afff[Слои]",1,true))
    local spawn=assert(info:match("|H(addon:NobleNext:npc:spawn:[^|]+)|h"))
    local morph=assert(info:match("|H(addon:NobleNext:npc:morph:[^|]+)|h"))
    local temporary=message("NN_NPC_INFO:1:2:0",3)
    assert(not temporary:find("npc:layers:",1,true))
    local layers
    ns.PhaseLayers={Open=function(kind,id) layers={kind,id} end}
    click(assert(info:match("|H(addon:NobleNext:npc:layers:[^|]+)|h")))
    assert(layers[1]=="creature" and layers[2]=="11801075")
    assert(temporary:find("[Морф]",1,true))
    click(morph)
    assert(#commands==1)
    targetGUID="Creature-1"
    StaticPopupDialogs.NOBLENEXT_NPCCHAT_MORPH.OnAccept()
    assert(#commands==1,"changing the target must invalidate the pending morph")
    clock=clock+1
    ns.CommandQueue={GetPendingCount=function() return 1 end}
    click(morph)
    StaticPopupDialogs.NOBLENEXT_NPCCHAT_MORPH.OnAccept()
    assert(#commands==1,"do not send a target-dependent command behind an outstanding request")
    ns.CommandQueue=nil
    clock=clock+1
    click(morph)
    StaticPopupDialogs.NOBLENEXT_NPCCHAT_MORPH.OnAccept()
    assert(commands[2]==".morph 12345")
    click(spawn)
    assert(#commands==2)
    local accept=StaticPopupDialogs.NOBLENEXT_NPCCHAT_SPAWN.OnAccept
    accept();accept()
    assert(#commands==3 and commands[3]==".npc add 9360394")
    assert(message("NN_NPC_INFO:1:0:2",4)=="NN_NPC_INFO:1:0:2")
    local lookup=message("1723 - |Hcreature_entry:1723|h[Citizen]|h",5)
    local create=assert(lookup:match("|H(addon:NobleNext:npc:add:[^|]+)|h"))
    click(create)
    assert(#commands==3 and lookup:find("|cff66e58b[Создать]",1,true))
    StaticPopupDialogs.NOBLENEXT_NPCCHAT_SPAWN.OnCancel()
    StaticPopupDialogs.NOBLENEXT_NPCCHAT_SPAWN.OnAccept()
    local delete=assert(created:match("|H(addon:NobleNext:npc:del:[^|]+)|h"))
    click(delete)
    local remove=StaticPopupDialogs.NOBLENEXT_NPCCHAT_DELETE.OnAccept
    access(1)
    accept();click(morph)
    access(2)
    remove();click(create)
    assert(#commands==3)
    local fresh=message(raw,6)
    click(assert(fresh:match("|H(addon:NobleNext:npc:info:[^|]+)|h")))
    assert(commands[4]==".npc info 17001")
    click("addon:NobleNext:npc:sel:17001")
    assert(ns.SelectionContext.GetNpc().guid==17001)
    click("addon:NobleNext:npc:move:17001")
    click("addon:NobleNext:npc:go:17001")
    assert(commands[5]==".npc move 17001" and commands[6]==".go creature 17001")
    click("addon:NobleNext:npc:del:17001")
    local confirmed=StaticPopupDialogs.NOBLENEXT_NPCCHAT_DELETE.OnAccept
    confirmed();confirmed()
    assert(commands[7]==".npc delete 17001")
    clock=clock+121
    click("addon:NobleNext:npc:move:17001")
    click("addon:NobleNext:npc:go:17999")
    assert(#commands==7)
elseif SCENARIO=="unrelated_go_rows" then
    local rows={
        "11801075 (Entry: 9360394) - |Hgameobject:11801075|h[Near object]|h",
        "11801075 - |Hgameobject:11801075|h[List object]|h ID: 9360394",
        "Add Game Object '9360394' GUID: 11801075",
    }
    for i,other in ipairs(rows) do
        message("Selected object:",i*10)
        local result=message(other,i*10+1)
        assert(result:find("addon:NobleNext:gob:",1,true) and #updates==0,"unrelated GO rows keep buttons but cannot consume a target header")
        assert(message(row,i*10+2)==row,"unrelated actionable GO output clears the pending selected context")
        message("Selected object:\n"..other,i*10+3)
        assert(#updates==0,"a combined header must also contain the exact target-record shape")
    end
    message("Selected object:",100)
    assert(actions(message(row,101)) and #updates==1,"the actual target record remains selectable")
elseif SCENARIO=="access_and_clicks" then
    local link=assert(message(linked,10):match("|H(addon:NobleNext:gob:add:[^|]+)|h"))
    click(link)
    local create=assert(StaticPopupDialogs.NOBLENEXT_GOBCHAT_ADD)
    click(link);assert(#commands==0 and StaticPopupDialogs.NOBLENEXT_GOBCHAT_ADD==create)
    create.OnAccept();create.OnAccept()
    assert(#commands==1 and commands[1]==".gobject add 9360394",
        "chat actions must send the canonical dotted server command")
    clock=clock+0.1;click(link);assert(#commands==1)
    StaticPopupDialogs.NOBLENEXT_GOBCHAT_ADD.OnAccept();assert(#commands==2)
    clock=clock+0.1;click("addon:NobleNext:gob:del:11801075:9360394")
    local accept=StaticPopupDialogs.NOBLENEXT_GOBCHAT_DELETE.OnAccept
    enterHyperlink(link);assert(GameTooltip.shown,"12.1.5 EventRegistry hover must show the GO tooltip")
    message("Selected object:",1);access(1);assert(not GameTooltip.shown)
    assert(message(whole,2)==whole)
    click(link);ns.GobChat.HandleGobAction("sel","11801075","9360394");accept()
    enterHyperlink(link)
    assert(#commands==2 and #updates==0 and not GameTooltip.shown,"revocation fences stale buttons, delete confirmation and direct legacy handlers")
    access(nil);assert(message(whole,3)==whole)
    access(2);assert(message(row,4)==row,"a pre-revocation split header is not revived")
    local old=StaticPopupDialogs.NOBLENEXT_GOBCHAT_ADD
    click(link);assert(#commands==2 and StaticPopupDialogs.NOBLENEXT_GOBCHAT_ADD==old)
    assert(actions(message(whole,5)) and #updates==1)
    click("addon:NobleNext:gob:del:11801075:9360394")
    local stale=StaticPopupDialogs.NOBLENEXT_GOBCHAT_DELETE
    ns.SelectionContext.SetGo("42","123","Другой объект")
    stale.OnAccept();assert(#commands==2,"selection changes invalidate an open confirmation")
    for _,frame in ipairs(frames) do
        if frame.events.PLAYER_LEAVING_WORLD then frame.OnEvent(frame,"PLAYER_LEAVING_WORLD") end
    end
    clock=clock+0.1;click(link)
    assert(StaticPopupDialogs.NOBLENEXT_GOBCHAT_ADD==old,"old links cannot cross world transitions")
    GameTooltip.shown=true;leaveHyperlink()
    assert(GameTooltip.shown,"leaving an unrelated hyperlink must not hide another tooltip")
elseif SCENARIO=="registration" then
    loadActions();loadActions()
    assert(#filters==1 and #callbacks==1 and #ns.ChatActions._order==4)
    local owners=0
    for _ in pairs(linkCallbacks["ChatFrame.OnHyperlinkEnter"]) do owners=owners+1 end
    assert(owners==1 and next(linkCallbacks["ChatFrame.OnHyperlinkLeave"]),"one tooltip callback per EventRegistry event")
    message(whole,1);assert(#updates==1)
    click("addon:NobleNext:gob:add:11801075:9360394");assert(#commands==0)
    StaticPopupDialogs.NOBLENEXT_GOBCHAT_ADD.OnAccept();assert(#commands==1)
    enterHyperlink("addon:NobleNext:gob:sel:11801075:9360394");assert(GameTooltip.shown)
    leaveHyperlink();assert(not GameTooltip.shown)
elseif SCENARIO=="late_registration" then
    assert(#filters==0 and #callbacks==0 and not ns.ChatActions._chatFilterRegistered and not ns.ChatActions._linkHandlerRegistered)
    loadActions();installChatAPI()
    assert(ns.ChatActions._gobTooltipFrame,"tooltip registration must retry while EventRegistry is missing")
    for _,frame in ipairs(frames) do if frame.events.ADDON_LOADED then frame.OnEvent(frame,"ADDON_LOADED","Blizzard_ChatFrame") end end
    loadActions();assert(#filters==1 and #callbacks==1)
    assert(next(ns.ChatActions._registrationFrame.events)==nil)
    assert(next(ns.ChatActions._gobTooltipFrame.events)==nil,"tooltip retry frame releases its events")
    assert(linkCallbacks["ChatFrame.OnHyperlinkEnter"] and next(linkCallbacks["ChatFrame.OnHyperlinkEnter"]))
    assert(actions(message(whole,1)) and #updates==1)
    enterHyperlink("addon:NobleNext:gob:sel:11801075:9360394");assert(GameTooltip.shown)
else error(SCENARIO) end
