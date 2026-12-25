"""Client bundle contracts and private extension bootstrap execution.

The checks are split into two classes so that purely static packaging contracts
(version/Interface metadata, dependency order, file layout) run everywhere --
including CI and developer machines without ``liblua`` -- while only the tests
that genuinely execute Lua are skipped when a Lua runtime is unavailable.
"""
from pathlib import Path
import json
import unittest
import lua_runtime as runtime

ADDONS = Path(__file__).resolve().parents[1]

# Every package shipped by the NobleNext bundle.
NOBLE_PACKAGES = ("NobleNextLib", "NobleNext", "NobleNextDB", "NobleNextDM", "NobleNextGM")

# 12.1.5 (build 120105) must be declared without dropping older supported builds.
REQUIRED_INTERFACE_VERSIONS = {"120007", "120100", "120105"}


def files(addon):
    return [line.strip() for line in (ADDONS / addon / (addon + ".toc")).read_text(encoding="utf-8-sig").splitlines()
            if line.strip() and not line.lstrip().startswith("#")]


def interface_versions(addon):
    toc = (ADDONS / addon / (addon + ".toc")).read_text(encoding="utf-8-sig")
    values = next(line.split(":", 1)[1] for line in toc.splitlines() if line.startswith("## Interface:"))
    return {value.strip() for value in values.split(",") if value.strip()}


class ExtensionPackagingStatic(unittest.TestCase):
    """Packaging contracts that are pure file/text checks (no Lua runtime)."""

    def test_client_bundle_layout(self):
        for addon in ("NobleNextLib", "NobleNext", "NobleNextDM", "NobleNextGM", "NobleNextDB"):
            toc = (ADDONS / addon / (addon + ".toc")).read_text(encoding="utf-8")
            self.assertIn("## Version: 0.3.182", toc)
            self.assertIn("## Author: Role Play Systems & Noblegarden", toc)
            self.assertNotIn("NobleNextGUI", toc)
            for path in files(addon):
                self.assertTrue((ADDONS / addon / path).is_file(), (addon, path))
        self.assertFalse((ADDONS / "NobleNextGUI/NobleNextGUI.toc").exists())
        database = (ADDONS / "NobleNextDB/NobleNextDB.toc").read_text(encoding="utf-8")
        self.assertIn("## LoadOnDemand: 1", database)
        self.assertIn("## X-NobleNext-Data: creature-templates-v2", database)
        self.assertEqual(list(ADDONS.glob("NobleNextDB_*/NobleNextDB_*.toc")), [])
        self.assertNotIn("## SavedVariables", database)
        public = (ADDONS / "NobleNext/NobleNext.toc").read_text(encoding="utf-8")
        self.assertIn("## SavedVariables: NobleNextDB", public)

    def test_bundle_declares_12_1_5_without_removing_12_0_7(self):
        for addon in NOBLE_PACKAGES:
            declared = interface_versions(addon)
            self.assertTrue(REQUIRED_INTERFACE_VERSIONS.issubset(declared),
                            (addon, sorted(declared)))
            # The 12.1.5 interface id is mandatory; guards against accidentally
            # dropping it while editing the legacy support list.
            self.assertIn("120105", declared, (addon, sorted(declared)))

    def test_extension_dependencies_order_and_exact_dm_boundary(self):
        dm, gm = files("NobleNextDM"), files("NobleNextGM")
        self.assertEqual(dm[0], "Bootstrap.lua")
        self.assertEqual(gm[0], "Bootstrap.lua")
        self.assertEqual(set(dm[1:]), {
            "CommandDefinitions/Pet.lua", "CommandDefinitions/Npccontrol.lua", "CommandDefinitions/RpPhase.lua",
            "CommandDefinitions/Waypoints.lua", "GM/Waypoints/Editor.lua",
            "GM/Army/Init.lua", "GM/Master/Init.lua", "GM/Pet/Init.lua",
            "GM/Phase/Layers.lua", "GM/Phase/Panel.lua", "GM/Phase/Init.lua", "GM/Battle/RPS.lua", "GM/Items/Init.lua"})
        self.assertLess(dm.index("GM/Phase/Layers.lua"), dm.index("GM/Phase/Panel.lua"))
        self.assertNotIn("Core/CommandDefinitions.lua", gm)
        self.assertIn("Core/CommandDefinitions.lua", files("NobleNextLib"))
        self.assertNotIn("CommandDefinitions/Pet.lua", gm)
        self.assertNotIn("CommandDefinitions/Npccontrol.lua", gm)
        self.assertLess(gm.index("CommandDefinitions/Completeness.lua"), gm.index("Core/ChatCompletion.lua"))
        self.assertLess(gm.index("GM/ChatActions/Registry.lua"), gm.index("GM/ChatActions/Init.lua"))
        for addon, expected in (("NobleNextDM", "NobleNext"), ("NobleNextGM", "NobleNext, NobleNextDM")):
            toc = (ADDONS / addon / (addon + ".toc")).read_text(encoding="utf-8")
            self.assertIn("## Version: 0.3.182", toc)
            self.assertIn("## Author: Role Play Systems & Noblegarden", toc)
            self.assertIn("## Dependencies: " + expected, toc)
            self.assertIn("## LoadOnDemand: 1", toc)
            self.assertNotIn("## SavedVariables", toc)
            active = files(addon)
            self.assertEqual(len(active), len(set(active)))
            for path in active:
                self.assertTrue((ADDONS / addon / path).is_file(), (addon, path))
        public = files("NobleNext")
        self.assertFalse(any(path.startswith(("GM/", "CommandDefinitions/")) for path in public))
        self.assertNotIn("Core/CommandDefinitions.lua", public)
        self.assertNotIn("Core/ChatCompletion.lua", public)

    def test_housing_is_absent_from_all_active_packages(self):
        for name in ("NobleNextLib", "NobleNext", "NobleNextDM", "NobleNextGM"):
            self.assertFalse(any("housing" in path.lower() for path in files(name)))
        self.assertFalse((ADDONS / "Compatibility/RPSHousing/Migration.lua").exists())
        self.assertIn("Modules/Transmog/Init.lua", files("NobleNext"))
        self.assertIn("GM/Army/Init.lua", files("NobleNextDM"))
        self.assertIn("GM/GobMover/Init.lua", files("NobleNextGM"))


