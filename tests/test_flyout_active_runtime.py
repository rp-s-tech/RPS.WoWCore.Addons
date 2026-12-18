"""Check the world settings aura on the real flyout, including recycled rows."""
import unittest
import lua_runtime as runtime


class FlyoutActiveRuntime(runtime.LuaRuntimeCase):
    def test_round_marker_tracks_aura_hover_and_selection(self):
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\n" + r"""
local watcher, aura, sent
local function noOp() end
local function node(parent)
    local f = {parent=parent, shown=true}
    function f:SetScript(name, fn) self[name]=fn end
    function f:RegisterEvent(event) if event=="UNIT_AURA" then watcher=self end end
    function f:CreateTexture(_, layer) local t=node(self); t.layer=layer; return t end
    f.CreateAnimationGroup, f.CreateAnimation, f.CreateMaskTexture, f.CreateFontString = node, node, node, node
    function f:SetTexture(id) self.texture=id end
    function f:SetBlendMode(mode) self.blend=mode end
    function f:SetAllPoints(target) self.target=target end
    function f:SetScale(scale) self.scale=scale end
    function f:GetEffectiveScale() return 1 end
    function f:GetCenter() return 900,600 end
    function f:GetWidth() return 1000 end
    function f:GetHeight() return 800 end
    function f:GetStringWidth() return 120 end
    function f:AddLine(line) self.line=line end
    function f:Show() self.shown=true end
    function f:Hide() self.shown=false end
    function f:SetShown(value) self.shown=value end
    function f:IsShown() return self.shown end
    return setmetatable(f, {__index=function(_, key)
        if key:match("^Set") or key:match("^Clear") or key:match("^Register") then return noOp end
        if key=="UpdateScrollChildRect" or key=="AddMaskTexture" or key=="HookScript"
            or key=="EnableMouseWheel" or key=="EnableMouse" or key=="Stop" or key=="Play" then return noOp end
    end})
end
function CreateFrame(_, _, parent, template)
    assert(template~="BackdropTemplate", "rectangular tooltip border around a round icon")
    return node(parent)
end
UIParent, GameTooltip, UISpecialFrames, tinsert = node(), node(), {}, table.insert
local ns = {MinimapLauncher={db={actionSize=36,actionGap=4},IsEditMode=function() return false end}}
LibStub=function() return {Runtime=ns,Scroll={CreateFrame=node}} end
UnitName=function() return "Tester" end
SendChatMessage=function(command) sent=command end
C_UnitAuras={GetPlayerAuraBySpellID=function(id) assert(id==1500020); return aura end}
assert(loadfile(ROOT.."/Addons/NobleNext/Core/QuickActions.lua"))()
assert(loadfile(ROOT.."/Addons/NobleNext/Core/FlyoutBar.lua"))()
local actions={}
for _, item in ipairs(ns.GetVisibleQuickActions()) do actions[item.id]=item end
local selected=actions.worldsettings
ns.GetVisibleQuickActions=function() return {selected} end
local bar=ns.CreateQuickFlyoutBar(node())
assert(bar:Open())
local row=bar.rows[1]
assert(not row.active)
aura={}
watcher:OnEvent("UNIT_AURA","player")
local ring=row.ActiveRing
assert(row.active and ring:IsShown() and ring.parent==row.Circle)
assert(ring.layer=="OVERLAY" and ring.blend=="ADD")
assert(ring.texture==136430 and ring.target.texture==ring.texture, "must follow the minimap border")
row:OnEnter()
assert(row.Circle.scale>row.iconScale and GameTooltip.line=="Режим активен")
row:OnLeave()
assert(row.Circle.scale==row.iconScale and not GameTooltip:IsShown())
aura=nil
watcher:OnEvent("UNIT_AURA","player")
assert(not ring:IsShown() and not row.active)
aura={}
watcher:OnEvent("UNIT_AURA","player")
assert(row.ActiveRing==ring and ring:IsShown())
row:OnClick()
assert(sent==".worldsettings" and not bar:IsShown())
selected=actions.collection
assert(bar:Open())
assert(bar.rows[1]==row and row:IsShown() and not row.active and not ring:IsShown())
""")


if __name__ == "__main__":
    unittest.main()
