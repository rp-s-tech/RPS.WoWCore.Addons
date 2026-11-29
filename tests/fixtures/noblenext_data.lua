local cases = {}

local function environment()
    local env = { timers = {}, loaded = {}, calls = 0, combat = false }
    local ns = {}
    _G.NobleNextDB = { sentinel = "saved settings" }
    _G.NobleNextData = nil
    _G.C_Timer = { After = function(_, callback) table.insert(env.timers, callback) end }
    _G.CreateFrame = function()
        return { RegisterEvent = function() end, UnregisterEvent = function() end,
            SetScript = function(_, _, callback) env.event = callback end }
    end
    _G.InCombatLockdown = function() return env.combat end
    _G.debugprofilestop = nil
    _G.C_AddOns = { LoadAddOn = function()
        env.calls = env.calls + 1
        error("A model request must never load another addon")
    end }
    -- Simulate the single LoadOnDemand package: all files compile/register at its first load.
    for line in io.lines(ROOT .. "/Addons/NobleNextDB/NobleNextDB.toc") do
        if line:match("%.lua$") then
            assert(loadfile(ROOT .. "/Addons/NobleNextDB/" .. line))("NobleNextDB", ns)
        end
    end
    env.api = _G.NobleNextData
    function env.tick()
        local fn = table.remove(env.timers, 1)
        assert(fn, "Expected scheduled work")
        fn()
    end
    function env.flush()
        local ticks = 0
        while #env.timers > 0 do
            env.tick()
            ticks = ticks + 1
            assert(ticks < 10000, "Unbounded decode")
        end
        return ticks
    end
    return env
end

