"""Actual wardrobe projection caches and item-directed single retry contracts."""
import lua_runtime as runtime


class ProjectionStability(runtime.LuaRuntimeCase):
    def check(self, body):
        fixture = runtime.ROOT / "Addons/tests/fixtures/player_ux.lua"
        text = fixture.read_text(encoding="utf-8")
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nSCENARIO='projection_stability'\n"
                     + text + r'''
local card=frame('DressUpModel')
local function event(item,success,name)
    name=name or 'ITEM_DATA_LOAD_RESULT'
    for _,f in ipairs(frames) do
        if f.events[name] and f.scripts.OnEvent then f.scripts.OnEvent(f,name,item,success) end
    end
end
if nextTimer then runNextTimer() end
''' + body)

    def test_redirected_robe_views_are_disjoint_and_switch_to_live_gear_after_apply(self):
        self.check(r'''
local function camera(f)
    f.parent=panel
    function f:GetParent() return self.parent end
    function f:SetParent(owner) self.parent=owner end
    function f:GetPosition() return self.zoom or 0,0,0 end
    function f:GetCameraPosition() return 3.22,0,0.84 end
    function f:GetBottom() return 10 end
    function f:SetPosition(x) self.zoom=x end
    function f:SetPaused(value) self.paused=value end
    function f:SetHeight(value) self.clipHeight=value end
    function f:GetLight() return true,{} end
    function f:SetLight() end
    function f:FreezeAnimation() error("a projected robe must not freeze the character") end
    function f:SetAnimation(id,variation) assert(id==0 and variation==0); self.playing=true end
    function f:SetClipsChildren(value) self.clip=value end
    function f:GetModelAlpha() return self.alpha or 1 end
    function f:SetModelAlpha(a) self.alpha=a end
    return f
end
camera(card);camera(panel)
CreateFrame=function(kind) return camera(frame(kind)) end
gear.legs='[229288,3]'
click('Обновить');snapshot(gear)
slot(11);click('Каталог MogIt')
card.redirectRobe=true
local sentBefore=#sent
picked(271531,1)
assert(drawCard(card,robeSource)==true and #sent==sentBefore)
local hem=card._nnHem
assert(hem and hem:IsShown() and hem.clip and hem.upper.clip and card.parent==hem.upper)
assert(card.playing and hem.actor.playing and hem.actor:GetItemTransmogInfo(5).appearanceID==robeSource)
assert(card:GetItemTransmogInfo(5).appearanceID~=robeSource)
click('Применить');snapshot(gear)
assert(command()=='display legs 271531 v1');finish()
gear.legs='[271531,1]';snapshot(gear)
assert(drawCard(card,robeSource)==true and card._nnWorn.actor.unit=='player')
assert(card.alpha==0 and card.playing and not hem:IsShown() and not hem.upper.clip)
ns.ClearDisplayProjection(card)
assert(card.alpha==1 and not card._nnWorn:IsShown() and not card._nnDressSignature)
-- The native equipped catalogue must not depend on the selected draft.
wornLook[7]={appearanceID=robeSource}
wornLook[5]={appearanceID=106005}
local original=ns.EquippedRobeSource()
assert(original==robeSource)
function card:TryOn(id) self.tried=id;return 0 end
local before=#sent
assert(ns.DrawEquippedCandidate(card,311812,'chest',original))
assert(card.tried==311812 and hem.actor:GetItemTransmogInfo(5).appearanceID==robeSource)
local height=hem.clipHeight
card.zoom=1.17;card._nnPaused=true;hem.scripts.OnUpdate(hem)
assert(hem.clipHeight<height and hem.actor.zoom==card.zoom and hem.actor.paused)
card._nnPaused=false;hem.scripts.OnUpdate(hem)
assert(not hem.actor.paused)
hem.scripts.OnHide(hem)
assert(hem.actor.zoom==0 and not hem.x,'hidden camera must release its old zoom')
ns.ClearDisplayProjection(card)
assert(ns.DrawEquippedCandidate(card,50123,'head',original))
assert(card:GetItemTransmogInfo(5).appearanceID==106005 and hem.actor.zoom==card.zoom)
ns.ClearDisplayProjection(card)
assert(ns.DrawEquippedCandidate(card,legsSource,'legs',original))
assert(not hem:IsShown() and card:GetItemTransmogInfo(5).appearanceID==106005)
wornLook[7]={appearanceID=legsSource}
assert(not ns.EquippedRobeSource() and #sent==before)
''')

    def test_failed_and_pending_results_do_not_redress_an_unchanged_candidate(self):
        self.check(r'''
card.tryOnOverride=function(_,_,slotID)
    if slotID==5 then return Enum.ItemTryOnReason.NotEquippable end
end
assert(drawCard(card,legsSource)==false)
local writes=#card.writes
for _=1,100 do assert(drawCard(card,legsSource)==false) end
assert(#card.writes==writes and not nextTimer,'permanent failure must be cached without background work')
card._nnDressSignature=nil
card.tryOnOverride=function(_,_,slotID)
    if slotID==5 then return Enum.ItemTryOnReason.DataPending end
end
assert(drawCard(card,legsSource)==nil)
writes=#card.writes
for _=1,100 do assert(drawCard(card,legsSource)==nil) end
assert(#card.writes==writes and not nextTimer,'pending status must also be cached without polling')
''')

    def test_only_a_matching_success_signal_permits_one_debounced_retry(self):
        self.check(r'''
card.tryOnOverride=function(_,_,slotID)
    if slotID==5 then return Enum.ItemTryOnReason.DataPending end
end
assert(drawCard(card,legsSource)==nil)
local writes=#card.writes
event(12345,true);event(123,true);assert(not nextTimer and #card.writes==writes,'unrelated and ready draft slots cannot release the pending candidate')
event(229297,true);assert(nextTimer and nextTimer.delay>=0.4)
local timer=nextTimer
event(229297,true,'GET_ITEM_INFO_RECEIVED');assert(nextTimer==timer,'duplicate load events share one timer')
runNextTimer()
assert(#card.writes>writes and drawCard(card,legsSource)==false,'still-pending second pass becomes terminal')
writes=#card.writes
for _=1,100 do event(229297,true);assert(drawCard(card,legsSource)==false) end
assert(not nextTimer and #card.writes==writes,'a candidate receives only one retry')
assert(drawCard(card,robeSource)==nil,'a changed candidate starts a new bounded cycle')
event(271531,true);assert(nextTimer and nextTimer.delay>=0.4)
card.tryOnOverride=nil;runNextTimer()
assert(drawCard(card,robeSource)==true,'loaded data becomes renderable on the authorized retry')
''')

    def test_failed_or_hidden_item_events_never_issue_a_retry(self):
        self.check(r'''
card.tryOnOverride=function(_,_,slotID)
    if slotID==5 then return Enum.ItemTryOnReason.DataPending end
end
assert(drawCard(card,legsSource)==nil)
local writes=#card.writes
event(229297,false)
assert(not nextTimer and #card.writes==writes and drawCard(card,legsSource)==false)
card._nnDressSignature=nil
assert(drawCard(card,legsSource)==nil)
writes=#card.writes
card:Hide();event(229297,true)
assert(not nextTimer and #card.writes==writes,'hidden actors do not receive data retries')
''')

    def test_fitted_carrier_load_can_release_only_its_original_pending_projection(self):
        self.check(r'''
local alias=500000+legsVisual*5+1
local carrier=1850000+math.floor(legsVisual/128)*5+1
equipTypes[carrier]='INVTYPE_CHEST'
newSources[alias]={itemID=carrier,itemModID=1+legsVisual%128,visualID=legsVisual}
card.tryOnOverride=function(_,_,slotID)
    if slotID==5 then return Enum.ItemTryOnReason.DataPending end
end
assert(drawCard(card,legsSource)==nil)
local writes=#card.writes
event(carrier,true);assert(nextTimer and nextTimer.delay>=0.4 and #card.writes==writes)
card.tryOnOverride=nil;runNextTimer()
assert(drawCard(card,legsSource)==true and card:GetItemTransmogInfo(5).appearanceID==alias,
    'the loaded carrier retries the original item in the requested slot without changing its identity')
''')

    def test_hide_or_detach_cancels_projection_work_even_when_a_load_was_queued(self):
        self.check(r'''
card.tryOnOverride=function(_,_,slotID)
    if slotID==5 then return Enum.ItemTryOnReason.DataPending end
end
assert(drawCard(card,legsSource)==nil)
event(229297,true);assert(nextTimer)
local writes=#card.writes
ns.MogItBridge:Close();runNextTimer()
assert(#card.writes==writes,'a detached catalog must not receive a stored wardrobe projection')
click('Каталог MogIt');card._nnDressSignature=nil
assert(drawCard(card,legsSource)==nil)
event(229297,true);assert(nextTimer)
local timer=nextTimer
writes=#card.writes
panel:Hide();panel.scripts.OnHide(panel)
assert(not nextTimer,'hiding the wardrobe cancels its queued item retry')
timer.fn()
assert(#card.writes==writes,'a cancelled timer cannot repaint a hidden wardrobe')
event(229297,true);timer.fn()
assert(#card.writes==writes and not nextTimer,'cancelled callbacks and hidden events cannot restart projection work')
''')

    def test_one_item_completion_does_not_redress_other_pending_cards(self):
        self.check(r'''
card.tryOnOverride=function(_,_,slotID)
    if slotID==5 then return Enum.ItemTryOnReason.DataPending end
end
local other=frame('DressUpModel');other.tryOnOverride=card.tryOnOverride
assert(drawCard(card,legsSource)==nil and drawCard(other,robeSource)==nil)
local writes,otherWrites=#card.writes,#other.writes
event(229297,true);assert(nextTimer);runNextTimer()
assert(#card.writes>writes and #other.writes==otherWrites,
    'only models waiting for the completed item may spend their single retry')
assert(drawCard(other,robeSource)==nil and #other.writes==otherWrites)
''')
