--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerAudit"
require "SMB_ManagerServer/SMB_ManagerServerAdminEvents"

SMBManagerServerGuardWorld = SMBManagerServerGuardWorld or {} -- Server-only guard v2a against unauthorized vanilla world/trap/farming/campfire/log commands.
SMBManagerServerGuardWorld.SCHEMA = 1 -- Guard ledger payload schema for this module.
SMBManagerServerGuardWorld.state = SMBManagerServerGuardWorld.state or {registered = false, installed = {},
    tentArmed = false, tentX = nil, tentY = nil, tentZ = nil, tentSinkConsumed = false, tentPending = nil,
    fireArmed = false, fireX = nil, fireY = nil, fireZ = nil, fireSinkConsumed = false, firePending = nil,
    smokeArmed = false, smokeX = nil, smokeY = nil, smokeZ = nil, smokeSinkConsumed = false, smokePending = nil,
    explodeArmed = false, explodeX = nil, explodeY = nil, explodeZ = nil, explodeSinkConsumed = false, explodePending = nil,
    triggerRemoteArmed = false, triggerRemoteActor = nil, triggerRemoteRequested = nil, triggerRemoteSinkConsumed = false, triggerRemoteClamped = false,
    stoveArmed = false, stoveX = nil, stoveY = nil, stoveZ = nil, stoveSinkConsumed = false, stovePending = nil,
    originalTentAt = nil, originalStartFire = nil, originalStartSmoke = nil, originalExplode = nil, originalTriggerRemote = nil, originalGetSquare = nil} -- Installed state, one-shot sink bookkeeping and idempotent per-family install flags.
local SMB_GUARD_WORLD_OPTION_NAME = "GuardWorldCommands" -- Single sandbox toggle covering every rule family in this file.
local SMB_GUARD_WORLD_STOVE_MAX_DISTANCE = 6 -- Tiles; a stove toggle farther than this (2D) or more than one z apart is blocked, admin capability included.
local SMB_GUARD_WORLD_DEBUG_CAPS = {"UseDebugContextMenu", "GeneralCheats"} -- Shared by dead trap/campfire commands, campfire setFuel and camping.tentAt.
local SMB_GUARD_WORLD_ANIMAL_ONLY_CAPS = {"AnimalCheats"} -- Trap addAnimalDebug only.
local SMB_GUARD_WORLD_ANIMAL_GENERAL_CAPS = {"AnimalCheats", "GeneralCheats"} -- Feeding trough addFeed/addWater.
local SMB_GUARD_WORLD_FARMING_CAPS = {"UseFarmingCheat", "GeneralCheats"} -- Farming cheat command.
local SMB_GUARD_WORLD_BRUSH_CAPS = {"UseDebugContextMenu", "UseBrushToolManager", "GeneralCheats"} -- Fire/smoke/explosion brush-tool commands.
local SMB_GUARD_WORLD_TRIGGERREMOTE_MAX = 20 -- Clamp ceiling; the largest legitimate vanilla item RemoteRange is 15.
local SMB_GUARD_WORLD_LOG_ALLOWED = {ClientActionLog = true, PerkLog = true} -- Only loggerName values ISLogSystem.sendLog ever sends in vanilla.
local SMB_GUARD_WORLD_LOG_TEXT_MAX_LEN = 2000 -- Sane cap; real logText values are short bracketed fragments.
local SMB_GUARD_WORLD_BRUSH_COMMANDS = {fire = "addFireOnSquare", smoke = "addSmokeOnSquare", explode = "addExplosionOnSquare"} -- Slot name to network command name.
local SMB_GUARD_WORLD_EARLY_MODULES = {"camping", "object", "stove"} -- Modules this file actually guards through the shared early per-module hook path.
local SMB_GUARD_WORLD_TRAP_RULES = {
    remove = {rule = "dead_command", capabilities = SMB_GUARD_WORLD_DEBUG_CAPS},
    removeAnimal = {rule = "dead_command", capabilities = SMB_GUARD_WORLD_DEBUG_CAPS},
    destroy = {rule = "dead_command", capabilities = SMB_GUARD_WORLD_DEBUG_CAPS},
    addBait = {rule = "dead_command", capabilities = SMB_GUARD_WORLD_DEBUG_CAPS},
    removeBait = {rule = "dead_command", capabilities = SMB_GUARD_WORLD_DEBUG_CAPS},
    addAnimalDebug = {rule = "admin_only", capabilities = SMB_GUARD_WORLD_ANIMAL_ONLY_CAPS}
} -- STrapSystemCommands entries wrapped directly; unlisted commands (add, checkTrap) pass through untouched.
local SMB_GUARD_WORLD_FARMING_RULES = {
    cheat = {rule = "admin_only", capabilities = SMB_GUARD_WORLD_FARMING_CAPS}
} -- SFarmingSystemCommands entries wrapped directly; unlisted commands pass through untouched.
local SMB_GUARD_WORLD_CAMPFIRE_RULES = {
    setFuel = {rule = "admin_only", capabilities = SMB_GUARD_WORLD_DEBUG_CAPS},
    addFuel = {rule = "dead_command", capabilities = SMB_GUARD_WORLD_DEBUG_CAPS},
    lightFire = {rule = "dead_command", capabilities = SMB_GUARD_WORLD_DEBUG_CAPS},
    putOutCampfire = {rule = "dead_command", capabilities = SMB_GUARD_WORLD_DEBUG_CAPS},
    removeCampfire = {rule = "dead_command", capabilities = SMB_GUARD_WORLD_DEBUG_CAPS}
} -- Dispatched inside the wrapped global SCampfireSystemCommand function.
local SMB_GUARD_WORLD_FEEDING_RULES = {
    addFeed = {rule = "dead_command", capabilities = SMB_GUARD_WORLD_ANIMAL_GENERAL_CAPS},
    addWater = {rule = "dead_command", capabilities = SMB_GUARD_WORLD_ANIMAL_GENERAL_CAPS}
} -- Dispatched inside the wrapped global SFeedingTroughSystemCommand function.

