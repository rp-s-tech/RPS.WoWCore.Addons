import unittest
import lua_runtime as runtime


class MasterUxRuntime(runtime.LuaRuntimeCase):
    def test_bulk_delete_delegates_only_filtered_spawns_to_native_command(self):
        self.run_lua('ROOT=[[' + runtime.ROOT.as_posix() + ']]\n' + r'''
NN_BOOTSTRAP_ACTIVE = true
local handlers, staff, objects, commands, audit, replies = nil, true, {}, {}, {}, {}
AIO = {IsMainState=function() return true end, AddHandlers=function(_, t) handlers=t; return t end}
local noop = function() end
package.preload.NobleNext = function() return {
    HasStaffPermission=function() return staff end,
    Trim=function(v) return v or "" end,
    RegisterModule=noop, Log=noop, LogAudit=noop, LogGobDeleteSession=noop,
    LogGobDeleteGuid=function(id) audit[#audit+1]=id end,
} end
local player = {
    GetGameObjectsInRange=function(_,r) assert(r==10); return objects end,
    SendBroadcastMessage=function(_,s) replies[#replies+1]=s end,
    RunCommand=function(_,cmd)
        commands[#commands+1]=cmd
        -- Replacing/removing native spawns can invalidate the whole set of live references.
        for _,go in ipairs(objects) do go.invalid=true end
        return cmd=='gobject delete 9007199254740993' -- second matching spawn is protected
    end,
}
local function go(id,name)
    return {GetDBTableGUIDLow=function(self) assert(not self.invalid); return id end,
        GetName=function(self) assert(not self.invalid); return name end}
end
assert(loadfile(ROOT..'/NobleNextLua/GM/MasterPanel/NNMasterInit.lua'))()
objects={go("9007199254740993","Fence A"),go("3","Fence B"),go("4","Tree"),go("0","Fence C")}
staff=false
handlers.UndoPhaseGobjects(player,10)
staff=true
handlers.UndoPhaseGobjects(player,0/0)
handlers.UndoPhaseGobjects(player,16)
handlers.UndoPhaseNameGobjects(player,"",10)
assert(#commands==0 and #audit==0)
handlers.UndoPhaseNameGobjects(player,"FENCE",10)
assert(#commands==2 and commands[1]=='gobject delete 9007199254740993' and commands[2]=='gobject delete 3')
assert(#audit==1 and audit[1]=='9007199254740993')
assert(replies[#replies]:find('1 из 2',1,true))
''')

    def test_master_panel_command_contracts(self):
        fixture = runtime.ROOT / 'Addons/tests/fixtures/master_ux.lua'
        self.run_lua('ROOT=[[' + runtime.ROOT.as_posix() + ']]\nassert(loadfile([[' + fixture.as_posix() + ']]))()')


if __name__ == '__main__':
    unittest.main()
