-- Public, presentation-only recipient of the existing AIO storyline callback.
-- Sending controls remain in the access-gated NobleNextDM Master module.
--
-- 12.1.5 removed the global TalkingHeadFrame_PlayCurrent API, so the public
-- callback keeps its historical signature but renders an addon-owned banner.
-- The banner is themed through NobleNextLib when available; the chat copy is
-- always emitted so a storyline reply is never lost to presentation errors.
local _, ns = ...

_G.NobleNextMaster = _G.NobleNextMaster or {}

local FRAME_NAME = "NobleNextRoleplayMessageFrame"
local BANNER_WIDTH = 480
local MIN_SECONDS, MAX_SECONDS = 6, 14

local state = {
    frame = nil,
    timer = nil,
    generation = 0,
}

local function colorText(name, text)
    if ns and type(ns.Color) == "function" then
        local ok, value = pcall(ns.Color, name, text)
        if ok and type(value) == "string" then
            return value
        end
    end
    return tostring(text or "")
end

-- Durable copy: the frame is cosmetic, chat is the fallback that always works.
local function emitChat(speaker, text)
    local line = colorText("gold", "[" .. speaker .. "] ") .. text
    local chat = _G.DEFAULT_CHAT_FRAME
    if chat and type(chat.AddMessage) == "function" then
        local ok = pcall(chat.AddMessage, chat, line)
        if ok then
            return true
        end
    end
    if type(print) == "function" then
        print(line)
        return true
    end
    return false
end

local function cancelHide()
    local timer = state.timer
    state.timer = nil
    if timer and type(timer.Cancel) == "function" then
        pcall(timer.Cancel, timer)
    end
end

local function hideBanner()
    cancelHide()
    local frame = state.frame
    if frame and frame.Hide then
        frame:Hide()
    end
end

local function messageDuration(text)
    local seconds = math.floor(MIN_SECONDS + (#text / 60))
    if seconds < MIN_SECONDS then seconds = MIN_SECONDS end
    if seconds > MAX_SECONDS then seconds = MAX_SECONDS end
    return seconds
end

local function scheduleHide(duration)
    cancelHide()
    state.generation = state.generation + 1
    local generation = state.generation
    if not (C_Timer and C_Timer.NewTimer) then
        return
    end
    state.timer = C_Timer.NewTimer(duration, function()
        -- A newer reply cancels this timer; the generation guard also protects
        -- against clients that deliver an already-cancelled timer.
        if generation ~= state.generation then
            return
        end
        state.timer = nil
        local frame = state.frame
        if frame and frame.Hide then
            frame:Hide()
        end
    end)
end

local function buildBanner()
    if state.frame then
        return state.frame
    end
    if type(CreateFrame) ~= "function" then
        return nil
    end
    local parent = _G.UIParent
    if not parent then
        return nil
    end
    local ok, frame = pcall(CreateFrame, "Frame", FRAME_NAME, parent, "BackdropTemplate")
    if not ok or not frame then
        return nil
    end
    if frame.SetSize then frame:SetSize(BANNER_WIDTH, 96) end
    frame:SetPoint("BOTTOM", parent, "BOTTOM", 0, 190)
    if frame.SetFrameStrata then frame:SetFrameStrata("DIALOG") end
    if frame.SetClampedToScreen then frame:SetClampedToScreen(true) end
    if frame.EnableMouse then frame:EnableMouse(true) end
    if frame.Hide then frame:Hide() end

    local Theme = ns and ns.NNL and ns.NNL.Theme
    if Theme and type(Theme.Apply) == "function" then
        pcall(Theme.Apply, frame, "window")
    end

    local speakerLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    speakerLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, -12)
    speakerLabel:SetPoint("RIGHT", frame, "RIGHT", -96, 0)
    speakerLabel:SetJustifyH("LEFT")
    local gold = ns and ns.COLORS and ns.COLORS.goldRaw
    if gold and speakerLabel.SetTextColor then
        speakerLabel:SetTextColor(gold.r, gold.g, gold.b)
    end
    frame.speaker = speakerLabel

    local body = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    body:SetPoint("TOPLEFT", speakerLabel, "BOTTOMLEFT", 0, -6)
    body:SetPoint("RIGHT", frame, "RIGHT", -18, 0)
    body:SetJustifyH("LEFT")
    if body.SetWordWrap then body:SetWordWrap(true) end
    frame.body = body

    local close = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    close:SetSize(74, 22)
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -10, -10)
    if close.SetText then close:SetText("Закрыть") end
    close:SetScript("OnClick", hideBanner)
    frame.close = close

    frame:SetScript("OnHide", cancelHide)

    state.frame = frame
    return frame
end

local function showBanner(speaker, text)
    local frame = buildBanner()
    if not frame then
        return false
    end
    frame.speaker:SetText(speaker)
    frame.body:SetText(text)
    local textHeight = 0
    if frame.body.GetStringHeight then
        local ok, value = pcall(frame.body.GetStringHeight, frame.body)
        if ok and type(value) == "number" then
            textHeight = value
        end
    end
    local height = 96
    if textHeight + 62 > height then
        height = textHeight + 62
    end
    frame:SetHeight(height)
    frame:Show()
    scheduleHide(messageDuration(text))
    return true
end

function _G.NobleNextMaster.OnTalkingHead(line, unitName, creator)
    if line == nil then
        return
    end
    local text = tostring(line)
    if text:match("^%s*$") then
        return
    end
    local speaker = tostring(unitName or "NPC")
    -- Presentation is best-effort; the chat copy below is the durable fallback.
    pcall(showBanner, speaker, text)
    emitChat(speaker, text)
end
