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
elseif MODE=="home_moves" then
    assert(loadfile(ROOT.."/Addons/NobleNextGM/CommandDefinitions/Home.lua"))("NobleNextGM",{CommandDefinitions=gm})
    local item,guest="9007199254740993","140737488355327"
    local allow,deny="rps home allowmove","rps home denymove"
    for _,topic in ipairs({"allowmove","denymove","moves","move","edit"}) do
        local path="rps home "..topic
        local def=assert(gm.Find(path),path)
        assert(def.executable and not def.console and def.requiredLevel==2)
        assert(gm.Validate("rps home help",{topic}))
        assert(not gm.CanRun(def,{}) and gm.CanRun(def,{[path]=true}))
        if topic=="moves" then
            assert(def.destructive==false and gm.Validate(def,{}))
            assert(gm.Format(def,{})==".rps home moves" and gm.Format(def,{page=2})==".rps home moves 2")
        elseif topic=="edit" then
            assert(def.destructive==false and gm.Validate(def,{}))
            assert(gm.Format(def,{})==".rps home edit")
            assert(gm.Format(def,{requestId="4294967295"})==".rps home edit 4294967295")
            assert(not gm.Validate(def,{requestId="invalid"}))
        else
            assert(def.destructive=="db" and not gm.Validate(def,{}))
        end
    end
    for _,path in ipairs({allow,deny}) do
        assert(not gm.Validate(path,{item}) and not gm.Validate(path,{item,"invalid"}))
        assert(gm.Validate(path,{item,guest}))
    end
    local prefix=".rps home allowmove "..item.." "..guest.." "
    assert(gm.Format(allow,{item,guest})==prefix.."60")
    for _,minutes in ipairs({1,10080}) do
        assert(gm.Format(allow,{itemId=item,characterGuid=guest,minutes=minutes})==prefix..minutes)
    end
    assert(not gm.Validate(allow,{itemId=item,characterGuid=guest,minutes="invalid"}))
    assert(gm.Format(deny,{item,guest})==".rps home denymove "..item.." "..guest)
    assert(gm.Format("rps home move",{itemId=item})==".rps home move "..item)
    level=1
    assert(not CD.Find(allow) and not CD.Find(deny) and not CD.Find("rps home move") and not CD.Find("rps home moves"))
    assert(not CD.Find("rps home edit"))
