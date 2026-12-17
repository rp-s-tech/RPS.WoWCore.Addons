-- Shared extension ownership and dependency-aware loading. Rights are enforced by
-- the server; the client loads every package immediately and only hides staff
-- UI by default through NobleNext module visibility settings.
-- The library stays passive until the NobleNext shell calls AttachShell().
local ns = LibStub("NobleNextLib-1.0").Runtime
if ns.Extensions then return end
local Extensions = {}; ns.Extensions = Extensions
local packages = {
    { name="NobleNextDM", minimum=1, dependencies={"NobleNext"} },
    { name="NobleNextGM", minimum=2, dependencies={"NobleNext","NobleNextDM"} },
}
local known, namespaces, loaded, failures = {}, {}, {}, {}
for _, package in ipairs(packages) do known[package.name] = package end
local loading, attached, reporting = false, false, false

function Extensions.GetPackages()
    local result = {}
    for _, package in ipairs(packages) do
        local dependencies = {}
        for i, dependency in ipairs(package.dependencies) do dependencies[i] = dependency end
        result[#result+1] = {name=package.name, minimum=package.minimum, dependencies=dependencies}
    end
    return result
end

function Extensions.GetStatus()
    local result = {}
    for _, package in ipairs(packages) do
        local state = loaded[package.name] and "loaded"
            or failures[package.name] and "load_failed" or "not_loaded"
        result[#result+1] = {name=package.name,minimum=package.minimum,loaded=loaded[package.name]==true,
            allowed=true,state=state,reason=failures[package.name]}
    end
    return result
end

-- Handlers keep their identity so shared slash/prefix registries stay idempotent.
-- No client-side level check runs here: an ordinary player simply never sees the
-- staff entry points, and the server rejects anything they trigger.
local function guard(fn)
    assert(type(fn)=="function", "Extension handler must be a function")
    return fn
end

function ns.InitializeExtension(private, addonName, minimum)
    local package = known[addonName]
    assert(type(private)=="table" and package and package.minimum==minimum, "Invalid NobleNext extension")
    if namespaces[addonName] then
        assert(namespaces[addonName]==private, "NobleNext extension already has a namespace: " .. addonName)
        return private
    end
    assert(not rawget(private,"_extensionReady"), "NobleNext namespace is already owned")
    assert(ns.CommandDefinitions and ns.CommandDefinitions.ForOwner, "Shared command registry is missing")
    local commandDefinitions = ns.CommandDefinitions.ForOwner(addonName, minimum)
    namespaces[addonName] = private
    rawset(private,"_extensionReady",true)
    rawset(private,"AddonIdentity",addonName)
    setmetatable(private,{__index=ns,__newindex=ns})
    rawset(private,"Guard",guard)
    rawset(private,"CommandDefinitions",commandDefinitions)
    -- requiredLevel/owner stay on every registration: requiredLevel >= 1 is the
    -- marker the shell and settings use to classify GM/DM functionality.
    rawset(private,"RegisterModule",function(spec, init, tooltip)
        return ns.RegisterModule(spec,init,tooltip,minimum,addonName)
    end)
    rawset(private,"RegisterQuickAction",function(spec)
        return ns.RegisterQuickAction(spec,minimum,addonName)
    end)
    rawset(private,"RegisterSlashCommand",function(key,handler,aliases)
        return ns.RegisterSlashCommand(key,guard(handler),aliases)
    end)
    for _,key in ipairs({"SendGmWhisper","RunGmCommand","AIOHandle","ShowModule"}) do
        rawset(private,key,function(...) return ns[key](...) end)
    end
    rawset(private,"EnqueueCommand",function(command,opts)
        local copy={}
        for key,value in pairs(opts or {}) do copy[key]=value end
        copy.requiredLevel=math.max(minimum,tonumber(copy.requiredLevel) or 0)
        return ns.EnqueueCommand(command,copy)
    end)
    rawset(private,"GetAIO",function()
        return ns.GetAIO()
    end)
    rawset(private,"RegisterAddonPrefix",function(prefix,handler,opts)
        return ns.RegisterAddonPrefix(prefix,guard(handler),opts)
    end)
    return private
end

function Extensions.IsLoading()
    return loading == true
end

function Extensions.LoadAllowed()
    if not attached or loading then return false end
    local load = C_AddOns and C_AddOns.LoadAddOn
    if not load then
        for _,package in ipairs(packages) do failures[package.name]="load_api_unavailable" end
        return false
    end
    loading = true
    local loadedAny = false
    for _,package in ipairs(packages) do
        if not loaded[package.name] then
            local dependenciesReady = true
            for _,dependency in ipairs(package.dependencies) do
                if known[dependency] and not loaded[dependency] then
                    dependenciesReady = false; failures[package.name]="dependency: "..dependency
                end
            end
            if dependenciesReady then
                local ok, success, reason = pcall(load,package.name)
                if ok and success then
                    loaded[package.name] = true
                    failures[package.name] = nil
                    loadedAny = true
                elseif ns.PrintError and reporting then
                    local failure=tostring(ok and reason or success)
                    if failures[package.name]~=failure then
                        ns.PrintError("Не загружен " .. package.name .. ": " .. failure .. ". /nn status - диагностика.")
                    end
                    failures[package.name]=failure
                else
                    failures[package.name]=tostring(ok and reason or success)
                end
            end
        end
    end
    loading = false
    if loadedAny then
        if ns.ApplyAccessVisibility then ns.ApplyAccessVisibility() end
        if ns.Emit then
            ns.Emit("MODULES_VISIBILITY_CHANGED")
            ns.Emit("QUICK_ACTIONS_CHANGED")
        end
    end
    return true
end

function Extensions.AttachShell()
    assert(_G.NobleNextAPI==ns, "NobleNext shell must own the shared runtime")
    if attached then return end
    attached = true
    -- Load both packages immediately instead of waiting for a server role
    -- confirmation. Loading is idempotent; failures are retried on login/world
    -- entry (LoadAddOn is not permitted during the initial addon load) and when
    -- combat ends so a disabled-at-startup package can still appear. The first
    -- attempt is silent: only post-login failures are worth reporting.
    Extensions.LoadAllowed()
    local retryFrame=CreateFrame("Frame")
    retryFrame:RegisterEvent("PLAYER_LOGIN")
    retryFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
    retryFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
    retryFrame:SetScript("OnEvent",function(_, event)
        if event=="PLAYER_LOGIN" or event=="PLAYER_ENTERING_WORLD" then reporting=true end
        Extensions.LoadAllowed()
    end)
end
