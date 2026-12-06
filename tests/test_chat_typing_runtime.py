import json
import lua_runtime as runtime


class ChatTypingRuntime(runtime.LuaRuntimeCase):
    def test_server_commands_and_cleanup(self):
        self.run_lua('ROOT=' + json.dumps(runtime.ROOT.as_posix()) + '\n' + r'''
NN_BOOTSTRAP_ACTIVE=true
local events={}
RegisterPlayerEvent=function(id,fn) events[id]=fn end
package.loaded.NobleNext={IsMainState=function() return true end}
local m=assert(loadfile(ROOT..'/NobleNextLua/Modules/Chat/NNChatInit.lua'))()
local auras={}
local p
p={RemoveAura=function(_,id) auras[id]=nil end,
 GetAura=function(_,id) return auras[id] end,
 AddAura=function(_,id,target) assert(target==p)
 local a={SetDuration=function(self,t) self.duration=t end};auras[id]=a;return a end,
 SendBroadcastMessage=function() end}
assert(m.HandleCommand(p,'rps chatx common on')==true)
assert(m.HandleCommand(nil,'rps chat common on')==true)
for mode,id in pairs({common=4000000,emote=4000001,yell=4000002,ad=4000003}) do
 assert(m.HandleCommand(p,'.rps chat '..mode..' on')==false)
 assert(auras[id].duration==30000)
 local count=0;for _ in pairs(auras) do count=count+1 end;assert(count==1)
 m.HandleCommand(p,'rps chat '..mode..' on');assert(auras[id].duration==30000)
 m.HandleCommand(p,'rps chat '..mode..' off');assert(next(auras)==nil)
end
m.HandleCommand(p,'rps chat ad on');m.HandleCommand(p,'rps chat common off');assert(auras[4000003])
m.HandleCommand(p,'rps chat ad invalid');assert(auras[4000003])
events[4](4,p);assert(next(auras)==nil)
m.HandleCommand(p,'rps chat common on');events[3](3,p);assert(next(auras)==nil)
''')

    def test_editor_switch_send_cancel_and_lease(self):
        self.run_lua('ROOT=' + json.dumps(runtime.ROOT.as_posix()) + '\n' + r'''
local scripts,sent={},{}
CreateFrame=function() return {RegisterEvent=function() end,SetScript=function(_,k,v) scripts[k]=v end} end
UnitName=function() return 'Tester' end
SendChatMessage=function(s,channel,_,target) assert(channel=='WHISPER' and target=='Tester');sent[#sent+1]=s end
local now=0;GetTime=function() return now end
local b={text='hello',kind='SAY',focus=true,shown=true,hooks={}}
function b:IsShown() return self.shown end
function b:HasFocus() return self.focus end
function b:GetText() return self.text end
function b:GetAttribute() return self.kind end
function b:HookScript(k,v) self.hooks[k]=v end
CHAT_FRAMES={'ChatFrame1'};ChatFrame1EditBox=b
local ns={};assert(loadfile(ROOT..'/Addons/NobleNext/Modules/RoleplayMessages/Typing.lua'))('NobleNext',ns)
scripts.OnEvent(nil,'PLAYER_ENTERING_WORLD');sent={}
ns.ChatTyping.Update();assert(sent[1]=='.rps chat common on')
ns.ChatTyping.Update();assert(#sent==1)
now=10;ns.ChatTyping.Update();assert(#sent==2)
b.kind='EMOTE';ns.ChatTyping.Update();assert(sent[3]=='.rps chat common off' and sent[4]=='.rps chat emote on')
b.kind='YELL';ns.ChatTyping.Update();assert(sent[#sent]=='.rps chat yell on')
b.kind='RAID_WARNING';ns.ChatTyping.Update();assert(sent[#sent]=='.rps chat ad on')
b.kind='SAY';b.text='/ор hello';assert(ns.ChatTyping.Classify(b)=='ad')
b.text='/rw hello';assert(ns.ChatTyping.Classify(b)=='ad')
b.text='.rps chat common on';ns.ChatTyping.Update();assert(sent[#sent]=='.rps chat ad off')
b.text='hello';ns.ChatTyping.Update();b.hooks.OnEnterPressed();assert(sent[#sent]=='.rps chat common off')
b.text='';ns.ChatTyping.Update();local count=#sent;ns.ChatTyping.Update();assert(#sent==count)
b.text='hello';ns.ChatTyping.Update();b.hooks.OnEscapePressed();assert(sent[#sent]=='.rps chat common off')
b.focus=false;ns.ChatTyping.Update();assert(ns.ChatTyping.Classify(b)==nil)
b.focus=true;b.kind='WHISPER';assert(ns.ChatTyping.Classify(b)==nil)
b.kind='SAY';ns.ChatTyping.Update();scripts.OnEvent(nil,'PLAYER_LEAVING_WORLD');count=#sent
ns.ChatTyping.Update();assert(#sent==count)
''')

    def test_settings_defaults_per_mode_and_toggle_all(self):
        self.run_lua('ROOT=' + json.dumps(runtime.ROOT.as_posix()) + '\n' + r'''
local scripts,sent,emitted={},{},{}
NobleNextDB={}
CreateFrame=function() return {RegisterEvent=function() end,SetScript=function(_,k,v) scripts[k]=v end} end
UnitName=function() return 'Tester' end
SendChatMessage=function(s,channel,_,target) assert(channel=='WHISPER' and target=='Tester');sent[#sent+1]=s end
local now=0;GetTime=function() return now end
local b={text='hello',kind='SAY',focus=true,shown=true,hooks={}}
function b:IsShown() return self.shown end
function b:HasFocus() return self.focus end
function b:GetText() return self.text end
function b:GetAttribute() return self.kind end
function b:HookScript(k,v) self.hooks[k]=v end
CHAT_FRAMES={'ChatFrame1'};ChatFrame1EditBox=b
local ns={Emit=function(ev) emitted[#emitted+1]=ev end}
assert(loadfile(ROOT..'/Addons/NobleNext/Modules/RoleplayMessages/Typing.lua'))('NobleNext',ns)
scripts.OnEvent(nil,'PLAYER_ENTERING_WORLD');sent={}

-- Defaults: all 4 modes enabled.
assert(ns.ChatTyping.IsEnabled()==true)
local cfg=ns.ChatTyping.GetConfigurableModes()
assert(#cfg==4)
for _,item in ipairs(cfg) do assert(item.enabled==true) end

-- Disable one mode while active -> stops immediately and blocks future sends for that mode only.
ns.ChatTyping.Update();assert(sent[#sent]=='.rps chat common on')
ns.ChatTyping.SetModeEnabled('common',false)
assert(sent[#sent]=='.rps chat common off')
assert(ns.ChatTyping.IsModeEnabled('common')==false and ns.ChatTyping.IsModeEnabled('emote')==true)
local count=#sent
ns.ChatTyping.Update();assert(#sent==count)
b.kind='EMOTE';ns.ChatTyping.Update();assert(sent[#sent]=='.rps chat emote on')

-- Disable all -> stops active emote and suppresses every mode.
ns.ChatTyping.SetAllModesEnabled(false)
assert(sent[#sent]=='.rps chat emote off')
assert(ns.ChatTyping.IsEnabled()==false)
for _,m in ipairs({'common','emote','yell','ad'}) do assert(ns.ChatTyping.IsModeEnabled(m)==false) end
count=#sent
b.kind='YELL';ns.ChatTyping.Update();assert(#sent==count)

-- Re-enabling a single mode after disable-all activates only that mode.
ns.ChatTyping.SetModeEnabled('yell',true)
assert(ns.ChatTyping.IsEnabled()==true)
assert(ns.ChatTyping.IsModeEnabled('yell')==true and ns.ChatTyping.IsModeEnabled('common')==false)
ns.ChatTyping.Update();assert(sent[#sent]=='.rps chat yell on')

-- Enable all restores all 4 modes.
ns.ChatTyping.SetAllModesEnabled(true)
for _,m in ipairs({'common','emote','yell','ad'}) do assert(ns.ChatTyping.IsModeEnabled(m)==true) end
assert(NobleNextDB.chatTyping.enabled==true and #emitted>=4)
''')
