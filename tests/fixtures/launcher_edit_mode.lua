local callbacks, subscribers, frames, created = {}, {}, {}, {}
local combat, staffPresent, executed, presentation, reverseSaved = false, true, 0, 0, false
local ns, Lib = {}, {}
Lib.Runtime = ns
ns.Util = {}
LibStub = function() return Lib end
assert(loadfile(ROOT.."/Addons/NobleNextLib/Core/Util.lua"))()
assert(Lib.Util==nil and type(ns.Util.SafeString)=="function")
local function node(name, template)
    local f = {name=name, template=template, scripts={}, shown=true, width=0, height=0}
    function f:SetSize(w,h) self.width,self.height=w,h end
    function f:SetWidth(w) self.width=w end
    function f:SetHeight(h) self.height=h end
    function f:GetWidth() return self.width end
    function f:GetRight() return self.right or 0 end
    function f:GetEffectiveScale() return self.scale or 1 end
    function f:SetPoint(...) self.point={...} end
    function f:ClearAllPoints() self.point=nil end
    function f:SetAllPoints(p) self.allPoints=p end
    function f:SetScript(event, fn) self.scripts[event]=fn end
    function f:GetScript(event) return self.scripts[event] end
    function f:HookScript(event,fn)
        local previous=self.scripts[event]
        self.scripts[event]=function(...) if previous then previous(...) end; fn(...) end
    end
    function f:RegisterEvent(event) self[event]=true end
    function f:Show() self.shown=true; if self.scripts.OnShow then self.scripts.OnShow(self) end end
    function f:Hide() self.shown=false; if self.scripts.OnHide then self.scripts.OnHide(self) end end
    function f:SetShown(v) self.shown=v end
    function f:IsShown() return self.shown end
    function f:SetText(text) self.text=text end
    function f:SetEnabled(enabled) self.enabled=enabled end
    function f:SetChecked(checked) self.checked=checked end
    function f:GetChecked() return self.checked end
    function f:SetScrollChild(child) self.child=child end
    function f:UpdateScrollChildRect() end
    function f:CreateFontString() return node() end
    function f:SetSystem(system) self.system=system end
    function f:ShowHighlighted() self.selected=false; self:Show() end
    function f:ShowSelected() self.selected=true; self:Show() end
    function f:SetCallback(fn) self.callback=fn end
    function f:SetLabelText(text) self.Label:SetText(text) end
    function f:SetControlEnabled(value) self.Button:SetEnabled(value) end
    function f:Init(value,min,max,steps,formatters)
        self.value,self.min,self.max,self.steps,self.formatters=value,min,max,steps,formatters
    end
    function f:RegisterCallback(event,fn,owner) self.callback=function(value) fn(owner,value) end end
    function f:SetValue(value) self.value=value; if self.callback then self.callback(value) end end
    for _, method in ipairs({"SetNormalFontObject","SetHighlightFontObject","SetFrameStrata","SetFrameLevel","SetClampedToScreen","SetMovable",
        "SetDontSavePosition","EnableMouse","RegisterForDrag","StartMoving","StopMovingOrSizing"}) do
        f[method]=function() end
    end
    if template=="EditModeCheckButtonTemplate" then f.Label=node(); f.Button=node() end
    if template=="MinimalSliderWithSteppersTemplate" then f.RightText=node() end
    if name then frames[name]=f end
    return f
