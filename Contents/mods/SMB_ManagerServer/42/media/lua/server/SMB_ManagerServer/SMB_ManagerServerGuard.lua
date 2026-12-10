--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerAudit"
require "SMB_ManagerServer/SMB_ManagerServerAdminEvents"

SMBManagerServerGuard = SMBManagerServerGuard or {} -- Server-only guard against unauthorized vanilla client commands.
SMBManagerServerGuard.SCHEMA = 1 -- Guard ledger payload schema.
SMBManagerServerGuard.state = SMBManagerServerGuard.state or {registered = false, sinksInstalled = false, originalGetVehicleById = nil, originalGetPlayerByOnlineID = nil, pending = nil, earlySeen = false, lastDecision = nil, vehicleSinkConsumed = false, playerSinkConsumed = false} -- Installed state, pending decision and one-shot bookkeeping.
local SMB_GUARD_ADMIN_CAPS = {"UseMechanicsCheat", "GeneralCheats"} -- Vehicle admin capability set, evaluated as OR.
local SMB_GUARD_HEALTH_CAPS = {"UseHealthCheat"} -- Health cheat capability.
local SMB_GUARD_WEIGHT_CAPS = {"CanModifyPlayerStatsInThePlayerStatsUI"} -- Player stats capability.
local SMB_GUARD_RULES = { -- Static per-module/command policy; untouched commands return after one lookup.
    vehicle = {
        remove = {rule = "admin_only", capabilities = SMB_GUARD_ADMIN_CAPS},
        fixPart = {rule = "admin_only", capabilities = SMB_GUARD_ADMIN_CAPS},
        setHSV = {rule = "admin_only", capabilities = SMB_GUARD_ADMIN_CAPS},
        setSkinIndex = {rule = "admin_only", capabilities = SMB_GUARD_ADMIN_CAPS},
        setBloodIntensity = {rule = "admin_only", capabilities = SMB_GUARD_ADMIN_CAPS},
        setDoorOpen = {rule = "dead_command", capabilities = SMB_GUARD_ADMIN_CAPS},
        damageWindow = {rule = "dead_command", capabilities = SMB_GUARD_ADMIN_CAPS},
        setTirePressure = {rule = "dead_command", capabilities = SMB_GUARD_ADMIN_CAPS},
        putKeyOnDoor = {rule = "dead_command", capabilities = SMB_GUARD_ADMIN_CAPS}
    },
    player = {
        onHealthCheatCurrentPlayer = {rule = "self_only", selfRequired = true, capabilities = SMB_GUARD_HEALTH_CAPS},
        setWeight = {rule = "admin_only", capabilities = SMB_GUARD_WEIGHT_CAPS},
        onVehicleSleep = {rule = "self_only", selfRequired = true},
        onDropHeavyItem = {rule = "self_only", selfRequired = true}
    }
} -- rule labels the ledger family; capabilities is the OR-set checked by Capable(); selfRequired demands args.id == sender online id.
local SMB_GUARD_OPTION_BY_MODULE = {vehicle = "GuardVehicleCommands", player = "GuardPlayerCommands"} -- Sandbox toggle per guarded module.
local SMB_GUARD_VEHICLE_ARMED_COUNT = 0 -- Fast-path counter for the vehicle sink; zero costs one comparison plus the original call.
local SMB_GUARD_VEHICLE_ARMED_ID = nil -- Target vehicle id armed for the current dispatch.
local SMB_GUARD_PLAYER_ARMED_COUNT = 0 -- Fast-path counter for the player sink; zero costs one comparison plus the original call.
local SMB_GUARD_PLAYER_ARMED_ID = nil -- Target online id armed for the current dispatch.

local function smbGuardReadOption(name)
    local options = getSandboxOptions()
    local option = options and options:getOptionByName("SMB_ManagerServer." .. name)
    if option then
        return option:getValue()
    end
    return nil
end

local function smbGuardBoolean(name, fallback)
    local ok, value = pcall(smbGuardReadOption, name)
    if ok and type(value) == "boolean" then
        return value
    end
    return fallback == true
end

local function smbGuardModuleEnabled(module)
    local optionName = SMB_GUARD_OPTION_BY_MODULE[module]
    if optionName == nil then
        return false
    end
    return smbGuardBoolean(optionName, true)
end

local function smbGuardCapableAny(player, names)
    if names == nil then
        return true
    end
    if type(checkPermissions) ~= "function" or type(Capability) ~= "table" then
        return nil
    end
    local verifiable = false
    for index = 1, #names do
        local capability = Capability[names[index]]
        if capability ~= nil then
            local ok, capable = pcall(checkPermissions, player, capability)
            if ok and type(capable) == "boolean" then
                verifiable = true
                if capable then
                    return true
                end
            end
        end
    end
    if verifiable then
        return false
    end
    return nil
end

local function smbGuardOwnOnlineId(player)
    if player == nil or type(player.getOnlineID) ~= "function" then
        return nil
    end
    local ok, value = pcall(player.getOnlineID, player)
    if not ok then
        return nil
    end
    return tonumber(value)
end

