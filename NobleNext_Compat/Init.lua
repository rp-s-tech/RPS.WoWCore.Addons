-- NobleNext_Compat/Init.lua
--
-- Non-invasive 12.1.5 runtime compatibility layer for upstream third-party
-- addons. Vendored originals (Addons/MogIt, Addons/HereBeDragons and the
-- libraries embedded in them) are shipped byte-identical to upstream; every
-- 12.1.5 fix is applied at runtime from this addon instead of editing vendor
-- sources.
--
-- The namespace is published as _G.NobleNextCompat so other NobleNext packages
-- (and the Lua tests) can inspect which patches were actually applied:
--
--   NobleNextCompat.Applied["GetItemLinkFromSource"] == true
--
-- Nothing here touches game state at load time: patches live in Patches/*.lua,
-- each one guards its own prerequisites and silently skips when the target
-- addon is absent.

local ADDON_NAME, addonNamespace = ...

local compat = _G.NobleNextCompat
if type(compat) ~= "table" then
    compat = {}
    _G.NobleNextCompat = compat
end

compat.addonName = ADDON_NAME or "NobleNext_Compat"
compat.Version = "0.3.182"
compat.Applied = type(compat.Applied) == "table" and compat.Applied or {}
compat.Failed = type(compat.Failed) == "table" and compat.Failed or {}
compat.namespace = addonNamespace

--- Record that the named runtime patch has been applied.
function compat:MarkApplied(name)
    if type(name) == "string" then
        self.Applied[name] = true
        self.Failed[name] = nil
        return true
    end
    return false
end

--- True when the named patch has been applied in this session.
function compat:IsApplied(name)
    return type(name) == "string" and self.Applied[name] == true
end

--- Apply a named patch exactly once.
--
-- ``patch`` runs under pcall so one unsupported client API cannot break the
-- remaining patches. It returns a truthy value on success or ``false`` when
-- its prerequisite addon/API is absent. The outcome is stored in
-- ``compat.Applied`` (success) or ``compat.Failed`` (error / unsupported).
function compat:Apply(name, patch)
    if type(name) ~= "string" or type(patch) ~= "function" then
        return "invalid"
    end
    if self.Applied[name] then
        return "already-applied"
    end
    local ok, result = pcall(patch)
    if not ok then
        self.Failed[name] = tostring(result)
        return "failed"
    end
    if result == false or result == nil then
        self.Failed[name] = self.Failed[name] or "prerequisite unavailable"
        return "skipped"
    end
    self.Applied[name] = true
    self.Failed[name] = nil
    return "applied"
end