local function smbGuardWorldReadOption()
    local options = getSandboxOptions()
    local option = options and options:getOptionByName("SMB_ManagerServer." .. SMB_GUARD_WORLD_OPTION_NAME)
    if option then
        return option:getValue()
    end
    return nil
end

local function smbGuardWorldOptionEnabled()
    local ok, value = pcall(smbGuardWorldReadOption)
    if ok and type(value) == "boolean" then
        return value
    end
    return true
end

local function smbGuardWorldCapableAny(player, names)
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

local function smbGuardWorldDecision(player, capabilities)
    if not smbGuardWorldOptionEnabled() then
        return "option_off"
    end
    local capable = smbGuardWorldCapableAny(player, capabilities)
    if capable == nil then
        return "unverifiable"
    end
    if capable == false then
        return "blocked"
    end
    return "allowed"
end

local function smbGuardWorldCapabilityLabel(capabilities)
    if capabilities == nil then
        return nil
    end
    return table.concat(capabilities, "|")
end

local function smbGuardWorldSubject(character)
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

local function smbGuardWorldPositionArgs(args)
    local x, y, z = tonumber(args.x), tonumber(args.y), tonumber(args.z)
    if x == nil or y == nil or z == nil then
        return nil, nil, nil
    end
    return math.floor(x), math.floor(y), math.floor(z)
end

local function smbGuardWorldSquareMatches(sq, x, y, z)
    if sq == nil or x == nil then
        return false
    end
    local okX, sx = pcall(sq.getX, sq)
    local okY, sy = pcall(sq.getY, sq)
    local okZ, sz = pcall(sq.getZ, sq)
    return okX and okY and okZ and math.floor(sx) == x and math.floor(sy) == y and math.floor(sz) == z
end

local function smbGuardWorldPlayerPosition(player)
    if player == nil then
        return nil, nil, nil
    end
    local okX, x = pcall(player.getX, player)
    local okY, y = pcall(player.getY, player)
    local okZ, z = pcall(player.getZ, player)
    if not (okX and okY and okZ) then
        return nil, nil, nil
    end
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if x == nil or y == nil or z == nil then
        return nil, nil, nil
    end
    return math.floor(x), math.floor(y), math.floor(z)
end

local function smbGuardWorldStoveExceeds(px, py, pz, x, y, z)
    local dx, dy = px - x, py - y
    local distance = math.sqrt(dx * dx + dy * dy)
    return distance > SMB_GUARD_WORLD_STOVE_MAX_DISTANCE or math.abs(pz - z) > 1, distance
end

