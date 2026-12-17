"""NobleNext adapter against the unchanged MogIt module API."""
import lua_runtime as runtime


class MogItWardrobe(runtime.LuaRuntimeCase):
    def check_bridge(self, body, options="{}"):
        fixture = runtime.ROOT / "Addons/tests/fixtures/mogit_bridge.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nlocal setup=assert(loadfile([["
                     + fixture.as_posix() + "]]))();local t=setup(" + options + ");\n" + body)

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
