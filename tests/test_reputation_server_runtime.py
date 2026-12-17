"""WORLD-only reputation AIO contract. No player userdata survives a commit."""

import lua_runtime as runtime


MODULE = runtime.ROOT / "NobleNextLua/Modules/Reputation/NNReputationInit.lua"


class ReputationServer(runtime.LuaRuntimeCase):
    def run_case(self, script):
        self.run_lua(r'''
local now, pending, replies, events, cancelled = 0, {}, {}, {}, {}
local player, online, handlers, timer = {}, true
local viewer, invalidations, changes = "10", {}
function player:GetGUID() return "Player-1-"..viewer end
function player:GetGUIDLow() return viewer end
function player:GetAccountId() return 7 end
function GetPlayerByGUID(guid) if online and guid == player:GetGUID() then return player end end
function GetStateMapId() return -1 end
function GetCurrTime() return now end
function GetTimeDiff(old) return (now-old) % 4294967296 end
function RegisterPlayerEvent(n,f) events[n] = f end
function CreateLuaEvent(f,ms,repeats) assert(ms == 1000 and repeats == 0);timer=f end
local AIO = {}
function AIO.AddHandlers(name,h) assert(name == "NN_Reputation"); handlers=h;return h end
function AIO.Handle(p,name,method,result,...)
    assert(p==player and name=="NN_Reputation" and select("#",...)==0)
    if method=="Invalidate" then
        assert(type(result)=="string")
        invalidations[result]=(invalidations[result] or 0)+1
        return
    end
    assert(method=="Result")
    replies[#replies+1] = result
end
package.loaded.NobleNext = { AIO=AIO }
function RpsReputationRequest(p,req,callback)
    assert(p==player)
    pending[#pending+1]={ req=req, callback=callback }
    return tostring(#pending)
end
function RpsReputationCancel(token) cancelled[token]=true end
function RpsReputationPollChanges()
    local snapshot=changes
    changes=nil
    return snapshot
end
NN_BOOTSTRAP_ACTIVE = true
''' + "assert(loadfile([[" + MODULE.as_posix() + "]]))()\n" + r'''
local function request(req)
    handlers.Request(player,req)
end
local function success(n,rows,target)
    local q=pending[n]
    q.callback({op=q.req.op,requestId=q.req.requestId,ok=true,rows=rows,revision=9,targetGuid=target})
end
local function edit(op)
    return {op=op, requestId="gm:"..op, targetGuid="12345678901234567", org="guard", revision=7,
            catalogRevision=3, reason="Изменены обстоятельства"}
end
''' + script)

    def test_world_bootstrap_only(self):
        bootstrap = (runtime.ROOT / "NobleNextLua/00_NobleNext.lua").read_text(encoding="utf-8")
        self.assertEqual(bootstrap.count('"Modules.Reputation.NNReputationInit"'), 1)
        self.run_lua("NN_BOOTSTRAP_ACTIVE=true; function GetStateMapId() return 0 end; "
                     "assert(loadfile([[" + MODULE.as_posix() + "]]))()")

    def test_payload_and_coalescing(self):
        self.run_case(r'''
request({op="inspect",requestId="a",targetGuid="12345678901234567"})
request({op="inspect",requestId="a",targetGuid="12345678901234567"})
assert(#pending==1 and #replies==0)
request({op="inspect",requestId="a",targetGuid="11"})
assert(replies[1].code=="request_conflict")
success(1,{{orgName="Гарнизон",title="Капитан",story=""}})
assert(replies[2].ok and replies[2].targetGuid=="12345678901234567")
assert(replies[2].rows[1].title=="Капитан")
success(1,{})
assert(#replies==2)
request({op="case",requestId="c",name="Аделина"})
pending[2].callback({requestId="c",op="case",ok=false,code="forbidden",rows={{title="secret"}}})
assert(replies[3].code=="forbidden" and not replies[3].rows)
request({op="inspect",requestId="d",targetGuid="22"})
pending[3].callback({requestId="d",op="inspect",targetGuid="23",ok=true,rows={{title="wrong"}}})
assert(replies[4].code=="invalid_target" and not replies[4].rows)
''')

    def test_interrupted_request_does_not_follow_new_session(self):
        self.run_case(r'''
request({op="self",requestId="x"})
events[4](4,player)
events[3](3,player)
assert(cancelled["1"])
request({op="self",requestId="x"})
success(1,{})
assert(#replies==0)
success(2,{})
assert(#replies==1)
online=false
request({op="self",requestId="y"})
success(3,{})
assert(#replies==1)
''')

    def test_timeout_and_unavailable(self):
        self.run_case(r'''
now=4294967000
request({op="self",requestId="x"})
now=16000
timer()
assert(cancelled["1"] and replies[1].code=="unavailable")
success(1,{})
assert(#replies==1)
RpsReputationRequest=nil
request({op="self",requestId="z"})
assert(replies[2].code=="unavailable")
function RpsReputationRequest() error("transport") end
request({op="self",requestId="err"})
assert(replies[3].code=="unavailable")
''')

    def test_rate_limit_and_sync_callback(self):
        self.run_case(r'''
for i=1,5 do request({op="self",requestId=tostring(i)}) end
assert(#pending==4 and replies[1].code=="rate_limit")
for i=1,4 do success(i,{}) end
function RpsReputationRequest(p,r,f)
    f({requestId=r.requestId,op=r.op,ok=true,rows={}})
    return "now"
end
for i=6,9 do request({op="self",requestId=tostring(i)}) end
assert(replies[#replies].code=="rate_limit")
now=1001
request({op="self",requestId="10"})
assert(replies[#replies].ok)
''')

    def test_invalidate_recent_successful_views_only(self):
        self.run_case(r'''
request({op="self",requestId="s"})
request({op="inspect",requestId="i",targetGuid="12345678901234567"})
request({op="case",requestId="c",name="Аделина"})
request({op="history",requestId="h",targetGuid="25"})
success(1,{})
success(2,{})
success(3,{},"25")
success(4,{})
now=1000;timer()
now=2000;changes={["26"]=true};timer()
assert(not next(invalidations))
now=3000;changes={["25"]=true};timer()
assert(invalidations.case==1 and invalidations.history==1 and not invalidations.self and not invalidations.inspect)
now=4000;changes={["12345678901234567"]=true};timer()
assert(invalidations.inspect==1 and invalidations.case==1)
now=5000;changes={all=true,["25"]=true,[viewer]=true};timer()
now=6000;changes={[viewer]=true};timer()
assert(invalidations.self==2 and invalidations.inspect==3 and invalidations.history==3 and invalidations.case==3)
now=7000;request({op="self",requestId="n"});success(5,{})
now=12000;changes={all=true};timer()
assert(invalidations.self==3 and invalidations.inspect==3 and invalidations.history==3 and invalidations.case==3)
now=19000;changes={all=true};timer()
assert(invalidations.self==3)
''')

    def test_hover_preserves_inspection(self):
        self.run_case(r'''
request({op="inspect",requestId="card",targetGuid="22"})
request({op="inspect",requestId="hover",targetGuid="33",summary=true})
assert(not pending[2].req.summary and pending[2].req.op=="inspect")
success(1,{}, "22")
success(2,{{title="Private"},{},{}}, "33")
assert(replies[2].familiarity==2 and replies[2].rows==nil)
now=1000;changes={["22"]=true};timer()
assert(invalidations.inspect==1)
''')

    def test_invalidate_obeys_target_change_and_logout(self):
        self.run_case(r'''
request({op="inspect",requestId="a",targetGuid="22"})
request({op="inspect",requestId="b",targetGuid="33"})
success(2,{})
success(1,{})
request({op="case",requestId="c",targetGuid="23"})
pending[3].callback({requestId="c",op="case",ok=false,code="forbidden"})
request(edit("revoke"));success(4)
now=1000;changes={["22"]=true,["23"]=true};timer()
assert(not next(invalidations))
now=2000;changes={["33"]=true};timer()
now=3000;changes={all=true};timer()
assert(invalidations.inspect==2 and not invalidations.case and not invalidations.revoke)
events[4](4,player)
now=4000;changes={all=true};timer()
assert(invalidations.inspect==2)
request({op="self",requestId="s"});success(5,{})
viewer="11"
request({op="inspect",requestId="d",targetGuid="33"});success(6,{})
now=5000;changes={["10"]=true};timer()
assert(not invalidations.self and invalidations.inspect==2)
now=6000;changes={all=true};timer()
assert(not invalidations.self and invalidations.inspect==3)
online=false
now=7000;changes={all=true};timer()
assert(invalidations.inspect==3)
''')

    def test_mask_requires_boolean_integer_and_common_fields(self):
        self.run_case(r'''
local r=edit("mask");request(r)
for _,bad in ipairs({true, "1", 0.1, -1, 2}) do r=edit("mask");r.masked=bad;request(r) end
r=edit("mask");r.masked=1;r.reason=nil;request(r)
r=edit("mask");r.masked=0;r.expires=-1;request(r)
assert(#pending==0 and #replies==8)
for _,reply in ipairs(replies) do assert(reply.code=="invalid") end
now=1000
r=edit("mask");r.masked=1;r.expires=2000000000;request(r);success(1)
r=edit("mask");r.masked=0;r.requestId="unmask";request(r);success(2)
assert(pending[1].req.masked==1 and pending[1].req.expires==2000000000)
assert(pending[2].req.masked==0 and not pending[2].req.expires and replies[#replies].ok)
''')

    def test_split_catalog(self):
        self.run_case(r'''
request({op="case",requestId="c",name="Аделина"})
local rows={}
for i=1,1024 do
    local roles={}
    for r=1,64 do roles[r]={id="r"..r,name="Агент"} end
    rows[i]={org="o"..i,roles=roles}
end
success(1,rows)
assert(#replies==342) -- 1 + 64/8 = 9 units per row, three fit the budget of 32.
local n=0
for i,part in ipairs(replies) do
    assert(part.part==i and part.parts==#replies and part.requestId=="c" and part.revision==9)
    assert(#part.rows>0 and #part.rows<=3)
    for _,row in ipairs(part.rows) do
        n=n+1
        assert(row.org=="o"..n and #row.roles==64)
    end
end
assert(n==#rows)
''')

    def test_oversized_catalog_returns_only_an_error_and_no_subscription(self):
        self.run_case(r'''
request({op="case",requestId="oversize",targetGuid="25"})
local rows={}
for i=1,1025 do rows[i]={org="o"..i} end
success(1,rows)
assert(#replies==1 and replies[1].ok==false and replies[1].code=="unavailable")
assert(replies[1].requestId=="oversize" and not replies[1].rows and not replies[1].part)
now=1000;changes={["25"]=true};timer()
assert(not next(invalidations))
''')

    def test_roundtrip_through_actual_client_transport(self):
        state = runtime.ROOT / "Addons/NobleNext/Modules/Reputation/State.lua"
        codec = runtime.ROOT / "NobleNextLua/AIO_Server/Dep_Smallfolk/smallfolk.lua"
        self.run_case("local serverCodec=assert(loadfile([[" + codec.as_posix() + "]]))()\n" + r'''
local clientCodec=require("smallfolk")
local clientHandlers,received,serial=nil,{},0
local ns={RPSClient={RequestId=function() serial=serial+1;return "1234567-5000-"..serial end}}
C_Timer={After=function() end}
_G.AIO={
    AddHandlers=function(prefix,callbacks) assert(prefix=="NN_Reputation");clientHandlers=callbacks end,
    Handle=function(prefix,method,payload)
        assert(prefix=="NN_Reputation" and method=="Request");handlers.Request(player,payload)
    end,
}
''' + "assert(loadfile([[" + state.as_posix() + "]]))('NobleNext',ns)\n" + r'''
local R=ns.Reputation
R.On("Result",function(t) received[#received+1]=t end)
local function deliver(part)
    local msg=serverCodec.dumps({{2,"NN_Reputation","Result",part}})
    local block=clientCodec.loads(msg,#msg)[1]
    clientHandlers[block[3]](nil,block[4])
end
for index,count in ipairs({80,300,512,1024}) do
    replies={}
    local id=R.RequestId()
    assert(R.Send("Request",{op="case",name="Аделина",requestId=id}))
    local rows={}
    for i=1,count do rows[i]={org="o"..i,orgName="Группа "..i} end
    success(index,rows)
    assert(#replies==math.ceil(count/32))
    deliver(replies[2])
    for i=#replies,2,-1 do deliver(replies[i]) end
    assert(#received==index-1)
    deliver(replies[1])
    assert(#received==index and received[index].requestId==id and #received[index].rows==count)
    for i,row in ipairs(received[index].rows) do
        assert(row.org=="o"..i and row.orgName=="Группа "..i)
    end
end
''')

    def test_mutations_require_versions_and_typed_fields(self):
        self.run_case(r'''
local bad={
    {op="inspect",targetGuid=123},
    {op="case",targetGuid="12",name="X"},
    {op="self",canEdit=true},
    {op="member",role="unknown"},
    {op="history",targetGuid="7",before=-1},
    {op="case",name=" "},
}
local r=edit("standing");r.scope=2;r.title="|cffff0000Fake";bad[#bad+1]=r
r=edit("override");r.rating=9;bad[#bad+1]=r
r=edit("override");r.rating=4;r.expires=1.1;bad[#bad+1]=r
r=edit("member");r.role={};bad[#bad+1]=r
r=edit("knowledge");r.knowledge=1;r.reason=string.rep("я",241);bad[#bad+1]=r
r=edit("event");r.delta=0;bad[#bad+1]=r
r=edit("revoke");r.catalogRevision=nil;bad[#bad+1]=r
for i,q in ipairs(bad) do
    now=now+1200
    q.requestId="bad_"..i
    request(q)
    assert(#pending==0 and replies[i].code=="invalid")
end
now=now+1200
r=edit("standing");r.title=string.rep("Я",80);r.scope=0;request(r)
assert(pending[1].req.story=="")
success(1)
r=edit("member");r.role="";request(r);success(2)
r=edit("event");r.delta=-1;request(r);success(3)
r=edit("override");r.rating=0;request(r);success(4)
r=edit("knowledge");r.knowledge=2;request(r);success(5)
request(edit("revoke"));success(6)
assert(#pending==6 and replies[#replies].revision==9)
''')
