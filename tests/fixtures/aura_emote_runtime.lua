-- Runtime harness for the aura/emote contracts.
-- Loaded by test_aura_emote_runtime.py; it never touches a live game, database
-- or installation. Each case builds a fresh sandbox in its own Lua state.
--
-- Server side  : NobleNextLua/Modules/AurasEmotes/NNAuraEmoteInit.lua
--                + the real generated NNAuraEmoteData.lua whitelist.
-- Client side  : the real Addons/NobleNextDB/Init.lua, Auras.lua and Emotes.lua
--                plus the real Addons/NobleNext/Modules/AurasEmotes/Init.lua.
local cases = {}

local function assertContains(text, needle, reason)
    assert(type(text) == "string", "expected text, got " .. tostring(text))
    assert(text:find(needle, 1, true), (reason or "missing text") .. ": " .. tostring(needle)
        .. " in " .. text)
end

-- The client rows embed WoW color escapes (|cAARRGGBB ... |r); strip them before
-- checking the visible text.
local function stripColors(text)
    assert(type(text) == "string", "expected text, got " .. tostring(text))
    return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- Strict UTF-8 validation: a cut inside a multi-byte character leaves a lead
-- byte without continuations, which this helper rejects.
local function assertValidUtf8(text, reason)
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

local function utf8Length(text)
    local count = 0
    for _ in text:gmatch("[\1-\127\194-\244][\128-\191]*") do count = count + 1 end
    return count
end

-- ===========================================================================
-- Server: .rps paura / .rps pemote command handler
-- ===========================================================================
local function newUnit(name, guid)
    local unit = {
        name = name,
        guid = guid,
        auras = {},
        messages = {},
        addCalls = {},
        removeCalls = {},
        emoteCalls = {},
    }
    function unit:GetName() return self.name end
    function unit:GetGUIDLow() return self.guid end
    function unit:SendBroadcastMessage(message) table.insert(self.messages, message) end
    function unit:SendSysMessage(message) table.insert(self.messages, message) end
    function unit:HasAura(spellId) return self.auras[spellId] == true end
    function unit:AddAura(spellId, target)
        self.auras[spellId] = true
        table.insert(self.addCalls, { spellId = spellId, target = target })
    end
    function unit:RemoveAura(spellId)
        self.auras[spellId] = nil
        table.insert(self.removeCalls, spellId)
    end
    function unit:EmoteState(emoteId) table.insert(self.emoteCalls, emoteId) end
    return unit
end

