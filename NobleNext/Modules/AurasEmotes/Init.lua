-- Ауры и эмоции: игровой каталог с поиском, тегами, избранным и макросами.
-- Модуль доступен всем игрокам (requiredLevel = 0) и не требует прав ГМ/ДМ.
-- Каталог читается из _G.NobleNextData (аддон NobleNextDB) по требованию.
-- Данные НЕ мутируем: аксессоры возвращают внутренние таблицы аддона.
local _, ns = ...

local AURAS, EMOTES = "auras", "emotes"
local ROW_HEIGHT = 36
-- Сумма ширин кнопок строки и отступов справа: имя и вторая строка не заезжают
-- под кнопки «Макрос», «Применить» и «Избр.».
local ROW_RIGHT_INSET = 218
local DETAIL_HEIGHT = 60
local TAG_CHIP_LIMIT = 6
local NAME_LIMIT = 56
local SUBTITLE_LIMIT = 72
local DETAIL_NAME_LIMIT = 96
local DETAIL_META_LIMIT = 140
local DETAIL_ABOUT_LIMIT = 320
local MACRO_ICON = "INV_Misc_QuestionMark"
local MACRO_NAME_LIMIT = 16
local DEFAULT_CHARACTER_MACROS = 18
local DEFAULT_ACCOUNT_MACROS = 18

local COLORS = {
    gold = "|cffffd100",
    name = "|cffffffff",
    muted = "|cff9a9688",
    reset = "|r",
}

local Ui = {}
local state = {
    tab = AURAS,
    search = "",
    tag = nil,
    favoritesOnly = false,
    auras = {},
    emotes = {},
    tagStats = {},
    loaded = false,
    dataState = "none", -- none | combat | unavailable | empty | error | ready
    detailRow = nil,
}

-- Forward declarations: построение окна ссылается на обработчики, которые
-- определяются ниже и присваиваются до первого вызова Init.
local BuildUi
local SelectTab
local Refresh
local UpdateFavoritesVisual
local ToggleFavoritesFilter
local SetTagFilter
local RenderTagControls
local ShowDetails

-- ---------------------------------------------------------------------------
-- Shared helpers
-- ---------------------------------------------------------------------------
local function Lib()
    local lib = ns and ns.NNL
    if lib then return lib end
    if LibStub then
        local ok, value = pcall(LibStub, "NobleNextLib-1.0", true)
        if ok and value then return value end
    end
    return {}
end

local function Print(message)
    if type(ns.Print) == "function" then
        ns.Print(message)
    else
        print("[NobleNext] " .. tostring(message))
    end
end

local function PrintError(message)
    if type(ns.PrintError) == "function" then
        ns.PrintError(message)
    else
        print("[NobleNext] " .. tostring(message))
    end
end

local function Text(value)
    if issecretvalue and issecretvalue(value) then return "" end
    local kind = type(value)
    if kind == "string" then return value end
    if kind == "number" then return string.format("%s", tostring(value)) end
    return ""
end

-- Локаль-независимое приведение к нижнему регистру: string.lower в клиенте
-- сворачивает байты 0xD0/0xD1 кириллицы, поэтому повторяем приём из
-- NobleNextLib/Widgets/Button.lua - ASCII вручную, кириллица по UTF-8 байтам.
local function Fold(text)
    text = Text(text)
    if text == "" then return "" end
    return (text:gsub("[A-Z]", function(letter) return string.char(letter:byte() + 32) end)
        :gsub("\208[\144-\175]", function(letter)
            local byte = letter:byte(2)
            if byte < 160 then return string.char(208, byte + 32) end
            return string.char(209, byte - 32)
        end):gsub("Ё", "ё"))
end

-- ---------------------------------------------------------------------------
-- UTF-8 helpers
-- ---------------------------------------------------------------------------
-- Байт < 0x80 открывает 1-байтный символ, 0xC0..0xDF - 2-байтный,
-- 0xE0..0xEF - 3-байтный, 0xF0..0xF7 - 4-байтный. Байты продолжения
-- (0x80..0xBF) не начинают символ и считаются одиночными.
local function Utf8Step(byte)
    if not byte or byte < 0x80 then return 1 end
    if byte >= 0xC0 and byte <= 0xDF then return 2 end
    if byte >= 0xE0 and byte <= 0xEF then return 3 end
    if byte >= 0xF0 and byte <= 0xF7 then return 4 end
    return 1
end

-- Обрезка по числу UTF-8-символов, а не по байтам: кириллический символ
-- занимает 2 байта, и байтовая обрезка резала его пополам, оставляя в списке
-- нечитаемый огрызок. Здесь последовательность всегда копируется целиком.
local function TruncateUtf8(text, maxChars)
    text = Text(text)
    maxChars = tonumber(maxChars)
    if not maxChars or maxChars <= 0 then return "" end
    local length = #text
    local index, chars = 1, 0
    while index <= length and chars < maxChars do
        local step = Utf8Step(text:byte(index))
        if index + step - 1 > length then break end -- обрыв последовательности: не режем внутри
        index = index + step
        chars = chars + 1
    end
    if index > length then return text end
    return text:sub(1, index - 1) .. "..."
end

local function Utf8Length(text)
    text = Text(text)
    local length = #text
    local index, chars = 1, 0
    while index <= length do
        local step = Utf8Step(text:byte(index))
        if index + step - 1 > length then step = 1 end
        index = index + step
        chars = chars + 1
    end
    return chars
end

local function PlayerName()
    if type(UnitName) ~= "function" then return nil end
    local name = UnitName("player")
    if issecretvalue and issecretvalue(name) then return nil end
    if type(name) ~= "string" or name == "" then return nil end
    return name
end