local function smbGuardWorldEmit(pending, sinkConsumed)
    local subject = smbGuardWorldSubject(pending.actor)
    local position = nil
    if pending.x ~= nil and pending.y ~= nil and pending.z ~= nil then
        position = {x = pending.x, y = pending.y, z = pending.z}
    end
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "audit_unavailable")
        return
    end
    local payload = {
        guardSchema = SMBManagerServerGuardWorld.SCHEMA,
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
        position = position,
        requestedRange = pending.requestedRange,
        clampedRange = pending.clampedRange,
        distance = pending.distance,
        sinkConsumed = sinkConsumed
    }
    local accepted = SMBManagerServerAudit.smbEmit("guard", "command_blocked", subject and subject.characterRef or nil, payload, {
        target = nil,
        result = "denied",
        reason = pending.rule,
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
    SMBManagerServerAdminEvents.smbTouchSensor("guard.command", accepted == true, accepted and nil or "audit_rejected")
end

local function smbGuardWorldHandleDirect(moduleLabel, command, rule, player, args)
    local decision = smbGuardWorldDecision(player, rule.capabilities)
    if decision ~= "blocked" then
        return decision
    end
    local safeArgs = type(args) == "table" and args or {}
    local x, y, z = smbGuardWorldPositionArgs(safeArgs)
    local pending = {module = moduleLabel, command = command, actor = player, rule = rule.rule,
        capability = smbGuardWorldCapabilityLabel(rule.capabilities), x = x, y = y, z = z}
    local ok = pcall(smbGuardWorldEmit, pending, true)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "guard_ledger_error")
    end
    return "blocked"
end

local function smbGuardWorldWrapTableEntry(container, key, moduleLabel, rule)
    local original = container[key]
    if type(original) ~= "function" then
        return false
    end
    container[key] = function(player, args)
        if smbGuardWorldHandleDirect(moduleLabel, key, rule, player, args) == "blocked" then
            return
        end
        return original(player, args)
    end
    return true
end

local function smbGuardWorldInstallTraps()
    local state = SMBManagerServerGuardWorld.state
    if state.installed.traps then
        return true
    end
    if type(STrapSystemCommands) ~= "table" then
        return false
    end
    for command, rule in pairs(SMB_GUARD_WORLD_TRAP_RULES) do
        smbGuardWorldWrapTableEntry(STrapSystemCommands, command, "trap", rule)
    end
    state.installed.traps = true
    return true
end

local function smbGuardWorldInstallFarming()
    local state = SMBManagerServerGuardWorld.state
    if state.installed.farming then
        return true
    end
    if type(SFarmingSystemCommands) ~= "table" then
        return false
    end
    for command, rule in pairs(SMB_GUARD_WORLD_FARMING_RULES) do
        smbGuardWorldWrapTableEntry(SFarmingSystemCommands, command, "farming", rule)
    end
    state.installed.farming = true
    return true
end

local function smbGuardWorldInstallCampfire()
    local state = SMBManagerServerGuardWorld.state
    if state.installed.campfire then
        return true
    end
    if type(SCampfireSystemCommand) ~= "function" then
        return false
    end
    local original = SCampfireSystemCommand
    SCampfireSystemCommand = function(command, player, args)
        local rule = SMB_GUARD_WORLD_CAMPFIRE_RULES[command]
        if rule ~= nil and smbGuardWorldHandleDirect("campfire", command, rule, player, args) == "blocked" then
            return
        end
        return original(command, player, args)
    end
    state.installed.campfire = true
    return true
end

local function smbGuardWorldInstallFeedingTrough()
    local state = SMBManagerServerGuardWorld.state
    if state.installed.feedingTrough then
        return true
    end
    if type(SFeedingTroughSystemCommand) ~= "function" then
        return false
    end
    local original = SFeedingTroughSystemCommand
    SFeedingTroughSystemCommand = function(command, player, args)
        local rule = SMB_GUARD_WORLD_FEEDING_RULES[command]
        if rule ~= nil and smbGuardWorldHandleDirect("feedingTrough", command, rule, player, args) == "blocked" then
            return
        end
        return original(command, player, args)
    end
    state.installed.feedingTrough = true
    return true
end

local function smbGuardWorldInstallLog()
    local state = SMBManagerServerGuardWorld.state
    if state.installed.log then
        return true
    end
    if type(ISLogSystem) ~= "table" or type(ISLogSystem.OnClientCommand) ~= "function" then
        return false
    end
    if not Events or not Events.OnClientCommand or type(Events.OnClientCommand.Remove) ~= "function"
            or type(Events.OnClientCommand.Add) ~= "function" then
        return false
    end
    local original = ISLogSystem.OnClientCommand
    Events.OnClientCommand.Remove(original)
    Events.OnClientCommand.Add(function(module, command, player, packet)
        if module ~= "ISLogSystem" then
            return
        end
        local loggerName = type(packet) == "table" and packet.loggerName or nil
        local logText = type(packet) == "table" and packet.logText or nil
        local allowed = command == "writeLog" and loggerName ~= nil and SMB_GUARD_WORLD_LOG_ALLOWED[loggerName] == true
            and type(logText) == "string" and #logText <= SMB_GUARD_WORLD_LOG_TEXT_MAX_LEN
        if not allowed then
            local pending = {module = "ISLogSystem", command = command, actor = player, rule = "log_forgery",
                capability = nil, x = nil, y = nil, z = nil}
            local ok = pcall(smbGuardWorldEmit, pending, true)
            if not ok then
                SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "guard_ledger_error")
            end
            return
        end
        return original(module, command, player, packet)
    end)
    state.installed.log = true
    return true
