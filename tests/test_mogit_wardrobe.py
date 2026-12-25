"""NobleNext adapter against the unchanged MogIt module API."""
import lua_runtime as runtime


class MogItWardrobe(runtime.LuaRuntimeCase):
    def test_equipped_grid_uses_current_leg_source_across_catalogues_and_equipment_events(self):
        self.check_bridge(r'''
t:Emit("PLAYER_LOGIN")
local row=t.mog.models[1]
local module=t.mog:GetModule("NobleNext")
local hem,calls=307286,0
t.mog.db.profile.gridDress="equipped"
t.ns.EquippedRobeSource=function() return hem end
t.ns.DrawEquippedCandidate=function(model,source,slot,legs)
    calls=calls+1
    assert(legs==307286)
    model.candidate={source,slot}
    return true
end
row.data.value={1001,1002};row.data.frame=row
t.mog:ModelUpdate(row,row.data.value)
assert(row.model.candidate[1]==1001 and row.model.candidate[2]=='head')
t.mog.Item_OnClick(row,'LeftButton',row.data)
assert(row.model.candidate[1]==1002)
assert(module.RedressCard(row) and row.model.candidate[1]==1002)
assert(t.bridge:Open("chest",nil,nil,{browse=true,bySlot=true}));t:Flush()
assert(row.model.candidate[1]==2600 and row.model.candidate[2]=='chest')
local previous=calls
t.mog.db.profile.gridDress="none"
t.mog:UpdateScroll(1);t:Flush()
assert(calls==previous and row.model.tried==2600)
t.mog.db.profile.gridDress="equipped"
t.mog:UpdateScroll(1);t:Flush()
assert(calls>previous)
previous=calls;hem=nil
assert(module.RedressCard(row) and calls==previous and row.model.tried==2600)
''')

    def test_animation_setting_is_reversible_and_does_not_restart_the_model_each_frame(self):
        gui = (runtime.ROOT / "Addons/NobleNextMogIt/Core/GUI.lua").read_text(encoding="utf-8")
        update = gui[gui.index("function ModelFramePrototype:OnUpdate()"):gui.index("function ModelFramePrototype:OnDragStart")]
        self.run_lua(r'''
local mog={db={profile={noAnim=false}}}
local ModelFramePrototype={model={}}
local updates={}
function ModelFramePrototype.model:SetPaused(value) table.insert(updates,value) end
''' + update + r'''
for _,value in ipairs({false,true,false}) do
    mog.db.profile.noAnim=value
    for i=1,20 do ModelFramePrototype:OnUpdate() end
end
assert(#updates==3 and not updates[1] and updates[2] and not updates[3])
''')

    def test_slot_union_restores_filters_and_orders_equal_item_variants(self):
        self.check_bridge(r'''
t:Emit("PLAYER_LOGIN")
local api=C_TransmogCollection
local selected,collected,uncollected=7,false,true
api.GetClassFilter=function() return selected end
api.SetClassFilter=function(id) selected=id end
api.GetCollectedShown=function() return collected end
api.SetCollectedShown=function(v) collected=v end
api.GetUncollectedShown=function() return uncollected end
api.SetUncollectedShown=function(v) uncollected=v end
table.insert(t.mog.moduleList,t.ordinary)
table.insert(t.mog.moduleList,{base=true,classID=2})
t.sources[2601]={sourceID=2601,itemID=263753,itemModID=1,visualID=83,categoryID=11,itemLink='item:263753'}
local calls={}
api.GetCategoryAppearances=function(id)
    assert(id==11 and collected and uncollected)
    if selected==1 then return {{visualID=80}} end
    assert(selected==2)
    return {{visualID=80},{visualID=83}}
end
api.GetAllAppearanceSources=function(visual)
    calls[visual]=(calls[visual] or 0)+1
    return {visual==80 and 2600 or 2601}
end
assert(t.bridge:Open("chest",nil,nil,{browse=true,bySlot=true}))
t:Flush()
assert(selected==7 and not collected and uncollected)
assert(calls[80]==1 and calls[83]==1)
assert(#t.mog.list==2 and t.mog.list[1][1]==2601 and t.mog.list[2][1]==2600)
assert(t.bridge:Open("chest",nil,nil,{browse=true,bySlot=true}))
while selected==7 do
    local nextStep=table.remove(t.timers,1)
    assert(nextStep,"a class scan must be scheduled")
    nextStep()
end
t.bridge:Close()
assert(selected==7 and not collected and uncollected,"closing restores filters immediately")
t:Flush()
assert(calls[80]==1 and calls[83]==1,"a cancelled class scan must not read stale categories")
''')

    def test_native_tooltip_tracks_cycled_source(self):
        self.check_bridge(r'''
t:Emit('PLAYER_LOGIN')
local row=t.mog.models[1]
row.data.value={1001,1002};row.data.frame=row
t.mog:ModelUpdate(row,row.data.value)
t.mog.Item_OnClick(row,'LeftButton',row.data)
local lines={}
GameTooltip.IsOwned=function(_,owner) return owner==row end
GameTooltip.AddLine=function(_,line) table.insert(lines,line) end
row:OnEnter()
assert(lines[1]=='321:4' and lines[2]:find('SourceID 1002') and lines[2]:find('AppearanceID 51'))
''')

    def test_slot_browser_id_order_and_safe_right_click_target(self):
        self.check_bridge(r'''
t.sources[2299]={sourceID=2299,itemID=905002,itemModID=3,visualID=25,categoryID=11,itemLink='item:905002'}
t:Emit("PLAYER_LOGIN")
local module=t.mog:GetModule("NobleNext")
local buttons={}
UIDropDownMenu_CreateInfo=function() return {} end
UIDropDownMenu_AddButton=function(info) buttons[info.text]=info.func end
module:Dropdown(2)
buttons["Грудь"]();t:Flush()
assert(#t.mog.list==2 and t.mog.list[1][1]==2299)
t.mog:SortList("itemAsc");t:Flush()
assert(t.mog.list[1][1]==2600 and t.mog.list[2][1]==2299)
local frame=t.mog.models[1]
local wear,preview
for _,f in ipairs(t.frames) do
    if f.options and f.parent.parent==frame then
        if f.options.text=="Надеть" then wear=f end
        if f.options.text=="В примерочную" then preview=f end
    end
end
local menu={}
MenuUtil={CreateContextMenu=function(owner,build)
    build(owner,{CreateTitle=function() end,CreateDivider=function() end,
        CreateButton=function(_,title,fn) menu[title]=fn end})
end}
wear:Fire("OnClick","RightButton")
assert(not t.worn and menu["Ноги"])
menu["Ноги"]()
assert(t.worn[1]=="legs" and t.worn[2]==263753 and t.worn[3]==2)
t.worn=nil
wear:Fire("OnClick","LeftButton")
assert(t.worn[1]=="chest")
t.worn=nil
t.ns.PreviewDisplayItem=function(...) t.previewed={...};return true end
preview:Fire("OnClick","RightButton");menu["Ноги"]()
assert(not t.worn and t.previewed[1]=="legs" and t.previewed[2]==263753 and t.previewed[3]==2)
wear:Fire("OnClick","RightButton")
t.mog:SortList("itemDesc");t:Flush()
menu["Ноги"]();assert(not t.worn,"a recycled card cannot execute an old action")
''')

    def check_bridge(self, body, options="{}"):
        fixture = runtime.ROOT / "Addons/tests/fixtures/mogit_bridge.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nlocal setup=assert(loadfile([["
                     + fixture.as_posix() + "]]))();local t=setup(" + options + ");\n" + body)

    def test_server_catalogue_filters_sources_before_grouping_and_refreshes(self):
        self.check_bridge(r'''
local function add(id,item,mod)
    t.sources[id]={sourceID=id,itemID=item,itemModID=mod,visualID=51,categoryID=1,itemLink="item:"..item}
end
add(400012,900123,4)
add(310123,900124,0)
add(1234,900125,0)
add(400013,900126,0)
C_TransmogCollection.GetSourceItemID=function(id)
    if id==400013 then return 123 end
    return t.sources[id] and t.sources[id].itemID
end
t:Emit('PLAYER_LOGIN')
local module=t.mog:GetModule('NobleNext')
local entry
UIDropDownMenu_CreateInfo=function() return {} end
UIDropDownMenu_AddButton=function(info) entry=info end
CloseDropDownMenus=function() end
module:Dropdown(1)
assert(entry.text=='Предметы сервера')
assert(module.IDFilter("source:400012")(400012) and not module.IDFilter("900123:0")(400012))
assert(module.IDFilter("900123:4")(400012) and not module.IDFilter("robe"))
entry.func();t:Flush()
local strip=module.strip
assert(#t.mog.list==1 and #t.mog.list[1]==2 and t.mog.list[1][1]==310123)
local frame=t.mog.models[1]
local lines={}
GameTooltip.IsOwned=function(_,owner) return owner==frame end
GameTooltip.AddLine=function(_,line) lines[#lines+1]=line end
module:OnClick(frame,'LeftButton')
assert(frame.data.sourceID==400012)
assert(lines[1]=='900123:4' and lines[2]:find('400012',1,true))
for _,query in ipairs({'900123:4','itemID:900123','SourceID:400012','variant:4'}) do
    strip.search:Type(query);t:Flush()
    assert(#t.mog.list[1]==1 and t.mog.list[1][1]==400012,query)
end
strip.search:Type('AppearanceID:51');t:Flush();assert(#t.mog.list[1]==2)
add(400014,900127,1)
strip.search:Type('900127:1');t:Flush();assert(#t.mog.list==0)
assert(not frame:IsShown(), 'transparent parents can leave the old actor visible')
t.mog.scroll.value=0
strip.refresh:Fire('OnClick');t:Flush();assert(t.mog.list[1][1]==400014)
assert(t.mog.scroll.value==1 and frame:IsShown() and frame.data.sourceID==400014)
strip.search:Type('visual:51')
local choices={}
strip.origin.options.menu(nil,{CreateRadio=function(_,label,_,fn) choices[label]=fn end})
choices['Стандартные']();t:Flush()
assert(#t.mog.list[1]==2 and t.mog.list[1][1]==1001 and t.mog.list[1][2]==1002)
choices['Все предметы']();t:Flush();assert(#t.mog.list[1]==7)
assert(not t.worn and not next(t.selected))
''')

    def test_scoped_catalogue_recovers_server_items_hidden_by_class_filters(self):
        self.check_bridge(r'''
t.sources[400123]={sourceID=400123,itemID=900123,itemModID=4,visualID=200124,categoryID=15,itemLink="item:900123"}
C_TransmogCollection.GetSourceItemID=function(id)
    if id==400123 then return 900123 end
end
t.available[15]=false
assert(t:Open("chest"))
local module=t.mog:GetModule("NobleNext")
module.strip.search:Type("900123:4");t:Flush()
assert(#t.mog.list==1 and #t.mog.list[1]==1 and t.mog.list[1][1]==400123)
module:OnClick(t.mog.models[1],"RightButton")
assert(t.selected[1]==900123 and t.selected[2]==4 and not t.worn)
assert(t:Open("head"));t:Flush()
module.strip.search:Type("900123:4");t:Flush()
assert(#t.mog.list==0)
''')

    def test_restricted_owner_strata_is_not_forwarded(self):
        self.check_bridge(r'''
local secret = {}
issecretvalue = function(value) return value == secret end
local owner = t.node('Frame')
owner.GetFrameStrata = function() return secret end
local set = t.mog.frame.SetFrameStrata
t.mog.frame.SetFrameStrata = function(self, value)
    assert(value ~= secret, 'restricted owner strata forwarded')
    return set(self, value)
end
assert(t:Open('head', {label='Head', owner=owner}))
t:Flush()
''')

    def test_unmodified_vendor_api_is_sufficient_and_unsupported_api_fails_closed(self):
        self.check_bridge(r'''
assert(t.bridge:IsAvailable())
assert(MogIt.OpenNobleNextCatalog==nil and MogIt.base.untouched)
assert(t:Open());t:Flush()
for key,fn in pairs(t.apiBefore) do assert(t.mog[key]==fn,'vendor method replaced: '..key) end
assert(MogIt.OpenNobleNextCatalog==nil and MogIt.base.untouched)
t.mog.moduleVersion=99
local ok,reason=t.bridge:IsAvailable();assert(not ok and type(reason)=='string')
''')

    def test_first_page_populates_without_wheel_and_preserves_shared_link_variants(self):
        self.check_bridge(r'''
assert(t.mog.scroll:GetValue()==1)
assert(t:Open());t:Flush()
local module=assert(t.mog:GetModule('NobleNext'))
assert(t.mog.active==module and #t.mog.list==1 and #t.draws>0)
local row=t.mog.models[1]
module:OnClick(row,'LeftButton',row.data.value)
t.alt=true;module:OnClick(row,'LeftButton',row.data.value)
assert(t.selected[1]==321 and t.selected[2]==4,'same links must keep the selected source variant')
assert(t.bridge:GetSourceID(321,4)==1002 and t.bridge:GetSourceID(321,0)==1001)
assert(t.bridge:GetSourceID(321,9)==nil)
''')

    def test_context_search_draft_marker_and_detach_use_only_our_module(self):
        self.check_bridge(r'''
assert(t:Open());t:Flush()
local module=t.mog:GetModule('NobleNext');local strip=assert(module.strip)
assert(strip:IsShown())
strip.apply:Fire('OnClick');assert(t.applied==1)
strip.search:Type('no matching item');t:Flush();assert(#t.mog.list==0)
strip.search:Type('Hat');t:Flush();assert(#t.mog.list==1)
local module=t.mog:GetModule('NobleNext');local row=t.mog.models[1]
module:OnClick(row,'LeftButton',row.data.value)
local draftBadge
for _,frame in ipairs(t.frames) do if frame.text=='В черновике' and frame.parent.parent==row then draftBadge=frame end end
assert(draftBadge and draftBadge:IsShown(),'the current draft source must be marked on its card')
assert(MogItDB.userPreference=='keep' and t.mog.base.untouched)
strip.detach:Fire('OnClick');t:Flush()
assert(not strip:IsShown(),'unlinking must hide the target strip')
assert(MogItDB.userPreference=='keep')
''')

    def test_model_completions_do_not_repaint_and_explicit_reset_does(self):
        self.check_bridge(r'''
assert(t:Open());t:Flush()
local row=t.mog.models[1];local n=#t.draws
for _=1,100 do row.model:Fire('OnModelLoaded') end
t:Flush();assert(#t.draws==n)
row.model.geo=false;row.model:Fire('OnModelLoaded');t:Flush();n=#t.draws
assert(#t.draws==n)
row.model.geo=true;row.model:Fire('OnModelLoaded');t:Flush();assert(#t.draws==n)
row.model._nnReadyRequest();t:Flush();assert(#t.draws>n)
''')

    def test_cold_item_metadata_is_requested_and_rebuilds_after_event(self):
        self.check_bridge(r'''
t.cold[321]=true
assert(t:Open());t:Flush()
assert(not t.requests[321],'opening the unfiltered catalog must not preload item names')
local module=t.mog:GetModule('NobleNext')
module.strip.search:Type('Hat');t:Flush()
assert(t.requests[321] and t.requests[321]>=1)
assert(#t.mog.list==0)
t.cold[321]=false;t:Emit('ITEM_DATA_LOAD_RESULT',321,true);t:Flush()
assert(#t.mog.list==1)
''')

    def test_clothing_categories_and_weapon_destinations_remain_distinct(self):
        self.check_bridge(r'''
assert(t:Open('legs'));t:Flush()
assert(#t.mog.list>=3,'cross-slot clothing catalog must include shirt, robe and legs')
assert(t:Open('offhand'));t:Flush();assert(#t.mog.list==1)
assert(t:Open('mainhand'));t:Flush();assert(#t.mog.list==0,'offhand-only source cannot become a mainhand pick')
''')

    def test_bound_catalog_preview_actions_fill_the_noble_next_destination(self):
        self.check_bridge(r'''
        local owner=t.node('Frame')
        owner:Hide()
        local raised=0
        owner.Raise=function() raised=raised+1 end
        assert(t.bridge:Open('head',function(item,variant) t.selected={item,variant} end,
            function() return true end,{label='Head',owner=owner}))
        t:Flush()
        local module=t.mog:GetModule('NobleNext')
        local row=t.mog.models[1]
        assert(row.data.sourceID==1001)
        module:OnClick(row,'RightButton',row.data.value)
        assert(owner:IsShown() and raised==1,'a hidden Transmog window must open for the preview')
        assert(t.selected[1]==321 and t.selected[2]==0,'ПКМ must preview in the Noble Next window')
        t.selected=nil
        t.control=true;module:OnClick(row,'LeftButton',row.data.value);t.control=false
        assert(t.selected[1]==321 and t.selected[2]==0,'Ctrl + ЛКМ must preview in the Noble Next window')
        t.selected=nil
        local preview
        for _,f in ipairs(t.frames) do
            if f.options and f.options.text=='В примерочную' and f.parent and f.parent.parent==row then preview=f end
        end
        assert(preview and preview:IsVisible())
        preview:Fire('OnClick')
        assert(t.selected[1]==321 and t.selected[2]==0,'the card button fills the same fitting room')
        assert(raised==1,'an already visible window is not raised over the catalogue')
        assert(#t.mog.previews==0,'the bound catalogue must not create MogIt preview rooms')
        assert(t.nativePreviewItem==nil,'bound previews must not fall back to AddToPreview')
        ''')

    def test_unpositioned_native_preview_moves_beside_catalogue(self):
        self.check_bridge(r'''
local preview=t:Preview()
preview:SetPoint("CENTER",UIParent,"CENTER",0,0)
local raised
t.mog.frame._nnRaise=function(frame) raised=frame end
t.mog:RevealPreview(preview)
local point,_,_,offset=preview:GetPoint()
assert(raised==preview and point=="LEFT" and offset>t.mog.frame:GetRight())
preview:ClearAllPoints()
preview:SetPoint("CENTER",UIParent,"CENTER",140,70)
t.mog:RevealPreview(preview)
assert(select(4,preview:GetPoint())==140)
''')

    def test_detached_cards_preview_in_the_native_mogit_room(self):
        self.check_bridge(r'''
        assert(t:Open());t:Flush()
        local module=t.mog:GetModule('NobleNext')
        module.strip.detach:Fire('OnClick');t:Flush()
        local row=t.mog.models[1];local preview
        for _,f in ipairs(t.frames) do
            if f.options and f.options.text=='В примерочную' and f.parent and f.parent.parent==row then preview=f end
        end
        assert(preview and preview:IsVisible(),'a detached catalogue keeps the preview action')
        preview:Fire('OnClick');t:Flush()
        assert(t.nativePreviewItem=='item:321:0','standalone previews keep using AddToPreview')
        assert(#t.mog.previews==1,'the native MogIt room is the standalone fitting room')
        ''')

    def test_open_repaints_the_cached_pending_first_page_once(self):
        self.check_bridge(r'''
        local row=t.mog.models[1]
        row.model.pending=true
        assert(t:Open())
        assert(row.data.sourceID==1001)
        local draws=#t.draws
        assert(draws==1,'the first render tried the pending projection')
        row.model.pending=nil
        t:Flush()
        assert(#t.draws==draws+1,'the deferred open pass must repaint a cached nil projection')
        assert(t.draws[#t.draws].source==1001 and t.draws[#t.draws].model==row.model,
            'the first page draws the selected model without scrolling')
        local label
        for _,f in ipairs(t.frames) do
            if f.kind=='FontString' and f.parent and f.parent.parent==row and f.text:find('321:',1,true) then label=f end
        end
        assert(label and label.text=='321:0','the pending marker must clear on the first page')
        t:Flush()
        assert(#t.draws==draws+1 and #t.timers==0,'the open pass is bounded to one repaint')
        ''')

    def test_primary_and_secondary_shoulders_use_boolean_locations(self):
        self.check_bridge(r'''
assert(t:Open('shoulders'));t:Flush()
assert(t.lastLocation[1]=='SHOULDERSLOT' and t.lastLocation[2]==false)
assert(t:Open('lshoulder'));t:Flush()
assert(t.lastLocation[1]=='SHOULDERSLOT' and t.lastLocation[2]==true)
''')

    def test_standalone_catalog_wear_uses_current_variant_without_a_wardrobe_session(self):
        self.check_bridge(r'''
t:Emit('PLAYER_LOGIN')
local row=t.mog.models[1];row.data.value={1001,1002};row.data.frame=row
t.mog:ModelUpdate(row,row.data.value)
local wear
for _,f in ipairs(t.frames) do if f.options and f.options.text=='Надеть' and f.parent.parent==row then wear=f end end
assert(wear and wear:IsVisible())
t.mog.Item_OnClick(row,'LeftButton',row.data)
assert(row.data.cycle==2 and row.data.sourceID==1001,'the native click leaves its sourceID unchanged')
wear:Fire('OnClick')
assert(t.worn[1]=='head' and t.worn[2]==321 and t.worn[3]==4)
assert(row.model.tried==1002,'the actual chosen source is drawn even when item links match')
for key,fn in pairs(t.apiBefore) do assert(t.mog[key]==fn,'vendor method replaced: '..key) end
''')

    def test_closing_the_integrated_catalog_restores_the_native_module(self):
        self.check_bridge(r'''
assert(t:Open());t:Flush()
t.mog.frame:Hide();t:Flush();t.mog.frame:Show();t:Flush()
assert(t.mog.active==t.ordinary,'a standalone reopen must not keep a context-free NobleNext catalog')
assert(not t.mog:GetModule('NobleNext').strip:IsShown())
''')

    def test_direct_wear_also_works_before_building_the_wardrobe(self):
        fixture = runtime.ROOT / "Addons/tests/fixtures/player_ux.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nSCENARIO='wear_unbuilt'\nassert(loadfile([["
                     + fixture.as_posix() + "]]))()")

    def test_rejected_projection_never_falls_back_to_native_full_torso(self):
        self.check_bridge(r'''
assert(t:Open('legs'));t:Flush()
local module=t.mog:GetModule('NobleNext');local row=t.mog.models[2]
local undressedNative=0
row.ApplyDress=function() undressedNative=undressedNative+1 end
row.model.TryOn=function() error('a redirected torso cannot be dressed through native TryOn') end
assert(t.bridge:Open('legs',function(item,variant) t.selected={item,variant} end,function() return false end))
t:Flush()
assert(undressedNative==0)
t.alt=true;module:OnClick(row,'LeftButton',row.data.value)
assert(t.selected[1]==263753 and t.selected[2]==2)
''')

    def test_synthetic_preview_sources_are_never_catalogued(self):
        self.check_bridge(r'''
local visual=257
local carrier=500000+visual*5+2
local item=1850000+math.floor(visual/128)*5+2
t.sources[carrier]={sourceID=carrier,itemID=item,itemModID=2,visualID=visual,categoryID=1,itemLink='item:'..item}
assert(t:Open());t:Flush()
assert(#t.mog.list==1,'preview-only carriers must be excluded in the adapter')
''')