local function lastMessage(unit)
    return unit.messages[#unit.messages]
end

local function assertNoSpellIds(messages, data)
    for _, message in ipairs(messages) do
        assert(not message:find("spellId", 1, true), "message leaks the spellId field: " .. message)
        assert(not message:find("BlizzID", 1, true), "message leaks the BlizzID field: " .. message)
        for _, entry in pairs(data.Auras) do
            local spellId = tostring(entry.spellId)
            assert(not message:find(spellId, 1, true),
                "message leaks server spell ID " .. spellId .. ": " .. message)
        end
    end
end

local function serverEnvironment()
    local env = { now = 10000, events = {}, logs = {}, modules = {}, errors = {} }

    _G.NN_BOOTSTRAP_ACTIVE = true
    _G.NN_MOD_AURAS_EMOTES_BOOTSTRAPPED = nil
    _G.GetStateMapId = function() return -1 end
    _G.GetCurrTime = function() return env.now end
    _G.RegisterPlayerEvent = function(event, handler)
        env.events[event] = handler
        return true
    end

    local noble = {}
    function noble.IsMainState() return true end
    function noble.Log(module, details)
        table.insert(env.logs, tostring(module) .. ": " .. tostring(details))
    end
    function noble.LogError(module, details)
        table.insert(env.errors, tostring(module) .. ": " .. tostring(details))
    end
    function noble.RegisterModule(name, info) env.modules[name] = info end
    package.preload["NobleNext"] = function() return noble end
    package.path = ROOT .. "/NobleNextLua/?.lua;" .. package.path

    env.player = newUnit("Тестер", 42)
    env.other = newUnit("Цель", 43)
    env.M = assert(loadfile(ROOT .. "/NobleNextLua/Modules/AurasEmotes/NNAuraEmoteInit.lua"))()
    assert(noble.AurasEmotes == env.M, "the native aura and emote commands must find their Lua entry point")
    env.Data = assert(require("Modules.AurasEmotes.NNAuraEmoteData"))

    function env:raw(command, player)
        return self.M.OnCoreCommand(player or self.player, command)
    end
    function env:run(command, player)
        self.now = self.now + 1000
        return self:raw(command, player)
    end
    return env
end

function cases.server_toggle_aura()
    local env = serverEnvironment()
    local player, other = env.player, env.other
    player.GetSelection = function() return other end
    assert(not env.events[42], "ON_COMMAND must not bypass core RBAC")
    assert(env.events[4], "ON_LOGOUT (4) must be registered")
    local entry = env.Data.Auras[1]
    assert(type(entry) == "table" and type(entry.spellId) == "number",
        "server whitelist must expose aura 1 with a spell ID")

    assert(env:run(".rps paura 1") == false, "aura command is handled")
    assert(#player.addCalls == 1, "first call applies the aura")
    assert(player.addCalls[1].spellId == entry.spellId)
    assert(player.addCalls[1].target == player,
        "AddAura must target the player even when another unit is selected")
    assert(player:HasAura(entry.spellId))
    assert(#other.addCalls == 0 and #other.removeCalls == 0 and #other.messages == 0,
        "selected target must never receive the aura")
    assertContains(lastMessage(player), "Применена аура #1: " .. entry.name .. ".")

    assert(env:run(".rps paura 1") == false, "second call is handled")
    assert(#player.addCalls == 1, "second call never applies twice")
    assert(#player.removeCalls == 1, "second call removes the aura")
    assert(player.removeCalls[1] == entry.spellId)
    assert(not player:HasAura(entry.spellId))
    assertContains(lastMessage(player), "Снята аура #1: " .. entry.name .. ".")

    assert(env:run("rps taura 1") == false)
    assert(other:HasAura(entry.spellId) and not player:HasAura(entry.spellId),
        "target aura must affect the selection only")
    assert(env:run("rps taura off 1") == false)
    assert(not other:HasAura(entry.spellId), "the target command removes its aura")
    player.GetSelection = function() return nil end
    assert(env:run("rps taura 1") == false)
    assert(#other.addCalls == 1 and #player.addCalls == 1, "no target means no aura")
    assertNoSpellIds(player.messages, env.Data)
end

function cases.server_off_and_clear()
    local env = serverEnvironment()
    local player = env.player
    local data = env.Data

    env:run(".rps paura 1")
    env:run(".rps paura 2")
    assert(player:HasAura(data.Auras[1].spellId) and player:HasAura(data.Auras[2].spellId))
    assert(#player.removeCalls == 0)

    env:run(".rps paura off 1")
    assert(#player.removeCalls == 1 and player.removeCalls[1] == data.Auras[1].spellId)
    assert(not player:HasAura(data.Auras[1].spellId))
    assertContains(lastMessage(player), "Снята аура #1")

    env:run(".rps paura remove 2")
    assert(#player.removeCalls == 2 and player.removeCalls[2] == data.Auras[2].spellId)
    assert(not player:HasAura(data.Auras[2].spellId))

    env:run(".rps paura 1")
    env:run(".rps paura 2")
    env:run(".rps paura 3")
    local removals = #player.removeCalls
    env:run(".rps paura clear")
    assert(#player.removeCalls == removals + 3, "clear removes every applied catalog aura")
    for index = 1, 3 do
        assert(not player:HasAura(data.Auras[index].spellId))
    end
    assertContains(lastMessage(player), "Снято аур: 3.")
    assertNoSpellIds(player.messages, data)
end

function cases.server_rejects_bad_aura_ids()
    local env = serverEnvironment()
    local player = env.player

    env:run(".rps paura off")
    assertContains(lastMessage(player), "Использование")

    for _, command in ipairs({
        ".rps paura 999999",
        ".rps paura abc",
        ".rps paura -1",
        ".rps paura 0",
        ".rps paura off 999999",
        ".rps paura off abc",
        ".rps paura remove -5",
    }) do
        local before = #player.messages
        assert(env:run(command) == false, command .. " is handled")
        assert(#player.addCalls == 0 and #player.removeCalls == 0,
            command .. " must not touch auras")
        assert(#player.messages > before, command .. " must notify the player")
    end
    assertContains(lastMessage(player), "Неизвестный ID ауры")

    local helpMessages = #player.messages
    env:run(".rps paura")
    assert(#player.messages > helpMessages, "an empty aura command prints the help")
    assertContains(lastMessage(player), "эта справка")
    assert(#player.addCalls == 0 and #player.removeCalls == 0)
end

function cases.server_emotes()
    local env = serverEnvironment()
    local player, other = env.player, env.other
    local entry = env.Data.Emotes[21]
    assert(type(entry) == "table" and type(entry.name) == "string")

    assert(env:run(".rps pemote 21") == false)
    assert(#player.emoteCalls == 1 and player.emoteCalls[1] == 21)
    assert(#other.emoteCalls == 0 and #other.messages == 0)
    assertContains(lastMessage(player), "Применена эмоция #21: " .. entry.name .. ".")

    player.GetSelection = function() return other end
    other.ToCreature = function() return nil end
    env:run(".rps temote 21")
    assert(#other.emoteCalls == 0, "a player is not an NPC")
    other.ToCreature = function() return other end
    env:run(".rps temote 21")
    env:run(".rps temote clear")
    env:run(".rps temote 999999")
    assert(#other.emoteCalls == 2 and other.emoteCalls[1] == 21 and other.emoteCalls[2] == 0)
    player.GetSelection = function() return nil end
    env:run(".rps temote 21")
    assert(#player.emoteCalls == 1, "missing NPC must never redirect to self")

    assert(env:run(".rps pemote 0") == false)
    assert(#player.emoteCalls == 2 and player.emoteCalls[2] == 0)
    assertContains(lastMessage(player), "Эмоция сброшена.")

    env:run(".rps pemote clear")
    assert(player.emoteCalls[3] == 0, "clear resets the emote state")
    local calls = #player.emoteCalls

    env:run(".rps pemote 999999")
    assert(#player.emoteCalls == calls, "unknown emote IDs are rejected")
    assertContains(lastMessage(player), "Неизвестный ID эмоции")

    env:run(".rps pemote abc")
    assert(#player.emoteCalls == calls)
    assertContains(lastMessage(player), "Неизвестный ID эмоции")

    local helpMessages = #player.messages
    env:run(".rps pemote")
    assert(#player.messages > helpMessages)
    assert(#player.emoteCalls == calls)
end

function cases.server_unrelated_commands()
    local env = serverEnvironment()
    local player = env.player

    assert(env:run(".rps status") == true, ".rps status is not ours")
    assert(env:run(".npc info") == true, ".npc info is not ours")
    assert(env:run("rps") == true)
    assert(env:run(".rps phase list") == true)
    assert(env:run("aura") == true)
    assert(env:run("") == true)
    assert(env.M.OnCoreCommand(player, nil) == true)
    assert(env.M.OnCoreCommand(player, 42) == true)
    assert(env.M.OnCoreCommand(nil, ".rps paura 1") == true,
        "console invocations must fall through to other modules")

    assert(env:run(".rps paura") == false, "the aura root is claimed")
    assert(env:run(".rps pemote") == false, "the emote root is claimed")
    assert(#player.addCalls == 0 and #player.removeCalls == 0 and #player.emoteCalls == 0)
end

function cases.server_throttle()
    local env = serverEnvironment()
    local player, other = env.player, env.other
    env.now = 50000

    assert(env:raw(".rps paura 1") == false)
    assert(#player.addCalls == 1)
    assert(env:raw(".rps paura 1") == false)
    assert(#player.addCalls == 1 and #player.removeCalls == 0, "commands are throttled per player")

    assert(env:raw(".rps paura 1", other) == false)
    assert(#other.addCalls == 1, "the throttle is keyed per player")

    env.M.ClearThrottle(player)
    assert(env:raw(".rps paura 1") == false)
    assert(#player.removeCalls == 1, "ClearThrottle allows the next command")

    assert(env:raw(".rps paura 2", player) == false)
    assert(#player.addCalls == 1, "event handler keeps the same throttle")
    assert(env.events[4](nil, player) == nil)
    assert(env:raw(".rps paura 2", player) == false)
    assert(#player.addCalls == 2, "logout clears the throttle entry")
end

-- ===========================================================================
-- Client: NobleNextDB catalogs + NobleNext AurasEmotes module
-- ===========================================================================
local WidgetMethods = {}
local WidgetMeta = { __index = WidgetMethods }

local function newWidget(env, kind, parent)
    local widget = {
        env = env,
        kind = kind or "Frame",
        parent = parent,
        children = {},
        scripts = {},
        shown = true,
        width = 90,
        height = 24,
    }
    if parent and parent.children then table.insert(parent.children, widget) end
    table.insert(env.widgets, widget)
    return setmetatable(widget, WidgetMeta)
end

function WidgetMethods:SetPoint() end
function WidgetMethods:SetAllPoints() end
function WidgetMethods:ClearAllPoints() end
function WidgetMethods:SetSize(width, height) self.width, self.height = width, height end
function WidgetMethods:SetWidth(width) self.width = width end
function WidgetMethods:SetHeight(height) self.height = height end
function WidgetMethods:GetWidth() return self.width end
function WidgetMethods:GetHeight() return self.height end
function WidgetMethods:SetText(text) self.text = tostring(text) end
function WidgetMethods:GetText() return self.text end
function WidgetMethods:SetTextColor() end
function WidgetMethods:SetJustifyH() end
function WidgetMethods:SetJustifyV() end
function WidgetMethods:SetWordWrap() end
function WidgetMethods:SetAlpha() end
function WidgetMethods:SetScale() end
function WidgetMethods:SetScript(event, handler) self.scripts[event] = handler end
function WidgetMethods:GetScript(event) return self.scripts[event] end
function WidgetMethods:HookScript(event, handler)
    if not self.scripts[event] then self.scripts[event] = handler end
end
function WidgetMethods:RegisterEvent() end
function WidgetMethods:UnregisterEvent() end
function WidgetMethods:CreateFontString(name, layer, template)
    return newWidget(self.env, "FontString", self)
end
function WidgetMethods:CreateTexture() return newWidget(self.env, "Texture", self) end
function WidgetMethods:Show()
    self.shown = true
    local handler = self.scripts.OnShow
    if handler then handler(self) end
end
function WidgetMethods:Hide() self.shown = false end
function WidgetMethods:IsShown() return self.shown end
function WidgetMethods:SetShown(shown) self.shown = shown and true or false end
function WidgetMethods:SetActiveState(active) self.active = active and true or false end
function WidgetMethods:SetEnabled() end
function WidgetMethods:Enable() end
function WidgetMethods:Disable() end
function WidgetMethods:SetScrollChild() end
function WidgetMethods:SetFocus() end
function WidgetMethods:ClearFocus() end
function WidgetMethods:SetAutoFocus() end
function WidgetMethods:SetMaxLetters() end
function WidgetMethods:SetCursorPosition() end
function WidgetMethods:HighlightText() end

local function clientEnvironment(options)
    options = options or {}
    local env = {
        widgets = {},
        prints = {},
        errors = {},
        sends = {},
        timers = {},
        modules = {},
        slash = {},
        shown = {},
        createCalls = {},
        editCalls = {},
        macros = {},
        macroIndex = {},
        macroNames = {},
        playerName = options.playerName or "Тестер",
        combat = false,
        secret = nil,
        favorites = options.favorites or {},
    }

    _G.NobleNextData = nil
    _G.NobleNextDB = { favorites = env.favorites }
    _G.InCombatLockdown = function() return env.combat end
    _G.UnitName = function(unit)
        assert(unit == "player", "unexpected unit: " .. tostring(unit))
        return env.playerName
    end
    _G.issecretvalue = function(value)
        return env.secret ~= nil and value == env.secret
    end
    _G.SendChatMessage = function(message, chatType, language, target)
        table.insert(env.sends, {
            message = message,
            chatType = chatType,
            language = language,
            target = target,
        })
    end
    _G.CreateFrame = function(kind, name, parent) return newWidget(env, kind, parent) end
    _G.C_Timer = { After = function(delay, callback) table.insert(env.timers, callback) end }
    _G.LibStub = nil
    _G.GameTooltip = nil
    _G.MAX_CHARACTER_MACROS = 18
    _G.MAX_ACCOUNT_MACROS = 18
    _G.GetMacroIndexByName = function(name) return env.macroIndex[name] or 0 end
    _G.GetMacroInfo = function(index) return env.macroNames[index] end
    _G.CreateMacro = function(name, icon, body, isCharacter)
        table.insert(env.createCalls, {
            name = name,
            icon = icon,
            body = body,
            character = isCharacter,
        })
        local index = #env.macroNames + 1
        env.macroNames[index] = name
        env.macroIndex[name] = index
        env.macros[name] = body
        return index
    end
    _G.EditMacro = function(index, name, icon, body)
        table.insert(env.editCalls, { index = index, name = name, icon = icon, body = body })
        env.macros[name] = body
        return true
    end

    local ns = {}
    ns.NNL = {
        Scroll = {
            CreateList = function(parent, listOptions)
                local list = { parent = parent, rows = nil, setPointCalls = 0 }
                function list:SetRows(rows)
                    self.rows = rows
                    env.rows = rows
                end
                function list:SetPoint() self.setPointCalls = self.setPointCalls + 1 end
                env.listOptions = listOptions
                env.list = list
                return list
            end,
        },
        Widgets = {
            CreateEditBox = function(parent)
                local box = newWidget(env, "EditBox", parent)
                box.text = ""
                box.SetText = function(self, text)
                    self.text = text or ""
                    local handler = self.scripts.OnTextChanged
                    if handler then handler(self) end
                end
                box.GetText = function(self) return self.text or "" end
                env.search = box
                return box
            end,
            CreateDropdown = function(parent, options)
                options = options or {}
                local dropdown = newWidget(env, "Dropdown", parent)
                dropdown.defaultText = options.defaultText
                dropdown.menu = options.menu
                dropdown.SetDefaultText = function(self, text) self.defaultText = text end
                dropdown.GenerateMenu = function() end
                env.dropdown = dropdown
                return dropdown
            end,
        },
    }
    function ns.Print(message) table.insert(env.prints, tostring(message)) end
    function ns.PrintError(message) table.insert(env.errors, tostring(message)) end
    function ns.RegisterModule(name, init, description)
        env.modules[name] = init
        return true
    end
    function ns.RegisterSlashCommand(name, handler, aliases)
        env.slash[name] = handler
        return true
    end
    function ns.ShowModule(id)
        table.insert(env.shown, id)
        return true
    end

    local dbNamespace = {}
    local function load(relativePath, addon, namespace)
        assert(loadfile(ROOT .. relativePath))(addon, namespace)
    end
    load("/Addons/NobleNextDB/creature_templates/Manifest.lua", "NobleNextDB", dbNamespace)
    load("/Addons/NobleNextDB/Init.lua", "NobleNextDB", dbNamespace)
    load("/Addons/NobleNextDB/auras_emotes/Auras.lua", "NobleNextDB", dbNamespace)
    load("/Addons/NobleNextDB/auras_emotes/Emotes.lua", "NobleNextDB", dbNamespace)
    env.api = assert(_G.NobleNextData, "NobleNextDB must publish its API")
    -- Optional synthetic catalogs keep the sorting and tag cases independent of
    -- the generated catalog volume. Without them the real data is used.
    if options.auras then
        _G.NobleNextData.GetAuras = function() return options.auras end
    end
    if options.emotes then
        _G.NobleNextData.GetEmotes = function() return options.emotes end
    end
    load("/Addons/NobleNext/Modules/AurasEmotes/Init.lua", "NobleNext", ns)
    env.ns = ns

    env.parent = newWidget(env, "Frame")
    local init = assert(env.modules["Ауры и эмоции"], "AurasEmotes module is registered")
    env.frame = init(env.parent)
    assert(env.frame, "module init returns its frame")

    function env:click(widget)
        assert(widget, "widget not found")
        local handler = widget.scripts and widget.scripts.OnClick
        assert(type(handler) == "function", "widget has no OnClick handler")
        handler(widget)
    end
    function env:findButton(text)
        for _, widget in ipairs(self.widgets) do
            if widget.kind == "Button" and widget.text == text then return widget end
        end
        return nil
    end
    function env:findChildButton(parent, text)
        for _, child in ipairs(parent.children) do
            if child.kind == "Button" and child.text == text then return child end
            local nested = self:findChildButton(child, text)
            if nested then return nested end
        end
        return nil
    end
    function env:status()
        for index = #self.widgets, 1, -1 do
            local widget = self.widgets[index]
            local text = widget.kind == "FontString" and widget.text or nil
            if text and (text:find("Всего в каталоге", 1, true)
                or text:find("Ничего не найдено", 1, true)
                or text:find("В избранном", 1, true)) then
                return text
            end
        end
        return nil
    end
    function env:openAuras()
        assert(type(self.slash["NNAURA"]) == "function", "NNAURA slash command is registered")
        self.slash["NNAURA"]()
        assert(self.list and self.rows, "catalog rows were published to the list")
    end
    function env:searchFor(text)
        assert(self.search, "search box was created")
        self.search:SetText(text)
    end
    function env:rowById(id)
        for _, row in ipairs(self.rows or {}) do
            if row.id == id then return row end
        end
        return nil
    end
    function env:render(row)
        assert(row, "catalog row not found")
        assert(type(self.listOptions.renderRow) == "function", "row renderer is available")
        local button = newWidget(self, "Button", self.list and self.list.parent or self.parent)
        self.listOptions.renderRow(button, row)
        return button
    end
    function env:findLabel(substring)
        for _, widget in ipairs(self.widgets) do
            if widget.kind == "FontString" and type(widget.text) == "string"
                and widget.text:find(substring, 1, true) then
                return widget
            end
        end
        return nil
    end
    function env:hover(button)
        local handler = button.scripts and button.scripts.OnEnter
        assert(type(handler) == "function", "row has no OnEnter handler")
        handler(button)
    end
    function env:clickRow(row)
        assert(type(self.listOptions.onClick) == "function", "list row click handler is wired")
        self.listOptions.onClick(row)
    end
    function env:tagMenu()
        assert(self.dropdown and type(self.dropdown.menu) == "function", "tag dropdown exists")
        local entries = {}
        local root = {}
        function root:CreateRadio(label, selected, select)
            entries[#entries + 1] = { label = label, selected = selected, select = select }
        end
        self.dropdown.menu(self.dropdown, root)
        return entries
    end
    function env:selectTagPrefix(prefix)
        for _, entry in ipairs(self:tagMenu()) do
            if entry.label:find(prefix, 1, true) then
                entry.select()
                return entry
            end
        end
        error("tag menu entry not found: " .. tostring(prefix))
    end
    return env
end

function cases.client_catalog()
    local env = clientEnvironment()
    local api = env.api
    assert(#api.GetAuras() == 1602, "client aura catalog must expose 1602 entries")
    assert(#api.GetEmotes() == 182, "client emote catalog must expose 182 entries")

    for _, entry in ipairs(api.GetAuras()) do
        assert(type(entry.id) == "number" and entry.id % 1 == 0)
        assert(type(entry.name) == "string" and entry.name ~= "")
        assert(type(entry.about) == "string")
        assert(entry.spellId == nil and entry.BlizzID == nil and entry.spellid == nil,
            "the client catalog must not know server spell IDs")
    end
    for _, entry in ipairs(api.GetEmotes()) do
        assert(type(entry.id) == "number" and entry.id % 1 == 0)
        assert(entry.spellId == nil and entry.BlizzID == nil)
    end

    assert(api.GetAura(1) and api.GetAura(1).name == "Камуфляж")
    assert(api.GetAura(999999) == nil)
    assert(api.GetEmote(21) and api.GetEmote(21).name == "Аплодировать")
    assert(api.GetEmote(999999) == nil)

    env:openAuras()
    assert(#env.rows == 1602, "the module publishes the full aura catalog")
    assert(env.rows[4].about == "" and #env.rows[4].tags == 2, "tag-only auras show the tags once")
    assert(env.rows[10].about == "Другое название: Сидеть.", "keep alternative names after tags")
    assert(env.rows[37].about == "Предмет. Персонаж держит в руке корзину. Другое название: Нести в руках корзину с фруктами, Корзина с яблоками.")
    assertContains(api.GetAura(4).about, "Теги:", "the original catalog stays intact")
    env:click(env:findButton("Эмоции"))
    assert(#env.rows == 182, "the module publishes the full emote catalog")
end

function cases.client_search()
    local env = clientEnvironment()
    env:openAuras()
    local total = #env.rows

    env:searchFor("21")
    assert(#env.rows > 0 and #env.rows < total, "ID search filters the catalog")
    local found21 = false
    for _, row in ipairs(env.rows) do
        local haystack = string.format("%d %s %s", row.id, row.name, row.about)
        assert(haystack:find("21", 1, true), "every row must match the ID query")
        if row.id == 21 then found21 = true end
    end
    assert(found21, "aura 21 is found by ID")

    env:searchFor("Арфа")
    assert(#env.rows > 0 and #env.rows < total, "name search filters the catalog")
    local foundAura = false
    for _, row in ipairs(env.rows) do
        if row.id == 21 then foundAura = true end
    end
    assert(foundAura, "Cyrillic name search finds 'Арфа в руке'")

    env:searchFor("ЯЩИК")
    assert(#env.rows > 0 and #env.rows < total, "uppercase Cyrillic search folds case")

    env:searchFor("999999")
    assert(#env.rows == 0, "an unmatched query yields no rows")
    assertContains(env:status(), "Ничего не найдено.")

    env:searchFor("")
    assert(#env.rows == total, "clearing the query restores the catalog")

    env:click(env:findButton("Эмоции"))
    env:searchFor("однократная анимация")
    assert(#env.rows > 0 and #env.rows < 182, "about-text search filters emotes")
    for _, row in ipairs(env.rows) do
        assert(row.about:find("Однократная анимация", 1, true),
            "every emote row must match the about query")
    end
end

function cases.client_favorites()
    local env = clientEnvironment({ favorites = { auras = { [1] = true } } })
    env:openAuras()
    local favorites = _G.NobleNextDB.favorites
    assert(favorites.auras[1] == true, "saved favorites are read from NobleNextDB")

    env:click(env:findButton("Избранное"))
    assert(#env.rows == 1 and env.rows[1].id == 1, "favorites filter shows only the saved row")
    env:click(env:findButton("Избранное"))
    assert(#env.rows == 1602)

    local row = env:rowById(7)
    local button = env:render(row)
    env:click(env:findChildButton(button, "Избр."))
    assert(favorites.auras[7] == true, "the favorite toggle writes into NobleNextDB.favorites.auras")

    env:click(env:findButton("Избранное"))
    local ids = {}
    for _, filtered in ipairs(env.rows) do ids[filtered.id] = true end
    assert(#env.rows == 2 and ids[1] and ids[7], "both favorites pass the filter")

    env:click(env:findChildButton(button, "Избр."))
    assert(favorites.auras[7] == nil, "toggling again removes the favorite")
    env:click(env:findButton("Избранное"))
    assert(#env.rows == 1602, "the unfiltered catalog is restored")

    env:click(env:findButton("Эмоции"))
    env:click(env:findButton("Избранное"))
    assert(#env.rows == 0 and env:status():find("В избранном пока нет записей.", 1, true),
        "empty emote favorites explain the empty filter")
    env:click(env:findButton("Избранное"))

    local emoteButton = env:render(env:rowById(21))
    env:click(env:findChildButton(emoteButton, "Избр."))
    assert(favorites.emotes[21] == true, "the favorite toggle writes into NobleNextDB.favorites.emotes")
    env:click(env:findButton("Избранное"))
    assert(#env.rows == 1 and env.rows[1].id == 21)
end

function cases.client_apply()
    local env = clientEnvironment()
    env:openAuras()
    local auraButton = env:render(env:rowById(1))
    env:click(env:findChildButton(auraButton, "Применить"))

    assert(#env.sends == 1, "apply sends one self-whisper")
    assert(env.sends[1].message == ".rps paura 1")
    assert(env.sends[1].chatType == "WHISPER")
    assert(env.sends[1].language == nil)
    assert(env.sends[1].target == "Тестер")
    assertContains(env.prints[#env.prints], "Команда: .rps paura 1.")

    env:click(env:findButton("Эмоции"))
    local emoteButton = env:render(env:rowById(21))
    env:click(env:findChildButton(emoteButton, "Применить"))
    assert(#env.sends == 2)
    assert(env.sends[2].message == ".rps pemote 21")
    assert(env.sends[2].chatType == "WHISPER")
    assert(env.sends[2].language == nil)
    assert(env.sends[2].target == "Тестер")
    env:click(env:findButton("На НИП"))
    env:click(env:findChildButton(emoteButton, "Применить"))
    assert(env.sends[3].message == ".rps temote 21")
    env:click(env:findButton("Сбросить у НИП"))
    assert(env.sends[4].message == ".rps temote 0")

    env:click(env:findButton("Ауры"))
    env.playerName = "Секретное Имя"
    env.secret = "Секретное Имя"
    local before = #env.sends
    local secretButton = env:render(env:rowById(2))
    env:click(env:findChildButton(secretButton, "Применить"))
    assert(#env.sends == before, "a secret player name must never be whispered")
    assertContains(env.errors[#env.errors], "Не удалось определить имя персонажа")
end

function cases.client_macro()
    local env = clientEnvironment()
    env:openAuras()
    local button = env:render(env:rowById(1))

    env:click(env:findChildButton(button, "Макрос"))
    assert(#env.createCalls == 1, "the first click creates the macro")
    local created = env.createCalls[1]
    assert(created.name == "NN_A_1")
    assert(created.icon == "INV_Misc_QuestionMark")
    assert(created.body == "/w Тестер .rps paura 1")
    assert(created.character == true, "personal macro slots are preferred")
    assert(env.macros["NN_A_1"] == "/w Тестер .rps paura 1")
    assertContains(env.prints[#env.prints], "создан в персональных макросах")

    env:click(env:findChildButton(button, "Макрос"))
    assert(#env.createCalls == 1, "an existing macro is never duplicated")
    assert(#env.editCalls == 1, "the second click updates the macro")
    assert(env.editCalls[1].index == 1)
    assert(env.editCalls[1].name == "NN_A_1")
    assert(env.editCalls[1].icon == "INV_Misc_QuestionMark")
    assert(env.editCalls[1].body == "/w Тестер .rps paura 1")
    assertContains(env.prints[#env.prints], "обновлён")

    env.combat = true
    local creates, edits = #env.createCalls, #env.editCalls
    local combatButton = env:render(env:rowById(2))
    env:click(env:findChildButton(combatButton, "Макрос"))
    assert(#env.createCalls == creates and #env.editCalls == edits,
        "macro creation refuses to run during combat lockdown")
    assertContains(env.errors[#env.errors], "бою")
    env.combat = false

    env:click(env:findButton("Эмоции"))
    local emoteButton = env:render(env:rowById(21))
    env:click(env:findChildButton(emoteButton, "Макрос"))
    local emoteMacro = env.createCalls[#env.createCalls]
    assert(emoteMacro.name == "NN_E_21")
    assert(emoteMacro.body == "/w Тестер .rps pemote 21")
    env:click(env:findButton("На НИП"))
    env:click(env:findChildButton(emoteButton, "Макрос"))
    local npcMacro = env.createCalls[#env.createCalls]
    assert(npcMacro.name == "NN_TE_21" and npcMacro.body == "/w Тестер .rps temote 21")
end

function cases.client_sort_by_id()
    local env = clientEnvironment()
    env:openAuras()
    assert(#env.rows == 1602, "the aura catalog is published")
    for index = 1, #env.rows do
        assert(env.rows[index].id == index,
            string.format("aura row %d must carry id %d, got %d", index, index, env.rows[index].id))
    end

    -- A synthetic catalog proves the sort is numeric, not alphabetical.
    local numeric = clientEnvironment({ auras = {
        { id = 10, name = "Аура десять" },
        { id = 2, name = "Якорь" },
        { id = 1, name = "Заря" },
        { id = 3, name = "Бой" },
    } })
    numeric:openAuras()
    assert(#numeric.rows == 4)
    for index, expected in ipairs({ 1, 2, 3, 10 }) do
        assert(numeric.rows[index].id == expected,
            string.format("synthetic row %d must be id %d", index, expected))
    end

    -- Equal ids keep their source order.
    local stable = clientEnvironment({ auras = {
        { id = 5, name = "Пятая первая" },
        { id = 7, name = "Седьмая" },
        { id = 5, name = "Пятая вторая" },
    } })
    stable:openAuras()
    assert(stable.rows[1].id == 5 and stable.rows[1].name == "Пятая первая")
    assert(stable.rows[2].id == 5 and stable.rows[2].name == "Пятая вторая")
    assert(stable.rows[3].id == 7)

    -- Emotes start at 0 and grow numerically; duplicated ids keep source order.
    local emotes = clientEnvironment()
    emotes:openAuras()
    emotes:click(emotes:findButton("Эмоции"))
    assert(#emotes.rows == 182, "the emote catalog is published")
    assert(emotes.rows[1].id == 0, "the first emote must be id 0")
    local previousId, previousIndex
    for _, row in ipairs(emotes.rows) do
        if previousId ~= nil then
            assert(previousId <= row.id, "emote ids grow in numeric order")
        end
        if previousId == row.id then
            assert(previousIndex < row._index, "equal emote ids keep their source order")
        end
        previousId, previousIndex = row.id, row._index
    end
end

function cases.client_tag_filter()
    local env = clientEnvironment()
    env:openAuras()
    local total = #env.rows
    assert(env.dropdown and env.dropdown.defaultText == "Все теги",
        "the tag dropdown starts with the all-tags label")

    local entries = env:tagMenu()
    assert(entries[1] and entries[1].label == "Все теги", "the tag menu starts with the all-tags entry")
    assert(#entries > 1, "the aura tab exposes tag entries")
    local previousCount = math.huge
    for index = 2, #entries do
        local tag, count = entries[index].label:match("^(.-) %((%d+)%)$")
        assert(tag and tag ~= "", "every tag menu entry carries a counter: " .. entries[index].label)
        count = tonumber(count)
        assert(count > 0 and count <= previousCount,
            "tag menu entries are sorted by popularity: " .. entries[index].label)
        previousCount = count
    end

    local selected = env:selectTagPrefix("Свет (")
    assert(selected, "the Свет tag is present in the aura catalog")
    assert(env.dropdown.defaultText == "Свет", "the dropdown reflects the selected tag")
    assert(#env.rows > 0 and #env.rows < total, "the tag filter narrows the catalog")
    for _, row in ipairs(env.rows) do
        assert(row.tagSet["Свет"], "every filtered row carries the selected tag")
    end
    assertContains(env:status(), "Свет")

    -- The quick chips mirror the most popular tags and "Все" clears the filter.
    local firstChipTag = entries[2].label:match("^(.-) %(")
    local chip = env:findButton(firstChipTag)
    assert(chip, "the most popular tag has a quick chip")
    env:click(chip)
    assert(chip.active == true, "the active tag chip is highlighted")
    assert(#env.rows > 0 and #env.rows < total)
    for _, row in ipairs(env.rows) do
        assert(row.tagSet[firstChipTag], "the chip filter uses the selected tag")
    end
    env:click(env:findButton("Все"))
    assert(env.dropdown.defaultText == "Все теги", "clearing the chip restores the all-tags label")
    assert(#env.rows == total, "the all-tags chip restores the full catalog")

    -- The emote tab derives its tags from the about text.
    env:click(env:findButton("Эмоции"))
    local emoteEntries = env:tagMenu()
    assert(#emoteEntries > 1, "the emote tab derives tags from about descriptions")
    local emoteTag, emoteCount = emoteEntries[2].label:match("^(.-) %((%d+)%)$")
    assert(emoteTag and tonumber(emoteCount) > 0, "emote tags carry counters")
    env:selectTagPrefix(emoteTag .. " (")
    assert(#env.rows > 0 and #env.rows < 182, "the emote tag filter narrows the catalog")
    for _, row in ipairs(env.rows) do
        assert(row.tagSet[emoteTag], "every filtered emote carries the selected tag")
    end
    env:click(env:findButton("Все"))
    assert(#env.rows == 182, "the emote all-tags chip restores the catalog")
end

function cases.client_tag_search()
    local env = clientEnvironment({ auras = {
        { id = 1, name = "Клинок", about = "Обычное описание.", tags = { "Свет", "Магия" } },
        { id = 2, name = "Щит", about = "Описание. Теги: Бой." },
        { id = 3, name = "Посох", about = "Просто посох." },
    } })
    env:openAuras()
    assert(env.rows[1].tags[1] == "Свет" and env.rows[1].tags[2] == "Магия",
        "entry.tags is used as the primary tag source")
    assert(env.rows[2].tags[1] == "Бой", "tags fall back to the about text")
    assert(#env.rows[3].tags == 0, "an entry without tags has none")

    env:searchFor("Свет")
    assert(#env.rows == 1 and env.rows[1].id == 1, "search matches entry tags")
    env:searchFor("Магия")
    assert(#env.rows == 1 and env.rows[1].id == 1, "search folds case over tags")
    env:searchFor("Бой")
    assert(#env.rows == 1 and env.rows[1].id == 2, "tags extracted from about are searchable")
    env:searchFor("")

    local entries = env:tagMenu()
    assert(#entries == 4, "the synthetic catalog exposes one entry per distinct tag")
    for index = 2, #entries do
        assert(entries[index].label:match("%(1%)$"), "each synthetic tag counts one record")
    end
    env:selectTagPrefix("Бой (")
    assert(#env.rows == 1 and env.rows[1].id == 2)
end

function cases.client_truncate_utf8()
    local longName = string.rep("Ж", 120)
    local env = clientEnvironment({ auras = {
        { id = 1, name = longName, about = string.rep("Очень длинное описание. ", 12), tags = { "Свет" } },
    } })
    env:openAuras()
    local button = env:render(env.rows[1])
    local title = stripColors(button.nnLabel:GetText() or "")
    assertValidUtf8(title, "truncated Cyrillic row title")
    assert(utf8Length(title) < 120, "the long name is truncated")
    assert(title:find("...", 1, true), "the truncated title ends with an ellipsis")
    assert(utf8Length(title) <= 64, "the truncation limit counts characters, not bytes")

    local subtitle = stripColors(button.nnSub:GetText() or "")
    assertValidUtf8(subtitle, "truncated Cyrillic row subtitle")

    -- The reported screenshot case: aura 1012 used to lose half of the last letter.
    local real = clientEnvironment()
    real:openAuras()
    local reported = real:rowById(1012)
    assert(reported, "aura 1012 is in the catalog")
    local reportedButton = real:render(reported)
    local reportedTitle = stripColors(reportedButton.nnLabel:GetText() or "")
    assertValidUtf8(reportedTitle, "aura 1012 row title")
    assertContains(reportedTitle, "Анимация потокового заклинания в парении",
        "aura 1012 keeps its full name")
    assertValidUtf8(stripColors(reportedButton.nnSub:GetText() or ""), "aura 1012 row subtitle")

    -- Four-byte codepoints must be copied wholly as well. Emoji are not allowed
    -- in the shipped UI strings, so the bytes are built only for this test.
    local fourByte = string.char(0xF0, 0x9F, 0x98, 0x80)
    local four = clientEnvironment({ auras = {
        { id = 2, name = string.rep(fourByte, 80), about = "" },
    } })
    four:openAuras()
    local fourButton = four:render(four.rows[1])
    local fourTitle = stripColors(fourButton.nnLabel:GetText() or "")
    assertValidUtf8(fourTitle, "truncated four-byte row title")
    assert(fourTitle:find("...", 1, true))
end

function cases.client_detail_box()
    local longName = "Название " .. string.rep("длинное ", 8)
    local about = "Полное описание ауры для нижней панели."
    local env = clientEnvironment({ auras = {
        { id = 42, name = longName, about = about, tags = { "Свет", "Магия" } },
        { id = 43, name = "Короткая", about = "" },
        { id = 44, name = "Чары", about = "Описание. Теги: Доп. предмет, Бой. Другое название: Магия." },
    } })
    env:openAuras()
    local row = env.rows[1]
    local button = env:render(row)
    local rowTitle = stripColors(button.nnLabel:GetText() or "")
    assert(utf8Length(rowTitle) < utf8Length(longName), "the row title itself is truncated")

    assert(env:findLabel(about) == nil, "the details panel starts empty")
    env:hover(button)
    assert(env:findLabel(longName), "hovering shows the full untruncated name")
    assert(env:findLabel(about), "hovering shows the full about text")
    assert(env:findLabel("Теги: Свет, Магия"), "hovering shows the tags")
    assert(env:findLabel("#42  " .. longName), "hovering shows the numeric id and the full name")

    env:clickRow(env.rows[1])
    assert(env:findLabel(about), "clicking the row keeps the details open")

    local plain = env:render(env.rows[2])
    env:hover(plain)
    assert(env:findLabel("Теги не указаны."), "a row without tags explains the empty tag list")
    assert(env:findLabel("Описание отсутствует."), "a row without about explains the empty description")

    local lines = {}
    GameTooltip = {
        SetOwner = function() end, SetText = function() end, Show = function() end,
        AddLine = function(_, text) lines[#lines + 1] = text end,
    }
    env:hover(env:render(env.rows[3]))
    local tags, description = "Теги: Доп. предмет, Бой", "Описание. Другое название: Магия."
    assert(env:findLabel(tags) and env:findLabel(description), "split fallback tags from the description")
    assert(#lines == 2 and lines[1] == tags and lines[2] == description, "tooltip uses the same split")
end

return cases
