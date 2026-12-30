local frames,inserted,sent,errors,subscriptions,prints={},{},{},{},{},{}
local level,shift,chatAvailable=2,false,true
local function node(kind,name,parent)
    local f={kind=kind,name=name,parent=parent,width=270,height=100,scroll=0,scripts={},points={},text=""}
    frames[#frames+1]=f
    function f:SetAllPoints() end
    function f:SetPoint(...) self.points[#self.points+1]={...} end
    function f:ClearAllPoints() self.points={} end
    function f:SetSize(w,h) self.width,self.height=w,h end
    function f:SetWidth(w) self.width=w end
    function f:SetHeight(h) self.height=h end
    function f:SetEnabled(value) self.enabled=value end
    function f:GetWidth() return self.width end
    function f:GetHeight() return self.height end
    function f:GetParent() return self.parent end
    function f:GetObjectType() return self.kind end
    function f:SetText(text)
        self.text=text
        if self.kind=="EditBox" and self.scripts.OnTextChanged then self.scripts.OnTextChanged(self) end
    end
    function f:GetText() return self.text end
    function f:SetWordWrap(value) self.wordWrap=value end
    function f:SetMaxLines(value) self.maxLines=value end
    function f:GetStringHeight() return 80 end
    function f:SetScript(event,fn) self.scripts[event]=fn end
    function f:GetScript(event) return self.scripts[event] end
    function f:HookScript(event,fn)
        local previous=self.scripts[event]
        self.scripts[event]=function(...) if previous then previous(...) end;fn(...) end
    end
    function f:SetScrollChild(child) self.child=child end
    function f:SetVerticalScroll(value) self.scroll=value end
    function f:GetVerticalScroll() return self.scroll end
    function f:Hide() self.shown=false end
    function f:Show() self.shown=true;if self.scripts.OnShow then self.scripts.OnShow(self) end end
    function f:SetShown(value) if value then self:Show() else self:Hide() end end
    function f:CreateFontString() return node("FontString",nil,self) end
    for _,key in ipairs({"SetTextColor","SetJustifyH","SetJustifyV","SetNonSpaceWrap","ClearFocus"}) do f[key]=function() end end
    return f
end
CreateFrame=node
C_Timer={After=function() end}
IsShiftKeyDown=function() return shift end
local ns={modules={},modulesByTitle={},COLORS={goldRaw={r=1,g=.82,b=0}},Util={}}
ns.Access={Allows=function(minimum) return level and level>=minimum or false end}
local lib={Runtime=ns,Scroll={},Theme={Apply=function(frame,preset) frame.preset=preset end}}
LibStub=function(name) assert(name=="NobleNextLib-1.0");return lib end
for _,file in ipairs({"Core/Util.lua","Core/CommandDefinitions.lua","Scroll/List.lua"}) do
    assert(loadfile(ROOT.."/Addons/NobleNextLib/"..file))()
end
local registry=ns.CommandDefinitions
local definitions=registry.ForOwner("NobleNextGM",2)
-- Use the shipping catalog, including its optional argument defaults. Limit
-- the view to two commands so the actual rendered rows are easy to exercise.
assert(loadfile(ROOT.."/Addons/NobleNextGM/CommandDefinitions/GObject.lua"))("NobleNextGM",{
    CommandDefinitions={RegisterMany=function(entries)
        for _,entry in ipairs(entries) do
            local path=table.concat(entry.path," ")
            if path=="gobject near" or path=="gobject delete" then definitions.Register(entry) end
        end
    end},
})
local longDescription=definitions.Find("gobject near").description
assert(#longDescription>60 and longDescription:find("ближайших",1,true))
definitions.Register({path="staff secret",syntax=".staff secret",description="Только администратор.",requiredLevel=3,destructive=false,executable=true})
ns.CommandDefinitions=definitions
ns.VirtualList={Create=lib.Scroll.CreateVirtualList}
ns.CreateNGSection=function(parent,text) local f=node("Frame",nil,parent);f.text=text;return f end
ns.CreateNGLabel=function(parent,text) local f=node("FontString",nil,parent);f:SetText(text);return f end
ns.CreateNGEditBox=function(parent,name,w,h) local f=node("EditBox",name,parent);f:SetSize(w,h);return f end
ns.CreateNGButton=function(parent,text,w,h) local f=node("Button",nil,parent);f:SetText(text);f:SetSize(w,h);return f end
ns.Color=function(_,text) return text end
ns.PrintError=function(text) errors[#errors+1]=text end
ns.Print=function(text) prints[#prints+1]=text end
ns.RunGmCommand=function(text) sent[#sent+1]=text;return true end
ns.EnqueueCommand=ns.RunGmCommand
ns.Util.InsertTextIntoChat=function(text)
    if not chatAvailable then return false end
    inserted[#inserted+1]=text;return true
end
ns.Subscribe=function(event,key,fn) subscriptions[event..key]=fn end
-- Mirror NobleNext_Core: modules are stored by stable id, titles are aliases in
-- modulesByTitle. A title-keyed shortcut here would hide the production bug.
local MODULE_IDS={["Команды"]="commands"}
ns.RegisterModule=function(nameOrSpec,init)
    local title,id
    if type(nameOrSpec)=="table" then
        id,title=nameOrSpec.id,nameOrSpec.title or nameOrSpec.id
    else
        title=nameOrSpec
        id=MODULE_IDS[title] or tostring(title):gsub("%s+","_"):lower()
    end
    local module={id=id,title=title,init=init}
    ns.modules[id]=module
    ns.modulesByTitle[title]=id
    if type(nameOrSpec)=="string" then ns.modulesByTitle[nameOrSpec]=id end
    return module
end
ns.ShowModule=function(key)
    local id=ns.modulesByTitle[key] or key
    local module=assert(ns.modules[id],"module not found: "..tostring(key))
    module.frame:Show()
end
assert(loadfile(ROOT.."/Addons/NobleNextGM/GM/Commands/Browser.lua"))("NobleNextGM",ns)
assert(ns.modules.commands and ns.modulesByTitle["Команды"]=="commands" and ns.modules["Команды"]==nil,
    "modules are keyed by id, never by title")
local module=ns.modules.commands
module.frame=module.init(node("Frame"))
assert(#sent==0 and #inserted==0,"building the browser must not insert or execute commands")
module.frame:Show()
local function button(text)
    for _,frame in ipairs(frames) do if frame.kind=="Button" and frame.text==text then return frame end end
    error("button missing: "..text)
end
local function row(name)
    for _,frame in ipairs(frames) do
        if frame.kind=="Button" and frame.fs and frame.fs.text:find(name,1,true)==1 then return frame end
    end
    error("row missing: "..name)
end
local near,destructive=row("gobject near"),row("gobject delete")
local function click(frame) frame:GetScript("OnClick")(frame,"LeftButton") end

if MODE=="presentation" then
    assert(near.height==38 and destructive.height==38,"actual virtual list rows must accommodate two text lines")
    for _,frame in ipairs({near,destructive}) do
        assert(frame.fs.wordWrap==false and frame.fs.maxLines==1)
        assert(frame.sub.wordWrap==false and frame.sub.maxLines==1)
    end
    assert(near.sub:GetText()==longDescription,"full UTF-8 description must reach FontString without byte truncation")
    assert(near.fs:GetText()=="gobject near" and destructive.fs:GetText():find("*",1,true))
    click(near)
    assert(near.preset=="rowSelected" and destructive.preset=="row")
    assert(button("Выполнить").enabled and button("Выполнить").shown)
    click(destructive)
    assert(near.preset=="row" and destructive.preset=="rowSelected")
    assert(button("Выполнить").enabled == false and not button("Выполнить").shown)
    click(near)
    assert(button("Выполнить").enabled and button("Выполнить").shown)
    assert(#inserted==0 and #sent==0,"plain click selects details only")
    local fullDetail=false
    for _,frame in ipairs(frames) do if frame.kind=="FontString" and frame.text:find(longDescription,1,true) then fullDetail=true end end
    assert(fullDetail,"full description must remain available in command details")
elseif MODE=="insert" then
    click(near);click(button("Вставить в чат"))
    assert(inserted[1]==".gobject near [distance]" and #sent==0)
    click(button("Вставить шаблон"))
    assert(inserted[2]==inserted[1] and #sent==0)
    shift=true;click(near)
    assert(inserted[3]==inserted[1] and #sent==0,"Shift+click must never execute even a safe command")
    click(destructive)
    assert(inserted[4]==".gobject delete <guid> [--all-phases]" and #sent==0)
    chatAvailable=false
    local beforeErrors,beforePrints=#errors,#prints
    click(button("Вставить шаблон"))
    assert(#inserted==4 and #sent==0 and #errors==beforeErrors+1 and #prints==beforePrints,
        "failed chat activation must report failure without execution or false success")
elseif MODE=="execute" then
    click(near);click(button("Выполнить"))
    assert(#sent==1 and sent[1]==".gobject near 10" and #inserted==0,
        "explicit execution must use the catalog default, never syntax placeholders")
    click(destructive);click(button("Выполнить"))
    assert(#sent==1,"destructive and required-argument commands remain blocked")
    click(near)
    local invalidFormatters={
        function() return nil end,function() return false end,function() return {} end,
        function() return "" end,function() return "   " end,function() return "." end,
        function() error("formatter unavailable") end,
    }
    for _,format in ipairs(invalidFormatters) do
        ns.CommandDefinitions={Find=definitions.Find,Format=format}
        local beforeErrors=#errors
        click(button("Выполнить"))
        assert(#sent==1 and #errors==beforeErrors+1,"invalid formatter result must report failure without sending")
    end
    ns.CommandDefinitions={Find=definitions.Find}
    click(button("Выполнить"));assert(#sent==1,"missing formatter cannot fall back to sending syntax")
elseif MODE=="access" then
    click(near)
    level=1
    -- Old visible controls/captured rows must recheck access even before refresh.
    click(button("Вставить в чат"));click(button("Вставить шаблон"));click(button("Выполнить"))
    shift=true;click(near)
    assert(#inserted==0 and #sent==0,"revoked GM access must block stale callbacks")
    subscriptions["ACCESS_CHANGEDgm.command-browser"]()
    assert(not near.shown and not destructive.shown,"revocation must clear privileged list rows")
    assert(ns.ShowCommandsBrowser("gobject")==false)
    level=2;subscriptions["ACCESS_CHANGEDgm.command-browser"]()
    -- ShowCommandsBrowser must resolve ns.modules["commands"], never the title.
    -- Suppressing OnShow proves the filter is applied by the id-keyed branch and
    -- not by the title-keyed fallback that only stashes Ui._pendingFilter.
    local moduleOnShow=module.frame.scripts.OnShow
    module.frame.scripts.OnShow=function() end
    assert(ns.ShowCommandsBrowser("gobject")==true)
    local searchBox
    for _,frame in ipairs(frames) do
        if frame.kind=="EditBox" and frame.name=="CmdBrowserSearch" then searchBox=frame end
    end
    assert(searchBox and searchBox:GetText()=="gobject","search filter must reach the real module")
    module.frame.scripts.OnShow=moduleOnShow
    module.frame:Show()
    shift=true;click(row("gobject near"))
    assert(#inserted==1 and #sent==0,"restored access allows editing, without implicit execution")
else
    error("unknown scenario: "..tostring(MODE))
end