local function smbGuardTargetId(module, args)
    if module == "vehicle" then
        return tonumber(args.vehicle)
    end
    if module == "player" then
        return tonumber(args.id)
    end
    return nil
end

local function smbGuardCapabilityLabel(rule)
    if rule.capabilities == nil then
        return nil
    end
    return table.concat(rule.capabilities, "|")
end

local function smbGuardEvaluate(rule, player, args)
    if rule.selfRequired then
        local ownId = smbGuardOwnOnlineId(player)
        local targetId = tonumber(args.id)
        if ownId == nil or targetId == nil or targetId ~= ownId then
            return "blocked"
        end
    end
    if rule.capabilities ~= nil then
        local capable = smbGuardCapableAny(player, rule.capabilities)
        if capable == nil then
            return "unverifiable"
        end
        if capable == false then
            return "blocked"
        end
    end
    return "allowed"
end

local function smbGuardArm(module, targetId)
    if module == "vehicle" then
        SMB_GUARD_VEHICLE_ARMED_ID = targetId
        SMB_GUARD_VEHICLE_ARMED_COUNT = 1
        SMBManagerServerGuard.state.vehicleSinkConsumed = false
        return true
    end
    if module == "player" then
        SMB_GUARD_PLAYER_ARMED_ID = targetId
        SMB_GUARD_PLAYER_ARMED_COUNT = 1
        SMBManagerServerGuard.state.playerSinkConsumed = false
        return true
    end
    return false
end

local function smbGuardDisarm(module)
    if module == "vehicle" then
        local consumed = SMBManagerServerGuard.state.vehicleSinkConsumed == true
        SMB_GUARD_VEHICLE_ARMED_COUNT = 0
        SMB_GUARD_VEHICLE_ARMED_ID = nil
        return consumed
    end
    if module == "player" then
        local consumed = SMBManagerServerGuard.state.playerSinkConsumed == true
        SMB_GUARD_PLAYER_ARMED_COUNT = 0
        SMB_GUARD_PLAYER_ARMED_ID = nil
        return consumed
    end
    return false
end

local function smbGuardVehicleSink(id)
    if SMB_GUARD_VEHICLE_ARMED_COUNT > 0 and tonumber(id) == SMB_GUARD_VEHICLE_ARMED_ID then
        SMB_GUARD_VEHICLE_ARMED_COUNT = 0
        SMB_GUARD_VEHICLE_ARMED_ID = nil
        SMBManagerServerGuard.state.vehicleSinkConsumed = true
        return nil
    end
    return SMBManagerServerGuard.state.originalGetVehicleById(id)
end

local function smbGuardPlayerSink(id)
    if SMB_GUARD_PLAYER_ARMED_COUNT > 0 and tonumber(id) == SMB_GUARD_PLAYER_ARMED_ID then
        SMB_GUARD_PLAYER_ARMED_COUNT = 0
        SMB_GUARD_PLAYER_ARMED_ID = nil
        SMBManagerServerGuard.state.playerSinkConsumed = true
        return nil
    end
    return SMBManagerServerGuard.state.originalGetPlayerByOnlineID(id)
end

local function smbGuardSubject(character)
    if character == nil or type(SMBManagerServerAdminEvents) ~= "table"
        or type(SMBManagerServerAdminEvents.smbCurrentRecord) ~= "function"
        or type(SMBManagerServerAdminEvents.smbSubjectFromRecord) ~= "function" then
        return nil
    end
    local okRecord, record = pcall(SMBManagerServerAdminEvents.smbCurrentRecord, character)
    if not okRecord or type(record) ~= "table" then
        return nil
    end
    local okSubject, subject = pcall(SMBManagerServerAdminEvents.smbSubjectFromRecord, record)
    return okSubject and type(subject) == "table" and subject or nil
end

local function smbGuardTargetAccountRef(module, targetId)
    if module ~= "player" or targetId == nil then
        return nil
    end
    local original = SMBManagerServerGuard.state.originalGetPlayerByOnlineID
    if type(original) ~= "function" then
        return nil
    end
    local okPlayer, targetPlayer = pcall(original, targetId)
    if not okPlayer or targetPlayer == nil then
        return nil
    end
    local subject = smbGuardSubject(targetPlayer)
    return subject and subject.accountRef or nil
end

local function smbGuardVehicleSqlId(vehicle)
    local ok, value = pcall(vehicle.getSqlId, vehicle)
    return ok and value or nil
end

local function smbGuardVehiclePosition(vehicle)
    local okX, x = pcall(vehicle.getX, vehicle)
    local okY, y = pcall(vehicle.getY, vehicle)
    local okZ, z = pcall(vehicle.getZ, vehicle)
    x = okX and tonumber(x) or nil
    y = okY and tonumber(y) or nil
    z = okZ and tonumber(z) or nil
    if not x or not y or not z then
        return nil
    end
    return {x = math.floor(x), y = math.floor(y), z = math.floor(z)}
end

local function smbGuardVehicleDetail(targetId)
    local original = SMBManagerServerGuard.state.originalGetVehicleById
    if type(original) ~= "function" or targetId == nil then
        return nil, nil
    end
    local ok, vehicle = pcall(original, targetId)
    if not ok or vehicle == nil then
        return nil, nil
    end
    return smbGuardVehicleSqlId(vehicle), smbGuardVehiclePosition(vehicle)