function cases.lazy()
    local env = environment()
    assert(NobleNextDB.sentinel == "saved settings")
    assert(env.calls == 0 and env.api.GetCacheStats().sourceModels == 60)
    assert(env.api.GetCacheStats().decodedModels == 0)
    assert(#env.api.GetRaceList() == 30)
    assert(env.api.GetMetadata().build_id == 63534)
    local data
    local lease = env.api.AcquireModel(1, 0, function(value, reason) assert(not reason); data = value end)
    assert(data == nil and env.calls == 0)
    env.tick()
    assert(env.calls == 0 and data == nil, "Expansion must yield before publication")
    assert(env.flush() > 1)
    assert(data.models[0].chr_model_id == 1 and data.models[1] == nil)
    assert(data.models[0].optionsById[10].option_id == 10)
    local option = data.models[0].optionsById[10]
    assert(#option.choices > 0)
    for _, choice in ipairs(option.choices) do
        assert(option.choicesById[choice.choice_id] == choice)
        assert(data.models[0].choicesById[choice.choice_id] == choice)
    end
    for _, requirement in ipairs(data.requirements) do
        if requirement.race_mask_0 then assert(type(requirement.race_mask_0) == "string") end
    end
    lease:Release()
    assert(env.api.GetCacheStats().decodedModels == 0 and env.api.GetCacheStats().sourceModels == 60)
end

function cases.shared()
    local env = environment()
    local first, second, third
    local a = env.api.AcquireModel(1, 0, function(value) first = value end)
    local b = env.api.AcquireModel(1, 0, function(value) second = value end)
    env.flush()
    assert(first and first == second and env.calls == 0)
    a:Release()
    assert(env.api.GetCacheStats().decodedModels == 1)
    b:Release()
    assert(env.api.GetCacheStats().decodedModels == 0)
    local c = env.api.AcquireModel(1, 0, function(value) third = value end)
    env.flush()
    assert(third and third ~= first and env.calls == 0)
    c:Release()
    c:Release()
    assert(env.api.GetCacheStats().leases == 0)
end

function cases.collection()
    local env = environment()
    local weak = setmetatable({}, { __mode = "v" })
    local data
    local lease = env.api.AcquireModel(1, 0, function(value) data = value end)
    env.flush()
    weak[1], weak[2], weak[3] = data, data.models[0], data.models[0].options[1]
    assert(weak[1] and weak[2] and weak[3])
    data = nil
    lease:Release()
    env.flush()
    collectgarbage("collect")
    collectgarbage("collect")
    assert(not weak[1] and not weak[2] and not weak[3], "Expanded tables must be collectible after final release")
    assert(env.api.GetCacheStats().sourceModels == 60)
end

function cases.sex_isolation()
    local env = environment()
    local male, female
    local a = env.api.AcquireModel(1, 0, function(value) male = value end)
    local b = env.api.AcquireModel(1, 1, function(value) female = value end)
    env.flush()
    assert(male.models[0].chr_model_id == 1 and male.models[1] == nil)
    assert(female.models[1].chr_model_id == 2 and female.models[0] == nil)
    assert(env.api.GetCacheStats().decodedModels == 2)
    a:Release()
    assert(env.api.GetCacheStats().decodedModels == 1)
    b:Release()
    assert(env.api.GetCacheStats().decodedModels == 0 and env.calls == 0)
end

function cases.cancel()
    local env = environment()
    local called = false
    local a = env.api.AcquireModel(1, 0, function() called = true end)
    a:Release()
    env.flush()
    assert(not called and env.calls == 0)
    a = env.api.AcquireModel(1, 0, function() called = true end)
    env.tick()
    a:Release()
    local result
    local b = env.api.AcquireModel(2, 0, function(value) result = value end)
    env.flush()
    assert(not called and result.race_id == 2)
    b:Release()
    assert(env.api.GetCacheStats().pendingModels == 0 and env.api.GetCacheStats().decodedModels == 0)
end

function cases.combat()
    local env = environment()
    env.combat = true
    local data
    local lease = env.api.AcquireModel(1, 0, function(value) data = value end)
    env.flush()
    assert(env.calls == 0 and not data)
    env.combat = false
    env.event()
    env.flush()
    assert(data and env.calls == 0)
    lease:Release()
end

function cases.errors()
    local env = environment()
    local reason
    local lease = env.api.AcquireModel(1, 2, function(data, value) assert(not data); reason = value end)
    env.flush()
    assert(reason == "unknown_model")
    lease:Release()
    lease = env.api.AcquireModel(999999, 0, function(data, value) assert(not data); reason = value end)
    env.flush()
    assert(reason == "unknown_race")
    lease:Release()
    assert(env.api.GetCacheStats().leases == 0)
    local checksum = env.api.GetMetadata().package_checksum
    assert(not pcall(env.api.RegisterModel, 1, 0, 123, checksum, function() end))
    assert(not pcall(env.api.RegisterModel, 1, 0, 63534, "incorrect checksum", function() end))
    assert(not pcall(env.api.RegisterModel, 86, 0, 63534, checksum, function() end))
    env.api.RegisterModel(1, 0, 63534, checksum, function(emit) emit("unknown", {}) end)
    lease = env.api.AcquireModel(1, 0, function(data, value) assert(not data); reason = value end)
    env.flush()
    assert(reason == "invalid_catalog")
    lease:Release()
end

local function requirementData()
    local model = { playable_race_bit = 0, optionsById = {}, choicesById = {} }
    local function option(id, req, choiceIds)
        local row = { option_id = id, requirement_id = req, choicesById = {} }
        model.optionsById[id] = row
        for _, choiceId in ipairs(choiceIds) do
            local choice = { option_id = id, choice_id = choiceId, requirement_id = 0 }
            row.choicesById[choiceId], model.choicesById[choiceId] = choice, choice
        end
    end
    option(431, 1, {8000, 8001, 8002})
    option(432, 2, {8100})
    option(433, 999, {8300})
    option(440, 0, {8200})
    return { build_id = 63534, race_id = 1, models = {[0] = model},
        requirementsById = {
            [1] = { requirement_type = 1, class_mask = 1, race_mask_0 = "1", race_mask_1 = "0" },
            [2] = { requirement_type = 3, class_mask = 0, race_mask_0 = "0", race_mask_1 = "0" },
        }, requiredChoicesByRequirement = {[2] = {8001, 8002, 8200}} }, model
end

function cases.requirements()
    local api = environment().api
    local data, model = requirementData()
    local selected = {[431] = 8001, [440] = 8200}
    assert(api.EvaluateOption(data, 0, 431, 1, selected) == true)
    local available, reason = api.EvaluateOption(data, 0, 431, 2, selected)
    assert(available == false and reason == "class_required")
    assert(api.EvaluateOption(data, 0, 431, nil, selected) == nil)
    assert(api.EvaluateOption(data, 0, 431, 0, selected) == false)
    assert(api.EvaluateOption(data, 0, 431, 33, selected) == false)
    data.race_id, model.playable_race_bit = 2, 1
    available, reason = api.EvaluateOption(data, 0, 431, 1, selected)
    assert(available == false and reason == "race_required")
    data.race_id, model.playable_race_bit = 1, 0
    assert(api.EvaluateOption(data, 0, 432, nil, selected) == true)
    selected[431] = 8002 -- OR choices in the same required option.
    assert(api.EvaluateOption(data, 0, 432, nil, selected) == true)
    selected[440] = nil -- AND between two different required options.
    available, reason = api.EvaluateOption(data, 0, 432, nil, selected)
    assert(available == false and reason == "choice_required")
    selected = {[999] = 8001, [440] = 8200}
    assert(api.EvaluateOption(data, 0, 432, nil, selected) == false)
    assert(api.EvaluateOption(data, 0, 432, nil, nil) == nil)
    assert(api.EvaluateOption(data, 0, 433, 1, selected) == nil)
    data.requiredChoicesByRequirement[2] = {999999} -- Foreign/missing model dependency cannot be guessed.
    assert(api.EvaluateOption(data, 0, 432, 1, selected) == nil)
    model.optionsById[440].choicesById[8200].requirement_id = 1
    assert(api.EvaluateChoice(data, 0, 440, 8200, 2, selected) == false)
    assert(api.EvaluateChoice(data, 0, 440, 8200, 1, selected) == true)
    assert(api.EvaluateChoice(data, 0, 431, 8200, 1, selected) == nil)
    assert(api.EvaluateOption(data, 1, 431, 1, selected) == nil)
    assert(api.EvaluateOption(data, 0, 999, 1, selected) == nil)
end

function cases.masks_and_flags()
    local api = environment().api
    local data, model = requirementData()
    local req = data.requirementsById[1]
    req.requirement_type = 2 -- HasRequirements is not set: masks/dependencies are ignored natively.
    assert(api.EvaluateOption(data, 0, 431, nil, nil) == true)
    req.requirement_type, req.class_mask = 1, -2147483648
    assert(api.EvaluateOption(data, 0, 431, 32, {}) == true)
    assert(api.EvaluateOption(data, 0, 431, 31, {}) == false)
    req.class_mask, req.race_mask_0 = 0, "-2147483648"
    data.race_id, model.playable_race_bit = 32, 31
    assert(api.EvaluateOption(data, 0, 431, nil, {}) == true)
    req.race_mask_0 = "2048"
    data.race_id, model.playable_race_bit = 34, 11
    assert(api.EvaluateOption(data, 0, 431, nil, {}) == true)
    model.playable_race_bit = 33 -- Data and native mapping disagree.
    assert(api.EvaluateOption(data, 0, 431, nil, {}) == nil)
    data.race_id, model.playable_race_bit = 99, 5
    assert(api.EvaluateOption(data, 0, 431, nil, {}) == nil)
    req.race_mask_0, req.race_mask_1 = "-1", "-1"
    req.achievement_id, req.quest_id, req.item_modified_appearance_id, req.region_group_mask = 1, 2, 3, 4
    assert(api.EvaluateOption(data, 0, 431, nil, {}) == true)
    model.optionsById[440].choicesById[8200].visual_requirement_id = 99999
    assert(api.EvaluateChoice(data, 0, 440, 8200, nil, {}) == true)
    req.race_mask_0 = "9007199254740993" -- Not a signed/unsigned 32-bit chunk.
    assert(api.EvaluateOption(data, 0, 431, nil, {}) == nil)
    req.race_mask_0 = nil
    assert(api.EvaluateOption(data, 0, 431, nil, {}) == nil)
    data.build_id = 1
    assert(api.EvaluateOption(data, 0, 440, nil, {}) == nil)
end

return cases
