-- NobleNextCompat/Patches/UnlimitedChatMessage.lua
--
-- Runtime 12.1.5 compatibility patches for the pristine upstream
-- UnlimitedChatMessage 1.0.35 sources shipped in Addons/UnlimitedChatMessage.
-- The vendor tree is never edited: every fix below wraps a function of the
-- already initialized AceAddon object in place, is idempotent and is recorded
-- in _G.NobleNextCompat.Applied.
--
-- Loading order: NobleNextCompat declares ``## OptionalDeps: ..., UnlimitedChatMessage``
-- so UnlimitedChatMessage (and its embedded Ace3/ChatThrottleLib) has executed
-- its files before this file runs. AceAddon:GetAddon() is still safe when the
-- addon is absent: this file then returns immediately without printing, without
-- creating a frame and without touching a global.
--
-- Patches:
--   UCM_CommandPrefixSplit - keep the speech-command prefix (``.nnsay `` etc.)
--       on every split part of a long/multiline server command. UCM splits a
--       long message into <=255 byte chunks but only the first chunk keeps the
--       ``.nnsay `` / ``.npc say `` prefix, so the server only runs the first
--       line as a command. The wrapper re-splits prefix-aware and sends every
--       chunk with the prefix restored.
--   UCM_Settings12_1_5 - ``/ucm`` must not call the removed
--       InterfaceOptionsFrame_OpenToCategory global (core.lua:84). Route the
--       slash command through Settings.OpenToCategory / AceConfigDialog:Open.

local compat = _G.NobleNextCompat
if type(compat) ~= "table" then
    compat = {}
    _G.NobleNextCompat = compat
    compat.Applied = {}
    compat.Failed = {}
end
compat.Applied = type(compat.Applied) == "table" and compat.Applied or {}
compat.Failed = type(compat.Failed) == "table" and compat.Failed or {}

local function apply(name, patch)
    if type(compat.Apply) == "function" then
        return compat:Apply(name, patch)
    end
    -- Fallback when Init.lua was somehow not loaded: keep the same contract.
    if compat.Applied[name] then return "already-applied" end
    local ok, result = pcall(patch)
    if not ok then
        compat.Failed[name] = tostring(result)
        return "failed"
    end
    if result == false or result == nil then
        compat.Failed[name] = compat.Failed[name] or "prerequisite unavailable"
        return "skipped"
    end
    compat.Applied[name] = true
    compat.Failed[name] = nil
    return "applied"
end

--------------------------------------------------------------------------------
-- Guard: UnlimitedChatMessage must be installed and already registered with
-- AceAddon-3.0. Absent addon is a supported configuration: silent return.
--------------------------------------------------------------------------------
local AceAddon = _G.LibStub and _G.LibStub("AceAddon-3.0", true)
local ucm = AceAddon and type(AceAddon.GetAddon) == "function"
    and AceAddon:GetAddon("UnlimitedChatMessage", true)
if not ucm then
    return
end

--------------------------------------------------------------------------------
-- Constants shared with the chunker
--------------------------------------------------------------------------------
local MESSAGE_BYTE_LIMIT = 255
local THROTTLE_PRIORITY = "ALERT"
local THROTTLE_PREFIX = "UCM"
local SETTINGS_OPTIONS_TABLE = "UnlimitedChatMessage"

-- Speech prefixes from the matching NobleNextLib Util implementation. Longest
-- entries first so a shorter prefix can never shadow a longer one. ``.npc
-- whisper`` additionally carries a target and is handled separately below.
local SPEECH_PREFIXES = {
    ".npc textemote ",
    ".nnsayemote ",
    ".rps emote ",
    ".pet emote ",
    ".npc yell ",
    ".nnemote ",
    ".npc say ",
    ".pet say ",
    ".rps say ",
    ".nnyell ",
    ".nnsay ",
}
local WHISPER_PREFIX = ".npc whisper "

--------------------------------------------------------------------------------
-- Small string helpers
--------------------------------------------------------------------------------
local function compactWhitespace(text)
    return (tostring(text):gsub("%s+", ""))
end

local function isUtf8Continuation(byte)
    return byte ~= nil and byte >= 0x80 and byte < 0xC0
end

-- Move ``candidateEnd`` (an inclusive byte index) back so that a multi byte
-- UTF-8 sequence starting at or before it is never cut in half.
local function alignToCodepoint(body, startByte, candidateEnd)
    local position = candidateEnd
    while position > startByte and isUtf8Continuation(body:byte(position + 1)) do
        position = position - 1
    end
    return position
