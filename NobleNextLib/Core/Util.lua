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