-- Личный whisper самому себе: сервер видит обычную команду от игрока.
local function SendSelf(command)
    if type(command) ~= "string" or command == "" then return false end
    local target = PlayerName()
    if not target then
        PrintError("Не удалось определить имя персонажа для whisper.")
        return false
    end
    if type(SendChatMessage) ~= "function" then
        PrintError("Отправка сообщений недоступна в этой версии клиента.")
        return false
    end
    SendChatMessage(command, "WHISPER", nil, target)
    return true
end

-- ---------------------------------------------------------------------------
-- Favorites (NobleNextDB.favorites.auras / .emotes)
-- ---------------------------------------------------------------------------
local function FavoriteBucket(kind, create)
    local db = _G.NobleNextDB
    if type(db) ~= "table" then
        if not create then return nil end
        db = {}
        _G.NobleNextDB = db
    end
    local favorites = db.favorites
    if type(favorites) ~= "table" then
        if not create then return nil end
        favorites = {}
        db.favorites = favorites
    end
    local bucket = favorites[kind]
    if type(bucket) ~= "table" then
        if not create then return nil end
        bucket = {}
        favorites[kind] = bucket
    end
    return bucket
end

local function IsFavorite(kind, id)
    local bucket = FavoriteBucket(kind, false)
    return bucket ~= nil and bucket[id] == true
end

local function ToggleFavorite(kind, id)
    local bucket = FavoriteBucket(kind, true)
    if not bucket then return false end
    local favorite = bucket[id] ~= true
    bucket[id] = favorite and true or nil
    return favorite
end

-- ---------------------------------------------------------------------------
-- Tags
-- ---------------------------------------------------------------------------
-- В сгенерированных каталогах теги записаны в конце about: «Теги: Свет, Магия.»
-- Иногда после них идёт «Другое название: ...», а после сокращения «Доп.»
-- стоит точка, которая не является концом описания.
local TAG_PREFIX = "Теги:"
local TAG_SUFFIX = "Другое название"

local function TrimTag(value)
    value = Text(value)
    value = value:gsub("^%s+", ""):gsub("%s+$", "")
    value = value:gsub("%.%s*$", "")
    return value
end