end

local function smbGuardEmit(pending, sinkConsumed)
    local subject = smbGuardSubject(pending.actor)
    local vehicleId, vehicleSqlId, position, targetAccountRef, targetOnlineId = nil, nil, nil, nil, nil
    if pending.module == "vehicle" then
        vehicleId = pending.targetId
        vehicleSqlId, position = smbGuardVehicleDetail(pending.targetId)
    elseif pending.module == "player" then
        targetOnlineId = pending.targetId
        targetAccountRef = smbGuardTargetAccountRef(pending.module, pending.targetId)
    end
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "audit_unavailable")
        return
    end
    local payload = {
        guardSchema = SMBManagerServerGuard.SCHEMA,
        eventKind = "guard.command",
        sensorId = "guard.command",
        authority = "server.guard",
        module = pending.module,
        command = pending.command,
        rule = pending.rule,
        capability = pending.capability,
        actorAccountRef = subject and subject.accountRef or nil,
        actorLoginRef = subject and subject.loginRef or nil,
        actorCharacterRef = subject and subject.characterRef or nil,
        vehicleId = vehicleId,
        vehicleSqlId = vehicleSqlId,
        position = position,
        targetOnlineId = targetOnlineId,
        sinkConsumed = sinkConsumed
    }
    local accepted = SMBManagerServerAudit.smbEmit("guard", "command_blocked", subject and subject.characterRef or nil, payload, {
        target = targetAccountRef,
        result = "denied",
        reason = pending.rule,
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
    SMBManagerServerAdminEvents.smbTouchSensor("guard.command", accepted == true, accepted and nil or "audit_rejected")
end

local function smbGuardInstallSinks()
    local state = SMBManagerServerGuard.state
    if state.sinksInstalled then
        return true
    end
    if type(getVehicleById) ~= "function" or type(getPlayerByOnlineID) ~= "function" then
        return false
    end
    state.originalGetVehicleById = getVehicleById
    state.originalGetPlayerByOnlineID = getPlayerByOnlineID
    getVehicleById = smbGuardVehicleSink
    getPlayerByOnlineID = smbGuardPlayerSink
    state.sinksInstalled = true
    return true
end

function SMBManagerServerGuard.smbEarly(module, command, player, args)
    local state = SMBManagerServerGuard.state
    state.earlySeen = true
    local moduleRules = SMB_GUARD_RULES[module]
    local rule = moduleRules and moduleRules[command]
    if rule == nil then
        return
    end
    if not smbGuardModuleEnabled(module) then
        state.lastDecision = "option_off"
        return
    end
    local safeArgs = type(args) == "table" and args or {}
    local decision = smbGuardEvaluate(rule, player, safeArgs)
    if decision == "allowed" then
        state.lastDecision = "allowed"
        return
    end
    if decision == "unverifiable" then
        state.lastDecision = "unverifiable"
        return
    end
    local targetId = smbGuardTargetId(module, safeArgs)
    state.lastDecision = "blocked"
    if targetId == nil or not smbGuardArm(module, targetId) then
        return
    end
    state.pending = {module = module, command = command, actor = player, rule = rule.rule,
        capability = smbGuardCapabilityLabel(rule), targetId = targetId}
end

function SMBManagerServerGuard.smbLate(module, command, player, args)
    local state = SMBManagerServerGuard.state
    if state.earlySeen then
        state.earlySeen = false
        if not state.orderVerified then
            state.orderVerified = true
            SMBManagerServerAdminEvents.smbTouchSensor("guard.command", true, nil)
        end
    else
        state.orderVerified = false
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "early_listener_missing")
    end
    local pending = state.pending
    if pending == nil then
        return
    end
    state.pending = nil
    local sinkConsumed = smbGuardDisarm(pending.module)
    local ok = pcall(smbGuardEmit, pending, sinkConsumed)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "guard_ledger_error")
    end
end

function SMBManagerServerGuard.smbRegister()
    if SMBManagerServerGuard.state.registered then
        return true
    end
    if type(isServer) ~= "function" or isServer() ~= true then
        SMBManagerServerAdminEvents.smbSetSensorState("guard.command", false, false, "server_authority_required", "none", false)
        return false
    end
    if not Events or not Events.OnClientCommand or type(Events.OnClientCommand.Add) ~= "function" then
        SMBManagerServerAdminEvents.smbSetSensorState("guard.command", false, false, "event_unavailable", "none", false)
        return false
    end
    if not smbGuardInstallSinks() then
        SMBManagerServerAdminEvents.smbSetSensorState("guard.command", false, false, "sink_install_failed", "none", false)
        return false
    end
    Events.OnClientCommand.Add(SMBManagerServerGuard.smbLate)
    SMBManagerServerGuard.state.registered = true
    SMBManagerServerAdminEvents.smbSetSensorState("guard.command", true, true, nil, "partial", false)
    return true
end

SMBManagerServerGuard.smbRegister()
