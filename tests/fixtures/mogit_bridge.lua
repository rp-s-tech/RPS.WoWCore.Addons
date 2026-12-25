local function Setup(options)
    options = options or {}
    local env = {frames={}, timers={}, writes={}, selected={}, requests={}, sources={
        [1001]={sourceID=1001,itemID=321,itemModID=0,visualID=51,categoryID=1,itemLink="item:321:0"},
        [1002]={sourceID=1002,itemID=321,itemModID=4,visualID=51,categoryID=1,itemLink="item:321:0"},
        [2001]={sourceID=2001,itemID=400,itemModID=7,visualID=61,categoryID=15,itemLink="item:400:0"},
        [2600]={sourceID=2600,itemID=263753,itemModID=2,visualID=80,categoryID=11,itemLink="item:263753:0"},
        [2700]={sourceID=2700,itemID=271531,itemModID=1,visualID=81,categoryID=13,itemLink="item:271531:0"},
        [9001]={sourceID=9001,itemID=500,itemModID=1,visualID=91,categoryID=8,itemLink="item:500:0"},
    }, available={}, cold={}}
    local noop = function() end
    local hooks = setmetatable({}, {__mode="k"})
    local function node(kind, name, parent)
        local f={kind=kind,name=name,parent=parent,shown=true,width=600,height=400,scripts={},hooks={},points={},text="",enabled=true,geo=true}
        env.frames[#env.frames+1]=f
        function f:SetScript(key,fn) self.scripts[key]=fn end
        function f:GetScript(key) return self.scripts[key] end
        function f:HookScript(key,fn) self.hooks[key]=self.hooks[key] or {};table.insert(self.hooks[key],fn) end
        function f:Fire(key,...)
            if self.scripts[key] then self.scripts[key](self,...) end
            for _,fn in ipairs(self.hooks[key] or {}) do fn(self,...) end
        end
        function f:HasScript() return true end
        function f:RegisterEvent(key) self.events=self.events or {};self.events[key]=true end
        function f:UnregisterEvent(key) if self.events then self.events[key]=nil end end
        function f:Show() local old=self.shown;self.shown=true;if not old then self:Fire('OnShow') end end
        function f:Hide() local old=self.shown;self.shown=false;if old then self:Fire('OnHide') end end
        function f:IsShown() return self.shown end
        function f:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
        function f:SetShown(value) if value then self:Show() else self:Hide() end end
        function f:SetPoint(...) self.points[#self.points+1]={...} end
        function f:GetNumPoints() return #self.points end
        function f:GetPoint(index) return table.unpack(self.points[index or 1] or {'CENTER',UIParent,'CENTER',0,0}) end
        function f:ClearAllPoints() self.points={} end
        function f:SetAllPoints() end
        function f:SetParent(value) self.parent=value end
        function f:GetParent() return self.parent end
        function f:SetSize(w,h) self.width,self.height=w,h end
        function f:SetWidth(w) self.width=w end
        function f:SetHeight(h) self.height=h end
        function f:GetWidth() return self.width end
        function f:GetHeight() return self.height end
        function f:GetEffectiveScale() return 1 end
        function f:GetLeft() return 100 end
        function f:GetRight() return self:GetLeft()+self.width end
        function f:GetTop() return 1000 end
        function f:GetBottom() return self:GetTop()-self.height end
        function f:SetText(value) self.text=value;self:Fire('OnTextChanged',false) end
        function f:GetText() return self.text end
        function f:Type(value) self.text=value;self:Fire('OnTextChanged',true) end
        function f:SetEnabled(value) self.enabled=value end
        function f:IsEnabled() return self.enabled end
        function f:Enable() self.enabled=true end
        function f:Disable() self.enabled=false end
        function f:SetTexture(value) self.texture=value end
        function f:SetBackdropBorderColor(...) self.border={...} end
        function f:SetFrameStrata(value) self.strata=value end
        function f:GetFrameStrata() return self.strata or 'HIGH' end
        function f:IsGeoReady() return self.geo end
        function f:TryOn(source) self.tried=source end
        function f:CreateTexture() return node('Texture',nil,self) end
        function f:CreateFontString() return node('FontString',nil,self) end
        for _,key in ipairs({'SetAlpha','SetJustifyH','SetWordWrap','SetNonSpaceWrap','SetTextColor','SetFontObject','SetTextInsets',
            'SetAutoFocus','SetMaxLetters','SetColorTexture','SetTexCoord','EnableMouse','EnableMouseWheel','Raise','SetFrameLevel',
            'ClearFocus','SetBlendMode','SetHighlightTexture','SetSheathed','SetPosition','SetFacing','SetClampedToScreen','SetBackdrop'}) do f[key]=noop end
        function f:GetFrameLevel() return 1 end
        return f
    end
    CreateFrame=node
    UIParent=node('Frame');UIParent:SetSize(2560,1080)
    C_Timer={After=function(_,fn) env.timers[#env.timers+1]=fn end}
    function env:Flush()
        local count=0
        while #self.timers>0 do
            count=count+1;assert(count<100,'bridge timers must settle without polling loops')
            local pending=self.timers;self.timers={};for _,fn in ipairs(pending) do fn() end
        end
    end
    function env:Emit(event,...)
        for _,f in ipairs(self.frames) do if f.events and f.events[event] then f:Fire('OnEvent',event,...) end end
    end
    wipe=function(t) for key in pairs(t) do t[key]=nil end end
    unpack=unpack or table.unpack;ceil=math.ceil;MERCHANT_PAGE_NUMBER='%d / %d'
    UnitClass=function() return 'Warrior','WARRIOR',1 end
    UnitName=function() return 'Tester' end
    GetTime=function() return 1 end
    IsAltKeyDown=function() return env.alt or false end
    IsControlKeyDown=function() return env.control or false end
    IsShiftKeyDown=function() return false end
    HandleModifiedItemClick=function() return false end
    Enum={TransmogType={Appearance=0},TransmogSearchType={Items=0},TransmogUseErrorType={Race=1,Faction=2},TransmogCollectionTypeMeta={MinValue=1,MaxValue=19}}
    local categories={HEADSLOT=1,SHOULDERSLOT=2,SHIRTSLOT=15,CHESTSLOT=11,WAISTSLOT=12,LEGSSLOT=13,TABARDSLOT=14,
        FEETSLOT=16,WRISTSLOT=17,HANDSSLOT=18,BACKSLOT=19,MAINHANDSLOT=7,SECONDARYHANDSLOT=8}
    local slots={HEADSLOT=1,SHOULDERSLOT=3,SHIRTSLOT=4,CHESTSLOT=5,WAISTSLOT=6,LEGSSLOT=7,TABARDSLOT=19,
        FEETSLOT=8,WRISTSLOT=9,HANDSSLOT=10,BACKSLOT=15,MAINHANDSLOT=16,SECONDARYHANDSLOT=17}
    for key in pairs(categories) do _G[key]=key end
    LEFTSHOULDERSLOT='Left shoulder'
    GetInventorySlotInfo=function(key) return slots[string.upper(key)] or 1,'empty' end
    TransmogUtil={GetTransmogLocation=function(key,_,secondary)
        assert(type(secondary)=='boolean','transmog location uses a boolean')
        assert(secondary==false or key=='SHOULDERSLOT','only the secondary shoulder location uses true')
        env.lastLocation={key,secondary}
        return {GetArmorCategoryID=function() return categories[string.upper(key)] end}
    end}
    C_TransmogCollection={
        GetCategoryInfo=function(id) return 'category',id==7 or id==8,false,id==7,id==8,false end,
        GetCategoryAppearances=function(category)
            if env.available[category]==false then return nil end
            local rows,seen={},{}
            for _,s in pairs(env.sources) do if s.categoryID==category and not seen[s.visualID] then
                rows[#rows+1]={visualID=s.visualID,canDisplayOnPlayer=true};seen[s.visualID]=true end end
            table.sort(rows,function(a,b) return a.visualID<b.visualID end);return rows
        end,
        GetAppearanceSources=function(visual)
            local rows={};for _,s in pairs(env.sources) do if s.visualID==visual then rows[#rows+1]=s end end
            table.sort(rows,function(a,b) return a.sourceID<b.sourceID end);return rows
        end,
        GetSourceInfo=function(id) return env.sources[id] end,
        GetAppearanceSourceInfo=function(id) return env.sources[id] end,
        GetItemInfo=function(item)
            local id=tonumber(item) or tonumber(tostring(item):match('item:(%d+)'))
            -- Deterministic: the base item variant (itemModID 0) wins, then the lowest sourceID.
            local best
            for _,s in pairs(env.sources) do if s.itemID==id then
                local base,bestBase=s.itemModID==0,best and best.itemModID==0
                if not best or (base and not bestBase) or (base==bestBase and s.sourceID<best.sourceID) then best=s end
            end end
            if best then return best.visualID,best.sourceID end
        end,
        SetSearchAndFilterCategory=function(id) env.searchCategory=id end,
    }
    C_Item={
        GetItemInfo=function(item)
            local id=tonumber(item) or tonumber(tostring(item):match('item:(%d+)'))
            if env.cold[id] then return nil end
            return id==321 and 'Hat' or 'Clothing','item:'..tostring(id)..':0'
        end,
        GetItemNameByID=function(id) if env.cold[id] then return nil end;return id==321 and 'Hat' or 'Clothing' end,
        GetItemInfoInstant=function(id) return id,nil,nil,id==321 and 'INVTYPE_HEAD' or id==500 and 'INVTYPE_SHIELD' or 'INVTYPE_CHEST' end,
        GetItemIconByID=function(id) return 'icon/'..tostring(id) end,
        RequestLoadItemDataByID=function(id) env.requests[id]=(env.requests[id] or 0)+1 end,
    }
    GameTooltip={SetOwner=noop,SetText=noop,AddLine=noop,Show=noop,Hide=noop,IsOwned=function() return false end}
    CloseDropDownMenus=noop;HideDropDownMenu=noop
    local lib={Widgets={},Theme={Apply=noop,Palette={borderAccent={1,.8,0,1},borderDefault={.4,.3,.2,1}}},Runtime={Util={}}}
    LibStub=function() return lib end
    assert(loadfile(ROOT..'/Addons/NobleNextLib/Widgets/Model.lua'))()
    local function control(parent,opts)
        local f=node('Control',opts.name,parent);f.options=opts;f:SetSize(opts.width or 150,opts.height or 22)
        f.text=opts.text or '';if opts.onClick then f:SetScript('OnClick',opts.onClick) end;return f
    end
    lib.Widgets.CreateButton=control;lib.Widgets.CreateEditBox=control
    lib.Widgets.CreateLabel=control
    lib.Widgets.SetTooltip=function(f,title,body) f.tipTitle,f.tipBody=title,body end
    lib.Widgets.CreateDropdown=function(parent,opts)
        local f=control(parent,opts);function f:GenerateMenu() end;return f
    end
    local ns={NNL=lib,Util={},Print=function(text) env.lastPrint=text end}
    ns.WearDisplayItem=function(key,item,variant) env.worn={key,item,variant};return true end
    NobleNextCharDB={};MogItDB={userPreference='keep'}
    local mog={frame=node('Frame'),models={},modules={},moduleList={},moduleVersion=options.moduleVersion or 3,
        menu={modules={}},filt={models=node('FontString')},modelUpdater={},list={},sheathe=false,base={untouched=true},
        db={profile={point='CENTER',x=0,y=0}},L=setmetatable({},{__index=function(_,key) return key end})}
    mog.frame.Inset=node('Frame',nil,mog.frame);mog.frame.page=node('FontString',nil,mog.frame);mog.frame.path=node('FontString',nil,mog.frame)
    mog.frame.Inset:SetPoint('TOPLEFT',mog.frame,'TOPLEFT',4,-60)
    mog.frame.Inset:SetPoint('BOTTOMRIGHT',mog.frame,'BOTTOMRIGHT',-26,26)
    mog.Item_Menu=node('Frame');mog.Item_Menu:Hide();mog.Set_Menu=node('Frame');mog.Set_Menu:Hide()
    mog.GetModule=function(self,key) return self.modules[key] end
    mog.FilterUpdate=noop;mog.StopModelUpdater=noop
    for _,file in ipairs({'Sorting','display'}) do
        assert(loadfile(ROOT..'/Addons/NobleNextMogIt/Core/Sorting/'..file..'.lua'))('MogIt',mog)
    end
    local function fromFile(path,pattern)
        local f=assert(io.open(ROOT..'/Addons/NobleNextMogIt/'..path));local s=f:read('*a'):gsub('\r\n','\n');f:close();return assert(s:match(pattern))
    end
    local code=''
    for _,name in ipairs({'RegisterModule','SetModule','BuildList'}) do code=code..fromFile('Core/Core.lua','(function mog:'..name..'.-\nend)')..'\n' end
    for _,name in ipairs({'ModelUpdate','UpdateScroll'}) do code=code..fromFile('Core/GUI.lua','(function mog:'..name..'.-\nend)')..'\n' end
    mog.scroll=node('Slider');mog.scroll.value=1
    function mog.scroll:GetValue() return self.value end
    function mog.scroll:SetValue(v) self.value=v;self:update(nil,nil,v) end
    function mog.scroll:SetMinMaxValues() end
    mog.scroll.ScrollUpButton=node('Button');mog.scroll.ScrollDownButton=node('Button')
    assert(load('local mog,updater=...;'..code..fromFile('Core/GUI.lua','(function mog.scroll:update.-\nend)')))(mog,node('Frame'))
    local function public(name,fn)
        mog[name]=function(...)
            local results=table.pack(fn(...))
            for _,hook in ipairs(hooks[mog] and hooks[mog][name] or {}) do hook(...) end
            return table.unpack(results,1,results.n)
        end
    end
    for _,name in ipairs({'SetModule','BuildList','UpdateScroll','ModelUpdate'}) do public(name,mog[name]) end
    hooksecurefunc=function(object,name,fn) hooks[object]=hooks[object] or {};hooks[object][name]=hooks[object][name] or {};table.insert(hooks[object][name],fn) end
    mog.UpdateGUI=function() end
    mog.CreateModelFrame=function(_,parent) return node('Button',nil,parent) end
    mog.GetModelSize=function() return 180,180 end
    mog.GetSourceFromItem=function(_,item) return select(2,C_TransmogCollection.GetItemInfo(item)) end
    mog.GetItemLinkFromSource=function(_,id) return env.sources[id].itemLink end
    mog.mogSlots={[1]='HeadSlot',[3]='ShoulderSlot',[4]='ShirtSlot',[5]='ChestSlot',[6]='WaistSlot',[7]='LegsSlot',[8]='FeetSlot',
        [9]='WristSlot',[10]='HandsSlot',[15]='BackSlot',[16]='MainHandSlot',[17]='SecondaryHandSlot',[19]='TabardSlot'}
    mog.view=node('Frame');mog.previews={}
    ShowUIPanel=function(f) f:Show() end
    function env:Preview()
        local preview=node('Frame');preview.slots={}
        for _,key in pairs(mog.mogSlots) do preview.slots[key]={item=nil,icon=node('Texture'),history={}} end
        preview.slots.HeadSlot.item='item:321:0'
        preview.model=node('Frame',nil,preview);preview.model.model=node('DressUpModel',nil,preview.model)
        preview.model.Undress=function() preview.undressed=(preview.undressed or 0)+1 end
        preview.model.data={};preview.model.type='preview'
        mog.previews[#mog.previews+1]=preview
        return preview
    end
    public('ActivatePreview',function(_,preview) mog.activePreview=preview end)
    public('DressFromPreview',function(_,preview) preview.restored=(preview.restored or 0)+1 end)
    mog.GetPreview=function(_,preview) return preview or mog.activePreview or env:Preview() end
    mog.view.AddItem=function(item,preview,forceSlot)
        local _,_,_,inventory=C_Item.GetItemInfoInstant(tonumber(tostring(item):match('item:(%d+)')) or item)
        local nativeSlot=inventory=='INVTYPE_HEAD' and 'HeadSlot' or inventory=='INVTYPE_SHIELD' and 'SecondaryHandSlot' or 'ChestSlot'
        preview.slots[forceSlot or nativeSlot].item=item
        for _,hook in ipairs(hooks[mog.view] and hooks[mog.view].AddItem or {}) do hook(item,preview,forceSlot) end
    end
    mog.view.DelItem=function(slot,preview)
        preview.slots[slot].item=nil
        for _,hook in ipairs(hooks[mog.view] and hooks[mog.view].DelItem or {}) do hook(slot,preview) end
    end
    assert(load('local mog=...;'..fromFile('Core/Preview.lua','(function mog:RevealPreview.-\nend)')..'\n'..
        fromFile('Core/Preview.lua','(function mog:AddToPreview.-\nend)')))(mog)
    local nativeAddToPreview=mog.AddToPreview
    public('AddToPreview',function(self,item,...)
        env.nativePreviewItem=item
        return nativeAddToPreview(self,item,...)
    end)
    assert(load('local mog=...;'..fromFile('Core/Templates.lua','(function mog.Item_OnClick.-\n\tend)')))(mog)
    public('Item_OnClick',mog.Item_OnClick)
    mog.HasItem=function() return false end;mog.wishlist={IsItemInWishlist=function() return false end}
    mog.Item_FrameUpdate=function(row,data) row.nativeItem=data.item end
    assert(load('local mog,tinsert=...;'..fromFile('Modules/Base.lua','(function mog.base:FrameUpdate.-\nend)')))(mog,table.insert)
    assert(load('local mog=...;'..fromFile('Modules/Base.lua','(function mog.base:OnEnter.-\nend)')))(mog)
    mog.ShowItemTooltip=noop
    local ordinary={name='WARRIOR',label='Warrior',classID=1,base=true,slots={},slotList={},BuildList=function() return {} end,
        FrameUpdate=mog.base.FrameUpdate,OnEnter=mog.base.OnEnter}
    mog.modules.WARRIOR=ordinary;mog.active=ordinary
    for key,category in pairs(categories) do ordinary.slots[category]={category=category,label=key,loaded=true,list={}} end
    for i=1,2 do
        local row=node('Button',nil,mog.frame);row.data={};row.type='catalogue';row.indicators={};row.bg=node('Texture',nil,row);row.model=node('DressUpModel',nil,row)
        row:SetSize(180,180)
        function row:OnEnter() if mog.active.OnEnter then mog.active:OnEnter(self,self.data.value) end end
        row:SetScript('OnShow',function(self) if self.data.value then mog:ModelUpdate(self,self.data.value) end end)
        function row:SetText(text) self.text=text end
        function row:ShowIndicator() end
        function row:PositionModel() end
        mog.models[i]=row
    end
    env.apiBefore={};for key,value in pairs(mog) do if type(value)=='function' then env.apiBefore[key]=value end end
    if options.disabled then MogIt=nil else MogIt=mog end
    assert(loadfile(ROOT..'/Addons/NobleNext/Modules/Transmog/MogIt.lua'))('NobleNext',ns)
    env.ns,env.mog,env.bridge,env.node,env.ordinary=ns,mog,ns.MogItBridge,node,ordinary
    function env:Open(slot,context)
        self.draws={}
        return self.bridge:Open(slot or 'head',function(item,variant) self.selected={item,variant} end,function(model,source,overrides)
            self.draws[#self.draws+1]={model=model,source=source,overrides=overrides}
            if model.pending then return nil end
            return true
        end,context or {label='Head',apply=function() self.applied=(self.applied or 0)+1 end,isDraft=function(item,variant) return item==321 and variant==4 end})
    end
    return env
end
return Setup