end

-- Atomic item-link ranges: ``|cXXXXXX|H...|h[text]|h|r`` is never split unless a
-- single link alone exceeds the byte budget (last resort hard cut).
local function collectLinkSpans(body)
    local spans = {}
    local length = #body
    local searchFrom = 1
    while searchFrom <= length do
        local linkStart, directiveEnd = body:find("|H.-|h", searchFrom)
        if not linkStart then
            break
        end
        local spanStart = linkStart
        if linkStart > 1 then
            local colorStart = body:sub(1, linkStart - 1):find("|c%x*$")
            if colorStart then
                spanStart = colorStart
            end
        end
        local displayCloseStart, displayCloseEnd = body:find("|h", directiveEnd + 1)
        local spanEnd = displayCloseEnd or directiveEnd
        if body:sub(spanEnd + 1, spanEnd + 2) == "|r" then
            spanEnd = spanEnd + 2
        end
        spans[#spans + 1] = { startIndex = spanStart, endIndex = spanEnd }
        searchFrom = spanEnd + 1
    end
    return spans
end

--------------------------------------------------------------------------------
-- Fallback speech prefix extraction (same prefixes as NobleNextLib Util)
--------------------------------------------------------------------------------
local function fallbackExtractSpeechPrefix(message)
    local lower = message:lower()
    local whisperPrefixLength = #WHISPER_PREFIX
    if lower:sub(1, whisperPrefixLength) == WHISPER_PREFIX then
        local target = message:sub(whisperPrefixLength + 1):match("^(%S+)")
        if target then
            local bodyStart = message:find("%S", whisperPrefixLength + #target + 1)
            if bodyStart and bodyStart > whisperPrefixLength + #target then
                return message:sub(1, bodyStart - 1), message:sub(bodyStart)
            end
        end
        return nil
    end
    for index = 1, #SPEECH_PREFIXES do
        local prefix = SPEECH_PREFIXES[index]
        if lower:sub(1, #prefix) == prefix then
            local bodyStart = message:find("%S", #prefix + 1)
            if not bodyStart then
                return nil
            end
            return message:sub(1, bodyStart - 1), message:sub(bodyStart)
        end
    end
    return nil
end

--------------------------------------------------------------------------------
-- Fallback prefix-aware chunker (UTF-8 safe, space preferred, links atomic)
--------------------------------------------------------------------------------
-- Returns an array of prefixed chunks (possibly empty for a blank line) or nil
-- when the prefix leaves no room for at least one body character.
local function splitBodyIntoChunks(prefix, body)
    local budget = MESSAGE_BYTE_LIMIT - #prefix
    if budget < 1 then
        return nil
    end
    local chunks = {}
    local length = #body
    local position = 1
    while position <= length do
        local byte = body:byte(position)
        if byte == 32 or byte == 9 then
            position = position + 1
        else
            break
        end
    end
    if position > length then
        return chunks
    end
    local spans = collectLinkSpans(body)
    while position <= length do
        local candidateEnd = position + budget - 1
        if candidateEnd >= length then
            chunks[#chunks + 1] = prefix .. body:sub(position)
            break
        end
        candidateEnd = alignToCodepoint(body, position, candidateEnd)
        -- Never cut inside an item link: move the cut before the link. A link
        -- that alone does not fit is hard cut (aligned) as a last resort.
        local hardCutInsideLink = false
        for index = 1, #spans do
            local span = spans[index]
            if candidateEnd >= span.startIndex and candidateEnd < span.endIndex then
                if span.startIndex - 1 >= position then
                    candidateEnd = span.startIndex - 1
                else
                    hardCutInsideLink = true
                end
                break
            end
        end
        if not hardCutInsideLink then
            local scan = candidateEnd
            while scan >= position do
                local byte = body:byte(scan)
                if byte == 32 or byte == 9 then
                    candidateEnd = alignToCodepoint(body, position, scan - 1)
                    break
                end
                scan = scan - 1
            end
        end
        if candidateEnd < position then
            return nil
        end
        chunks[#chunks + 1] = prefix .. body:sub(position, candidateEnd)
        position = candidateEnd + 1
        while position <= length do
            local byte = body:byte(position)
            if byte == 32 or byte == 9 then
                position = position + 1
            else
                break
            end
        end
    end
    return chunks
end

local function fallbackSplitPrefixedMessage(prefix, body)
    if type(prefix) ~= "string" or type(body) ~= "string" or body == "" then
        return nil
    end
    local budget = MESSAGE_BYTE_LIMIT - #prefix
    if budget < 1 then
        return nil
    end
    local chunks = {}
    local cursor = 1
    local length = #body
    while cursor <= length do
        local newline = body:find("\n", cursor, true)
        local line = newline and body:sub(cursor, newline - 1) or body:sub(cursor)
        line = line:gsub("\r", "")
        local lineChunks = splitBodyIntoChunks(prefix, line)
        if not lineChunks then
            return nil
        end
        for index = 1, #lineChunks do
            chunks[#chunks + 1] = lineChunks[index]
        end
        if not newline then
            break
        end
        cursor = newline + 1
    end
    if #chunks == 0 then
        return nil
    end
    return chunks
end

--------------------------------------------------------------------------------
-- Strict validation of any chunk list (local or NobleNextLib produced)
--------------------------------------------------------------------------------
-- A chunk list is accepted only when every chunk is a non-empty string that
-- starts with ``prefix``, fits the 255 byte limit, contains no line break, and
-- the concatenation of the chunk bodies reproduces ``body`` (whitespace
-- insensitive, so boundary spaces dropped by a splitter are fine).
local function acceptChunks(candidate, prefix, body)
    if type(candidate) ~= "table" or #candidate == 0 then
        return nil
    end
    local prefixLength = #prefix
    local chunks = {}
    for index = 1, #candidate do
        local chunk = candidate[index]
        if type(chunk) ~= "string" or chunk == "" then
            return nil
        end
        chunks[index] = chunk
    end
    if chunks[1]:sub(1, prefixLength) ~= prefix then
        -- Tolerate a bodies-only splitter: restore the command on each part.
        for index = 1, #chunks do
            chunks[index] = prefix .. chunks[index]
        end
    end
    local pieces = {}
    for index = 1, #chunks do
        local chunk = chunks[index]
        if #chunk > MESSAGE_BYTE_LIMIT or #chunk <= prefixLength
            or chunk:sub(1, prefixLength) ~= prefix
            or chunk:find("\n", 1, true) or chunk:find("\r", 1, true) then
            return nil
        end
        pieces[index] = compactWhitespace(chunk:sub(prefixLength + 1))
    end
    if table.concat(pieces) ~= compactWhitespace(body) then
        return nil
    end
    return chunks
end

--------------------------------------------------------------------------------
-- NobleNextLib-1.0 Runtime.Util integration (optional, preferred when present)
--------------------------------------------------------------------------------
local function getRuntimeUtil()
    local libStub = _G.LibStub
    if libStub == nil then
        return nil
    end
    local ok, lib = pcall(libStub, "NobleNextLib-1.0", true)
    if not ok or type(lib) ~= "table" then
        return nil
    end
    local runtime = lib.Runtime
    if type(runtime) ~= "table" or type(runtime.Util) ~= "table" then
        return nil
    end
    return runtime.Util
end

local function extractSpeechPrefix(message)
    local util = getRuntimeUtil()
    if util and type(util.ExtractSpeechPrefix) == "function" then
        local ok, prefix, body = pcall(util.ExtractSpeechPrefix, message)
        if ok and type(prefix) == "string" and type(body) == "string"
            and prefix ~= "" and body ~= "" then
            -- Whitespace-insensitive validation: NobleNextLib collapses inner
            -- whitespace in the prefix, a hand typed double space must still work.
            local compactPrefix = compactWhitespace(prefix)
            local compactMessage = compactWhitespace(message)
            if compactPrefix ~= "" and compactMessage:sub(1, #compactPrefix) == compactPrefix
                and compactWhitespace(body) == compactMessage:sub(#compactPrefix + 1) then
                return prefix, body
            end
        end
    end
    return fallbackExtractSpeechPrefix(message)
end

local function splitSpeechMessage(prefix, body)
    local util = getRuntimeUtil()
    if util and type(util.SplitPrefixedMessage) == "function" then
        local ok, result = pcall(util.SplitPrefixedMessage, prefix, body, MESSAGE_BYTE_LIMIT)
        local chunks = ok and acceptChunks(result, prefix, body) or nil
        if chunks then
            return chunks
        end
        -- Tolerate a message-only signature as a second attempt.
        ok, result = pcall(util.SplitPrefixedMessage, prefix .. body, MESSAGE_BYTE_LIMIT)
        chunks = ok and acceptChunks(result, prefix, body) or nil
        if chunks then
            return chunks
        end
    end
    return acceptChunks(fallbackSplitPrefixedMessage(prefix, body), prefix, body)
end

--------------------------------------------------------------------------------
-- Patch 1: UCM_CommandPrefixSplit
--------------------------------------------------------------------------------
apply("UCM_CommandPrefixSplit", function()
    if type(ucm.SendChatMessage) ~= "function" then
        return false
    end
    if ucm.__nobleNextCompatSpeechSplit then
        return true
    end
    local originalSendChatMessage = ucm.SendChatMessage

    local function sendChunk(chunk, chatType, language, channel)
        local throttle = _G.ChatThrottleLib
        if type(throttle) == "table" and type(throttle.SendChatMessage) == "function" then
            throttle:SendChatMessage(THROTTLE_PRIORITY, THROTTLE_PREFIX, chunk,
                chatType, language, channel)
            return true
        end
        -- UCM's AceHook keeps the pristine C_ChatInfo.SendChatMessage here while
        -- the hook is active (the global itself points at UCM's own hook).
        local hooks = ucm.hooks
        local hookedNamespace = type(hooks) == "table" and hooks[_G.C_ChatInfo] or nil
        local pristine = type(hookedNamespace) == "table" and hookedNamespace.SendChatMessage or nil
        if type(pristine) == "function" then
            pristine(chunk, chatType, language, channel)
            return true
        end
        return false
    end

    ucm.SendChatMessage = function(self, msg, chatType, language, channel)
        if type(msg) == "string"
            and (#msg > MESSAGE_BYTE_LIMIT or msg:find("\n", 1, true) ~= nil) then
            local inCombatLockdown = _G.InCombatLockdown
            if type(inCombatLockdown) ~= "function" or not inCombatLockdown() then
                local prefix, body = extractSpeechPrefix(msg)
                if prefix then
                    local chunks = splitSpeechMessage(prefix, body)
                    if chunks then
                        local sentAll = true
                        for index = 1, #chunks do
                            if not sendChunk(chunks[index], chatType, language, channel) then
                                sentAll = false
                                break
                            end
                        end
                        if sentAll then
                            return
                        end
                    end
                end
            end
            -- In combat, unsplittable or non speech messages keep UCM's own
            -- taint protection: its handler refuses protected sends for us.
        end
        return originalSendChatMessage(self, msg, chatType, language, channel)
    end
    ucm.__nobleNextCompatSpeechSplit = true
    return true
end)

--------------------------------------------------------------------------------
-- Patch 2: UCM_Settings12_1_5
--
-- core.lua:84 (pristine) calls the global InterfaceOptionsFrame_OpenToCategory,
-- removed in 12.1.5, with the frame returned by AceConfigDialog:AddToBlizOptions.
-- The slash processor is wrapped instead of the vendor file: when the old global
-- is gone the Blizzard Settings panel is opened through Settings.OpenToCategory
-- (frame.name is the category ID) or, as a last resort, AceConfigDialog:Open.
--------------------------------------------------------------------------------
apply("UCM_Settings12_1_5", function()
    if type(ucm.MySlashProcessorFunc) ~= "function" then
        return false
    end
    if ucm.__nobleNextCompatSlash then
        return true
    end
    local originalSlashProcessor = ucm.MySlashProcessorFunc

    -- Returns true when the call was handled here, false when the pristine
    -- handler (legacy InterfaceOptionsFrame_OpenToCategory client) should run.
    local function openSettings()
        local globals = _G
        if type(globals.InterfaceOptionsFrame_OpenToCategory) == "function" then
            return false
        end
        local category = globals.coreOpts
        local categoryID = category
        if type(category) == "table" then
            categoryID = category.name or category.ID or category
        end
        local settings = globals.Settings
        if categoryID ~= nil and type(settings) == "table"
            and type(settings.OpenToCategory) == "function" then
            if pcall(settings.OpenToCategory, categoryID) then
                return true
            end
        end
        local libStub = globals.LibStub
        if libStub ~= nil then
            local ok, dialog = pcall(libStub, "AceConfigDialog-3.0", true)
            if ok and type(dialog) == "table" and type(dialog.Open) == "function" then
                if pcall(dialog.Open, dialog, SETTINGS_OPTIONS_TABLE) then
                    return true
                end
            end
        end
        -- Client settings API unavailable after all: /ucm stays silent instead
        -- of raising a Lua error, exactly like a missing options category.
        return true
    end

    ucm.MySlashProcessorFunc = function(self, input, editBox)
        if not openSettings() then
            return originalSlashProcessor(self, input, editBox)
        end
    end
    ucm.__nobleNextCompatSlash = true
    return true
end)
