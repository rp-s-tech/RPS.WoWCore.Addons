local _, ns = ...
local P = ns.Properties

local MAX_GENERATION = "18446744073709551615"
local MAX_VALUE = 4294967295

local function Less(a, b)
    return #a < #b or (#a == #b and a < b)
end

local function Unsigned(value)
    if #value <= 10 and not value:match("^0%d") then
        local n = tonumber(value)
        if n <= MAX_VALUE then return n end
    end
end

local function DecodeRows(rows)
    local result = {}
    if rows == "" then return result end
    for row in (rows .. ";"):gmatch("(.-);") do
        local original, client, a, b, c, free, placed = row:match(
            "^([1-9]%d*),([1-9]%d*),(%d+),(%d+),(%d+),(%d+),(%d+)$")
        if not original or not Unsigned(original) or not Unsigned(client)
            or not Unsigned(a) or not Unsigned(b) or not Unsigned(c) then return end
        free, placed = Unsigned(free), Unsigned(placed)
        if not free or not placed or (free == 0 and placed == 0) then return end
        local dyes = a .. "," .. b .. "," .. c
        result[#result + 1] = {
            key = original .. "," .. client .. "," .. dyes,
            original = original, client = tonumber(client), dyes = dyes, free = free, placed = placed,
        }
    end
    return result
end

local function AddRows(batch, rows)
    local view = batch.view
    for _, row in ipairs(rows) do
        batch.copies = batch.copies + row.free + row.placed
        if batch.copies > MAX_VALUE or batch.seen[row.key] then return false end
        batch.seen[row.key] = true
        -- Several original decor entries can share one client catalog variant.
        local id, dyes = row.client, row.dyes
        if row.free > 0 then
            local key = row.original .. "," .. dyes
            view.clients[key] = view.clients[key] == nil and id or false
        end
        if not view.counts[id] then view.counts[id], view.placed[id] = {}, {} end
        local counts, placed = view.counts[id], view.placed[id]
        counts[dyes] = (counts[dyes] or 0) + row.free
        placed[dyes] = (placed[dyes] or 0) + row.placed
        view.total = view.total + row.free
    end
    return true
end

-- Exterior aliases are supplied by the plot. A missing or ambiguous mapping
-- must never fall back to the original record ID, even for an undyed copy.
function P.WorldStockStack(view, entry, colors)
    if not view or not view.clients or not colors then return end
    local dyes = colors:gsub(" / ", ",")
    local client = view.clients[entry .. "," .. dyes]
    if client then return view.counts[client][dyes], client, dyes end
end

-- Only Editor.lua supplies the current personal plot after validating the sender.
-- Keep the generation on the plot even when disabling the view or changing mode.
function P.ReceiveWorldStock(plot, body)
    if #body > 235 then return end
    local stock = plot.worldStock
    local serial, enabled = body:match("^C|([1-9]%d*)|personal|([01])$")
    if serial then
        if serial ~= plot.serial then return end
        if enabled == "1" and not stock then
            plot.worldStock = {}
            return true
        elseif enabled == "0" and stock then
            plot.worldStock = nil
            return true
        end
        return
    end
    if not stock then return end

    local owner, generation, part, parts, rows = body:match(
        "^S|([1-9]%d*)|([1-9]%d*)|(%d+)|(%d+)|(.*)$")
    if owner ~= plot.serial or Less(MAX_GENERATION, generation)
        or (plot.stockGeneration and Less(generation, plot.stockGeneration)) then return end
    local changed = stock.view ~= nil
    -- Assembly failed on the server. An empty shelf would instead be 1|1|.
    if part == "0" and parts == "0" and rows == "" then
        if generation == plot.stockGeneration and not stock.batch then return end
        plot.stockGeneration, stock.batch, stock.view = generation, nil, nil
        return changed
    end
    part, parts = Unsigned(part), Unsigned(parts)
    if not part or not parts or part == 0 or part > parts or parts > 4096 or (rows == "" and parts ~= 1) then return end
    local batch = stock.batch
    if generation == plot.stockGeneration then
        if not batch then return end
        if batch.parts ~= parts or (batch.pages[part] and batch.pages[part] ~= rows) then
            stock.batch = nil
            return
        end
        if batch.pages[part] then return end
    end

    local decoded = DecodeRows(rows)
    if not decoded then return end
    if generation ~= plot.stockGeneration then
        batch = {
            parts = parts, received = 0, pages = {}, seen = {}, copies = 0,
            view = { counts = {}, placed = {}, clients = {}, total = 0 },
        }
        plot.stockGeneration, stock.batch, stock.view = generation, batch, nil
    end
    if not AddRows(batch, decoded) then
        stock.batch = nil
        return changed
    end
    batch.pages[part] = rows
    batch.received = batch.received + 1
    if batch.received == parts then
        stock.view, stock.batch = batch.view, nil
        return true
    end
    return changed
end