local function ParseAboutTags(raw)
    local tags = {}
    local about = Text(raw)
    if about == "" then return tags end
    local start = about:find(TAG_PREFIX, 1, true)
    if start then
        local body = about:sub(start + #TAG_PREFIX)
        local other = body:find(TAG_SUFFIX, 1, true)
        if other then body = body:sub(1, other - 1) end
        for part in body:gmatch("[^,]+") do
            local tag = TrimTag(part)
            if tag ~= "" then tags[#tags + 1] = tag end
        end
        if #tags > 0 then
            local description = about:sub(1, start - 1):gsub("%s+$", "")
            if other then
                local alias = about:sub(start + #TAG_PREFIX + other - 1)
                description = description == "" and alias or (description .. " " .. alias)
            end
            return tags, description
        end
    end
    -- В каталоге эмоций блока «Теги:» нет, поэтому резервно берём категории,
    -- которые прямо названы в описании.
    if about:find("Однократная анимация", 1, true) then
        tags[#tags + 1] = "Однократная анимация"
    end
    if about:find("Цикличная стойка", 1, true) then
        tags[#tags + 1] = "Цикличная стойка"
    end
    return tags
end

-- entry.tags имеет приоритет; если его нет, теги извлекаются из about.
local function NormalizeTags(rawTags, about)
    local tags, seen = {}, {}
    local function Add(value)
        local tag = TrimTag(value)
        if tag == "" or seen[tag] then return end
        seen[tag] = true
        tags[#tags + 1] = tag
    end
    if type(rawTags) == "table" then
        if rawTags[1] ~= nil then
            for _, value in ipairs(rawTags) do Add(value) end
        else
            for key, value in pairs(rawTags) do
                Add(type(value) == "string" and value or key)
            end
        end
    elseif type(rawTags) == "string" then
        for part in rawTags:gmatch("[^,]+") do Add(part) end
    end
    local embedded, description = ParseAboutTags(about)
    if #tags == 0 then
        for _, tag in ipairs(embedded) do Add(tag) end
    elseif description then
        -- Убираем из описания только уже показанные в отдельной строке теги.
        for _, tag in ipairs(embedded) do
            if not seen[tag] then return tags, seen, about end
        end
    end
    return tags, seen, description or about
end

-- Счётчики тегов текущего каталога: по убыванию популярности, при равенстве -
-- по алфавиту, чтобы список не прыгал между запусками.
local function BuildTagStats(rows)
    local byTag, stats = {}, {}
    for _, row in ipairs(rows) do
        for _, tag in ipairs(row.tags) do
            local entry = byTag[tag]
            if not entry then
                entry = { tag = tag, count = 0 }
                byTag[tag] = entry
                stats[#stats + 1] = entry
            end
            entry.count = entry.count + 1
        end
    end
    table.sort(stats, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return Fold(a.tag) < Fold(b.tag)
    end)
    return stats
end

local function TagStatsHas(stats, tag)
    for _, stat in ipairs(stats) do
        if stat.tag == tag then return true end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Catalog loading and normalization
-- ---------------------------------------------------------------------------
local ID_KEYS = { "id", "ID", "auraId", "emoteId", "entry" }
local NAME_KEYS = { "name", "Name", "title", "label" }
local ABOUT_KEYS = { "about", "About", "desc", "description", "text" }
local TAGS_KEYS = { "tags", "Tags" }

local function FirstField(record, keys)
    if type(record) ~= "table" then return nil end
    for _, key in ipairs(keys) do
        local value = record[key]
        if value ~= nil then return value end
    end
    return nil
end

-- Копируем записи в собственные строки: внутренние таблицы NobleNextData
-- доступны только для чтения, сортировать/мутировать их нельзя.
-- Никакой дедупликации по id: в каталоге эмоций несколько пресетов делят id.
-- Порядок строго числовой по id; при равных id сохраняется исходный порядок.
local function NormalizeCatalog(raw)
    local rows = {}
    if type(raw) ~= "table" then return rows end
    local index = 0
    local function Add(key, record)
        local id, name, about, rawTags
        if type(record) == "table" then
            id = tonumber(FirstField(record, ID_KEYS) or record[1] or key)
            name = Text(FirstField(record, NAME_KEYS) or record[2])
            about = Text(FirstField(record, ABOUT_KEYS) or record[3])
            rawTags = FirstField(record, TAGS_KEYS)
        elseif type(record) == "number" then
            id = tonumber(record)
        elseif type(record) == "string" then
            id = tonumber(key)
            name = record
        end
        if not id or id < 0 or id ~= math.floor(id) then return end
        local tags, tagSet, description = NormalizeTags(rawTags, about)
        index = index + 1
        rows[#rows + 1] = {
            id = id,
            name = name,
            about = description,
            tags = tags,
            tagSet = tagSet,
            _index = index,
        }
    end
    if raw[1] ~= nil then
        for _, record in ipairs(raw) do Add(nil, record) end
    else
        for key, record in pairs(raw) do Add(key, record) end
    end
    table.sort(rows, function(a, b)
        if a.id ~= b.id then return a.id < b.id end
        return a._index < b._index
    end)
    return rows
end

local function Provider()
    local data = _G.NobleNextData
    if type(data) ~= "table" then return nil end
    if type(data.GetAuras) == "function" or type(data.GetEmotes) == "function" then
        return data
    end
    return nil
end

local function Read(provider, accessor)
    local reader = provider[accessor]
    if type(reader) ~= "function" then return nil end
    local ok, value = pcall(reader, provider)
    if not ok or type(value) ~= "table" then return nil end
    return value
end

-- Ленивая загрузка: в бою LoadAddOn запрещён, поэтому откладываем до боя конца.
local function LoadData(force)
    if state.loaded and not force then return true end
    local provider = Provider()
    if not provider then
        if InCombatLockdown and InCombatLockdown() then
            if not state.loaded then state.dataState = "combat" end
            return state.loaded
        end
        local loader = C_AddOns and C_AddOns.LoadAddOn
        if type(loader) ~= "function" then
            if not state.loaded then state.dataState = "unavailable" end
            return state.loaded
        end
        local ok, loaded = pcall(loader, "NobleNextDB")
        provider = Provider()
        if not provider then
            if state.loaded then return true end
            state.dataState = (ok and loaded ~= false) and "empty" or "unavailable"
            return false
        end
    end
    local auras = Read(provider, "GetAuras")
    local emotes = Read(provider, "GetEmotes")
    if auras == nil and emotes == nil then
        if state.loaded then return true end
        state.dataState = "empty"
        return false
    end
    local normalizedAuras = NormalizeCatalog(auras)
    local normalizedEmotes = NormalizeCatalog(emotes)
    if #normalizedAuras == 0 and #normalizedEmotes == 0 then
        -- Пустой каталог означает, что файлы данных ещё не подгрузились.
        if state.loaded then return true end
        state.dataState = "empty"
        return false
    end
    state.auras = normalizedAuras
    state.emotes = normalizedEmotes
    state.tagStats = {}
    state.tagStats[AURAS] = BuildTagStats(normalizedAuras)
    state.tagStats[EMOTES] = BuildTagStats(normalizedEmotes)
    if state.tag and not TagStatsHas(state.tagStats[state.tab] or {}, state.tag) then
        state.tag = nil
    end
    state.loaded = true
    state.dataState = "ready"
    return true
end

local function DataMessage()
    if state.dataState == "combat" then
        return "Каталог не загружен: идёт бой. Нажмите «Обновить» после боя."
    elseif state.dataState == "unavailable" then
        return "Аддон NobleNextDB недоступен. Проверьте, что он установлен и включён."
    elseif state.dataState == "empty" then
        return "Каталог ещё не готов. Обновите NobleNextDB и нажмите «Обновить»."
    elseif state.dataState == "error" then
        return "Не удалось прочитать каталог. Нажмите «Обновить»."
    end
    return nil
end

local function CurrentRows()
    return state.tab == EMOTES and state.emotes or state.auras
end

local function CurrentTagStats()
    local stats = state.tagStats and state.tagStats[state.tab]
    return stats or {}
end

local function Matches(row, needle)
    if needle == "" then return true end
    if row.haystack == nil then
        row.haystack = Fold(string.format("%d", row.id) .. " " .. row.name .. " "
            .. row.about .. " " .. table.concat(row.tags, " "))
    end
    return row.haystack:find(needle, 1, true) ~= nil
end

local function MatchesTag(row)
    if state.tag == nil then return true end
    return row.tagSet ~= nil and row.tagSet[state.tag] == true
end

local function FilteredRows()
    local needle = Fold(state.search)
    local bucket = FavoriteBucket(state.tab, false)
    local result = {}
    for _, row in ipairs(CurrentRows()) do
        local favorite = bucket ~= nil and bucket[row.id] == true
        if (not state.favoritesOnly or favorite) and MatchesTag(row) and Matches(row, needle) then
            result[#result + 1] = row
        end
    end
    return result
end

-- ---------------------------------------------------------------------------
-- Commands
-- ---------------------------------------------------------------------------
local function CommandFor(kind, id)
    if kind == EMOTES then
        return (state.emoteTarget and ".rps temote " or ".rps pemote ") .. string.format("%d", id)
    end
    return (state.targetMode and ".rps taura " or ".rps paura ") .. string.format("%d", id)
end

local function ApplyRow(row)
    if not row then return end
    local command = CommandFor(state.tab, row.id)
    if SendSelf(command) then Print("Команда: " .. command .. ".") end
end

local function ResetActive()
    if state.tab == EMOTES then
        local cmd = CommandFor(EMOTES, 0)
        if SendSelf(cmd) then Print("Команда: " .. cmd .. ".") end
    else
        local cmd = state.targetMode and ".rps taura clear" or ".rps paura clear"
        if SendSelf(cmd) then Print("Команда: " .. cmd .. ".") end
    end
end

-- ---------------------------------------------------------------------------
-- Macros (CreateMacro / EditMacro)
-- ---------------------------------------------------------------------------
local function MacroName(kind, id)
    local prefix = kind == EMOTES and (state.emoteTarget and "NN_TE_" or "NN_E_")
        or (state.targetMode and "NN_T_" or "NN_A_")
    local digits = string.format("%d", id)
    local room = MACRO_NAME_LIMIT - #prefix
    if room < 1 then return prefix:sub(1, MACRO_NAME_LIMIT) end
    if #digits > room then digits = digits:sub(#digits - room + 1) end
    return prefix .. digits
end

local function MacroBody(kind, id, target)
    return "/w " .. target .. " " .. CommandFor(kind, id)
end

local function FindMacro(name)
    if type(GetMacroIndexByName) == "function" then
        local ok, index = pcall(GetMacroIndexByName, name)
        if ok then
            index = tonumber(index)
            if index and index > 0 then return index end
        end
        return nil
    end
    if type(GetMacroInfo) ~= "function" then return nil end
    local characterMax = tonumber(MAX_CHARACTER_MACROS) or DEFAULT_CHARACTER_MACROS
    local accountMax = tonumber(MAX_ACCOUNT_MACROS) or DEFAULT_ACCOUNT_MACROS
    for index = 1, characterMax + accountMax do
        local ok, macroName = pcall(GetMacroInfo, index)
        if ok and macroName == name then return index end
    end
    return nil
end

local function UsedSlots(first, maximum)
    if type(GetMacroInfo) ~= "function" then return 0 end
    local used = 0
    for offset = 0, maximum - 1 do
        local ok, macroName = pcall(GetMacroInfo, first + offset)
        if ok and macroName ~= nil and macroName ~= "" then used = used + 1 end
    end
    return used
end

local function CreateCatalogMacro(row)
    if not row then return false end
    if InCombatLockdown and InCombatLockdown() then
        PrintError("В бою нельзя создавать макросы. Завершите бой и повторите.")
        return false
    end
    if type(CreateMacro) ~= "function" or type(EditMacro) ~= "function" then
        PrintError("Создание макросов недоступно в этой версии клиента.")
        return false
    end
    local target = PlayerName()
    if not target then
        PrintError("Не удалось определить имя персонажа для макроса.")
        return false
    end
    local kind = state.tab
    local name = MacroName(kind, row.id)
    local body = MacroBody(kind, row.id, target)
    local existing = FindMacro(name)
    if existing then
        local ok, result = pcall(EditMacro, existing, name, MACRO_ICON, body)
        if not ok or result == false then
            PrintError("Не удалось обновить макрос " .. name .. ".")
            return false
        end
        Print("Макрос " .. name .. " обновлён.")
        return true
    end

    local characterMax = tonumber(MAX_CHARACTER_MACROS) or DEFAULT_CHARACTER_MACROS
    local accountMax = tonumber(MAX_ACCOUNT_MACROS) or DEFAULT_ACCOUNT_MACROS
    local index
    -- Сначала персональные макросы персонажа; при заполненности - общие.
    if UsedSlots(1, characterMax) < characterMax then
        local ok, result = pcall(CreateMacro, name, MACRO_ICON, body, true)
        if ok then index = tonumber(result) end
    end
    if not index then
        if UsedSlots(characterMax + 1, accountMax) >= accountMax then
            PrintError("Нет свободных слотов макросов. Освободите место в списке макросов и повторите.")
            return false
        end
        local ok, result = pcall(CreateMacro, name, MACRO_ICON, body, false)
        if ok then index = tonumber(result) end
        if not index then
            PrintError("Не удалось создать макрос. Освободите место в списке макросов и повторите.")
            return false
        end
        Print("Персональные макросы заполнены. Макрос " .. name .. " создан в общих макросах.")
        return true
    end
    Print("Макрос " .. name .. " создан в персональных макросах.")
    return true
end

-- ---------------------------------------------------------------------------
-- Controls
-- ---------------------------------------------------------------------------
local function CreateControl(parent, text, width, height, onClick, tooltip)
    local Widgets = Lib().Widgets
    if Widgets and type(Widgets.CreateButton) == "function" then
        return Widgets.CreateButton(parent, {
            text = text,
            width = width,
            height = height,
            variant = "subtle",
            onClick = onClick,
            tooltip = tooltip,
        })
    end
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, height)
    if button.SetText then button:SetText(text) end
    button:SetScript("OnClick", onClick)
    return button
end

-- ---------------------------------------------------------------------------
-- Details panel
-- ---------------------------------------------------------------------------
ShowDetails = function(row)
    state.detailRow = row
    local box = Ui.DetailBox
    if not box then return end
    if not row then
        box.Title:SetText("Подробности")
        box.Meta:SetText("Наведите курсор на строку списка.")
        box.About:SetText("")
        return
    end
    local favorite = IsFavorite(state.tab, row.id)
    local title = "#" .. string.format("%d", row.id)
    if row.name ~= "" then title = title .. "  " .. TruncateUtf8(row.name, DETAIL_NAME_LIMIT) end
    if favorite then title = title .. "  [Избр]" end
    box.Title:SetText(title)
    if #row.tags > 0 then
        box.Meta:SetText("Теги: " .. TruncateUtf8(table.concat(row.tags, ", "), DETAIL_META_LIMIT))
    else
        box.Meta:SetText("Теги не указаны.")
    end
    if row.about ~= "" then
        box.About:SetText(TruncateUtf8(row.about, DETAIL_ABOUT_LIMIT))
    else
        box.About:SetText("Описание отсутствует.")
    end
end

-- ---------------------------------------------------------------------------
-- Row widgets
-- ---------------------------------------------------------------------------
local function OnFavorite(row)
    if not row then return end
    ToggleFavorite(state.tab, row.id)
    Refresh()
end

local function RowTooltip(button)
    local data = button.row
    if not data or not GameTooltip then return end
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    local title = "#" .. string.format("%d", data.id)
    if data.name ~= "" then title = title .. " " .. data.name end
    GameTooltip:SetText(title, 1, 0.82, 0)
    if #data.tags > 0 then
        GameTooltip:AddLine("Теги: " .. table.concat(data.tags, ", "), 0.62, 0.60, 0.55, true)
    end
    if data.about ~= "" then
        GameTooltip:AddLine(data.about, 0.95, 0.90, 0.80, true)
    end
    GameTooltip:Show()
end

local function RowTitle(row, favorite)
    local title = COLORS.gold .. "#" .. string.format("%d", row.id) .. COLORS.reset
    if row.name ~= "" then
        title = title .. " " .. COLORS.name .. TruncateUtf8(row.name, NAME_LIMIT) .. COLORS.reset
    end
    if favorite then
        title = title .. "  " .. COLORS.gold .. "[Избр]" .. COLORS.reset
    end
    return title
end

local function RowSubtitle(row)
    if #row.tags > 0 then return TruncateUtf8(table.concat(row.tags, ", "), SUBTITLE_LIMIT) end
    if row.about ~= "" then return TruncateUtf8(row.about, SUBTITLE_LIMIT) end
    return ""
end

local function RenderRow(button, row)
    button.row = row
    if not button.nnLabel then
        button.nnLabel = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.nnLabel:SetPoint("TOPLEFT", button, "TOPLEFT", 10, -5)
        button.nnLabel:SetPoint("TOPRIGHT", button, "TOPRIGHT", -ROW_RIGHT_INSET, -5)
        button.nnLabel:SetJustifyH("LEFT")
        if button.nnLabel.SetWordWrap then button.nnLabel:SetWordWrap(false) end

        button.nnSub = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.nnSub:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 10, 5)
        button.nnSub:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -ROW_RIGHT_INSET, 5)
        button.nnSub:SetJustifyH("LEFT")
        if button.nnSub.SetTextColor then button.nnSub:SetTextColor(0.62, 0.60, 0.55) end
        if button.nnSub.SetWordWrap then button.nnSub:SetWordWrap(false) end

        button.nnMacro = CreateControl(button, "Макрос", 62, 20, function()
            CreateCatalogMacro(button.row)
        end, "Создать макрос для этого действия")
        button.nnMacro:SetPoint("TOPRIGHT", button, "TOPRIGHT", -6, -8)

        button.nnApply = CreateControl(button, "Применить", 78, 20, function()
            ApplyRow(button.row)
        end, "Отправить команду для этой записи")
        button.nnApply:SetPoint("TOPRIGHT", button, "TOPRIGHT", -74, -8)

        button.nnFav = CreateControl(button, "Избр.", 52, 20, function()
            OnFavorite(button.row)
        end, "Добавить запись в избранное или убрать из него")
        button.nnFav:SetPoint("TOPRIGHT", button, "TOPRIGHT", -158, -8)

        if button.SetScript then
            button:SetScript("OnEnter", function(self)
                ShowDetails(self.row)
                RowTooltip(self)
            end)
            button:SetScript("OnLeave", function()
                if GameTooltip then GameTooltip:Hide() end
            end)
        end
    end
    local favorite = IsFavorite(state.tab, row.id)
    if button.nnFav and button.nnFav.SetActiveState then
        button.nnFav:SetActiveState(favorite)
    end
    button.nnLabel:SetText(RowTitle(row, favorite))
    local subtitle = RowSubtitle(row)
    button.nnSub:SetText(subtitle ~= "" and (COLORS.muted .. subtitle .. COLORS.reset) or "")
end

local function OnRowClick(row)
    ShowDetails(row)
end

-- ---------------------------------------------------------------------------
-- Tag controls
-- ---------------------------------------------------------------------------
local function ChipWidth(label)
    return math.min(170, math.max(46, Utf8Length(label) * 9 + 20))
end

local function UpdateTagDropdown()
    local dropdown = Ui.TagDropdown
    if not dropdown then return end
    local label = state.tag or "Все теги"
    if dropdown.SetDefaultText then dropdown:SetDefaultText(label) end
    -- Перестраиваем меню только при смене выбранного тега: обычный рефреш
    -- списка (в том числе на каждый ввод в поиске) этого не требует.
    if Ui.TagDropdownLabel ~= label then
        Ui.TagDropdownLabel = label
        if dropdown.GenerateMenu then pcall(dropdown.GenerateMenu, dropdown) end
    end
end

local function BuildTagMenu(_, root)
    if type(root) ~= "table" or type(root.CreateRadio) ~= "function" then return end
    root:CreateRadio("Все теги", function() return state.tag == nil end,
        function() SetTagFilter(nil) end)
    for _, stat in ipairs(CurrentTagStats()) do
        local tag = stat.tag
        root:CreateRadio(string.format("%s (%d)", tag, stat.count),
            function() return state.tag == tag end,
            function() SetTagFilter(tag) end)
    end
end

local function CreateTagDropdown(parent)
    local Widgets = Lib().Widgets
    if Widgets and type(Widgets.CreateDropdown) == "function" then
        return Widgets.CreateDropdown(parent, {
            width = 180,
            defaultText = "Все теги",
            menu = BuildTagMenu,
        })
    end
    return nil
end

RenderTagControls = function()
    UpdateTagDropdown()
    local chips, row = Ui.TagChips, Ui.Chips
    if not chips or not row then return end
    local stats = CurrentTagStats()
    local labels = { "Все" }
    for index = 1, math.min(#stats, TAG_CHIP_LIMIT) do
        labels[#labels + 1] = stats[index].tag
    end
    local previous
    for index, label in ipairs(labels) do
        local chip = chips[index]
        if not chip then
            chip = CreateControl(row, label, ChipWidth(label), 20, nil, nil)
            chips[index] = chip
            if chip then
                chip:SetScript("OnClick", function()
                    SetTagFilter(chip.nnTag)
                end)
            end
        end
        if chip then
            if index == 1 then
                chip.nnTag = nil
            else
                chip.nnTag = label
            end
            if chip.SetText then chip:SetText(label) end
            if chip.SetWidth then chip:SetWidth(ChipWidth(label)) end
            if chip.ClearAllPoints then chip:ClearAllPoints() end
            if previous then
                chip:SetPoint("LEFT", previous, "RIGHT", 6, 0)
            else
                chip:SetPoint("LEFT", row, "LEFT", 0, 0)
            end
            if chip.Show then chip:Show() end
            if chip.SetActiveState then
                chip:SetActiveState((index == 1 and state.tag == nil) or state.tag == chip.nnTag)
            end
            local Widgets = Lib().Widgets
            if Widgets and type(Widgets.SetTooltip) == "function" then
                Widgets.SetTooltip(chip, index == 1 and "Показать все записи"
                    or ("Показать только тег «" .. label .. "»"))
            end
            previous = chip
        end
    end
    for index = #labels + 1, #chips do
        if chips[index].Hide then chips[index]:Hide() end
    end
end

SetTagFilter = function(tag)
    tag = (tag ~= nil) and Text(tag) or nil
    if tag == "" then tag = nil end
    state.tag = tag
    LoadData(false)
    Refresh()
end

-- ---------------------------------------------------------------------------
-- Window
-- ---------------------------------------------------------------------------
local function CreateTabButton(parent, label, id, onClick)
    local lib = Lib()
    local navigation = lib.Navigation
    local tabs = navigation and navigation.Tabs
    if type(tabs) ~= "table" then tabs = lib.Tabs end
    if tabs and type(tabs.Create) == "function" then
        return tabs.Create(parent, label, id, onClick)
    end
    if type(ns.CreateNGTab) == "function" then
        return ns.CreateNGTab(parent, label, id, function() onClick(nil, id) end)
    end
    local button = CreateControl(parent, label, 90, 26, function() onClick(nil, id) end, nil)
    return button
end

local function SetTabSelected(button, selected)
    if not button then return end
    local lib = Lib()
    local navigation = lib.Navigation
    local tabs = (navigation and navigation.Tabs) or lib.Tabs
    if tabs and type(tabs.SetSelected) == "function" then
        tabs.SetSelected(button, selected)
    elseif button.SetActiveState then
        button:SetActiveState(selected)
    end
    button.nnSelected = selected and true or false
end

local function CreateSearchBox(parent)
    local Widgets = Lib().Widgets
    if Widgets and type(Widgets.CreateEditBox) == "function" then
        return Widgets.CreateEditBox(parent, { width = 260, height = 24, clearable = true })
    end
    if type(ns.CreateNGEditBox) == "function" then
        return ns.CreateNGEditBox(parent, "AurasEmotesSearch", 260, 24)
    end
    return nil
end

local function CreateSection(parent)
    local Widgets = Lib().Widgets
    if Widgets and type(Widgets.CreateSection) == "function" then
        return Widgets.CreateSection(parent, { title = "Ауры" })
    end
    local section = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    local title = section:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", section, "TOPLEFT", 12, -8)
    title:SetText("Ауры")
    section.Title = title
    return section
end

local function CreateDetailBox(parent)
    local box = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    local lib = Lib()
    if lib.Theme and type(lib.Theme.Apply) == "function" then lib.Theme.Apply(box, "card") end
    box:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 8, 4)
    box:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -8, 4)
    box:SetHeight(DETAIL_HEIGHT)

    local divider = box:CreateTexture(nil, "ARTWORK")
    divider:SetHeight(1)
    divider:SetPoint("TOPLEFT", box, "TOPLEFT", 8, 0)
    divider:SetPoint("TOPRIGHT", box, "TOPRIGHT", -8, 0)
    if lib.Theme and lib.Theme.SetSolid then
        lib.Theme.SetSolid(divider, 0.85, 0.70, 0.35, 0.40)
    end

    local title = box:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:SetPoint("TOPLEFT", box, "TOPLEFT", 10, -3)
    title:SetPoint("TOPRIGHT", box, "TOPRIGHT", -10, -3)
    title:SetJustifyH("LEFT")
    if title.SetTextColor then title:SetTextColor(0.94, 0.82, 0.48) end
    if title.SetWordWrap then title:SetWordWrap(false) end

    local meta = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    meta:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -1)
    meta:SetPoint("TOPRIGHT", title, "BOTTOMRIGHT", 0, -1)
    meta:SetJustifyH("LEFT")
    if meta.SetTextColor then meta:SetTextColor(0.62, 0.60, 0.55) end
    if meta.SetWordWrap then meta:SetWordWrap(false) end

    local about = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    about:SetPoint("TOPLEFT", meta, "BOTTOMLEFT", 0, -1)
    about:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -10, 5)
    about:SetJustifyH("LEFT")
    if about.SetTextColor then about:SetTextColor(0.86, 0.82, 0.74) end
    if about.SetWordWrap then about:SetWordWrap(true) end

    box.Title, box.Meta, box.About = title, meta, about
    return box
end

local function CreateCatalogList(section)
    local lib = Lib()
    local scroll = lib.Scroll
    if scroll and type(scroll.CreateList) == "function" then
        local list = scroll.CreateList(section, {
            rowHeight = ROW_HEIGHT,
            renderRow = RenderRow,
            onClick = OnRowClick,
        })
        if list then
            list:SetPoint("TOPLEFT", section, "TOPLEFT", 4, -30)
            list:SetPoint("BOTTOMRIGHT", section, "BOTTOMRIGHT", -8, 6)
            return list
        end
    end
    -- Резерв: собственный ScrollFrame + адаптер VirtualList из библиотеки.
    if scroll and type(scroll.CreateFrame) == "function" and ns.VirtualList
        and type(ns.VirtualList.Create) == "function" then
        local frame = scroll.CreateFrame(section)
        frame:SetPoint("TOPLEFT", section, "TOPLEFT", 4, -30)
        frame:SetPoint("BOTTOMRIGHT", section, "BOTTOMRIGHT", -10, 6)
        local child = CreateFrame("Frame", nil, frame)
        child:SetWidth(1)
        child:SetHeight(1)
        frame:SetScrollChild(child)
        frame:HookScript("OnSizeChanged", function(self, width)
            if width and width > 40 then child:SetWidth(width - 8) end
        end)
        return ns.VirtualList.Create(child, {
            rowHeight = ROW_HEIGHT,
            renderRow = RenderRow,
            onClick = OnRowClick,
        })
    end
    return nil
end

BuildUi = function(parent)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetAllPoints(parent)
    frame:Hide()
    Ui.Frame = frame

    local tabRow = CreateFrame("Frame", nil, frame)
    tabRow:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -4)
    tabRow:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -4)
    tabRow:SetHeight(26)
    Ui.TabRow = tabRow

    local function MakeTab(id, label, x)
        local button = CreateTabButton(tabRow, label, id, function(_, clickedId)
            SelectTab(clickedId or id, false)
        end)
        if button then
            if button.ClearAllPoints then button:ClearAllPoints() end
            button:SetPoint("TOPLEFT", tabRow, "TOPLEFT", x, 0)
        end
        return button
    end
    Ui.AurasTab = MakeTab(AURAS, "Ауры", 0)
    local aurasWidth = Ui.AurasTab and Ui.AurasTab:GetWidth() or 90
    Ui.EmotesTab = MakeTab(EMOTES, "Эмоции", aurasWidth + 6)

    Ui.Reset = CreateControl(tabRow, "Снять все ауры", 150, 26, function()
        ResetActive()
    end, "Снять все ауры или сбросить эмоцию персонажа")
    if Ui.Reset then Ui.Reset:SetPoint("TOPRIGHT", tabRow, "TOPRIGHT", 0, 0) end

    local function UpdateTargetControls()
        local emotes = state.tab == EMOTES
        local active = state[emotes and "emoteTarget" or "targetMode"]
        if Ui.TargetMode then Ui.TargetMode:SetText(emotes and "На НИП" or "На цель") end
        if Ui.TargetMode and Ui.TargetMode.SetActiveState then
            Ui.TargetMode:SetActiveState(not not active)
        end
        if Ui.Reset then
            Ui.Reset:SetText(emotes and (active and "Сбросить у НИП" or "Сбросить эмоцию")
                or (active and "Снять с цели" or "Снять все ауры"))
        end
    end
    Ui.UpdateTargetControls = UpdateTargetControls
    Ui.TargetMode = CreateControl(tabRow, "На цель", 84, 26, function()
        local key = state.tab == EMOTES and "emoteTarget" or "targetMode"
        state[key] = not state[key]
        UpdateTargetControls()
    end, "Для ГМ. Ауры - на выбранного игрока или НИП. Эмоции - только на НИП, временно. Повторный клик вернет режим на себя.")
    if Ui.TargetMode and Ui.Reset then
        Ui.TargetMode:SetPoint("RIGHT", Ui.Reset, "LEFT", -6, 0)
    end

    local searchRow = CreateFrame("Frame", nil, frame)
    searchRow:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -36)
    searchRow:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -36)
    searchRow:SetHeight(26)
    Ui.SearchRow = searchRow

    Ui.SearchLabel = searchRow:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    Ui.SearchLabel:SetPoint("LEFT", searchRow, "LEFT", 2, 0)
    Ui.SearchLabel:SetText("Поиск:")

    Ui.Favorites = CreateControl(searchRow, "Избранное", 96, 24, function()
        ToggleFavoritesFilter()
    end, "Показывать только избранные записи")
    if Ui.Favorites then Ui.Favorites:SetPoint("TOPRIGHT", searchRow, "TOPRIGHT", 0, 1) end

    Ui.RefreshButton = CreateControl(searchRow, "Обновить", 84, 24, function()
        LoadData(true)
        Refresh()
    end, "Перечитать каталог NobleNextDB")
    if Ui.RefreshButton then
        if Ui.Favorites then
            Ui.RefreshButton:SetPoint("RIGHT", Ui.Favorites, "LEFT", -6, 0)
        else
            Ui.RefreshButton:SetPoint("TOPRIGHT", searchRow, "TOPRIGHT", 0, 1)
        end
    end

    Ui.TagDropdown = CreateTagDropdown(searchRow)
    if Ui.TagDropdown then
        local anchor = Ui.RefreshButton or Ui.Favorites or searchRow
        Ui.TagDropdown:SetPoint("RIGHT", anchor, "LEFT", -6, 0)
    end

    Ui.Search = CreateSearchBox(searchRow)
    if Ui.Search then
        Ui.Search:SetPoint("LEFT", Ui.SearchLabel, "RIGHT", 6, 0)
        local anchorButton = Ui.TagDropdown or Ui.RefreshButton or Ui.Favorites or searchRow
        Ui.Search:SetPoint("RIGHT", anchorButton, "LEFT", -8, 0)
        -- Синхронизируем и пользовательский ввод, и программную очистку
        -- (кнопка "x" в EditBox), поэтому сравниваем с текущим запросом.
        Ui.Search:SetScript("OnTextChanged", function(self)
            local text = self:GetText() or ""
            if text == state.search then return end
            state.search = text
            Refresh()
        end)
        Ui.Search:SetScript("OnEnterPressed", function(self)
            if self.ClearFocus then self.ClearFocus() end
        end)
    end

    local chipsRow = CreateFrame("Frame", nil, frame)
    chipsRow:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -68)
    chipsRow:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -68)
    chipsRow:SetHeight(20)
    Ui.Chips = chipsRow
    Ui.TagChips = {}

    Ui.Status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    Ui.Status:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -94)
    Ui.Status:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -10, -94)
    Ui.Status:SetJustifyH("LEFT")
    Ui.Status:SetTextColor(0.76, 0.69, 0.58)

    Ui.Section = CreateSection(frame)
    Ui.Section:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -112)
    -- Нижняя панель подробностей занимает DETAIL_HEIGHT и стоит в 4 пикселях
    -- от нижнего края; список заканчивается на 6 пикселей выше неё.
    Ui.Section:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, DETAIL_HEIGHT + 10)
    Ui.List = CreateCatalogList(Ui.Section)
    if not Ui.List then
        PrintError("Не удалось создать список каталога: NobleNextLib загружен не полностью.")
    end

    Ui.DetailBox = CreateDetailBox(frame)
    ShowDetails(nil)

    frame:SetScript("OnShow", function()
        UpdateFavoritesVisual()
        LoadData(false)
        SelectTab(state.tab, true)
    end)
    frame:RegisterEvent("ADDON_LOADED")
    frame:RegisterEvent("PLAYER_REGEN_ENABLED")
    frame:SetScript("OnEvent", function(self, event, arg1)
        if event == "ADDON_LOADED" and arg1 ~= "NobleNextDB" then return end
        if self.IsShown and not self:IsShown() then return end
        if event == "PLAYER_REGEN_ENABLED" and state.loaded then return end
        LoadData(true)
        Refresh()
    end)