end
UIParent, GameMenuFrame = node(), node()
UIParent:SetWidth(1920)
GameMenuFrame:Hide()
CreateFrame=function(_,name,parent,template)
    local f=node(name,template); f.parent=parent; created[#created+1]=f; return f
end
Lib.Scroll = {CreateFrame=function(parent) return CreateFrame("ScrollFrame",nil,parent,"ScrollFrameTemplate") end}
MinimalSliderWithSteppersMixin={Label={Right=1,Min=2,Max=3},Event={OnValueChanged="OnValueChanged"}}
InCombatLockdown=function() return combat end
EventRegistry = {
    RegisterCallback=function(_,event,fn,owner)
        callbacks[event]=callbacks[event] or {}; table.insert(callbacks[event],function(...) fn(owner,...) end)
    end,
    TriggerEvent=function(_,event,...)
        local entries=callbacks[event] or {}
        if event=="EditMode.SavedLayouts" and reverseSaved then
            for index=#entries,1,-1 do entries[index](...) end
        else
            for _,fn in ipairs(entries) do fn(...) end
        end
    end,
}
function ns.Subscribe(event,key,fn) subscribers[event]=fn end
function ns.Emit(event) if subscribers[event] then subscribers[event]() end end
hooksecurefunc=function(object,key,hook)
    local original=assert(object[key],key)
    object[key]=function(...) local result=original(...); hook(...); return result end
end
NobleNextDB={ui={launcher={mode="docked",iconScale=2,quickButtonsEnabled=true,actionSize=44,actionGap=8,unrelated="keep"}}}
local launcher={db=NobleNextDB.ui.launcher,button=node(),closed=0}
function launcher:SetEditMode(value) self.editing=value end
function launcher:RefreshPreview() self.preview=true end
function launcher:GetIconScale() return self.db.iconScale end
function launcher:SetIconScale(value)
    if combat then return false end
    self.db.iconScale=math.max(1,math.min(3,value)); self.renderedScale=self.db.iconScale
    ns.LauncherEditMode:NotifyChanged(); return true
end
function launcher:StopDragging(commit) self.stopped=not commit end
function launcher:ApplyPosition() self.applied=(self.applied or 0)+1 end
function launcher:CloseFlyout() self.closed=self.closed+1 end
function launcher:ResetPosition()
    self.db.mode,self.db.customPos="docked",nil; ns.LauncherEditMode:NotifyChanged()
end
launcher.button:SetScript("OnMouseDown",function(_,button) launcher.down=button end)
launcher.button:SetScript("OnMouseUp",function(_,button) launcher.up=button end)
launcher.button:SetScript("OnDragStart",function() launcher.dragging=true end)
launcher.button:SetScript("OnDragStop",function() launcher.dragging=false end)
function ns.RefreshQuickActionPresentation() presentation=presentation+1; ns.Emit("QUICK_ACTIONS_CHANGED") end
function ns.GetAvailableQuickActions()
    local saved=NobleNextDB.ui.quickActions
    local visible=saved and saved.visible or {}
    local result={{id="player",title="Персонаж",requiredLevel=0,visible=visible.player~=false}}
    if staffPresent then
        result[#result+1]={id="module:army",title="Армия",requiredLevel=1,
            visible=visible["module:army"]==true}
        result[#result+1]={id="gm",title="Объекты",requiredLevel=2,visible=visible.gm==true}
    end
    return result
end
function ns.SetQuickActionVisible(id,visible)
    if id~="player" and id~="module:army" and id~="gm" then return false end
    NobleNextDB.ui.quickActions=NobleNextDB.ui.quickActions or {version=1,visible={}}
    NobleNextDB.ui.quickActions.visible[id]=visible
    ns.LauncherEditMode:NotifyChanged(); ns.RefreshQuickActionPresentation(); return true
end
ns.RunCommand=function() executed=executed+1 end
local manager=node()
EditModeManagerFrame=manager
manager.layoutInfo={activeLayout=3}
manager.right=1200
manager.allowed=true
function manager:SetEnableAdvancedOptions(v) self.advanced=v end
function manager:AreAdvancedOptionsEnabled() return self.advanced==true end
function manager:IsEditModeActive() return self.active==true end
function manager:IsEditModeLocked() return self.locked==true end
function manager:CanEnterEditMode() return self.allowed end
function manager:IsActiveLayoutPreset() return self.preset==true end
function manager:SetHasActiveChanges(value) self.hasActiveChanges=value end
function manager:CheckForSystemActiveChanges() self:SetHasActiveChanges(self.nativeDirty==true) end
function manager:ClearSelectedSystem() end
function manager:SelectSystem() end
function manager:UpdateLayoutInfo(info)
    self.layoutInfo=info; self.nativeDirty=false; self:SetHasActiveChanges(false)
end
function manager:RevertAllChanges()
    self:ClearSelectedSystem(); self:UpdateLayoutInfo(self.layoutInfo)
end
function manager:PrepareSystemsForSave() end
function manager:SaveLayouts()
    self:PrepareSystemsForSave()
    if self.failSave then error("simulated native save error") end
    self.nativeDirty=false; self:SetHasActiveChanges(false)
    EventRegistry:TriggerEvent("EditMode.SavedLayouts")
end
function manager:ShowNewLayoutDialog() self:ClearSelectedSystem(); self.newDialog=true end
function manager:SaveLayoutChanges()
    if self:IsActiveLayoutPreset() then self:ShowNewLayoutDialog() else self:SaveLayouts() end
end
function manager:MakeNewLayout()
    self:RevertAllChanges(); self:SaveLayouts(); self.preset=false; self:UpdateLayoutInfo({activeLayout=4})
end
function manager:SelectLayout(index)
    if index~=self.layoutInfo.activeLayout then self:ClearSelectedSystem(); self:UpdateLayoutInfo({activeLayout=index}) end
end
-- Native OnLoad captures these functions in GenerateClosure before addons
-- install posthooks; calling manager:RevertAllChanges() alone misses this path.
manager.RevertAllChangesButton, manager.SaveChangesButton = node(), node()
local originalRevert, originalSave = manager.RevertAllChanges, manager.SaveLayoutChanges
manager.RevertAllChangesButton:SetScript("OnClick",function() originalRevert(manager) end)
manager.SaveChangesButton:SetScript("OnClick",function() originalSave(manager) end)
ShowUIPanel=function(frame)
    frame:Show()
    if frame==manager then frame.active=true; frame:SetHasActiveChanges(false); EventRegistry:TriggerEvent("EditMode.Enter") end
end
HideUIPanel=function(frame)
    frame:Hide()
    if frame==manager then
        frame.active=false; frame:RevertAllChanges(); EventRegistry:TriggerEvent("EditMode.Exit")
    end
end
assert(loadfile(ROOT.."/Addons/NobleNext/Core/LauncherEditMode.lua"))()
assert(#created==0,"loading must not create UI or initialize saved settings")
local edit=ns.InitializeLauncherEditMode(launcher)
assert(not edit.dialog and not NobleNextDB.ui.quickActions)
assert(ns.InitializeLauncherEditMode(launcher)==edit)

local function open()
    assert(edit:OpenSettings()); assert(manager.active and edit.active)
    assert(edit.selection.template=="EditModeSystemSelectionTemplate")
    assert(edit.selection.system.GetSystemName()=="NobleNext" and edit.selection.system.system==nil)
end
local function scale(value) edit.dialog.Scale.callback(value) end
if MODE=="save" then
    open()
    assert(edit.dialog.Scale.min==100 and edit.dialog.Scale.max==300 and edit.dialog.Scale.value==200)
    assert(edit.dialog.Scale.formatters[MinimalSliderWithSteppersMixin.Label.Right](245)=="245%")
    assert(edit.dialog.Scale.RightText.point[2]==edit.dialog and edit.dialog.Scale.RightText.point[4]==-22)
    assert(edit.dialog.checks[1].height==30 and edit.dialog.checks[2].point[2]==212)
    local toggle, list = edit.dialog.ListToggle, edit.dialog.Scroll.parent
    local height = edit.dialog.height
    toggle.scripts.OnClick()
    assert(not list:IsShown() and edit.dialog.height < height and not edit.dirty)
    toggle.scripts.OnClick()
    assert(list:IsShown() and edit.dialog.height == height and not edit.dirty)
    edit.dialog.QuickButtons.callback(false,true)
    assert(not list:IsShown() and not toggle:IsShown() and edit.dialog.height < height and edit.dirty)
    edit.dialog.QuickButtons.callback(true,true)
    assert(list:IsShown() and toggle:IsShown() and edit.dialog.height == height and not edit.dirty)
    edit.dialog.actionSliders.actionGap.callback(14)
    assert(launcher.preview and launcher.db.actionGap == 14 and edit.dirty)
    manager:RevertAllChanges()
    assert(launcher.db.actionGap == 8)
    assert(edit:OpenSettings())
    scale(250); assert(launcher.db.iconScale==2.5 and edit.dirty and manager.hasActiveChanges)
    manager:CheckForSystemActiveChanges(); assert(manager.hasActiveChanges,"native recalculation must retain addon dirty")
    manager.nativeDirty=true
    scale(200); assert(not edit.dirty and manager.hasActiveChanges,"addon returning to baseline must preserve native dirty")
    edit.dialog.actionSliders.actionSize.callback(54)
    scale(275); launcher.db.mode="custom"; launcher.db.customPos={x=40,y=90}; edit:NotifyChanged()
    assert(edit.dialog.checks[2].Label.text=="Армия [ДМ]" and edit.dialog.checks[3].Label.text=="Объекты [ГМ]",
        "staff quick actions carry DM/GM markers")
    edit.dialog.checks[2].callback(true,true)
    edit.dialog.checks[3].callback(true,true)
    assert(NobleNextDB.ui.quickActions.visible["module:army"] and NobleNextDB.ui.quickActions.visible.gm)
    manager:SaveLayoutChanges()
    assert(not edit.dirty and not manager.hasActiveChanges)
    HideUIPanel(manager)
    assert(launcher.db.actionSize==54 and launcher.db.iconScale==2.75 and launcher.db.mode=="custom" and launcher.db.customPos.x==40)
    assert(NobleNextDB.ui.quickActions.visible.gm and NobleNextDB.ui.quickActions.visible["module:army"]
        and launcher.db.unrelated=="keep")
    assert(not edit.dialog:IsShown() and not edit.selection:IsShown())
elseif MODE=="captured_buttons" then
    open(); scale(205); edit.dialog.checks[1].callback(false,true)
    assert(launcher.db.iconScale==2.05 and not NobleNextDB.ui.quickActions.visible.player)
    manager.nativeDirty=true
    manager.RevertAllChangesButton.scripts.OnClick(manager.RevertAllChangesButton)
    assert(launcher.db.iconScale==2 and NobleNextDB.ui.quickActions==nil,
        "the actual captured native Revert button must restore both size and quick-action choice")
    assert(not edit.dirty and not manager.hasActiveChanges and not manager.nativeDirty)
    assert(edit:OpenSettings()); scale(205); edit.dialog.checks[1].callback(false,true)
    manager.SaveChangesButton.scripts.OnClick(manager.SaveChangesButton)
    HideUIPanel(manager)
    assert(launcher.db.iconScale==2.05 and not NobleNextDB.ui.quickActions.visible.player,
        "captured Save handler must still commit through its dynamic SaveLayouts call")
elseif MODE=="revert" then
    open(); scale(150); edit.dialog.checks[1].callback(false,true)
    edit.dialog.checks[2].callback(true,true)
    assert(NobleNextDB.ui.quickActions.visible["module:army"]==true)
    launcher.db.mode="custom"; launcher.db.customPos={x=5,y=6}; edit:NotifyChanged()
    manager:RevertAllChanges()
    assert(launcher.db.iconScale==2 and launcher.db.mode=="docked" and launcher.db.customPos==nil)
    assert(NobleNextDB.ui.quickActions==nil and not edit.dirty and not manager.hasActiveChanges,
        "cancel must roll back DM/GM quick-action choices too")
    assert(edit:OpenSettings()); scale(300); HideUIPanel(manager)
    assert(launcher.db.iconScale==2 and not edit.active)
    open(); scale(125); manager:SelectLayout(3)
    assert(launcher.db.iconScale==1.25,"selecting same layout must not discard preview")
    manager:SelectLayout(5); assert(launcher.db.iconScale==2 and not edit.dirty)
elseif MODE=="preset" then
    manager.preset=true; manager.layoutInfo.activeLayout=1
    open(); scale(250); edit.dialog.checks[3].callback(true,true)
    manager:SaveLayoutChanges()
    assert(edit.pendingDraft and edit.dirty)
    EventRegistry:TriggerEvent("EditMode.NewLayoutCancel")
    assert(not edit.pendingDraft and launcher.db.iconScale==2.5 and edit.dirty)
    manager:SaveLayoutChanges(); manager:MakeNewLayout()
    assert(launcher.db.iconScale==2.5 and NobleNextDB.ui.quickActions.visible.gm)
    assert(not edit.pendingDraft and not edit.dirty and not manager.hasActiveChanges)
    assert(edit.layoutIndex==4)
    assert(edit:OpenSettings()); scale(275); manager:SelectLayout(4)
    assert(launcher.db.iconScale==2.75 and edit.dirty,"new preset copy must track its activated layout")
    manager:RevertAllChanges()
    HideUIPanel(manager); assert(launcher.db.iconScale==2.5)
    manager.preset=true; open(); scale(300); manager:SaveLayoutChanges(); HideUIPanel(manager)
    assert(launcher.db.iconScale==2.5 and edit.pendingDraft==nil)
    open(); scale(175); reverseSaved=true
    EventRegistry:RegisterCallback("EditMode.SavedLayouts",function() HideUIPanel(manager) end,{})
    manager:SaveLayoutChanges(); manager:MakeNewLayout()
    assert(launcher.db.iconScale==1.75 and not edit.active,"native Save and Exit must preserve the saved draft when exit callbacks run first")
    assert(edit.savingDraft==nil)
    manager.preset=false; open(); scale(300); manager.failSave=true
    assert(not pcall(manager.SaveLayoutChanges,manager))
    HideUIPanel(manager)
    assert(launcher.db.iconScale==1.75,"failed native save must not commit addon settings")
elseif MODE=="controls" then
    combat=true; assert(not edit:OpenSettings() and not edit.dialog)
    combat=false; manager.allowed=false; assert(not edit:OpenSettings())
    manager.allowed=true; GameMenuFrame:Show(); open(); assert(not GameMenuFrame:IsShown())
    assert(edit.dialog.checks[1].template=="EditModeCheckButtonTemplate")
    assert(edit.dialog.checks[1].Label.text=="Персонаж" and edit.dialog.checks[2].Label.text=="Армия [ДМ]"
        and edit.dialog.checks[3].Label.text=="Объекты [ГМ]")
    assert(edit.dialog.point[1]=="TOPLEFT" and edit.dialog.point[2]==manager and edit.dialog.point[3]=="TOPRIGHT")
    manager.right=1800; assert(edit:OpenSettings()); assert(edit.dialog.point[1]=="TOPRIGHT" and edit.dialog.point[3]=="TOPLEFT")
    manager.right=1200; assert(edit:OpenSettings())
    edit.selection.scripts.OnMouseDown(nil,"LeftButton"); assert(launcher.down=="LeftButton")
    edit.selection.scripts.OnDragStart(); assert(launcher.dragging)
    edit.selection.scripts.OnDragStop(); assert(not launcher.dragging)
    edit.selection.scripts.OnMouseUp(nil,"LeftButton"); assert(launcher.up=="LeftButton")
    local stale=edit.dialog.checks[3]
    staffPresent=false; ns.Emit("QUICK_ACTIONS_CHANGED")
    assert(not stale:IsShown() and stale.actionId==nil)
    stale.callback(true,true); assert(NobleNextDB.ui.quickActions==nil)
    edit.dialog.checks[1].callback(false,false); assert(NobleNextDB.ui.quickActions==nil,"programmatic refresh is read only")
    scale(150); manager.locked=true; launcher.nativeEditActive=true; manager:Hide()
    assert(edit.active and not edit.dialog:IsShown() and not edit.selection:IsShown() and not launcher.editing)
    manager:ClearSelectedSystem(); assert(not edit.selection:IsShown())
    scale(300); assert(launcher.db.iconScale==1.5 and not edit:OpenSettings(),"temporary native lock cannot expose addon editing")
    manager.locked=false; manager:Show(); assert(edit.selection:IsShown() and launcher.editing)
    assert(edit:OpenSettings()); scale(200)
    combat=true; scale(300); edit.dialog.checks[1].callback(false,true)
    assert(launcher.db.iconScale==2 and NobleNextDB.ui.quickActions==nil)
    combat=false; scale(150); combat=true; HideUIPanel(manager)
    assert(launcher.db.iconScale==2 and edit.restorePresentation)
    combat=false
    for _,frame in ipairs(created) do if frame.PLAYER_REGEN_ENABLED then frame.scripts.OnEvent(frame,"PLAYER_REGEN_ENABLED") end end
    assert(launcher.renderedScale==2 and not edit.restorePresentation)
else error("unknown mode") end
assert(executed==0,"building, previewing, saving and reverting settings must not execute game commands")
print("launcher_edit_mode "..MODE.." ok")
