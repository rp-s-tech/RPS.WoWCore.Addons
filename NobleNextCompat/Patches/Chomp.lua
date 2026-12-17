-- Chomp.NameMergedRealm removes the hyphen in NG-Dev. Keep profile keys
-- intact and use a local character name only at the in-game transport.
local listener = CreateFrame("Frame")
listener:RegisterEvent("PLAYER_LOGIN")
listener:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")
    if not LibStub or not LibStub.GetLibrary then return end
    local chomp = LibStub:GetLibrary("Chomp", true)
    if not chomp then return end

    NobleNextCompat:Apply("ChompLocalWhisper", function()
        local realm = GetRealmName()
        if (issecretvalue and issecretvalue(realm)) or realm ~= "NG-Dev" then return false end
        if chomp.RegionalUniqueNamesEnabled and chomp.RegionalUniqueNamesEnabled() then return false end
        local profiles = { ["TRP3.3"] = true, MSP2 = true, RPB1 = true }
        local function wrap(send)
            return function(prefix, text, kind, target, ...)
                if not (issecretvalue and (issecretvalue(prefix) or issecretvalue(kind) or issecretvalue(target)))
                    and kind == "WHISPER" and profiles[prefix] and type(target) == "string" then
                    target = target:match("^([^-]+)%-NGDev$") or target
                end
                return send(prefix, text, kind, target, ...)
            end
        end
        if type(chomp.SendAddonMessage) ~= "function" or type(chomp.SendAddonMessageLogged) ~= "function" then
            return false
        end
        chomp.SendAddonMessage = wrap(chomp.SendAddonMessage)
        chomp.SendAddonMessageLogged = wrap(chomp.SendAddonMessageLogged)
        return true
    end)
end)
