-- Runtime harness for the UnlimitedChatMessage integration and the UTF-8
-- speech chunking contract. Loaded by test_ucm_integration_runtime.py; it never
-- touches a live game, database or installation.
--
-- Layer 1 -- Addons/NobleNextLib/Core/Util.lua
--   ns.Util.ExtractSpeechPrefix(cmd)              -> prefix, body
--   ns.Util.SplitPrefixedMessage(prefix, body, maxBytes) -> { prefix..part, ... }
-- Layer 2 -- Addons/NobleNext/NobleNext_Core.lua
--   ns.SendGmWhisper(cmd) chunks long/newline speech commands through
--   ChatThrottleLib, or through SendChatMessage + C_Timer.After without it.
-- Layer 3 -- Addons/NobleNextCompat/Patches/UnlimitedChatMessage.lua
--   runtime wrapper around the pristine vendored UnlimitedChatMessage addon.
local cases = {}

-- ===========================================================================
-- Shared helpers
-- ===========================================================================
local function readSource(path)
    local file = assert(io.open(ROOT .. "/" .. path, "rb"))
    local text = file:read("*a")
    file:close()
    return (text:gsub("\r\n", "\n"))
end

local function loadAddonFile(path, ...)
    return assert(loadfile(ROOT .. "/Addons/" .. path))(...)
end

-- Strict UTF-8 validation: a cut inside a multi-byte character leaves a lead
-- byte without continuations, which this helper rejects.
local function assertValidUtf8(text, reason)
    assert(type(text) == "string", (reason or "expected text") .. ", got " .. tostring(text))
    local index, length = 1, #text
    while index <= length do
        local byte = text:byte(index)
        local size
        if byte < 0x80 then
            size = 1
        elseif byte >= 0xC2 and byte <= 0xDF then
            size = 2
        elseif byte >= 0xE0 and byte <= 0xEF then
            size = 3
        elseif byte >= 0xF0 and byte <= 0xF4 then
            size = 4
        else
            error((reason or "invalid UTF-8") .. " lead byte " .. byte .. " at " .. index)
        end
        assert(index + size - 1 <= length,
            (reason or "broken UTF-8") .. ": truncated sequence at byte " .. index)
        for offset = 1, size - 1 do
            local continuation = text:byte(index + offset)
            assert(continuation and continuation >= 0x80 and continuation <= 0xBF,
                (reason or "broken UTF-8") .. ": missing continuation at byte " .. (index + offset))
        end
        index = index + size
    end
end

