local function source(path)
    local file=assert(io.open(ROOT.."/"..path,"rb"))
    local text=file:read("*a"); file:close(); return text
end

-- Loads the AIO client with a 12.1.5-like client API surface.
-- Returns the created frames and the registered addon message prefixes.
local function loadAio()
    local frames,registered={},{}
    SlashCmdList={}; StaticPopupDialogs={}; YES="yes"; NO="no"
    GetTime=function() return 0 end
    GetBuildInfo=function() return "12.1.5","70575","",120105 end
    UnitName=function() return "Tester" end
    strsplit=function(_,s) return s:match("^[^-]+") end
    LibStub=function() return {} end
    C_ChatInfo={RegisterAddonMessagePrefix=function(prefix) registered[prefix]=true end}
    CreateFrame=function()
        local f={events={},scripts={}}
        function f:RegisterEvent(e) self.events[e]=true end
        function f:SetScript(e,fn) self.scripts[e]=fn end
        frames[#frames+1]=f;return f
    end
    for _,path in ipairs({"queue.lua","Dep_Smallfolk/smallfolk.lua","lualzw-zeros/lualzw.lua","AIO.lua"}) do
        assert(loadfile(ROOT.."/Addons/AIO_Client/"..path))()
    end
    for _,f in ipairs(frames) do
        if f.events.ADDON_LOADED then f.scripts.OnEvent(f,"ADDON_LOADED","AIO_Client") end
    end
    assert(registered.SAIO,"incoming server prefix must be registered")
    return {frames=frames, registered=registered}
end

local function aioReceiver(frames)
    for _,f in ipairs(frames) do if f.events.CHAT_MSG_ADDON then return f end end
end

-- Loads a 12.1.5-shaped client surface, pristine upstream MogIt function bodies
-- extracted from Addons/MogIt (the vendor files are never edited) and then
-- applies Addons/NobleNextCompat/Init.lua + Patches/MogIt.lua.
local function mogitBody(path, pattern)
    local file = assert(io.open(ROOT.."/Addons/NobleNextMogIt/"..path,"rb"))
    local text = file:read("*a"); file:close()
    text = text:gsub("\r\n","\n")
    local body = text:match(pattern)
    assert(body,"upstream pattern missing in "..path)
    return body
end

local function loadMogItCompat()
    local t = {
        requests={}, rootRegistrations={}, subcategoryRegistrations={},
        addedData={}, insertedLinks={}, chatEditLinks={}, urls={},
        appearanceSourceReads={}, sources={}, alternates={},
        categoryAppearances={}, appearanceSources={}, itemClasses={},
        cold={}, shift=false, control=false, failRequests=false,
    }
    t.sources[1001]={sourceID=1001,itemID=321,itemModID=0,visualID=51,categoryID=1,itemLink="item:321:0",isCollected=true}
    t.sources[1002]={sourceID=1002,itemID=777,itemModID=1,visualID=51,categoryID=1,itemLink="item:777:0",isCollected=true}
    t.alternates[51]={1001,1002}
    t.categoryAppearances[1]={{visualID=51,canDisplayOnPlayer=true}}
    t.appearanceSources[51]={{sourceID=1001,sourceType=1},{sourceID=1001,sourceType=1},{sourceID=1002,sourceType=2}}
    t.itemClasses[321]={4,5};t.itemClasses[777]={4,5};t.itemClasses[999]={2,5}

    local mog={
        L=setmetatable({},{__index=function(_,key) return key end}),
        db={profile={dressupPreview=false}},
        wishlist={db={}},
        tooltip={mod={}},
    }
    function mog:SetToLink(items) t.lastSetItems=items;return "item:set" end
    function mog:AddData(kind,id,field,value) t.addedData[#t.addedData+1]={kind=kind,id=id,field=field,value=value} end
    function mog:ShowURL(value,kind) t.urls[#t.urls+1]={value=value,kind=kind} end

    Enum={TransmogType={Appearance=0}}
    GENERAL="General"
    CollectionWardrobeUtil={GetSlotFromCategoryID=function(categoryType) t.lastCategoryType=categoryType;return 1 end}
    TransmogUtil={GetTransmogLocation=function(slot,transmogType,secondary)
        assert(type(secondary)=="boolean","12.1.5 transmog location uses a boolean secondary flag")
        assert(transmogType==0,"transmog location must use Enum.TransmogType.Appearance")
        t.lastLocation={slot=slot,secondary=secondary}
        return {slot=slot}
    end}
    C_TransmogCollection={
        GetAppearanceSourceInfo=function(source)
            t.appearanceSourceReads[source]=(t.appearanceSourceReads[source] or 0)+1
            return t.sources[source]
        end,
        GetSourceInfo=function(sourceID) return t.sources[sourceID] end,
        GetAllAppearanceSources=function(visualID) return t.alternates[visualID] or {} end,
        GetCategoryAppearances=function(categoryType)
            if t.availableAppearances==false then return nil end
            return t.categoryAppearances[categoryType] or {}
        end,
        GetAppearanceSources=function(visualID)
            if t.availableSources==false then return nil end
            return t.appearanceSources[visualID] or {}
        end,
    }
    local function instant(itemID)
        local classes=t.itemClasses[itemID]
        if not classes then return itemID end
        return itemID,"Armor","Cloth","INVTYPE_HEAD",nil,classes[1],classes[2]
    end
    C_Item={
        GetItemInfoInstant=function(itemID) return instant(itemID) end,
        GetItemInfo=function(item)
            local itemID=tonumber(item) or tonumber(tostring(item):match("item:(%d+)"))
            if t.cold[itemID] then return nil end
            local name=itemID==321 and "Hat" or itemID==777 and "Boots" or "Item"
            return name,"item:"..tostring(itemID)..":0",4,10,1,"Armor","Cloth",1,
                "Head",nil,0,4,5,1,0,0,false
        end,
        GetItemNameByID=function(itemID) return t.cold[itemID] and nil or "Item" end,
        GetItemIconByID=function(itemID) return "icon/"..tostring(itemID) end,
        RequestLoadItemDataByID=function(itemID)
            if t.failRequests then error("request rejected for "..tostring(itemID)) end
            t.requests[itemID]=(t.requests[itemID] or 0)+1
        end,
    }
    strmatch=string.match
    CreateFrame=function()
        local frame={scripts={},events={}}
        function frame:SetScript(key,fn) self.scripts[key]=fn end
        function frame:GetScript(key) return self.scripts[key] end
        function frame:RegisterEvent(key) self.events[key]=true end
        function frame:UnregisterEvent(key) self.events[key]=nil end
        function frame:Show() self.shown=true end
        function frame:Hide() self.shown=false end
        return frame
    end
    IsShiftKeyDown=function() return t.shift end
    IsControlKeyDown=function() return t.control end
    ChatFrameUtil={InsertLink=function(link) t.insertedLinks[#t.insertedLinks+1]=link end}
    ChatEdit_InsertLink=function(link) t.chatEditLinks[#t.chatEditLinks+1]=link end

    local libs={}
    local libStub={}
    function libStub:NewLibrary(major,minor)
        local lib=libs[major]
        if not lib then lib={major=major,minor=minor,cache={},queue={}};libs[major]=lib end
        return lib
    end
    function libStub:GetLibrary(major) return libs[major] end
    setmetatable(libStub,{__call=function(_,major) return libs[major] end})
    libs["CallbackHandler-1.0"]={New=function(_,target) return {Fire=function() end} end}
    LibStub=libStub

    -- Pristine upstream function bodies; nothing is read from a patched copy.
    local core=""
    for _,name in ipairs({"GetItemLinkFromSource","HasItem","AddTransmogCategoryCollection"}) do
        core=core..mogitBody("Core/Core.lua","(function mog:"..name..".-\nend)").."\n"
    end
    assert(load("local MogIt,mog=...;local L=mog.L;\n"..core))("MogIt",mog)
    assert(load("local MogIt,mog=...;local L=mog.L;\n"..mogitBody("Core/Templates.lua","(function mog%.Set_OnClick.-\n\tend)")))("MogIt",mog)
    assert(load("local MogIt,mog=...;local L=mog.L;\n"..mogitBody("Core/Options.lua","(function mog%.createOptions.-\nend)")))("MogIt",mog)
    assert(loadfile(ROOT.."/Addons/NobleNextMogIt/Libs/LibItemInfo-1.0/LibItemInfo-1.0.lua"))()

    MogIt=mog
    assert(loadfile(ROOT.."/Addons/NobleNextCompat/Init.lua"))()
    assert(loadfile(ROOT.."/Addons/NobleNextCompat/Patches/MogIt.lua"))()
    t.mog=mog
    t.compat=assert(_G.NobleNextCompat)
    return t
end

if SCENARIO=="aio" then
    local ctx=loadAio()
    local frames=ctx.frames
    local received={}
    AIO.RegisterEvent("probe",function(sender,value) received[#received+1]={sender,value} end)
    -- Eluna Player:SendAddonMessage includes prefix + tab in the message body.
    local packet="SAIO\t"..string.char(1,1)..AIO.Msg():Add("probe",42):ToString()
    local receiver=aioReceiver(frames)
    assert(receiver and not receiver.events.CHAT_MSG_SYSTEM and not receiver.events.BN_CHAT_MSG_ADDON)
    receiver.scripts.OnEvent(receiver,"CHAT_MSG_SYSTEM","message")
    receiver.scripts.OnEvent(receiver,"CHAT_MSG_ADDON","SAIO",packet,"WHISPER",nil)
    receiver.scripts.OnEvent(receiver,"CHAT_MSG_ADDON","CAIO",packet,"WHISPER","Tester-Realm")
    receiver.scripts.OnEvent(receiver,"CHAT_MSG_ADDON","SAIO",packet,"WHISPER","Other-Realm")
    assert(#received==0)
    receiver.scripts.OnEvent(receiver,"CHAT_MSG_ADDON","SAIO",packet,"WHISPER","Tester-Realm")
    assert(#received==0,"application packets wait for the server initialization")
    local init="SAIO\t"..string.char(1,1)..AIO.Msg():Add("AIO","Init",AIO.GetVersion(),0,{},{}):ToString()
    receiver.scripts.OnEvent(receiver,"CHAT_MSG_ADDON","SAIO",init,"WHISPER","Tester-Realm")
    assert(#received==1 and received[1][2]==42)
elseif SCENARIO=="aio_hardening" then
    local ctx=loadAio()
    local frames=ctx.frames
    local receiver=assert(aioReceiver(frames),"AIO must register a CHAT_MSG_ADDON receiver")
    local aioFrame
    for _,f in ipairs(frames) do
        if f.events.ADDON_LOADED and f.events.PLAYER_LOGIN and f.events.PLAYER_REGEN_ENABLED then aioFrame=f end
    end
    assert(aioFrame,"AIO must observe PLAYER_LOGIN and PLAYER_REGEN_ENABLED")
    assert(aioFrame.scripts.OnUpdate,"AIO must start a bounded init request retry timer")
    assert(not aioFrame.events.CHAT_MSG_ADDON,"the retry timer frame must stay the event frame")

    local realprint=print
    local chat={}
    print=function(...)
        local out={}
        for i=1,select('#',...) do out[i]=tostring(select(i,...)) end
        chat[#chat+1]=table.concat(out," ")
    end
    local function lastChat() return chat[#chat] or "" end
    local function countChat(needle)
        local n=0
        for i=1,#chat do if chat[i]:find(needle,1,true) then n=n+1 end end
        return n
    end
    local function tick(diff)
        local script=aioFrame.scripts.OnUpdate
        if script then script(aioFrame,diff) end
    end

    local sends={}
    local sendResult=0
    local lockdown=false
    local secret={}
    issecretvalue=function(value) return value==secret end
    Enum={SendAddonMessageResult={Success=0,InvalidPrefix=1,InvalidMessage=2,AddonMessageThrottle=3,
        InvalidChatType=4,NotInGroup=5,TargetRequired=6,InvalidChannel=7,ChannelThrottle=8,
        GeneralError=9,NotInGuild=10,AddOnMessageLockdown=11,TargetOffline=12}}
    C_ChatInfo.InChatMessagingLockdown=function() return lockdown end
    C_ChatInfo.SendAddonMessage=function(prefix,message,channel,target)
        sends[#sends+1]={prefix=prefix,message=message,channel=channel,target=target}
        return sendResult
    end

    -- (1) A secret UnitName must never be passed to C_ChatInfo.SendAddonMessage.
    UnitName=function() return secret end
    aioFrame.scripts.OnEvent(aioFrame,"PLAYER_LOGIN")
    tick(5)
    assert(#sends==0,"a secret player name must not be sent")

    -- (2) A plain name cached on PLAYER_LOGIN is used; Success == 0 is accepted
    -- even though 0 is truthy in Lua.
    UnitName=function() return "Tester" end
    aioFrame.scripts.OnEvent(aioFrame,"PLAYER_LOGIN")
    tick(5)
    assert(#sends==1,"a plain player name must be used for the init request")
    local first=sends[1]
    assert(first.prefix=="CAIO" and first.channel=="WHISPER" and first.target=="Tester")
    assert(first.message:sub(1,5)=="CAIO\t","init request must use the client prefix and tab")
    assert(countChat("failed after")==0 and countChat("locked down")==0,
        "Success == 0 must not be treated as a failure")

    -- (3) Chat messaging lockdown: nothing is sent and exactly one clear message.
    lockdown=true
    tick(60)
    assert(#sends==1,"a locked down client must not call SendAddonMessage")
    assert(countChat("locked down")==1,"lockdown must be reported exactly once")
    tick(1000)
    assert(#sends==1,"lockdown must stop the timer instead of spamming")
    assert(countChat("locked down")==1,"the lockdown message must not repeat")

    -- (4) Leaving combat re-arms the retry series.
    lockdown=false
    aioFrame.scripts.OnEvent(aioFrame,"PLAYER_REGEN_ENABLED")
    tick(5)
    assert(#sends==2,"leaving combat must retry the initialization request")

    -- (5) AddOnMessageLockdown (11) is a failure, unlike Success (0).
    sendResult=11
    SlashCmdList.AIO("retry")
    tick(5)
    assert(#sends==3,"AddOnMessageLockdown must be handled as a failure")
    assert(countChat("locked down")==2,"AddOnMessageLockdown must be reported")
    tick(1000)
    assert(#sends==3,"AddOnMessageLockdown must stop the retry timer")

    -- (6) A non-retryable failure is retried a bounded number of times, not forever.
    sendResult=9 -- GeneralError
    SlashCmdList.AIO("retry")
    local before=#sends
    for _=1,40 do tick(1000) end
    local attempts=#sends-before
    assert(attempts==10,"init retry must be capped, got "..attempts.." attempts")
    assert(countChat("failed after")==1,"exhaustion must be reported exactly once")
    tick(1000); tick(1000)
    assert(#sends==before+attempts,"an exhausted retry series must stay stopped")

    -- (7) The server Init reply stops the loop; /aio retry then refuses to resend.
    sendResult=0
    SlashCmdList.AIO("retry")
    tick(5)
    assert(#sends==before+attempts+1)
    local init="SAIO\t"..string.char(1,1)..AIO.Msg():Add("AIO","Init",AIO.GetVersion(),0,{},{}):ToString()
    receiver.scripts.OnEvent(receiver,"CHAT_MSG_ADDON","SAIO",init,"WHISPER","Tester-Realm")
    tick(1000)
    assert(#sends==before+attempts+1,"the server Init reply must stop the retry timer")
    assert(aioFrame.scripts.OnUpdate==nil,"the retry timer must be detached after initialization")
    SlashCmdList.AIO("retry")
    assert(countChat("already initialized")==1,"/aio retry after init must not resend")

    -- (8) AIO_ENABLE_TRACEBACK must not crash without the removed _ERRORMESSAGE
    -- global: a guarded geterrorhandler() is used, with print as the fallback.
    _ERRORMESSAGE=nil
    local handled={}
    geterrorhandler=function() return function(message) handled[#handled+1]=message end end
    AIO.RegisterEvent("explode",function() error("boom") end)
    SlashCmdList.AIO("trace") -- enable trace
    local packet="SAIO\t"..string.char(1,1)..AIO.Msg():Add("explode"):ToString()
    receiver.scripts.OnEvent(receiver,"CHAT_MSG_ADDON","SAIO",packet,"WHISPER","Tester-Realm")
    assert(#handled==1 and tostring(handled[1]):find("boom",1,true),
        "geterrorhandler must receive the client error")
    geterrorhandler=nil
    receiver.scripts.OnEvent(receiver,"CHAT_MSG_ADDON","SAIO",packet,"WHISPER","Tester-Realm")
    assert(lastChat():find("boom",1,true),"a missing geterrorhandler must fall back to print")
    print=realprint
elseif SCENARIO=="secrets" then
    -- NobleNextLib secret identity handling (12.1.5 SecretWhenUnitIdentityRestricted).
    local timers={}
    C_Timer={After=function(delay,callback) timers[#timers+1]={delay,callback} end}
    CreateFrame=function() return {RegisterEvent=function() end,SetScript=function() end} end
    SlashCmdList={}
    local registered={}
    C_ChatInfo={RegisterAddonMessagePrefix=function(prefix) registered[prefix]=true end}
    local secret={}
    issecretvalue=function(value) return value==secret end
    Enum={SendAddonMessageResult={Success=0,AddonMessageThrottle=3,GeneralError=9,
        AddOnMessageLockdown=11,TargetOffline=12}}
    UnitName=function() return "Tester" end
    UnitFullName=function() return "Tester","Realm" end
    local lib={Runtime={Util={},Events={}}}
    LibStub=function(major) assert(major=="NobleNextLib-1.0"); return lib end
    for _,path in ipairs({"Core/Events.lua","Core/AddonMessages.lua","Core/Phases.lua"}) do
        assert(loadfile(ROOT.."/Addons/NobleNextLib/"..path))()
    end
    local ns=lib.Runtime
    assert(ns.Phases and ns.Util.IsSelfSender,"NobleNextLib core must load")
    assert(ns.Util.IsSelfSender("Tester"),"a plain own name must be recognized")
    assert(ns.Util.IsSelfSender("Tester-Realm"),"name-realm must be recognized")
    assert(not ns.Util.IsSelfSender("Other-Realm"))
    assert(ns.Util.IsSelfSender(nil),"a server push without sender must stay accepted")

    local sends={}
    C_ChatInfo.SendAddonMessage=function(prefix,message,channel,target)
        sends[#sends+1]={prefix=prefix,message=message,channel=channel,target=target}
        return 0
    end
    ns.Access={Allows=function() return true end}

    local function pumpShort()
        local keep={}
        for i=1,#timers do
            local timer=timers[i]
            if timer[1]<=1 then timer[2]() else keep[#keep+1]=timer end
        end
        timers=keep
    end

    -- Plain names still reach the wire unchanged (Success == 0 is accepted).
    local okCaps, capsInfo
    ns.Phases.GetCaps(function(ok,info) okCaps=ok;capsInfo=info end)
    assert(#sends==1 and sends[1].prefix=="NN_RPPHASE" and sends[1].channel=="WHISPER"
        and sends[1].target=="Tester","a plain UnitName must be used as the whisper target")
    pumpShort()

    local denied
    ns.Phases.SetOwner("42","Tester",function(ok,info) denied=not ok and info.reason end)
    ns.Phases.SetOwner("42","Tester","for")
    assert(denied=="force_required" and #sends==1)
    ns.Phases.SetOwner("42","Tester","force")
    pumpShort()
    assert(#sends==2 and sends[2].message:match("^SET_OWNER|[^|]+|42|Tester|force$"))

    -- Secret UnitName/UnitFullName must never become a whisper target.
    sends={}
    UnitName=function() return secret end
    UnitFullName=function() return secret,secret end
    local okSecret, secretInfo
    ns.Phases.GetCaps(function(ok,info) okSecret=ok;secretInfo=info end)
    assert(okSecret==false and secretInfo.reason=="player name unavailable",
        "a secret identity must fail safely without sending")
    assert(#sends==0,"a secret UnitName must never reach C_ChatInfo.SendAddonMessage")
    assert(ns.Util.IsSelfSender(secret)==false,"a secret sender must not be trusted")
    assert(ns.Util.IsSelfSender("Tester")==false,"without a plain own name no sender can be trusted")

    -- A secret realm alone must fall back to the plain UnitName.
    UnitName=function() return "Tester" end
    UnitFullName=function() return secret,secret end
    assert(ns.Util.IsSelfSender("Tester"),"a secret realm must not hide the plain name")

    -- Enum result 11 (AddOnMessageLockdown) is a failure, unlike Success (0).
    sends={}
    UnitFullName=function() return "Tester","Realm" end
    C_ChatInfo.SendAddonMessage=function(prefix,message,channel,target)
        sends[#sends+1]={prefix=prefix,target=target}
        return 11
    end
    local okEnum, enumInfo
    ns.Phases.List(function(ok,info) okEnum=ok;enumInfo=info end)
    assert(okEnum==false and enumInfo.reason=="addon send failed:11",
        "non-success enum results must fail")
    -- Both own whisper targets (name then name-realm) are attempted before failing.
    assert(#sends==2,"both whisper targets are attempted before failing")
elseif SCENARIO=="mogit" then
    local t=assert(loadfile(ROOT.."/Addons/tests/fixtures/mogit_bridge.lua"))()()
    assert(t:Open("head"));t:Flush()
    assert(#t.mog.list==1)
    t.mog:BuildList();t:Flush()
    assert(#t.mog.list==1,"rebuilding must not duplicate sources")
    t.available[1]=false
    t.bridge:ClearCatalogCache()
    t.mog:BuildList();t:Flush()
    assert(#t.mog.list==0,"uncached category appearances must be safe")
    t.available[1]=true
    C_TransmogCollection.GetAppearanceSources=function() return nil end
    t.bridge:ClearCatalogCache()
    t.mog:BuildList();t:Flush()
    assert(#t.mog.list==0,"uncached appearance sources must be safe")
elseif SCENARIO=="compat" then
    local t=loadMogItCompat()
    local compat=t.compat
    local mog=t.mog

    -- Init.lua publishes the namespace and the applied-patch registry.
    assert(type(NobleNextCompat)=="table","Init.lua must publish _G.NobleNextCompat")
    assert(compat==_G.NobleNextCompat)
    assert(type(compat.Applied)=="table" and type(compat.Failed)=="table")
    local patches={"UIDropDownMenu_Counting","GetItemLinkFromSource","HasItem",
        "AddTransmogCategoryCollection","Set_OnClick","createOptions","LibItemInfo-1.0"}
    for _,name in ipairs(patches) do
        assert(compat.Applied[name],
            "patch not applied: "..name.." ("..tostring(compat.Failed[name])..")")
    end

    -- (1) UIDropDownMenu_StartCounting/StopCounting no-op shims.
    assert(type(UIDropDownMenu_StartCounting)=="function","missing StartCounting shim")
    assert(type(UIDropDownMenu_StopCounting)=="function","missing StopCounting shim")
    UIDropDownMenu_StartCounting(nil)
    UIDropDownMenu_StopCounting(nil)

    -- (2) GetItemLinkFromSource: nil-safe and cached.
    assert(mog:GetItemLinkFromSource(1001)=="item:321:0")
    assert(mog:GetItemLinkFromSource(9999)==nil,"unknown source must be nil-safe")
    local reads=t.appearanceSourceReads[1001]
    assert(mog:GetItemLinkFromSource(1001)=="item:321:0")
    assert(t.appearanceSourceReads[1001]==reads,"item links must be cached")

    -- (3) HasItem: nil-safe alternates and class+subclass matching.
    assert(mog:HasItem(1001,true)==true,"the base source is collected")
    t.sources[1001].isCollected=false
    t.alternates[51]={1002}
    t.itemClasses[777]={2,5}
    assert(mog:HasItem(1001,true)==false,
        "an alternate source of another item class must not count as owned")
    t.itemClasses[777]={4,5}
    assert(mog:HasItem(1001,true)==true,
        "an alternate source with the same class and subclass is owned")
    local savedSource=t.sources[1002]
    t.sources[1002]=nil
    assert(mog:HasItem(1001,true)==false,"nil alternate source info must be skipped safely")
    t.sources[1002]=savedSource
    t.sources[1001].isCollected=true
    assert(mog:HasItem(424242,true)==nil)

    -- (4) AddTransmogCategoryCollection: slot guard, nil collections, rebuild.
    local module={list={9,9}}
    mog:AddTransmogCategoryCollection(1,module)
    assert(#module.list==2 and module.list[1]==1001 and module.list[2]==1002,
        "category list must be rebuilt without duplicate source IDs")
    assert(t.lastLocation and t.lastLocation.secondary==false,
        "the 12.1.5 transmog location must use the boolean secondary flag")
    assert(#t.addedData==4)
    t.availableAppearances=false
    module.list={7}
    mog:AddTransmogCategoryCollection(1,module)
    assert(#module.list==0,"nil GetCategoryAppearances must produce an empty list")
    t.availableAppearances=nil
    t.availableSources=false
    mog:AddTransmogCategoryCollection(1,module)
    assert(#module.list==0,"nil GetAppearanceSources must be safe")
    t.availableSources=nil
    local savedSlot=CollectionWardrobeUtil.GetSlotFromCategoryID
    CollectionWardrobeUtil.GetSlotFromCategoryID=function() return nil end
    t.lastLocation=nil
    mog:AddTransmogCategoryCollection(1,module)
    assert(t.lastLocation==nil,"an unresolved category slot must not build a transmog location")
    assert(type(module.list)=="table","an unresolved category slot must not corrupt the list")
    CollectionWardrobeUtil.GetSlotFromCategoryID=savedSlot

    -- (5) Set_OnClick: only Shift+LeftButton is intercepted, rest is delegated.
    t.shift=true
    mog:Set_OnClick("LeftButton",{items={"item:321:0"}},false)
    assert(#t.insertedLinks==1 and t.insertedLinks[1]=="item:set",
        "Shift+LeftButton must insert the link through ChatFrameUtil.InsertLink")
    assert(#t.chatEditLinks==0)
    mog:Set_OnClick("RightButton",{set="set-42"},{})
    assert(#t.urls==1 and t.urls[1].value=="set-42",
        "non-intercept branches must delegate to the pristine upstream handler")
    ChatFrameUtil=nil
    mog:Set_OnClick("LeftButton",{items={"item:321:0"}},false)
    assert(#t.chatEditLinks==1 and t.chatEditLinks[1]=="item:set",
        "ChatEdit_InsertLink must be used when ChatFrameUtil is absent")
    ChatFrameUtil={InsertLink=function(link) t.insertedLinks[#t.insertedLinks+1]=link end}
    t.shift=false

    -- (7) LibItemInfo-1.0: cache misses explicitly request item data.
    local lib=LibStub("LibItemInfo-1.0",true)
    assert(lib,"LibItemInfo-1.0 must be loaded from the pristine MogIt tree")
    t.cold[777]=true
    assert(lib[777]==nil)
    assert(t.requests[777]==1,"a cache miss must ask the client to load the item")
    t.cold[888]=true
    assert(lib["item:888:0"]==nil)
    assert(t.requests[888]==1,"item link cache misses must request the parsed item ID")
    assert(lib[321] and lib[321].name=="Hat","cached items must not be requested")
    assert(t.requests[321]==nil)
    t.failRequests=true;t.cold[999]=true
    assert(lib[999]==nil,"a failing RequestLoadItemDataByID must stay nil-safe")
    t.failRequests=false
    assert(lib["not-an-item-link"]==nil,"non-item strings must stay nil without a request")

    -- (6) createOptions: exactly one root "MogIt" category on 12.1.5.
    local nextID=100
    local function newCategory() nextID=nextID+1;return {ID=nextID} end
    local originalRegister=function(frame,name)
        assert(type(name)=="string","root category name must be a string")
        local category=newCategory()
        t.rootRegistrations[#t.rootRegistrations+1]={frame=frame,name=name,categoryID=category.ID}
        return category
    end
    Settings={
        RegisterCanvasLayoutCategory=originalRegister,
        RegisterCanvasLayoutSubcategory=function(parent,frame,name)
            local category=newCategory()
            t.subcategoryRegistrations[#t.subcategoryRegistrations+1]=
                {parent=parent,frame=frame,name=name,categoryID=category.ID}
            return category
        end,
    }
    local config={registered={}}
    function config:RegisterOptionsTable(name,table) self.registered[#self.registered+1]={name=name,table=table} end
    local dialog={}
    function dialog:AddToBlizOptions(appName,name,parent)
        -- AceConfigDialog:AddToBlizOptions creates an AceGUI widget whose frame has .obj.
        local frame={obj={}}
        local category
        if parent then
            category=Settings.RegisterCanvasLayoutSubcategory(parent,frame,name or appName)
        else
            category=Settings.RegisterCanvasLayoutCategory(frame,name or appName)
        end
        frame.name=category.ID
        return frame,category.ID
    end
    local dbOptions={GetOptionsTable=function() return {type="group",args={}} end}
    local baseLibStub=LibStub
    LibStub=function(major,silent)
        if major=="AceConfig-3.0" then return config end
        if major=="AceConfigDialog-3.0" then return dialog end
        if major=="AceDBOptions-3.0" then return dbOptions end
        return baseLibStub(major,silent)
    end
    local registerBefore=Settings.RegisterCanvasLayoutCategory
    mog.createOptions()
    assert(Settings.RegisterCanvasLayoutCategory==registerBefore,
        "the temporary Settings filter must be removed after createOptions")
    assert(#t.rootRegistrations==1,
        "exactly one root MogIt category must be registered, got "..#t.rootRegistrations)
    assert(t.rootRegistrations[1].name=="MogIt")
    assert(#t.subcategoryRegistrations==3,
        "the tooltip/options/wishlist subcategories must still be registered")
    assert(t.subcategoryRegistrations[1].name=="Tooltip",
        "the tooltip subcategory is registered first")
    assert(mog.optionsCategory==t.rootRegistrations[1].categoryID,
        "the real root category ID must be remembered as mog.optionsCategory")
    assert(mog.settingsCategoryID==t.subcategoryRegistrations[1].categoryID,
        "the tooltip category ID stays the Settings target")
    assert(type(mog.options)=="table" and mog.options.args.general)
    local extra=Settings.RegisterCanvasLayoutCategory({},"Other")
    assert(extra.ID and #t.rootRegistrations==2,
        "legitimate Settings category registrations must pass through")

    -- Idempotency: loading the patch file again must not wrap anything twice.
    assert(loadfile(ROOT.."/Addons/NobleNextCompat/Patches/MogIt.lua"))()
    local inserted=#t.insertedLinks
    t.shift=true
    mog:Set_OnClick("LeftButton",{items={"item:321:0"}},false)
    assert(#t.insertedLinks==inserted+1,"reloading patches must not double-wrap Set_OnClick")
    t.shift=false
    t.cold[777]=true
    local requested=t.requests[777] or 0
    assert(lib[777]==nil)
    assert((t.requests[777] or 0)==requested,
        "reloading patches must not re-request an already-latched LibItemInfo ID")
    t.cold[778]=true
    assert(lib[778]==nil)
    assert((t.requests[778] or 0)==1,
        "reloading patches must not double-request new LibItemInfo IDs")
elseif SCENARIO=="compat_preserve_counting" then
    local startMarker=function() end
    local stopMarker=function() end
    UIDropDownMenu_StartCounting=startMarker
    UIDropDownMenu_StopCounting=stopMarker
    local t=loadMogItCompat()
    assert(UIDropDownMenu_StartCounting==startMarker and UIDropDownMenu_StopCounting==stopMarker,
        "existing dropdown counting implementations must never be replaced")
    assert(t.compat.Applied["UIDropDownMenu_Counting"])
elseif SCENARIO=="compat_absent" then
    MogIt=nil
    assert(loadfile(ROOT.."/Addons/NobleNextCompat/Init.lua"))()
    assert(loadfile(ROOT.."/Addons/NobleNextCompat/Patches/MogIt.lua"))()
    local compat=assert(_G.NobleNextCompat)
    assert(type(compat.Applied)=="table")
    assert(next(compat.Applied)==nil,"no patch may be recorded without MogIt")
    assert(UIDropDownMenu_StartCounting==nil and UIDropDownMenu_StopCounting==nil,
        "the absent-MogIt guard must run before any shim is installed")
else error(SCENARIO) end
