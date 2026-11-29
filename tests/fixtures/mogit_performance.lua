local function Setup(options)
    options=options or {}
    local env=assert(loadfile(ROOT..'/Addons/tests/fixtures/mogit_bridge.lua'))()()
    local template=env.mog.models[1]
    for i=3,18 do
        local row=env.node('Button',nil,env.mog.frame)
        row.data={};row.type='catalogue';row.indicators={};row.bg=env.node('Texture',nil,row)
        row.model=env.node('DressUpModel',nil,row)
        row.OnEnter=template.OnEnter;row.SetText=template.SetText;row.ShowIndicator=template.ShowIndicator;row.PositionModel=template.PositionModel
        row:SetScript('OnShow',template:GetScript('OnShow'))
        env.mog.models[i]=row
    end
    env.sources={};env.counts={tryOn=0,draw=0,category=0,sources=0,lookups=0,metadata=0,scans=0,builds=0}
    -- A "scan" is one walk of the C++ collection API that the catalog cache exists
    -- to avoid repeating (GetCategoryAppearances + GetAppearanceSources).
    hooksecurefunc(env.mog,'BuildList',function() env.counts.builds=env.counts.builds+1 end)
    local appearances,byVisual={},{}
    local sourceCount=options.sourceCount or 1200
    for i=1,sourceCount do
        local id,item,visual=10000+i,20000+i,30000+i
        local s={sourceID=id,itemID=item,itemModID=0,visualID=visual,categoryID=1,itemLink='item:'..item..':0'}
        env.sources[id]=s;appearances[#appearances+1]={visualID=visual,canDisplayOnPlayer=true};byVisual[visual]={s}
        env.cold[item]=options.cold~=false
    end
    if options.variants then
        local first=env.sources[10001]
        local variant={sourceID=50000,itemID=first.itemID,itemModID=4,visualID=first.visualID,
            categoryID=first.categoryID,itemLink=first.itemLink}
        env.sources[variant.sourceID]=variant
        byVisual[first.visualID][2]=variant
    end
    local sourceInfo=C_TransmogCollection.GetSourceInfo
    C_TransmogCollection.GetSourceInfo=function(id) env.counts.lookups=env.counts.lookups+1;return sourceInfo(id) end
    C_TransmogCollection.GetCategoryAppearances=function(category)
        env.counts.category=env.counts.category+1;env.counts.scans=env.counts.scans+1
        return category==1 and appearances or {}
    end
    C_TransmogCollection.GetAppearanceSources=function(visual)
        env.counts.sources=env.counts.sources+1;env.counts.scans=env.counts.scans+1
        return byVisual[visual]
    end
    local itemName=C_Item.GetItemNameByID
    C_Item.GetItemNameByID=function(id) env.counts.metadata=env.counts.metadata+1;return itemName(id) end
    for _,row in ipairs(env.mog.models) do
        row.model.TryOn=function(model,source)
            env.counts.tryOn=env.counts.tryOn+1;model.tried=source
            -- Retail actor notifications arrive after the renderer has returned.
            C_Timer.After(0,function() model:Fire('OnModelLoaded') end)
        end
    end
    function env:Pump(frames)
        for _=1,frames do
            local pending=self.timers;self.timers={}
            for _,fn in ipairs(pending) do fn() end
        end
    end
    function env:Standalone()
        self:Emit('PLAYER_LOGIN')
        self.mog.list={}
        for i=1,18 do self.mog.list[i]={10000+i} end
        self.mog:UpdateScroll(1)
    end
    function env:Catalog()
        return self.bridge:Open('head',function() end,function(model,source)
            self.counts.draw=self.counts.draw+1
            model:TryOn(source)
            model._nnPendingProjection=options.pending or false
            if options.pending then return nil end
            if options.failed then return false end
            return true
        end)
    end
    function env:Requested()
        local count=0;for _,n in pairs(self.requests) do count=count+n end;return count
    end
    function env:Registered(event)
        for _,frame in ipairs(self.frames) do
            if frame.events and frame.events[event] then return true end
        end
        return false
    end
    return env
end
return Setup