elseif MODE=="gdecor" then
    assert(loadfile(ROOT.."/Addons/NobleNextGM/CommandDefinitions/GObject.lua"))("NobleNextGM",{CommandDefinitions=gm})
    assert(has(gm.GetRoots(),"gdecor") and not has(gm.GetRoots(),"worlddecor"))
    local help=assert(gm.Find("gdecor help"))
    assert(help.executable and not help.console and help.destructive==false and help.description:find("3067"))
    assert(gm.Format(help,{})==".gdecor help" and gm.Validate(help,{}))
    for _,topic in ipairs({"editgo","duplicate","fromgo"}) do
        assert(gm.Validate(help,{topic}) and gm.Format(help,{subcommand=topic})==".gdecor help "..topic)
    end
    local path="gdecor duplicate"
    local def=assert(gm.Find(path))
    assert(def.executable and not def.console and def.requiredLevel==2 and def.destructive=="db")
    assert(def.description:find("3112") and #def.examples==0)
    assert(not gm.CanRun(def,{}) and gm.CanRun(def,{[path]=true}))
    local id,revision="9007199254740993","9007199254740995"
    local command=".gdecor duplicate "..id.." "..revision
    assert(gm.Validate(def,{id,revision}) and gm.Format(def,{id,revision})==command)
    assert(gm.Format(def,{decorId=id,revision=revision})==command)
    assert(not gm.Validate(def,{id}) and not gm.Validate(def,{revision=revision}))
    assert(not gm.Validate(def,{"invalid",revision}) and not gm.Validate(def,{id,"invalid"}))
    level=1
    assert(not CD.Find("gdecor help") and not CD.Find(path))
elseif MODE=="gdecor_spawn" then
    assert(loadfile(ROOT.."/Addons/NobleNextGM/CommandDefinitions/GObject.lua"))("NobleNextGM",{CommandDefinitions=gm})
    local path="gdecor fromgo"
    local def=assert(gm.Find(path))
    assert(def.executable and not def.console and def.requiredLevel==2 and def.destructive=="db")
    assert(#def.args==2 and def.args[1].type=="spawnId" and def.args[1].required)
    assert(not gm.CanRun(def,{}) and gm.CanRun(def,{[path]=true}))
    assert(not gm.Validate(def,{}) and not gm.Validate(def,{"invalid"}))
    for _,id in ipairs({"50004903","18446744073709551615"}) do
        assert(gm.Validate(def,{id}) and gm.Format(def,{id})==".gdecor fromgo "..id)
        assert(gm.Format(def,{spawnId=id})==".gdecor fromgo "..id)
        assert(gm.Validate(def,{id,"group"}) and gm.Format(def,{id,"group"})==".gdecor fromgo "..id.." group")
        assert(gm.Format(def,{spawnId=id,scope="group"})==".gdecor fromgo "..id.." group")
        assert(has(gm.Complete(".gdecor fromgo "..id.." gr"),"gdecor fromgo "..id.." group"))
        assert(not gm.Validate(def,{spawnId=id,scope="all"}))
    end
    local convert=assert(gm.Find("gdecor convert"))
    assert(convert.description:find("3010") and convert.description:find("3012"))
    assert(convert.description:find(".gobject add",1,true) and def.description:find(".gobject delete",1,true))
    for _,action in ipairs({convert,def}) do
        local scope=action.args[#action.args]
        assert(action.syntax:find("[group]",1,true) and scope.name=="scope" and scope.required==false)
        assert(scope.type=="choice" and #scope.choices==1 and scope.choices[1]=="group" and not scope.default)
        for _,id in ipairs({"3067","3114","3115","3116","3017"}) do assert(action.description:find(id)) end
    end
    level=1
    assert(not CD.Find(path) and not CD.Find("gdecor convert"))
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
    local catalog={CommandDefinitions=gm}
    CreateFrame=function() return {RegisterEvent=function() end,SetScript=function() end} end
    level=3 -- The complete ledger includes administrator-only commands.
    assert(loadfile(ROOT.."/Addons/NobleNextGM/CommandDefinitions/Completeness.lua"))("NobleNextGM",catalog)
    local result=catalog.CommandDefinitionCompletenessResult
    level=2
    assert(result.ok,table.concat(result.missing,", ").." "..table.concat(result.countMismatches,", "))
    assert(result.familyCounts.gobject==62 and result.familyCounts.collection==5)
    assert(result.familyCounts.gdecor==24 and result.familyCounts.rps==53)
    for _,path in ipairs({"gobject pick","gob pick","gobject replace","gob replace radius"}) do
        assert(not gm.Find(path),path)
    end
    assert(#gm.Find("gobject near").args==1)
    assert(gm.Find("gobject set state").destructive=="db")
    assert(gm.Format("gobject delete",{42})==".gobject delete 42")
    assert(gm.Format("gobject move",{42,1,2,3,"--all-phases"})==".gobject move 42 1 2 3 --all-phases")
    assert(gm.Format("gobject group cleanup")==".gobject group cleanup")
    assert(gm.Format("gobject group cleanup",{"confirm"})==".gobject group cleanup confirm")
    assert(has(gm.Complete(".gobject blueprint member setcenter 1-42 "),"gobject blueprint member setcenter 1-42 root"))
    assert(gm.Find("collection").executable and not gm.Find("collection meshprobe").executable)
    assert(gm.Format("collection list",{"Bob"})==".collection list Bob")
    assert(gm.Format("collection remove",{123,2,"Bob"})==".collection remove 123 2 Bob")
    for _,path in ipairs({"gdecor","gdecor target","gdecor info","gdecor stock","gdecor match",
        "gdecor editgo","gdecor endgo","rps home stock","rps home items"}) do
        local def=gm.Find(path)
        assert(def and def.executable and def.requiredLevel==2 and def.destructive==false and not def.console,path)
    end
    local id="9007199254740993"
    assert(gm.Format("gdecor editgo",{spawnId=id})==".gdecor editgo "..id)
    assert(not gm.Validate("gdecor editgo",{}) and not gm.Validate("gdecor editgo",{"invalid"}))
    assert(gm.Format("gdecor endgo",{})==".gdecor endgo")
    for _,topic in ipairs({"stock","items","place","return"}) do
        local path="rps home "..topic
        assert(gm.Validate("rps home help",{topic}))
        assert(gm.Find(path).executable and not gm.Find(path).console)
        if topic=="stock" or topic=="items" then
            assert(gm.Format(path,{})=="."..path and gm.Format(path,{page=2})=="."..path.." 2")
            assert(gm.Format(path,{2})=="."..path.." 2")
            assert(not gm.Validate(path,{page="invalid"}))
        else
            assert(gm.Format(path,{itemId=id})=="."..path.." "..id)
            assert(not gm.Validate(path,{"invalid"}))
        end
    end
    assert(gm.Format("gdecor info",{id})==".gdecor info "..id)
    assert(gm.Format("gdecor stock",{0,2})==".gdecor stock 0 2")
    assert(not gm.Validate("gdecor match",{}) and gm.Validate("gdecor match",{185519}))
    assert(gm.Format("gdecor match",{185519})==".gdecor match 185519")
    assert(gm.Format("gdecor add",{123,id})==".gdecor add 123 "..id)
    assert(gm.Format("gdecor move",{id})==".gdecor move "..id)
    assert(gm.Format("gdecor move",{id,-12,5,0})==".gdecor move "..id.." -12 5 0")
    assert(gm.Format("gdecor turn",{id,-45})==".gdecor turn "..id.." -45")
    assert(gm.Format("gdecor scale",{id,"0.01"})==".gdecor scale "..id.." 0.01")
    assert(gm.Format("gdecor store",{id})==".gdecor store "..id)
    local revision="9007199254740995"
    for _,form in ipairs({"go","decor"}) do
        assert(gm.Format("gdecor convert",{id,form,revision})==".gdecor convert "..id.." "..form.." "..revision)
        local request={decorId=id,form=form,revision=revision,scope="group"}
        assert(gm.Validate("gdecor convert",request))
        assert(gm.Format("gdecor convert",request)==".gdecor convert "..id.." "..form.." "..revision.." group")
        local full="gdecor convert "..id.." "..form.." "..revision
        assert(has(gm.Complete(full.." "),full.." group"))
        request.scope="all"
        assert(not gm.Validate("gdecor convert",request))
    end
    assert(not gm.Validate("gdecor convert",{id,"other",revision}))
    assert(not gm.Validate("gdecor convert",{id,"go"}))
    for _,path in ipairs({"gdecor return","gdecor bring"}) do
        assert(gm.Format(path,{id,revision})=="."..path.." "..id.." "..revision)
        assert(not gm.Validate(path,{id}))
    end
    for _,path in ipairs({"collection add","collection remove","gdecor add","gdecor move",
        "gdecor turn","gdecor scale","gdecor store","gdecor convert","gdecor fromgo","gdecor return","gdecor bring",
        "rps home place","rps home return"}) do
        local def=gm.Find(path)
        assert(def and def.requiredLevel==2 and def.destructive=="db" and #def.examples==0,path)
        assert(not gm.Validate(path,{}) and not gm.CanRun(def,{}),path)
    end
    assert(gm.Find("gob check") and gm.Find("gob check").key=="gobject check")
    assert(gm.Find("pet say").owner==basic.owner and gm.Find("pet say").requiredLevel==1)
    loadCatalogs("NobleNextDM",dm);loadCatalogs("NobleNextGM",gm)
    assert(CD.Count()==count,"repeated catalog loads cannot duplicate commands")
    assert(has(gm.GetRoots(),"rps") and not has(gm.GetRoots(),"nnhousing"))
    level=1
    assert(CD.Count()==34 and CD.Find("pet say") and not CD.Find("gobject add"))
    assert(not CD.Find("collection") and not CD.Find("gdecor") and not CD.Find("gdecor move"))
    assert(not CD.Find("gdecor match") and not CD.Find("gdecor editgo") and not CD.Find("rps home place"))
else error("unknown mode "..tostring(MODE)) end
