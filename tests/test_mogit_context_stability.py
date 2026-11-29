"""Session metadata, detached actions and transient catalogue geometry."""
import lua_runtime as runtime


class MogItContextStability(runtime.LuaRuntimeCase):
    def check(self, body):
        fixture = runtime.ROOT / "Addons/tests/fixtures/mogit_bridge.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nlocal t=assert(loadfile([["
                     + fixture.as_posix() + "]]))()();\n" + body)

    def test_failed_metadata_is_requested_once_across_reopened_contexts(self):
        self.check(r'''
t.cold[321]=true
assert(t:Open());t:Flush()
t.mog:GetModule('NobleNext').strip.search:Type('Hat');t:Flush()
assert(t.requests[321]==1)
t.bridge:Close();t:Emit('ITEM_DATA_LOAD_RESULT',321,false);t:Flush()
assert(t:Open());t:Flush()
t.mog:GetModule('NobleNext').strip.search:Type('Hat');t:Flush()
assert(t.requests[321]==1,'a failed ID must not restart requests in a new slot context')
''')

    def test_detached_load_results_release_the_global_request_capacity(self):
        self.check(r'''
t.sources={}
for i=1,25 do
    local item,source,visual=60000+i,70000+i,80000+i
    t.sources[source]={sourceID=source,itemID=item,itemModID=0,visualID=visual,categoryID=1,itemLink='item:'..item..':0'}
    t.cold[item]=true
end
assert(t:Open());t:Flush()
t.mog:GetModule('NobleNext').strip.search:Type('Clothing');t:Flush()
local requested={};for item in pairs(t.requests) do requested[#requested+1]=item end
assert(#requested==24)
t.bridge:Close()
for _,item in ipairs(requested) do t:Emit('ITEM_DATA_LOAD_RESULT',item,false) end
t:Flush()
assert(t:Open());t:Flush()
t.mog:GetModule('NobleNext').strip.search:Type('Clothing');t:Flush()
local count=0;for _,calls in pairs(t.requests) do assert(calls==1);count=count+1 end
assert(count==25,'the next context can request the remaining item after detached results arrive')
''')

    def test_failed_search_batch_advances_without_rebuilding_or_repeating_ids(self):
        self.check(r'''
t.sources={}
for i=1,30 do
    local item,source,visual=60000+i,70000+i,80000+i
    t.sources[source]={sourceID=source,itemID=item,itemModID=0,visualID=visual,categoryID=1,itemLink='item:'..item..':0'}
    t.cold[item]=true
end
local scans=0;local get=C_TransmogCollection.GetCategoryAppearances
C_TransmogCollection.GetCategoryAppearances=function(...) scans=scans+1;return get(...) end
assert(t:Open());t:Flush()
t.mog:GetModule('NobleNext').strip.search:Type('Clothing');t:Flush()
local before=scans;local batch={};for item in pairs(t.requests) do batch[#batch+1]=item end
assert(#batch==24)
for _,item in ipairs(batch) do t:Emit('ITEM_DATA_LOAD_RESULT',item,false) end
t:Flush()
assert(scans==before,'failed names cannot change the visible results or rebuild the catalogue')
local count=0;for _,calls in pairs(t.requests) do assert(calls==1);count=count+1 end
assert(count==30,'failure results refill the bounded request queue without rescanning the catalogue')
''')

    def test_detaching_with_an_empty_native_view_retains_cards_and_both_actions(self):
        self.check(r'''
assert(t:Open());t:Flush()
local module=t.mog:GetModule('NobleNext')
module.strip.detach:Fire('OnClick');t:Flush()
assert(not module.strip:IsShown() and #t.mog.list==1)
local row=t.mog.models[1];local wear,preview,label
for _,f in ipairs(t.frames) do
    if f.options and f.parent and f.parent.parent==row then
        if f.options.text=='Надеть' then wear=f elseif f.options.text=='В примерочную' then preview=f end
    end
    if f.kind=='FontString' and f.parent and f.parent.parent==row and f.text:find('321:',1,true) then label=f end
end
assert(wear and preview and wear:IsVisible() and preview:IsVisible() and label:IsVisible())
wear:Fire('OnClick');assert(t.worn[1]=='head' and t.worn[2]==321 and t.worn[3]==0)
preview:Fire('OnClick');assert(t.nativePreviewItem=='item:321:0')
t.mog.active:OnClick(row,'LeftButton',row.data.value)
wear:Fire('OnClick');assert(t.worn[3]==4)
t.mog:BuildList();t:Flush()
assert(row.data.cycle==2 and row.data.sourceID==1002,'a retained unlinked view keeps its explicit variant')
t.bridge:Close();t:Flush();assert(t.mog.active==t.ordinary)
''')

    def test_detaching_without_a_previous_native_module_keeps_a_standalone_snapshot(self):
        self.check(r'''
t.mog.active=nil
assert(t:Open());t:Flush()
local module=t.mog:GetModule('NobleNext')
module.strip.detach:Fire('OnClick');t:Flush()
assert(#t.mog.list==1 and not module.strip:IsShown())
assert(t:Open('legs'));t:Flush()
t.bridge:Close();t:Flush();assert(t.mog.active==nil,'reopening a detached snapshot must preserve the original nil module')
''')

    def test_strip_uses_transient_inset_space_and_restores_native_geometry(self):
        self.check(r'''
local inset=t.mog.frame.Inset
local originalTop={inset:GetPoint(1)};local originalBottom={inset:GetPoint(2)}
local height=t.mog.frame:GetHeight();local cardHeight=t.mog.models[1]:GetHeight()
assert(t:Open());t:Flush()
local module=t.mog:GetModule('NobleNext');local stripPoint={module.strip:GetPoint(1)}
assert(stripPoint[1]=='TOPLEFT' and stripPoint[3]=='TOPLEFT' and stripPoint[5]<=-60)
assert(select(5,inset:GetPoint(1))==originalTop[5]-92)
assert(t.mog.models[1]:GetHeight()<cardHeight and t.mog.frame:GetHeight()==height)
t.bridge:Close();t:Flush()
for i,value in ipairs(originalTop) do assert(select(i,inset:GetPoint(1))==value) end
for i,value in ipairs(originalBottom) do assert(select(i,inset:GetPoint(2))==value) end
assert(t.mog.models[1]:GetHeight()==cardHeight and t.mog.frame:GetHeight()==height)
assert(MogItDB.userPreference=='keep')
''')

    def test_unlinked_snapshot_does_not_start_native_cold_item_update_loops(self):
        self.check(r'''
assert(t:Open());t:Flush()
local row=t.mog.models[1];local applied,tried=0,0
row.ApplyDress=function() applied=applied+1 end
row.model.TryOn=function() tried=tried+1 end
t.mog.Item_FrameUpdate=function() error('owned snapshots must not invoke the native cold-item updater') end
t.mog:GetModule('NobleNext').strip.detach:Fire('OnClick');t:Flush()
assert(applied==1 and tried==1)
for _=1,20 do t.mog:UpdateScroll(1) end;t:Flush()
assert(applied==1 and tried==1 and not t.mog.doModelUpdate,'an unchanged snapshot remains idle on background scroll updates')
''')

    def test_reopening_an_already_linked_catalog_builds_the_list_once(self):
        self.check(r'''
local scans=0;local get=C_TransmogCollection.GetCategoryAppearances
C_TransmogCollection.GetCategoryAppearances=function(...) scans=scans+1;return get(...) end
assert(t:Open());t:Flush();local before=scans
assert(t:Open());t:Flush()
assert(scans==before+1,'programmatic search reset must not schedule a second full build on reopen')
''')
