local level=2
local runtime={Access={Allows=function(required) return level~=nil and level>=required end}}
local lib={Runtime=runtime}
LibStub=function(name) assert(name=="NobleNextLib-1.0");return lib end
local enginePath=ROOT.."/Addons/NobleNextLib/Core/CommandDefinitions.lua"
assert(loadfile(enginePath))()
local CD=runtime.CommandDefinitions
local dm=CD.ForOwner("NobleNextDM",1)
local gm=CD.ForOwner("NobleNextGM",2)
local function rejects(fn) assert(not pcall(fn),"expected rejection") end
local function has(list,text)
    for _,value in ipairs(list) do if (type(value)=="table" and value.text or value)==text then return true end end
    return false
end

if MODE=="owners" then
    assert(CD.Count()==0 and #CD.GetRoots()==0,"Lib contains no privileged definitions")
    assert(dm==CD.ForOwner("NobleNextDM",1) and gm==CD.ForOwner("NobleNextGM",2))
    rejects(function() CD.ForOwner("NobleNextDM",2) end)
    rejects(function() gm.Register({path="unsafe",requiredLevel=1}) end)
    rejects(function() dm.Register({path="unsafe",owner="NobleNextGM"}) end)
    rejects(function() dm.Register=nil end)
    dm.RegisterFamily({path="shared",children={{path="basic",syntax=".shared basic"}}})
    gm.Register({path="shared advanced"})
    local basic=dm.Find("shared basic")
    assert(basic.owner=="NobleNextDM" and basic.requiredLevel==1)
    assert(gm.Find("shared advanced").owner=="NobleNextGM")
    assert(loadfile(enginePath))()
    assert(runtime.CommandDefinitions==CD and CD.Count()==3,"second load cannot reset shared indexes")
elseif MODE=="collisions" then
    dm.Register({path="shared basic",aliases={"shared b"},description="base"})
    rejects(function() gm.Register({path="shared basic",description="replacement"}) end)
    rejects(function() gm.RegisterMany({{path="new safe"},{path="shared basic"}}) end)
    assert(CD.Find("new safe")==nil,"conflicting batch must be atomic")
    rejects(function() gm.Register({path="new other",aliases={"shared b"}}) end)
    rejects(function() gm.Register({path="shared b"}) end)
    rejects(function() gm.Register({path="new other",aliases={"shared basic"}}) end)
    rejects(function() gm.RegisterMany({{path="new one",aliases={"new collision"}},{path="new collision"}}) end)
    assert(CD.Count()==1 and CD.Find("shared b").key=="shared basic")
    local candidate
    for _,value in ipairs(CD.Complete("shared ")) do
        if value.text=="shared b" then candidate=value end
    end
    assert(candidate,"alias must remain present in parent-path completion")
    assert(candidate.def.key==CD.Find("shared b").key,"Find and Complete must agree after rejected alias collision")
elseif MODE=="copies" then
    local input={path={"shared","basic"},aliases={{"s","b"}},args={{name="mode",type="choice",choices={"one","two"}}}}
    local first=dm.Register(input)
    dm.Register(input)
    assert(CD.Count()==1,"exact re-registration is idempotent")
    first.owner="NobleNextGM";first.requiredLevel=0;first.args[1].choices[1]="tampered"
    input.path[1]="tampered";input.args[1].choices[1]="tampered"
    local snapshot=CD.List()[1];snapshot.path[1]="tampered";snapshot.owner="other"
    local actual=dm.Find("s b")
    assert(actual.owner=="NobleNextDM" and actual.requiredLevel==1 and actual.args[1].choices[1]=="one")
    rejects(function() dm.Register({path="shared basic",aliases={"new alias"}}) end)
    assert(CD.Find("new alias")==nil and CD.Find("s b"))
elseif MODE=="access" then
    dm.Register({path="shared basic",args={{name="value",type="number",required=true}}})
    gm.Register({path="shared advanced",requiredLevel=3})
    level=3
    local stale=gm.Find("shared advanced")
    assert(stale and gm.CanRun(stale,{[stale.key]=true}))
    assert(not gm.CanRun(stale,{}) and not gm.CanRun(stale,{[stale.key]=false}))
    level=1
    assert(dm.Find("shared basic") and not dm.Find("shared advanced"))
    assert(not CD.CanRun(stale,{[stale.key]=true}) and CD.Format(stale)==nil)
    assert(not CD.Validate(stale,{}))
    assert(gm.Count()==0 and #gm.GetRoots()==0 and #gm.Complete("shared")==0)
    local forged={key="shared advanced",requiredLevel=1,owner="NobleNextDM",executable=true}
    assert(not dm.CanRun(forged,{[forged.key]=true}),"caller cannot lower stored authority")
    assert(not CD.CanRun({key="unknown",requiredLevel=1,serverPath="unknown"},{unknown=true}))
    level=nil
    assert(CD.Count()==0 and #CD.GetRoots()==0 and #CD.Complete("")==0 and not dm.Find("shared basic"))
    level=1
    assert(dm.Validate("shared basic",{4}) and dm.Format("shared basic",{4})==".shared basic 4")
elseif MODE=="completion" then
    dm.Register({path="rps phase list",args={{name="scope",type="choice",choices={"my","available"},required=false}}})
    gm.Register({path="rps phase reload"})
    gm.Register({path="secret admin",aliases={"hidden root"}})
    level=1
    assert(has(dm.GetRoots(),"rps") and not has(dm.GetRoots(),"secret") and not has(dm.GetRoots(),"hidden"))
    assert(has(dm.Complete(".rps phase "),"rps phase list"))
    assert(not has(dm.Complete(".rps phase "),"rps phase reload"))
    assert(has(dm.Complete(".rps phase list "),"rps phase list my"),"trailing space begins next argument")
    level=2
    assert(has(gm.Complete(".rps phase "),"rps phase reload"))
    assert(has(gm.GetRoots(),"secret") and has(gm.GetRoots(),"hidden"))
elseif MODE=="catalogs" then
    local function loadCatalogs(addon,facade)
        local ns={CommandDefinitions=facade}
        for line in io.lines(ROOT.."/Addons/"..addon.."/"..addon..".toc") do
            line=line:gsub("\r","")
            if line:match("^CommandDefinitions/") and not line:match("/Completeness.lua$") then
                assert(loadfile(ROOT.."/Addons/"..addon.."/"..line))(addon,ns)
            end
        end
    end
    level=1;loadCatalogs("NobleNextDM",dm)
    assert(CD.Count()==34,"DM owns 8 pet + 2 army chat + 21 ordinary phase + 3 route editor definitions")
    local layers=dm.Find("rps phase layer")
    assert(layers and layers.destructive=="db" and layers.executable)
    assert(has(dm.Complete(".rps phase layer "),"rps phase layer del"))
    assert(has(dm.Complete(".rps phase layer "),"rps phase layer add"))
    assert(dm.Find("wplist") and dm.Find("wpremove") and dm.Find("wpswap"))
    local basic=dm.Find("pet say")
    assert(basic and dm.Find("rps phase enter") and not dm.Find("rps phase reload"))
    level=2;loadCatalogs("NobleNextGM",gm)
    local count=CD.Count()
    for _,root in ipairs({"npc","gobject"}) do
        assert(gm.Find(root.." set rps phase") and gm.Find(root.." set rps layer"))
    end
    assert(count>30 and gm.Find("rps phase reload") and not gm.Find("rps pha set owner"))
    local collectionAdd=gm.Find("collection add")
    assert(collectionAdd and collectionAdd.serverPath=="collection add" and collectionAdd.executable
        and collectionAdd.destructive=="db" and collectionAdd.requiredLevel==2)
    local worldsettings=gm.Find("worldsettings")
    assert(worldsettings and worldsettings.syntax==".worldsettings" and worldsettings.executable
        and worldsettings.destructive==false)
    assert(gm.Find("gob check") and gm.Find("gob check").key=="gobject check")
    assert(gm.Find("pet say").owner==basic.owner and gm.Find("pet say").requiredLevel==1)
    loadCatalogs("NobleNextDM",dm);loadCatalogs("NobleNextGM",gm)
    assert(CD.Count()==count,"repeated catalog loads cannot duplicate commands")
    assert(has(gm.GetRoots(),"rps") and not has(gm.GetRoots(),"nnhousing"))
    level=1
    assert(CD.Count()==34 and CD.Find("pet say") and not CD.Find("gobject add"))
else error("unknown mode "..tostring(MODE)) end
