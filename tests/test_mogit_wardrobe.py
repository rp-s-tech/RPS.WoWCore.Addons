"""NobleNext adapter against the unchanged MogIt module API."""
import lua_runtime as runtime


class MogItWardrobe(runtime.LuaRuntimeCase):
    def check_bridge(self, body, options="{}"):
        fixture = runtime.ROOT / "Addons/tests/fixtures/mogit_bridge.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nlocal setup=assert(loadfile([["
                     + fixture.as_posix() + "]]))();local t=setup(" + options + ");\n" + body)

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

    def test_fitting_room_keeps_redirected_exact_source_and_restores_native_items(self):
        self.check_bridge(r'''
local room=t:Preview();local untouched=t:Preview()
t.mog.activePreview=room
assert(t:Open('legs'));t:Flush()
local row=t.mog.models[2]
assert(row.data.sourceID==2600)
local module=t.mog:GetModule('NobleNext')
module:OnClick(row,'RightButton',row.data.value);t:Flush()
local view=t.draws[#t.draws]
assert(view.model==room.model.model and view.overrides.legs==2600 and not view.overrides.chest)
assert(view.overrides.head==1001 or view.overrides.head==1002)
assert(room.slots.LegsSlot.item==nil and room.slots.HeadSlot.item=='item:321:0')
assert(room.slots.LegsSlot.icon.texture=='icon/263753')
assert(not untouched.slots.LegsSlot.icon.texture)
local count=#t.draws
room.model.model:Fire('OnModelLoaded');t:Flush();assert(#t.draws==count)
room.model.model._nnReadyRequest();t:Flush();assert(#t.draws>count)
t.mog.view.DelItem('LegsSlot',room);t:Flush()
assert(not t.draws[#t.draws].overrides.legs and room.slots.LegsSlot.icon.texture=='empty')
module:OnClick(row,'RightButton',row.data.value);t:Flush()
assert(t:Open('chest'));t:Flush()
assert(room.slots.LegsSlot.icon.texture=='empty','switching the destination clears the temporary candidate')
t.bridge:Close();t:Flush()
assert(room.restored and room.restored>0 and room.slots.HeadSlot.item=='item:321:0')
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

    def test_detach_restores_all_rooms_that_received_a_temporary_candidate(self):
        self.check_bridge(r'''
local first=t:Preview();local second=t:Preview();t.mog.activePreview=first
assert(t:Open('legs'));t:Flush()
local row=t.mog.models[2];local module=t.mog:GetModule('NobleNext')
module:OnClick(row,'RightButton',row.data.value);t:Flush()
t.mog:ActivatePreview(second)
module:OnClick(row,'RightButton',row.data.value);t:Flush()
t.bridge:Close();t:Flush()
assert(first.restored and second.restored,'every modified actor must return to its native room state')
assert(first.slots.LegsSlot.icon.texture=='empty' and second.slots.LegsSlot.icon.texture=='empty')
assert(not first.slots.LegsSlot.item and not second.slots.LegsSlot.item)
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
