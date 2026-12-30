-- A GO's normal use packet opens the server menu. For decor the client
-- provides an exact Housing GUID via hover, or via a short native inspection.
-- Never use the cursor's model name, a template ID or the nearest placement.
local _, ns = ...
local events = CreateFrame("Frame")
local down, inspection, restore, rejected
local owned, gear, elapsed, nextTry = false, false, 0, 0
local function read(api, method, ...)
    if not api or type(api[method]) ~= "function" then return end
    local ok, value = pcall(api[method], ...)
    if ok and not (issecretvalue and issecretvalue(value)) then return value end
end

local function worldFocus()
    local frames = read(_G, "GetMouseFoci")
    if type(frames) ~= "table" or (canaccesstable and not canaccesstable(frames)) then return false end
    local first = frames[1]
    return not first or first == WorldFrame or first == HousingInspectModeManagerFrame
end

local function validPlot()
    if not ns.WorldSettingsActive() or (InCombatLockdown and InCombatLockdown()) then return end
    if ns.WorldSelectionMask and ns.WorldSelectionMask() == 0 then return end
    local p = ns.Properties
    if not p or not p.WorldWorkshopState then return end
    local s = p.WorldWorkshopState()
    if not s.inside and s.serial and not s.busy and (s.mode == "personal" or s.mode == "service") then return s end
end

-- A private read-only WMO surface carries the spawn GUID in the low 47
-- bits. Keep its namespace separate from every writable placement ID.
local function hit(guid, name)
    local mask = ns.WorldSelectionMask and ns.WorldSelectionMask() or 3
    if type(guid) == "string" and not (issecretvalue and issecretvalue(guid)) then
        local hex = guid:match("^Housing%-1%-%d+%-%d+%-6[Ff][Ff][Ff]([89a-fA-F]%x+)$")
        if hex and #hex == 12 then
            if mask < 2 then return end
            local spawn = (tonumber(hex:sub(1,6),16) - 0x800000) * 16777216 + tonumber(hex:sub(7),16)
            local key = ("go:%.0f"):format(spawn)
            if spawn > 0 and (not ns.CanPickWorldPlacement or ns.CanPickWorldPlacement(key)) then return key end
            return
        end
    end
    -- The inspector sometimes only exposes a GUID. Unknown classes must be
    -- resolved by the server, never by substituting the nearest model.
    if type(name) == "string" and not (issecretvalue and issecretvalue(name)) then
        local extension = name:lower():match("%.([%w]+)$")
        if (mask == 1 and extension == "wmo") or (mask == 2 and extension == "m2") then return end
    end
    local id = ns.Properties.WorldPlacementID(guid)
    if id and (not ns.CanPickWorldPlacement or ns.CanPickWorldPlacement(id)) then return id end
end

local function openHit(id)
    local spawn = id:match("^go:(%d+)$")
    if not spawn then return ns.OpenWorldDecorContext(id) end
    local state = validPlot()
    if state and not state.active then
        ns.CloseWorldContext()
        ns.RunGmCommand(".gdecor pickgo " .. spawn)
    end
end

local function hover()
    local info = read(C_HousingDecor, "GetHoveredDecorInfo")
    if type(info) == "table" and (not canaccesstable or canaccesstable(info)) then
        if type(info.decorGUID) == "string" then return hit(info.decorGUID, info.name) end
    end
    if read(C_HousingInspectMode, "IsHoveringDecor") then
        return hit(read(C_HousingInspectMode, "GetHoveredDecorGUID"))
    end
end

local function stopHover()
    if gear then
        read(_G, "ResetCursor")
        gear = false
    end
    ns.ShowWorldHover(nil)
    if owned then
        owned = false
        if read(C_HousingInspectMode, "IsInInspectMode") then read(C_HousingInspectMode, "ExitInspectMode") end
    end
end

