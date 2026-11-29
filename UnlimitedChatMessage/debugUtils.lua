local addonName, UCM = ...

function UCM:DLAPI_DebugPrint(text)
    if DLAPI then
        if (type(text) == "table") then
            DLAPI.DebugLog(addonName, "is a table...")
            DLAPI.DebugLog(addonName, text)

            for key, value in pairs(text) do
                DLAPI.DebugLog(addonName, string.format("\"%s\":%s", key, tostring(value)))
            end
        else
            DLAPI.DebugLog(addonName, text)
        end
    end
end

