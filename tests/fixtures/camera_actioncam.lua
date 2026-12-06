-- Runtime harness for the `.rps camera` and `.rps actioncam` contracts.
-- Loaded by test_camera_actioncam_runtime.py; it never touches a live game,
-- database or client installation. Every case builds a fresh sandbox in its own
-- Lua state (lua_runtime.py opens one state per test method).
--
-- Server side : NobleNextLua/Modules/Camera/NNCameraInit.lua
--               NobleNextLua/Modules/Camera/NNActionCamInit.lua
--               NobleNextLua/Modules/Countdown/NNCountdownInit.lua
-- Client side : NobleNextLua/Modules/Camera/NNActionCamClient.lua and
--               NobleNextLua/Modules/Countdown/NNCountdownClient.lua through the
--               AIO addon bridge (AIO.AddAddon() -> false in a client sandbox).
local ROOT = ROOT or "."
local cases = {}

-- 6277 — старый `.bindsight`-спелл, которого нет в DB2 12.1.5: новый модуль
-- вешает камеру напрямую через Unit:AddAura одним из BIND_SIGHT_SPELLS.
local OLD_SPELL_BIND_SIGHT = 6277
local THROTTLE_MS = 300
local PLAYER_EVENT_ON_COMMAND = 42
local PLAYER_EVENT_ON_LOGOUT = 4

local function check(condition, message)
    if not condition then
        error(message or "assertion failed", 0)
    end
end

local function assertMessageContains(unit, needle, reason)
    for _, message in ipairs(unit.messages or {}) do
        if message:find(needle, 1, true) then
            return
        end
    end
    error((reason or "missing message") .. ": " .. tostring(needle), 0)
end