-- Housing draws its own outline even if the addon hides its cursor. Drop
-- only our inspection on a rejected hit, and don't reacquire the same hit
-- every 50 ms while the cursor and camera are still.
local function rejectHover()
    local x,y = GetCursorPosition()
    rejected = {x=x, y=y, facing=read(_G,"GetPlayerFacing"), zoom=read(_G,"GetCameraZoom")}
    stopHover()
end

local function unchangedHit()
    if not rejected then return false end
    local x,y = GetCursorPosition()
    if x == rejected.x and y == rejected.y and rejected.facing == read(_G,"GetPlayerFacing")
        and rejected.zoom == read(_G,"GetCameraZoom") and (read(_G,"GetUnitSpeed","player") or 0) == 0 then
        return true
    end
    rejected = nil
    return false
end

local function nativeTarget()
    return read(_G, "UnitExists", "mouseover") or read(C_TooltipInfo, "GetWorldCursor")
end

local function placing()
    return read(C_HousingDecor, "IsPreviewState") or read(C_HousingDecor, "IsDecorSelected")
end

-- Only sample while settings are enabled. Inspection lets the client perform
-- the mesh hit test and draw its own outline; no server query on mouse move.
local function feedback(_, dt)
    elapsed = elapsed + dt
    if elapsed < .05 then return end
    elapsed = 0
    local s = validPlot()
    if not s or (ns.HasWorldPickTargets and not ns.HasWorldPickTargets())
        or down or inspection or not worldFocus() or read(_G, "IsMouseButtonDown")
        or read(_G, "SpellIsTargeting") or read(_G, "GetCursorInfo")
        or (s.active and placing()) or (not s.active and nativeTarget()) then return stopHover() end
    if s.active then
        if owned then stopHover() end
    else
        if unchangedHit() then return end
        local inspecting = read(C_HousingInspectMode, "IsInInspectMode")
        if not inspecting then owned = false end
        -- The optional Blizzard inspect UI takes over clicks and opens its
        -- own catalog. Preserve the player's mode when that UI is loaded.
        if inspecting == false and not HousingInspectModeManagerFrame and GetTime() >= nextTry then
            read(C_HousingInspectMode, "EnterInspectMode")
            owned = read(C_HousingInspectMode, "IsInInspectMode") == true
            if not owned then nextTry = GetTime() + 1 end
        end
        if not owned then return stopHover() end
    end
    local id = hover()
    if not id and owned and read(C_HousingInspectMode, "IsHoveringDecor") then return rejectHover() end
    if id then
        if not gear then gear = read(_G, "SetCursor", "INTERACT_CURSOR") == true end
    elseif gear then
        read(_G, "ResetCursor")
        gear = false
    end
    ns.ShowWorldHover(id, s.active)
end

local function watch(enabled)
    events:SetScript("OnUpdate", enabled and feedback or nil)
    if not enabled then stopHover() end
end

local function finishInspect()
    if not inspection then return end
    inspection = nil
    if read(C_HousingInspectMode, "IsInInspectMode") then read(C_HousingInspectMode, "ExitInspectMode") end
end

function ns.CancelWorldPick()
    down = nil
    finishInspect()
end

function ns.WorldPickTargetsChanged()
    rejected = nil
    if not ns.HasWorldPickTargets() then
        ns.CancelWorldPick()
        stopHover()
    elseif owned and read(C_HousingInspectMode, "IsHoveringDecor") and not hover() then
        rejectHover()
    end
end

local function samePoint(click)
    local x,y = GetCursorPosition()
    return math.abs(x-click.x) <= 5 and math.abs(y-click.y) <= 5
end

local function samePlot(click)
    local s = validPlot()
    return s and s.serial == click.serial and s.mode == click.mode and s.active == click.active
end

local function sample(click, final)
    if click ~= inspection then return end
    if not read(C_HousingInspectMode, "IsInInspectMode") or not samePlot(click) or not samePoint(click)
        or not worldFocus() then return finishInspect() end
    local id = hover()
    if not id and not final then return end
    finishInspect()
    if id then openHit(id) end
end