class ExtensionPackaging(runtime.LuaRuntimeCase):
    """Contracts that execute Lua; skipped when no shared Lua library is present."""

    def test_client_bundle_library_api5_loads(self):
        path = (ADDONS / "NobleNextLib/Core/Library.lua").as_posix()
        self.run_lua('''
local lib={}
LibStub={NewLibrary=function(_,major) assert(major=="NobleNextLib-1.0");return lib end}
''' + 'assert(loadfile(' + json.dumps(path) + '))("NobleNextLib",{})' + '''
assert(lib.API_LEVEL==5 and lib.VERSION=="0.3.182" and type(lib.Runtime)=="table")
''')

    def test_private_bootstraps_do_not_replace_saved_settings(self):
        scripts = []
        for addon in ("NobleNextDM", "NobleNextGM"):
            path = (ADDONS / addon / "Bootstrap.lua").as_posix()
            scripts.append('assert(loadfile(' + json.dumps(path) + '))(' + json.dumps(addon) + ', {})')
        self.run_lua('''
local saved={settings=true}; NobleNextDB=saved
local calls={}
NobleNextAPI={InitializeExtension=function(ns,name,level)
    assert(ns~=saved and next(ns)==nil); calls[#calls+1]={name=name,level=level}
end}
''' + "\n".join(scripts) + '''
assert(#calls==2 and calls[1].name=="NobleNextDM" and calls[1].level==1)
assert(calls[2].name=="NobleNextGM" and calls[2].level==2 and NobleNextDB==saved)
assert(NobleNextDM==nil, "extension namespace must not be published as another global")
''')

    def test_moved_lua_compiles_without_loading_extension_actions(self):
        paths = [str(ADDONS / addon / path).replace("\\", "/")
                 for addon in ("NobleNextDM", "NobleNextGM") for path in files(addon) if path.endswith(".lua")]
        self.run_lua("for _,path in ipairs({" + ",".join(map(json.dumps, paths)) + "}) do assert(loadfile(path)) end")

    def test_public_story_callback_renders_own_banner_without_blizzard_api(self):
        path = (ADDONS / "NobleNext/Modules/RoleplayMessages/Init.lua").as_posix()
        self.assertIn("Modules/RoleplayMessages/Init.lua", files("NobleNext"))
        # 12.1.5 has no TalkingHeadFrame_PlayCurrent; the callback must render an
        # addon-owned BackdropTemplate banner and always duplicate the reply to chat.
        self.run_lua('''
local frames,named,timers,chat={},{},{},{}
local function fontString(parent)
    local fs={kind="FontString",parent=parent,text=""}
    function fs:SetText(value) self.text=value end
    function fs:GetStringHeight() return 60 end
    function fs:SetPoint(...) self.point={...} end
    function fs:SetJustifyH(value) self.justify=value end
    function fs:SetWordWrap(value) self.wordWrap=value end
    function fs:SetTextColor() end
    return fs
end
local function widget(kind,name,parent,template)
    local f={kind=kind,name=name,parent=parent,template=template,text="",scripts={},shown=true,width=0,height=0}
    function f:SetSize(w,h) self.width,self.height=w,h end
    function f:SetPoint(...) self.point={...} end
    function f:SetHeight(h) self.height=h end
    function f:GetHeight() return self.height end
    function f:SetFrameStrata() end
    function f:SetClampedToScreen() end
    function f:EnableMouse() end
    function f:SetScript(event,fn) self.scripts[event]=fn end
    function f:SetText(value) self.text=value end
    function f:Show() self.shown=true end
    function f:Hide() self.shown=false; if self.scripts.OnHide then self.scripts.OnHide(self) end end
    function f:IsShown() return self.shown end
    function f:CreateFontString() return fontString(self) end
    function f:CreateTexture()
        return {SetPoint=function() end,SetSize=function() end,SetHeight=function() end,SetWidth=function() end,
            SetColorTexture=function() end,SetTexture=function() end,SetVertexColor=function() end,
            SetAtlas=function() end,SetShown=function() end,SetAlpha=function() end}
    end
    frames[#frames+1]=f
    if name then named[name]=f end
    return f
end
CreateFrame=widget
UIParent=widget("Frame","UIParent")
C_Timer={NewTimer=function(seconds,fn)
    local record={seconds=seconds,cancelled=false}
    record.Cancel=function(self) self.cancelled=true end
    record.fire=function() if not record.cancelled then fn() end end
    timers[#timers+1]=record
    return record
end}
DEFAULT_CHAT_FRAME={AddMessage=function(_,message) chat[#chat+1]=message end}
local ns={Color=function(_,text) return text end}
''' + 'assert(loadfile(' + json.dumps(path) + '))("NobleNext",ns)' + '''
assert(NobleNextDB==nil and NobleNextDM==nil and NobleNextGM==nil)
assert(type(NobleNextMaster.OnTalkingHead)=="function")
NobleNextMaster.OnTalkingHead("Story reply","Narrator","Author")
local banner=assert(named.NobleNextRoleplayMessageFrame,"callback must create its own banner frame")
assert(banner.template=="BackdropTemplate" and banner.shown)
assert(banner.speaker.text=="Narrator" and banner.body.text=="Story reply","speaker and line are rendered")
assert(banner.close and banner.close.text=="Закрыть","close control uses a policy-safe label")
assert(#chat==1 and chat[1]:find("Narrator",1,true) and chat[1]:find("Story reply",1,true),
    "reply is duplicated to chat")
assert(#timers==1 and timers[1].seconds>=6 and timers[1].seconds<=14,"auto-hide is 6..14 seconds")
NobleNextMaster.OnTalkingHead("Second reply","Second speaker")
assert(#timers==2 and timers[1].cancelled,"a new reply cancels the previous auto-hide timer")
timers[2].fire()
assert(not banner.shown,"active auto-hide closes the banner")
assert(#chat==2)
NobleNextMaster.OnTalkingHead("Third reply","Third speaker")
local third=timers[#timers]
banner.close.scripts.OnClick()
assert(not banner.shown and third.cancelled,"close button hides the banner and cancels its timer")
assert(#chat==3)
NobleNextMaster.OnTalkingHead(nil)
assert(#chat==3 and #timers==3,"empty callback is a no-op")
''')
        # A chat fallback must work without CreateFrame/C_Timer (early load, tests).
        self.run_lua('''
local chat,printed={},{}
DEFAULT_CHAT_FRAME={AddMessage=function(_,message) chat[#chat+1]=message end}
print=function(text) printed[#printed+1]=text end
local ns={Color=function(_,text) return text end}
''' + 'assert(loadfile(' + json.dumps(path) + '))("NobleNext",ns)' + '''
NobleNextMaster.OnTalkingHead("Fallback reply","Fallback speaker")
assert(#chat==1 and chat[1]:find("Fallback reply",1,true) and chat[1]:find("Fallback speaker",1,true))
DEFAULT_CHAT_FRAME=nil
NobleNextMaster.OnTalkingHead("Printed reply","Print speaker")
assert(#printed==1 and printed[1]:find("Printed reply",1,true))
''')


if __name__ == "__main__":
    unittest.main()
