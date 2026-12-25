"""Session metadata, detached actions and transient catalogue geometry."""
import lua_runtime as runtime


class MogItContextStability(runtime.LuaRuntimeCase):
    def check(self, body):
        fixture = runtime.ROOT / "Addons/tests/fixtures/mogit_bridge.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nlocal t=assert(loadfile([["
                     + fixture.as_posix() + "]]))()();\n" + body)

    def check_wardrobe(self, body):
        fixture = runtime.ROOT / "Addons/tests/fixtures/player_ux.lua"
        text = fixture.read_text(encoding="utf-8")
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nSCENARIO='projection_stability'\n"
                     + text + body)

    def test_wardrobe_preview_clears_the_controls_and_weapon_slots(self):
        self.check_wardrobe(r'''
local quick,apply
for _,f in ipairs(frames) do
    if f.options and f.options.text=="Без плеч" then quick=f.parent end
    if f.options and f.options.text=="Применить" then apply=f end
end
local quickY=quick.anchors.BOTTOM[4]
local applyY=apply.anchors.BOTTOM[4]
for _,view in ipairs({liveModel,model}) do
    local bg,_,x,y=table.unpack(view.anchors.BOTTOMRIGHT)
    local bottom=bg.anchors.BOTTOMRIGHT[2]+y
    assert(bottom>quickY+quick.height,"the actor overlaps the quick hide buttons")
    assert(bottom>applyY+apply.options.height,"the actor overlaps Apply")
    assert(-x>=slotButtons[1].width+8,"the actor overlaps a side slot")
end
for i=13,14 do
    local b=slotButtons[i]
    local x,y=table.unpack(b.anchors.BOTTOM)
    assert(y+b.height<quickY and math.abs(x)>b.width/2+apply.options.width/2,
           "weapon slot overlaps a wardrobe action")
    assert(math.abs(x)+b.width/2<=quick.width/2,"weapon slot escapes the compact control row")
end
''')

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

    def test_bound_catalog_opens_in_the_transmog_window_strata_and_is_raised(self):
        self.check(r'''
        local owner=t.node('Frame');owner:SetFrameStrata('DIALOG')
        local raised,toplevel=0,nil
        t.mog.frame.SetToplevel=function(self,value) toplevel=value end
        t.mog.frame.Raise=function(self) raised=raised+1 end
        assert(t.bridge:Open('head',function() end,function() return true end,{label='Head',owner=owner}))
        assert(t.mog.frame:GetFrameStrata()=='DIALOG','the catalogue must share the Transmog window strata')
        assert(toplevel==true and raised==1,'the catalogue must be top-level and raised above the window')
        t.bridge:Close();t:Flush()
        assert(t.mog.frame:GetFrameStrata()=='HIGH','closing the catalogue must restore the native strata')
        ''')

    def test_bound_catalog_uses_the_3d_host_registry_instead_of_copying_owner_strata(self):
        self.check(r'''
        local activated,raised,toplevel=0,0,nil
        t.ns.NNL.Window={Activate3DHost=function(frame)
            activated=activated+1
            frame:SetFrameStrata('DIALOG')
        end}
        local owner=t.node('Frame');owner:SetFrameStrata('MEDIUM')
        t.mog.frame.SetToplevel=function(self,value) toplevel=value end
        t.mog.frame.Raise=function(self) raised=raised+1 end
        assert(t.bridge:Open('head',function() end,function() return true end,{label='Head',owner=owner}))
        assert(activated==1 and raised==0,'the 3D-host registry owns strata and raising, not a manual Raise')
        assert(t.mog.frame:GetFrameStrata()=='DIALOG','the catalogue must be the active DIALOG 3D host')
        assert(toplevel==true,'the catalogue stays top-level inside its strata')
        t.bridge:Close();t:Flush()
        assert(t.mog.frame:GetFrameStrata()=='HIGH','closing the catalogue must restore the native strata')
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

    def test_catalog_owner_is_the_window_that_hosts_the_wardrobe_not_the_hidden_shell(self):
        self.check_wardrobe(r'''
-- Bug: Ctrl+Click / "В примерочную" used to receive ns._shell.frame as owner even
-- while the Transmog module lived in its mini/popout window. The shell is hidden
-- then, so the preview reopened an empty main window instead of the visible
-- Transmog mini window. The owner must be resolved from the actual parent chain.
UIParent=frame('Frame')
local shell=frame('Frame')
local content=frame('Frame');content.GetParent=function() return shell end
shell.GetParent=function() return UIParent end
local mini=frame('Frame')
local miniBody=frame('Frame');miniBody.GetParent=function() return mini end
mini.GetParent=function() return UIParent end
ns._shell={frame=shell}
local function captureOwner()
    local captured
    ns.MogItBridge.Open=function(_,slot,callback,draw,options) captured=options and options.owner;return true end
    click('Каталог MogIt')
    return captured
end
panel.GetParent=function() return miniBody end
assert(captureOwner()==mini,'a popped-out Transmog module must hand its mini window to MogIt, not the hidden shell')
panel.GetParent=function() return content end
assert(captureOwner()==shell,'a docked Transmog module must hand the main shell to MogIt')
''')

    def test_recreated_projection_state_does_not_cancel_the_authorized_item_retry(self):
        self.check_wardrobe(r'''
-- Bug: the catalogue's open-time readiness pass cleared frame.model._nnDressSignature
-- while an item-directed projection was pending. That re-created the projection
-- state object, so retryData's identity check (projections[target] == state) no
-- longer matched and the one authorized retry was silently dropped: the first
-- page kept showing "itemID:modID ..." until the user scrolled to page 2.
local card=frame('DressUpModel')
card.tryOnOverride=function(_,attempt,slotID)
    if slotID==5 then return Enum.ItemTryOnReason.DataPending end
end
local function event(item,success)
    for _,f in ipairs(frames) do
        if f.events.ITEM_DATA_LOAD_RESULT and f.scripts.OnEvent then
            f.scripts.OnEvent(f,'ITEM_DATA_LOAD_RESULT',item,success)
        end
    end
end
assert(drawCard(card,legsSource)==nil)
event(229297,true)
assert(nextTimer,'the matching load still authorizes the single retry')
-- The open-time readiness pass runs after the load event but before the 0.4s
-- retry: re-rendering the same signature replaces the projection state object.
card._nnDressSignature=nil
assert(drawCard(card,legsSource)==nil,'an intermediate pass may re-render the same pending signature')
card.tryOnOverride=nil
local writes=#card.writes
runNextTimer()
assert(#card.writes>writes,'a re-created projection state must not cancel the authorized retryData')
assert(drawCard(card,legsSource)==true,'the retried projection becomes terminal for the same signature')
''')