end

-- ---------------------------------------------------------------------------
-- Tab / filter / status
-- ---------------------------------------------------------------------------
SelectTab = function(id, preserveSearch)
    if id ~= AURAS and id ~= EMOTES then id = AURAS end
    state.tab = id
    state.tag = nil
    if not preserveSearch then
        state.search = ""
        if Ui.Search then
            Ui.Search:SetText("")
            if Ui.Search.ClearFocus then Ui.Search:ClearFocus() end
        end
    end
    SetTabSelected(Ui.AurasTab, id == AURAS)
    SetTabSelected(Ui.EmotesTab, id == EMOTES)
    if Ui.Section and Ui.Section.Title then
        Ui.Section.Title:SetText(id == AURAS and "Ауры" or "Эмоции")
    end
    if Ui.UpdateTargetControls then Ui.UpdateTargetControls() end
    LoadData(false)
    Refresh()
end

UpdateFavoritesVisual = function()
    if Ui.Favorites and Ui.Favorites.SetActiveState then
        Ui.Favorites:SetActiveState(state.favoritesOnly)
    end
end

ToggleFavoritesFilter = function()
    state.favoritesOnly = not state.favoritesOnly
    UpdateFavoritesVisual()
    LoadData(false)
    Refresh()
end

local function StatusMessage(shown, total)
    local problem = DataMessage()
    if problem then return problem end
    if shown == 0 then
        if state.favoritesOnly then return "В избранном пока нет записей." end
        if Fold(state.search) ~= "" then return "Ничего не найдено." end
        if state.tag then return "По тегу «" .. state.tag .. "» ничего не найдено." end
        return "Каталог пуст."
    end
    local text = string.format("Всего в каталоге: %d. Показано: %d.", total, shown)
    if state.tag then text = text .. " Тег: «" .. state.tag .. "»." end
    return text