end

local function smbGuardWorldTentSink(x, y, z)
    local state = SMBManagerServerGuardWorld.state
    if state.tentArmed then
        local nx, ny, nz = tonumber(x), tonumber(y), tonumber(z)
        if nx ~= nil and ny ~= nil and nz ~= nil and math.floor(nx) == state.tentX
                and math.floor(ny) == state.tentY and math.floor(nz) == state.tentZ then
            state.tentArmed = false
            state.tentSinkConsumed = true
            return nil
        end
    end
    return state.originalTentAt(x, y, z)
end

local function smbGuardWorldFireSink(cell, sq, ...)
    local state = SMBManagerServerGuardWorld.state
    if state.fireArmed and smbGuardWorldSquareMatches(sq, state.fireX, state.fireY, state.fireZ) then
        state.fireArmed = false
        state.fireSinkConsumed = true
        return
    end
    return state.originalStartFire(cell, sq, ...)
end

local function smbGuardWorldSmokeSink(cell, sq, ...)
    local state = SMBManagerServerGuardWorld.state
    if state.smokeArmed and smbGuardWorldSquareMatches(sq, state.smokeX, state.smokeY, state.smokeZ) then
        state.smokeArmed = false
        state.smokeSinkConsumed = true
        return
    end
    return state.originalStartSmoke(cell, sq, ...)
end

local function smbGuardWorldExplodeSink(cell, sq, ...)
    local state = SMBManagerServerGuardWorld.state
    if state.explodeArmed and smbGuardWorldSquareMatches(sq, state.explodeX, state.explodeY, state.explodeZ) then
        state.explodeArmed = false
        state.explodeSinkConsumed = true
        return
    end
    return state.originalExplode(cell, sq, ...)
end

local function smbGuardWorldTriggerRemoteSink(player, id, range)
    local state = SMBManagerServerGuardWorld.state
    if state.triggerRemoteArmed then
        state.triggerRemoteArmed = false
        state.triggerRemoteSinkConsumed = true
        local requested = tonumber(range)
        if requested ~= nil and requested > SMB_GUARD_WORLD_TRIGGERREMOTE_MAX then
            state.triggerRemoteClamped = true
            return state.originalTriggerRemote(player, id, SMB_GUARD_WORLD_TRIGGERREMOTE_MAX)
        end
        return state.originalTriggerRemote(player, id, range)
    end
    return state.originalTriggerRemote(player, id, range)
end

local function smbGuardWorldStoveSink(x, y, z)
    local state = SMBManagerServerGuardWorld.state
    if state.stoveArmed then
        local nx, ny, nz = tonumber(x), tonumber(y), tonumber(z)
        if nx ~= nil and ny ~= nil and nz ~= nil and math.floor(nx) == state.stoveX
                and math.floor(ny) == state.stoveY and math.floor(nz) == state.stoveZ then
            state.stoveArmed = false
            state.stoveSinkConsumed = true
            return nil
        end
    end
    return state.originalGetSquare(x, y, z)
end

local function smbGuardWorldInstallCamping()
    local state = SMBManagerServerGuardWorld.state
    if state.installed.camping then
        return true
    end
    if type(camping) ~= "table" or type(camping.tentAt) ~= "function" then
        return false
    end
    state.originalTentAt = camping.tentAt
    camping.tentAt = smbGuardWorldTentSink
    state.installed.camping = true
    return true
end

