local Util = LibStub("NobleNextLib-1.0").Runtime.Util

function Util.Trim(value)
    return Util.SafeString(value):match("^%s*(.-)%s*$")
end

function Util.Integer(value, minimum, maximum)
    if issecretvalue and issecretvalue(value) then return nil end
    local number = tonumber(value)
    if number and number > -math.huge and number < math.huge and number == math.floor(number)
        and (not minimum or number >= minimum) and (not maximum or number <= maximum) then return number end
end

-- Keep small IDs compatible with existing consumers; never round a uint64 through a double.
function Util.SpawnId(value)
    if issecretvalue and issecretvalue(value) then return nil end
    if type(value) == "number" then
        if not (value > 0 and value < 2^53 and value == math.floor(value)) then return nil end
        value = string.format("%.0f", value)
    end
    if type(value) ~= "string" or not value:match("^[1-9]%d*$") or #value > 20
        or (#value == 20 and value > "18446744073709551615") then return nil end
    return #value <= 10 and tonumber(value) or value
end

local function DisplayFallback(value)
    if issecretvalue and issecretvalue(value) then return "" end
    return type(value) == "string" and value or ""
end

-- Prepare editable text only. Native activation also restores alpha, focus
-- regions and chat headers; Show() alone leaves a faded edit box invisible.
function Util.InsertTextIntoChat(text)
    if type(text) ~= "string" or text == "" then return false end
    local choose = ChatFrameUtil and ChatFrameUtil.ChooseBoxForSend or ChatEdit_ChooseBoxForSend
    local activate = ChatFrameUtil and ChatFrameUtil.ActivateChat or ChatEdit_ActivateChat
    local box = choose and choose() or ChatFrame1EditBox
    if not box or box.disableActivate then return false end
    if activate then
        activate(box)
    else
        box:Show()
        if box.SetAlpha then box:SetAlpha(1) end
    end
    box:SetText(text)
    if box.SetFocus then box:SetFocus() end
    if box.HighlightText then box:HighlightText(0, 0) end
    if box.SetCursorPosition then box:SetCursorPosition(#text) end
    return true
end

-- Presentation only: never use a display fallback for IDs, permissions, sender
-- validation or command arguments. Test secrecy before comparing/converting.
function Util.SafeString(value, fallback)
    if issecretvalue and issecretvalue(value) then
        return DisplayFallback(fallback)
    end
    local kind = type(value)
    if kind == "string" or kind == "number" or kind == "boolean" then
        return tostring(value)
    end
    -- Do not invoke __tostring on arbitrary objects or inspect secret tables.
    return DisplayFallback(fallback)
end

-- ---------------------------------------------------------------------------
-- Chat speech commands
-- ---------------------------------------------------------------------------
-- Commands whose payload can be split over several whisper messages. Entries
-- are canonical lowercase commands; the matcher requires whitespace after the
-- command so ".nnsay" never swallows ".nnsayemote". ".npc whisper" is handled
-- separately below because the target name belongs to the retained prefix.
local SPEECH_COMMANDS = {
    ".nnsayemote", ".nnsay", ".nnemote", ".nnyell",
    ".npc textemote", ".npc say", ".npc yell",
    ".pet say", ".pet emote", ".rps say", ".rps emote",
}

local function SpeechCommandPattern(command)
    -- Escape the leading dot and accept any whitespace run between words.
    return "^" .. command:gsub("%.", "%%."):gsub(" ", "%%s+") .. "%f[%s]"
end

local SpeechPatterns = {}
for _, command in ipairs(SPEECH_COMMANDS) do
    SpeechPatterns[#SpeechPatterns + 1] = {
        command = command,
        pattern = SpeechCommandPattern(command),
    }
end
local WHISPER_PATTERN = SpeechCommandPattern(".npc whisper")

-- Returns the retained command prefix and the message body, or nil when the
-- text is not a recognised speech command / has no body. The prefix keeps the
-- original letter case, includes the whisper target, and always ends with
-- exactly one ASCII space. The body has leading/trailing whitespace trimmed;
-- inner newlines are preserved for SplitPrefixedMessage.
function Util.ExtractSpeechPrefix(cmd)
    if type(cmd) ~= "string" then return nil end
    if issecretvalue and issecretvalue(cmd) then return nil end
    local text = cmd:match("^%s*(.-)%s*$")
    if not text or text == "" or text:sub(1, 1) ~= "." then return nil end
    local lower = text:lower()

    local _, whisperEnd = lower:find(WHISPER_PATTERN)
    if whisperEnd then
        local target, body = text:sub(whisperEnd + 1):match("^%s+(%S+)(.*)$")
        if target then
            body = body:match("^%s*(.-)%s*$")
            if body ~= "" then
                local head = text:sub(1, whisperEnd):gsub("%s+", " ")
                return head .. " " .. target .. " ", body
            end
        end
        return nil
    end

    for _, entry in ipairs(SpeechPatterns) do
        local _, commandEnd = lower:find(entry.pattern)
        if commandEnd then
            local body = text:sub(commandEnd + 1):match("^%s+(.*)$")
            if body then
                body = body:match("^%s*(.-)%s*$")
                if body ~= "" then
                    local head = text:sub(1, commandEnd):gsub("%s+", " ")
                    return head .. " ", body
                end
            end
            return nil
        end
    end
    return nil
end

local function IsContinuationByte(value)
    return value ~= nil and value >= 0x80 and value <= 0xBF
end

local function Utf8SequenceLength(first)
    if not first or first < 0x80 then return 1 end
    if first >= 0xC2 and first <= 0xDF then return 2 end
    if first >= 0xE0 and first <= 0xEF then return 3 end
    if first >= 0xF0 and first <= 0xF4 then return 4 end
    return 1
end

-- Largest position <= limit that is a UTF-8 codepoint boundary. A codepoint
-- is never split even when it is wider than the whole budget (caller emits it
-- alone); malformed bytes fall back to a single-byte step.
local function Utf8SafeCut(text, limit)
    local length = #text
    if limit > length then limit = length end
    local position = limit
    while position > 0 and IsContinuationByte(text:byte(position + 1)) do
        position = position - 1
    end
    return position
end

-- Spans of complete WoW hyperlinks (|H...|h...|h). They are atomic so a
-- message can never be cut inside a link the client would then not render.
local function HyperlinkSpans(text)
    local spans = {}
    local position = 1
    while position <= #text do
        local linkStart = text:find("|H", position, true)
        if not linkStart then break end
        local linkDataEnd = text:find("|h", linkStart + 2, true)
        if not linkDataEnd then break end
        local linkEnd = text:find("|h", linkDataEnd + 2, true)
        if not linkEnd then break end
        spans[#spans + 1] = { linkStart, linkEnd + 1 }
        position = linkEnd + 2
    end
    return spans
end

local function SpanContaining(spans, position)
    for _, span in ipairs(spans) do
        if position >= span[1] and position <= span[2] then return span end
    end
end

local function TrimLineWhitespace(line)
    line = line:gsub("\r$", "")
    return line:match("^[ \t]*(.-)[ \t]*$")
end

local function SplitLine(line, budget)
    local parts = {}
    local length = #line
    local spans = HyperlinkSpans(line)
    local start = 1
    while start <= length do
        if length - start + 1 <= budget then
            parts[#parts + 1] = line:sub(start)
            break
        end
        local candidate = start + budget - 1
        local span = SpanContaining(spans, candidate)
        if span and span[1] > start then
            -- Keep the whole link for the next part; break before it instead.
            candidate = span[1] - 1
            span = nil
        end
        if span then
            -- A single hyperlink is wider than the budget: keep it intact.
            parts[#parts + 1] = line:sub(start, span[2])
            start = span[2] + 1
            while start <= length and (line:sub(start, start) == " " or line:sub(start, start) == "\t") do
                start = start + 1
            end
        else
            local cut
            local position = candidate
            while position >= start do
                local char = line:sub(position, position)
                if (char == " " or char == "\t") and not SpanContaining(spans, position) then
                    cut = position
                    break
                end
                position = position - 1
            end
            if cut then
                local finish = cut - 1
                while finish >= start and not SpanContaining(spans, finish)
                    and (line:sub(finish, finish) == " " or line:sub(finish, finish) == "\t") do
                    finish = finish - 1
                end
                if finish >= start then parts[#parts + 1] = line:sub(start, finish) end
                start = cut + 1
                while start <= length and (line:sub(start, start) == " " or line:sub(start, start) == "\t") do
                    start = start + 1
                end
            else
                local safe = Utf8SafeCut(line, candidate)
                if safe < start then
                    local finish = math.min(length, start + Utf8SequenceLength(line:byte(start)) - 1)
                    parts[#parts + 1] = line:sub(start, finish)
                    start = finish + 1
                else
                    parts[#parts + 1] = line:sub(start, safe)
                    start = safe + 1
                end
            end
        end
    end
    return parts
end

-- Splits a speech command body into complete messages: every returned string
-- already carries the prefix and is at most maxBytes bytes. Newlines split
-- lines (empty lines are skipped, so the newline itself is not part of any
-- chunk). Word boundaries are preferred, then UTF-8 codepoint boundaries;
-- hyperlinks are kept intact. Returns {} when nothing can fit.
function Util.SplitPrefixedMessage(prefix, body, maxBytes)
    if type(prefix) ~= "string" then prefix = Util.SafeString(prefix) end
    if issecretvalue and issecretvalue(prefix) then return {} end
    if type(body) ~= "string" or body == "" then return {} end
    if issecretvalue and issecretvalue(body) then return {} end
    local limit = tonumber(maxBytes)
    if limit == nil then limit = 255 end
    if not (limit > 0) or limit ~= limit then return {} end
    limit = math.floor(limit)
    local budget = limit - #prefix
    if budget < 1 then return {} end
    local chunks = {}
    for rawLine in (body .. "\n"):gmatch("(.-)\n") do
        local line = TrimLineWhitespace(rawLine)
        if line ~= "" then
            for _, part in ipairs(SplitLine(line, budget)) do
                chunks[#chunks + 1] = prefix .. part
            end
        end
    end
    return chunks
end