local function assertNumberClose(actual, expected, reason)
    local number = tonumber(actual)
    check(number ~= nil, (reason or "not a number") .. ": " .. tostring(actual))
    check(math.abs(number - expected) < 1e-9,
        (reason or "wrong number") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

-- ===========================================================================
-- Shared server sandbox (NobleNextLua modules)
-- ===========================================================================
local function makeGuid(low)
    return setmetatable({ low = low }, {
        __tostring = function(self)
            return string.format("0x%016X", self.low)
        end,
    })
end

-- Полное сравнение GUID/юнитов. Модуль камеры сравнивает именно GUID
-- (ObjectGuid в Eluna имеет __tostring/__eq), поэтому мок обязан принимать
-- и юнит, и guid-объект, и строку.
local function guidStringOf(value)
    if value == nil then return nil end
    if type(value) == "string" then return value end
    if type(value) == "table" and type(value.GetGUID) == "function" then
        return tostring(value:GetGUID())
    end
    return tostring(value)
end

local function sameGuid(first, second)
    local firstText, secondText = guidStringOf(first), guidStringOf(second)
    return firstText ~= nil and firstText == secondText
end

local function sameUnitReference(first, second)
    if first == nil or second == nil then return false end
    if first == second then return true end
    return sameGuid(first, second)
end

-- Пересчитать legacy-флаги HasAura/GetAura(spellId) после изменения списка
-- аур с учётом кастеров.
local function refreshAuraFlags(unit, spellId)
    unit.aura = unit.aura or {}
    unit.auraObjects = unit.auraObjects or {}
    local latest, remaining
    for _, entry in ipairs(unit.auraEntries or {}) do
        if entry.spellId == spellId then
            latest = entry.aura
            remaining = (remaining or 0) + 1
        end
    end
    if remaining then
        unit.aura[spellId] = true
        unit.auraObjects[spellId] = latest
    else
        unit.aura[spellId] = nil
        unit.auraObjects[spellId] = nil
    end
end

local function newServerEnv()
    local env = {
        now = 10000,                 -- GetCurrTime(); real Eluna returns milliseconds
        events = {},
        logs = {},
        errors = {},
        modules = {},
        aioCalls = {},
        order = {},
        possessCalls = {},
        auraCalls = {},
        -- `.rps group rotatecam`: поворот персонажей БЕЗ переноса камеры.
        facingCalls = {},
        setFacingCalls = {},
        getAngleCalls = {},
        spawnCalls = {},
        despawnCalls = {},
        spawnedAnchors = {},
        unitsByGuid = {},
        playersByName = {},
        mapsById = {},
        nextGuidLow = 9000,
    }

    env.aio = {
        AddHandlers = function(name, handlers)
            env.handlerName = name
            env.handlers = handlers
            return handlers
        end,
        Handle = function(player, name, method, ...)
            local call = { player = player, name = name, method = method, args = { ... }, argc = select("#", ...) }
            table.insert(env.aioCalls, call)
            return true
        end,
    }

    _G.AIO = env.aio
    _G.NN_BOOTSTRAP_ACTIVE = true
    _G.GetStateMapId = function() return -1 end
    _G.GetCurrTime = function() return env.now end
    _G.RegisterPlayerEvent = function(event, handler)
        env.events[event] = handler
        return true
    end
    _G.PLAYER_EVENT_ON_COMMAND = PLAYER_EVENT_ON_COMMAND
    _G.PLAYER_EVENT_ON_LOGOUT = PLAYER_EVENT_ON_LOGOUT
    _G.GetPlayerByName = function(name) return env.playersByName[name] end
    _G.GetMapById = function(id) return env.mapsById[id] end
    _G.GetPlayerByGUID = function(guid) return env.unitsByGuid[tostring(guid)] end

    local noble = {}
    function noble.IsMainState() return true end
    function noble.Log(moduleName, details)
        table.insert(env.logs, tostring(moduleName) .. ": " .. tostring(details))
    end
    function noble.LogError(moduleName, details)
        table.insert(env.errors, tostring(moduleName) .. ": " .. tostring(details))
    end
    function noble.RegisterModule(name, info) env.modules[name] = info end

    -- Серверный реестр ActionCam. Настоящий API живёт в NNActionCamInit.lua
    -- (NobleNext.ActionCam = M, _G.NN_ACTIONCAM_API = M); групповая камера
    -- (NNCameraInit.lua) лишь спрашивает IsEnabled(member). В фикстуре флаг
    -- хранится прямо на юните: unit.actionCamEnabled == true означает, что
    -- ActionCam включён именно для этого игрока (строго == true: nil/false —
    -- выключен). groupCameraWorld() включает ActionCam всем участникам группы
    -- явно, а отдельный юнит без ActionCam проверяет фильтр.
    local actionCam = {}
    function actionCam.IsEnabled(member)
        if member == nil then return false end
        return member.actionCamEnabled == true
    end
    function actionCam.SetEnabled(member, enabled)
        if member == nil then return false end
        member.actionCamEnabled = enabled == true
        return true
    end
    noble.ActionCam = actionCam
    env.actionCamApi = actionCam
    env.noble = noble

    noble.AIO = env.aio
    _G.NobleNext = noble
    package.preload["NobleNext"] = function() return noble end

    package.path = ROOT .. "/NobleNextLua/?.lua;"
        .. ROOT .. "/NobleNextLua/?/?.lua;"
        .. package.path

    return env
end

local function newMap(env, id)
    local map = { id = id }
    env.mapsById[id] = map
    function map:GetId() return self.id end
    function map:GetWorldObject(guid) return env.unitsByGuid[tostring(guid)] end
    return map
end

local function newUnit(env, name, guidLow, map)
    local unit = {
        name = name,
        guidLow = guidLow,
        map = map or env.map,
        messages = {},
        castCalls = {},
        removeCalls = {},
        addAuraCalls = {},
        auraObjects = {},
        -- Новое хранилище аур с учётом кастера: список {spellId, caster, aura}.
        -- Несколько игроков могут держать bind sight на одной и той же цели,
        -- поэтому RemoveAura(spellId) (обратная совместимость) снимает все
        -- ауры этого спелла, а aura:Remove() — только ауру своего кастера.
        auraEntries = {},
        failAuras = {},
        aura = {},
        gmRank = 0,
        -- ActionCam выключен по умолчанию: групповая камера подключает только
        -- участников, у которых он явно включён (строго == true).
        actionCamEnabled = false,
        group = nil,
        x = 0, y = 0, z = 0, o = 0,
        spawnCalls = {},
        -- `.rps group rotatecam`: SetFacingToObject — основной путь 12.1.5,
        -- GetAngle/SetFacing — fallback для сборок без первого метода.
        facingCalls = {},
        setFacingCalls = {},
    }
    unit.guid = makeGuid(guidLow)
    env.unitsByGuid[tostring(unit.guid)] = unit
    env.playersByName[name] = unit

    function unit:GetName() return self.name end
    function unit:GetGUIDLow() return self.guidLow end
    function unit:GetGUID() return self.guid end
    function unit:GetMapId() return self.map:GetId() end
    function unit:GetMap() return self.map end
    function unit:GetSelection() return self.selection end
    function unit:GetX() return self.x or 0 end
    function unit:GetY() return self.y or 0 end
    function unit:GetZ() return self.z or 0 end
    function unit:GetO() return self.o or 0 end
    function unit:GetGMRank() return self.gmRank or 0 end
    function unit:IsGM() return (self.gmRank or 0) > 0 end
    function unit:GetGroup() return self.group end
    function unit:GetEntry() return self.entry end
    function unit:IsInWorld() return true end
    function unit:IsOnline() return true end
    -- Поворот к цели для `.rps group rotatecam`: камера НЕ переносится,
    -- меняется только facing персонажа (никаких AddAura/SetViewpoint).
    function unit:GetAngle(target)
        table.insert(env.getAngleCalls, { unit = self, target = target })
        return self.angle or 1.5
    end
    function unit:SetFacingToObject(target)
        table.insert(self.facingCalls, { target = target })
        table.insert(env.facingCalls, { unit = self, target = target })
        self.facingTarget = target
        table.insert(env.order, "SetFacingToObject:" .. self.name)
        return true
    end
    function unit:SetFacing(angle)
        table.insert(self.setFacingCalls, angle)
        table.insert(env.setFacingCalls, { unit = self, angle = angle })
        table.insert(env.order, "SetFacing:" .. self.name .. ":" .. tostring(angle))
        return true
    end
    function unit:SendBroadcastMessage(message) table.insert(self.messages, tostring(message)) end
    function unit:SendSysMessage(message) table.insert(self.messages, tostring(message)) end
    -- Bind sight 12.1.5: Unit:AddAura(spellId, target) на КАСТЕРА (игрока),
    -- аура — на цель; длительность продлевается aura:SetMaxDuration(-1) и
    -- aura:SetDuration(-1). CastSpell мок оставлен, чтобы тест падал, если
    -- старый механизм вернётся.
    --
    -- Ауры хранятся с учётом КАСТЕРА (auraEntries = { {spellId, caster, aura} }):
    -- несколько игроков группы могут одновременно смотреть глазами одной цели,
    -- и каждого нужно снимать индивидуально через target:GetAura(spellId, caster)
    -- -> aura:Remove(). Старый контракт target:HasAura(spellId) /
    -- target:RemoveAura(spellId) (снять все ауры этого id) сохранён полностью.
    function unit:HasAura(spellId) return self.aura[spellId] == true end
    function unit:GetAura(spellId, caster)
        if caster == nil then
            return (self.auraObjects or {})[spellId]
        end
        for _, entry in ipairs(self.auraEntries or {}) do
            if entry.spellId == spellId and sameUnitReference(entry.caster, caster) then
                return entry.aura
            end
        end
        return nil
    end
    function unit:AddAura(spellId, target)
        target = target or self
        if self.failAuras and self.failAuras[spellId] then
            table.insert(env.auraCalls, {
                caster = self, target = target, spellId = spellId,
                method = "AddAura", returnedNil = true,
            })
            return nil
        end

        target.auraEntries = target.auraEntries or {}
        target.auraObjects = target.auraObjects or {}
        target.aura = target.aura or {}

        -- Рефреш: у того же кастера та же аура уже висит на цели — настоящий
        -- Unit::AddAura обновляет существующую Aura, а не плодит вторую.
        local aura
        for _, entry in ipairs(target.auraEntries) do
            if entry.spellId == spellId and sameUnitReference(entry.caster, self) then
                aura = entry.aura
                break
            end
        end

        local refreshed = aura ~= nil
        if not refreshed then
            aura = {
                spellId = spellId,
                owner = target,
                caster = self,
                duration = nil,
                maxDuration = nil,
                methodCalls = {},
                removed = false,
            }
            function aura:GetAuraId() return self.spellId end
            function aura:GetOwner() return self.owner end
            function aura:GetCaster() return self.caster end
            function aura:GetDuration() return self.duration end
            function aura:GetMaxDuration() return self.maxDuration end
            function aura:SetDuration(duration)
                self.duration = duration
                table.insert(self.methodCalls, { method = "SetDuration", value = duration })
                table.insert(env.auraCalls, {
                    caster = self.caster, target = self.owner, spellId = self.spellId,
                    method = "SetDuration", value = duration, aura = self,
                })
                return true
            end
            function aura:SetMaxDuration(duration)
                self.maxDuration = duration
                table.insert(self.methodCalls, { method = "SetMaxDuration", value = duration })
                table.insert(env.auraCalls, {
                    caster = self.caster, target = self.owner, spellId = self.spellId,
                    method = "SetMaxDuration", value = duration, aura = self,
                })
                return true
            end
            -- Индивидуальное снятие: убирает ТОЛЬКО ауру своего кастера.
            -- RemoveAura(spellId) остаётся «снять все ауры этого спелла».
            function aura:Remove()
                if self.removed then return false end
                self.removed = true
                local owner = self.owner
                owner.auraEntries = owner.auraEntries or {}
                for index = #owner.auraEntries, 1, -1 do
                    if owner.auraEntries[index].aura == self then
                        table.remove(owner.auraEntries, index)
                    end
                end
                refreshAuraFlags(owner, self.spellId)
                table.insert(owner.removeCalls, self.spellId)
                table.insert(env.auraCalls, {
                    caster = self.caster, target = owner, spellId = self.spellId,
                    method = "Remove", aura = self,
                })
                table.insert(env.order, "RemoveAura:" .. (owner.GetName and owner:GetName() or "nil")
                    .. ":" .. tostring(self.spellId))
                return true
            end

            table.insert(target.auraEntries, { spellId = spellId, caster = self, aura = aura })
        end

        target.aura[spellId] = true
        target.auraObjects[spellId] = aura
        aura.removed = false
        aura.duration = nil
        aura.maxDuration = nil

        table.insert(self.addAuraCalls, {
            spellId = spellId, target = target, aura = aura, refreshed = refreshed,
        })
        table.insert(env.auraCalls, {
            caster = self, target = target, spellId = spellId, method = "AddAura",
            aura = aura, refreshed = refreshed,
        })
        if not refreshed then
            table.insert(env.order, "AddAura:" .. self.name .. "->"
                .. (target.GetName and target:GetName() or "nil") .. ":" .. tostring(spellId))
        end
        return aura
    end
    function unit:RemoveAura(spellId)
        self.auraEntries = self.auraEntries or {}
        for index = #self.auraEntries, 1, -1 do
            if self.auraEntries[index].spellId == spellId then
                self.auraEntries[index].aura.removed = true
                table.remove(self.auraEntries, index)
            end
        end
        self.aura[spellId] = nil
        if self.auraObjects then self.auraObjects[spellId] = nil end
        table.insert(self.removeCalls, spellId)
        table.insert(env.order, "RemoveAura:" .. self.name .. ":" .. tostring(spellId))
        return true
    end
    function unit:RemoveBindSightAuras()
        self.bindSightRemovals = (self.bindSightRemovals or 0) + 1
        for spellId in pairs(self.aura) do
            self.aura[spellId] = nil
        end
        if self.auraObjects then
            for spellId in pairs(self.auraObjects) do
                self.auraObjects[spellId] = nil
            end
        end
        self.auraEntries = {}
        table.insert(env.order, "RemoveBindSightAuras:" .. self.name)
        return true
    end
    function unit:Possess(target)
        table.insert(env.possessCalls, { unit = self, target = target })
        table.insert(env.order, "Possess:" .. self.name)
        return true
    end
    function unit:CastSpell(target, spellId, triggered)
        table.insert(self.castCalls, { target = target, spellId = spellId, triggered = triggered })
        table.insert(env.order, "CastSpell:" .. self.name .. "->"
            .. (target and target:GetName() or "nil") .. ":" .. tostring(spellId))
        if target then
            target.aura = target.aura or {}
            target.aura[spellId] = true
        end
        return true
    end
    -- .rps group selfcam: WORLD_TRIGGER (entry 12999) спавнится в точке
    -- вызывающего и служит якорем-«камерой» для всей группы. Мок возвращает
    -- полноценный юнит с DespawnOrUnsummon() и фиксирует факт деспавна.
    function unit:SpawnCreature(entry, x, y, z, o, spawnType, despawnTimer)
        env.nextGuidLow = env.nextGuidLow + 1
        local anchorName = "Якорь#" .. tostring(#env.spawnedAnchors + 1)
        local anchor = newUnit(env, anchorName, env.nextGuidLow, self.map)
        anchor.entry = entry
        anchor.x, anchor.y, anchor.z, anchor.o = x, y, z, o
        anchor.spawnType = spawnType
        anchor.despawnTimer = despawnTimer
        anchor.despawned = false
        anchor.isCameraAnchor = true
        anchor.spawnOwner = self
        env.spawnedAnchors[#env.spawnedAnchors + 1] = anchor

        function anchor:GetEntry() return self.entry end
        function anchor:GetCreatureType() return 10 end
        function anchor:IsWorldObject() return true end
        function anchor:DespawnOrUnsummon(delay)
            if self.despawned then return false end
            self.despawned = true
            self.despawnDelay = delay
            -- Настоящий деспавн снимает и ауры камеры с якоря.
            self.aura = {}
            self.auraObjects = {}
            self.auraEntries = {}
            table.insert(env.despawnCalls, {
                anchor = self, entry = self.entry, delay = delay, caller = unit,
            })
            table.insert(env.order, "Despawn:" .. self:GetName())
            return true
        end

        local spawn = {
            entry = entry, x = x, y = y, z = z, o = o,
            spawnType = spawnType, despawnTimer = despawnTimer,
            anchor = anchor, mapId = self:GetMapId(), owner = self,
        }
        table.insert(self.spawnCalls, spawn)
        table.insert(env.spawnCalls, spawn)
        table.insert(env.order, "SpawnCreature:" .. self:GetName() .. ":" .. tostring(entry))
        return anchor
    end
    return unit
end

-- Group-мок для `.rps group targetcam` / `.rps group selfcam`:
-- Group:IsLeader(guid), Group:IsAssistant(guid), Group:GetMembers(),
-- Group:GetGUID(). Ассистенты рейда считаются ассистентами группы.
local function newGroup(env, options)
    options = options or {}
    local group = {
        guid = options.guid or makeGuid(options.guidLow or 0xC01),
        members = {},
        assistants = {},
        leader = nil,
        isRaid = true,
    }
    function group:GetGUID() return self.guid end
    function group:GetLeaderGUID()
        if self.leader and type(self.leader.GetGUID) == "function" then
            return self.leader:GetGUID()
        end
        return self.guid
    end
    function group:GetMembers() return self.members end
    function group:IsRaidGroup() return self.isRaid end
    function group:IsLeader(guid)
        return self.leader ~= nil and sameUnitReference(self.leader, guid)
    end
    function group:IsAssistant(guid)
        for _, assistant in ipairs(self.assistants) do
            if sameUnitReference(assistant, guid) then return true end
        end
        return false
    end
    return group
end

local function joinGroup(group, unit, role)
    unit.group = group
    unit.groupRole = role
    table.insert(group.members, unit)
    if role == "leader" then
        group.leader = unit
    elseif role == "assistant" then
        table.insert(group.assistants, unit)
    end
    return unit
end

-- A world with the player on map 0, one target on the same map and one player
-- on a different map (used for the cross-map rejection).
local function newWorld()
    local env = newServerEnv()
    env.map = newMap(env, 0)
    env.otherMap = newMap(env, 1)
    env.player = newUnit(env, "Тестер", 42, env.map)
    env.target = newUnit(env, "Цель", 43, env.map)
    env.target2 = newUnit(env, "Вторая цель", 45, env.map)
    env.farPlayer = newUnit(env, "Далёкий", 44, env.otherMap)
    return env
end

local function loadCameraModule(env)
    _G.NN_MOD_CAMERA_BOOTSTRAPPED = nil
    local module = assert(loadfile(ROOT .. "/NobleNextLua/Modules/Camera/NNCameraInit.lua"))()
    check(type(module) == "table", "NNCameraInit must return a module table")
    check(type(module.OnCoreCommand) == "function", "NNCameraInit.OnCoreCommand is missing")
    check(NobleNext.Camera == module, "the native camera command must find its Lua entry point")
    check(type(module.BIND_SIGHT_SPELLS) == "table", "NNCameraInit.BIND_SIGHT_SPELLS must be a table")
    check(#module.BIND_SIGHT_SPELLS >= 1, "BIND_SIGHT_SPELLS must not be empty")
    check(module.PERMANENT_DURATION == -1,
        "PERMANENT_DURATION must be -1 (bind sight aura is made permanent)")
    check(module.SPELL_BIND_SIGHT == module.BIND_SIGHT_SPELLS[1],
        "SPELL_BIND_SIGHT must stay compatible with the first BIND_SIGHT_SPELLS entry")
    env.M = module

    function env:raw(command, player)
        player = player or self.player
        return self.M.OnCoreCommand(player, command, player.canOverrideGroupRole)
    end
    function env:run(command, player)
        self.now = self.now + 1000
        return self:raw(command, player)
    end
    function env:logout(player)
        local handler = self.events[PLAYER_EVENT_ON_LOGOUT]
        check(handler, "ON_LOGOUT (" .. PLAYER_EVENT_ON_LOGOUT .. ") must be registered")
        handler(PLAYER_EVENT_ON_LOGOUT, player or self.player)
    end
    function env:lastCast(player)
        local casts = (player or self.player).castCalls
        return casts[#casts]
    end
    -- Камера обязана вешаться через Unit:AddAura, а не через старый CastSpell.
    function env:assertNoCast(player)
        local unit = player or self.player
        check(#unit.castCalls == 0,
            "bind sight must be applied via Unit:AddAura, not CastSpell; got "
                .. #unit.castCalls .. " CastSpell call(s)")
    end
    function env:assertAuraPermanent(unit, spellId, reason)
        reason = reason or "bind sight aura"
        check(unit.aura[spellId] == true, reason .. ": " .. tostring(unit:GetName())
            .. " must carry bind sight aura " .. tostring(spellId))
        local aura = (unit.auraObjects or {})[spellId]
        check(aura ~= nil, reason .. ": the aura object " .. tostring(spellId)
            .. " must be tracked")
        check(aura.maxDuration == self.M.PERMANENT_DURATION,
            reason .. ": SetMaxDuration(" .. tostring(self.M.PERMANENT_DURATION)
                .. ") must make the aura permanent, got " .. tostring(aura.maxDuration))
        check(aura.duration == self.M.PERMANENT_DURATION,
            reason .. ": SetDuration(" .. tostring(self.M.PERMANENT_DURATION)
                .. ") must make the aura permanent, got " .. tostring(aura.duration))

        local maxAt, durationAt
        for index, call in ipairs(self.auraCalls) do
            if call.aura == aura then
                if call.method == "SetMaxDuration" then
                    maxAt = index
                elseif call.method == "SetDuration" then
                    durationAt = index
                end
            end
        end
        check(maxAt ~= nil, reason .. ": SetMaxDuration must be called on the new aura")
        check(durationAt ~= nil, reason .. ": SetDuration must be called on the new aura")
        check(maxAt < durationAt,
            reason .. ": SetMaxDuration must precede SetDuration (client timer flag)")
    end
    return env
end

local function cameraWorld()
    local env = newWorld()
    return loadCameraModule(env)
end

-- ---------------------------------------------------------------------------
-- Мир группы для `.rps group targetcam` / `.rps group selfcam`
-- ---------------------------------------------------------------------------
-- Состав: лидер (кастер команд), помощник рейда, обычный участник и участник
-- на другой карте; отдельный ГМ вне группы; НИП-цели на карте лидера.
-- ActionCam включён всем участникам группы и ГМ-группы: групповые камеры
-- подключают только игроков с включённым ActionCam, поэтому существующие
-- тесты targetcam/selfcam/help/access должны видеть прежний состав.
-- options.noActionCam добавляет в группу участника "БезActionCam" с
-- выключенным ActionCam — для проверки фильтра.
local function groupCameraWorld(options)
    options = options or {}
    local env = newServerEnv()
    env.map = newMap(env, 0)
    env.otherMap = newMap(env, 1)
    env.group = newGroup(env, { guidLow = 0xC01 })

    env.player = newUnit(env, "Лидер", 42, env.map)
    env.player.gmRank = options.leaderGmRank or 0
    env.player.actionCamEnabled = true
    env.player.x, env.player.y, env.player.z, env.player.o = 101.5, 202.25, 303.75, 1.5
    joinGroup(env.group, env.player, "leader")

    env.assistant = newUnit(env, "Помощник", 43, env.map)
    env.assistant.actionCamEnabled = true
    env.assistant.x, env.assistant.y, env.assistant.z, env.assistant.o = 111.0, 222.0, 333.0, 2.0
    joinGroup(env.group, env.assistant, "assistant")

    env.member = newUnit(env, "Участник", 46, env.map)
    env.member.actionCamEnabled = true
    env.member.x, env.member.y, env.member.z, env.member.o = 121.0, 232.0, 343.0, 3.0
    joinGroup(env.group, env.member, "member")

    -- Участник группы, но на другой карте: камера ему не положена.
    env.otherMapMember = newUnit(env, "Дальний", 47, env.otherMap)
    env.otherMapMember.actionCamEnabled = true
    env.otherMapMember.x, env.otherMapMember.y = 500.0, 600.0
    joinGroup(env.group, env.otherMapMember, "member")

    -- Участник группы на основной карте без ActionCam: фильтр обязан его
    -- пропустить (noActionCam включён опцией, чтобы прежние тесты не меняли
    -- состав группы).
    if options.noActionCam then
        env.noActionCam = newUnit(env, "БезActionCam", 52, env.map)
        env.noActionCam.actionCamEnabled = false
        env.noActionCam.x, env.noActionCam.y, env.noActionCam.z = 131.0, 242.0, 353.0
        joinGroup(env.group, env.noActionCam, "member")
    end

    env.gm = newUnit(env, "ГМ", 48, env.map)
    env.gm.canOverrideGroupRole = true
    env.gm.actionCamEnabled = true
    env.gm.x, env.gm.y, env.gm.z, env.gm.o = 7.0, 8.0, 9.0, 0.5
    -- ГМ отдельной группы: доступ по RBAC 3079, но не лидер и не ассистент.
    env.gmGroup = newGroup(env, { guidLow = 0xC02 })
    env.gmLeader = newUnit(env, "ГМ-лидер", 51, env.map)
    env.gmLeader.actionCamEnabled = true
    joinGroup(env.gmGroup, env.gmLeader, "leader")
    joinGroup(env.gmGroup, env.gm, "member")

    env.target = newUnit(env, "Цель", 45, env.map)
    env.target.entry = 12345
    env.target2 = newUnit(env, "Вторая цель", 49, env.map)
    env.target2.entry = 12346

    env.outsider = newUnit(env, "Одиночка", 50, env.map)
    env.outsider.gmRank = 0

    return loadCameraModule(env)
end

-- Общие проверки для group-команд.
local function installGroupHelpers(env)
    function env:groupMembersOnMap(mapId)
        local list = {}
        for _, member in ipairs(self.group:GetMembers()) do
            if member:GetMapId() == mapId then table.insert(list, member) end
        end
        return list
    end
    function env:groupMembersOffMap(mapId)
        local list = {}
        for _, member in ipairs(self.group:GetMembers()) do
            if member:GetMapId() ~= mapId then table.insert(list, member) end
        end
        return list
    end
    function env:findAura(target, caster)
        for _, entry in ipairs(target.auraEntries or {}) do
            if sameUnitReference(entry.caster, caster) then
                return entry.aura, entry
            end
        end
        return nil
    end
    function env:auraCount(target)
        return #(target.auraEntries or {})
    end
    function env:assertAuraPermanentObject(aura, reason)
        reason = reason or "group bind sight aura"
        check(aura ~= nil, reason .. ": the aura object must exist")
        check(aura.maxDuration == self.M.PERMANENT_DURATION,
            reason .. ": SetMaxDuration(" .. tostring(self.M.PERMANENT_DURATION)
                .. ") must make the aura permanent, got " .. tostring(aura.maxDuration))
        check(aura.duration == self.M.PERMANENT_DURATION,
            reason .. ": SetDuration(" .. tostring(self.M.PERMANENT_DURATION)
                .. ") must make the aura permanent, got " .. tostring(aura.duration))
        local maxAt, durationAt
        for index, call in ipairs(self.auraCalls) do
            if call.aura == aura then
                if call.method == "SetMaxDuration" then maxAt = index
                elseif call.method == "SetDuration" then durationAt = index end
            end
        end
        check(maxAt ~= nil, reason .. ": SetMaxDuration must be called on this aura")
        check(durationAt ~= nil, reason .. ": SetDuration must be called on this aura")
        check(maxAt < durationAt, reason .. ": SetMaxDuration must precede SetDuration")
    end
    -- Камера участника `caster` подключена к `target`.
    function env:assertCameraOn(target, caster, reason)
        local aura = self:findAura(target, caster)
        check(aura ~= nil, (reason or "group camera") .. ": " .. caster:GetName()
            .. " must hold a bind sight aura on " .. target:GetName())
        check(aura.owner == target, (reason or "group camera")
            .. ": the aura must be tracked on " .. target:GetName())
        check(aura.caster == caster, (reason or "group camera")
            .. ": the aura caster must be " .. caster:GetName())
        self:assertAuraPermanentObject(aura, (reason or "group camera") .. " ("
            .. caster:GetName() .. " -> " .. target:GetName() .. ")")
        return aura
    end
    function env:assertNoCameraOn(target, caster, reason)
        local aura = self:findAura(target, caster)
        check(aura == nil, (reason or "group camera") .. ": " .. caster:GetName()
            .. " must NOT hold a bind sight aura on " .. target:GetName())
    end
    -- Все участники группы на карте цели получили камеру, участники с другой
    -- карты — нет; сам target (если он в группе) камеру на себя не получает.
    function env:assertGroupTargetCamera(target, reason)
        reason = reason or "group targetcam"
        for _, member in ipairs(self.group:GetMembers()) do
            if member:GetMapId() == target:GetMapId() and not sameUnitReference(member, target) then
                self:assertCameraOn(target, member, reason)
            end
        end
        for _, member in ipairs(self.group:GetMembers()) do
            if member:GetMapId() ~= target:GetMapId() then
                self:assertNoCameraOn(target, member, reason .. " (other map)")
            end
        end
    end
    function env:lastAnchor()
        return self.spawnedAnchors[#self.spawnedAnchors]
    end

    -- -----------------------------------------------------------------------
    -- ActionCam-фильтр и SmoothFocus (NobleNext.AIO.Handle)
    -- -----------------------------------------------------------------------
    -- Сервер зовёт NobleNext.AIO.Handle(member, "NNActionCam", "SmoothFocus",
    -- true|false) — мок newServerEnv пишет каждый вызов в env.aioCalls.
    function env:smoothFocusCalls(member)
        local calls = {}
        for _, call in ipairs(self.aioCalls) do
            if call.name == "NNActionCam" and call.method == "SmoothFocus"
                and (member == nil or call.player == member) then
                table.insert(calls, call)
            end
        end
        return calls
    end
    function env:lastSmoothFocus(member)
        local calls = self:smoothFocusCalls(member)
        return calls[#calls]
    end
    function env:assertSmoothFocus(member, expected, reason, expectedCount)
        reason = reason or "SmoothFocus"
        local calls = self:smoothFocusCalls(member)
        check(#calls == (expectedCount or 1), reason .. ": " .. member:GetName()
            .. " must receive " .. tostring(expectedCount or 1) .. " SmoothFocus call(s), got "
            .. #calls)
        local call = calls[#calls]
        check(call.argc == 1, reason .. ": SmoothFocus must pass exactly one argument, got "
            .. tostring(call.argc))
        check(call.args[1] == expected, reason .. ": " .. member:GetName()
            .. " must receive SmoothFocus(" .. tostring(expected) .. "), got "
            .. tostring(call.args[1]))
        return call
    end
    function env:assertNoSmoothFocus(member, reason)
        reason = reason or "SmoothFocus"
        local calls = self:smoothFocusCalls(member)
        check(#calls == 0, reason .. ": " .. member:GetName()
            .. " must NOT receive SmoothFocus, got " .. #calls)
    end
    function env:disableGroupActionCam()
        for _, member in ipairs(self.group:GetMembers()) do
            member.actionCamEnabled = false
        end
    end
    -- Участник, которого фильтр ActionCam обязан пропустить: ни ауры на цели,
    -- ни активной камеры, ни SmoothFocus, ни группового сообщения.
    function env:assertActionCamFiltered(member, target, reason)
        reason = reason or "ActionCam filter"
        if target ~= nil then
            self:assertNoCameraOn(target, member, reason)
        end
        check(self.M.GetActive(member) == nil,
            reason .. ": " .. member:GetName() .. " must not get an active camera")
        self:assertNoSmoothFocus(member, reason)
        check(#member.messages == 0,
            reason .. ": " .. member:GetName() .. " must not receive group chat messages")
    end

    -- -----------------------------------------------------------------------
    -- `.rps group rotatecam`: RotateSmooth + поворот к цели БЕЗ переноса камеры
    -- -----------------------------------------------------------------------
    -- Сервер зовёт NobleNext.AIO.Handle(member, "NNActionCam", "RotateSmooth",
    -- 2.5) и member:SetFacingToObject(target). Аур/активных камер быть не должно.
    function env:rotateSmoothCalls(member)
        local calls = {}
        for _, call in ipairs(self.aioCalls) do
            if call.name == "NNActionCam" and call.method == "RotateSmooth"
                and (member == nil or call.player == member) then
                table.insert(calls, call)
            end
        end
        return calls
    end
    function env:assertRotateSmooth(member, expectedSeconds, reason)
        reason = reason or "RotateSmooth"
        local calls = self:rotateSmoothCalls(member)
        check(#calls == 1, reason .. ": " .. member:GetName()
            .. " must receive exactly one RotateSmooth call, got " .. #calls)
        check(calls[1].argc == 1,
            reason .. ": RotateSmooth must pass exactly one argument (seconds), got "
                .. tostring(calls[1].argc))
        assertNumberClose(calls[1].args[1], expectedSeconds, reason .. ": RotateSmooth seconds")
        return calls[1]
    end
    function env:assertNoRotateSmooth(member, reason)
        reason = reason or "RotateSmooth"
        local calls = self:rotateSmoothCalls(member)
        check(#calls == 0, reason .. ": " .. member:GetName()
            .. " must NOT receive RotateSmooth, got " .. #calls)
    end
    function env:assertFacingToObject(member, target, reason)
        reason = reason or "rotatecam facing"
        check(#member.facingCalls == 1, reason .. ": " .. member:GetName()
            .. " must be turned exactly once, got " .. #member.facingCalls)
        check(sameUnitReference(member.facingCalls[1].target, target),
            reason .. ": " .. member:GetName() .. " must face " .. target:GetName())
    end
    function env:lastFacingTarget(member)
        local calls = member.facingCalls or {}
        local last = calls[#calls]
        return last and last.target or nil
    end
    function env:assertLastFacing(member, target, reason)
        reason = reason or "rotatecam facing"
        local actual = self:lastFacingTarget(member)
        check(actual ~= nil, reason .. ": " .. member:GetName() .. " was never turned")
        check(sameUnitReference(actual, target), reason .. ": " .. member:GetName()
            .. " must face " .. target:GetName())
    end
    function env:assertNoFacing(member, reason)
        reason = reason or "rotatecam facing"
        check(#member.facingCalls == 0 and #member.setFacingCalls == 0,
            reason .. ": " .. member:GetName() .. " must NOT be turned")
    end
    -- rotatecam не переносит камеру: ни аур, ни записей activeCameras.
    function env:assertNoCameraTransfer(reason)
        reason = reason or "rotatecam must not transfer the camera"
        check(#self.auraCalls == 0, reason .. ": no AddAura/aura call may happen, got "
            .. #self.auraCalls)
        for _, member in ipairs(self.group:GetMembers()) do
            check(#member.addAuraCalls == 0, reason .. ": " .. member:GetName()
                .. " must not apply AddAura")
            check(#member.castCalls == 0, reason .. ": " .. member:GetName()
                .. " must not cast")
            check(self.M.GetActive(member) == nil, reason .. ": " .. member:GetName()
                .. " must not get an active camera")
        end
    end
    return env
end

-- ===========================================================================
-- .rps camera
-- ===========================================================================
function cases.camera_bind_selection()
    local env = cameraWorld()
    local player, target = env.player, env.target
    local firstSpell = env.M.BIND_SIGHT_SPELLS[1]
    check(not env.events[PLAYER_EVENT_ON_COMMAND],
        "ON_COMMAND must not bypass core RBAC")
    check(env.events[PLAYER_EVENT_ON_LOGOUT],
        "ON_LOGOUT (" .. PLAYER_EVENT_ON_LOGOUT .. ") must be registered in WORLD state")

    -- BIND_SIGHT_SPELLS: 6277 нет в DB2 12.1.5, а 2096 (Mind Vision) обязан
    -- остаться fallback-спеллом.
    local hasMindVision = false
    for _, spellId in ipairs(env.M.BIND_SIGHT_SPELLS) do
        check(spellId ~= OLD_SPELL_BIND_SIGHT,
            "6277 must not be used in 12.1.5 (the spell does not exist)")
        if spellId == 2096 then hasMindVision = true end
    end
    check(hasMindVision, "BIND_SIGHT_SPELLS must keep 2096 (Mind Vision) as a fallback")

    player.selection = target
    local handled = env:run("rps camera")
    check(handled == false, "`rps camera` with a selected target must handle the command")

    env:assertNoCast(player)
    check(#player.addAuraCalls == 1,
        "expected exactly one Unit:AddAura, got " .. #player.addAuraCalls)
    local addAura = player.addAuraCalls[1]
    check(addAura.spellId == firstSpell,
        "the first BIND_SIGHT_SPELLS spell must be tried first, got " .. tostring(addAura.spellId))
    check(addAura.target == target, "the aura must be applied to the selected target")
    env:assertAuraPermanent(target, addAura.spellId, "selected target")
    check(#env.possessCalls == 0, "`rps camera` must not possess (take control of) the target")

    local active = env.M.GetActive(player)
    check(type(active) == "table", "GetActive must expose the bound camera entry")
    check(active.targetName == target:GetName(), "active entry must keep the target name")
    check(tostring(active.targetGuid) == tostring(target:GetGUID()),
        "active entry must keep the target GUID")
    check(active.mapId == target:GetMapId(), "active entry must keep the target map id")
    check(active.spellId == addAura.spellId,
        "the active entry must remember which bind sight spell was applied")
end

function cases.camera_switch_detaches_previous()
    local env = cameraWorld()
    local player = env.player
    local first, second = env.target, env.target2

    player.selection = first
    check(env:run("rps camera") == false, "first bind must be handled")
    local firstSpell = env.M.GetActive(player).spellId
    check(#player.addAuraCalls == 1, "first bind must apply one bind sight aura")
    check(#player.castCalls == 0, "first bind must not use CastSpell")

    player.selection = second
    check(env:run("rps camera") == false, "second bind must be handled")
    check(#player.addAuraCalls == 2, "switching must apply the aura to the new target once")

    local previousRemove, newAdd
    for index, entry in ipairs(env.order) do
        if entry == "RemoveAura:" .. first:GetName() .. ":" .. tostring(firstSpell) then
            previousRemove = index
        elseif entry == "AddAura:" .. player:GetName() .. "->" .. second:GetName()
            .. ":" .. tostring(env.M.BIND_SIGHT_SPELLS[1]) then
            newAdd = index
        end
    end
    check(previousRemove ~= nil,
        "the previous target must lose the bind sight aura it actually received")
    check(newAdd ~= nil, "the new target must receive Unit:AddAura")
    check(previousRemove < newAdd,
        "the previous camera must be detached BEFORE Unit:AddAura on the new target")
    check(first.aura[firstSpell] == nil, "the previous target must no longer carry the aura")
    check(second.aura[env.M.BIND_SIGHT_SPELLS[1]] == true,
        "the new target must carry the bind sight aura")
    env:assertAuraPermanent(second, env.M.BIND_SIGHT_SPELLS[1], "switched target")
    check(env.M.GetActive(player).targetName == second:GetName(),
        "the active camera must follow the new target")
end

function cases.camera_off_detaches()
    local env = cameraWorld()
    local player, target = env.player, env.target
    player.selection = target
    check(env:run("rps camera") == false, "bind must be handled")
    local active = env.M.GetActive(player)
    check(active ~= nil, "bind must be active")
    local appliedSpell = active.spellId

    check(env:run("rps camera off") == false, "`rps camera off` must be handled")
    check(env.M.GetActive(player) == nil, "`rps camera off` must clear the active camera")
    local removed = false
    for _, spellId in ipairs(target.removeCalls) do
        if spellId == appliedSpell then removed = true end
    end
    check(removed, "`rps camera off` must remove aura " .. tostring(appliedSpell)
        .. " from the target")
    check(target.aura[appliedSpell] == nil, "the target must no longer carry the aura")
    check(#player.castCalls == 0, "`rps camera off` must not use CastSpell")
    check(#player.addAuraCalls == 1, "`rps camera off` must not apply another aura")
    -- Возврат личной камеры сбрасывает клиентскую плавность ровно одним
    -- AIO "NNActionCam"/"SmoothFocus" = false.
    check(#env.aioCalls == 1,
        "`rps camera off` must send exactly one SmoothFocus(false), got "
            .. #env.aioCalls)
    check(env.aioCalls[1].name == "NNActionCam", "the personal reset must use the NNActionCam channel")
    check(env.aioCalls[1].method == "SmoothFocus",
        "the personal reset must call the SmoothFocus method, got "
            .. tostring(env.aioCalls[1].method))
    check(env.aioCalls[1].args[1] == false,
        "the personal reset must disable smooth focus (false)")
end

function cases.camera_no_target_is_rejected()
    local env = cameraWorld()
    local player = env.player
    player.selection = nil
    check(env:run("rps camera") == false, "`rps camera` without selection must be handled")
    check(#player.addAuraCalls == 0, "`rps camera` without selection must not apply an aura")
    check(#player.castCalls == 0, "`rps camera` without selection must not use CastSpell")
    check(env.M.GetActive(player) == nil, "no camera may be active without a target")
    assertMessageContains(player, "Камера", "the player must be told that no target is selected")
end

function cases.camera_self_target_detaches()
    local env = cameraWorld()
    local player = env.player
    player.selection = player
    check(env:run("rps camera") == false, "`rps camera` on self must be handled")
    check(#player.addAuraCalls == 0, "`rps camera` on self must not apply bind sight")
    check(#player.castCalls == 0, "`rps camera` on self must not use CastSpell")
    check(env.M.GetActive(player) == nil, "`rps camera` on self must not leave a camera active")
    assertMessageContains(player, "Камера", "the player must be told that self-targeting is not a camera")
end

function cases.camera_named_player_same_map()
    local env = cameraWorld()
    local player, target = env.player, env.target
    player.selection = nil
    check(env:run("rps camera " .. target:GetName()) == false, "`rps camera <name>` must be handled")
    check(#player.addAuraCalls == 1, "`rps camera <name>` must apply bind sight once")
    local addAura = player.addAuraCalls[1]
    check(addAura.target == target,
        "`rps camera <name>` must find the player through GetPlayerByName")
    check(addAura.spellId == env.M.BIND_SIGHT_SPELLS[1],
        "`rps camera <name>` must try the first bind sight spell")
    env:assertAuraPermanent(target, addAura.spellId, "named target")
    check(#player.castCalls == 0, "`rps camera <name>` must not use CastSpell")
    local active = env.M.GetActive(player)
    check(type(active) == "table" and active.targetName == target:GetName(),
        "the named target must become the active camera")
end

function cases.camera_named_player_other_map_rejected()
    local env = cameraWorld()
    local player, far = env.player, env.farPlayer
    player.selection = nil
    check(env:run("rps camera " .. far:GetName()) == false,
        "`rps camera <name>` on another map must be handled (and rejected)")
    check(#player.addAuraCalls == 0,
        "a player on another map must never receive the bind sight aura")
    check(env.M.GetActive(player) == nil, "a rejected cross-map target must not become active")
    assertMessageContains(player, "Камера", "the player must be told about the map restriction")
end

function cases.camera_logout_detaches()
    local env = cameraWorld()
    local player, target = env.player, env.target
    player.selection = target
    check(env:run("rps camera") == false, "bind must be handled")
    local active = env.M.GetActive(player)
    check(active ~= nil, "bind must be active")
    local appliedSpell = active.spellId

    env:logout(player)
    check(env.M.GetActive(player) == nil, "logout must clear the active camera")
    local removed = false
    for _, spellId in ipairs(target.removeCalls) do
        if spellId == appliedSpell then removed = true end
    end
    check(removed, "logout must remove the bind sight aura from the previous target")
    check(target.aura[appliedSpell] == nil, "logout must leave no bind sight aura behind")
end

function cases.camera_throttle()
    local env = cameraWorld()
    local player = env.player
    player.selection = env.target
    check(env:raw("rps camera") == false, "first bind must be handled")
    check(#player.addAuraCalls == 1, "first bind must apply one aura")

    -- Same GetCurrTime(): the 300 ms fence must reject the repeat.
    player.selection = env.target2
    check(env:raw("rps camera") == false, "a throttled command is still consumed")
    check(#player.addAuraCalls == 1, "a command inside the 300 ms fence must not apply an aura")
    check(env.M.GetActive(player).targetName == env.target:GetName(),
        "a throttled command must not replace the active camera")

    env.now = env.now + THROTTLE_MS - 1
    check(env:raw("rps camera") == false, "a command just inside the fence is consumed")
    check(#player.addAuraCalls == 1, "a command just inside the fence must not apply an aura")

    env.now = env.now + 2
    check(env:raw("rps camera") == false, "a command past the fence must be handled")
    check(#player.addAuraCalls == 2, "a command past the fence must apply an aura")

    -- ClearThrottle drops the fence for the player immediately.
    env.M.ClearThrottle(player)
    player.selection = env.target
    check(env:raw("rps camera") == false, "a command after ClearThrottle must be handled")
    check(#player.addAuraCalls == 3, "ClearThrottle must allow an immediate command")
    check(#player.castCalls == 0, "the throttle path must never use CastSpell")
end

function cases.camera_foreign_commands()
    local env = cameraWorld()
    local player = env.player
    player.selection = env.target
    check(env:raw("rps status") == true, "`rps status` belongs to another module and must fall through")
    check(env:raw("rps paura 1") == true, "`rps paura` belongs to another module and must fall through")
    check(env:raw("rps actioncam") == true,
        "`rps actioncam` belongs to the actioncam module and must fall through")
    check(env:raw("something else") == true, "commands without the rps prefix must fall through")
    check(#player.addAuraCalls == 0, "foreign commands must never apply a bind sight aura")
    check(#player.castCalls == 0, "foreign commands must never cast")
    check(env.M.GetActive(player) == nil, "foreign commands must not create an active camera")
end

function cases.camera_spell_fallback()
    local env = cameraWorld()
    local player, target = env.player, env.target
    local spells = env.M.BIND_SIGHT_SPELLS
    check(#spells >= 2, "BIND_SIGHT_SPELLS must provide a fallback chain")
    player.failAuras[spells[1]] = true
    player.selection = target

    check(env:run("rps camera") == false,
        "the command must be handled even when the first spell fails")
    check(#player.addAuraCalls == 1,
        "the fallback spell must be applied exactly once, got " .. #player.addAuraCalls)
    local applied = player.addAuraCalls[1].spellId
    check(applied == spells[2],
        "the second BIND_SIGHT_SPELLS entry must be used as fallback, got " .. tostring(applied))
    check(target.aura[spells[1]] == nil, "the failed spell must not leave an aura behind")
    env:assertAuraPermanent(target, applied, "fallback target")
    check(env.M.GetActive(player).spellId == applied,
        "the active entry must remember the fallback spell")
    check(#player.castCalls == 0, "the fallback path must not use CastSpell")
end

function cases.camera_all_spells_fail()
    local env = cameraWorld()
    local player, target = env.player, env.target
    for _, spellId in ipairs(env.M.BIND_SIGHT_SPELLS) do
        player.failAuras[spellId] = true
    end
    player.selection = target

    check(env:run("rps camera") == false,
        "the command must be consumed even when every bind sight spell fails")
    check(#player.addAuraCalls == 0, "a failed Unit:AddAura must not count as an applied aura")
    check(#player.castCalls == 0, "the module must not fall back to CastSpell")
    for _, spellId in ipairs(env.M.BIND_SIGHT_SPELLS) do
        check(target.aura[spellId] == nil, "no aura may be left behind after a total failure")
    end
    check(env.M.GetActive(player) == nil, "a total failure must not register an active camera")
    assertMessageContains(player, "Не удалось",
        "the player must be told that the bind sight could not be applied")
end

-- ===========================================================================
-- Eluna 12.1.5: GetGUIDLow() возвращает НОВЫЙ uint64 userdata на каждый вызов.
-- ===========================================================================
-- playerKey обязан приводить low к строке (tostring(low)), иначе
-- activeCameras/lastCommandAt в NNCameraInit и playerMode в NNActionCamInit
-- заводят новую запись на каждый вызов: GetActive/IsEnabled «теряют» игрока.
local function volatileGuidLow(unit)
    local text = tostring(unit.guid)
    function unit:GetGUIDLow()
        -- Симуляция uint64 userdata: каждый вызов — НОВЫЙ объект-обёртка с
        -- одним и тем же __tostring.
        return setmetatable({}, { __tostring = function() return text end })
    end
end

function cases.player_key_uses_tostring_low()
    local env = newServerEnv()
    env.map = newMap(env, 0)
    local player = newUnit(env, "Игрок", 42, env.map)
    local target = newUnit(env, "Цель", 43, env.map)
    env.player, env.target = player, target
    volatileGuidLow(player)
    volatileGuidLow(target)

    -- Настоящий ActionCam-модуль: его IsEnabled тоже завязан на playerKey.
    _G.NN_MOD_ACTIONCAM_BOOTSTRAPPED = nil
    local actionCam = assert(loadfile(ROOT .. "/NobleNextLua/Modules/Camera/NNActionCamInit.lua"))()
    check(type(actionCam.IsEnabled) == "function", "NNActionCamInit.IsEnabled is missing")
    check(actionCam.IsEnabled(player) == false, "ActionCam must start disabled")
    check(actionCam.OnCoreCommand(player, "rps actioncam on") == false,
        "`rps actioncam on` must be handled")
    check(actionCam.IsEnabled(player) == true,
        "IsEnabled must find the player through tostring(GetGUIDLow()) even when "
            .. "GetGUIDLow() returns a new userdata object on every call")

    loadCameraModule(env)
    env.M.ClearThrottle(player)

    -- Ключ — строка, одинаковая для двух разных обёрток одного GUID.
    local key = env.M.PlayerKey(player)
    check(type(key) == "string", "PlayerKey must return a string, got " .. type(key))
    check(key == tostring(player.guid), "PlayerKey must be tostring(GetGUIDLow())")
    check(env.M.PlayerKey(player) == key,
        "a second GetGUIDLow() call (new userdata) must produce the same key")

    check(env.M.IsActionCamEnabled(player) == true,
        "NNCameraInit.IsActionCamEnabled must resolve the real ActionCam API")

    -- GetActive обязан найти запись, созданную через тот же tostring(low).
    player.selection = target
    check(env:run("rps camera") == false, "the personal bind must be handled")
    check(#player.addAuraCalls == 1, "the bind must apply exactly one aura")
    local active = env.M.GetActive(player)
    check(type(active) == "table",
        "GetActive must find the camera entry via the stable string key")
    check(active.targetName == target:GetName(), "the active entry must keep the target name")

    -- Троттлинг (lastCommandAt) тоже должен пережить «новый объект» low.
    check(env:raw("rps camera") == false, "a throttled command is still consumed")
    check(#player.addAuraCalls == 1,
        "the throttle fence must use the stable string key across GetGUIDLow() calls")
    env.now = env.now + THROTTLE_MS + 1
    check(env:raw("rps camera off") == false, "`rps camera off` must be handled")
    check(env.M.GetActive(player) == nil, "`rps camera off` must clear the camera entry")

    -- Повторное включение/выключение ActionCam через настоящий модуль.
    env.now = env.now + THROTTLE_MS + 1
    check(actionCam.OnCoreCommand(player, "rps actioncam off") == false,
        "`rps actioncam off` must be handled")
    check(actionCam.IsEnabled(player) == false,
        "IsEnabled must see the disabled state via the same string key")
end

-- ===========================================================================
-- .rps group targetcam / .rps group selfcam
-- ===========================================================================
local GROUP_TRIGGER_ENTRY = 12999
local TEMPSUMMON_MANUAL_DESPAWN = 8

local function groupWorld(options)
    return installGroupHelpers(groupCameraWorld(options))
end

function cases.group_targetcam_on_npc()
    local env = groupWorld()
    local leader, target = env.player, env.target
    check(env.M.WORLD_TRIGGER_ENTRY == GROUP_TRIGGER_ENTRY,
        "M.WORLD_TRIGGER_ENTRY must be " .. GROUP_TRIGGER_ENTRY)
    check(env.M.TEMPSUMMON_MANUAL_DESPAWN == TEMPSUMMON_MANUAL_DESPAWN,
        "M.TEMPSUMMON_MANUAL_DESPAWN must be " .. TEMPSUMMON_MANUAL_DESPAWN)

    local onMap = env:groupMembersOnMap(target:GetMapId())
    check(#onMap == 3, "the fixture must have exactly 3 group members on the target map")

    leader.selection = target
    check(env:run("rps group targetcam") == false,
        "`rps group targetcam` with a selected NPC must be handled")

    env:assertGroupTargetCamera(target, "group targetcam on an NPC")
    for _, member in ipairs(onMap) do
        local aura = env:assertCameraOn(target, member, "group targetcam on an NPC")
        check(aura.spellId == env.M.BIND_SIGHT_SPELLS[1],
            "the first BIND_SIGHT_SPELLS spell must be tried first for " .. member:GetName())
        check(#member.castCalls == 0,
            "the group camera must use Unit:AddAura, not CastSpell (" .. member:GetName() .. ")")
        local active = env.M.GetActive(member)
        check(type(active) == "table",
            "every connected member must have an active camera entry (" .. member:GetName() .. ")")
        check(active.targetName == target:GetName(),
            "the active camera must follow the selected NPC (" .. member:GetName() .. ")")
        check(tostring(active.targetGuid) == tostring(target:GetGUID()),
            "the active camera must remember the NPC GUID (" .. member:GetName() .. ")")
    end
    env:assertNoCameraOn(target, env.otherMapMember, "a member on another map")

    check(#env.spawnCalls == 0, "targetcam must not spawn an anchor")
    check(#env.despawnCalls == 0, "targetcam must not despawn anything when no anchor exists")
    assertMessageContains(leader, "Камера подключена к",
        "the caller must be told that the group camera is connected")
    assertMessageContains(leader, target:GetName(), "the caller message must name the target")
    assertMessageContains(leader, "подключено: 3",
        "the caller message must report how many ActionCam members were connected")
    assertMessageContains(leader, "без ActionCam: 0",
        "the caller message must report the ActionCam filter count")
    -- ActionCam включён у всех трёх участников на карте: каждому шлётся
    -- SmoothFocus(true) (AIO "NNActionCam"/"SmoothFocus").
    for _, member in ipairs(onMap) do
        env:assertSmoothFocus(member, true, "group targetcam on an NPC")
    end
    env:assertNoSmoothFocus(env.otherMapMember, "a member on another map must not be touched")
    for _, member in ipairs(onMap) do
        if not sameUnitReference(member, leader) then
            assertMessageContains(member, "Камера подключена к",
                "every connected member must be told about the camera (" .. member:GetName() .. ")")
            assertMessageContains(member, ".rps camera off",
                "every connected member must learn the personal opt-out (" .. member:GetName() .. ")")
        end
    end
    check(#env.otherMapMember.messages == 0,
        "a member on another map must not receive the group camera message")
end

function cases.group_targetcam_on_player_skips_self()
    local env = groupWorld()
    local leader = env.player
    local watched = env.assistant

    -- Выбор в цель (игрок) — камеру получают все, кроме самой цели.
    leader.selection = watched
    check(env:run("rps group targetcam") == false,
        "`rps group targetcam` on a selected player must be handled")

    env:assertCameraOn(watched, leader, "targetcam on a player")
    env:assertCameraOn(watched, env.member, "targetcam on a player")
    env:assertNoCameraOn(watched, watched, "a player must never get a camera on self")
    check(env.M.GetActive(watched) == nil,
        "the target player must not get an active camera on self")
    env:assertNoCameraOn(watched, env.otherMapMember, "a member on another map")

    -- Повторно, но уже по имени: `rps group targetcam <Имя>`.
    leader.selection = nil
    check(env:run("rps group targetcam " .. watched:GetName()) == false,
        "`rps group targetcam <name>` must be handled")
    local auraCount = env:auraCount(watched)
    check(auraCount == 2,
        "after the by-name bind exactly two auras must remain on the player, got " .. auraCount)
    env:assertCameraOn(watched, leader, "targetcam by name")
    env:assertCameraOn(watched, env.member, "targetcam by name")
    env:assertNoCameraOn(watched, watched, "targetcam by name must still skip the target player")
    check(#leader.addAuraCalls == 2,
        "the leader must have applied the bind sight twice (selection + name), got "
            .. #leader.addAuraCalls)
    assertMessageContains(leader, "Камера подключена к",
        "the by-name bind must report success to the caller")
    check(#leader.castCalls == 0, "the by-name bind must not use CastSpell")
end

function cases.group_individual_camera_off_keeps_others()
    local env = groupWorld()
    local leader, target, member = env.player, env.target, env.member

    leader.selection = target
    check(env:run("rps group targetcam") == false, "the group bind must be handled")
    check(env:auraCount(target) == 3, "three group members must watch the NPC")

    local spellId = env.M.BIND_SIGHT_SPELLS[1]
    check(env.M.GetActive(member) ~= nil, "the member must have an active group camera")

    -- Личный `.rps camera off` одного участника — только его аура.
    check(env:run("rps camera off", member) == false,
        "an individual `rps camera off` must be handled for a group member")
    check(env.M.GetActive(member) == nil, "the member's own camera must be cleared")
    env:assertNoCameraOn(target, member, "individual camera off")
    check(env:auraCount(target) == 2,
        "the other members' auras must survive an individual opt-out, got "
            .. env:auraCount(target))
    env:assertCameraOn(target, leader, "after an individual opt-out")
    env:assertCameraOn(target, env.assistant, "after an individual opt-out")
    check(target:HasAura(spellId) == true,
        "the shared NPC must still carry bind sight for the remaining watchers")
    check(target:GetAura(spellId, leader) ~= nil,
        "the leader's aura must still be resolvable through GetAura(spellId, caster)")
    check(target:GetAura(spellId, member) == nil,
        "the member's aura must be gone from GetAura(spellId, caster)")

    local perCasterRemoval = 0
    for _, call in ipairs(env.auraCalls) do
        if call.method == "Remove" and sameUnitReference(call.caster, member) then
            perCasterRemoval = perCasterRemoval + 1
        end
    end
    check(perCasterRemoval == 1,
        "the individual opt-out must call aura:Remove() exactly once, got " .. perCasterRemoval)
    check(target.bindSightRemovals == nil,
        "the individual opt-out must never fall back to RemoveBindSightAuras (it would wipe "
            .. "every watcher)")
    check(#member.castCalls == 0, "an individual opt-out must not cast anything")
    -- Личный выход из камеры возвращает клиенту плавность: было
    -- SmoothFocus(true) при подключении, стало SmoothFocus(false).
    env:assertSmoothFocus(member, false, "individual camera off", 2)
    env:assertSmoothFocus(leader, true, "other watchers keep smooth focus on")
    env:assertSmoothFocus(env.assistant, true, "other watchers keep smooth focus on")
end

function cases.group_targetcam_off_detaches_everyone()
    local env = groupWorld()
    local leader, target = env.player, env.target

    leader.selection = target
    check(env:run("rps group targetcam") == false, "the group bind must be handled")
    check(env:auraCount(target) == 3, "three members must be connected")

    check(env:run("rps group targetcam off") == false,
        "`rps group targetcam off` must be handled")
    check(env:auraCount(target) == 0,
        "`rps group targetcam off` must remove every bind sight aura from the target")
    check(#target.auraEntries == 0, "the target must keep no per-caster aura entries")
    for _, member in ipairs(env.group:GetMembers()) do
        check(env.M.GetActive(member) == nil,
            "`rps group targetcam off` must clear the camera of " .. member:GetName())
        if member:GetMapId() == target:GetMapId() and not sameUnitReference(member, target) then
            -- Было SmoothFocus(true) на подключении и SmoothFocus(false) на off.
            env:assertSmoothFocus(member, false, "targetcam off", 2)
        else
            env:assertNoSmoothFocus(member, "targetcam off must not touch unreachable members")
        end
    end
    assertMessageContains(leader, "Камера возвращена участникам группы",
        "the caller must be told that the group camera was released")
    check(#env.spawnCalls == 0, "targetcam off must not spawn anything")
    check(#env.despawnCalls == 0, "targetcam off must not despawn anything")
end

function cases.group_selfcam_spawns_anchor_and_binds_group()
    local env = groupWorld()
    local leader = env.player

    check(env:run("rps group selfcam") == false, "`rps group selfcam` must be handled")
    check(#env.spawnCalls == 1, "selfcam must spawn exactly one anchor, got " .. #env.spawnCalls)

    local spawn = env.spawnCalls[1]
    check(spawn.entry == GROUP_TRIGGER_ENTRY,
        "selfcam must spawn WORLD_TRIGGER " .. GROUP_TRIGGER_ENTRY .. ", got " .. tostring(spawn.entry))
    check(spawn.owner == leader, "the caller must own the spawned anchor")
    assertNumberClose(spawn.x, leader:GetX(), "anchor X must equal the caller X")
    assertNumberClose(spawn.y, leader:GetY(), "anchor Y must equal the caller Y")
    assertNumberClose(spawn.z, leader:GetZ(), "anchor Z must equal the caller Z")
    assertNumberClose(spawn.o, leader:GetO(), "anchor O must equal the caller O")
    check(spawn.spawnType == TEMPSUMMON_MANUAL_DESPAWN,
        "the anchor must use TEMPSUMMON_MANUAL_DESPAWN (" .. TEMPSUMMON_MANUAL_DESPAWN
            .. "), got " .. tostring(spawn.spawnType))
    assertNumberClose(spawn.despawnTimer or 0, 0, "the anchor must have no despawn timer")

    local anchor = spawn.anchor
    check(anchor ~= nil, "SpawnCreature must return the anchor creature")
    check(anchor.entry == GROUP_TRIGGER_ENTRY, "the anchor must be the WORLD_TRIGGER")
    check(anchor.despawned == false, "a freshly spawned anchor must not be marked despawned")
    check(anchor:GetMapId() == leader:GetMapId(), "the anchor must live on the caller's map")

    local entry = env.M.GetGroupAnchor(env.group)
    check(type(entry) == "table", "GetGroupAnchor must expose the spawned anchor")
    check(entry.unit == anchor, "GetGroupAnchor must return the spawned creature")
    check(tostring(entry.guid) == tostring(anchor:GetGUID()),
        "the cached anchor GUID must match the spawned creature")
    check(entry.mapId == anchor:GetMapId(), "the cached anchor map id must match")

    local onMap = env:groupMembersOnMap(anchor:GetMapId())
    check(#onMap == 3, "three group members must be on the anchor map")
    for _, member in ipairs(onMap) do
        env:assertCameraOn(anchor, member, "group selfcam")
        check(#member.castCalls == 0,
            "selfcam must use Unit:AddAura, not CastSpell (" .. member:GetName() .. ")")
        assertMessageContains(member, "Камера подключена к точке",
            "every connected member must be told about the point camera ("
                .. member:GetName() .. ")")
    end
    env:assertNoCameraOn(anchor, env.otherMapMember, "selfcam for a member on another map")
    assertMessageContains(leader, "Камера подключена к точке",
        "the caller must be told that the point camera is connected")
    assertMessageContains(leader, "подключено: 3",
        "the caller message must report the number of ActionCam members connected")
    assertMessageContains(leader, "без ActionCam: 0",
        "the caller message must report the ActionCam filter count")
    for _, member in ipairs(onMap) do
        env:assertSmoothFocus(member, true, "group selfcam")
    end
    env:assertNoSmoothFocus(env.otherMapMember, "a member on another map must not be touched")
    check(#env.otherMapMember.messages == 0,
        "a member on another map must not receive the point camera message")
end

function cases.group_selfcam_off_and_rebind_despawn_anchor()
    local env = groupWorld()
    local leader = env.player

    -- Алиас `here` тоже спавнит (и якорь в точке вызывающего).
    check(env:run("rps group selfcam here") == false, "`selfcam here` must be handled")
    local first = env:lastAnchor()
    check(first ~= nil and first.despawned == false, "the first anchor must be alive")
    check(#env.spawnCalls == 1, "the first selfcam must spawn one anchor")

    -- Повторный selfcam (алиас `on`) обязан деспавнить прошлый якорь.
    check(env:run("rps group selfcam on") == false, "`selfcam on` must be handled")
    check(#env.spawnCalls == 2, "a repeated selfcam must spawn a new anchor")
    check(first.despawned == true, "a repeated selfcam must despawn the previous anchor")
    local second = env:lastAnchor()
    check(second ~= first, "the repeated selfcam must create a distinct anchor")
    check(second.despawned == false, "the new anchor must be alive")
    check(env.M.GetGroupAnchor(env.group).unit == second,
        "GetGroupAnchor must point at the newest anchor")
    for _, member in ipairs(env:groupMembersOnMap(second:GetMapId())) do
        env:assertNoCameraOn(first, member, "previous selfcam anchor")
        env:assertCameraOn(second, member, "rebound selfcam anchor")
    end

    -- `selfcam off` снимает камеры и деспавнит якорь.
    check(env:run("rps group selfcam off") == false, "`selfcam off` must be handled")
    check(second.despawned == true, "`selfcam off` must despawn the anchor")
    check(env.M.GetGroupAnchor(env.group) == nil,
        "`selfcam off` must forget the group anchor")
    for _, member in ipairs(env.group:GetMembers()) do
        check(env.M.GetActive(member) == nil,
            "`selfcam off` must clear the camera of " .. member:GetName())
    end
    check(#env.despawnCalls == 2,
        "both anchors must be despawned (first on rebind, second on off), got "
            .. #env.despawnCalls)
    assertMessageContains(leader, "Камера возвращена участникам группы",
        "the caller must be told that the point camera was released")
end

function cases.group_targetcam_after_selfcam_despawns_anchor()
    local env = groupWorld()
    local leader, target = env.player, env.target

    check(env:run("rps group selfcam") == false, "the point camera must be handled")
    local anchor = env:lastAnchor()
    check(anchor ~= nil and anchor.despawned == false, "the selfcam anchor must be alive")

    leader.selection = target
    check(env:run("rps group targetcam") == false,
        "switching to targetcam must be handled")
    check(anchor.despawned == true,
        "switching from selfcam to targetcam must despawn the point anchor")
    check(env.M.GetGroupAnchor(env.group) == nil,
        "the group anchor must be forgotten after switching to targetcam")
    env:assertGroupTargetCamera(target, "targetcam after selfcam")
    for _, member in ipairs(env:groupMembersOnMap(target:GetMapId())) do
        check(#member.castCalls == 0,
            "the switch must not use CastSpell (" .. member:GetName() .. ")")
    end
end

function cases.group_access_control()
    local env = groupWorld()
    local leader, target, member = env.player, env.target, env.member

    -- Обычный участник (не лидер, не ассистент, GMRank == 0) — отказ без изменений.
    member.selection = target
    check(env:run("rps group targetcam", member) == false,
        "an unauthorized member's command must still be consumed")
    check(#member.addAuraCalls == 0, "a refused member must not apply a bind sight aura")
    check(#target.auraEntries == 0, "a refused member must not touch the target")
    check(env.M.GetActive(member) == nil, "a refused member must not get a camera")
    assertMessageContains(member, "доступна лидеру",
        "a regular group member must be told about the leader/assistant/GM requirement")
    assertMessageContains(member, "помощнику рейда",
        "the refusal must mention the raid assistant")

    member.gmRank = 3
    check(env:run("rps group selfcam", member) == false,
        "an unauthorized member's selfcam must be consumed")
    check(#env.spawnCalls == 0, "GM rank alone must not grant the group override")
    assertMessageContains(member, "доступна лидеру", "the group role check still applies")

    -- Лидер подключает группу; отказ участнику не должен ничего сломать.
    leader.selection = target
    check(env:run("rps group targetcam") == false, "the leader's group bind must be handled")
    check(env:auraCount(target) == 3, "the leader must be allowed to bind the group")
    check(env:run("rps group targetcam off", member) == false,
        "an unauthorized off must still be consumed")
    check(env:auraCount(target) == 3,
        "an unauthorized off must not detach the group, got " .. env:auraCount(target))
    assertMessageContains(member, "доступна лидеру", "the unauthorized off must be refused")

    -- Вне группы — вежливый отказ.
    local outsider = env.outsider
    outsider.canOverrideGroupRole = true
    outsider.selection = target
    check(env:run("rps group targetcam", outsider) == false,
        "a player outside any group must still be consumed")
    check(#outsider.addAuraCalls == 0, "a solo player must not apply a bind sight aura")
    assertMessageContains(outsider, "не находитесь в группе",
        "a solo player must be told that a group is required")

    env.group.isRaid = false
    check(env:run("rps group selfcam", env.assistant) == false,
        "the command is handled after converting the raid to a party")
    check(#env.spawnCalls == 0, "a stale raid assistant flag cannot authorize a party member")
    env.group.isRaid = true

    -- Помощник рейда допускается.
    check(env:run("rps group selfcam", env.assistant) == false,
        "a raid assistant must be allowed to run group selfcam")
    check(#env.spawnCalls == 1, "the assistant's selfcam must spawn one anchor")
    check(env.M.GetGroupAnchor(env.group) ~= nil,
        "the assistant's selfcam must register the group anchor")
    assertMessageContains(env.assistant, "Камера подключена к точке",
        "the assistant must be told about the point camera")

    -- ГМ (в группе, но не лидер/ассистент) допускается по RBAC 3079.
    check(env:run("rps group selfcam", env.gm) == false,
        "a GM must be allowed to run group selfcam")
    check(#env.spawnCalls == 2, "the GM's selfcam must spawn one anchor")
    check(env.M.GetGroupAnchor(env.gmGroup) ~= nil,
        "the GM's own group must get an anchor")
    assertMessageContains(env.gm, "Камера подключена к точке",
        "the GM must be told about the point camera")
end

function cases.group_foreign_commands()
    local env = groupWorld()
    local leader = env.player
    leader.selection = env.target

    for _, command in ipairs({
        "rps group",
        "rps group other",
        "rps group camera",
        "rps group help",
        "rps group status",
        "rps group targetcamx",
        "rps group selfcamx",
        "rps group streamcamx",
        -- Пользователь переименовал ошибочный алиас steamcam -> streamcam
        -- и убрал rotatecam: обе команды не перехватываются модулем.
        "rps group steamcam",
        "rps group rotatecam",
        "rps group rotatecamx",
        "rps group stopcamx",
        "rps group statusx",
    }) do
        check(env:raw(command) == true, "`" .. command .. "` must fall through to other modules")
    end

    check(#leader.addAuraCalls == 0, "foreign group commands must not apply an aura")
    check(#env.spawnCalls == 0, "foreign group commands must not spawn an anchor")
    check(#env.aioCalls == 0, "foreign group commands must not send ActionCam traffic")
    check(#leader.messages == 0, "foreign group commands must not send chat messages")
    check(env.M.GetActive(leader) == nil, "foreign group commands must not create a camera")
end

function cases.group_help_and_status()
    local env = groupWorld()
    local leader = env.player

    check(env:run("rps group targetcam help") == false,
        "`rps group targetcam help` must be handled")
    local help = table.concat(leader.messages, "\n")
    check(help:find("Команды групповой камеры", 1, true) ~= nil,
        "help must introduce the group camera commands")
    check(help:find(".rps group targetcam", 1, true) ~= nil,
        "help must document group targetcam")
    check(help:find(".rps group selfcam", 1, true) ~= nil,
        "help must document group selfcam")
    check(help:find(".rps group streamcam", 1, true) ~= nil,
        "help must document group streamcam")
    check(help:find("streamcam", 1, true) ~= nil,
        "help must document the streamcam command")
    check(help:find(".rps group stopcam", 1, true) ~= nil,
        "help must document group stopcam")

    local beforeStatus = #leader.messages
    check(env:run("rps group selfcam status") == false,
        "`rps group selfcam status` must be handled")
    local idleStatus = table.concat(leader.messages, "\n", beforeStatus + 1)
    check(idleStatus:find("Ни один участник", 1, true) ~= nil,
        "status without watchers must report that nobody is connected")

    leader.selection = env.target
    check(env:run("rps group targetcam") == false, "the group bind must be handled")
    local beforeActive = #leader.messages
    check(env:run("rps group targetcam status") == false,
        "`rps group targetcam status` must be handled")
    local activeStatus = table.concat(leader.messages, "\n", beforeActive + 1)
    check(activeStatus:find("Участников подключено", 1, true) ~= nil,
        "status must report the number of connected members")
    check(activeStatus:find(env.target:GetName(), 1, true) ~= nil,
        "status must name the watched target")
end

-- ===========================================================================
-- ActionCam-фильтр групповых камер / streamcam / streamcam / stopcam
-- ===========================================================================
-- Групповые камеры (targetcam, selfcam, streamcam/streamcam) подключают ТОЛЬКО
-- участников с включённым ActionCam (NobleNext.ActionCam.IsEnabled(member)),
-- а подключённым шлют AIO "NNActionCam"/"SmoothFocus" = true. Отвязка
-- (off/stopcam) шлёт SmoothFocus(false) тем, у кого была активная камера.

function cases.group_targetcam_actioncam_filter()
    local env = installGroupHelpers(groupCameraWorld({ noActionCam = true }))
    local leader, target = env.player, env.target
    local filtered = env.noActionCam
    check(filtered ~= nil, "the filter fixture must add a member without ActionCam")
    check(env.actionCamApi.IsEnabled(leader) == true,
        "the fixture must enable ActionCam for the leader")
    check(env.actionCamApi.IsEnabled(filtered) == false,
        "the member without ActionCam must be disabled in the mock")
    check(env.M.IsActionCamEnabled(leader) == true,
        "NNCameraInit.IsActionCamEnabled must resolve the ActionCam API")
    check(env.M.IsActionCamEnabled(filtered) == false,
        "NNCameraInit.IsActionCamEnabled must be false for a disabled member")
    check(env.M.IsActionCamEnabled(nil) == false, "IsActionCamEnabled(nil) must be false")
    check(#env:groupMembersOnMap(target:GetMapId()) == 4,
        "the filter fixture must expose 4 group members on the target map")

    leader.selection = target
    check(env:run("rps group targetcam") == false,
        "`rps group targetcam` with a filtered member must be handled")

    env:assertCameraOn(target, leader, "targetcam ActionCam filter")
    env:assertCameraOn(target, env.assistant, "targetcam ActionCam filter")
    env:assertCameraOn(target, env.member, "targetcam ActionCam filter")
    env:assertActionCamFiltered(filtered, target,
        "targetcam must skip a member whose ActionCam is off")
    env:assertNoCameraOn(target, env.otherMapMember, "a member on another map")
    check(env:auraCount(target) == 3,
        "only the 3 ActionCam members may watch the target, got " .. env:auraCount(target))

    assertMessageContains(leader, "подключено: 3",
        "the caller must be told how many ActionCam members were connected")
    assertMessageContains(leader, "без ActionCam: 1",
        "the caller must be told how many members were skipped by the filter")
    for _, member in ipairs({ leader, env.assistant, env.member }) do
        env:assertSmoothFocus(member, true, "targetcam ActionCam filter")
    end
    env:assertNoSmoothFocus(filtered, "a filtered member must not receive SmoothFocus")
    check(env.M.GetActive(filtered) == nil, "a filtered member must not get an active camera")
end

function cases.group_selfcam_actioncam_filter()
    local env = installGroupHelpers(groupCameraWorld({ noActionCam = true }))
    local leader = env.player
    local filtered = env.noActionCam

    check(env:run("rps group selfcam") == false,
        "`rps group selfcam` with a filtered member must be handled")
    check(#env.spawnCalls == 1, "selfcam must still spawn one anchor")
    local anchor = env:lastAnchor()
    check(anchor ~= nil and anchor.despawned == false, "the anchor must be alive")
    check(env.M.GetGroupAnchor(env.group).unit == anchor,
        "selfcam must register the spawned anchor")

    for _, member in ipairs(env:groupMembersOnMap(anchor:GetMapId())) do
        if not sameUnitReference(member, filtered) then
            env:assertCameraOn(anchor, member, "selfcam ActionCam filter")
        end
    end
    env:assertActionCamFiltered(filtered, anchor,
        "selfcam must skip a member whose ActionCam is off")
    assertMessageContains(leader, "подключено: 3",
        "the caller must be told how many ActionCam members were connected")
    assertMessageContains(leader, "без ActionCam: 1",
        "the caller must be told how many members were skipped by the filter")
    for _, member in ipairs({ leader, env.assistant, env.member }) do
        env:assertSmoothFocus(member, true, "selfcam ActionCam filter")
    end
    env:assertNoSmoothFocus(filtered, "a filtered member must not receive SmoothFocus")
end

function cases.group_actioncam_all_disabled()
    local env = groupWorld()
    local leader, target = env.player, env.target
    env:disableGroupActionCam()
    for _, member in ipairs(env.group:GetMembers()) do
        check(env.M.IsActionCamEnabled(member) == false,
            "the fixture must have ActionCam disabled for " .. member:GetName())
    end

    leader.selection = target
    check(env:run("rps group targetcam") == false,
        "targetcam with a fully disabled ActionCam must still be handled")
    check(env:auraCount(target) == 0,
        "nobody may watch the target when ActionCam is off for everyone, got "
            .. env:auraCount(target))
    for _, member in ipairs(env.group:GetMembers()) do
        check(env.M.GetActive(member) == nil,
            "no member may get an active camera (" .. member:GetName() .. ")")
        env:assertNoSmoothFocus(member, "no SmoothFocus may be sent when nobody is connected")
    end
    assertMessageContains(leader, "Нет участников с включённой ActionCam",
        "the caller must be told that nobody has ActionCam enabled")
    assertMessageContains(leader, "пропущено: 3",
        "the message must report the 3 skipped members on the target map")

    -- selfcam: якорь всё равно создаётся, но подключать некого.
    local before = #leader.messages
    check(env:run("rps group selfcam") == false,
        "selfcam with a fully disabled ActionCam must still be handled")
    check(#env.spawnCalls == 1, "selfcam must still spawn the anchor")
    local anchor = env:lastAnchor()
    check(anchor ~= nil and anchor.despawned == false,
        "selfcam must keep the spawned anchor (auto-despawn only on off/logout)")
    check(env.M.GetGroupAnchor(env.group).unit == anchor,
        "selfcam must still register the anchor")
    for _, member in ipairs(env:groupMembersOnMap(anchor:GetMapId())) do
        env:assertNoCameraOn(anchor, member, "selfcam with ActionCam disabled for everyone")
        check(env.M.GetActive(member) == nil,
            "nobody may get an active camera (" .. member:GetName() .. ")")
        env:assertNoSmoothFocus(member, "selfcam must not send SmoothFocus to skipped members")
    end
    assertMessageContains({ messages = { table.concat(leader.messages, "\n", before + 1) } },
        "Нет участников с включённой ActionCam",
        "selfcam must report that nobody has ActionCam enabled")
    assertMessageContains({ messages = { table.concat(leader.messages, "\n", before + 1) } },
        "пропущено: 3",
        "selfcam must report the skipped members")
end

function cases.group_streamcam_requires_active_camera()
    local env = groupWorld()
    local leader = env.player

    check(env:run("rps group streamcam") == false,
        "`rps group streamcam` without an active .rps camera must be consumed")
    check(#leader.addAuraCalls == 0, "a refused streamcam must not apply any aura")
    check(#env.aioCalls == 0, "a refused streamcam must not send ActionCam traffic")
    check(#env.spawnCalls == 0, "streamcam must never spawn an anchor")
    check(env.M.GetActive(leader) == nil, "a refused streamcam must not create a camera")
    assertMessageContains(leader, "Сначала подключитесь к цели через .rps camera",
        "the caller must be told how to activate streamcam")

    -- Алиас streamcam обязан вести себя точно так же.
    local before = #leader.messages
    check(env:run("rps group streamcam") == false,
        "`rps group streamcam` without an active .rps camera must be consumed")
    check(#env.aioCalls == 0, "the streamcam alias must not send ActionCam traffic")
    assertMessageContains({ messages = { table.concat(leader.messages, "\n", before + 1) } },
        "Сначала подключитесь к цели через .rps camera",
        "the streamcam alias must report the same error")
end

function cases.group_streamcam_broadcasts_active_camera()
    local env = groupWorld()
    local leader, target = env.player, env.target

    -- 1) Личная камера на НИП: цель для streamcam берётся именно отсюда.
    leader.selection = target
    check(env:run("rps camera") == false, "the personal bind must be handled")
    check(#leader.addAuraCalls == 1, "the personal bind must apply one aura")
    check(env:auraCount(target) == 1, "only the caller watches the target before streamcam")
    local smoothBefore = #env.aioCalls
    check(env:run("rps group streamcam") == false, "`rps group streamcam` must be handled")

    -- 2) Сам вызывающий уже смотрит: повторной ауры и повторного .rps camera нет.
    check(#leader.addAuraCalls == 1,
        "streamcam must not re-attach the caller (the personal aura is already there)")
    env:assertCameraOn(target, leader, "streamcam keeps the caller's personal bind")
    env:assertNoCameraOn(target, env.otherMapMember, "streamcam skips other-map members")
    env:assertCameraOn(target, env.assistant, "streamcam connects ActionCam members")
    env:assertCameraOn(target, env.member, "streamcam connects ActionCam members")
    check(env:auraCount(target) == 3,
        "the target must carry 3 auras (caller + 2 members), got " .. env:auraCount(target))
    check(env.M.GetActive(env.assistant).targetName == target:GetName(),
        "the connected member's camera must follow the streamed target")
    check(env.M.GetActive(env.member).targetName == target:GetName(),
        "the connected member's camera must follow the streamed target")

    -- 3) SmoothFocus(true): вызывающему без повторной ауры и подключённым.
    check(#env.aioCalls == smoothBefore + 3,
        "streamcam must send exactly 3 SmoothFocus calls, got " .. (#env.aioCalls - smoothBefore))
    env:assertSmoothFocus(leader, true, "streamcam caller")
    env:assertSmoothFocus(env.assistant, true, "streamcam")
    env:assertSmoothFocus(env.member, true, "streamcam")
    env:assertNoSmoothFocus(env.otherMapMember, "streamcam must not touch other-map members")

    -- 4) Сообщения: длинная форма вызывающему, подключённым — обычное уведомление.
    assertMessageContains(leader, "подключено: 3",
        "the caller must be told how many ActionCam members are connected")
    assertMessageContains(leader, "без ActionCam: 0",
        "the caller must be told the ActionCam filter count")
    assertMessageContains(leader, target:GetName(), "the message must name the streamed target")
    assertMessageContains(env.assistant, "Камера подключена к",
        "every connected member must be told about the camera")
    assertMessageContains(env.assistant, ".rps camera off",
        "every connected member must learn the personal opt-out")
    check(#env.otherMapMember.messages == 0,
        "an other-map member must not receive the streamcam message")
    check(#env.spawnCalls == 0, "streamcam must not spawn a selfcam anchor")
end

function cases.group_streamcam_alias_and_filter()
    local env = installGroupHelpers(groupCameraWorld({ noActionCam = true }))
    local leader, target = env.player, env.target
    local filtered = env.noActionCam

    leader.selection = target
    check(env:run("rps camera") == false, "the personal bind must be handled")
    local before = #leader.messages
    check(env:run("rps group streamcam") == false,
        "`rps group streamcam` (alias) must be handled")

    env:assertCameraOn(target, leader, "streamcam alias keeps the personal bind")
    env:assertCameraOn(target, env.assistant, "streamcam alias")
    env:assertCameraOn(target, env.member, "streamcam alias")
    env:assertActionCamFiltered(filtered, target,
        "the streamcam alias must apply the ActionCam filter")
    check(#leader.addAuraCalls == 1,
        "the streamcam alias must not re-attach the caller")
    assertMessageContains({ messages = { table.concat(leader.messages, "\n", before + 1) } },
        "подключено: 3", "the alias must report the connected ActionCam members")
    assertMessageContains({ messages = { table.concat(leader.messages, "\n", before + 1) } },
        "без ActionCam: 1", "the alias must report the filtered member")
    env:assertSmoothFocus(leader, true, "streamcam alias")
    env:assertSmoothFocus(env.assistant, true, "streamcam alias")
    env:assertSmoothFocus(env.member, true, "streamcam alias")

    -- Неизвестный параметр — ошибка без изменений.
    local messages = #leader.messages
    local aio = #env.aioCalls
    check(env:run("rps group streamcam nonsense") == false,
        "an unknown streamcam parameter must be consumed")
    assertMessageContains({ messages = { table.concat(leader.messages, "\n", messages + 1) } },
        "Неизвестный параметр", "an unknown streamcam parameter must explain the rejection")
    check(#env.aioCalls == aio, "an unknown streamcam parameter must not send ActionCam traffic")
end

function cases.group_streamcam_skips_target_player()
    local env = groupWorld()
    local leader = env.player
    local watched = env.assistant

    leader.selection = watched
    check(env:run("rps camera") == false, "the personal bind must be handled")
    check(env:auraCount(watched) == 1, "only the caller's personal aura exists")
    check(env:run("rps group streamcam") == false, "streamcam on a player must be handled")

    -- Цель не смотрит сама на себя и вообще не получает ActionCam-трафик.
    env:assertNoCameraOn(watched, watched, "streamcam must never bind the target to itself")
    check(env.M.GetActive(watched) == nil, "the watched player must not get a self camera")
    env:assertNoSmoothFocus(watched, "the watched player must not receive SmoothFocus")
    -- Вызывающий сохраняет личную ауру (без повторного вешания).
    env:assertCameraOn(watched, leader, "streamcam keeps the caller's personal bind")
    check(#leader.addAuraCalls == 1, "streamcam must not re-attach the caller")
    -- Остальные ActionCam-участники подключаются.
    env:assertCameraOn(watched, env.member, "streamcam connects the other ActionCam members")
    env:assertNoCameraOn(watched, env.otherMapMember, "streamcam skips other-map members")
    check(env:auraCount(watched) == 2,
        "the watched player must carry 2 auras (caller + member), got "
            .. env:auraCount(watched))
    assertMessageContains(leader, "подключено: 2",
        "the caller must be told that 2 ActionCam members watch the player")
    assertMessageContains(leader, "без ActionCam: 0",
        "the excluded target must not count as an ActionCam skip")
    env:assertSmoothFocus(leader, true, "streamcam on a player")
    env:assertSmoothFocus(env.member, true, "streamcam on a player")
end

function cases.group_stopcam_stops_everything()
    local env = groupWorld()
    local leader = env.player

    check(env:run("rps group selfcam") == false, "the point camera must be handled")
    local anchor = env:lastAnchor()
    check(anchor ~= nil and anchor.despawned == false, "the selfcam anchor must be alive")
    check(#env.spawnCalls == 1, "selfcam must spawn one anchor")
    check(env:auraCount(anchor) == 3, "three ActionCam members must be connected")
    for _, member in ipairs(env:groupMembersOnMap(anchor:GetMapId())) do
        env:assertSmoothFocus(member, true, "selfcam before stopcam")
    end

    -- Остановка не должна проверять ActionCam: участник успел выключить свой
    -- ActionCam, но камеру всё равно надо снять.
    env.member.actionCamEnabled = false

    check(env:run("rps group stopcam") == false, "`rps group stopcam` must be handled")
    check(anchor.despawned == true, "stopcam must despawn the selfcam anchor")
    check(env.M.GetGroupAnchor(env.group) == nil, "stopcam must forget the group anchor")
    check(#env.despawnCalls == 1, "stopcam must despawn exactly the selfcam anchor")
    for _, member in ipairs(env.group:GetMembers()) do
        check(env.M.GetActive(member) == nil,
            "stopcam must clear the camera of " .. member:GetName())
        if member:GetMapId() == anchor:GetMapId() then
            -- Было SmoothFocus(true) на подключении, теперь SmoothFocus(false).
            env:assertSmoothFocus(member, false, "stopcam", 2)
        else
            env:assertNoSmoothFocus(member, "stopcam must not touch other-map members")
        end
    end
    assertMessageContains(leader, "Показ камеры остановлен",
        "the caller must be told that the show stopped")
    assertMessageContains(leader, "Камера возвращена участникам группы",
        "the caller must be told that the group got its camera back")
    assertMessageContains(leader, "(3)",
        "the message must report the 3 detached members")

    -- Аргументы stopcam игнорируются: повторная остановка не падает и не шлёт
    -- SmoothFocus (камер уже нет).
    local aio = #env.aioCalls
    check(env:run("rps group stopcam now") == false,
        "stopcam arguments must be ignored, not rejected")
    check(#env.aioCalls == aio, "a repeated stopcam must not send ActionCam traffic")
end

function cases.group_stopcam_access_control()
    local env = groupWorld()
    local leader, target, member = env.player, env.target, env.member

    leader.selection = target
    check(env:run("rps group targetcam") == false, "the group bind must be handled")
    check(env:auraCount(target) == 3, "three ActionCam members must be connected")
    local aio = #env.aioCalls
    check(aio == 3, "targetcam must send 3 SmoothFocus(true) calls, got " .. aio)

    -- Обычный участник: отказ, ничего не отвязывается и не отправляется.
    check(env:run("rps group stopcam", member) == false,
        "an unauthorized stopcam must be consumed")
    assertMessageContains(member, "доступна лидеру",
        "a regular member must be refused for stopcam")
    assertMessageContains(member, "помощнику рейда",
        "the stopcam refusal must mention the raid assistant")
    check(env:auraCount(target) == 3, "an unauthorized stopcam must not detach the group")
    check(#env.aioCalls == aio, "an unauthorized stopcam must not send ActionCam traffic")

    -- Игрок вне группы: вежливый отказ.
    check(env:run("rps group stopcam", env.outsider) == false,
        "a solo player's stopcam must be consumed")
    assertMessageContains(env.outsider, "не находитесь в группе",
        "a solo player must be told that a group is required")

    -- Помощник рейда допускается и отвязывает всех.
    check(env:run("rps group stopcam", env.assistant) == false,
        "a raid assistant must be allowed to stop the group camera")
    check(env:auraCount(target) == 0,
        "the assistant's stopcam must detach every member, got " .. env:auraCount(target))
    for _, watcher in ipairs(env.group:GetMembers()) do
        check(env.M.GetActive(watcher) == nil,
            "the assistant's stopcam must clear " .. watcher:GetName())
    end
    assertMessageContains(env.assistant, "Показ камеры остановлен",
        "the assistant must be told that the show stopped")

    -- ГМ (в группе, но не лидер/ассистент) допускается по RBAC 3079.
    check(env:run("rps group stopcam", env.gm) == false,
        "a GM must be allowed to stop their own group camera")
    assertMessageContains(env.gm, "Показ камеры остановлен",
        "the GM must be told that the show stopped")
end

-- ===========================================================================
-- .rps group rotatecam — поворот взгляда группы БЕЗ переноса камеры
-- ===========================================================================
-- rotatecam только поворачивает персонажей (SetFacingToObject) и просит клиент
-- плавно довернуть обзор (AIO "NNActionCam"/"RotateSmooth", 2.5 с). Он НЕ
-- вешает bind sight, НЕ вызывает CastSpell и НЕ пишет в activeCameras.
local ROTATE_SMOOTH_SECONDS = 2.5

function cases.group_rotatecam_on_npc()
    local env = groupWorld()
    local leader, target = env.player, env.target
    check(env.M.ROTATE_SMOOTH_SECONDS == ROTATE_SMOOTH_SECONDS,
        "M.ROTATE_SMOOTH_SECONDS must be " .. ROTATE_SMOOTH_SECONDS)

    local onMap = env:groupMembersOnMap(target:GetMapId())
    check(#onMap == 3, "the fixture must have exactly 3 group members on the target map")

    leader.selection = target
    check(env:run("rps group rotatecam") == false,
        "`rps group rotatecam` with a selected NPC must be handled")

    for _, member in ipairs(onMap) do
        env:assertRotateSmooth(member, ROTATE_SMOOTH_SECONDS, "rotatecam on an NPC")
        env:assertFacingToObject(member, target, "rotatecam on an NPC")
        assertMessageContains(member, "Взгляд направлен на: " .. target:GetName(),
            "every turned member must be told where the group looks ("
                .. member:GetName() .. ")")
    end
    env:assertNoRotateSmooth(env.otherMapMember, "a member on another map")
    env:assertNoFacing(env.otherMapMember, "a member on another map")
    check(#env.otherMapMember.messages == 0,
        "a member on another map must not receive a rotatecam message")
    -- Главное: камера НЕ переносится — ни AddAura, ни activeCameras.
    env:assertNoCameraTransfer("rotatecam on an NPC")

    check(#env.spawnCalls == 0, "rotatecam must not spawn an anchor")
    check(#env.facingCalls == 3,
        "rotatecam must turn exactly the 3 ActionCam members, got " .. #env.facingCalls)
    assertMessageContains(leader,
        "Камера группы направлена на «" .. target:GetName() .. "»",
        "the caller must be told where the group camera points")
    assertMessageContains(leader, "повернуто: 3", "the caller must see the turned count")
    assertMessageContains(leader, "без ActionCam: 0", "the caller must see the filter count")
end

function cases.group_rotatecam_on_player_skips_target()
    local env = groupWorld()
    local leader = env.player
    local watched = env.assistant

    leader.selection = watched
    check(env:run("rps group rotatecam") == false,
        "`rps group rotatecam` on a selected player must be handled")

    env:assertFacingToObject(leader, watched, "rotatecam on a player")
    env:assertFacingToObject(env.member, watched, "rotatecam on a player")
    env:assertNoFacing(watched, "a player must never be turned towards self")
    env:assertNoRotateSmooth(watched, "a player must never be turned towards self")
    check(#watched.messages == 0,
        "the target player must not receive the short rotatecam notice")
    env:assertNoCameraTransfer("rotatecam on a player")
    assertMessageContains(leader, "повернуто: 2",
        "the target player must not count as a turned member")
    assertMessageContains(leader, "без ActionCam: 0",
        "the excluded target must not count as an ActionCam skip")
end

function cases.group_rotatecam_named_player_and_self()
    local env = groupWorld()
    local leader = env.player
    local named = env.member

    -- По имени: цель — участник группы; он сам на себя не поворачивается.
    leader.selection = nil
    check(env:run("rps group rotatecam " .. named:GetName()) == false,
        "`rps group rotatecam <name>` must be handled")
    check(#env.facingCalls == 2,
        "rotatecam by name must turn the 2 other members, got " .. #env.facingCalls)
    env:assertFacingToObject(leader, named, "rotatecam by name")
    env:assertFacingToObject(env.assistant, named, "rotatecam by name")
    env:assertNoFacing(named, "rotatecam by name must skip the target player")
    assertMessageContains(leader, "повернуто: 2",
        "the named target must not count as a turned member")

    -- self: цель — вызывающий, поворачиваются все остальные.
    local before = #env.facingCalls
    check(env:run("rps group rotatecam self") == false,
        "`rps group rotatecam self` must be handled")
    check(#env.facingCalls == before + 2,
        "rotatecam self must turn the other 2 members, got " .. (#env.facingCalls - before))
    env:assertLastFacing(env.assistant, leader, "rotatecam self")
    env:assertLastFacing(named, leader, "rotatecam self")
    assertMessageContains(leader, "Камера группы направлена на «" .. leader:GetName() .. "»",
        "rotatecam self must name the caller as the target")

    -- here — алиас self.
    before = #env.facingCalls
    check(env:run("rps group rotatecam here") == false,
        "`rps group rotatecam here` must be handled")
    check(#env.facingCalls == before + 2, "the `here` alias must behave like `self`")
    env:assertNoCameraTransfer("rotatecam self/here")
end

function cases.group_rotatecam_actioncam_filter()
    local env = installGroupHelpers(groupCameraWorld({ noActionCam = true }))
    local leader, target = env.player, env.target
    local filtered = env.noActionCam

    leader.selection = target
    check(env:run("rps group rotatecam") == false,
        "`rps group rotatecam` with a filtered member must be handled")

    check(#env.facingCalls == 3,
        "only the 3 ActionCam members may be turned, got " .. #env.facingCalls)
    env:assertNoFacing(filtered, "rotatecam ActionCam filter")
    env:assertNoRotateSmooth(filtered, "rotatecam ActionCam filter")
    check(#filtered.messages == 0,
        "a filtered member must not receive the rotatecam notice")
    check(#filtered.castCalls == 0, "a filtered member must not cast")
    env:assertNoCameraTransfer("rotatecam ActionCam filter")
    assertMessageContains(leader, "повернуто: 3", "the turned ActionCam members are counted")
    assertMessageContains(leader, "без ActionCam: 1", "the filtered member is counted")
end

function cases.group_rotatecam_all_actioncam_off()
    local env = groupWorld()
    local leader, target = env.player, env.target
    env:disableGroupActionCam()

    leader.selection = target
    check(env:run("rps group rotatecam") == false,
        "rotatecam with a fully disabled ActionCam must still be handled")
    check(#env.facingCalls == 0,
        "nobody may be turned when ActionCam is off for everyone")
    check(#env.aioCalls == 0,
        "no RotateSmooth may be sent when ActionCam is off for everyone")
    env:assertNoCameraTransfer("rotatecam with ActionCam disabled")

    assertMessageContains(leader, "повернуто: 0", "the caller must see zero turned members")
    assertMessageContains(leader, "без ActionCam: 3", "the caller must see the skipped count")
    assertMessageContains(leader, "Нет участников с включённой ActionCam",
        "the caller must be told that nobody has ActionCam enabled")
    assertMessageContains(leader, ".rps actioncam on",
        "the caller must learn how to enable ActionCam")
end

function cases.group_rotatecam_access_and_errors()
    local env = groupWorld()
    local leader, target, member = env.player, env.target, env.member

    -- Обычный участник (не лидер, не ассистент, GMRank == 0) — отказ.
    member.selection = target
    check(env:run("rps group rotatecam", member) == false,
        "an unauthorized member's rotatecam must still be consumed")
    assertMessageContains(member, "доступна лидеру",
        "a regular member must be refused for rotatecam")
    assertMessageContains(member, "помощнику рейда",
        "the rotatecam refusal must mention the raid assistant")
    check(#env.facingCalls == 0, "a refused member must not turn anyone")
    check(#env.aioCalls == 0, "a refused member must not send ActionCam traffic")

    -- Игрок вне группы — вежливый отказ.
    env.outsider.selection = target
    check(env:run("rps group rotatecam", env.outsider) == false,
        "a solo player's rotatecam must be consumed")
    assertMessageContains(env.outsider, "не находитесь в группе",
        "a solo player must be told that a group is required")
    check(#env.facingCalls == 0, "a solo player must not turn anyone")

    -- Помощник рейда допускается.
    env.assistant.selection = target
    check(env:run("rps group rotatecam", env.assistant) == false,
        "a raid assistant must be allowed to run rotatecam")
    check(#env.facingCalls == 3,
        "the assistant's rotatecam must turn the 3 members, got " .. #env.facingCalls)

    -- ГМ (в своей группе, не лидер/ассистент) допускается по RBAC 3079.
    env.gm.selection = target
    check(env:run("rps group rotatecam", env.gm) == false,
        "a GM must be allowed to run rotatecam")
    check(#env.facingCalls == 5,
        "the GM's rotatecam must turn both members of the GM group, got "
            .. #env.facingCalls)
    assertMessageContains(env.gm, "Камера группы направлена на «" .. target:GetName() .. "»",
        "the GM must be told where their group looks")
end

function cases.group_rotatecam_help_and_missing_target()
    local env = groupWorld()
    local leader = env.player

    -- help: краткая справка, никого не трогает.
    check(env:run("rps group rotatecam help") == false,
        "`rps group rotatecam help` must be handled")
    local help = table.concat(leader.messages, "\n")
    check(help:find("Поворот взгляда группы", 1, true) ~= nil,
        "rotatecam help must introduce the command")
    check(help:find(".rps group rotatecam", 1, true) ~= nil,
        "rotatecam help must document the command usage")
    check(help:find("self", 1, true) ~= nil, "rotatecam help must document the self target")
    check(#env.facingCalls == 0 and #env.aioCalls == 0,
        "rotatecam help must not turn anyone or send ActionCam traffic")

    -- Без цели и без аргумента: ошибка с подсказкой `self`.
    leader.selection = nil
    local before = #leader.messages
    check(env:run("rps group rotatecam") == false,
        "rotatecam without a target must be consumed")
    local errorText = table.concat(leader.messages, "\n", before + 1)
    check(errorText:find("Выберите цель (игрока или НИП)", 1, true) ~= nil,
        "the missing-target error must explain how to choose a target")
    check(errorText:find(".rps group rotatecam self.", 1, true) ~= nil,
        "the missing-target error must point at `.rps group rotatecam self`")
    check(#env.facingCalls == 0, "a missing target must not turn anyone")

    -- Неизвестное имя игрока.
    before = #leader.messages
    check(env:run("rps group rotatecam НетТакого") == false,
        "rotatecam with an unknown name must be consumed")
    assertMessageContains({ messages = { table.concat(leader.messages, "\n", before + 1) } },
        "Игрок не найден", "an unknown player name must be reported")
    check(#env.facingCalls == 0, "an unknown player must not turn anyone")

    -- Игрок на другой карте (по имени) — отказ.
    before = #leader.messages
    check(env:run("rps group rotatecam " .. env.otherMapMember:GetName()) == false,
        "rotatecam on a player from another map must be consumed")
    assertMessageContains({ messages = { table.concat(leader.messages, "\n", before + 1) } },
        "другой карте", "a cross-map named target must be rejected")
    check(#env.facingCalls == 0, "a cross-map target must not turn anyone")
end

function cases.group_rotatecam_fallback_set_facing()
    local env = groupWorld()
    local leader, target, member = env.player, env.target, env.member
    -- Сборка без Unit:SetFacingToObject: fallback SetFacing(GetAngle(target)).
    member.SetFacingToObject = nil
    member.angle = 2.75

    leader.selection = target
    check(env:run("rps group rotatecam") == false,
        "rotatecam must be handled without SetFacingToObject")
    check(#member.facingCalls == 0, "the fallback must not call SetFacingToObject")
    check(#member.setFacingCalls == 1,
        "the fallback must call SetFacing exactly once, got " .. #member.setFacingCalls)
    assertNumberClose(member.setFacingCalls[1], 2.75, "SetFacing(GetAngle(target))")
    env:assertRotateSmooth(member, ROTATE_SMOOTH_SECONDS, "rotatecam fallback")
    assertMessageContains(leader, "повернуто: 3",
        "the fallback member must still count as turned")
    env:assertNoCameraTransfer("rotatecam fallback")
end

-- ===========================================================================
-- .rps actioncam (server)
-- ===========================================================================
local function actioncamWorld()
    local env = newWorld()
    _G.NN_MOD_ACTIONCAM_BOOTSTRAPPED = nil
    local module = assert(loadfile(ROOT .. "/NobleNextLua/Modules/Camera/NNActionCamInit.lua"))()
    check(type(module) == "table", "NNActionCamInit must return a module table")
    check(type(module.OnCoreCommand) == "function", "NNActionCamInit.OnCoreCommand is missing")
    check(NobleNext.ActionCam == module, "the native ActionCam command must find its Lua entry point")
    env.M = module

    function env:raw(command, player)
        return self.M.OnCoreCommand(player or self.player, command)
    end
    function env:run(command, player)
        self.now = self.now + 1000
        return self:raw(command, player)
    end
    function env:lastAio()
        local calls = self.aioCalls
        return calls[#calls]
    end
    function env:aioCount()
        return #self.aioCalls
    end
    function env:logout(player)
        local handler = self.events[PLAYER_EVENT_ON_LOGOUT]
        check(handler, "ON_LOGOUT (" .. PLAYER_EVENT_ON_LOGOUT .. ") must be registered")
        handler(PLAYER_EVENT_ON_LOGOUT, player or self.player)
    end
    function env:assertApply(expectedMode)
        local call = self:lastAio()
        check(call ~= nil, "no AIO call was made")
        check(call.name == "NNActionCam", "AIO handler must be NNActionCam, got " .. tostring(call.name))
        check(call.method == "Apply", "AIO method must be Apply, got " .. tostring(call.method))
        check(call.args[1] == expectedMode,
            "AIO mode must be " .. tostring(expectedMode) .. ", got " .. tostring(call.args[1]))
        return call
    end
    return env
end

function cases.actioncam_toggle()
    local env = actioncamWorld()
    local player = env.player
    check(not env.events[PLAYER_EVENT_ON_COMMAND], "ON_COMMAND must not bypass core RBAC")
    check(env.events[PLAYER_EVENT_ON_LOGOUT], "ON_LOGOUT must be registered")

    check(env:run("rps actioncam") == false, "the first toggle must be handled")
    check(#env.aioCalls == 1, "the first toggle must send exactly one AIO Apply")
    env:assertApply("basic")

    check(env:run("rps actioncam") == false, "the second toggle must be handled")
    check(#env.aioCalls == 2, "the second toggle must send exactly one AIO Apply")
    env:assertApply("off")
end

function cases.actioncam_modes()
    local env = actioncamWorld()
    local player = env.player

    check(env:run("rps actioncam on") == false, "`on` must be handled")
    env:assertApply("basic")
    check(env:run("rps actioncam basic") == false, "`basic` must be handled")
    env:assertApply("basic")
    check(env:run("rps actioncam full") == false, "`full` must be handled")
    env:assertApply("full")

    local before = #env.aioCalls
    check(env:run("rps actioncam reset") == false, "`reset` must be handled")
    check(#env.aioCalls == before + 1, "`reset` must send exactly one AIO Apply")
    env:assertApply("off")

    check(env:run("rps actioncam status") == false, "`status` must be handled")
    env:assertApply("status")
end

function cases.actioncam_shoulder()
    local env = actioncamWorld()
    local player = env.player

    check(env:run("rps actioncam shoulder 1.2") == false, "`shoulder 1.2` must be handled")
    local call = env:assertApply("shoulder")
    check(call.argc == 2, "`shoulder` must pass exactly one value, got " .. call.argc .. " args")
    check(type(call.args[2]) == "number",
        "`shoulder` must pass a Lua number, got " .. type(call.args[2]))
    assertNumberClose(call.args[2], 1.2, "shoulder value")

    check(env:run("rps actioncam shoulder -0.5") == false, "`shoulder -0.5` must be handled")
    call = env:assertApply("shoulder")
    check(type(call.args[2]) == "number", "negative shoulder must pass a Lua number")
    assertNumberClose(call.args[2], -0.5, "negative shoulder value")

    -- Comma as a decimal separator is a friendly alias.
    check(env:run("rps actioncam shoulder 1,5") == false, "`shoulder 1,5` must be handled")
    call = env:assertApply("shoulder")
    assertNumberClose(call.args[2], 1.5, "comma decimal shoulder value")

    -- Invalid values are rejected without any AIO traffic.
    for _, invalid in ipairs({ "99", "-99", "abc", "" }) do
        local before = #env.aioCalls
        local messages = #player.messages
        check(env:run("rps actioncam shoulder " .. invalid) == false,
            "invalid shoulder '" .. invalid .. "' must be handled (and rejected)")
        check(#env.aioCalls == before,
            "invalid shoulder '" .. invalid .. "' must not send AIO traffic")
        check(#player.messages > messages,
            "invalid shoulder '" .. invalid .. "' must explain the rejection in chat")
    end
end

function cases.actioncam_help_has_no_aio()
    local env = actioncamWorld()
    local player = env.player
    local before = #env.aioCalls
    check(env:run("rps actioncam help") == false, "`help` must be handled")
    check(#env.aioCalls == before, "`help` must not send AIO traffic")
    local text = table.concat(player.messages, "\n")
    check(text:find(".rps actioncam", 1, true) ~= nil, "help must list the actioncam command")
    check(text:find("shoulder", 1, true) ~= nil, "help must document the shoulder option")
end

function cases.actioncam_throttle_and_foreign()
    local env = actioncamWorld()
    local player = env.player
    check(env:raw("rps actioncam full") == false, "first command must be handled")
    local before = #env.aioCalls
    check(env:raw("rps actioncam off") == false, "a throttled command is still consumed")
    check(#env.aioCalls == before, "a repeat inside the 300 ms fence must not send AIO traffic")
    check(env:raw("rps status") == true, "`rps status` must fall through")
    check(env:raw("rps paura 1") == true, "`rps paura` must fall through")
    check(env:raw("rps camera") == true, "`rps camera` must fall through to the camera module")

    env.now = env.now + THROTTLE_MS + 1
    check(env:raw("rps actioncam off") == false, "a command past the fence must be handled")
    check(#env.aioCalls == before + 1, "a command past the fence must send AIO traffic")
    env:assertApply("off")
end

function cases.actioncam_console_ignored()
    local env = actioncamWorld()
    check(env.M.OnCoreCommand(nil, "rps actioncam") == true,
        "a console command without a player must fall through")
    check(#env.aioCalls == 0, "a console command must never send AIO traffic")
end

-- Серверный реестр ActionCam: NNActionCamInit.lua публикует NobleNext.ActionCam
-- (IsEnabled/SetEnabled), а групповая камера NNCameraInit.lua спрашивает именно
-- IsEnabled(member). Состояние: nil/"off" -> false, "basic"/"full" -> true.
function cases.actioncam_is_enabled_state()
    local env = actioncamWorld()
    local player = env.player

    check(_G.NobleNext.ActionCam == env.M,
        "NNActionCamInit must publish NobleNext.ActionCam = M")
    check(_G.NN_ACTIONCAM_API == env.M,
        "NNActionCamInit must publish _G.NN_ACTIONCAM_API for NNCameraInit")
    check(type(env.M.IsEnabled) == "function", "M.IsEnabled must be a function")
    check(type(env.M.SetEnabled) == "function", "M.SetEnabled must be a function")
    check(env.M.IsEnabled(nil) == false, "IsEnabled(nil) must be false")
    check(env.M.IsEnabled(player) == false, "ActionCam must start disabled")

    check(env:run("rps actioncam on") == false, "`on` must be handled")
    check(env.M.IsEnabled(player) == true, "`on` must enable ActionCam")
    check(env:run("rps actioncam basic") == false, "`basic` must be handled")
    check(env.M.IsEnabled(player) == true, "`basic` must keep ActionCam enabled")
    check(env:run("rps actioncam full") == false, "`full` must be handled")
    check(env.M.IsEnabled(player) == true, "`full` must keep ActionCam enabled")

    check(env:run("rps actioncam off") == false, "`off` must be handled")
    check(env.M.IsEnabled(player) == false, "`off` must disable ActionCam")
    check(env:run("rps actioncam reset") == false, "`reset` must be handled")
    check(env.M.IsEnabled(player) == false, "`reset` must disable ActionCam")

    -- Успешный shoulder при выключенном ActionCam включает базовый режим.
    check(env:run("rps actioncam shoulder 1.2") == false, "`shoulder 1.2` must be handled")
    check(env.M.IsEnabled(player) == true,
        "a successful shoulder value must enable ActionCam")

    -- shoulder 0 / невалидное значение состояние не меняет.
    check(env:run("rps actioncam shoulder 0") == false, "`shoulder 0` must be handled")
    check(env.M.IsEnabled(player) == true, "`shoulder 0` must not change the ActionCam state")
    check(env:run("rps actioncam shoulder abc") == false,
        "an invalid shoulder must be handled (and rejected)")
    check(env.M.IsEnabled(player) == true,
        "an invalid shoulder must not change the ActionCam state")

    -- status/help состояние не меняют.
    check(env:run("rps actioncam status") == false, "`status` must be handled")
    check(env.M.IsEnabled(player) == true, "`status` must not change the ActionCam state")
    check(env:run("rps actioncam help") == false, "`help` must be handled")
    check(env.M.IsEnabled(player) == true, "`help` must not change the ActionCam state")

    -- Голый toggle: включён -> выключен -> включён (basic).
    check(env:run("rps actioncam") == false, "the bare toggle must be handled")
    check(env.M.IsEnabled(player) == false,
        "the bare toggle must disable an enabled ActionCam")
    check(env:run("rps actioncam") == false, "the bare toggle must be handled")
    check(env.M.IsEnabled(player) == true,
        "the bare toggle must enable ActionCam again")

    -- SetEnabled — публичный API без AIO-трафика.
    local aio = #env.aioCalls
    check(env.M.SetEnabled(player, false) == true, "SetEnabled(player, false) must succeed")
    check(env.M.IsEnabled(player) == false, "SetEnabled(false) must disable ActionCam")
    check(env.M.SetEnabled(player, true) == true, "SetEnabled(player, true) must succeed")
    check(env.M.IsEnabled(player) == true, "SetEnabled(true) must enable ActionCam")
    check(env.M.SetEnabled(nil, true) == false, "SetEnabled(nil, true) must fail")
    check(#env.aioCalls == aio, "SetEnabled must not send any AIO traffic")

    -- ON_LOGOUT сбрасывает состояние.
    check(env:run("rps actioncam full") == false, "`full` must be handled")
    check(env.M.IsEnabled(player) == true, "`full` must enable ActionCam")
    env:logout(player)
    check(env.M.IsEnabled(player) == false, "ON_LOGOUT must reset the ActionCam state")
end

-- ===========================================================================
-- .rps actioncam (client bridge)
-- ===========================================================================
local function clientEnvironment(warningRegistered)
    local env = {
        cvars = {},
        setOrder = {},
        messages = {},
        popups = {},
        console = {},
        timers = {},
        unregistered = {},
        registered = {},
    }

    local function recordSetCVar(name, value)
        env.cvars[name] = value
        table.insert(env.setOrder, { name = name, value = value })
    end

    _G.AIO = {
        AddAddon = function() return false end,
        AddHandlers = function(name, handlers)
            env.handlerName = name
            env.handlers = handlers
            return handlers
        end,
    }
    _G.C_CVar = {
        SetCVar = recordSetCVar,
        GetCVar = function(name)
            local value = env.cvars[name]
            if value == nil then return "0" end
            return tostring(value)
        end,
    }
    _G.SetCVar = recordSetCVar
    _G.GetCVar = function(name)
        local value = env.cvars[name]
        if value == nil then return nil end
        return tostring(value)
    end
    _G.DEFAULT_CHAT_FRAME = {
        AddMessage = function(_, message) table.insert(env.messages, tostring(message)) end,
    }
    _G.StaticPopup_Hide = function(which)
        table.insert(env.popups, tostring(which))
        return true
    end
    _G.UIParent = {
        RegisterEvent = function(_, event)
            env.registered[tostring(event)] = true
            return true
        end,
        UnregisterEvent = function(_, event) env.unregistered[tostring(event)] = true end,
        IsEventRegistered = function(_, event)
            return warningRegistered == true
                and tostring(event) == "EXPERIMENTAL_CVAR_CONFIRMATION_NEEDED"
        end,
        GetName = function() return "UIParent" end,
    }
    _G.C_Timer = {
        After = function(_, callback)
            table.insert(env.timers, callback)
            return true
        end,
    }
    _G.ConsoleExec = function(command)
        table.insert(env.console, tostring(command))
        return true
    end

    _G.__NN_ACTIONCAM_AIO_CLIENT = nil
    assert(loadfile(ROOT .. "/NobleNextLua/Modules/Camera/NNActionCamClient.lua"))()

    check(env.handlerName == "NNActionCam",
        "the client must register the NNActionCam AIO handler, got " .. tostring(env.handlerName))
    check(type(env.handlers) == "table", "the NNActionCam handler table must be registered")
    check(type(env.handlers.Apply) == "function", "the NNActionCam handler must expose Apply")

    -- Run scheduled callbacks (warning re-registration) so nothing stays pending.
    while #env.timers > 0 do
        local callback = table.remove(env.timers, 1)
        pcall(callback)
    end

    function env:apply(mode, value)
        if self.handlers and self.handlers.Apply then
            return self.handlers.Apply(nil, mode, value)
        end
        local bridge = _G.NobleNextActionCam
        check(bridge and bridge.Apply, "NobleNextActionCam.Apply must be exposed")
        return bridge.Apply(mode, value)
    end
    -- SmoothFocus — отдельный AIO-метод "NNActionCam"/"SmoothFocus" (не mode
    -- Apply). Сервер зовёт его для участников групповой камеры.
    function env:smoothFocus(enabled)
        if self.handlers and type(self.handlers.SmoothFocus) == "function" then
            return self.handlers.SmoothFocus(nil, enabled)
        end
        local bridge = _G.NobleNextActionCam
        check(bridge and type(bridge.SmoothFocus) == "function",
            "NobleNextActionCam.SmoothFocus must be exposed")
        return bridge.SmoothFocus(enabled)
    end
    -- RotateSmooth — AIO "NNActionCam"/"RotateSmooth": временно ставит особо
    -- плавные 30/12/4 и восстанавливает снимок по C_Timer.After(seconds).
    function env:rotateSmooth(seconds)
        if self.handlers and type(self.handlers.RotateSmooth) == "function" then
            return self.handlers.RotateSmooth(nil, seconds)
        end
        local bridge = _G.NobleNextActionCam
        check(bridge and type(bridge.RotateSmooth) == "function",
            "NobleNextActionCam.RotateSmooth must be exposed")
        return bridge.RotateSmooth(seconds)
    end
    function env:runTimers()
        local ran = 0
        while #self.timers > 0 do
            local callback = table.remove(self.timers, 1)
            pcall(callback)
            ran = ran + 1
        end
        return ran
    end
    function env:lastMessage()
        return self.messages[#self.messages]
    end
    function env:lastSnapshot()
        return self.snapshots and self.snapshots[#self.snapshots] or {}
    end
    return env
end

local function assertCvar(env, name, expected, reason)
    local actual = env.cvars[name]
    check(actual ~= nil, (reason or "cvar was never set") .. ": " .. name)
    assertNumberClose(actual, expected, (reason or "cvar mismatch") .. " (" .. name .. ")")
end

local function assertCvarText(env, name, expected, reason)
    local actual = env.cvars[name]
    check(actual ~= nil, (reason or "cvar was never set") .. ": " .. name)
    check(tostring(actual) == expected,
        (reason or "cvar mismatch") .. " (" .. name .. "): expected " .. expected
            .. ", got " .. tostring(actual))
end

local function assertWarningHidden(env)
    for _, which in ipairs(env.popups) do
        if which == "EXPERIMENTAL_CVAR_WARNING" then return end
    end
    error("EXPERIMENTAL_CVAR_WARNING must be hidden while the batch of CVars is applied", 0)
end

function cases.client_basic_preset()
    local env = clientEnvironment()
    env:apply("basic")
    assertCvar(env, "test_cameraOverShoulder", 0.85, "basic preset over-shoulder")
    assertCvar(env, "test_cameraDynamicPitch", 1, "basic preset dynamic pitch")
    assertCvarText(env, "CameraKeepCharacterCentered", "0", "basic preset centered camera")
    assertWarningHidden(env)
    assertMessageContains({ messages = env.messages }, "базовый",
        "the client must report the basic mode")
end

function cases.client_full_preset()
    local env = clientEnvironment()
    env:apply("full")
    assertCvar(env, "test_cameraOverShoulder", 1.1, "full preset over-shoulder")
    assertCvar(env, "test_cameraDynamicPitch", 1, "full preset dynamic pitch")
    assertWarningHidden(env)
    assertMessageContains({ messages = env.messages }, "полный",
        "the client must report the full mode")
end

function cases.client_on_alias_uses_basic()
    local env = clientEnvironment()
    env:apply("on")
    assertCvar(env, "test_cameraOverShoulder", 0.85, "`on` must use the basic preset")
end

function cases.client_shoulder()
    local env = clientEnvironment()
    env:apply("shoulder", 1.2)
    assertCvar(env, "test_cameraOverShoulder", 1.2, "shoulder must override the over-shoulder cvar")
    assertMessageContains({ messages = env.messages }, "Плечо", "shoulder must be reported")

    env:apply("shoulder", -0.5)
    assertCvar(env, "test_cameraOverShoulder", -0.5, "negative shoulder must be applied")

    local before = env.cvars["test_cameraOverShoulder"]
    env:apply("shoulder", 99)
    check(env.cvars["test_cameraOverShoulder"] == before,
        "an out-of-range shoulder must not change the cvar")
    assertMessageContains({ messages = env.messages }, "Недопустимое",
        "an out-of-range shoulder must be rejected in chat")

    env:apply("shoulder", "abc")
    check(env.cvars["test_cameraOverShoulder"] == before,
        "a non-numeric shoulder must not change the cvar")
end

function cases.client_off_resets()
    local env = clientEnvironment()
    env:apply("basic")
    env:apply("off")
    assertCvar(env, "test_cameraOverShoulder", 0, "off must reset the over-shoulder cvar")
    assertCvar(env, "test_cameraDynamicPitch", 0, "off must reset the dynamic pitch cvar")
    assertCvar(env, "test_cameraHeadMovementStrength", 0, "off must reset the head movement cvar")
    assertCvarText(env, "CameraKeepCharacterCentered", "1", "off must restore the centered camera")
    assertCvar(env, "test_cameraDynamicPitchBaseFovPad", 0.4, "off must restore the default fov pad")
    assertCvar(env, "test_cameraDynamicPitchBaseFovPadFlying", 0.75,
        "off must restore the default flying fov pad")
    assertWarningHidden(env)
    assertMessageContains({ messages = env.messages }, "отключён",
        "the client must report the disabled mode")
end

function cases.client_reset_alias_off()
    local env = clientEnvironment()
    env:apply("full")
    env:apply("reset")
    assertCvar(env, "test_cameraOverShoulder", 0, "`reset` must behave like `off`")
    assertCvarText(env, "CameraKeepCharacterCentered", "1", "`reset` must restore the centered camera")
end

function cases.client_status()
    local env = clientEnvironment()
    env:apply("status")
    local text = table.concat(env.messages, "\n")
    check(text:find("test_cameraOverShoulder", 1, true) ~= nil,
        "status must print the over-shoulder cvar value")
    check(text:find("test_cameraDynamicPitch", 1, true) ~= nil,
        "status must print the dynamic pitch cvar value")
    check(text:find("cameraYawSmoothSpeed", 1, true) ~= nil,
        "status must print the yaw smooth speed cvar")
    check(text:find("cameraPitchSmoothSpeed", 1, true) ~= nil,
        "status must print the pitch smooth speed cvar")
    check(text:find("cameraSmoothStyle", 1, true) ~= nil,
        "status must print the smooth style cvar")
end

function cases.client_warning_event_is_restored()
    local env = clientEnvironment(true)
    env:apply("basic")
    check(env.unregistered["EXPERIMENTAL_CVAR_CONFIRMATION_NEEDED"],
        "EXPERIMENTAL_CVAR_CONFIRMATION_NEEDED must be unregistered while CVars are applied")
    while #env.timers > 0 do
        local callback = table.remove(env.timers, 1)
        pcall(callback)
    end
    check(env.registered["EXPERIMENTAL_CVAR_CONFIRMATION_NEEDED"],
        "the experimental-CVar confirmation event must be restored after the batch")
end

function cases.client_invalid_mode()
    local env = clientEnvironment()
    local before = #env.setOrder
    env:apply("nonsense")
    check(#env.setOrder == before, "an unknown mode must not change any cvar")
    assertMessageContains({ messages = env.messages }, "Неизвестный",
        "an unknown mode must be reported in chat")
end

-- ===========================================================================
-- Плавный поворот ActionCam (NNActionCamClient.lua)
-- ===========================================================================
-- Три новых CVar: cameraYawSmoothSpeed (55 basic / 45 full / 180 off),
-- cameraPitchSmoothSpeed (18 / 15 / 45) и cameraSmoothStyle (4 / 4 / 1).
-- SmoothFocus — отдельный AIO-метод: true -> 35/12/4, false восстанавливает
-- снимок значений, сделанный при первом SmoothFocus(true).
function cases.client_smooth_presets()
    local env = clientEnvironment()
    env:apply("basic")
    assertCvar(env, "cameraYawSmoothSpeed", 55, "basic yaw smooth speed")
    assertCvar(env, "cameraPitchSmoothSpeed", 18, "basic pitch smooth speed")
    assertCvar(env, "cameraSmoothStyle", 4, "basic smooth style")

    env:apply("full")
    assertCvar(env, "cameraYawSmoothSpeed", 45, "full yaw smooth speed")
    assertCvar(env, "cameraPitchSmoothSpeed", 15, "full pitch smooth speed")
    assertCvar(env, "cameraSmoothStyle", 4, "full smooth style")

    env:apply("off")
    assertCvar(env, "cameraYawSmoothSpeed", 180, "off must reset the yaw smooth speed")
    assertCvar(env, "cameraPitchSmoothSpeed", 45, "off must reset the pitch smooth speed")
    assertCvar(env, "cameraSmoothStyle", 1, "off must reset the smooth style")

    -- Плечо меняет ровно один CVar и плавность не трогает.
    local offYaw = env.cvars["cameraYawSmoothSpeed"]
    local before = #env.setOrder
    env:apply("shoulder", 1.2)
    check(#env.setOrder == before + 1,
        "shoulder must change exactly one cvar, got " .. (#env.setOrder - before))
    check(env.cvars["cameraYawSmoothSpeed"] == offYaw,
        "shoulder must not change the yaw smooth speed")

    -- Алиас `reset` ведёт себя как `off`.
    env:apply("basic")
    env:apply("reset")
    assertCvar(env, "cameraYawSmoothSpeed", 180, "`reset` must reset the yaw smooth speed")
    assertCvar(env, "cameraPitchSmoothSpeed", 45, "`reset` must reset the pitch smooth speed")
    assertCvar(env, "cameraSmoothStyle", 1, "`reset` must reset the smooth style")
end

function cases.client_smooth_focus_toggle()
    local env = clientEnvironment()
    check(type(_G.NobleNextActionCam) == "table",
        "the client must expose NobleNextActionCam")
    check(type(_G.NobleNextActionCam.SmoothFocus) == "function",
        "NobleNextActionCam.SmoothFocus must be exposed")

    env:apply("basic")
    check(env:smoothFocus(true) == true, "SmoothFocus(true) must report success")
    assertCvar(env, "cameraYawSmoothSpeed", 35, "SmoothFocus(true) yaw")
    assertCvar(env, "cameraPitchSmoothSpeed", 12, "SmoothFocus(true) pitch")
    assertCvar(env, "cameraSmoothStyle", 4, "SmoothFocus(true) style")
    assertWarningHidden(env)

    -- Повторный true не перезаписывает снимок (иначе restore вернёт 35/12/4).
    check(env:smoothFocus(true) == true, "a repeated SmoothFocus(true) must succeed")
    assertCvar(env, "cameraYawSmoothSpeed", 35, "a repeated SmoothFocus(true) must keep 35")

    check(env:smoothFocus(false) == true, "SmoothFocus(false) must report success")
    assertCvar(env, "cameraYawSmoothSpeed", 55, "SmoothFocus(false) must restore the basic yaw")
    assertCvar(env, "cameraPitchSmoothSpeed", 18,
        "SmoothFocus(false) must restore the basic pitch")
    assertCvar(env, "cameraSmoothStyle", 4, "SmoothFocus(false) must restore the basic style")
    assertWarningHidden(env)

    -- false без снимка — no-op, но успешный.
    local before = #env.setOrder
    check(env:smoothFocus(false) == true, "SmoothFocus(false) without a snapshot must succeed")
    check(#env.setOrder == before,
        "SmoothFocus(false) without a snapshot must not touch any cvar")

    -- Публичный глобал: NobleNextActionCam.SmoothFocus(enabled), один аргумент.
    check(_G.NobleNextActionCam.SmoothFocus(true) == true,
        "NobleNextActionCam.SmoothFocus(true) must succeed")
    assertCvar(env, "cameraYawSmoothSpeed", 35,
        "NobleNextActionCam.SmoothFocus(true) must apply the focus preset")
    check(_G.NobleNextActionCam.SmoothFocus(false) == true,
        "NobleNextActionCam.SmoothFocus(false) must succeed")
    assertCvar(env, "cameraYawSmoothSpeed", 55,
        "NobleNextActionCam.SmoothFocus(false) must restore the snapshot")
end

function cases.client_smooth_focus_invalid()
    local env = clientEnvironment()
    env:apply("full")
    local before = #env.setOrder
    local messages = #env.messages
    check(env:smoothFocus(nil) == false, "SmoothFocus(nil) must be rejected")
    check(#env.setOrder == before, "SmoothFocus(nil) must not touch any cvar")
    check(#env.messages > messages, "SmoothFocus(nil) must warn in chat")
    assertCvar(env, "cameraYawSmoothSpeed", 45,
        "SmoothFocus(nil) must keep the full preset values")
    check(env:smoothFocus("nonsense") == false, "SmoothFocus('nonsense') must be rejected")
    check(#env.setOrder == before, "an invalid SmoothFocus must not touch any cvar")
end

-- ===========================================================================
-- Плавный доворот (RotateSmooth) и порядок ConsoleExec
-- ===========================================================================
-- RotateSmooth(<seconds>) — AIO "NNActionCam"/"RotateSmooth": временно ставит
-- 30/12/4, снимает снимок прежних значений и восстанавливает его по таймеру
-- C_Timer.After(<seconds>). Best-effort ConsoleExec("ActionCam ...") не должен
-- перетирать явные SetCVar пресета (он выполняется ДО батча CVar).
function cases.client_rotate_smooth_restores_after_timer()
    local env = clientEnvironment()
    env:apply("basic")
    assertCvar(env, "cameraYawSmoothSpeed", 55, "the basic preset before RotateSmooth")
    assertCvar(env, "cameraPitchSmoothSpeed", 18, "the basic preset before RotateSmooth")
    assertCvar(env, "cameraSmoothStyle", 4, "the basic preset before RotateSmooth")

    check(env:rotateSmooth(2.5) == true, "RotateSmooth(2.5) must report success")
    assertCvar(env, "cameraYawSmoothSpeed", 30, "RotateSmooth yaw")
    assertCvar(env, "cameraPitchSmoothSpeed", 12, "RotateSmooth pitch")
    assertCvar(env, "cameraSmoothStyle", 4, "RotateSmooth style")
    assertWarningHidden(env)
    check(#env.timers == 1,
        "RotateSmooth must schedule exactly one restore timer, got " .. #env.timers)

    -- Повторный RotateSmooth не перетирает снимок прежних значений.
    check(env:rotateSmooth(2.5) == true, "a repeated RotateSmooth must succeed")
    assertCvar(env, "cameraYawSmoothSpeed", 30, "a repeated RotateSmooth keeps 30")

    env:runTimers()
    assertCvar(env, "cameraYawSmoothSpeed", 55,
        "the timer must restore the basic yaw smooth speed")
    assertCvar(env, "cameraPitchSmoothSpeed", 18,
        "the timer must restore the basic pitch smooth speed")
    assertCvar(env, "cameraSmoothStyle", 4,
        "the timer must restore the basic smooth style")
end

function cases.client_console_exec_does_not_overwrite_preset()
    local env = clientEnvironment()
    -- Имитация «вредного» реального ActionCam-аддона: /console ActionCam ...
    -- тоже пишет CVar. Явные SetCVar пресета обязаны применяться последними.
    local originalConsoleExec = _G.ConsoleExec
    _G.ConsoleExec = function(command)
        local result = originalConsoleExec(command)
        if tostring(command):find("ActionCam", 1, true) then
            env.cvars["test_cameraOverShoulder"] = "0"
            env.cvars["test_cameraHeadMovementStrength"] = "0"
        end
        return result
    end

    env:apply("basic")
    check(#env.console == 1,
        "Apply(basic) must still run the console fallback exactly once, got "
            .. #env.console)
    assertCvar(env, "test_cameraOverShoulder", 0.85,
        "ConsoleExec must not overwrite the explicit over-shoulder value")
    assertCvar(env, "test_cameraHeadMovementStrength", 0.35,
        "ConsoleExec must not overwrite the explicit head movement value")

    env:apply("full")
    assertCvar(env, "test_cameraOverShoulder", 1.1,
        "the full preset must win over ConsoleExec too")
end

-- ===========================================================================
-- Countdown (server: NNCountdownInit.lua)
-- ===========================================================================
-- .rps camera и /countdown живут в одном наборе регрессионных тестов: оба
-- модуля — новые AIO-каналы 12.1.5, поэтому их проще проверять в одном файле.
local COUNTDOWN_INIT   = ROOT .. "/NobleNextLua/Modules/Countdown/NNCountdownInit.lua"
local COUNTDOWN_CLIENT = ROOT .. "/NobleNextLua/Modules/Countdown/NNCountdownClient.lua"

local function assertShow(call, expectedSeconds, expectedName, expectedGuid, reason)
    reason = reason or "Show call"
    check(call ~= nil, reason .. ": expected a Show call, got none")
    check(call.name == "NNCountdown", reason .. ": AIO handler must be NNCountdown, got "
        .. tostring(call.name))
    check(call.method == "Show", reason .. ": AIO method must be Show, got " .. tostring(call.method))
    check(call.argc == 3, reason .. ": Show must receive exactly 3 args (seconds, name, guid), got "
        .. tostring(call.argc))
    assertNumberClose(call.args[1], expectedSeconds, reason .. ": seconds")
    check(call.args[2] == expectedName, reason .. ": sender name must be " .. tostring(expectedName)
        .. ", got " .. tostring(call.args[2]))
    check(call.args[3] == expectedGuid, reason .. ": sender guid must be " .. tostring(expectedGuid)
        .. ", got " .. tostring(call.args[3]))
end

local function newCountdownServer(options)
    options = options or {}
    local env = newServerEnv()
    env.map = newMap(env, 0)

    _G.NN_MOD_COUNTDOWN_BOOTSTRAPPED = nil
    _G.NN_COUNTDOWN_HOOKED = nil
    _G.NobleNextCountdown = nil

    -- AIO-регистрации должно быть ровно одна, даже после reload.
    local handlersRegistered = 0
    local rawAddHandlers = env.aio.AddHandlers
    env.aio.AddHandlers = function(name, handlers)
        handlersRegistered = handlersRegistered + 1
        return rawAddHandlers(name, handlers)
    end

    local player = newUnit(env, "Лидер", 100, env.map)
    local group = { guid = options.groupGuid or "0x0000000000000C01", members = {} }
    function group:GetGUID() return self.guid end
    function group:GetLeaderGUID() return self.guid end
    function group:GetMembers() return self.members end
    function player:GetGroup() return self.group end
    player.group = group
    table.insert(group.members, player)

    for index = 1, (options.members or 2) do
        local member = newUnit(env, "Участник" .. index, 200 + index, env.map)
        function member:GetGroup() return group end
        table.insert(group.members, member)
    end

    env.player = player
    env.group = group

    if options.withoutAio then
        local bare = {}
        env.aio = bare
        _G.AIO = bare
        _G.NobleNext.AIO = bare
    end

    local module = assert(loadfile(COUNTDOWN_INIT))()
    check(type(module) == "table", "NNCountdownInit must return a module table")
    env.M = module
    env.handlersRegistered = function() return handlersRegistered end

    function env:start(seconds, who)
        local handler = (self.M.Handlers and self.M.Handlers.Start) or self.M.Start
        check(type(handler) == "function", "NNCountdown.Start must be a function")
        return handler(who or self.player, seconds)
    end
    function env:startViaApi(seconds, who)
        check(type(self.M.Start) == "function", "NNCountdown.Start (module API) must be a function")
        return self.M.Start(who or self.player, seconds)
    end
    function env:showCalls()
        local calls = {}
        for _, call in ipairs(self.aioCalls) do
            if call.name == "NNCountdown" then
                table.insert(calls, call)
            end
        end
        return calls
    end
    function env:advance(ms)
        self.now = self.now + ms
    end
    return env
end

function cases.countdown_group_broadcast()
    local env = newCountdownServer({ members = 3 })
    local player = env.player

    check(env.handlerName == "NNCountdown",
        "the server must register the NNCountdown AIO handler, got " .. tostring(env.handlerName))
    check(type(env.handlers) == "table", "AIO.AddHandlers must return the handler table")
    check(type(env.handlers.Start) == "function", "NNCountdown.Handlers.Start must be registered")
    check(env.M.HANDLER_NAME == "NNCountdown", "M.HANDLER_NAME must be NNCountdown")
    check(env.M.THROTTLE_MS == 1000, "M.THROTTLE_MS must be 1000 ms")
    check(env.M.MIN_SECONDS == 0 and env.M.MAX_SECONDS == 3600,
        "countdown bounds must be 0..3600 seconds")

    local sent = env:start(10)
    check(sent == true, "a valid group countdown must report delivery")

    local calls = env:showCalls()
    check(#calls == #env.group.members,
        "every group member must receive Show, expected " .. #env.group.members
            .. ", got " .. #calls)
    local expectedName = player:GetName()
    local expectedGuid = tostring(player:GetGUID())
    for index = 1, #calls do
        check(calls[index].player == env.group.members[index],
            "Show #" .. index .. " must go to group member #" .. index)
        assertShow(calls[index], 10, expectedName, expectedGuid, "member #" .. index)
    end
end

function cases.countdown_raid_broadcast()
    local env = newCountdownServer({ members = 24, groupGuid = "0x0000000000000C40" })
    check(#env.group.members == 25, "the raid fixture must contain 25 members (leader + 24)")
    check(env:start(30) == true, "a raid countdown must be broadcast")
    local calls = env:showCalls()
    check(#calls == 25, "all 25 raid members must receive Show, got " .. #calls)
    local expectedName = env.player:GetName()
    local expectedGuid = tostring(env.player:GetGUID())
    for index = 1, #calls do
        assertShow(calls[index], 30, expectedName, expectedGuid, "raid member #" .. index)
    end
end

function cases.countdown_zero_cancels()
    local env = newCountdownServer({ members = 2 })
    local expectedName = env.player:GetName()
    local expectedGuid = tostring(env.player:GetGUID())

    check(env:start(15) == true, "the initial countdown must be sent")
    local before = #env:showCalls()

    -- Отмена проходит всегда, в том числе внутри окна троттлинга.
    env:advance(100)
    check(env:start(0) == true, "cancel (0) must be sent inside the throttle window")
    local calls = env:showCalls()
    check(#calls == before + #env.group.members,
        "cancel must reach every member too, got " .. (#calls - before))
    assertShow(calls[#calls], 0, expectedName, expectedGuid, "cancel")

    -- Отмена сбрасывает троттл: следующий старт проходит немедленно.
    check(env:start(5) == true, "a new countdown right after the cancel must pass the throttle")
    assertShow(env:showCalls()[#env:showCalls()], 5, expectedName, expectedGuid, "after cancel")

    -- публичный алиас M.Start работает так же, как AIO-хендлер.
    env:advance(1500)
    check(env:startViaApi(7) == true, "M.Start must alias Handlers.Start")
    assertShow(env:showCalls()[#env:showCalls()], 7, expectedName, expectedGuid, "M.Start")
end

function cases.countdown_throttle_per_group()
    local env = newCountdownServer({ members = 2 })
    check(env:start(10) == true, "the first countdown must be sent")
    local afterFirst = #env:showCalls()
    check(afterFirst == #env.group.members, "the first countdown must reach every member")

    env:advance(999)
    check(env:start(10) == false, "a repeat inside the 1000 ms fence must be throttled")
    check(#env:showCalls() == afterFirst, "a throttled countdown must not send anything")

    env:advance(1)
    check(env:start(12) == true, "a countdown at the 1000 ms boundary must pass")
    check(#env:showCalls() == afterFirst + #env.group.members,
        "a countdown past the fence must reach every member")

    -- Троттлинг на группу: другая группа в тот же момент не блокируется.
    local otherGroup = { guid = "0x0000000000000C02", members = {} }
    function otherGroup:GetGUID() return self.guid end
    function otherGroup:GetLeaderGUID() return self.guid end
    function otherGroup:GetMembers() return self.members end
    local otherLeader = newUnit(env, "Другой лидер", 300, env.map)
    function otherLeader:GetGroup() return otherGroup end
    table.insert(otherGroup.members, otherLeader)

    local beforeOther = #env:showCalls()
    check(env:start(7, otherLeader) == true, "another group must not be throttled by the first group")
    check(#env:showCalls() == beforeOther + 1, "the other group must receive its own Show")
end

function cases.countdown_clear_throttle()
    local env = newCountdownServer({ members = 1 })
    check(env:start(10) == true, "the first countdown must be sent")
    env:advance(10)
    check(env:start(10) == false, "the repeat inside the fence must be throttled")

    env.M.ClearThrottle(env.group)
    check(env:start(10) == true, "ClearThrottle(group) must release the group")
    env:advance(10)
    check(env:start(10) == false, "the throttle must be armed again after a send")

    env.M.ClearThrottle()
    check(env:start(10) == true, "ClearThrottle() must release every group")
end

function cases.countdown_invalid_values()
    local env = newCountdownServer({ members = 1 })
    local invalid = { -1, 3601, 3.5, 0 / 0, math.huge, -math.huge, "abc", "12.5", true, {} }
    for _, value in ipairs(invalid) do
        local before = #env:showCalls()
        check(env:start(value) == false,
            "invalid countdown " .. tostring(value) .. " must be rejected")
        check(#env:showCalls() == before,
            "invalid countdown " .. tostring(value) .. " must not send anything")
    end

    local beforeNil = #env:showCalls()
    check(env:start(nil) == false, "a nil countdown must be rejected")
    check(#env:showCalls() == beforeNil, "a nil countdown must not send anything")

    -- tonumber-совместимые значения принимаются: "12" и 12.0 — это 12 секунд.
    local beforeValid = #env:showCalls()
    check(env:start("12") == true, "a numeric string countdown must be accepted")
    assertNumberClose(env:showCalls()[#env:showCalls()].args[1], 12, "numeric string seconds")
    check(#env:showCalls() == beforeValid + #env.group.members,
        "a numeric string countdown must reach every member")

    env:advance(1500)
    check(env:start(12.0) == true, "an integer-valued float countdown must be accepted")
    assertNumberClose(env:showCalls()[#env:showCalls()].args[1], 12, "float seconds")
end

function cases.countdown_solo_player_is_silent()
    local env = newCountdownServer({ members = 0 })
    local player = env.player
    player.group = nil
    function player:GetGroup() return nil end

    check(player:GetGroup() == nil, "the fixture player must be solo")
    check(env:start(10) == false, "the server must not broadcast a solo player's countdown")
    check(#env:showCalls() == 0, "a solo player must not produce server traffic")
    check(env.M.Handlers.Start(nil, 10) == false, "a missing player must be rejected")
end

function cases.countdown_without_aio()
    local env = newCountdownServer({ members = 2, withoutAio = true })
    check(env.M.Handlers == nil, "M.Handlers must stay nil when AIO.AddHandlers is unavailable")
    check(type(env.M.Start) == "function", "M.Start must still be exported without AIO")
    check(env.M.Start(env.player, 10) == false, "nothing can be sent without an AIO transport")
    check(#env.aioCalls == 0, "no AIO traffic may be produced without AIO")
end

function cases.countdown_module_reload()
    local env = newCountdownServer({ members = 1 })
    check(env.handlersRegistered() == 1,
        "NNCountdownInit must register the AIO handler exactly once")

    local reloaded = assert(loadfile(COUNTDOWN_INIT))()
    check(type(reloaded) == "table", "a reloaded module must still return a table")
    check(env.handlersRegistered() == 1,
        "a reload must not re-register the NNCountdown AIO handler")
    check(reloaded ~= env.M, "the guarded reload must not rebuild the handler table")

    env:advance(2000)
    check(env:start(3) == true, "the original handler must keep working after a reload attempt")
end

-- ===========================================================================
-- Countdown (client: NNCountdownClient.lua)
-- ===========================================================================
local function newCountdownClient(options)
    options = options or {}
    local env = {
        aioCalls = {},
        messages = {},
        events = {},
        native = {},
        hooks = {},
        addHandlersCalls = 0,
        inGroup = options.inGroup == true,
        inRaid = options.inRaid == true,
        throwOnStart = options.throwOnStart == true,
        handleFails = options.handleFails == true,
    }

    _G.NN_COUNTDOWN_HOOKED = nil
    _G.NobleNextCountdown = nil

    _G.AIO = {
        AddAddon = function() return false end,
        AddHandlers = function(name, handlers)
            env.addHandlersCalls = env.addHandlersCalls + 1
            env.handlerName = name
            env.handlers = handlers
            return handlers
        end,
        Handle = function(...)
            local argc = select("#", ...)
            local name, method = ...
            local call = { name = name, method = method, argc = argc - 2, args = {} }
            for index = 3, argc do
                call.args[index - 2] = select(index, ...)
            end
            table.insert(env.aioCalls, call)
            if env.handleFails then
                error("AIO transport is down")
            end
            return true
        end,
    }

    _G.C_PartyInfo = {
        DoCountdown = function(seconds)
            table.insert(env.native, seconds)
            return true
        end,
    }

    if options.noHook then
        _G.hooksecurefunc = nil
    else
        _G.hooksecurefunc = function(target, key, hook)
            local original = target[key]
            target[key] = function(...)
                if type(original) == "function" then
                    pcall(original, ...)
                end
                hook(...)
            end
            table.insert(env.hooks, { target = target, key = key })
        end
    end

    _G.IsInGroup = function() return env.inGroup == true end
    _G.IsInRaid = function() return env.inRaid == true end
    _G.Enum = { StartTimerType = { PlayerCountdown = 3 } }

    if options.tracker == false then
        _G.TimerTracker = nil
        _G.TimerTracker_OnEvent = nil
    else
        _G.TimerTracker = {}
        _G.TimerTracker_OnEvent = function(_, event, ...)
            local argc = select("#", ...)
            local call = { event = event, argc = argc, args = {} }
            for index = 1, argc do
                call.args[index] = select(index, ...)
            end
            table.insert(env.events, call)
            if env.throwOnStart and event == "START_PLAYER_COUNTDOWN" then
                error("native tracker rejected START_PLAYER_COUNTDOWN")
            end
            return true
        end
    end

    _G.DEFAULT_CHAT_FRAME = {
        AddMessage = function(_, message) table.insert(env.messages, tostring(message)) end,
    }

    local module = assert(loadfile(COUNTDOWN_CLIENT))()
    check(type(module) == "table", "NNCountdownClient must return a module table")
    env.M = module

    check(env.handlerName == "NNCountdown",
        "the client must register the NNCountdown AIO handler, got " .. tostring(env.handlerName))
    check(type(env.handlers) == "table", "the NNCountdown handler table must be registered")
    check(type(env.handlers.Show) == "function", "NNCountdown.Handlers.Show must be registered")

    function env:doCountdown(seconds)
        return _G.C_PartyInfo.DoCountdown(seconds)
    end
    function env:show(seconds, senderName, senderGuid)
        return self.handlers.Show(nil, seconds, senderName, senderGuid)
    end
    function env:startCalls()
        local calls = {}
        for _, call in ipairs(self.aioCalls) do
            if call.name == "NNCountdown" and call.method == "Start" then
                table.insert(calls, call)
            end
        end
        return calls
    end
    function env:lastEvent()
        return self.events[#self.events]
    end
    return env
end

function cases.countdown_client_hook_installed()
    local env = newCountdownClient({ inGroup = true })
    check(#env.hooks == 1, "the client must hook C_PartyInfo.DoCountdown exactly once")
    check(env.hooks[1].key == "DoCountdown", "the hook must target DoCountdown")
    check(env.M.Hooked == true, "NobleNextCountdown.Hooked must report the installed hook")
    check(type(_G.NobleNextCountdown) == "table", "the client must expose the NobleNextCountdown global")
    check(type(_G.NobleNextCountdown.Show) == "function", "NobleNextCountdown.Show must exist")
end

function cases.countdown_client_group_forwards()
    local env = newCountdownClient({ inGroup = true })
    env:doCountdown(10)

    check(#env.native == 1 and env.native[1] == 10,
        "the hooked native DoCountdown must still run first")
    local calls = env:startCalls()
    check(#calls == 1, "a grouped /countdown must be forwarded to the server exactly once")
    check(calls[1].argc == 1,
        "AIO Start must carry exactly one payload argument (seconds), got " .. calls[1].argc)
    assertNumberClose(calls[1].args[1], 10, "forwarded seconds")
end

function cases.countdown_client_solo_passthrough()
    local env = newCountdownClient({ inGroup = false, inRaid = false })
    env:doCountdown(10)
    check(#env.native == 1, "solo /countdown must still run the native client timer")
    check(#env:startCalls() == 0, "solo passthrough must not call the server")

    -- В рейде IsInGroup может быть false в моках, IsInRaid обязан спасти.
    env.inRaid = true
    env:doCountdown(5)
    check(#env:startCalls() == 1, "a raid player must forward the countdown")
end

function cases.countdown_client_invalid_is_not_forwarded()
    local env = newCountdownClient({ inGroup = true })
    local invalid = { -1, 3601, 3.5, 0 / 0, math.huge, "abc", true, {} }
    for _, value in ipairs(invalid) do
        local before = #env.aioCalls
        env:doCountdown(value)
        check(#env.aioCalls == before,
            "invalid countdown " .. tostring(value) .. " must not reach the server")
    end

    local beforeNil = #env.aioCalls
    env:doCountdown(nil)
    check(#env.aioCalls == beforeNil, "a nil countdown must not reach the server")

    -- tonumber-совместимые значения форвардятся как числа.
    env:doCountdown("12")
    env:doCountdown(12.0)
    local calls = env:startCalls()
    check(#calls == 2, "valid numeric values must be forwarded, got " .. #calls)
    assertNumberClose(calls[1].args[1], 12, "numeric string seconds")
    assertNumberClose(calls[2].args[1], 12, "integer-valued float seconds")
end

function cases.countdown_client_show_start()
    local env = newCountdownClient({ inGroup = true })
    local guid = "0x0000000000000C01"
    local ok = env:show(10, "Лидер", guid)
    check(ok == true, "Show must report success for a valid START")

    local event = env:lastEvent()
    check(event ~= nil, "Show must call TimerTracker_OnEvent")
    check(event.event == "START_PLAYER_COUNTDOWN",
        "Show must emit START_PLAYER_COUNTDOWN, got " .. tostring(event.event))
    check(event.argc == 5,
        "START_PLAYER_COUNTDOWN must carry 5 args (guid, time, total, informChat, name), got "
            .. tostring(event.argc))
    check(event.args[1] == guid, "initiatedByGuid must be the sender GUID")
    assertNumberClose(event.args[2], 10, "timeSeconds")
    assertNumberClose(event.args[3], 10, "totalTime")
    check(event.args[4] == true, "informChat must be true so the native timer is shown")
    check(event.args[5] == "Лидер", "initiatedByName must be the sender name")
end

function cases.countdown_client_show_cancel()
    local env = newCountdownClient({ inGroup = true })
    local guid = "0x0000000000000C01"
    local ok = env:show(0, "Лидер", guid)
    check(ok == true, "Show must report success for a CANCEL")

    local event = env:lastEvent()
    check(event ~= nil, "cancel Show must call TimerTracker_OnEvent")
    check(event.event == "CANCEL_PLAYER_COUNTDOWN",
        "Show(0) must emit CANCEL_PLAYER_COUNTDOWN, got " .. tostring(event.event))
    check(event.argc == 3,
        "CANCEL_PLAYER_COUNTDOWN must carry 3 args (guid, informChat, name), got "
            .. tostring(event.argc))
    check(event.args[1] == guid, "cancel initiatedByGuid must be the sender GUID")
    check(event.args[2] == true, "cancel informChat must be true")
    check(event.args[3] == "Лидер", "cancel initiatedByName must be the sender name")
end

function cases.countdown_client_show_invalid()
    local env = newCountdownClient({ inGroup = true })
    local invalid = { -1, 3601, 5.5, 0 / 0, math.huge, -math.huge, "abc", "10.5", true, {} }
    for _, value in ipairs(invalid) do
        check(env:show(value, "x", "y") == false,
            "invalid Show value " .. tostring(value) .. " must be rejected")
    end
    check(env:show(nil, "x", "y") == false, "a nil Show value must be rejected")
    check(#env.events == 0, "invalid Show values must not touch the Blizzard timer")
end

function cases.countdown_client_show_without_native_tracker()
    local env = newCountdownClient({ inGroup = true, tracker = false })
    check(env:show(10, "x", "y") == false,
        "Show must report false when the Blizzard TimerTracker is unavailable")
    check(#env.events == 0, "no native timer event may be emitted without TimerTracker")
end

function cases.countdown_client_show_fallback()
    local env = newCountdownClient({ inGroup = true, throwOnStart = true })
    local ok = env:show(8, "Лидер", "0x0000000000000C01")
    check(ok == true, "the START_TIMER fallback must report success")
    check(#env.events == 2,
        "a rejected START_PLAYER_COUNTDOWN must fall back to START_TIMER, got "
            .. #env.events .. " event(s)")

    local fallback = env.events[2]
    check(fallback.event == "START_TIMER", "the fallback event must be START_TIMER")
    check(fallback.argc == 3,
        "START_TIMER must carry 3 args (type, timeSeconds, totalTime), got "
            .. tostring(fallback.argc))
    assertNumberClose(fallback.args[1], 3,
        "the fallback timer type must be Enum.StartTimerType.PlayerCountdown (3)")
    assertNumberClose(fallback.args[2], 8, "fallback timeSeconds")
    assertNumberClose(fallback.args[3], 8, "fallback totalTime")
end

function cases.countdown_client_handle_error()
    local env = newCountdownClient({ inGroup = true, handleFails = true })
    env:doCountdown(10)
    check(#env.messages > 0, "a failed AIO send must warn the player in chat")
    local text = table.concat(env.messages, "\n")
    check(text:find("отсчёт", 1, true) ~= nil, "the warning must mention the countdown")
end

function cases.countdown_client_reload_is_idempotent()
    local env = newCountdownClient({ inGroup = true })
    check(env.addHandlersCalls == 1, "the initial client load must call AIO.AddHandlers once")

    assert(loadfile(COUNTDOWN_CLIENT))()
    check(env.addHandlersCalls == 1,
        "a client reload must not re-register the NNCountdown AIO handler")
    check(_G.NN_COUNTDOWN_HOOKED == true, "the reload guard flag must stay set")

    env:doCountdown(5)
    check(#env:startCalls() == 1, "the original hook must keep forwarding after a reload")
end

function cases.countdown_client_hook_failure_is_tolerated()
    local env = newCountdownClient({ inGroup = true, noHook = true })
    check(env.M.Hooked == false, "Hooked must be false when hooksecurefunc is unavailable")
    check(#env.messages > 0, "a missing native hook must be reported in chat")
    local text = table.concat(env.messages, "\n")
    check(text:find("Countdown", 1, true) ~= nil, "the warning must mention Countdown")

    -- Show не зависит от хука: серверная рассылка всё равно доходит до таймера.
    check(env:show(10, "x", "y") == true,
        "Show must work even when hooking C_PartyInfo.DoCountdown failed")
end

return cases