local function smbGuardWorldInstallFireManager()
    local state = SMBManagerServerGuardWorld.state
    if state.installed.fireManager then
        return true
    end
    if type(IsoFireManager) ~= "table" or type(IsoFireManager.StartFire) ~= "function"
            or type(IsoFireManager.StartSmoke) ~= "function" or type(IsoFireManager.explode) ~= "function" then
        return false
    end
    state.originalStartFire = IsoFireManager.StartFire
    state.originalStartSmoke = IsoFireManager.StartSmoke
    state.originalExplode = IsoFireManager.explode
    IsoFireManager.StartFire = smbGuardWorldFireSink
    IsoFireManager.StartSmoke = smbGuardWorldSmokeSink
    IsoFireManager.explode = smbGuardWorldExplodeSink
    state.installed.fireManager = true
    return true
end

local function smbGuardWorldInstallTrap()
    local state = SMBManagerServerGuardWorld.state
    if state.installed.trapRemote then
        return true
    end
    if type(IsoTrap) ~= "table" or type(IsoTrap.triggerRemote) ~= "function" then
        return false
    end
    state.originalTriggerRemote = IsoTrap.triggerRemote
    IsoTrap.triggerRemote = smbGuardWorldTriggerRemoteSink
    state.installed.trapRemote = true
    return true
end

local function smbGuardWorldInstallStove()
    local state = SMBManagerServerGuardWorld.state
    if state.installed.stove then
        return true
    end
    if type(getSquare) ~= "function" then
        return false
    end
    state.installed.stove = true
    return true
end

local function smbGuardWorldInstallAll()
    local ok = true
    if not smbGuardWorldInstallTraps() then ok = false end
    if not smbGuardWorldInstallFarming() then ok = false end
    if not smbGuardWorldInstallCampfire() then ok = false end
    if not smbGuardWorldInstallFeedingTrough() then ok = false end
    if not smbGuardWorldInstallLog() then ok = false end
    if not smbGuardWorldInstallCamping() then ok = false end
    if not smbGuardWorldInstallFireManager() then ok = false end
    if not smbGuardWorldInstallTrap() then ok = false end
    if not smbGuardWorldInstallStove() then ok = false end
    return ok
end

local function smbGuardWorldOnServerStarted()
    local ok = smbGuardWorldInstallAll()
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "world_install_incomplete")
    end
end

local function smbGuardWorldArmTent(player, args)
    local state = SMBManagerServerGuardWorld.state
    local decision = smbGuardWorldDecision(player, SMB_GUARD_WORLD_DEBUG_CAPS)
    if decision ~= "blocked" then
        return
    end
    local x, y, z = smbGuardWorldPositionArgs(args)
    if x == nil then
        return
    end
    state.tentArmed = true
    state.tentX, state.tentY, state.tentZ = x, y, z
    state.tentSinkConsumed = false
    state.tentPending = {module = "camping", command = "removeTent", actor = player, rule = "dead_command",
        capability = smbGuardWorldCapabilityLabel(SMB_GUARD_WORLD_DEBUG_CAPS), x = x, y = y, z = z}
end

local function smbGuardWorldArmBrush(slot, player, args)
    local state = SMBManagerServerGuardWorld.state
    local decision = smbGuardWorldDecision(player, SMB_GUARD_WORLD_BRUSH_CAPS)
    if decision ~= "blocked" then
        return
    end
    local x, y, z = smbGuardWorldPositionArgs(args)
    if x == nil then
        return
    end
    local pending = {module = "object", command = SMB_GUARD_WORLD_BRUSH_COMMANDS[slot], actor = player, rule = "admin_only",
        capability = smbGuardWorldCapabilityLabel(SMB_GUARD_WORLD_BRUSH_CAPS), x = x, y = y, z = z}
    if slot == "fire" then
        state.fireArmed = true
        state.fireX, state.fireY, state.fireZ = x, y, z
        state.fireSinkConsumed = false
        state.firePending = pending
    elseif slot == "smoke" then
        state.smokeArmed = true
        state.smokeX, state.smokeY, state.smokeZ = x, y, z
        state.smokeSinkConsumed = false
        state.smokePending = pending
    elseif slot == "explode" then
        state.explodeArmed = true
        state.explodeX, state.explodeY, state.explodeZ = x, y, z
        state.explodeSinkConsumed = false
        state.explodePending = pending
    end
end

