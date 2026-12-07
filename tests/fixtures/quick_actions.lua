-- Quick navigation: game-only defaults, explicit staff opt-in, no client role gate.
local combat, shell, characters, profile, writes = false, 0, 0, 0, {}
local subscribers, opened, popouts, errors, emitted = {}, {}, {}, {}, {}
local moduleVisible = {}
local ns = {
    modules = {
        transmog = {title='Трансмог', requiredLevel=0, order=500, slash='/nn transmog'},
        appearance = {title='Облики', requiredLevel=0, order=15},
        army = {title='Армия', requiredLevel=1, order=310},
        poi = {title='POI', requiredLevel=2, order=110},
        external = {title='Внешний модуль', requiredLevel=0, order=120, open=true},
    },
    IsModuleVisible = function(id) return moduleVisible[id] == true end,
}
ns.PrintError = function(s)
    assert(type(s) == 'string', 'error details must be presentation strings')
    errors[#errors+1] = s
end
ns.Emit = function(event, ...)
    emitted[#emitted+1] = event
    if subscribers[event] then subscribers[event](...) end
end
ns.Subscribe = function(event, key, fn) subscribers[event] = fn end
ns.ShowModule = function(id) opened[#opened+1] = id; return true end
ns.PopoutModule = function(id) popouts[#popouts+1] = id; return true end
ns.ToggleMainFrame = function() shell = shell + 1 end
ns.CommandDefinitions = {ForOwner=function() return {} end}
local settingsOpened = 0
ns.OpenUISettings = function() settingsOpened = settingsOpened + 1 end
LibStub = function() return {Runtime=ns} end
ns.Util = {}
assert(loadfile(ROOT..'/Addons/NobleNextLib/Core/Util.lua'))()
InCombatLockdown = function() return combat end
ToggleCharacter = function(frame) assert(frame == 'PaperDollFrame'); characters = characters + 1 end
UnitName = function(unit) assert(unit == 'player'); return 'Игрок' end
SendChatMessage = function(...) writes[#writes+1] = {...} end
assert(loadfile(ROOT..'/Addons/NobleNext/Core/QuickActions.lua'))()
assert(NobleNextDB == nil, 'file load must not overwrite pending SavedVariables')

local function ids(all)
    local result = {}
    for _, action in ipairs(all and ns.GetAvailableQuickActions() or ns.GetVisibleQuickActions()) do
        result[action.id] = action
    end
    return result
end

assert(#writes == 0 and shell == 0 and characters == 0, 'registration must not act')

if SCENARIO == 'navigation' then
    NobleNextDB = {ui={}}
    local available = ids(true)
    assert(available.character and available.barbershop and available['module:transmog'])
    assert(available['module:army'] and available['module:army'].requiredLevel == 1)
    assert(available['module:poi'] and available['module:poi'].requiredLevel == 2)
    assert(available['module:army'].visible == false and available['module:poi'].visible == false)
    assert(not available.profile, 'TRP action stays unavailable until its API exists')
    local visible = ids()
    assert(visible.character and visible.barbershop and visible['module:transmog'])
    assert(not visible['module:army'] and not visible['module:poi'], 'staff actions are hidden by default')
    assert(visible.appearance, 'appearance is a player-facing default action')
    assert(visible.profile == nil)
    -- No client role gate: every registered action can be enabled by the user.
    assert(ns.SetQuickActionVisible('module:army', true))
    assert(ns.IsQuickActionVisible('module:army') and ids()['module:army'])
    assert(ns.ExecuteQuickAction('module:poi') and popouts[1] == 'poi',
        'the server, not the client, decides whether a staff module command succeeds')
    assert(ns.ExecuteQuickAction('module:transmog') and popouts[2] == 'transmog')
    assert(ns.ExecuteQuickAction('appearance') and popouts[3] == 'appearance',
        'the appearance action opens the compact mini-window')
    assert(ns.ExecuteQuickAction('barbershop'))
    assert(#writes == 1 and writes[1][1] == '.barbershop' and writes[1][2] == 'WHISPER' and writes[1][4] == 'Игрок')
    combat = true
    assert(ids().barbershop.enabled == false and not ns.ExecuteQuickAction('barbershop') and #writes == 1)
    assert(ns.ExecuteQuickAction('character') and characters == 1)
    combat = false
    TRP3_API = {register={openPageByUnitID=function(id) assert(id == 'self'); profile = profile + 1 end},
        navigation={openMainFrame=function() profile = profile + 1 end}, globals={player_id='self'}}
    assert(ids(true).profile and ns.ExecuteQuickAction('profile') and profile == 2)
    TRP3_API.navigation = nil
    assert(not ns.ExecuteQuickAction('profile') and profile == 2)
    ns.modules.transmog = nil
    assert(not ns.ExecuteQuickAction('module:transmog'))
    local secret = {}; UnitName = function() return secret end
    issecretvalue = function(value) return value == secret end
    assert(not ns.ExecuteQuickAction('barbershop') and #writes == 1)
    local opaque = setmetatable({}, {__tostring=function() error('unsupported detail converted') end})
    for index, detail in ipairs({false, opaque, secret, '', 42, 'Понятная причина'}) do
        local id = 'failure-'..index
        assert(ns.RegisterQuickAction({id=id, title=id, onClick=function() return false, detail end}))
        local ok, reason = ns.ExecuteQuickAction(id)
        assert(not ok and type(reason) == 'string' and reason ~= '' and errors[#errors] == reason)
        if detail == opaque or detail == secret or detail == '' then assert(reason == 'Действие не выполнено.') end
        if detail == 'Понятная причина' then assert(reason == detail) end
    end
    assert(ns.RegisterQuickAction({id='throws', title='throws', onClick=function() error(opaque) end}))
    assert(not ns.ExecuteQuickAction('throws'), 'callback exceptions must stay contained')

elseif SCENARIO == 'popout' then
    NobleNextDB = {ui={}}
    -- Embedded modules must open their compact mini-window immediately; the
    -- full shell with the sidebar is not used for a quick-actions click.
    assert(ns.ExecuteQuickAction('module:poi') and popouts[1] == 'poi' and #opened == 0,
        'a module:<id> click opens PopoutModule, never ShowModule')
    assert(ns.ExecuteQuickAction('module:transmog') and popouts[2] == 'transmog' and #opened == 0,
        'the player-facing transmog click opens the mini-window too')
    -- module.open modules own a real external window and keep the full path.
    assert(ns.ExecuteQuickAction('module:external') and opened[1] == 'external' and #popouts == 2,
        'an external module.open click must keep using ShowModule')
    -- The mini-window API can be absent late in loading: degrade to the shell.
    local popout = ns.PopoutModule
    ns.PopoutModule = nil
    assert(ns.ExecuteQuickAction('module:army') and opened[2] == 'army' and #popouts == 2,
        'without ns.PopoutModule the click falls back to ShowModule')
    -- A refused popout must not lose the click either.
    ns.PopoutModule = function() return false end
    assert(ns.ExecuteQuickAction('module:army') and opened[3] == 'army' and #popouts == 2,
        'a refused popout degrades to ShowModule instead of failing')
    ns.PopoutModule = popout
    assert(ns.ExecuteQuickAction('module:army') and popouts[3] == 'army' and #opened == 3,
        'the restored popout API is used again')
    assert(not ns.ExecuteQuickAction('module:missing'), 'unknown modules cannot be opened')
    assert(#writes == 0, 'opening a module never executes a game command')

elseif SCENARIO == 'ownership' then
    NobleNextDB = {ui={}}
    assert(loadfile(ROOT..'/Addons/NobleNextLib/Core/Extensions.lua'))()
    local dm, gm = {}, {}
    ns.InitializeExtension(dm, 'NobleNextDM', 1)
    ns.InitializeExtension(gm, 'NobleNextGM', 2)
    local count = 0
    local spec = {id='world', title='World', requiredLevel=0, onClick=function() count = count + 1 end}
    assert(gm.RegisterQuickAction(spec) and gm.RegisterQuickAction(spec))
    assert(not dm.RegisterQuickAction(spec), 'another owner cannot replace registration')
    spec.requiredLevel = 0
    spec.onClick = function() error('mutated source spec') end
    assert(ids(true).world and ids(true).world.requiredLevel == 2,
        'extension minimum is retained as the staff marker')
    assert(not ids().world, 'extension quick actions still require an explicit flyout choice')
    assert(ns.SetQuickActionVisible('world', true) and ids().world)
    assert(ns.ExecuteQuickAction('world') and count == 1)
    assert(not ns.RegisterQuickAction({id='module:poi', title='spoof', onClick=function() end}))
    assert(not ns.RegisterQuickAction({id='broken', title='broken', onClick='text'}))
    local current = ids(true).world
    current.requiredLevel = 0
    assert(not ids(true).world.requiredLevel or ids(true).world.requiredLevel == 2,
        'visible snapshots cannot mutate the registry')
    local predicate = function() return false end
    local run = function() error('unavailable action must not execute') end
    local conditional = {id='conditional', title='Conditional', isAvailable=predicate, onClick=run}
    assert(gm.RegisterQuickAction(conditional) and gm.RegisterQuickAction(conditional))
    conditional.isAvailable = nil
    assert(not gm.RegisterQuickAction(conditional), 'removing an existing predicate is a conflicting registration')
    assert(not ids(true).conditional and not ns.ExecuteQuickAction('conditional'))
    conditional.isAvailable = predicate
    assert(gm.RegisterQuickAction(conditional))
    -- DM package: minimum 1 is enough for the default-hidden marker.
    local dmAction = {id='dmwarp', title='DM warp', onClick=function() count = count + 10 end}
    assert(dm.RegisterQuickAction(dmAction))
    assert(ids(true).dmwarp and ids(true).dmwarp.requiredLevel == 1)
    assert(ns.SetQuickActionVisible('dmwarp', true) and ns.ExecuteQuickAction('dmwarp') and count == 11)

elseif SCENARIO == 'selection' then
    assert(not ns.SetQuickActionVisible('character', false) and NobleNextDB == nil,
        'settings cannot initialize SavedVariables before the owner loads them')
    assert(ns.IsQuickActionVisible('character') and not ns.IsQuickActionVisible('missing'))
    assert(NobleNextDB == nil, 'queries must not initialize SavedVariables')
    NobleNextDB = {ui={unrelated='keep', quickActions={version=1, visible={future=true}}}}
    local changed = 0
    ns.LauncherEditMode = {NotifyChanged=function() changed = changed + 1 end}
    emitted = {}
    assert(ns.SetQuickActionVisible('character', false))
    assert(not ns.IsQuickActionVisible('character') and not ids().character)
    assert(ids(true).character and ids(true).character.visible == false,
        'settings retain hidden available actions')
    assert(changed == 1 and #emitted == 1 and emitted[1] == 'QUICK_ACTIONS_CHANGED')
    assert(ns.SetQuickActionVisible('character', false) and changed == 1 and #emitted == 1,
        'same state is a no-op')
    assert(not ns.SetQuickActionVisible('shell', true) and not ns.SetQuickActionVisible('missing', true))
    assert(not ns.SetQuickActionVisible('character', 'false'))
    assert(changed == 1 and NobleNextDB.ui.unrelated == 'keep' and NobleNextDB.ui.quickActions.visible.future == true)
    assert(not ns.IsQuickActionVisible('module:army'), 'staff quick actions start hidden')
    assert(ns.SetQuickActionVisible('module:army', true), 'no client role gate for enabling DM actions')
    assert(ns.IsQuickActionVisible('module:army') and ids()['module:army'])
    local saved = NobleNextDB.ui.quickActions
    assert(loadfile(ROOT..'/Addons/NobleNext/Core/QuickActions.lua'))()
    assert(NobleNextDB.ui.quickActions == saved and not ids().character and ids()['module:army'],
        'reload keeps saved preferences')
    ns.modules.army = nil
    assert(not ids(true)['module:army'] and saved.visible['module:army'] == true)
    ns.modules.army = {title='Армия', requiredLevel=1, order=310}
    assert(ids()['module:army'], 'lazy registration restores the saved item')
    local snapshot = ids(true).character
    snapshot.visible = true
    assert(not ns.IsQuickActionVisible('character'), 'returned metadata cannot mutate saved selection')
    for _, action in ipairs(ns.GetAvailableQuickActions()) do assert(ns.SetQuickActionVisible(action.id, false)) end
    assert(#ns.GetVisibleQuickActions() == 0 and #ns.GetAvailableQuickActions() > 0, 'empty choice stays empty')
    NobleNextDB.ui.quickActions = nil
    ns.modules.phase = {title='Фазы', requiredLevel=1, order=100}
    ns.modules.master = {title='Мастер', requiredLevel=1, order=400}
    ns.modules.gobmover = {title='Объекты', requiredLevel=2, order=200}
    TRP3_API = {register={openPageByUnitID=function() end}, navigation={openMainFrame=function() end},
        globals={player_id='self'}}
    local defaults = ids()
    assert(#ns.GetVisibleQuickActions() == 7 and defaults.character and defaults.profile
        and defaults.barbershop and defaults.collection and defaults.worldsettings
        and defaults['module:transmog'] and defaults.appearance,
        'only player-facing actions are visible by default')
    assert(defaults.appearance.order == 44
        and defaults.appearance.icon == 'Interface\\Icons\\Spell_Nature_Polymorph',
        'appearance keeps its own order and icon in the bar')
    assert(not defaults['module:appearance'],
        'the explicit appearance action replaces the automatic module entry')
    for _, id in ipairs({'module:phase', 'module:master', 'module:gobmover'}) do
        assert(not defaults[id], 'staff action must stay hidden by default: '..id)
        assert(not ns.IsQuickActionVisible(id))
    end
    assert(#writes == 0 and shell == 0 and characters == 0 and profile == 0 and #opened == 0
        and #popouts == 0, 'selection, queries, role changes and reload must never execute actions')

elseif SCENARIO == 'menu' then
    NobleNextDB = {ui={}}
    local items, titles, menuClosed = {}, {}, 0
    local function description()
        local node = {}
        function node:CreateTitle(title) titles[#titles+1] = title end
        function node:CreateDivider() end
        function node:CreateButton(title, callback)
            local child = description()
            child.callback = callback
            items[title] = child
            return child
        end
        function node:CreateCheckbox(title, selected, callback) return self:CreateButton(title, callback) end
        function node:CreateRadio(title, selected, callback) return self:CreateButton(title, callback) end
        function node:SetEnabled(value) self.enabled = value end
        function node:SetTooltip(fn) self.tooltip = fn end
        function node:AddMenuReleasedCallback(fn) self.onReleased = fn end
        return node
    end
    local menu, rootDescription, currentOwner = {}, nil, nil
    local function nativeRelease(proxy)
        rootDescription.onReleased(proxy)
        if proxy == menu then currentOwner = nil end
    end
    MenuUtil = {CreateContextMenu=function(anchor, fn)
        rootDescription = description()
        fn(anchor, rootDescription)
        currentOwner = 'NobleNext'
        return menu
    end}
    Menu = {GetManager=function() return {CloseMenu=function(_, m)
        assert(m == menu)
        menuClosed = menuClosed + 1
        nativeRelease(m)
    end} end}
    UIParent = {}
    AddonCompartmentFrame = {}
    local launcher = {settings=0}
    function launcher:CloseFlyout() end
    function launcher:ToggleFlyout() self.open = true end
    function launcher:OpenSettings() self.settings = self.settings + 1 end
    ns.MinimapLauncher = launcher
    local shift = false
    IsShiftKeyDown = function() return shift end
    local function openMenu()
        for key in pairs(items) do items[key] = nil end
        titles = {}
        assert(ns.OpenQuickContextMenu(UIParent))
    end
    shift = true
    NobleNext_OnAddonCompartmentClick('NobleNext', 'RightButton')
    shift = false
    assert(currentOwner == 'NobleNext' and items['Трансмогрификация'] and items['Характеристики']
        and items['Парикмахерская'] and items['Коллекция объектов'] and items['Настройка мира'])
    assert(not items['Армия'] and not items['POI'], 'staff quick actions are hidden by default')
    assert(items['Настройки NobleNext (разделы и ГМ)'])
    assert(items['Внешний модуль'], 'external modules stay listed in the menu')
    items['Внешний модуль'].callback()
    assert(opened[1] == 'external' and #popouts == 0,
        'external module menu entries keep their own window')
    items['Настройки NobleNext (разделы и ГМ)'].callback()
    assert(settingsOpened == 1, 'menu opens the NobleNext settings page')
    items['Настройки быстрых действий'].callback()
    assert(launcher.settings == 1)
    local sawMaster, sawGm = false, false
    for _, title in ipairs(titles) do
        if title == 'Мастер (ДМ)' then sawMaster = true end
        if title == 'Инструменты мира (ГМ)' then sawGm = true end
    end
    assert(not sawMaster and not sawGm, 'default menu has no staff sections')
    -- Explicit opt-ins surface staff actions: a visible module or a checked action.
    moduleVisible.army = true
    assert(ns.SetQuickActionVisible('module:poi', true))
    openMenu()
    local sawMaster2, sawGm2 = false, false
    for _, title in ipairs(titles) do
        if title == 'Мастер (ДМ)' then sawMaster2 = true end
        if title == 'Инструменты мира (ГМ)' then sawGm2 = true end
    end
    assert(items['Армия'] and items['POI'])
    assert(sawMaster2 and sawGm2, 'visible staff actions are grouped under their section titles')
    items['POI'].callback()
    assert(popouts[1] == 'poi' and #opened == 1 and #writes == 0,
        'menu entries for embedded modules open the compact mini-window')
    moduleVisible.army = false
    assert(ns.SetQuickActionVisible('module:poi', false))
    openMenu()
    assert(not items['Армия'] and not items['POI'], 'hiding staff actions removes them from the menu')
    menuClosed = 0
    nativeRelease({})
    subscribers.QUICK_ACTIONS_CHANGED()
    assert(menuClosed == 1)
    NobleNext_OnAddonCompartmentClick('NobleNext', 'RightButton')
    assert(shell == 1)
    combat = true
    ns.OpenQuickContextMenu(UIParent)
    assert(items['Парикмахерская'].enabled == false and items['Парикмахерская'].tooltip)
    assert(items['Коллекция объектов'].enabled == false and items['Настройка мира'].enabled == false,
        'world tools are disabled in combat')
    nativeRelease(menu)
    currentOwner = 'OtherAddon'
    subscribers.MODULES_VISIBILITY_CHANGED()
    subscribers.QUICK_ACTIONS_CHANGED()
    ns.CloseQuickContextMenu()
    assert(menuClosed == 1 and currentOwner == 'OtherAddon',
        'released proxies must never close a reused foreign menu')

elseif SCENARIO == 'worldobjects' then
    NobleNextDB = {ui={}}
    local function action(id) return ids(true)[id] end
    local collection, worldsettings = action('collection'), action('worldsettings')
    assert(collection and worldsettings, 'both player world tools must be registered')
    assert(collection.title == 'Коллекция объектов' and collection.order == 45
        and collection.icon == 'Interface\\Icons\\INV_Box_01')
    assert(worldsettings.title == 'Настройка мира' and worldsettings.order == 46
        and worldsettings.icon == 'Interface\\Icons\\Trade_Engineering')
    assert(collection.visible and worldsettings.visible, 'player world tools are visible by default')
    assert(collection.staff == false and worldsettings.staff == false, 'world tools are not staff actions')
    -- The collection browser slash command wins over the whisper fallback.
    local issued = 0
    SlashCmdList = {NNCOLLECTION = function() issued = issued + 1 end}
    assert(ns.ExecuteQuickAction('collection') and issued == 1 and #writes == 0)
    -- Without the addon the fixed game command still goes through self-whisper.
    SlashCmdList = nil
    assert(ns.ExecuteQuickAction('collection') and issued == 1 and #writes == 1)
    assert(writes[1][1] == '.collection' and writes[1][2] == 'WHISPER' and writes[1][4] == 'Игрок')
    assert(ns.ExecuteQuickAction('worldsettings') and #writes == 2)
    assert(writes[2][1] == '.worldsettings' and writes[2][2] == 'WHISPER' and writes[2][4] == 'Игрок')
    -- Secret character names must never leak into a whisper.
    local secret = {}
    UnitName = function() return secret end
    issecretvalue = function(value) return value == secret end
    assert(not ns.ExecuteQuickAction('collection') and not ns.ExecuteQuickAction('worldsettings')
        and #writes == 2)
    -- The world settings mode is the active 1500020 player aura.
    assert(ids(true).worldsettings.active == false and ids(true).worldsettings.isActive() == false)
    C_UnitAuras = {GetPlayerAuraBySpellID = function(spellId) assert(spellId == 1500020); return nil end}
    assert(ids(true).worldsettings.isActive() == false and ids(true).worldsettings.active == false)
    C_UnitAuras.GetPlayerAuraBySpellID = function(spellId)
        assert(spellId == 1500020)
        return {spellId = spellId}
    end
    assert(ids(true).worldsettings.isActive() == true and ids(true).worldsettings.active == true)
    C_UnitAuras.GetPlayerAuraBySpellID = function() error('aura API unavailable') end
    assert(ids(true).worldsettings.isActive() == false and ids(true).worldsettings.active == false,
        'throwing aura APIs mean the mode is off, never a broken action')
    C_UnitAuras = nil
    assert(ids(true).worldsettings.isActive() == false)
    -- Both actions are unavailable in combat and send no command.
    combat = true
    local visible = ids()
    assert(visible.collection.enabled == false and visible.worldsettings.enabled == false)
    assert(ids(true).collection.disabledReason and ids(true).worldsettings.disabledReason)
    assert(not ns.ExecuteQuickAction('collection') and not ns.ExecuteQuickAction('worldsettings')
        and #writes == 2)
    combat = false
    issecretvalue = nil
    UnitName = function(unit) assert(unit == 'player'); return 'Игрок' end
    -- The player-facing module is registered without a staff marker.
    local registered
    ns.RegisterModule = function(spec) registered = spec; return spec end
    assert(loadfile(ROOT..'/Addons/NobleNext/Modules/WorldObjects/Init.lua'))('NobleNext', ns)
    assert(registered and registered.id == 'worldobjects' and registered.title == 'Объекты мира')
    assert(registered.group == 'player' and registered.groupLabel == 'Игрок' and registered.order == 25)
    assert((registered.requiredLevel or 0) == 0, 'player world module must not be staff-gated')
    assert(registered.icon == 'Interface\\Icons\\INV_Box_01' and type(registered.init) == 'function')

else
    error(SCENARIO)
end
