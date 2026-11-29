"""Bounded Retail actor callbacks and cold-catalogue request regressions."""
import lua_runtime as runtime


class MogItPerformance(runtime.LuaRuntimeCase):
    def check(self, body, options="{}"):
        fixture = runtime.ROOT / "Addons/tests/fixtures/mogit_performance.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nlocal setup=assert(loadfile([["
                     + fixture.as_posix() + "]]))();local t=setup(" + options + ");\n" + body)

    def test_standalone_actor_load_does_not_redress_forever(self):
        self.check(r'''
t:Standalone();t:Pump(60)
assert(#t.timers==0,'actor-ready callbacks must settle without feeding another load every frame')
assert(t.counts.tryOn<=36,'the unchanged first page must not keep calling TryOn')
''')

    def test_empty_catalog_search_does_not_warm_the_entire_item_database(self):
        self.check(r'''
assert(t:Catalog());t:Pump(2)
assert(#t.mog.list==1200)
assert(t:Requested()==0,'empty name search must not request metadata for all 1200 sources')
''')

    def test_first_page_waits_for_geometry_in_its_single_deferred_pass(self):
        self.check(r'''
for _,row in ipairs(t.mog.models) do row.model.geo=false end
assert(t:Catalog())
assert(t.counts.tryOn==0,'unready actors must not receive clothing writes')
for _,row in ipairs(t.mog.models) do row.model.geo=true end
t:Pump(3)
assert(t.counts.tryOn==18,'one deferred readiness pass must populate the first page without a mouse wheel event')
for _,row in ipairs(t.mog.models) do row.model:Fire('OnModelLoaded') end
t.mog:UpdateScroll();t.bridge:Refresh(true);t:Pump(5)
assert(t.counts.tryOn==18 and #t.timers==0,'ready completion must not restart the completed first page')
''')

    def test_first_page_is_repainted_once_when_its_initial_projection_was_pending(self):
        self.check(r'''
        local draws=0
        assert(t.bridge:Open('head',function() end,function()
            draws=draws+1
            -- The first page can cache a nil projection while item data/geometry
            -- is still streaming; one bounded pass after opening must repaint it.
            return draws>18 or nil
        end))
        t:Pump(3)
        assert(draws==36,'the open catalogue must repaint pending first-page cards once')
        t:Pump(120)
        assert(draws==36 and #t.timers==0,'the open-time repaint must settle without polling')
        ''')

    def test_ready_catalog_actor_notifications_settle_after_a_successful_draw(self):
        self.check(r'''
assert(t:Catalog());t:Pump(3)
local before=t.counts.tryOn
for _=1,1000 do for _,row in ipairs(t.mog.models) do row.model:Fire('OnModelLoaded') end end
for _=1,10 do t.mog:UpdateScroll();t.bridge:Refresh(true) end
t:Pump(60)
assert(#t.timers==0,'a successful render must not create an actor reload feedback loop')
assert(t.counts.tryOn==before,'unchanged successful page reprojected: '..before..' -> '..t.counts.tryOn)
''')

    def test_pending_catalog_actor_notifications_do_not_retry_forever(self):
        self.check(r'''
assert(t:Catalog());t:Pump(3)
local before=t.counts.tryOn
for _=1,1000 do for _,row in ipairs(t.mog.models) do row.model:Fire('OnModelLoaded') end end
for _=1,10 do t.mog:UpdateScroll();t.bridge:Refresh(true) end
t:Pump(60)
assert(#t.timers==0,'pending item data must wait for its data signal rather than repaint every frame')
assert(t.counts.tryOn==before,'unchanged pending page reprojected: '..before..' -> '..t.counts.tryOn)
''', '{pending=true}')

    def test_failed_catalog_actor_is_not_retried_by_background_updates(self):
        self.check(r'''
assert(t:Catalog());t:Pump(3)
local before=t.counts.tryOn
for _=1,1000 do for _,row in ipairs(t.mog.models) do row.model:Fire('OnModelLoaded') end end
for _=1,10 do t.mog:UpdateScroll();t.bridge:Refresh(true) end
t:Pump(60)
assert(#t.timers==0)
assert(t.counts.tryOn==before,'unchanged failed page reprojected: '..before..' -> '..t.counts.tryOn)
''', '{failed=true}')

    def test_background_refresh_preserves_the_selected_exact_variant(self):
        self.check(r'''
assert(t:Catalog());t:Pump(3)
local row=t.mog.models[1];local module=t.mog:GetModule('NobleNext')
module:OnClick(row,'LeftButton',row.data.value);t:Pump(3)
assert(row.data.cycle==2 and row.data.sourceID==50000)
local before=t.counts.tryOn
for _=1,10 do t.mog:UpdateScroll();t.mog:BuildList();t.bridge:Refresh(true) end
t:Pump(5)
assert(row.data.cycle==2 and row.data.sourceID==50000,'background updates must not cycle or reset the chosen source')
assert(t.counts.tryOn==before,'unchanged exact source must keep its projection through list rebuilding')
''', '{variants=true}')

    def test_name_search_loads_bounded_batches_and_coalesces_item_events(self):
        self.check(r'''
assert(t:Catalog());t:Pump(2)
local module=t.mog:GetModule('NobleNext')
module.strip.search:Type('Clothing');t:Pump(2)
assert(t:Requested()>0 and t:Requested()<=24,'name searches must not request 1200 cold items in one frame')
local builds=t.counts.builds
local scans=t.counts.scans
local batch={};for item in pairs(t.requests) do batch[#batch+1]=item end
for _,item in ipairs(batch) do t.cold[item]=false;t:Emit('ITEM_DATA_LOAD_RESULT',item,true) end
t:Pump(2)
assert(t.counts.builds==builds+1,'a batch of item events must rebuild the catalogue only once')
assert(t.counts.scans==scans,'item metadata updates must filter the cached scan instead of rescanning')
assert(t:Requested()>#batch and t:Requested()<=#batch+24,'the next batch has the same bounded request budget')
t.bridge:Close();t:Pump(4)
builds=t.counts.builds
scans=t.counts.scans
for item in pairs(t.requests) do t:Emit('ITEM_DATA_LOAD_RESULT',item,true) end
t:Pump(4)
assert(t.counts.builds==builds and t.counts.scans==scans,'a detached catalogue must not keep rebuilding after data arrives')
''')

    def test_collection_catalogue_events_never_rescan_or_rebuild(self):
        self.check(r'''
        for _,event in ipairs({'TRANSMOG_COLLECTION_UPDATED','TRANSMOG_COLLECTION_ITEM_UPDATE',
            'TRANSMOG_COLLECTION_SOURCE_ADDED','TRANSMOG_SEARCH_UPDATED'}) do
            assert(not t:Registered(event),'the catalogue adapter must not subscribe to '..event)
        end
        assert(t:Catalog());t:Pump(4)
        assert(#t.mog.list==1200)
        local scans,builds=t.counts.scans,t.counts.builds
        for _=1,12 do
            t:Emit('TRANSMOG_COLLECTION_ITEM_UPDATE')
            t:Emit('TRANSMOG_COLLECTION_UPDATED')
            t:Emit('TRANSMOG_COLLECTION_SOURCE_ADDED')
            t:Emit('TRANSMOG_SEARCH_UPDATED')
            t:Pump(1)
        end
        assert(t.counts.scans==scans,'12 frames of collection events must not rescan the C++ appearance API')
        assert(t.counts.builds==builds,'12 frames of collection events must not rebuild the full list every frame')
        assert(#t.mog.list==1200,'the open catalogue must stay intact through collection events')
        ''')

    def test_repeated_builds_and_search_reuse_the_cached_category_scan(self):
        self.check(r'''
        assert(t:Catalog());t:Pump(3)
        local scans=t.counts.scans
        assert(scans>0,'opening the catalogue must scan the appearance API once')
        for _=1,5 do t.mog:BuildList() end
        assert(#t.mog.list==1200)
        local module=t.mog:GetModule('NobleNext')
        module.strip.search:Type('Clothing');t:Pump(2)
        module.strip.search:Type('');t:Pump(2)
        for _=1,3 do t.mog:BuildList() end
        t:Pump(3)
        assert(t.counts.scans==scans,'repeated builds and search filtering must reuse the cached raw scan')
        assert(#t.mog.list==1200,'clearing the search must restore the cached catalogue')
        ''')

    def test_ready_helper_reuses_actor_completion_until_an_explicit_change(self):
        self.check(r'''
local model=t.node('DressUpModel');model.file=42
function model:GetModelFileID() return self.file end
local calls=0
local function render() calls=calls+1;model._nnDressSignature='applied' end
local bind=LibStub('NobleNextLib-1.0').Widgets.BindModelReady
local request=bind(model,render)
assert(bind(model,render)==request and not model.hooks.OnModelLoaded and #model.hooks.OnShow==1,
    'ready helper must bind OnShow once and never subscribe to dress-generated model loads')
request();t:Pump(3);assert(calls==1)
for _=1,100 do model:Fire('OnModelLoaded') end
t:Pump(3);assert(calls==1 and model._nnDressSignature=='applied','duplicate completions must preserve the settled projection')
request();t:Pump(3);assert(calls==2,'an explicit draft change starts a new render cycle')
model.file=43;model:Fire('OnModelLoaded');t:Pump(3)
assert(calls==2,'model-load notifications alone must not restart the projection')
request();t:Pump(3);assert(calls==3,'a caller resetting the base actor explicitly requests its ready pass')
''', '{sourceCount=18}')

    def test_ready_helper_resumes_after_hidden_or_unready_actor(self):
        self.check(r'''
local model=t.node('DressUpModel');local calls=0
local request=LibStub('NobleNextLib-1.0').Widgets.BindModelReady(model,function() calls=calls+1 end)
request();t:Pump(2);assert(calls==1)
model:Hide();model:Fire('OnModelLoaded');t:Pump(2);assert(calls==1)
model:Show();t:Pump(2);assert(calls==2,'showing a reused actor must start a fresh render cycle')
model.geo=false;model:Fire('OnModelLoaded');t:Pump(2);assert(calls==2)
model.geo=true;model:Fire('OnModelLoaded');t:Pump(2)
assert(calls==2,'geometry notifications must not implicitly reproject clothing')
request();t:Pump(2);assert(calls==3,'the owner releases a ready actor through an explicit request')
''', '{sourceCount=18}')

    def test_ready_helper_without_timer_runs_synchronously_without_load_feedback(self):
        self.check(r'''
C_Timer=nil
local model=t.node('DressUpModel');local calls=0
local request=LibStub('NobleNextLib-1.0').Widgets.BindModelReady(model,function()
    calls=calls+1
    model:Fire('OnModelLoaded')
end)
request();assert(calls==1)
model:Hide();model:Show();assert(calls==2)
for _=1,1000 do model:Fire('OnModelLoaded') end
assert(calls==2 and not model.hooks.OnModelLoaded)
''', '{sourceCount=18}')
