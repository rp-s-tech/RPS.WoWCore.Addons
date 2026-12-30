local _, ns = ...

-- WoW chat markup and the GM action registry both use eight-digit ARGB.
ns.ActionColors = {
    info     = "ff57d8ff",
    create   = "ff66e58b",
    move     = "ffffd166",
    convert  = "ffc59aff",
    editor   = "ff78afff",
    transfer = "ffffab52",
    danger   = "ffff6565",
}

function ns.SetActionTone(widget, tone)
    local color = ns.ActionColors[tone]
    local apply = widget and (widget.SetActionColor or widget.SetTextColor)
    if color and apply then
        apply(widget, tonumber(color:sub(3, 4), 16) / 255, tonumber(color:sub(5, 6), 16) / 255,
            tonumber(color:sub(7, 8), 16) / 255)
    end
end

ns.WorldActionTones = {
    info="info", match="info", details="info", refresh="info",
    add="create", duplicate="create", bring="move", move="move", editgo="move",
    convertgo="convert", convertdecor="convert", fromgo="convert", convertgogroup="convert",
    convertdecorgroup="convert", fromgogroup="convert", fromgroup="convert", tools="convert",
    gotools="convert", group="convert", layout="convert",
    stock="editor", editor="editor", mover="editor", workshop="editor", behavior="editor", finish="editor",
    ["return"]="transfer", store="danger",
}

-- Only unwrap a single complete decor link. Other markup must remain visible
-- to the strict workshop reply parser, which rejects malformed messages.
local color = "|c%x%x%x%x%x%x%x%x"
local payload = "|Haddon:NobleNext:gdecor:[a-z]+:[%d:]+|h"
local label = "%[[^|%]]+%]"
local outer = color .. "(" .. payload .. label .. "|h)|r"
local inner = "(" .. payload .. ")" .. color .. "(" .. label .. ")|r|h"
function ns.UnwrapDecorLinks(message)
    if not message:find("|c", 1, true) then return message end
    return (message:gsub(outer, "%1"):gsub(inner, "%1%2|h"))
end