local function begin()
    if not worldFocus() then return end
    local s = validPlot()
    if not s then return end
    if s.active then
        -- Right click cancels an active placement or clears the gizmo.
        -- Do not also open a card for whatever was behind that preview.
        if placing() then return end
    end
    local x,y = GetCursorPosition()
    if not s.active and nativeTarget() then
        down = {x=x, y=y, time=GetTime(), facing=read(_G,"GetPlayerFacing"), native=true,
            dismiss=ns.WorldContextDismissal and ns.WorldContextDismissal(),
            serial=s.serial, mode=s.mode, active=s.active}
        return
    end
    if ns.HasWorldPickTargets and not ns.HasWorldPickTargets() then return end
    if not s.active and unchangedHit() then return end
    down = {x=x, y=y, time=GetTime(), facing=read(_G,"GetPlayerFacing"), id=hover(),
        serial=s.serial, mode=s.mode, active=s.active}
end

local function release()
    local click = down
    down = nil
    if not click or GetTime()-click.time > .36 or not samePoint(click) or not worldFocus()
        or not samePlot(click) then return end
    local facing = read(_G,"GetPlayerFacing")
    if facing and click.facing and math.abs(facing-click.facing) > .005 then return end
    if click.native then
        if click.dismiss then click.dismiss() end
        return
    end
    if click.id then
        local id = hover()
        if not id or id == click.id then openHit(click.id) end
        return
    end
    if click.active or read(C_HousingInspectMode, "IsInInspectMode") ~= false
        or read(C_TooltipInfo, "GetWorldCursor") or read(_G, "UnitExists", "mouseover") then return end
    -- In 70575 the inspector obtains the hit on the following render frame.
    -- Only leave an inspection opened here. Never close the player's own mode.
    inspection = click
    C_Timer.After(.18, function() sample(click, true) end)
    read(C_HousingInspectMode, "EnterInspectMode")
    C_Timer.After(0, function() sample(click, false) end)
    C_Timer.After(.06, function() sample(click, false) end)
end

events:RegisterEvent("HOUSING_INSPECT_MODE_DECOR_HOVERED_CHANGED")
events:RegisterEvent("GLOBAL_MOUSE_DOWN")
events:RegisterEvent("GLOBAL_MOUSE_UP")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_LEAVING_WORLD")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("HOUSE_PLOT_ENTERED")
events:RegisterEvent("HOUSE_EDITOR_MODE_CHANGED")
events:RegisterEvent("HOUSE_PLOT_EXITED")
events:RegisterUnitEvent("UNIT_AURA", "player")
events:SetScript("OnEvent", function(_, event, button, reload)
    if event == "HOUSING_INSPECT_MODE_DECOR_HOVERED_CHANGED" then
        if owned and read(C_HousingInspectMode, "IsHoveringDecor") and not hover() then rejectHover() end
    elseif event == "GLOBAL_MOUSE_DOWN" then
        ns.CancelWorldPick()
        if button == "RightButton" then begin() end
        stopHover()
    elseif event == "GLOBAL_MOUSE_UP" then
        if button == "RightButton" then release() end
    elseif event == "PLAYER_ENTERING_WORLD" then
        watch(ns.WorldSettingsActive())
        restore = nil
        if reload then
            local request = {}
            restore = request
            C_Timer.After(1, function()
                if restore ~= request then return end
                restore = nil
                if ns.WorldSettingsActive() then ns.Properties.RestoreWorldContext() end
            end)
        end
    elseif event == "HOUSE_EDITOR_MODE_CHANGED" then
        rejected = nil
        ns.CancelWorldPick()
        stopHover()
        C_Timer.After(0, ns.RefreshWorldContext)
    elseif event == "PLAYER_REGEN_ENABLED" or event == "HOUSE_PLOT_ENTERED" then
        watch(ns.WorldSettingsActive())
    elseif event == "UNIT_AURA" and ns.WorldSettingsActive() then
        watch(true)
    else
        rejected = nil
        watch(false)
        if event ~= "UNIT_AURA" then restore = nil end
        ns.CancelWorldPick()
        ns.CloseWorldContext()
    end
end)
