--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerGuardEarly = SMBManagerServerGuardEarly or {} -- Shared hook registry consumed by this file's dispatcher.
SMBManagerServerGuardEarly.worldHooks = SMBManagerServerGuardEarly.worldHooks or {} -- Functions(module, command, player, args) registered by server-side world guards.

local function smbGuardEarlyDispatch(module, command, player, args)
    local guard = SMBManagerServerGuard
    if type(guard) ~= "table" or type(guard.smbEarly) ~= "function" then
        if type(guard) == "table" and type(guard.state) == "table" then
            guard.state.earlyDispatchFailure = "guard_unavailable"
        end
    else
        local ok = pcall(guard.smbEarly, module, command, player, args)
        if not ok and type(guard.state) == "table" then
            guard.state.earlyDispatchFailure = "smbEarly_error"
        end
    end
    local hooks = SMBManagerServerGuardEarly.worldHooks[module]
    if hooks ~= nil then
        for index = 1, #hooks do
            pcall(hooks[index], module, command, player, args)
        end
    end
end

if type(isServer) == "function" and isServer() == true then
    if Events and Events.OnClientCommand and type(Events.OnClientCommand.Add) == "function" then
        Events.OnClientCommand.Add(smbGuardEarlyDispatch)
    end
end