-- Whitespace-insensitive comparison: chunkers are free to move the exact break
-- point, but no word may be lost, duplicated or reordered.
local function normalizeText(text)
    return (tostring(text):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

local function assertSameText(actual, expected, reason)
    assert(normalizeText(actual) == normalizeText(expected),
        (reason or "text mismatch") .. ": got [" .. tostring(actual)
            .. "] want [" .. tostring(expected) .. "]")
end

local function assertChunkPrefix(chunks, prefix, reason)
    for index, chunk in ipairs(chunks) do
        assert(type(chunk) == "string", (reason or "chunk") .. " " .. index .. " is not a string")
        assert(chunk:sub(1, #prefix) == prefix,
            (reason or "chunk") .. " " .. index .. " lost the speech prefix " .. prefix
                .. ": " .. chunk)
    end
end

-- ===========================================================================
-- Layer 1: NobleNextLib Util speech helpers
-- ===========================================================================
local function newPresentableLibrary()
    _G.strmatch = _G.strmatch or string.match
    loadAddonFile("NobleNextLib/LibStub/LibStub.lua")
    assert(type(_G.LibStub) == "table", "LibStub bootstrap did not install _G.LibStub")
    loadAddonFile("NobleNextLib/Core/Library.lua")
    local lib = assert(_G.LibStub("NobleNextLib-1.0"))
    lib.Theme.COLORS = lib.Theme.COLORS or {}
    lib.Theme.Color = function(_, text) return tostring(text) end
    lib.Layout.Fill = lib.Layout.Fill or function() end
    lib.Layout.GetBreakpoint = lib.Layout.GetBreakpoint or function() return "wide" end
    loadAddonFile("NobleNextLib/Core/Util.lua")
    return lib
end

local function util()
    local lib = newPresentableLibrary()
    local instance = assert(lib.Runtime.Util, "NobleNextLib runtime must expose Util")
    assert(type(instance.ExtractSpeechPrefix) == "function",
        "ns.Util.ExtractSpeechPrefix must be defined")
    assert(type(instance.SplitPrefixedMessage) == "function",
        "ns.Util.SplitPrefixedMessage must be defined")
    return instance
end

-- ===========================================================================
-- Layer 2: NobleNext_Core ns.SendGmWhisper
-- ===========================================================================
local function newFrame(kind, name)
    local frame = { kind = kind, name = name, scripts = {}, events = {}, shown = true }
    function frame:RegisterEvent(event) self.events[event] = true end
    function frame:UnregisterEvent(event) if self.events then self.events[event] = nil end end
    function frame:UnregisterAllEvents() self.events = {} end
    function frame:SetScript(event, callback) self.scripts[event] = callback end
    function frame:GetScript(event) return self.scripts[event] end
    function frame:HookScript(event, callback)
        local previous = self.scripts[event]
        self.scripts[event] = function(...)
            if previous then previous(...) end
            callback(...)
        end
    end
    function frame:Show() self.shown = true end
    function frame:Hide() self.shown = false end
    function frame:SetShown(shown) self.shown = shown == true end
    function frame:IsShown() return self.shown end
    function frame:IsVisible() return self.shown end
    function frame:SetSize(width, height) self.width, self.height = width, height end
    function frame:SetWidth(width) self.width = width end
    function frame:SetHeight(height) self.height = height end
    function frame:GetWidth() return self.width or 800 end
    function frame:GetHeight() return self.height or 500 end
    function frame:SetPoint(...) self.point = { ... } end
    function frame:ClearAllPoints() self.point = nil end
    function frame:GetPoint() return "CENTER", _G.UIParent, "CENTER", 0, 0 end
    function frame:GetLeft() return 0 end
    function frame:GetTop() return 500 end
    function frame:GetEffectiveScale() return 1 end
    function frame:GetFrameLevel() return 1 end
    function frame:CreateFontString() return newFrame("FontString") end
    function frame:CreateTexture() return newFrame("Texture") end
    function frame:SetText(text) self.text = text end
    function frame:GetText() return self.text end
    function frame:SetChecked(checked) self.checked = checked == true end
    function frame:GetChecked() return self.checked end
    function frame:SetFontString(fontString) self.fontString = fontString end
    function frame:GetName() return self.name end
    function frame:IsObjectType(objectType) return objectType == self.kind end
    for _, method in ipairs({
        "SetParent", "SetScale", "SetFrameStrata", "SetFrameLevel", "SetMovable",
        "SetClampedToScreen", "SetDontSavePosition", "RegisterForDrag", "SetBackdrop",
        "SetBackdropColor", "SetBackdropBorderColor", "EnableMouse", "SetWordWrap",
        "SetAlpha", "SetAllPoints", "SetJustifyH", "SetHitRectInsets",
        "EnableMouseWheel", "SetID", "SetToplevel", "Raise", "Lower", "SetUserPlaced",
        "StartMoving", "StopMovingOrSizing", "SetMinResize", "SetMaxResize",
    }) do
        frame[method] = function() end
    end
    return frame
end

local function buildCore()
    local env = {
        whispers = {}, throttled = {}, timers = {}, printed = {}, frames = {},
        playerName = "Tester",
    }
    local lib = newPresentableLibrary()
    local ns = lib.Runtime

    _G.C_ChatInfo = {
        RegisterAddonMessagePrefix = function() return true end,
        SendAddonMessage = function() return true end,
    }
    _G.UIParent = newFrame("UIParent")
    _G.CreateFrame = function(kind, name, parent, template)
        local frame = newFrame(kind, name)
        frame.parent = parent or _G.UIParent
        frame.template = template
        env.frames[#env.frames + 1] = frame
        return frame
    end
    _G.GetTime = function() return 0 end
    _G.UnitName = function(unit)
        if unit == "player" then return env.playerName end
        return nil
    end
    _G.SendChatMessage = function(text, chatType, language, target)
        env.whispers[#env.whispers + 1] = {
            text = text, chatType = chatType, language = language, target = target,
        }
    end
    _G.C_Timer = {
        After = function(delay, callback)
            env.timers[#env.timers + 1] = { delay = delay, run = callback }
        end,
        NewTimer = function() return { Cancel = function() end } end,
        NewTicker = function() return { Cancel = function() end } end,
    }
    _G.SlashCmdList = {}
    _G.StaticPopupDialogs = {}
    _G.print = function(text) env.printed[#env.printed + 1] = tostring(text) end
    _G.hooksecurefunc = function() end
    _G.NobleNextDB = nil
    _G.NobleNextCharDB = nil

    -- Neutral presentation stand-ins: the shell's theme/widget toolkit is not
    -- what this test exercises, but NobleNext_Core.lua requires it to load.
    lib.Widgets = {
        CreateLabel = function(_, options)
            local node = newFrame("FontString")
            node.text = options and options.text
            return node
        end,
        CreateButton = function(_, options)
            local node = newFrame("Button")
            node.text = options and options.text
            return node
        end,
        CreateEditBox = function() return newFrame("EditBox") end,
        CreateDropdown = function() return newFrame("Dropdown") end,
        CreateSectionLegacy = function() return newFrame("Frame") end,
        CreateSection = function() return newFrame("Frame") end,
    }
    lib.Window = {
        RefreshResponsive = function() end,
        Create = function()
            local frame = newFrame("Frame")
            local content = newFrame("Frame")
            local sidebar = newFrame("Frame")
            return {
                frame = frame,
                GetContent = function() return content end,
                GetSidebar = function() return sidebar end,
                Show = function() frame:Show() end,
                Hide = function() frame:Hide() end,
                IsShown = function() return frame:IsShown() end,
            }
        end,
    }
    lib.Navigation = {
        CreateSidebar = function() return { items = {}, selected = nil } end,
    }
    lib.Tabs = {
        Create = function() return newFrame("Button") end,
        SetSelected = function() end,
    }
    lib.Scroll = {}
    lib.Confirm = {}
    ns.RegisterSlashCommand = ns.RegisterSlashCommand or function()
        return true
    end

    local private = {}
    loadAddonFile("NobleNext/NobleNext_Core.lua", "NobleNext", private)
    assert(type(ns.SendGmWhisper) == "function", "NobleNext_Core must define ns.SendGmWhisper")
    env.ns = ns
    env.lib = lib
    -- Timers queued while loading (shell build, slash registration) are not
    -- part of the whisper flow and are deliberately left untouched.
    env.loadedTimers = #env.timers
    env.loadedPrinted = #env.printed
    return env
end

local function runTimers(env, fromIndex)
    local index = fromIndex or 1
    local guard = 0
    while index <= #env.timers do
        local timer = env.timers[index]
        index = index + 1
        guard = guard + 1
        assert(guard <= 500, "unbounded C_Timer.After queue while sending chunks")
        if timer.run then timer.run() end
    end
end

local function speechForms()
    return {
        { command = ".nnsay ", expected = ".nnsay " },
        { command = ".nnsayemote ", expected = ".nnsayemote " },
        { command = ".nnemote ", expected = ".nnemote " },
        { command = ".nnyell ", expected = ".nnyell " },
        { command = ".npc say ", expected = ".npc say " },
        { command = ".npc yell ", expected = ".npc yell " },
        { command = ".npc textemote ", expected = ".npc textemote " },
        { command = ".npc whisper Тралл ", expected = ".npc whisper Тралл " },
        { command = ".pet say ", expected = ".pet say " },
        { command = ".pet emote ", expected = ".pet emote " },
        { command = ".rps say ", expected = ".rps say " },
        { command = ".rps emote ", expected = ".rps emote " },
    }
end

local function longSpeechBody()
    return string.rep("Очень длинная реплика персонажа с кириллицей. ", 9)
end

-- ===========================================================================
-- Layer 1 cases
-- ===========================================================================
function cases.util_extract_prefix()
    local Util = util()
    local forms = speechForms()
    for _, form in ipairs(forms) do
        local command = form.command .. "Проверка реплики"
        local prefix, body = Util.ExtractSpeechPrefix(command)
        assert(prefix == form.expected,
            "ExtractSpeechPrefix(" .. command .. ") prefix: got " .. tostring(prefix)
                .. " want " .. form.expected)
        assert(body == "Проверка реплики",
            "ExtractSpeechPrefix(" .. command .. ") body: got " .. tostring(body))
    end
    -- Case-insensitive chat commands keep the matched prefix spelling.
    local prefix, body = Util.ExtractSpeechPrefix(".NPC SAY Осторожно")
    assert(prefix ~= nil, "chat commands are matched case-insensitively")
    assert(prefix:lower() == ".npc say " and body == "Осторожно",
        "case-insensitive match: got " .. tostring(prefix) .. " / " .. tostring(body))

    -- Non-speech commands and plain text are not speech prefixes.
    for _, command in ipairs({ ".gps", "nnsay hello", "Обычный текст без команды",
        ".npc spawn 12345", "" }) do
        local matched, rest = Util.ExtractSpeechPrefix(command)
        assert(matched == nil, "unexpected speech prefix for " .. command .. ": "
            .. tostring(matched))
        assert(rest == nil or rest == command,
            "unrecognized input must keep its body untouched: " .. tostring(rest))
    end
end

function cases.util_split_utf8()
    local Util = util()
    local body = longSpeechBody()
    local prefix = ".npc say "
    assert(#body > 255, "the scenario body must exceed one chat message")

    local chunks = Util.SplitPrefixedMessage(prefix, body, 255)
    assert(type(chunks) == "table" and #chunks >= 2, "a long body must be split")
    assertChunkPrefix(chunks, prefix)
    local parts = {}
    for _, chunk in ipairs(chunks) do
        assert(#chunk <= 255, "chunk exceeds 255 bytes: " .. #chunk .. " in " .. chunk)
        assertValidUtf8(chunk, "chunked Cyrillic speech")
        assert(not chunk:find("\n", 1, true), "chat chunks must never contain a newline")
        parts[#parts + 1] = chunk:sub(#prefix + 1)
    end
    assertSameText(table.concat(parts, " "), body, "Cyrillic speech content")

    -- A word longer than the budget is still cut UTF-8-safely, never mid-read.
    local longWord = string.rep("Ж", 160)
    local wordChunks = Util.SplitPrefixedMessage(".nnsay ", longWord, 255)
    assertChunkPrefix(wordChunks, ".nnsay ")
    local rebuilt = {}
    for _, chunk in ipairs(wordChunks) do
        assert(#chunk <= 255)
        assertValidUtf8(chunk, "chunked long word")
        rebuilt[#rebuilt + 1] = chunk:sub(#".nnsay " + 1)
    end
    assert(table.concat(rebuilt) == longWord, "a long word must be rebuilt byte-for-byte")

    -- Four-byte codepoints (only synthesised here, never shipped in UI text)
    -- are copied wholly as well.
    local fourByte = string.char(0xF0, 0x9F, 0x98, 0x80)
    local fourChunks = Util.SplitPrefixedMessage(".pet say ", string.rep(fourByte, 100), 255)
    assertChunkPrefix(fourChunks, ".pet say ")
    for _, chunk in ipairs(fourChunks) do
        assert(#chunk <= 255)
        assertValidUtf8(chunk, "chunked four-byte codepoints")
    end
end

function cases.util_split_hyperlink()
    local Util = util()
    local link = "|Hitem:6948::::::::80:::::|h[Камень возвращения]|h"
    local body = "Посмотрите " .. link .. " и " .. string.rep("ещё немного текста ", 20)
    local chunks = Util.SplitPrefixedMessage(".nnemote ", body, 255)
    assertChunkPrefix(chunks, ".nnemote ")
    local rebuilt, seen = {}, false
    for index, chunk in ipairs(chunks) do
        assert(#chunk <= 255, "chunk " .. index .. " exceeds 255 bytes")
        assertValidUtf8(chunk, "chunked hyperlink")
        local starts = select(2, chunk:gsub("|H", ""))
        if starts > 0 then
            assert(chunk:find(link, 1, true),
                "a chunk must never contain a truncated |H...|h link: " .. chunk)
            seen = true
        end
        -- |h occurs twice per complete link (open and close markers).
        local ends = select(2, chunk:gsub("|h", ""))
        assert(ends == starts * 2,
            "unbalanced hyperlink markers in chunk " .. index .. ": " .. chunk)
        rebuilt[#rebuilt + 1] = chunk:sub(#".nnemote " + 1)
    end
    assert(seen, "the hyperlink must survive inside one chunk")
    assertSameText(table.concat(rebuilt, " "), body, "hyperlink speech content")
end

function cases.util_split_newlines()
    local Util = util()
    -- Newlines cannot travel in a chat message: every produced chunk must be
    -- newline-free and every line must still be delivered.
    local chunks = Util.SplitPrefixedMessage(".npc say ",
        "Первая строка\nВторая строка\nТретья строка", 255)
    assertChunkPrefix(chunks, ".npc say ")
    local all = {}
    for _, chunk in ipairs(chunks) do
        assert(#chunk <= 255)
        assertValidUtf8(chunk)
        assert(not chunk:find("\n", 1, true), "a chat chunk must not contain \\n")
        all[#all + 1] = chunk:sub(#".npc say " + 1)
    end
    local joined = table.concat(all, " ")
    local first = assert(joined:find("Первая строка", 1, true), "first line is lost")
    local second = assert(joined:find("Вторая строка", 1, true), "second line is lost")
    local third = assert(joined:find("Третья строка", 1, true), "third line is lost")
    assert(first < second and second < third, "newline parts must keep their order")

    -- Many short lines: still UTF-8-safe, still within the byte budget.
    local lines = {}
    for index = 1, 40 do lines[index] = "Строка " .. index .. " с кириллицей" end
    local manyChunks = Util.SplitPrefixedMessage(".nnyell ", table.concat(lines, "\n"), 255)
    assertChunkPrefix(manyChunks, ".nnyell ")
    for _, chunk in ipairs(manyChunks) do
        assert(#chunk <= 255)
        assertValidUtf8(chunk)
        assert(not chunk:find("\n", 1, true))
    end
end

function cases.util_split_edges()
    local Util = util()
    -- Short body: one chunk, exactly prefixed and untouched.
    local single = Util.SplitPrefixedMessage(".nnsay ", "Короткая реплика", 255)
    assert(type(single) == "table")
    assert(#single == 1 and single[1] == ".nnsay Короткая реплика",
        "a short body must stay a single prefixed chunk: " .. tostring(single[1]))

    -- Small explicit budget still measured on the whole prefixed chunk.
    local chunks = Util.SplitPrefixedMessage(".npc whisper Тралл ",
        string.rep("Слушаю тебя внимательно. ", 20), 64)
    assert(#chunks > 1, "a 64-byte budget must split the body")
    for _, chunk in ipairs(chunks) do
        assert(#chunk <= 64, "chunk exceeds an explicit 64-byte budget: " .. #chunk)
        assert(chunk:sub(1, #".npc whisper Тралл ") == ".npc whisper Тралл ",
            "targeted whisper prefix must be repeated: " .. chunk)
        assertValidUtf8(chunk)
    end

    -- Empty body must not crash and must not invent oversized chunks.
    local empty = Util.SplitPrefixedMessage(".nnsay ", "", 255)
    assert(type(empty) == "table", "an empty body must still return a chunk array")
    for _, chunk in ipairs(empty) do
        assert(#chunk <= 255)
        assert(chunk:sub(1, #".nnsay ") == ".nnsay ")
    end

    -- Omitted maxBytes defaults to the client chat limit (255 bytes).
    local defaultChunks = Util.SplitPrefixedMessage(".rps say ", longSpeechBody())
    assert(#defaultChunks >= 2, "a long body must be split without an explicit budget")
    for _, chunk in ipairs(defaultChunks) do
        assert(#chunk <= 255, "default chunk budget must be 255 bytes: " .. #chunk)
        assertValidUtf8(chunk)
    end
end

-- ===========================================================================
-- Layer 2 cases: ns.SendGmWhisper
-- ===========================================================================
function cases.core_whisper_long_ctl()
    local env = buildCore()
    assert(env.ns.CHAT_CHUNK_BYTES == 255,
        "ns.CHAT_CHUNK_BYTES must advertise the 255-byte chat budget, got "
            .. tostring(env.ns.CHAT_CHUNK_BYTES))
    _G.ChatThrottleLib = {
        SendChatMessage = function(_, priority, prefix, text, chatType, language, channel)
            env.throttled[#env.throttled + 1] = {
                priority = priority, prefix = prefix, text = text, chatType = chatType,
                language = language, channel = channel, target = channel,
            }
            return true
        end,
    }
    local body = longSpeechBody()
    local ok = env.ns.SendGmWhisper(".npc say " .. body)
    assert(ok ~= false, "a long speech GM whisper must be accepted")
    assert(#env.whispers == 0, "long chunks must not use the raw SendChatMessage fallback")
    assert(#env.throttled >= 2, "a >255-byte speech command must be chunked")

    local parts = {}
    for index, call in ipairs(env.throttled) do
        assert(call.priority == "ALERT",
            "chunk " .. index .. " priority: " .. tostring(call.priority))
        assert(call.prefix == "NobleNext",
            "chunk " .. index .. " throttle prefix: " .. tostring(call.prefix))
        assert(call.chatType == "WHISPER",
            "chunk " .. index .. " chat type: " .. tostring(call.chatType))
        assert(call.target == "Tester",
            "chunk " .. index .. " whisper target: " .. tostring(call.target))
        assert(type(call.text) == "string")
        assert(#call.text <= 255, "chunk " .. index .. " exceeds 255 bytes: " .. #call.text)
        assert(call.text:sub(1, #".npc say ") == ".npc say ",
            "chunk " .. index .. " lost the speech prefix: " .. call.text)
        assertValidUtf8(call.text, "GM whisper chunk")
        assert(not call.text:find("\n", 1, true), "GM whisper chunks must not contain a newline")
        parts[#parts + 1] = call.text:sub(#".npc say " + 1)
    end
    assertSameText(table.concat(parts, " "), body, "GM whisper speech content")
end

function cases.core_whisper_every_speech_form()
    local env = buildCore()
    _G.ChatThrottleLib = {
        SendChatMessage = function(_, priority, prefix, text, chatType, language, channel)
            env.throttled[#env.throttled + 1] = {
                priority = priority, prefix = prefix, text = text, chatType = chatType,
                language = language, channel = channel, target = channel,
            }
            return true
        end,
    }
    local body = longSpeechBody()
    for _, form in ipairs(speechForms()) do
        env.throttled = {}
        env.whispers = {}
        assert(env.ns.SendGmWhisper(form.command .. body) ~= false,
            "SendGmWhisper rejected " .. form.command)
        assert(#env.throttled >= 2, form.command .. " must be chunked")
        for _, call in ipairs(env.throttled) do
            assert(call.text:sub(1, #form.expected) == form.expected,
                form.command .. " chunk lost the prefix: " .. call.text)
            assert(#call.text <= 255)
            assertValidUtf8(call.text)
        end
    end
end

function cases.core_whisper_newline_ctl()
    local env = buildCore()
    _G.ChatThrottleLib = {
        SendChatMessage = function(_, priority, prefix, text, chatType, language, channel)
            env.throttled[#env.throttled + 1] = {
                priority = priority, prefix = prefix, text = text, chatType = chatType,
                language = language, channel = channel, target = channel,
            }
            return true
        end,
    }
    local command = ".nnsay Первая строка\nВторая строка"
    assert(#command <= 255, "the newline scenario itself is short")
    assert(env.ns.SendGmWhisper(command) ~= false, "a newline speech whisper must be accepted")
    assert(#env.whispers == 0, "newline chunks must go through ChatThrottleLib")
    assert(#env.throttled >= 2,
        "a newline must force chunking even when the command is under 255 bytes")
    for _, call in ipairs(env.throttled) do
        assert(call.text:sub(1, #".nnsay ") == ".nnsay ")
        assert(not call.text:find("\n", 1, true), "a newline cannot be sent in a chat chunk")
        assert(#call.text <= 255)
    end
end

function cases.core_whisper_short()
    local env = buildCore()
    _G.ChatThrottleLib = {
        SendChatMessage = function(_, priority, prefix, text, chatType, language, channel)
            env.throttled[#env.throttled + 1] = {
                priority = priority, prefix = prefix, text = text, chatType = chatType,
                language = language, channel = channel, target = channel,
            }
            return true
        end,
    }
    -- An ordinary GM command is whispered exactly as before.
    assert(env.ns.SendGmWhisper("gps") ~= false)
    assert(#env.whispers == 1 and #env.throttled == 0,
        "a short non-speech command must stay one raw whisper")
    assert(env.whispers[1].text == ".gps")
    assert(env.whispers[1].chatType == "WHISPER")
    assert(env.whispers[1].target == "Tester")

    -- A short single-line speech command is never split into extra messages.
    env.whispers, env.throttled = {}, {}
    assert(env.ns.SendGmWhisper(".nnsay Привет") ~= false)
    local total = #env.whispers + #env.throttled
    assert(total == 1, "a short speech command must produce exactly one chat message, got " .. total)
    local text = #env.whispers == 1 and env.whispers[1].text or env.throttled[1].text
    assert(text == ".nnsay Привет", "short speech text must stay intact: " .. tostring(text))
end

function cases.core_whisper_fallback()
    local env = buildCore()
    _G.ChatThrottleLib = nil
    local body = longSpeechBody()
    assert(env.ns.SendGmWhisper(".npc yell " .. body) ~= false,
        "the whisper must fall back gracefully without ChatThrottleLib")
    runTimers(env, env.loadedTimers + 1)
    assert(#env.throttled == 0)
    assert(#env.whispers >= 2,
        "without ChatThrottleLib every chunk must go through SendChatMessage, got "
            .. #env.whispers)
    local parts = {}
    for index, call in ipairs(env.whispers) do
        assert(call.chatType == "WHISPER", "chunk " .. index .. " chat type")
        assert(call.target == "Tester", "chunk " .. index .. " whisper target")
        assert(type(call.text) == "string")
        assert(#call.text <= 255, "chunk " .. index .. " exceeds 255 bytes")
        assert(call.text:sub(1, #".npc yell ") == ".npc yell ",
            "fallback chunk lost the prefix: " .. call.text)
        assertValidUtf8(call.text)
        assert(not call.text:find("\n", 1, true))
        parts[#parts + 1] = call.text:sub(#".npc yell " + 1)
    end
    assertSameText(table.concat(parts, " "), body, "fallback speech content")
end

function cases.core_modern_whisper()
    local env = buildCore()
    local send = _G.SendChatMessage
    _G.C_ChatInfo.SendChatMessage = send
    _G.SendChatMessage = nil -- loadDeprecationFallbacks=0
    _G.ChatThrottleLib = nil
    assert(env.ns.RunGmCommand(".gdecor trade accept 18446744073709551615"))
    assert(env.whispers[1].text == ".gdecor trade accept 18446744073709551615")
    assert(env.ns.RunGmCommand(".rps home list"))
    assert(env.whispers[2].text == ".rps home list")
    assert(env.ns.SendGmWhisper(".npc say first\nsecond"))
    runTimers(env, env.loadedTimers + 1)
    assert(#env.whispers == 4 and env.whispers[3].text == ".npc say first"
        and env.whispers[4].text == ".npc say second")
    for _, call in ipairs(env.whispers) do
        assert(call.chatType == "WHISPER" and call.language == nil and call.target == env.playerName)
    end
    assert(_G.SendChatMessage == nil and _G.C_ChatInfo.SendChatMessage == send)
    local legacyCalls = 0
    _G.SendChatMessage = function() legacyCalls = legacyCalls + 1 end
    assert(env.ns.RunGmCommand("gps"))
    assert(#env.whispers == 5 and env.whispers[5].text == ".gps" and legacyCalls == 0)
    _G.C_ChatInfo.SendChatMessage = function() error("restricted") end
    assert(env.ns.RunGmCommand(".gdecor trade buy 37 4 99") == false and legacyCalls == 0)
    _G.C_ChatInfo = nil
    assert(env.ns.RunGmCommand(".gdecor trade list 1") and legacyCalls == 1)
    _G.SendChatMessage = nil
    assert(env.ns.RunGmCommand("gps") == false)
end

function cases.core_whisper_secret_and_structured()
    local env = buildCore()
    local protected = setmetatable({}, { __tostring = function() error("secret converted to text") end })
    _G.issecretvalue = function(value) return rawequal(value, protected) end
    _G.C_ChatInfo.SendChatMessage = _G.SendChatMessage
    _G.SendChatMessage = nil
    local addonCalls = 0
    _G.C_ChatInfo.SendAddonMessage = function(prefix, packet, channel, name)
        assert(prefix == "TrinityCore" and packet == "iNWPKgdecor filter")
        assert(channel == "WHISPER" and name == "Tester")
        addonCalls = addonCalls + 1
        return true
    end
    assert(env.ns.RunGmCommand(protected) == false)
    env.playerName = protected
    assert(env.ns.RunGmCommand(".gdecor trade list 1") == false)
    assert(env.ns.RunGmCommand(".gdecor filter") == false)
    assert(#env.whispers == 0 and addonCalls == 0)
    env.playerName = "Tester"
    assert(env.ns.RunGmCommand(".gdecor filter") and addonCalls == 1)
    _G.C_ChatInfo.SendAddonMessage = function() return protected end
    assert(env.ns.RunGmCommand(".gdecor filter") == false)
    assert(#env.whispers == 0)
end

-- ===========================================================================
-- Layer 3: NobleNextCompat UnlimitedChatMessage patch
-- ===========================================================================
local function getAddonStub(ucm)
    -- AceAddon:GetAddon is a colon method; accept both call styles so the
    -- fixture does not depend on how the patch spells the lookup.
    local function getAddon(first, second, third)
        local name = type(first) == "string" and first or second
        local silent = type(first) == "string" and second or third
        if name == "UnlimitedChatMessage" then return ucm end
        if not silent then error("unexpected AceAddon:GetAddon(" .. tostring(name) .. ")", 2) end
        return nil
    end
    return { GetAddon = getAddon }
end

local function buildUcm(overrides)
    local env = {
        throttled = {}, delegated = {}, hooks = {}, slashInputs = {}, settingsOpened = {},
        printed = {}, timers = {},
        ucmPresent = true, withThrottle = true, withLibrary = true,
        slashGlobal = false, settings = false, inCombat = false, loads = 1,
    }
    for key, value in pairs(overrides or {}) do env[key] = value end

    local C_ChatInfo = {
        SendChatMessage = function(...) env.rawCalls = { ... } end,
    }
    _G.C_ChatInfo = C_ChatInfo
    _G.ChatThrottleLib = env.withThrottle and {
        SendChatMessage = function(_, priority, prefix, text, chatType, language, channel)
            env.throttled[#env.throttled + 1] = {
                priority = priority, prefix = prefix, text = text, chatType = chatType,
                language = language, channel = channel,
            }
            return true
        end,
    } or nil

    local lib
    if env.withLibrary then
        lib = newPresentableLibrary()
        local Util = lib.Runtime.Util
        Util.__calls = {}
        local originalExtract = Util.ExtractSpeechPrefix
        local originalSplit = Util.SplitPrefixedMessage
        if type(originalExtract) == "function" then
            Util.ExtractSpeechPrefix = function(command)
                Util.__calls[#Util.__calls + 1] = "extract"
                return originalExtract(command)
            end
        end
        if type(originalSplit) == "function" then
            Util.SplitPrefixedMessage = function(prefix, body, maxBytes)
                Util.__calls[#Util.__calls + 1] = "split"
                return originalSplit(prefix, body, maxBytes)
            end
        end
    end

    local ucm
    if env.ucmPresent then
        ucm = {}
        function ucm:SendChatMessage(msg, chatType, language, channel)
            env.delegated[#env.delegated + 1] = {
                msg = msg, chatType = chatType, language = language, channel = channel,
            }
        end
        function ucm:MySlashProcessorFunc(input)
            env.slashInputs[#env.slashInputs + 1] = input
        end
        ucm.hooks = {
            [C_ChatInfo] = {
                SendChatMessage = function(msg, chatType, language, channel)
                    env.hooks[#env.hooks + 1] = {
                        msg = msg, chatType = chatType, language = language, channel = channel,
                    }
                end,
            },
        }
    end
    _G.UnlimitedChatMessage = ucm

    local aceAddon = getAddonStub(ucm)
    _G.LibStub = function(name, silent)
        if name == "AceAddon-3.0" then return aceAddon end
        if name == "NobleNextLib-1.0" then return lib end
        if not silent then error("unexpected LibStub(" .. tostring(name) .. ")", 2) end
        return nil
    end

    _G.InCombatLockdown = function() return env.inCombat == true end
    _G.C_Timer = {
        After = function(delay, callback)
            env.timers[#env.timers + 1] = { delay = delay, run = callback }
        end,
    }
    _G.SlashCmdList = {}
    _G.StaticPopupDialogs = {}
    _G.print = function(text) env.printed[#env.printed + 1] = tostring(text) end
    _G.coreOpts = env.coreOpts
    _G.InterfaceOptionsFrame_OpenToCategory = env.slashGlobal and
        function(category) env.openedCategory = category; return true end or nil
    _G.Settings = env.settings and {
        OpenToCategory = function(category)
            env.settingsOpened[#env.settingsOpened + 1] = category
            return true
        end,
    } or nil
    -- AceConsole would register the /ucm slash command this way; keep the
    -- dynamic dispatch so the patched method is the one actually reached.
    _G.SlashCmdList["ACECONSOLE_UCM"] = function(input)
        if ucm then return ucm:MySlashProcessorFunc(input) end
    end

    loadAddonFile("NobleNextCompat/Init.lua")
    for _ = 1, env.loads do
        loadAddonFile("NobleNextCompat/Patches/UnlimitedChatMessage.lua")
    end
    env.compat = assert(_G.NobleNextCompat, "NobleNextCompat namespace must exist")
    env.ucm = ucm
    env.lib = lib
    env.C_ChatInfo = C_ChatInfo
    return env
end

local function runUcmTimers(env)
    local index = 1
    local guard = 0
    while index <= #env.timers do
        local timer = env.timers[index]
        index = index + 1
        guard = guard + 1
        assert(guard <= 500, "unbounded C_Timer.After queue in the UCM patch")
        if timer.run then timer.run() end
    end
end

local function assertUcmChunks(env, prefix, body, reason)
    runUcmTimers(env)
    assert(#env.delegated == 0,
        (reason or "speech") .. ": chunked commands must not be delegated whole")
    assert(#env.throttled >= 2, (reason or "speech") .. ": the command must be split")
    local parts = {}
    for index, call in ipairs(env.throttled) do
        assert(call.priority == "ALERT",
            (reason or "speech") .. " chunk " .. index .. " priority: "
                .. tostring(call.priority))
        assert(type(call.text) == "string", "chunk " .. index .. " is not a string")
        assert(#call.text <= 255,
            (reason or "speech") .. " chunk " .. index .. " exceeds 255 bytes: " .. #call.text)
        assert(call.text:sub(1, #prefix) == prefix,
            (reason or "speech") .. " chunk " .. index .. " lost the prefix " .. prefix
                .. ": " .. call.text)
        assertValidUtf8(call.text, "UCM chunk")
        assert(not call.text:find("\n", 1, true), "UCM chunks must not contain a newline")
        parts[#parts + 1] = call.text:sub(#prefix + 1)
    end
    assertSameText(table.concat(parts, " "), body, (reason or "speech") .. " content")
end

function cases.compat_long_speech_prefixed_chunks()
    local env = buildUcm()
    assert(env.compat.Applied["UCM_CommandPrefixSplit"],
        "the speech prefix split patch must be recorded in NobleNextCompat.Applied")
    assert(env.compat.Applied["UCM_Settings12_1_5"],
        "the /ucm 12.1.5 settings patch must be recorded in NobleNextCompat.Applied")
    assert(#env.delegated == 0 and #env.throttled == 0, "no send before any input")

    local prefix = ".npc say "
    local body = longSpeechBody()
    env.ucm:SendChatMessage(prefix .. body, "SAY", nil, nil)
    -- ChatThrottleLib priority/prefix are the patch's own; the payload contract
    -- is the speech prefix in every chunk.
    for _, call in ipairs(env.throttled) do
        assert(call.prefix == "UCM",
            "UCM chunks must be queued under the UCM throttle prefix: " .. tostring(call.prefix))
        assert(call.chatType == "SAY", "chat type must be preserved: " .. tostring(call.chatType))
        assert(call.language == nil and call.channel == nil,
            "language/channel must be forwarded byte-for-byte")
    end
    assertUcmChunks(env, prefix, body, ".npc say")
end

function cases.compat_every_speech_form()
    local env = buildUcm()
    local body = longSpeechBody()
    for _, form in ipairs(speechForms()) do
        env.throttled, env.delegated = {}, {}
        env.ucm:SendChatMessage(form.command .. body, "SAY", nil, nil)
        assertUcmChunks(env, form.expected, body, form.command)
    end
end

function cases.compat_whisper_keeps_target_and_channel()
    local env = buildUcm()
    local prefix = ".npc whisper Тралл "
    local body = longSpeechBody()
    env.ucm:SendChatMessage(prefix .. body, "WHISPER", "COMMON", "Тралл")
    assertUcmChunks(env, prefix, body, ".npc whisper")
    for _, call in ipairs(env.throttled) do
        assert(call.chatType == "WHISPER")
        assert(call.language == "COMMON",
            "language must be forwarded: " .. tostring(call.language))
        assert(call.channel == "Тралл",
            "channel/target must be forwarded: " .. tostring(call.channel))
    end
end

function cases.compat_newline_is_chunked()
    local env = buildUcm()
    env.ucm:SendChatMessage(".nnemote Первая строка\nВторая строка", "EMOTE", nil, nil)
    runUcmTimers(env)
    assert(#env.delegated == 0, "a newline speech command must not be delegated whole")
    assert(#env.throttled >= 2, "a newline must force chunking below 255 bytes")
    for _, call in ipairs(env.throttled) do
        assert(call.text:sub(1, #".nnemote ") == ".nnemote ")
        assert(not call.text:find("\n", 1, true))
        assert(#call.text <= 255)
    end
end

function cases.compat_plain_messages_delegate()
    local env = buildUcm()
    -- Long plain text without a speech command: the original UCM decides.
    local plain = string.rep("Обычное длинное сообщение без команды. ", 12)
    env.ucm:SendChatMessage(plain, "SAY", nil, nil)
    assert(#env.throttled == 0, "plain chat must never be split by the speech patch")
    assert(#env.delegated == 1 and env.delegated[1].msg == plain)

    -- Short single-line speech command: nothing to split, delegate untouched.
    env.delegated, env.throttled = {}, {}
    env.ucm:SendChatMessage(".nnsay Привет", "SAY", nil, nil)
    assert(#env.throttled == 0)
    assert(#env.delegated == 1 and env.delegated[1].msg == ".nnsay Привет")

    -- Unrelated GM command: delegate.
    env.delegated, env.throttled = {}, {}
    env.ucm:SendChatMessage(".npc spawn 12345", "SAY", nil, nil)
    assert(#env.throttled == 0 and #env.delegated == 1)

    -- Non-string payload: delegate instead of indexing it.
    env.delegated, env.throttled = {}, {}
    env.ucm:SendChatMessage(nil, "SAY", nil, nil)
    assert(#env.throttled == 0 and #env.delegated == 1)
end

function cases.compat_combat_delegates()
    local env = buildUcm({ inCombat = true })
    env.ucm:SendChatMessage(".npc say " .. longSpeechBody(), "SAY", nil, nil)
    runUcmTimers(env)
    assert(#env.throttled == 0, "chunks must not be sent during combat lockdown")
    assert(#env.delegated == 1, "the original UCM handler must receive the command in combat")
end

function cases.compat_fallback_without_chatthrottlelib()
    local env = buildUcm({ withThrottle = false })
    local prefix = ".npc yell "
    local body = longSpeechBody()
    env.ucm:SendChatMessage(prefix .. body, "SAY", nil, nil)
    runUcmTimers(env)
    assert(#env.throttled == 0)
    assert(#env.delegated == 0, "chunks must be sent through the saved raw hook")
    assert(#env.hooks >= 2, "without ChatThrottleLib the raw hook receives every chunk")
    local parts = {}
    for _, call in ipairs(env.hooks) do
        assert(type(call.msg) == "string")
        assert(#call.msg <= 255)
        assert(call.msg:sub(1, #prefix) == prefix, "raw hook chunk lost the prefix: " .. call.msg)
        assert(call.chatType == "SAY")
        assertValidUtf8(call.msg)
        parts[#parts + 1] = call.msg:sub(#prefix + 1)
    end
    assertSameText(table.concat(parts, " "), body, "raw fallback content")
end

function cases.compat_reuses_noblelib_util()
    local env = buildUcm({ withLibrary = true })
    local Util = env.lib.Runtime.Util
    assert(type(Util.ExtractSpeechPrefix) == "function", "NobleNextLib Util must be loaded")
    env.ucm:SendChatMessage(".npc say " .. longSpeechBody(), "SAY", nil, nil)
    runUcmTimers(env)
    assert(#Util.__calls > 0,
        "the patch must reuse NobleNextLib.Util.SplitPrefixedMessage when available")
end

function cases.compat_builtin_chunking_without_noblelib()
    local env = buildUcm({ withLibrary = false })
    local prefix = ".pet say "
    local body = longSpeechBody()
    env.ucm:SendChatMessage(prefix .. body, "SAY", nil, nil)
    -- The patch ships its own fallback splitter so it works without NobleNextLib.
    assertUcmChunks(env, prefix, body, ".pet say without NobleNextLib")
end

function cases.compat_slash_is_safe_in_12_1_5()
    local env = buildUcm({ slashGlobal = false, settings = false })
    assert(env.compat.Applied["UCM_Settings12_1_5"])
    local ok, err = pcall(function() env.ucm:MySlashProcessorFunc("") end)
    assert(ok, "/ucm crashed without InterfaceOptionsFrame_OpenToCategory: " .. tostring(err))
    local slash = assert(_G.SlashCmdList["ACECONSOLE_UCM"], "AceConsole /ucm dispatch")
    ok, err = pcall(slash, "")
    assert(ok, "the /ucm slash command crashed: " .. tostring(err))
end

function cases.compat_slash_uses_settings_fallback()
    local coreOpts = { name = 73 }
    local env = buildUcm({ slashGlobal = false, settings = true, coreOpts = coreOpts })
    local ok, err = pcall(function() env.ucm:MySlashProcessorFunc("") end)
    assert(ok, "/ucm crashed with the Settings fallback: " .. tostring(err))
    runUcmTimers(env)
    assert(#env.settingsOpened >= 1,
        "in 12.1.5 /ucm must open the options through Settings.OpenToCategory")
    local opened = env.settingsOpened[1]
    assert(opened == 73 or opened == coreOpts,
        "/ucm must open the recorded options category, got " .. tostring(opened))
end

function cases.compat_slash_delegates_when_global_exists()
    local env = buildUcm({ slashGlobal = true })
    local ok, err = pcall(function() env.ucm:MySlashProcessorFunc("") end)
    assert(ok, "/ucm crashed with the legacy global present: " .. tostring(err))
    assert(#env.slashInputs == 1,
        "with InterfaceOptionsFrame_OpenToCategory present the original handler must run")
end

function cases.compat_absent_ucm()
    local env = buildUcm({ ucmPresent = false })
    assert(type(env.compat) == "table", "Init.lua publishes the compat namespace")
    assert(type(env.compat.Applied) == "table")
    assert(next(env.compat.Applied) == nil,
        "no patch may be recorded when UnlimitedChatMessage is not installed")
    assert(next(env.compat.Failed or {}) == nil, "absence is a supported configuration, not a failure")
    assert(#env.printed == 0, "the patch must stay silent when UCM is absent")
end

function cases.compat_idempotent()
    local env = buildUcm()
    local command = ".npc say " .. longSpeechBody()
    env.ucm:SendChatMessage(command, "SAY", nil, nil)
    runUcmTimers(env)
    local firstTotal = #env.throttled
    assert(firstTotal >= 2)

    -- Reloading the patch file must not wrap SendChatMessage a second time.
    loadAddonFile("NobleNextCompat/Patches/UnlimitedChatMessage.lua")
    env.throttled, env.delegated = {}, {}
    env.ucm:SendChatMessage(command, "SAY", nil, nil)
    runUcmTimers(env)
    assert(#env.throttled == firstTotal,
        "reloading the patch double-wrapped SendChatMessage (" .. #env.throttled
            .. " vs " .. firstTotal .. " chunks)")
    assert(#env.delegated == 0)
    assert(env.compat.Applied["UCM_CommandPrefixSplit"])
    assert(env.compat.Applied["UCM_Settings12_1_5"])
end

return cases