local function smbGuardWorldArmTriggerRemote(player, args)
    local state = SMBManagerServerGuardWorld.state
    state.triggerRemoteArmed = true
    state.triggerRemoteActor = player
    state.triggerRemoteRequested = tonumber(args.range)
    state.triggerRemoteSinkConsumed = false
    state.triggerRemoteClamped = false
end

local function smbGuardWorldArmStove(player, args)
    local state = SMBManagerServerGuardWorld.state
    if not smbGuardWorldOptionEnabled() then
        return
    end
    local x, y, z = smbGuardWorldPositionArgs(args)
    local blocked, distance = false, nil
    if x == nil then
        blocked = true
    else
        local px, py, pz = smbGuardWorldPlayerPosition(player)
        if px == nil then
            blocked = true
        else
            blocked, distance = smbGuardWorldStoveExceeds(px, py, pz, x, y, z)
        end
    end
    if not blocked then
        return
    end
    if x ~= nil and getSquare ~= smbGuardWorldStoveSink then
        state.originalGetSquare = getSquare
        getSquare = smbGuardWorldStoveSink
    end
    state.stoveArmed = x ~= nil
    state.stoveX, state.stoveY, state.stoveZ = x, y, z
    state.stoveSinkConsumed = false
    state.stovePending = {module = "stove", command = "setOvenParamsAndToggle", actor = player, rule = "stove_distance",
        capability = nil, x = x, y = y, z = z, distance = distance}
end

function SMBManagerServerGuardWorld.smbEarlyHook(module, command, player, args)
    local safeArgs = type(args) == "table" and args or {}
    if module == "camping" and command == "removeTent" then
        smbGuardWorldArmTent(player, safeArgs)
    elseif module == "object" then
        if command == "addFireOnSquare" then
            smbGuardWorldArmBrush("fire", player, safeArgs)
        elseif command == "addSmokeOnSquare" then
            smbGuardWorldArmBrush("smoke", player, safeArgs)
        elseif command == "addExplosionOnSquare" then
            smbGuardWorldArmBrush("explode", player, safeArgs)
        elseif command == "triggerRemote" then
            smbGuardWorldArmTriggerRemote(player, safeArgs)
        end
    elseif module == "stove" and command == "setOvenParamsAndToggle" then
        smbGuardWorldArmStove(player, safeArgs)
    end
end

local function smbGuardWorldFlushTent()
    local state = SMBManagerServerGuardWorld.state
    local pending = state.tentPending
    if pending == nil then
        return
    end
    state.tentPending = nil
    local consumed = state.tentSinkConsumed == true
    state.tentArmed = false
    state.tentSinkConsumed = false
    local ok = pcall(smbGuardWorldEmit, pending, consumed)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "guard_ledger_error")
    end
end

local function smbGuardWorldFlushFire()
    local state = SMBManagerServerGuardWorld.state
    local pending = state.firePending
    if pending == nil then
        return
    end
    state.firePending = nil
    local consumed = state.fireSinkConsumed == true
    state.fireArmed = false
    state.fireSinkConsumed = false
    local ok = pcall(smbGuardWorldEmit, pending, consumed)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "guard_ledger_error")
    end
end

local function smbGuardWorldFlushSmoke()
    local state = SMBManagerServerGuardWorld.state
    local pending = state.smokePending
    if pending == nil then
        return
    end
    state.smokePending = nil
    local consumed = state.smokeSinkConsumed == true
    state.smokeArmed = false
    state.smokeSinkConsumed = false
    local ok = pcall(smbGuardWorldEmit, pending, consumed)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "guard_ledger_error")
    end
end

local function smbGuardWorldFlushExplode()
    local state = SMBManagerServerGuardWorld.state
    local pending = state.explodePending
    if pending == nil then
        return
    end
    state.explodePending = nil
    local consumed = state.explodeSinkConsumed == true
    state.explodeArmed = false
    state.explodeSinkConsumed = false
    local ok = pcall(smbGuardWorldEmit, pending, consumed)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "guard_ledger_error")
    end
end