end

Refresh = function()
    local rows = FilteredRows()
    if Ui.List and type(Ui.List.SetRows) == "function" then
        Ui.List:SetRows(rows)
    end
    if state.detailRow then
        local visible = false
        for _, row in ipairs(rows) do
            if row == state.detailRow then
                visible = true
                break
            end
        end
        ShowDetails(visible and state.detailRow or nil)
    end
    if Ui.Status then
        Ui.Status:SetText(StatusMessage(#rows, #CurrentRows()))
        if DataMessage() then
            Ui.Status:SetTextColor(0.88, 0.68, 0.36)
        else
            Ui.Status:SetTextColor(0.76, 0.69, 0.58)
        end
    end
    RenderTagControls()
end

-- ---------------------------------------------------------------------------
-- Module registration
-- ---------------------------------------------------------------------------
local function InitAurasEmotesModule(parent)
    if not Ui.Frame then
        BuildUi(parent)
    end
    return Ui.Frame
end

local function OpenModule(tabId)
    if type(ns.ShowModule) ~= "function" then
        PrintError("Раздел аур и эмоций недоступен.")
        return
    end
    local ok, result = pcall(ns.ShowModule, "aurasemotes")
    if not ok or result == false then
        PrintError("Не удалось открыть раздел аур и эмоций.")
        return
    end
    if Ui.Frame then
        SelectTab(tabId or state.tab, false)
    end
end

local function RegisterSlashCommands()
    if type(ns.RegisterSlashCommand) ~= "function" then return end
    ns.RegisterSlashCommand("NNAURA", function() OpenModule(AURAS) end, { "nnaura", "nnauras" })
    ns.RegisterSlashCommand("NNEMOTE", function() OpenModule(EMOTES) end, { "nnemote" })
end

ns.RegisterModule("Ауры и эмоции", InitAurasEmotesModule, "Каталог аур и эмоций для персонажа")
RegisterSlashCommands()
