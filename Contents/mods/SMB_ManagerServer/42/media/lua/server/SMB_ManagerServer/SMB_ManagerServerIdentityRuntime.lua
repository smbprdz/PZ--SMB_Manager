--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServer = SMBManagerServer or {} -- Server live-operations namespace.
SMBManagerServer.identityRuntimeReady = SMBManagerServer.identityRuntimeReady or false -- Exact SteamID64 bridge state.
SMBManagerServer.identityRuntimeReason = SMBManagerServer.identityRuntimeReason or "not_started" -- Bounded activation result.

local SMB_MANAGER_SERVER_IDENTITY_MODULE_SOURCE = "SMB_ManagerServer-server" -- Auditable activation source.
local SMB_MANAGER_SERVER_JAVA_KEY = "SMB_ManagerServerJava" -- Global mod data key: tells clients whether the Java part acts on this server.
local SMB_MANAGER_SERVER_JAVA_GROUPS = {"moderacao", "inventario", "mundo", "veiculo"} -- Hook groups the Java part reports.
local SMB_ManagerServerJavaLast = nil -- Last published "ready|reason" pair.

function SMBManagerServer.smbEnableIdentityRuntime()
    if type(smbManagerServerLigar) ~= "function" then
        SMBManagerServer.identityRuntimeReady = false
        SMBManagerServer.identityRuntimeReason = "runtime_gate_unavailable"
        return false, SMBManagerServer.identityRuntimeReason
    end
    local accepted, current = pcall(
        smbManagerServerLigar,
        true,
        SMB_MANAGER_SERVER_IDENTITY_MODULE_SOURCE
    )
    if not accepted then
        SMBManagerServer.identityRuntimeReady = false
        SMBManagerServer.identityRuntimeReason = "runtime_activation_failed"
        return false, SMBManagerServer.identityRuntimeReason
    end
    if current ~= true then
        SMBManagerServer.identityRuntimeReady = false
        SMBManagerServer.identityRuntimeReason = "runtime_activation_rejected"
        return false, SMBManagerServer.identityRuntimeReason
    end
    if type(smbManagerServerSteamId) ~= "function" then
        SMBManagerServer.identityRuntimeReady = false
        SMBManagerServer.identityRuntimeReason = "identity_bridge_unavailable"
        return false, SMBManagerServer.identityRuntimeReason
    end
    SMBManagerServer.identityRuntimeReady = true
    SMBManagerServer.identityRuntimeReason = "ready"
    return true, SMBManagerServer.identityRuntimeReason
end

function SMBManagerServer.smbJavaState()
    if type(smbManagerServerEntradaEstado) ~= "function" then
        return false, "sem_java"
    end
    local accepted, state = pcall(smbManagerServerEntradaEstado)
    if not accepted or type(state) ~= "string" then
        return false, "sem_java"
    end
    if string.match(state, "ativo=([^;]*)") ~= "true" then
        return false, string.match(state, "motivo=([^;]*)") or "inativo"
    end
    if string.match(state, "motivo=([^;]*)") == "patches_parados" then
        return false, "patches_parados"
    end
    for _, group in ipairs(SMB_MANAGER_SERVER_JAVA_GROUPS) do
        if string.match(state, ";" .. group .. "=([^;]*)") ~= "true" then
            return false, "alvo_" .. group
        end
    end
    return true, "ready"
end

function SMBManagerServer.smbPublishJavaState()
    if type(ModData) ~= "table" or type(ModData.getOrCreate) ~= "function" then
        return
    end
    local ready, reason = SMBManagerServer.smbJavaState()
    local mark = tostring(ready) .. "|" .. reason
    if mark == SMB_ManagerServerJavaLast then
        return
    end
    SMB_ManagerServerJavaLast = mark
    local data = ModData.getOrCreate(SMB_MANAGER_SERVER_JAVA_KEY)
    data.ready = ready
    data.reason = reason
    if type(ModData.transmit) == "function" then
        ModData.transmit(SMB_MANAGER_SERVER_JAVA_KEY)
    end
    if not ready then
        print("SMB Manager Server: java part not acting reason=" .. reason .. ".")
    end
end

function SMBManagerServer.smbOnIdentityRuntimeServerStarted()
    local ready, reason = SMBManagerServer.smbEnableIdentityRuntime()
    print("SMB Manager Server: identity runtime ready=" .. tostring(ready) .. " reason=" .. tostring(reason) .. ".")
    SMBManagerServer.smbPublishJavaState()
end

if type(isServer) == "function" and isServer() and Events and Events.OnServerStarted and Events.OnServerStarted.Add then
    Events.OnServerStarted.Add(SMBManagerServer.smbOnIdentityRuntimeServerStarted)
    if Events.EveryOneMinute and Events.EveryOneMinute.Add then
        Events.EveryOneMinute.Add(SMBManagerServer.smbPublishJavaState)
    end
end
