-- Open feature access. Rights are enforced by the server: the client no longer
-- asks the server for a GM level, never denies a valid requirement and never
-- prints "access not confirmed" diagnostics. Staff packages are still loaded;
-- their UI is hidden by default through NobleNext module visibility settings.
local ns = LibStub("NobleNextLib-1.0").Runtime
if ns.Access then return end
local Access = {}; ns.Access = Access

local LEVEL = 2

-- Keeps the public role surface stable for callers that only read it.
function Access.GetLevel()
    return LEVEL
end

function Access.GetStatus()
    return {
        level = LEVEL,
        source = "open",
        expiresIn = 0,
        reason = "open",
        state = "open",
        checking = false,
        transport = nil,
    }
end

-- Every valid requirement is open. Invalid input stays rejected so call sites
-- that sanitize external data still get a usable boolean.
function Access.Allows(required)
    required = tonumber(required)
    if not required or required ~= required or required == math.huge or required == -math.huge
        or required < 0 or required ~= math.floor(required) then
        return false
    end
    return true
end

-- Network discovery of the old server-confirmed role is gone. These entry points
-- remain as safe no-ops so legacy call sites and slash diagnostics do not error.
function Access.Request()
    return false
end

function Access.Reset()
    return false
end

function Access.Tick()
    return false
end

function Access.Receive()
    return false
end

function Access.ReceiveAccount()
    return false
end
