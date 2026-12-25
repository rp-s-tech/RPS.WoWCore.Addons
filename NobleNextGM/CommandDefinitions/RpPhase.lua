-- GM-only additions to the shared phase family; no duplicate DM definitions.
local _, ns = ...
local phaseId = { name = "phaseId", type = "string", required = true }
for _, root in ipairs({ "npc", "gobject" }) do
    for _, mode in ipairs({ "phase", "layer" }) do
        local phase = mode == "phase"
        ns.CommandDefinitions.RegisterMany({ {
            path = { root, "set", "rps", mode },
            syntax = "." .. root .. " set rps " .. mode .. " <add / set / del> <GUID> " .. (phase and "<ID фазы>" or "<1 2 ...>"),
            description = phase and "Одна RP-фаза. add назначает, set переносит, del снимает. У группы объектов меняется фаза всей группы."
                or "Слои спавна по GUID. set 12345 1 2 назначает спавну 12345 слои 1 и 2.",
            args = {
                { name = "action", type = "choice", required = true, choices = { "add", "set", "del" } },
                { name = "spawnId", type = "string", required = true },
                phase and phaseId or { name = "layers", type = "string", required = true },
            },
            destructive = "db", console = false, responseMode = "system",
        } })
    end
end
ns.CommandDefinitions.RegisterMany({
    {
        path = { "rps", "phase", "reload" },
        syntax = ".rps phase reload",
        description = "Перезагрузить server cache RP phases.",
        args = {}, destructive = false, console = false, responseMode = "system",
    },
})
