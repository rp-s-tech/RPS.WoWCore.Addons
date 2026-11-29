"""RP draft and pinned speech transitions on the existing UI harnesses."""
import lua_runtime as runtime


class RpUiPolish(runtime.LuaRuntimeCase):
    def test_mogit_availability_is_owned_by_the_bridge(self):
        body = self.fixture("player_ux.lua") + r'''
ns.MogItBridge={IsAvailable=function() return false,'Неподдерживаемый API MogIt.' end,Close=function() end}
MogIt={frame={}}
slot(1)
local catalog
for _,f in ipairs(frames) do if f.options and f.options.text=='Каталог MogIt' then catalog=f end end
assert(catalog and not catalog.enabled and catalog.reason=='Неподдерживаемый API MogIt.')
ns.MogItBridge.IsAvailable=function() return true end
slot(1)
assert(catalog.enabled,'ordinary MogIt does not need a patched OpenNobleNextCatalog function')
assert(MogIt.OpenNobleNextCatalog==nil)
'''
        self.execute(body, "SCENARIO='wardrobe'")

    def test_shared_form_tracker_normalizes_and_tooltips_bind_once(self):
        self.execute(r'''
local lib={Runtime={Util={}},Theme={},Widgets={},Layout={}}
LibStub=function() return lib end
assert(loadfile(ROOT..'/Addons/NobleNextLib/Core/Util.lua'))()
assert(loadfile(ROOT..'/Addons/NobleNextLib/Widgets/Button.lua'))()
assert(loadfile(ROOT..'/Addons/NobleNextLib/Layout/Layout.lua'))()
local function box(text)
    return {text=text,GetText=function(self) return self.text end,
        SetDirtyState=function(self,value) self.dirty=value end}
end
local submit={SetActiveState=function(self,value) self.active=value end}
local tracker=lib.Layout.CreateFormTracker({submitButton=submit})
local first,second=box('1'),box('')
local function normalize(value) return tonumber(value) or (value=='' and 0 or value) end
tracker:Register('first',first,normalize);tracker:Register('second',second,normalize)
tracker:SetSnapshot({first=1,second=''})
first.text='01';second.text='0';assert(not tracker:SyncVisuals() and not submit.active)
first.text='bad';assert(tracker:SyncVisuals() and first.dirty and submit.active)
assert(first._rpsBaseline=='1','typing or failed writes cannot accept a snapshot')
tracker:SetSnapshot({first='bad',second=0});assert(not tracker:IsDirty())
tracker:SetSnapshot(nil);first.text='-';assert(not tracker:SyncVisuals())
assert(lib.Runtime.Util.Integer('1.5',0,10)==nil and lib.Runtime.Util.Integer('1e999')==nil)
assert(lib.Runtime.Util.Trim('  hello  ')=='hello')
local function node()
    return {hooks={},scripts={OnEnter=function() end},GetScript=function(self,key) return self.scripts[key] end,
        SetScript=function(self,key,fn) self.scripts[key]=fn end,
        HookScript=function(self,key,fn) self.hooks[key]=self.hooks[key] or {};table.insert(self.hooks[key],fn) end}
end
local owner,seen,hidden
GameTooltip={SetOwner=function(_,value) owner=value end,SetText=function(_,text) seen=text end,
    AddLine=function() end,Show=function() end,Hide=function() hidden=true end,
    IsOwned=function(_,value) return value==owner end}
local a,b=node(),node()
lib.Widgets.SetTooltip(a,'old');lib.Widgets.SetTooltip(a,'new')
lib.Widgets.SetTooltip(b,function(self) return self.title,'body' end)
assert(#a.hooks.OnEnter==1 and a.hooks.OnEnter[1]==b.hooks.OnEnter[1])
a.hooks.OnEnter[1](a);assert(seen=='new')
b.title='recycled';b.hooks.OnEnter[1](b);assert(seen=='recycled')
a.hooks.OnLeave[1](a);assert(not hidden)
b.hooks.OnLeave[1](b);assert(hidden)
''')

    def test_wardrobe_reuses_complete_projection_and_invalidates_reset_or_draft(self):
        body = self.fixture("player_ux.lua") + r'''
local card=frame('DressUpModel')
assert(drawCard(card,106005)==true)
local writes=#card.writes
assert(drawCard(card,106005)==true and #card.writes==writes,'identical cards must not redress')
assert(drawCard(card,106006)==true and #card.writes>writes,'candidate changes must redress')
writes=#card.writes;card._nnDressSignature=nil
assert(drawCard(card,106006)==true and #card.writes>writes,'native reset must invalidate the cache')
click('Без шлема и плаща')
writes=#card.writes
assert(drawCard(card,106006)==true and #card.writes>writes,'draft edits invalidate every affected card')
card.geo=false;card.IsGeoReady=function(self) return self.geo end
writes=#card.writes
assert(drawCard(card,106006)==nil and #card.writes==writes and not card._nnDressSignature)
card.geo=true;assert(drawCard(card,106006)==true and #card.writes>writes)
card:Hide();assert(drawCard(card,106006)==nil and not card._nnDressSignature,'hidden actors cannot keep successful projections')
card:Show();assert(drawCard(card,106006)==true)
'''
        self.execute(body, "SCENARIO='cards'")

    def fixture(self, name):
        return (runtime.ROOT / "Addons/tests/fixtures" / name).read_text(encoding="utf-8")

    def execute(self, body, prelude=""):
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\n" + prelude
                     + "\nassert(load([====[" + body + "]====]))()")

    def test_quick_outfits_stage_only_equipped_slots_and_both_shoulders(self):
        body = self.fixture("player_ux.lua") + r'''
gear.back, gear.shoulders, gear.lshoulder = "[900,0]", "[456,0]", "[789,0]"
click("Обновить"); snapshot(gear)
local before = #sent
click("Без шлема и плаща"); click("Без плеч")
assert(#sent == before, "quick looks must never send commands")
for _, index in ipairs({1, 2, 3, 4}) do
    slot(index)
    assert(edits[1]:GetText() == "-1", "both shoulders must be hidden, including asymmetric outfits")
    assert(slotButtons[index].hidden.shown)
end
click("Применить"); snapshot(gear)
assert(command() == "display head -1")
finish(); assert(command() == "display shoulders -1")
finish(); assert(command() == "display back -1")
finish(); snapshot(gear)
'''
        self.execute(body, "SCENARIO='wardrobe'")

    def test_pinned_speech_survives_history_rotation_and_selection_never_sends(self):
        body = self.fixture("master_ux.lua") + r'''
selectPreset('NobleNextMasterChatDropdown', 'Реплика NPC')
named.ChatBox:SetText('Заготовленная речь'); click('Отправить')
local before = #commands
click('Закрепить')
assert(#commands == before and #NobleNextCharDB.masterSpeechPins == 1)
for i=1,12 do named.ChatBox:SetText('Реплика '..i); click('Отправить') end
assert(NobleNextCharDB.masterSpeechPins[1].text == 'Заготовленная речь')
local pin = find('Открепить')
before = #commands
pin.parent.scripts.OnClick()
assert(#commands == before and named.ChatBox:GetText() == 'Заготовленная речь')
named.ChatBox.scripts.OnTextChanged(named.ChatBox)
local found = false
for _, f in ipairs(frames) do
    if f.text == '|cfffffb9fTest NPC говорит: «Заготовленная речь»|r' then found = true end
end
assert(found, 'preview must reflect the selected message mode')
click('Открепить')
assert(#NobleNextCharDB.masterSpeechPins == 0 and #commands == before)
'''
        self.execute(body)

    def test_battle_dirty_state_reverts_and_health_is_not_inferred_from_missing_data(self):
        body = self.fixture("rps_combat_client.lua")
        # Instrument presentation only; keep the server/client harness unchanged.
        body = body.replace('function f:SetEnabled(value)',
                            'function f:SetActiveState(value) self.active=value end\n    function f:SetEnabled(value)', 1)
        extra = r'''
function cases.polish()
    cases.dm()
    local target={targetGuid="Creature-3", revision=1, name="NPC", canEdit=true, inSystem=true,
        curHealth=10,maxHealth=10,curEnergy=0,maxEnergy=0,weaponDice="1d6",blockDice="1d4",stats={accuracy=1}}
    H.SyncTarget(nil,target)
    local field, save
    for _, f in ipairs(frames) do
        if f.kind=="EditBox" and f._rpsBaseline=="10" and not field then field=f end
        if f.text=="Сохранить цель" then save=f end
    end
    assert(field and save and not save.active)
    field:SetText("9"); assert(save.active)
    field:SetText("10"); assert(not save.active, "returning to the snapshot clears the dirty highlight")
    local function has(text)
        for _, f in ipairs(frames) do if f.text==text then return true end end
    end
    assert(has("|cff66dd66Полные силы|r"))
    target.curHealth=4; H.SyncTarget(nil,target)
    assert(has("|cffff8844Тяжело ранен|r"))
    target.curHealth=0; H.SyncTarget(nil,target)
    assert(has("|cffcc5555Повержен / без сознания (0 ОЗ)|r"))
    target.curHealth=nil; H.SyncTarget(nil,target)
    assert(not has("|cffcc5555Повержен / без сознания (0 ОЗ)|r"))
end
'''
        body = body.replace("return cases", extra + "\nreturn cases")
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nlocal cases=assert(load([====["
                     + body + "]====]))(); cases.polish()")

    def test_phase_forms_compact_header_and_current_phase_button(self):
        body = self.fixture("phase_ux.lua") + r'''
local badge
for _, f in ipairs(frames) do if f.text == 'Вы находитесь в этой фазе' then badge=f end end
assert(badge)
click('Обзор'); local expanded=badge.parent:GetHeight()
click('Настройки'); assert(badge.parent:GetHeight()<expanded)
for _, f in ipairs(frames) do
    if f.kind=='ScrollFrame' and f.parent==badge.parent then assert(f:GetHeight()>0) end
end
click('Права'); assert(badge.parent:GetHeight()<expanded)
P.State.current.phase='42'; events.NOBLENEXT_PHASE_CHANGED()
assert(badge:IsShown() and not find('Уже в фазе').enabled)
click('Обзор'); assert(badge.parent:GetHeight()==expanded)
P.State.current.phase='0'; events.NOBLENEXT_PHASE_CHANGED()
assert(not badge:IsShown() and find('Войти').enabled)
P.State.current.phase='#00042'; events.context()
assert(badge:IsShown() and not find('Уже в фазе').enabled)
P.State.current=nil; P.State.details['42'].info.isCurrent=true; events.context()
assert(badge:IsShown())
P.State.current={phase='0'}; events.context()
assert(not badge:IsShown(), 'explicit leave outranks current-phase hints')
P.State.current=nil; P.State.details['42'].info.isCurrent=nil
P.State.details['42'].info.enabled='1'; events.context()
assert(not badge:IsShown(), 'an enabled phase is not the current player context')
'''
        self.execute(body)

    def test_mapper_caption_geometry_and_poi_description_viewport(self):
        body = self.fixture("gm_ux.lua")
        body = body.replace('function f:SetText(text)',
                            'function f:SetTextInsets(...) self.insets={...} end\n    function f:SetText(text)', 1)
        marker = '-- The new supplied sheet is used at full UVs without runtime composition.'
        checks = r'''
local captionCount=0
for _, f in ipairs(frames) do
    if f.captionFrame then
        captionCount=captionCount+1
        contains(f.captionFrame, f)
        assert(f.captionFrame:GetHeight()>=f:GetHeight()+14)
    end
end
assert(captionCount>=15, 'mini captions need their own reserved row height')
'''
        self.assertIn(marker, body)
        body = body.replace(marker, checks + marker, 1)
        marker = 'assert(ownerLabel.width==98'
        checks = r'''
local desc
for _, f in ipairs(frames) do if f.name and f.name:find('PoiDesc',1,true) then desc=f end end
assert(desc and table.concat(desc.insets, ',')=='8,22,8,8')
assert(descriptionShell:GetHeight()==52, 'minimum shell must keep the footer visible')
poiParent.bounds={0,0,606,650}
descriptionShell.parent.scripts.OnSizeChanged(descriptionShell.parent)
assert(descriptionShell:GetHeight()==130, 'large shell must expose the lore viewport')
poiParent.bounds={0,0,606,446}
descriptionShell.parent.scripts.OnSizeChanged(descriptionShell.parent)
local testRow=object('Button')
lists[#lists].opts.renderRow(testRow,{id=99,name='Длинное название точки',desc='Описание',iconKey='Tavern'})
assert(testRow.fs.wordWrap==false and testRow.scripts.OnEnter and testRow.scripts.OnLeave)
'''
        self.assertIn(marker, body)
        body = body.replace(marker, checks + marker, 1)
        self.execute(body)

    def test_battle_empty_state_and_refresh_use_existing_sync(self):
        body = self.fixture("rps_combat_client.lua")
        extra = r'''
function cases.layout()
    cases.dm()
    R.target,R.focus,R.remembered=nil,nil,nil
    ns.Emit('RPS_TARGET_CHANGED',nil)
    local dashes,refresh,save,xp=0,nil,nil,nil
    for _, f in ipairs(frames) do
        if f.kind=='EditBox' and f.text=='-' then dashes=dashes+1; assert(not f.enabled) end
        if f.text=='Обновить цель' then refresh=f end
        if f.text=='Сохранить цель' then save=f end
        if f.text=='Выдать XP' then xp=f end
        if f.kind=='Button' and f.text:match('^d%d+$') then assert(not f.enabled) end
    end
    assert(dashes>=8 and refresh.shown and save.parent.alpha==0.55 and xp.parent.alpha==0.55)
    local before=#calls; Click(refresh)
    local sync=false
    for i=before+1,#calls do if calls[i][2]=='RequestTargetSync' then sync=true end end
    assert(sync)
end
'''
        body = body.replace("return cases", extra + "\nreturn cases")
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nlocal cases=assert(load([====["
                     + body + "]====]))(); cases.layout()")

    def test_speech_editor_is_anchored_above_history_and_keeps_a_positive_height(self):
        body = self.fixture("master_ux.lua") + r'''
local root=ns.modules['Мастер'].frame
root:Show(); click('Речь')
local box=named.ChatBox
local speech=box.parent.parent.parent
assert(box:IsShown() and find('Отправить'):IsShown() and speech:IsShown())
assert(box.points[1][1]=='TOPLEFT' and box.points[1][2]==box.parent)
assert(speech.points[1][1]=='TOPLEFT' and speech.points[2][1]=='TOPRIGHT')
local page=speech.parent
assert(page.points[1][1]=='TOPLEFT' and page.points[1][2]==page.parent)
box:SetHeight(0); box.scripts.OnSizeChanged(box,320,0)
assert(box:GetHeight()>0)
local function y(node, origin)
    if node==origin then return 0 end
    local point=node.points[1]
    assert(point and type(point[2])=='table')
    return y(point[2],origin)+(point[3]:find('BOTTOM') and point[2]:GetHeight() or 0)-(point[5] or 0)
end
local history=find('Закрепить').parent.parent
assert(y(box,page)<y(history,page) and y(find('Отправить'),page)<y(history,page))
'''
        self.execute(body)

    def test_six_mapper_actions_stay_on_one_row_at_280_and_density_can_be_changed(self):
        body = self.fixture("gm_ux.lua")
        marker = '-- The new supplied sheet is used at full UVs without runtime composition.'
        extra = r'''
local ensureInspector
for i=1,60 do
    local name,value=debug.getupvalue(NobleNextGobMover.OpenMiniSuite,i)
    if name=='EnsureMiniInspector' then ensureInspector=value; break end
end
local inspector=assert(ensureInspector)()
inspector.frame:SetWidth(280); inspector:Relayout(true)
local groups={}
for _, f in ipairs(frames) do
    if f.captionFrame and f.captionFrame.parent.parent==inspector:GetContent() then
        local parent=f.captionFrame.parent
        groups[parent]=groups[parent] or {}
        groups[parent][#groups[parent]+1]=f
    end
end
local count=0
for _, group in pairs(groups) do
    if #group==6 then
        count=count+1; local top=geometry(group[1].captionFrame)[2]
        for _, f in ipairs(group) do
            assert(f:GetWidth()==24 and math.abs(geometry(f.captionFrame)[2]-top)<0.01)
            assert(f.captionFrame:GetHeight()>=f:GetHeight()+14)
        end
    end
end
assert(count==2)
local compactHeight=inspector.frame:GetHeight()
lib.Window.preferencesProvider=function() return {mapperMiniCompact=false} end
inspector:Relayout(true)
assert(inspector.frame:GetHeight()>compactHeight)
lib.Window.preferencesProvider=nil; inspector:Relayout(true)
'''
        self.assertIn(marker, body)
        self.execute(body.replace(marker, extra + marker, 1))

    def test_responsive_fit_across_viewports_scales_and_manual_width(self):
        self.execute(r'''
local lib={Window={},Theme={},Layout={},Resize={}}
LibStub=function() return lib end
local sw,sh=1920,1080
UIParent={GetWidth=function() return sw end,GetHeight=function() return sh end}
assert(loadfile(ROOT..'/Addons/NobleNextLib/Window/Window.lua'))()
local prefs={densityMode='auto',mainWindowScale=1,miniWindowScale=0.85}
lib.Window.preferencesProvider=function() return prefs end
local frame={w=960,h=620}
function frame:GetWidth() return self.w end
function frame:GetHeight() return self.h end
function frame:SetWidth(w) self.w=w end
function frame:SetScale(scale) self.scale=scale end
function frame:SetClampedToScreen(value) self.clamped=value end
-- Both scales share the 85%..150% window; clamping keeps stale saves usable.
assert(lib.Window.ClampScale(0.70)==0.85 and lib.Window.ClampScale(1.15)==1.15)
assert(lib.Window.ClampScale(1.50)==1.50 and lib.Window.ClampScale(3)==1.50)
for _, screen in ipairs({{800,600},{1366,768},{1920,1080},{2560,1080}}) do
    sw,sh=screen[1],screen[2]
    for _, scale in ipairs({0.85,1,1.25,1.5}) do
        prefs.mainWindowScale=scale
        lib.Window.ApplyResponsiveScale(frame,{main=true})
        local requested=lib.Window.ClampScale(scale)
        assert(frame.scale>0 and frame.scale<=requested and frame.clamped)
        assert(frame.w*frame.scale<=sw-24 and frame.h*frame.scale<=sh-24)
    end
end
assert(frame.w==1060)
-- 150% must reach the frame on a viewport that can fit it.
sw,sh=2560,1080
prefs.mainWindowScale=1.5
lib.Window.ApplyResponsiveScale(frame,{main=true})
assert(frame.scale==1.5,'the 150% upper bound must not be clamped away')
prefs.windowUserSized=true; frame.w=1130
lib.Window.ApplyResponsiveScale(frame,{main=true}); assert(frame.w==1130)
prefs.windowUserSized=false; prefs.densityMode='standard'
lib.Window.ApplyResponsiveScale(frame,{main=true}); assert(frame.w==960)
lib.Window.ApplyResponsiveScale(frame,{mapper=true}); assert(frame.scale==0.85)
frame.GetLeft=function() return 90000 end;frame.GetRight=function() return 91000 end
frame.GetTop=function() return 90000 end;frame.GetBottom=function() return 89000 end
frame.ClearAllPoints=function() end
frame.SetPoint=function(_,point) frame.anchor=point end
lib.Window.ApplyResponsiveScale(frame,{mapper=true}); assert(frame.anchor=='CENTER')
''')

    def test_mini_scaled_drag_minimize_and_docking_keep_screen_coordinates(self):
        body = self.fixture("gm_ux.lua") + r'''
-- Evaluate native anchor coordinates in UIParent units, including non-unit UI scale.
UIParent.bounds={0,0,1920,1080}
function UIParent:GetEffectiveScale() return 1.25 end
function UIParent:GetLeft() return 0 end
function UIParent:GetTop() return 1080 end
local rect
local oldObject=object
object=function(...)
    local f=oldObject(...)
    function f:SetScale(value) self.scale=value end
    function f:GetScale() return self.scale or 1 end
    function f:GetEffectiveScale() return self:GetScale()*self.parent:GetEffectiveScale() end
    function f:SetClampedToScreen(value) self.clamped=value end
    function f:GetLeft() return rect(self)[1]/(self:GetEffectiveScale()/UIParent:GetEffectiveScale()) end
    function f:GetTop() return rect(self)[2]/(self:GetEffectiveScale()/UIParent:GetEffectiveScale()) end
    function f:GetRight() local r=rect(self);return (r[1]+r[3])/(self:GetEffectiveScale()/UIParent:GetEffectiveScale()) end
    function f:GetBottom() local r=rect(self);return (r[2]-r[4])/(self:GetEffectiveScale()/UIParent:GetEffectiveScale()) end
    return f
end
CreateFrame=object
rect=function(f)
    if f==UIParent then return {0,1080,1920,1080} end
    local scale=f:GetEffectiveScale()/UIParent:GetEffectiveScale()
    local p=assert(f.points[1]);local target=rect(p[2]);local own,anchor=factors[p[1]],factors[p[3]]
    local w,h=f.width*scale,f.height*scale
    return {target[1]+anchor[1]*target[3]+(p[4] or 0)*scale-own[1]*w,
        target[2]-anchor[2]*target[4]+(p[5] or 0)*scale+own[2]*h,w,h}
end
local prefs={densityMode='standard',miniWindowScale=0.85}
lib.Window.preferencesProvider=function() return prefs end
local tool=lib.Window.CreateMini({width=280,height=440,mapper=true})
local info=lib.Window.CreateMini({width=280,height=360,mapper=true})
tool.frame:ClearAllPoints();tool.frame:SetPoint('TOPLEFT',UIParent,'TOPLEFT',400,-120)
lib.Window.RefreshResponsive()
local start=rect(tool.frame)
tool.frame.scripts.OnDragStop(tool.frame)
local function near(a,b) assert(math.abs(a-b)<0.001,tostring(a)..' ~= '..tostring(b)) end
near(rect(tool.frame)[1],start[1]);near(rect(tool.frame)[2],start[2])
tool:SetMinimized(true);near(rect(tool.frame)[2],start[2])
tool:SetMinimized(false);near(rect(tool.frame)[2],start[2])
info:DockTo(tool,'RIGHT',6,0)
for _,scale in ipairs({1,0.85,1,0.85}) do
    prefs.miniWindowScale=scale;lib.Window.RefreshResponsive()
    local a,b=rect(tool.frame),rect(info.frame)
    near(a[1],start[1]);near(a[2],start[2])
    near(b[1],a[1]+a[3]+6*scale);near(b[2],a[2])
    info:SetMinimized(true);info:SetMinimized(false)
    assert(info.frame.points[1][2]==tool.frame,'minimize must retain docking')
end
-- Unscaled widths would incorrectly select the left side at 85%.
tool.frame:ClearAllPoints();tool.frame:SetPoint('TOPLEFT',UIParent,'TOPLEFT',1650,-120)
info:DockTo(tool,'RIGHT',6,0)
assert(info.frame.points[1][1]=='TOPLEFT')
prefs.miniWindowScale=1;lib.Window.RefreshResponsive()
assert(info.frame.points[1][1]=='TOPRIGHT','100% must select the available side')
'''
        self.execute(body)

    def test_native_settings_registration_scale_sliders_and_immediate_local_updates(self):
        self.execute(r'''
local nodes={}
local function node(options)
    local n={scripts={},options=options or {}}
    function n:SetScript(key,fn) self.scripts[key]=fn end
    function n:SetText(text) self.text=text end
    function n:GetText() return self.text end
    function n:SetChecked(value) self.checked=value end
    function n:GetChecked() return self.checked end
    function n:SetValue(value)
        self.value=value
        if self.callback then self.callback(self,value) end
    end
    function n:Init(value,low,high,steps,formatters)
        self.value,self.min,self.max,self.steps,self.formatters=value,low,high,steps,formatters
    end
    function n:RegisterCallback(event,fn) self.callback=fn; self.event=event end
    function n:SetJustifyH(value) self.justify=value end
    for _, key in ipairs({'Hide','Show','SetPoint','SetSize','SetWordWrap','SetParent','ClearAllPoints',
            'SetAllPoints','ClearFocus','RegisterEvent','UnregisterEvent'}) do n[key]=function() end end
    nodes[#nodes+1]=n;return n
end
CreateFrame=function(kind,name,parent,template)
    local n=node(); n.kind,n.template=kind,template
    if template=='MinimalSliderWithSteppersTemplate' then n.RightText=node({right=true}) end
    return n
end
MinimalSliderWithSteppersMixin={Label={Right=1,Min=2,Max=3},Event={OnValueChanged='OnValueChanged'}}
UIParent={GetWidth=function() return 1920 end,GetHeight=function() return 1080 end}
local ns={Emit=function(event) assert(event=='UI_LAYOUT_CHANGED') end}
local lib={Runtime=ns,Window={},Theme={},Layout={},Resize={},Widgets={}}
LibStub=function() return lib end
lib.Widgets.CreateLabel=function(_,options)
    local n=node();n.text=options.text;n.label=true;return n
end
lib.Widgets.CreateButton=function(_,options) local n=node();n.text=options.text;return n end
lib.Widgets.CreateEditBox=function(_,options) return node(options) end
lib.Widgets.CreateDropdown=function(_,options)
    local n=node()
    function n:GenerateMenu()
        self.entries={}
        options.menu(self,{CreateRadio=function(_,label,selected,click,data)
            n.entries[#n.entries+1]={label=label,click=click,data=data}
        end})
    end
    return n
end
local registered,opened
Settings={RegisterCanvasLayoutCategory=function(panel,name)
    assert(name=='NobleNext'); registered=panel;return {GetID=function() return 73 end}
end,RegisterAddOnCategory=function() end,OpenToCategory=function(id) opened=id end}
NobleNextDB={ui={sentinel='kept'}}
assert(loadfile(ROOT..'/Addons/NobleNextLib/Window/Window.lua'))()
assert(loadfile(ROOT..'/Addons/NobleNext/Core/SettingsPanel.lua'))()
nodes[1].scripts.OnEvent()
assert(registered and lib.Window.GetPreferences().miniWindowScale==0.85)
ns.OpenUISettings();assert(opened==73 and NobleNextDB.ui.sentinel=='kept')
registered.scripts.OnShow()
local sliders={}
for _, n in ipairs(nodes) do
    if n.steps and n.min==85 and n.max==150 then sliders[#sliders+1]=n end
end
assert(#sliders==2,'both window scales must be steppers sliders')
local main,mini
for _, n in ipairs(sliders) do
    assert(n.steps==13,'85%..150% in 5% steps is 13 steps')
    assert(n.formatters[MinimalSliderWithSteppersMixin.Label.Min]()=='85%')
    assert(n.formatters[MinimalSliderWithSteppersMixin.Label.Max]()=='150%')
    local text=n.formatters[MinimalSliderWithSteppersMixin.Label.Right](n.value)
    assert(text=='100%' or text=='85%','right label must show the current percentage')
    if n.value==100 then main=n else mini=n end
end
assert(main and mini and main.formatters[MinimalSliderWithSteppersMixin.Label.Right](100)=='100%')
assert(mini.formatters[MinimalSliderWithSteppersMixin.Label.Right](85)=='85%')
main:SetValue(150)
assert(NobleNextDB.ui.mainWindowScale==1.5,'moving the main slider must save 150%')
mini:SetValue(85)
assert(NobleNextDB.ui.miniWindowScale==0.85)
for _, n in ipairs(nodes) do
    if n.label then assert(n.justify=='LEFT','every settings label and hint is left-justified') end
end
NobleNextDB.ui.mainWindowScale=0.5; NobleNextDB.ui.miniWindowScale=9
assert(lib.Window.GetPreferences().mainWindowScale==0.85,'stale low saves clamp to 85%')
assert(lib.Window.GetPreferences().miniWindowScale==1.5,'stale high saves clamp to 150%')
lib.Window.setMiniScale(1.20)
assert(NobleNextDB.ui.miniWindowScale==1.20)
assert(math.abs(mini.value-120)<0.001,'panel refresh must move the slider to the saved value')
lib.Window.setMiniScale(0.85);assert(NobleNextDB.ui.miniWindowScale==0.85)
assert(lib.Window.ClampScale(0.70)==0.85 and lib.Window.ClampScale(1.50)==1.50)
''')

    def test_outfit_and_double_digit_dice_labels_have_reserved_width(self):
        body = self.fixture("player_ux.lua") + r'''
local found=0
for _, f in ipairs(frames) do
    if f.options and f.options.text=='Без шлема и плаща' then assert(f.options.width>=152);found=found+1 end
    if f.options and f.options.text=='Без плеч' then assert(f.options.width>=96);found=found+1 end
end
assert(found==2)
'''
        self.execute(body, "SCENARIO='wardrobe'")
        body = self.fixture("rps_combat_client.lua")
        extra = r'''
function cases.widths()
    cases.dm()
    local found=0
    for _, f in ipairs(frames) do
        if f.kind=='Button' and (f.text=='d10' or f.text=='d12') then assert(f.width>=36);found=found+1 end
    end
    assert(found==4)
end
'''
        body = body.replace("return cases", extra + "\nreturn cases")
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nlocal cases=assert(load([====["
                     + body + "]====]))(); cases.widths()")

    def test_item_zero_placeholder_preserves_empty_text_and_focus(self):
        body = self.fixture("rps_item_editor.lua")
        marker = '        -- Layout-only widget methods'
        instrumentation = r'''
        function f:HookScript(event, fn)
            local previous=self.scripts[event]
            self.scripts[event]=function(...) if previous then previous(...) end; fn(...) end
        end
        function f:CreateFontString()
            local label=Frame(); self.placeholder=label;return label
        end
'''
        self.assertIn(marker, body)
        body = body.replace(marker, instrumentation + marker, 1)
        extra = r'''
function cases.placeholder()
    local t=Setup();t:State();t.dropdowns[1]:Choose(1)
    local box=t.boxes[2]
    box:SetText('');box.scripts.OnTextChanged(box,true)
    assert(box:GetText()=='' and box.placeholder.text=='0' and box.placeholder.shown)
    box.scripts.OnEditFocusGained(box);assert(not box.placeholder.shown and box:GetText()=='')
    box.scripts.OnEditFocusLost(box);assert(box.placeholder.shown)
    box:SetText('-1');box.scripts.OnTextChanged(box,true)
    assert(not box.placeholder.shown and box:GetText()=='-1')
end
'''
        body = body.replace("return cases", extra + "\nreturn cases")
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nlocal cases=assert(load([====["
                     + body + "]====]))(); cases.placeholder()")

    def test_item_empty_selection_blocks_save_but_pending_request_stays_replayable(self):
        body = self.fixture("rps_item_editor.lua")
        body = body.replace('function f:SetEnabled(value)',
                            'function f:SetAlpha(value) self.alpha=value end\n        function f:SetEnabled(value)', 1)
        extra = r'''
function cases.layout()
    local t=Setup(); t:State()
    local save,reason=t.buttons['Сохранить'],t.boxes[1]
    assert(not save.enabled and not reason.enabled and save.alpha==0.5 and reason.alpha==0.5)
    t.dropdowns[1]:Choose(1)
    assert(save.enabled and reason.enabled and reason.alpha==1)
    reason:SetText('причина'); save.scripts.OnClick()
    local old=t.requests[#t.requests]
    assert(save.enabled and not reason.enabled)
    save.scripts.OnClick()
    assert(t.requests[#t.requests][10]==old[10], 'pending save must replay the same request')
end
'''
        body = body.replace("return cases", extra + "\nreturn cases")
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nlocal cases=assert(load([====["
                     + body + "]====]))(); cases.layout()")