local function smbGuardWorldFlushTriggerRemote()
    local state = SMBManagerServerGuardWorld.state
    if not state.triggerRemoteSinkConsumed then
        state.triggerRemoteArmed = false
        return
    end
    local clamped = state.triggerRemoteClamped == true
    local actor = state.triggerRemoteActor
    local requested = state.triggerRemoteRequested
    state.triggerRemoteArmed = false
    state.triggerRemoteSinkConsumed = false
    state.triggerRemoteClamped = false
    state.triggerRemoteActor = nil
    state.triggerRemoteRequested = nil
    if not clamped then
        return
    end
    local pending = {module = "object", command = "triggerRemote", actor = actor, rule = "range_clamped",
        capability = nil, x = nil, y = nil, z = nil, requestedRange = requested, clampedRange = SMB_GUARD_WORLD_TRIGGERREMOTE_MAX}
    local ok = pcall(smbGuardWorldEmit, pending, true)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "guard_ledger_error")
    end
end

local function smbGuardWorldFlushStove()
    local state = SMBManagerServerGuardWorld.state
    local pending = state.stovePending
    if pending == nil then
        return
    end
    state.stovePending = nil
    local consumed = state.stoveSinkConsumed == true
    state.stoveArmed = false
    state.stoveSinkConsumed = false
    if getSquare == smbGuardWorldStoveSink and state.originalGetSquare ~= nil then
        getSquare = state.originalGetSquare
    end
    local ok = pcall(smbGuardWorldEmit, pending, consumed)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "guard_ledger_error")
    end
end

function SMBManagerServerGuardWorld.smbLate(module, command, player, args)
    smbGuardWorldFlushTent()
    smbGuardWorldFlushFire()
    smbGuardWorldFlushSmoke()
    smbGuardWorldFlushExplode()
    smbGuardWorldFlushTriggerRemote()
    smbGuardWorldFlushStove()
end

function SMBManagerServerGuardWorld.smbStoveDistanceBlocked(character, square)
    if not smbGuardWorldOptionEnabled() then
        return false
    end
    if character == nil or square == nil then
        return false
    end
    local okX, sx = pcall(square.getX, square)
    local okY, sy = pcall(square.getY, square)
    local okZ, sz = pcall(square.getZ, square)
    if not (okX and okY and okZ) then
        return false
    end
    sx, sy, sz = tonumber(sx), tonumber(sy), tonumber(sz)
    if sx == nil or sy == nil or sz == nil then
        return false
    end
    sx, sy, sz = math.floor(sx), math.floor(sy), math.floor(sz)
    local px, py, pz = smbGuardWorldPlayerPosition(character)
    if px == nil then
        return false
    end
    local exceeded, distance = smbGuardWorldStoveExceeds(px, py, pz, sx, sy, sz)
    if not exceeded then
        return false
    end
    local pending = {module = "timed_action", command = "ISToggleStoveAction", actor = character, rule = "stove_toggle_distance",
        capability = nil, x = sx, y = sy, z = sz, distance = distance}
    local ok = pcall(smbGuardWorldEmit, pending, true)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("guard.command", false, "guard_ledger_error")
    end
    return true
end

local function smbGuardWorldRegisterEarlyHook(moduleName)
    local hooks = SMBManagerServerGuardEarly.worldHooks[moduleName]
    if hooks == nil then
        hooks = {}
        SMBManagerServerGuardEarly.worldHooks[moduleName] = hooks
    end
    for index = 1, #hooks do
        if hooks[index] == SMBManagerServerGuardWorld.smbEarlyHook then
            return
        end
    end
    table.insert(hooks, SMBManagerServerGuardWorld.smbEarlyHook)
end

function SMBManagerServerGuardWorld.smbRegister()
    local state = SMBManagerServerGuardWorld.state
    if state.registered then
        return true
    end
    if type(isServer) ~= "function" or isServer() ~= true then
        return false
    end
    if not Events or not Events.OnClientCommand or type(Events.OnClientCommand.Add) ~= "function" then
        return false
    end
    if type(SMBManagerServerGuardEarly) ~= "table" then
        return false
    end
    SMBManagerServerGuardEarly.worldHooks = SMBManagerServerGuardEarly.worldHooks or {}
    for index = 1, #SMB_GUARD_WORLD_EARLY_MODULES do
        smbGuardWorldRegisterEarlyHook(SMB_GUARD_WORLD_EARLY_MODULES[index])
    end
    Events.OnClientCommand.Add(SMBManagerServerGuardWorld.smbLate)
    state.registered = true
    smbGuardWorldInstallAll()
    if Events.OnServerStarted and type(Events.OnServerStarted.Add) == "function" then
        Events.OnServerStarted.Add(smbGuardWorldOnServerStarted)
    end
    return true
end

SMBManagerServerGuardWorld.smbRegister()
