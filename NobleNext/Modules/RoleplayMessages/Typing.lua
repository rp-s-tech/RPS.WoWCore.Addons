local _, ns = ...
local modes = { SAY = "common", EMOTE = "emote", YELL = "yell", RAID_WARNING = "ad" }
local active, renewed, elapsed = nil, 0, 0
local inWorld = false
local hooked = setmetatable({}, { __mode = "k" })

local function send(mode, action)
    local target = UnitName("player")
    if not target or (issecretvalue and issecretvalue(target)) or type(SendChatMessage) ~= "function" then return false end
    SendChatMessage(".rps chat " .. mode .. " " .. action, "WHISPER", nil, target)
    return true
end

local function stop()
    if active then
        send(active, "off")
        active = nil
    end
end

local function classify(box)
    if not box:IsShown() or not box:HasFocus() then return nil end
    local text = box:GetText() or ""
    if text:match("^%s*$") or text:match("^%s*%.") then return nil end
    -- Before native slash parsing runs, /ор still carries the old chatType.
    if text:match("^/ор%s+%S") or text:match("^/rw%s+%S") then return "ad" end
    if text:match("^%s*/") then return nil end
    return modes[box:GetAttribute("chatType")]
end

local function update()
    if not inWorld then return end
    local nextMode
    for _, name in ipairs(CHAT_FRAMES or {}) do
        local box = _G[name .. "EditBox"]
        if box then
            if not hooked[box] then
                hooked[box] = true
                for _, script in ipairs({ "OnHide", "OnEditFocusLost", "OnEnterPressed", "OnEscapePressed" }) do
                    box:HookScript(script, stop)
                end
            end
            nextMode = classify(box) or nextMode
        end
    end
    local now = GetTime()
    if nextMode ~= active then
        stop()
        if nextMode and send(nextMode, "on") then active, renewed = nextMode, now end
    elseif active and now - renewed >= 10 then
        if send(active, "on") then renewed = now end
    end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_LEAVING_WORLD")
frame:SetScript("OnEvent", function(_, event)
    inWorld = event == "PLAYER_ENTERING_WORLD"
    stop()
    if event == "PLAYER_ENTERING_WORLD" then
        for _, mode in pairs(modes) do send(mode, "off") end
    end
end)
-- Polling also covers newly created chat windows and native chatType changes,
-- without replacing Blizzard's protected editor scripts or sending message text.
frame:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed >= 0.2 then elapsed = 0; update() end
end)
ns.ChatTyping = { Classify = classify, Update = update, Stop = stop }
