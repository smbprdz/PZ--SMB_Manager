--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerAudit"
require "SMB_ManagerServer/SMB_ManagerServerAdminEvents"

SMBManagerServerAccessAudit = SMBManagerServerAccessAudit or {} -- Server-only access and break-in collector.
SMBManagerServerAccessAudit.SCHEMA = 1 -- Access event schema.
SMBManagerServerAccessAudit.HIT_WINDOW_MS = 60000 -- Melee hits on one object merge into one event inside this window.
SMBManagerServerAccessAudit.MAX_HIT_ROWS = 256 -- Bounded open hit aggregations.
SMBManagerServerAccessAudit.BASE_BUCKET = 16 -- Tile span of one base-area index bucket.
SMBManagerServerAccessAudit.state = SMBManagerServerAccessAudit.state or {originals = {}, wrapped = {}, hits = {}, hitOrder = {}, registered = false, baseIndex = nil} -- Wrapped originals, open hit aggregations and the base-area bucket index.
local SMB_ACCESS_NO_SAFEHOUSE = {inSafehouse = false} -- Shared read-only result outside safehouses; never mutated by callers.
local SMB_ACCESS_HOUSE_ACTIONS = {} -- House timed action wrappers: door, padlock, barricade and window.
local SMB_ACCESS_VEHICLE_ACTIONS = {} -- Vehicle timed action wrappers: locks, hotwire, engine, doors and windows.
local SMB_ACCESS_CHEAT_COMMANDS = {setPartCondition = true, getKey = true, repair = true, setRust = true, repairPart = true, cheatHotwire = true, setAlarmed = true, remove = true} -- Vehicle admin commands observed for audit.

local function smbAccessSubject(character)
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

local function smbAccessPosition(target)
    if target == nil then
        return nil
    end
    local square = target
    if type(target.getSquare) == "function" then
        local okSquare, value = pcall(target.getSquare, target)
        square = okSquare and value or nil
    end
    if square == nil then
        return nil
    end
    local okX, x = pcall(square.getX, square)
    local okY, y = pcall(square.getY, square)
    local okZ, z = pcall(square.getZ, square)
    if not (okX and okY and okZ) then
        return nil
    end
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if x == nil or y == nil or z == nil then
        return nil
    end
    return {x = math.floor(x), y = math.floor(y), z = math.floor(z)}
end

local function smbAccessPositionKey(position)
    return tostring(position.x) .. ":" .. tostring(position.y) .. ":" .. tostring(position.z)
end

local function smbAccessSafehouse(square, character)
    if square == nil or type(SafeHouse) ~= "table" or type(SafeHouse.isSafeHouse) ~= "function" then
        return SMB_ACCESS_NO_SAFEHOUSE
    end
    local okSafe, safe = pcall(SafeHouse.isSafeHouse, square, nil, false)
    if not okSafe or safe == nil then
        return SMB_ACCESS_NO_SAFEHOUSE
    end
    local actorAllowed = nil
    if character ~= nil and type(safe.playerAllowed) == "function" then
        local okAllowed, allowed = pcall(safe.playerAllowed, safe, character)
        if okAllowed and type(allowed) == "boolean" then
            actorAllowed = allowed
        end
    end
    return {inSafehouse = true, actorAllowed = actorAllowed, safe = safe}
end

local function smbAccessSafehouseOwnerRef(safehouse)
    if type(safehouse) ~= "table" or safehouse.safe == nil or type(safehouse.safe.getOwner) ~= "function" then
        return nil
    end
    local okOwner, owner = pcall(safehouse.safe.getOwner, safehouse.safe)
    if not okOwner or type(owner) ~= "string" or owner == ""
        or type(SMBManagerServerPlayerHistory) ~= "table"
        or type(SMBManagerServerPlayerHistory.smbAccountRefFor) ~= "function" then
        return nil
    end
    local okRef, ref = pcall(SMBManagerServerPlayerHistory.smbAccountRefFor, owner)
    if okRef and SMBManagerServerPlayerIdentity.smbValidRef(ref, "acct") then
        return ref
    end
    return nil
end

local function smbAccessHasKey(character, keyId)
    local numericKeyId = tonumber(keyId)
    if character == nil or numericKeyId == nil or numericKeyId < 0 then
        return nil
    end
    if type(character.getInventory) ~= "function" then
        return nil
    end
    local okInventory, inventory = pcall(character.getInventory, character)
    if not okInventory or inventory == nil or type(inventory.haveThisKeyId) ~= "function" then
        return nil
    end
    local ok, item = pcall(inventory.haveThisKeyId, inventory, numericKeyId)
    if not ok then
        return nil
    end
    return item ~= nil and item ~= false
end

local function smbAccessLockState(object, primaryMethod, fallbackMethod)
    if object == nil then
        return nil
    end
    if primaryMethod ~= nil and type(object[primaryMethod]) == "function" then
        local ok, value = pcall(object[primaryMethod], object)
        if ok and type(value) == "boolean" then
            return value
        end
    end
    if fallbackMethod ~= nil and type(object[fallbackMethod]) == "function" then
        local ok, value = pcall(object[fallbackMethod], object)
        if ok and type(value) == "boolean" then
            return value
        end
    end
    return nil
end

local function smbAccessVehicleClaimId(vehicle)
    if vehicle == nil or type(SMBManagerServerClaimsRegistry) ~= "table" or type(SMBManagerServerClaimsRegistry.smbReadVehicleMarker) ~= "function" then
        return nil
    end
    local okMarker, marker = pcall(SMBManagerServerClaimsRegistry.smbReadVehicleMarker, vehicle)
    if not okMarker or type(marker) ~= "string" then
        return nil
    end
    local prefix = SMBManagerServerClaimsRegistry.VEHICLE_MARKER_PREFIX
    if type(prefix) ~= "string" or #prefix == 0 or string.sub(marker, 1, #prefix) ~= prefix then
        return nil
    end
    local extracted = string.sub(marker, #prefix + 1)
    if extracted == "" then
        return nil
    end
    return extracted
end

local function smbAccessVehicleAsset(vehicle)
    if vehicle == nil or type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbClaimsVehicleCandidate) ~= "function"
        or type(SMBManagerServerPlayerHistory) ~= "table" or type(SMBManagerServerPlayerHistory.smbAssetRef) ~= "function" then
        return nil, nil, nil
    end
    local okWorld, world = pcall(getCurrentSaveName)
    local okSqlId, sqlId = pcall(vehicle.getSqlId, vehicle)
    local okScript, script = pcall(vehicle.getScriptName, vehicle)
    local okX, x = pcall(vehicle.getX, vehicle)
    local okY, y = pcall(vehicle.getY, vehicle)
    local okZ, z = pcall(vehicle.getZ, vehicle)
    local okId, vehicleId = pcall(vehicle.getId, vehicle)
    local assetRef = nil
    if okSqlId and okScript and okX and okY and okZ and okId then
        local input = {worldName = okWorld and world or nil, sqlId = sqlId, script = script,
            x = math.floor(tonumber(x) or 0), y = math.floor(tonumber(y) or 0), z = math.floor(tonumber(z) or 0),
            vehicleId = vehicleId}
        local okCandidate, candidate = pcall(SMBManagerServer.smbClaimsVehicleCandidate, input)
        if okCandidate and type(candidate) == "table" and candidate.key ~= nil then
            local okRef, ref = pcall(SMBManagerServerPlayerHistory.smbAssetRef, "vehicle", candidate.key)
            if okRef and SMBManagerServerPlayerIdentity.smbValidRef(ref, "asset") then
                assetRef = ref
            end
        end
    end
    local claimId = smbAccessVehicleClaimId(vehicle)
    return assetRef, claimId, okScript and script or nil
end

local function smbAccessVehicleSqlId(vehicle)
    if vehicle == nil or type(vehicle.getSqlId) ~= "function" then
        return nil
    end
    local ok, value = pcall(vehicle.getSqlId, vehicle)
    return ok and tonumber(value) or nil
end

local function smbAccessClaimOwnerRef(claimId)
    if type(claimId) ~= "string" or claimId == ""
        or type(SMBManagerServerClaimsRegistry) ~= "table"
        or type(SMBManagerServerClaimsRegistry.state) ~= "table"
        or type(SMBManagerServerClaimsRegistry.state.claims) ~= "table" then
        return nil
    end
    local claim = SMBManagerServerClaimsRegistry.state.claims[claimId]
    return type(claim) == "table" and claim.ownerRef or nil
end

local function smbAccessActorIsClaimOwner(character, claimId)
    if claimId == nil or type(SMBManagerServerClaimsRegistry) ~= "table" or type(SMBManagerServerClaimsRegistry.smbActor) ~= "function" then
        return nil
    end
    local ownerRef = smbAccessClaimOwnerRef(claimId)
    if ownerRef == nil then
        return nil
    end
    local okActor, actorRef = pcall(SMBManagerServerClaimsRegistry.smbActor, character)
    if not okActor or actorRef == nil then
        return nil
    end
    return actorRef == ownerRef
end

local function smbAccessVehicleDoorStates(vehicle)
    local states = {}
    if vehicle == nil or type(vehicle.getMaxPassengers) ~= "function" or type(vehicle.getPassengerDoor) ~= "function" then
        return states
    end
    local okMax, maxPassengers = pcall(vehicle.getMaxPassengers, vehicle)
    maxPassengers = okMax and tonumber(maxPassengers) or 0
    for seat = 1, maxPassengers do
        local okPart, part = pcall(vehicle.getPassengerDoor, vehicle, seat - 1)
        if okPart and part ~= nil and type(part.getDoor) == "function" then
            local okDoor, door = pcall(part.getDoor, part)
            if okDoor and door ~= nil then
                states[seat] = smbAccessLockState(door, "isLocked", nil)
            end
        end
    end
    return states
end

local function smbAccessHouseEnvelope(subject, safehouse, position, source, eventKind)
    return {
        accessSchema = SMBManagerServerAccessAudit.SCHEMA,
        eventKind = eventKind,
        sensorId = "access.object",
        authority = "vanilla.server.timed_action",
        source = source,
        actorAccountRef = subject and subject.accountRef or nil,
        actorLoginRef = subject and subject.loginRef or nil,
        actorCharacterRef = subject and subject.characterRef or nil,
        position = position,
        inSafehouse = safehouse ~= nil and safehouse.inSafehouse == true,
        actorAllowed = safehouse and safehouse.actorAllowed,
        targetAccountRef = smbAccessSafehouseOwnerRef(safehouse)
    }
end

local function smbAccessVehicleEnvelope(subject, position, source, vehicle, character, part)
    local assetRef, claimId, script = smbAccessVehicleAsset(vehicle)
    local vehicleSqlId = smbAccessVehicleSqlId(vehicle)
    local keyId = nil
    if vehicle ~= nil and type(vehicle.getKeyId) == "function" then
        local okKeyId, value = pcall(vehicle.getKeyId, vehicle)
        keyId = okKeyId and value or nil
    end
    local partId = nil
    if part ~= nil and type(part.getId) == "function" then
        local okPartId, value = pcall(part.getId, part)
        partId = okPartId and value or nil
    end
    return {
        accessSchema = SMBManagerServerAccessAudit.SCHEMA,
        eventKind = "access.vehicle",
        sensorId = "access.object",
        authority = "vanilla.server.timed_action",
        source = source,
        actorAccountRef = subject and subject.accountRef or nil,
        actorLoginRef = subject and subject.loginRef or nil,
        actorCharacterRef = subject and subject.characterRef or nil,
        position = position,
        assetRef = assetRef,
        claimId = claimId,
        script = script,
        vehicleSqlId = vehicleSqlId,
        keyId = keyId,
        partId = partId,
        actorHasKey = smbAccessHasKey(character, keyId),
        actorIsClaimOwner = smbAccessActorIsClaimOwner(character, claimId)
    }
end

local function smbAccessEmit(actionName, subject, payload)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        SMBManagerServerAdminEvents.smbTouchSensor("access.object", false, "audit_unavailable")
        return false
    end
    local accepted = SMBManagerServerAudit.smbEmit("access", actionName, subject and subject.characterRef, payload, {
        target = payload.targetAccountRef or payload.assetRef,
        result = payload.outcome == "applied" and "success" or "observed",
        reason = payload.outcome,
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
    SMBManagerServerAdminEvents.smbTouchSensor("access.object", accepted == true, accepted and nil or "audit_rejected")
    return accepted == true
end

local function smbAccessWrap(className, entry)
    local state = SMBManagerServerAccessAudit.state
    if state.wrapped[className] then
        return true
    end
    local class = _G[className]
    if type(class) ~= "table" or type(class.complete) ~= "function" then
        return false
    end
    local original = class.complete
    state.originals[className] = original
    class.complete = function(action, ...)
        if entry:bypass(action) then
            return original(action, ...)
        end
        local okBefore, snapshot = pcall(entry.before, action)
        if not okBefore then
            snapshot = nil
        end
        local callOk, result = pcall(original, action, ...)
        local okAfter = pcall(entry.after, action, snapshot, callOk)
        if not okAfter then
            SMBManagerServerAdminEvents.smbTouchSensor("access.object", false, "access_audit_error")
        end
        if not callOk then
            error(result)
        end
        return result
    end
    state.wrapped[className] = true
    return true
end

local function smbAccessWindowDestroyed(window)
    if window == nil or type(window.isDestroyed) ~= "function" then
        return false
    end
    local ok, value = pcall(window.isDestroyed, window)
    return ok and value == true
end

local function smbAccessWindowHealth(window)
    if window == nil or type(window.getHealth) ~= "function" then
        return nil
    end
    local ok, value = pcall(window.getHealth, window)
    return ok and tonumber(value) or nil
end

local function smbAccessWindowOutcome(destroyedBefore, destroyedAfter, healthBefore, healthAfter)
    if destroyedAfter and not destroyedBefore then
        return "applied"
    end
    if not destroyedAfter and healthBefore ~= nil and healthAfter ~= nil and healthAfter < healthBefore then
        return "damaged"
    end
    return "not_applied"
end

local function smbAccessObjectBucket(object)
    if object == nil or type(object.getX) ~= "function" or type(object.getY) ~= "function" then
        return nil
    end
    local x, y = object:getX(), object:getY()
    if type(x) ~= "number" or type(y) ~= "number" then
        return nil
    end
    local bx = math.floor(x / SMBManagerServerAccessAudit.BASE_BUCKET)
    local by = math.floor(y / SMBManagerServerAccessAudit.BASE_BUCKET)
    return bx * 1000000 + by
end

local function smbAccessBucketNeedsAudit(key)
    local index = SMBManagerServerAccessAudit.state.baseIndex
    if index == nil then
        SMBManagerServerAdminEvents.smbTouchSensor("access.object", false, "base_index_unavailable")
        return true
    end
    if key == nil then
        return true
    end
    return index[key] == true
end

local function smbAccessHouseFastPath(entry, action)
    return smbAccessBucketNeedsAudit(smbAccessObjectBucket(action[entry.objectField])) ~= true
end

local function smbAccessSmashWindowFastPath(entry, action)
    if action.vehiclePart ~= nil then
        local vehicle = nil
        if type(action.vehiclePart.getVehicle) == "function" then
            vehicle = action.vehiclePart:getVehicle()
        end
        return smbAccessVehicleClaimId(vehicle) == nil
    end
    return smbAccessHouseFastPath(entry, action)
end

local function smbAccessEntryVehicle(entry, action)
    if entry.vehicleField ~= nil then
        return action[entry.vehicleField]
    end
    local character = action.character
    if character == nil or type(character.getVehicle) ~= "function" then
        return nil
    end
    return character:getVehicle()
end

local function smbAccessVehicleFastPath(entry, action)
    return smbAccessVehicleClaimId(smbAccessEntryVehicle(entry, action)) == nil
end

local function smbAccessMarkBaseBuckets(index, safehouse)
    local okX, x = pcall(safehouse.getX, safehouse)
    local okY, y = pcall(safehouse.getY, safehouse)
    local okX2, x2 = pcall(safehouse.getX2, safehouse)
    local okY2, y2 = pcall(safehouse.getY2, safehouse)
    if not (okX and okY and okX2 and okY2) then
        return
    end
    x, y, x2, y2 = tonumber(x), tonumber(y), tonumber(x2), tonumber(y2)
    if x == nil or y == nil or x2 == nil or y2 == nil then
        return
    end
    local minBx = math.floor((x - 1) / SMBManagerServerAccessAudit.BASE_BUCKET)
    local maxBx = math.floor(x2 / SMBManagerServerAccessAudit.BASE_BUCKET)
    local minBy = math.floor((y - 1) / SMBManagerServerAccessAudit.BASE_BUCKET)
    local maxBy = math.floor(y2 / SMBManagerServerAccessAudit.BASE_BUCKET)
    for bx = minBx, maxBx do
        for by = minBy, maxBy do
            index[bx * 1000000 + by] = true
        end
    end
end

local function smbAccessRebuildBaseIndex()
    if type(SafeHouse) ~= "table" or type(SafeHouse.getSafehouseList) ~= "function" then
        return false
    end
    local ok, values = pcall(SafeHouse.getSafehouseList)
    if not ok or not values or type(values.size) ~= "function" or type(values.get) ~= "function" then
        return false
    end
    local sizeOk, sizeValue = pcall(values.size, values)
    local size = sizeOk and tonumber(sizeValue) or nil
    if not size or size < 0 then
        return false
    end
    local index = {}
    for position = 0, size - 1 do
        local readOk, safehouse = pcall(values.get, values, position)
        if readOk and safehouse then
            smbAccessMarkBaseBuckets(index, safehouse)
        end
    end
    SMBManagerServerAccessAudit.state.baseIndex = index
    return true
end

function SMBManagerServerAccessAudit.smbRebuildBaseIndex()
    local ok, success = pcall(smbAccessRebuildBaseIndex)
    if not ok or success ~= true then
        SMBManagerServerAdminEvents.smbTouchSensor("access.object", false, "base_index_rebuild_error")
    end
end

function SMBManagerServerAccessAudit.smbBaseBucketMarked(x, y)
    if type(x) ~= "number" or type(y) ~= "number" then
        return false
    end
    local index = SMBManagerServerAccessAudit.state.baseIndex
    if index == nil then
        return true
    end
    local bx = math.floor(x / SMBManagerServerAccessAudit.BASE_BUCKET)
    local by = math.floor(y / SMBManagerServerAccessAudit.BASE_BUCKET)
    return index[bx * 1000000 + by] == true
end

function SMBManagerServerAccessAudit.smbBaseAtSquare(square, character)
    if square == nil or type(square.getX) ~= "function" then
        return SMB_ACCESS_NO_SAFEHOUSE
    end
    local okX, x = pcall(square.getX, square)
    local okY, y = pcall(square.getY, square)
    if not okX or not okY or not SMBManagerServerAccessAudit.smbBaseBucketMarked(x, y) then
        return SMB_ACCESS_NO_SAFEHOUSE
    end
    return smbAccessSafehouse(square, character)
end

function SMBManagerServerAccessAudit.smbBaseAt(x, y, z, character)
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if x == nil or y == nil or z == nil or not SMBManagerServerAccessAudit.smbBaseBucketMarked(x, y) then
        return SMB_ACCESS_NO_SAFEHOUSE
    end
    if type(getCell) ~= "function" then
        return SMB_ACCESS_NO_SAFEHOUSE
    end
    local okCell, cell = pcall(getCell)
    if not okCell or cell == nil then
        return SMB_ACCESS_NO_SAFEHOUSE
    end
    local okSquare, square = pcall(cell.getGridSquare, cell, math.floor(x), math.floor(y), math.floor(z))
    if not okSquare or square == nil then
        return SMB_ACCESS_NO_SAFEHOUSE
    end
    return smbAccessSafehouse(square, character)
end

function SMBManagerServerAccessAudit.smbBaseOwnerRef(base)
    return smbAccessSafehouseOwnerRef(base)
end

function SMBManagerServerAccessAudit.smbVehicleClaim(vehicle, character)
    local claimId = smbAccessVehicleClaimId(vehicle)
    if claimId == nil then
        return nil
    end
    local assetRef = smbAccessVehicleAsset(vehicle)
    return {claimId = claimId, ownerRef = smbAccessClaimOwnerRef(claimId), assetRef = assetRef,
        vehicleSqlId = smbAccessVehicleSqlId(vehicle), actorIsClaimOwner = smbAccessActorIsClaimOwner(character, claimId)}
end

local function smbAccessDefineHouseActions()
    local entries = {
        {
            className = "ISLockDoor",
            before = function(action)
                local door = action.door
                local character = action.character
                if door == nil or character == nil then
                    return nil
                end
                local square = nil
                if type(door.getSquare) == "function" then
                    local okSquare, value = pcall(door.getSquare, door)
                    square = okSquare and value or nil
                end
                local safehouse = smbAccessSafehouse(square, character)
                if safehouse.inSafehouse ~= true or safehouse.actorAllowed == true then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                local keyId = nil
                if type(instanceof) == "function" and instanceof(door, "IsoDoor") and type(door.checkKeyId) == "function" then
                    local okKey, value = pcall(door.checkKeyId, door)
                    keyId = okKey and value or nil
                elseif type(door.getKeyId) == "function" then
                    local okKey, value = pcall(door.getKeyId, door)
                    keyId = okKey and value or nil
                end
                return {
                    subject = subject,
                    safehouse = safehouse,
                    position = smbAccessPosition(door),
                    lockedBefore = smbAccessLockState(door, "isLockedByKey", "isLocked"),
                    keyId = keyId,
                    actorHasKey = smbAccessHasKey(character, keyId)
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil then
                    return
                end
                local lockedAfter = smbAccessLockState(action.door, "isLockedByKey", "isLocked")
                local payload = smbAccessHouseEnvelope(snapshot.subject, snapshot.safehouse, snapshot.position, "ISLockDoor.complete", "access.door")
                payload.lockedBefore = snapshot.lockedBefore
                payload.lockedAfter = lockedAfter
                payload.keyId = snapshot.keyId
                payload.actorHasKey = snapshot.actorHasKey
                payload.outcome = (snapshot.lockedBefore ~= lockedAfter) and "applied" or "not_applied"
                local actionName = (action.lock == true) and "door_locked" or "door_unlocked"
                smbAccessEmit(actionName, snapshot.subject, payload)
            end,
            objectField = "door",
            bypass = smbAccessHouseFastPath
        },
        {
            className = "ISOpenCloseDoor",
            before = function(action)
                local item = action.item
                local character = action.character
                if item == nil or character == nil then
                    return nil
                end
                local square = nil
                if type(item.getSquare) == "function" then
                    local okSquare, value = pcall(item.getSquare, item)
                    square = okSquare and value or nil
                end
                local safehouse = smbAccessSafehouse(square, character)
                if not (safehouse.inSafehouse and safehouse.actorAllowed == false) then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                return {
                    subject = subject,
                    safehouse = safehouse,
                    position = smbAccessPosition(item),
                    lockedBefore = smbAccessLockState(item, "isLockedByKey", "isLocked")
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil then
                    return
                end
                local item = action.item
                local isOpen = false
                if type(item.IsOpen) == "function" then
                    local okOpen, value = pcall(item.IsOpen, item)
                    isOpen = okOpen and value == true
                end
                local payload = smbAccessHouseEnvelope(snapshot.subject, snapshot.safehouse, snapshot.position, "ISOpenCloseDoor.complete", "access.door")
                payload.lockedBefore = snapshot.lockedBefore
                payload.openedAfter = isOpen
                payload.outcome = "applied"
                local actionName = (isOpen == true) and "door_opened_restricted" or "door_closed_restricted"
                smbAccessEmit(actionName, snapshot.subject, payload)
            end,
            objectField = "item",
            bypass = smbAccessHouseFastPath
        },
        {
            className = "ISOpenCloseWindow",
            before = function(action)
                local object = action.object
                local character = action.character
                if object == nil or character == nil then
                    return nil
                end
                local square = nil
                if type(object.getSquare) == "function" then
                    local okSquare, value = pcall(object.getSquare, object)
                    square = okSquare and value or nil
                end
                local safehouse = smbAccessSafehouse(square, character)
                if not (safehouse.inSafehouse and safehouse.actorAllowed == false) then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                return {subject = subject, safehouse = safehouse, position = smbAccessPosition(object)}
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil then
                    return
                end
                local object = action.object
                local isOpen = false
                if type(object.IsOpen) == "function" then
                    local okOpen, value = pcall(object.IsOpen, object)
                    isOpen = okOpen and value == true
                end
                local payload = smbAccessHouseEnvelope(snapshot.subject, snapshot.safehouse, snapshot.position, "ISOpenCloseWindow.complete", "access.window")
                payload.openAtComplete = isOpen
                payload.outcome = "observed"
                smbAccessEmit("window_toggled_restricted", snapshot.subject, payload)
            end,
            objectField = "object",
            bypass = smbAccessHouseFastPath
        },
        {
            className = "ISPadlockAction",
            before = function(action)
                local thump = action.thump
                local character = action.character
                if thump == nil or character == nil then
                    return nil
                end
                local square = nil
                if type(thump.getSquare) == "function" then
                    local okSquare, value = pcall(thump.getSquare, thump)
                    square = okSquare and value or nil
                end
                local safehouse = smbAccessSafehouse(square, character)
                if safehouse.inSafehouse ~= true or safehouse.actorAllowed == true then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                return {
                    subject = subject,
                    safehouse = safehouse,
                    position = smbAccessPosition(thump),
                    lockedBefore = smbAccessLockState(thump, "isLockedByPadlock", nil)
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil then
                    return
                end
                local lockedAfter = smbAccessLockState(action.thump, "isLockedByPadlock", nil)
                local payload = smbAccessHouseEnvelope(snapshot.subject, snapshot.safehouse, snapshot.position, "ISPadlockAction.complete", "access.door")
                payload.lockedBefore = snapshot.lockedBefore
                payload.lockedAfter = lockedAfter
                payload.outcome = (snapshot.lockedBefore ~= lockedAfter) and "applied" or "not_applied"
                local actionName = (action.lock == true) and "padlock_added" or "padlock_removed"
                smbAccessEmit(actionName, snapshot.subject, payload)
            end,
            objectField = "thump",
            bypass = smbAccessHouseFastPath
        },
        {
            className = "ISPadlockByCodeAction",
            before = function(action)
                local thump = action.thump
                local character = action.character
                if thump == nil or character == nil then
                    return nil
                end
                local square = nil
                if type(thump.getSquare) == "function" then
                    local okSquare, value = pcall(thump.getSquare, thump)
                    square = okSquare and value or nil
                end
                local safehouse = smbAccessSafehouse(square, character)
                if safehouse.inSafehouse ~= true or safehouse.actorAllowed == true then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                local codeBefore = nil
                if type(thump.getLockedByCode) == "function" then
                    local okCode, value = pcall(thump.getLockedByCode, thump)
                    codeBefore = okCode and tonumber(value) or nil
                end
                return {
                    subject = subject,
                    safehouse = safehouse,
                    position = smbAccessPosition(thump),
                    lockedBefore = codeBefore ~= nil and codeBefore ~= 0
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil then
                    return
                end
                local thump = action.thump
                local codeAfter = nil
                if type(thump.getLockedByCode) == "function" then
                    local okCode, value = pcall(thump.getLockedByCode, thump)
                    codeAfter = okCode and tonumber(value) or nil
                end
                local lockedAfter = codeAfter ~= nil and codeAfter ~= 0
                local payload = smbAccessHouseEnvelope(snapshot.subject, snapshot.safehouse, snapshot.position, "ISPadlockByCodeAction.complete", "access.door")
                payload.codeLockedBefore = snapshot.lockedBefore
                payload.codeLockedAfter = lockedAfter
                payload.outcome = (snapshot.lockedBefore ~= lockedAfter) and "applied" or "not_applied"
                smbAccessEmit("code_lock_changed", snapshot.subject, payload)
            end,
            objectField = "thump",
            bypass = smbAccessHouseFastPath
        },
        {
            className = "ISUnbarricadeAction",
            before = function(action)
                local item = action.item
                local character = action.character
                if item == nil or character == nil then
                    return nil
                end
                local square = nil
                if type(item.getSquare) == "function" then
                    local okSquare, value = pcall(item.getSquare, item)
                    square = okSquare and value or nil
                end
                local safehouse = smbAccessSafehouse(square, character)
                if safehouse.inSafehouse ~= true then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                local barricadedBefore = false
                if type(item.isBarricaded) == "function" then
                    local okBarricaded, value = pcall(item.isBarricaded, item)
                    barricadedBefore = okBarricaded and value == true
                end
                local barricadeKind = nil
                local planksBefore = nil
                if type(item.getBarricadeForCharacter) == "function" then
                    local okBarricade, barricade = pcall(item.getBarricadeForCharacter, item, character)
                    if okBarricade and barricade ~= nil then
                        local isMetal = false
                        local isMetalBar = false
                        if type(barricade.isMetal) == "function" then
                            local okMetal, value = pcall(barricade.isMetal, barricade)
                            isMetal = okMetal and value == true
                        end
                        if type(barricade.isMetalBar) == "function" then
                            local okMetalBar, value = pcall(barricade.isMetalBar, barricade)
                            isMetalBar = okMetalBar and value == true
                        end
                        barricadeKind = isMetal and "metal" or (isMetalBar and "metal_bar" or "planks")
                        if type(barricade.getNumPlanks) == "function" then
                            local okPlanks, value = pcall(barricade.getNumPlanks, barricade)
                            planksBefore = okPlanks and tonumber(value) or nil
                        end
                    end
                end
                return {
                    subject = subject,
                    safehouse = safehouse,
                    position = smbAccessPosition(item),
                    barricadedBefore = barricadedBefore,
                    barricadeKind = barricadeKind,
                    planksBefore = planksBefore
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil then
                    return
                end
                local item = action.item
                local barricadedAfter = false
                if type(item.isBarricaded) == "function" then
                    local okBarricaded, value = pcall(item.isBarricaded, item)
                    barricadedAfter = okBarricaded and value == true
                end
                local barricadeRemainsAfter = false
                local planksAfter = nil
                if type(item.getBarricadeForCharacter) == "function" then
                    local okBarricade, barricade = pcall(item.getBarricadeForCharacter, item, action.character)
                    if okBarricade and barricade ~= nil then
                        barricadeRemainsAfter = true
                        if type(barricade.getNumPlanks) == "function" then
                            local okPlanks, value = pcall(barricade.getNumPlanks, barricade)
                            planksAfter = okPlanks and tonumber(value) or nil
                        end
                    end
                end
                local planksDecreased = snapshot.planksBefore ~= nil and planksAfter ~= nil and planksAfter < snapshot.planksBefore
                local kindGone = (snapshot.barricadeKind == "metal" or snapshot.barricadeKind == "metal_bar") and not barricadeRemainsAfter
                local payload = smbAccessHouseEnvelope(snapshot.subject, snapshot.safehouse, snapshot.position, "ISUnbarricadeAction.complete", "access.barricade")
                payload.barricadedBefore = snapshot.barricadedBefore
                payload.barricadedAfter = barricadedAfter
                payload.barricadeKind = snapshot.barricadeKind
                payload.planksBefore = snapshot.planksBefore
                payload.barricadeRemainsAfter = barricadeRemainsAfter
                payload.planksAfter = planksAfter
                payload.outcome = (not barricadeRemainsAfter or planksDecreased or kindGone) and "applied" or "not_applied"
                smbAccessEmit("barricade_removed", snapshot.subject, payload)
            end,
            objectField = "item",
            bypass = smbAccessHouseFastPath
        },
        {
            className = "ISBarricadeAction",
            before = function(action)
                local item = action.item
                local character = action.character
                if item == nil or character == nil then
                    return nil
                end
                local square = nil
                if type(item.getSquare) == "function" then
                    local okSquare, value = pcall(item.getSquare, item)
                    square = okSquare and value or nil
                end
                local safehouse = smbAccessSafehouse(square, character)
                if not (safehouse.inSafehouse and safehouse.actorAllowed == false) then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                return {subject = subject, safehouse = safehouse, position = smbAccessPosition(item)}
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil then
                    return
                end
                local payload = smbAccessHouseEnvelope(snapshot.subject, snapshot.safehouse, snapshot.position, "ISBarricadeAction.complete", "access.barricade")
                payload.outcome = "applied"
                smbAccessEmit("barricade_added", snapshot.subject, payload)
            end,
            objectField = "item",
            bypass = smbAccessHouseFastPath
        },
        {
            className = "ISSmashWindow",
            before = function(action)
                local character = action.character
                if character == nil then
                    return nil
                end
                if action.vehiclePart ~= nil then
                    local vehicle = nil
                    if type(action.vehiclePart.getVehicle) == "function" then
                        local okVehicle, value = pcall(action.vehiclePart.getVehicle, action.vehiclePart)
                        vehicle = okVehicle and value or nil
                    end
                    if vehicle == nil then
                        return nil
                    end
                    local claimId = smbAccessVehicleClaimId(vehicle)
                    if claimId == nil then
                        return nil
                    end
                    local subject = smbAccessSubject(character)
                    if subject == nil then
                        return nil
                    end
                    local window = action.window
                    return {
                        subject = subject, isVehicle = true, vehicle = vehicle, window = window, position = smbAccessPosition(vehicle),
                        destroyedBefore = smbAccessWindowDestroyed(window), healthBefore = smbAccessWindowHealth(window),
                        actorIsClaimOwner = smbAccessActorIsClaimOwner(character, claimId)
                    }
                end
                local window = action.window
                if window == nil then
                    return nil
                end
                local square = nil
                if type(window.getSquare) == "function" then
                    local okSquare, value = pcall(window.getSquare, window)
                    square = okSquare and value or nil
                end
                local safehouse = smbAccessSafehouse(square, character)
                if safehouse.inSafehouse ~= true then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                return {
                    subject = subject, isVehicle = false, safehouse = safehouse,
                    position = smbAccessPosition(window), destroyedBefore = smbAccessWindowDestroyed(window)
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil then
                    return
                end
                if snapshot.isVehicle then
                    if snapshot.actorIsClaimOwner == true then
                        return
                    end
                    local destroyedAfter = smbAccessWindowDestroyed(snapshot.window)
                    local healthAfter = smbAccessWindowHealth(snapshot.window)
                    local payload = smbAccessVehicleEnvelope(snapshot.subject, snapshot.position, "ISSmashWindow.complete", snapshot.vehicle, action.character)
                    payload.destroyedBefore = snapshot.destroyedBefore
                    payload.destroyedAfter = destroyedAfter
                    payload.healthBefore = snapshot.healthBefore
                    payload.healthAfter = healthAfter
                    payload.outcome = smbAccessWindowOutcome(snapshot.destroyedBefore, destroyedAfter, snapshot.healthBefore, healthAfter)
                    smbAccessEmit("vehicle_window_smashed", snapshot.subject, payload)
                    return
                end
                local destroyedAfter = smbAccessWindowDestroyed(action.window)
                local payload = smbAccessHouseEnvelope(snapshot.subject, snapshot.safehouse, snapshot.position, "ISSmashWindow.complete", "access.window")
                payload.destroyedBefore = snapshot.destroyedBefore
                payload.destroyedAfter = destroyedAfter
                payload.outcome = smbAccessWindowOutcome(snapshot.destroyedBefore, destroyedAfter, nil, nil)
                smbAccessEmit("window_smashed", snapshot.subject, payload)
            end,
            objectField = "window",
            bypass = smbAccessSmashWindowFastPath
        }
    }
    for index = 1, #entries do
        SMB_ACCESS_HOUSE_ACTIONS[index] = entries[index]
    end
end

smbAccessDefineHouseActions()

local function smbAccessDefineVehicleActions()
    local entries = {
        {
            className = "ISLockVehicleDoor",
            before = function(action)
                local character = action.character
                local vehicle = action.vehicle
                if character == nil or vehicle == nil or action.part == nil then
                    return nil
                end
                local claimId = smbAccessVehicleClaimId(vehicle)
                if claimId == nil then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                local door = nil
                if type(action.part.getDoor) == "function" then
                    local okDoor, value = pcall(action.part.getDoor, action.part)
                    door = okDoor and value or nil
                end
                return {
                    subject = subject, position = smbAccessPosition(vehicle), lockedBefore = smbAccessLockState(door, "isLocked", nil),
                    actorIsClaimOwner = smbAccessActorIsClaimOwner(character, claimId)
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil or snapshot.actorIsClaimOwner == true then
                    return
                end
                local door = nil
                if action.part ~= nil and type(action.part.getDoor) == "function" then
                    local okDoor, value = pcall(action.part.getDoor, action.part)
                    door = okDoor and value or nil
                end
                local lockedAfter = smbAccessLockState(door, "isLocked", nil)
                local payload = smbAccessVehicleEnvelope(snapshot.subject, snapshot.position, "ISLockVehicleDoor.complete", action.vehicle, action.character, action.part)
                payload.lockedBefore = snapshot.lockedBefore
                payload.lockedAfter = lockedAfter
                payload.outcome = (snapshot.lockedBefore ~= lockedAfter) and "applied" or "not_applied"
                smbAccessEmit("vehicle_locked", snapshot.subject, payload)
            end,
            vehicleField = "vehicle",
            bypass = smbAccessVehicleFastPath
        },
        {
            className = "ISUnlockVehicleDoor",
            before = function(action)
                local character = action.character
                local vehicle = action.vehicle
                if character == nil or vehicle == nil or action.part == nil then
                    return nil
                end
                local claimId = smbAccessVehicleClaimId(vehicle)
                if claimId == nil then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                local door = nil
                if type(action.part.getDoor) == "function" then
                    local okDoor, value = pcall(action.part.getDoor, action.part)
                    door = okDoor and value or nil
                end
                return {
                    subject = subject, position = smbAccessPosition(vehicle), lockedBefore = smbAccessLockState(door, "isLocked", nil),
                    actorIsClaimOwner = smbAccessActorIsClaimOwner(character, claimId)
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil or snapshot.actorIsClaimOwner == true then
                    return
                end
                local door = nil
                if action.part ~= nil and type(action.part.getDoor) == "function" then
                    local okDoor, value = pcall(action.part.getDoor, action.part)
                    door = okDoor and value or nil
                end
                local lockedAfter = smbAccessLockState(door, "isLocked", nil)
                local payload = smbAccessVehicleEnvelope(snapshot.subject, snapshot.position, "ISUnlockVehicleDoor.complete", action.vehicle, action.character, action.part)
                payload.lockedBefore = snapshot.lockedBefore
                payload.lockedAfter = lockedAfter
                payload.outcome = (snapshot.lockedBefore ~= lockedAfter) and "applied" or "not_applied"
                smbAccessEmit("vehicle_unlocked", snapshot.subject, payload)
            end,
            vehicleField = "vehicle",
            bypass = smbAccessVehicleFastPath
        },
        {
            className = "ISLockDoors",
            before = function(action)
                local character = action.character
                local vehicle = action.vehicle
                if character == nil or vehicle == nil then
                    return nil
                end
                local claimId = smbAccessVehicleClaimId(vehicle)
                if claimId == nil then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                return {
                    subject = subject, position = smbAccessPosition(vehicle), statesBefore = smbAccessVehicleDoorStates(vehicle),
                    actorIsClaimOwner = smbAccessActorIsClaimOwner(character, claimId)
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil or snapshot.actorIsClaimOwner == true then
                    return
                end
                local statesAfter = smbAccessVehicleDoorStates(action.vehicle)
                local changed = false
                for seat, before in pairs(snapshot.statesBefore) do
                    if statesAfter[seat] ~= before then
                        changed = true
                    end
                end
                local payload = smbAccessVehicleEnvelope(snapshot.subject, snapshot.position, "ISLockDoors.complete", action.vehicle, action.character)
                payload.outcome = changed and "applied" or "not_applied"
                local actionName = (action.locked == true) and "vehicle_locked" or "vehicle_unlocked"
                smbAccessEmit(actionName, snapshot.subject, payload)
            end,
            vehicleField = "vehicle",
            bypass = smbAccessVehicleFastPath
        },
        {
            className = "ISHotwireVehicle",
            before = function(action)
                local character = action.character
                if character == nil or type(character.getVehicle) ~= "function" then
                    return nil
                end
                local okVehicle, vehicle = pcall(character.getVehicle, character)
                vehicle = okVehicle and vehicle or nil
                if vehicle == nil then
                    return nil
                end
                local claimId = smbAccessVehicleClaimId(vehicle)
                if claimId == nil then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                local hotwiredBefore = false
                if type(vehicle.isHotwired) == "function" then
                    local okHotwired, value = pcall(vehicle.isHotwired, vehicle)
                    hotwiredBefore = okHotwired and value == true
                end
                return {
                    subject = subject, vehicle = vehicle, position = smbAccessPosition(vehicle), hotwiredBefore = hotwiredBefore,
                    actorIsClaimOwner = smbAccessActorIsClaimOwner(character, claimId)
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil or snapshot.actorIsClaimOwner == true then
                    return
                end
                local hotwiredAfter = false
                if type(snapshot.vehicle.isHotwired) == "function" then
                    local okHotwired, value = pcall(snapshot.vehicle.isHotwired, snapshot.vehicle)
                    hotwiredAfter = okHotwired and value == true
                end
                local payload = smbAccessVehicleEnvelope(snapshot.subject, snapshot.position, "ISHotwireVehicle.complete", snapshot.vehicle, action.character)
                payload.hotwiredBefore = snapshot.hotwiredBefore
                payload.hotwiredAfter = hotwiredAfter
                payload.outcome = (hotwiredAfter and not snapshot.hotwiredBefore) and "applied" or "failed"
                smbAccessEmit("vehicle_hotwire", snapshot.subject, payload)
            end,
            bypass = smbAccessVehicleFastPath
        },
        {
            className = "ISStartVehicleEngine",
            before = function(action)
                local character = action.character
                if character == nil or type(character.getVehicle) ~= "function" then
                    return nil
                end
                local okVehicle, vehicle = pcall(character.getVehicle, character)
                vehicle = okVehicle and vehicle or nil
                if vehicle == nil then
                    return nil
                end
                local claimId = smbAccessVehicleClaimId(vehicle)
                if claimId == nil then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                local keyId = nil
                if type(vehicle.getKeyId) == "function" then
                    local okKeyId, value = pcall(vehicle.getKeyId, vehicle)
                    keyId = okKeyId and value or nil
                end
                local keysInIgnition = nil
                if type(vehicle.isKeysInIgnition) == "function" then
                    local okIgnition, value = pcall(vehicle.isKeysInIgnition, vehicle)
                    if okIgnition and type(value) == "boolean" then
                        keysInIgnition = value
                    end
                end
                local hotwired = nil
                if type(vehicle.isHotwired) == "function" then
                    local okHotwired, value = pcall(vehicle.isHotwired, vehicle)
                    if okHotwired and type(value) == "boolean" then
                        hotwired = value
                    end
                end
                return {
                    subject = subject, vehicle = vehicle, position = smbAccessPosition(vehicle),
                    actorHasKey = smbAccessHasKey(character, keyId), keysInIgnition = keysInIgnition, hotwired = hotwired,
                    actorIsClaimOwner = smbAccessActorIsClaimOwner(character, claimId)
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil or snapshot.actorHasKey == true or snapshot.keysInIgnition == true or snapshot.actorIsClaimOwner == true then
                    return
                end
                local engineStartedAfter = nil
                if type(snapshot.vehicle.isEngineStarted) == "function" then
                    local okStarted, value = pcall(snapshot.vehicle.isEngineStarted, snapshot.vehicle)
                    if okStarted and type(value) == "boolean" then
                        engineStartedAfter = value
                    end
                end
                local engineRunningAfter = nil
                if type(snapshot.vehicle.isEngineRunning) == "function" then
                    local okRunning, value = pcall(snapshot.vehicle.isEngineRunning, snapshot.vehicle)
                    if okRunning and type(value) == "boolean" then
                        engineRunningAfter = value
                    end
                end
                local payload = smbAccessVehicleEnvelope(snapshot.subject, snapshot.position, "ISStartVehicleEngine.complete", snapshot.vehicle, action.character)
                payload.hotwired = snapshot.hotwired
                payload.keysInIgnition = snapshot.keysInIgnition
                payload.engineStartedAfter = engineStartedAfter
                payload.engineRunningAfter = engineRunningAfter
                payload.outcome = "attempted"
                smbAccessEmit("vehicle_started_without_key", snapshot.subject, payload)
            end,
            bypass = smbAccessVehicleFastPath
        },
        {
            className = "ISOpenVehicleDoor",
            before = function(action)
                local character = action.character
                local vehicle = action.vehicle
                if character == nil or vehicle == nil or action.part == nil then
                    return nil
                end
                if smbAccessVehicleClaimId(vehicle) == nil then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                local alarmedBefore = false
                if type(vehicle.isAlarmed) == "function" then
                    local okAlarmed, value = pcall(vehicle.isAlarmed, vehicle)
                    alarmedBefore = okAlarmed and value == true
                end
                local alarmSoundingBefore = false
                if type(vehicle.isAlarmSounding) == "function" then
                    local okSounding, value = pcall(vehicle.isAlarmSounding, vehicle)
                    alarmSoundingBefore = okSounding and value == true
                end
                local previouslyEnteredBefore = false
                if type(vehicle.isPreviouslyEntered) == "function" then
                    local okEntered, value = pcall(vehicle.isPreviouslyEntered, vehicle)
                    previouslyEnteredBefore = okEntered and value == true
                end
                return {
                    subject = subject, position = smbAccessPosition(vehicle),
                    alarmedBefore = alarmedBefore, alarmSoundingBefore = alarmSoundingBefore,
                    previouslyEnteredBefore = previouslyEnteredBefore
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil then
                    return
                end
                local vehicle = action.vehicle
                local alarmedAfter = false
                if type(vehicle.isAlarmed) == "function" then
                    local okAlarmed, value = pcall(vehicle.isAlarmed, vehicle)
                    alarmedAfter = okAlarmed and value == true
                end
                local alarmSoundingAfter = false
                if type(vehicle.isAlarmSounding) == "function" then
                    local okSounding, value = pcall(vehicle.isAlarmSounding, vehicle)
                    alarmSoundingAfter = okSounding and value == true
                end
                local alarmTriggered = (alarmSoundingAfter == true and snapshot.alarmSoundingBefore ~= true)
                    or (snapshot.alarmedBefore == true and alarmedAfter == false)
                local _, claimId = smbAccessVehicleAsset(vehicle)
                local actorIsClaimOwner = smbAccessActorIsClaimOwner(action.character, claimId)
                if not (claimId ~= nil and actorIsClaimOwner ~= true) then
                    return
                end
                local door = nil
                if action.part ~= nil and type(action.part.getDoor) == "function" then
                    local okDoor, value = pcall(action.part.getDoor, action.part)
                    door = okDoor and value or nil
                end
                local openedAfter = false
                if door ~= nil and type(door.isOpen) == "function" then
                    local okOpen, value = pcall(door.isOpen, door)
                    openedAfter = okOpen and value == true
                end
                local payload = smbAccessVehicleEnvelope(snapshot.subject, snapshot.position, "ISOpenVehicleDoor.complete", vehicle, action.character, action.part)
                payload.openedAfter = openedAfter
                payload.alarmTriggered = alarmTriggered
                payload.alarmedBefore = snapshot.alarmedBefore
                payload.previouslyEnteredBefore = snapshot.previouslyEnteredBefore
                payload.outcome = "applied"
                smbAccessEmit("vehicle_door_opened", snapshot.subject, payload)
            end,
            vehicleField = "vehicle",
            bypass = smbAccessVehicleFastPath
        },
        {
            className = "ISSmashVehicleWindow",
            before = function(action)
                local character = action.character
                local vehicle = action.vehicle
                if character == nil or vehicle == nil then
                    return nil
                end
                local claimId = smbAccessVehicleClaimId(vehicle)
                if claimId == nil then
                    return nil
                end
                local subject = smbAccessSubject(character)
                if subject == nil then
                    return nil
                end
                local window = action.window
                return {
                    subject = subject, vehicle = vehicle, window = window, position = smbAccessPosition(vehicle),
                    destroyedBefore = smbAccessWindowDestroyed(window), healthBefore = smbAccessWindowHealth(window),
                    actorIsClaimOwner = smbAccessActorIsClaimOwner(character, claimId)
                }
            end,
            after = function(action, snapshot, callOk)
                if snapshot == nil or snapshot.actorIsClaimOwner == true then
                    return
                end
                local destroyedAfter = smbAccessWindowDestroyed(snapshot.window)
                local healthAfter = smbAccessWindowHealth(snapshot.window)
                local payload = smbAccessVehicleEnvelope(snapshot.subject, snapshot.position, "ISSmashVehicleWindow.complete", snapshot.vehicle, action.character, action.part)
                payload.destroyedBefore = snapshot.destroyedBefore
                payload.destroyedAfter = destroyedAfter
                payload.healthBefore = snapshot.healthBefore
                payload.healthAfter = healthAfter
                payload.outcome = smbAccessWindowOutcome(snapshot.destroyedBefore, destroyedAfter, snapshot.healthBefore, healthAfter)
                smbAccessEmit("vehicle_window_smashed", snapshot.subject, payload)
            end,
            vehicleField = "vehicle",
            bypass = smbAccessVehicleFastPath
        }
    }
    for index = 1, #entries do
        SMB_ACCESS_VEHICLE_ACTIONS[index] = entries[index]
    end
end

smbAccessDefineVehicleActions()

local function smbAccessArgString(args, key, maxLength)
    local value = args[key]
    if type(value) ~= "string" or #value > maxLength then
        return nil
    end
    return value
end

local function smbAccessArgNumber(args, key)
    return tonumber(args[key])
end

local function smbAccessArgBoolean(args, key)
    local value = args[key]
    if type(value) ~= "boolean" then
        return nil
    end
    return value
end

local function smbAccessFlushHit(key)
    local state = SMBManagerServerAccessAudit.state
    local row = state.hits[key]
    if row == nil then
        return
    end
    state.hits[key] = nil
    for index = #state.hitOrder, 1, -1 do
        if state.hitOrder[index] == key then
            table.remove(state.hitOrder, index)
        end
    end
    local objectDestroyed = nil
    if row.square ~= nil and row.object ~= nil and type(row.square.getObjects) == "function" then
        local okObjects, objects = pcall(row.square.getObjects, row.square)
        if okObjects and objects ~= nil and type(objects.contains) == "function" then
            local okContains, present = pcall(objects.contains, objects, row.object)
            if okContains then
                objectDestroyed = present ~= true
            end
        end
    end
    local payload = smbAccessHouseEnvelope(row.subject, row.safehouse, row.position, "OnWeaponHitThumpable", "access.object")
    local now = getTimestampMs()
    payload.authority = "vanilla.server.event"
    payload.hitCount = row.count
    payload.weapon = row.weapon
    payload.weaponSource = row.weaponSource
    payload.objectClass = row.objectClass
    payload.firstHitAgoMs = now - row.firstMs
    payload.lastHitAgoMs = now - row.lastMs
    payload.durationMs = row.lastMs - row.firstMs
    payload.objectDestroyed = objectDestroyed
    payload.outcome = "observed"
    smbAccessEmit("object_attacked", row.subject, payload)
end

local function smbAccessHandleHit(character, weapon, object)
    if character == nil or type(instanceof) ~= "function" or not instanceof(character, "IsoPlayer") or object == nil then
        return
    end
    if type(object.getSquare) ~= "function" then
        return
    end
    local okSquare, square = pcall(object.getSquare, object)
    if not okSquare or square == nil then
        return
    end
    if smbAccessBucketNeedsAudit(smbAccessObjectBucket(square)) ~= true then
        return
    end
    local safehouse = smbAccessSafehouse(square, character)
    if not safehouse.inSafehouse or safehouse.actorAllowed ~= false then
        return
    end
    local subject = smbAccessSubject(character)
    if subject == nil then
        return
    end
    local position = smbAccessPosition(square)
    local positionKey = position ~= nil and smbAccessPositionKey(position) or tostring(object)
    local key = subject.characterRef .. "|" .. positionKey
    local state = SMBManagerServerAccessAudit.state
    local now = getTimestampMs()
    local row = state.hits[key]
    if row ~= nil and now - row.lastMs > SMBManagerServerAccessAudit.HIT_WINDOW_MS then
        smbAccessFlushHit(key)
        row = nil
    end
    if row == nil then
        if #state.hitOrder >= SMBManagerServerAccessAudit.MAX_HIT_ROWS then
            local oldestKey = state.hitOrder[1]
            if oldestKey ~= nil then
                smbAccessFlushHit(oldestKey)
            end
        end
        row = {
            count = 0, firstMs = now, lastMs = now, subject = subject, safehouse = safehouse,
            position = position, square = square, object = object, weapon = nil, objectClass = nil, weaponSource = nil
        }
        state.hits[key] = row
        table.insert(state.hitOrder, key)
    end
    row.count = row.count + 1
    row.lastMs = now
    if weapon ~= nil and type(weapon.getFullType) == "function" then
        local okType, value = pcall(weapon.getFullType, weapon)
        if okType and value ~= nil then
            row.weapon = value
            row.weaponSource = "event"
        end
    end
    if weapon == nil and type(character.getPrimaryHandItem) == "function" then
        local okHand, handItem = pcall(character.getPrimaryHandItem, character)
        if okHand and handItem ~= nil and type(handItem.getFullType) == "function" then
            local okHandType, handValue = pcall(handItem.getFullType, handItem)
            if okHandType and handValue ~= nil then
                row.weapon = handValue
                row.weaponSource = "primary_hand"
            end
        end
    end
    if type(object.getObjectName) == "function" then
        local okClass, value = pcall(object.getObjectName, object)
        if okClass and value ~= nil then
            row.objectClass = tostring(value)
        end
    end
end

local function smbAccessSweepHits()
    local state = SMBManagerServerAccessAudit.state
    local now = getTimestampMs()
    if state.lastSweepMs ~= nil and now - state.lastSweepMs < 5000 then
        return
    end
    state.lastSweepMs = now
    local idle = {}
    for index = 1, #state.hitOrder do
        local key = state.hitOrder[index]
        local row = state.hits[key]
        if row ~= nil and now - row.lastMs >= SMBManagerServerAccessAudit.HIT_WINDOW_MS then
            table.insert(idle, key)
        end
    end
    for index = 1, #idle do
        smbAccessFlushHit(idle[index])
    end
end

local function smbAccessHandleClientCommand(module, command, player, args)
    local commandName = tostring(command or "")
    if module ~= "vehicle" or not SMB_ACCESS_CHEAT_COMMANDS[commandName] then
        return
    end
    local subject = smbAccessSubject(player)
    if subject == nil then
        return
    end
    local safeArgs = type(args) == "table" and args or {}
    local okCapable, capable = false, nil
    if type(checkPermissions) == "function" and type(Capability) == "table" then
        okCapable, capable = pcall(checkPermissions, player, Capability.UseMechanicsCheat)
    end
    local actorCapable = nil
    if okCapable and type(capable) == "boolean" then
        actorCapable = capable
    end
    local vehicle = nil
    if type(getVehicleById) == "function" and safeArgs.vehicle ~= nil then
        local okVehicle, value = pcall(getVehicleById, safeArgs.vehicle)
        vehicle = okVehicle and value or nil
    end
    local assetRef, claimId, script = nil, nil, nil
    local position = nil
    local keyId = nil
    local vehicleSqlId = nil
    if vehicle ~= nil then
        assetRef, claimId, script = smbAccessVehicleAsset(vehicle)
        position = smbAccessPosition(vehicle)
        vehicleSqlId = smbAccessVehicleSqlId(vehicle)
        if type(vehicle.getKeyId) == "function" then
            local okKeyId, value = pcall(vehicle.getKeyId, vehicle)
            keyId = okKeyId and value or nil
        end
    end
    local payload = {
        accessSchema = SMBManagerServerAccessAudit.SCHEMA,
        eventKind = "access.vehicle",
        sensorId = "access.object",
        authority = "vanilla.server.command",
        source = "OnClientCommand." .. commandName,
        actorAccountRef = subject.accountRef,
        actorLoginRef = subject.loginRef,
        actorCharacterRef = subject.characterRef,
        position = position,
        command = commandName,
        assetRef = assetRef,
        claimId = claimId,
        script = script,
        vehicleSqlId = vehicleSqlId,
        keyId = keyId,
        actorCapable = actorCapable
    }
    if commandName == "setPartCondition" then
        payload.part = smbAccessArgString(safeArgs, "part", 64)
        payload.condition = smbAccessArgNumber(safeArgs, "condition")
    elseif commandName == "repairPart" then
        payload.part = smbAccessArgString(safeArgs, "part", 64)
    elseif commandName == "setRust" then
        payload.rust = smbAccessArgNumber(safeArgs, "rust")
    elseif commandName == "cheatHotwire" then
        payload.hotwired = smbAccessArgBoolean(safeArgs, "hotwired")
        payload.broken = smbAccessArgBoolean(safeArgs, "broken")
    elseif commandName == "setAlarmed" then
        payload.alarmed = smbAccessArgBoolean(safeArgs, "alarmed")
    end
    if commandName == "remove" then
        local vehicleResolvedAfter = vehicle ~= nil
        payload.vehicleId = tonumber(safeArgs.vehicle)
        payload.vehicleResolvedAfter = vehicleResolvedAfter
        if actorCapable == false and vehicleResolvedAfter == false then
            payload.outcome = "applied_without_permission"
        elseif actorCapable == false then
            payload.outcome = "not_applied"
        else
            payload.outcome = "observed"
        end
        smbAccessEmit("vehicle_remove_command", subject, payload)
        return
    end
    payload.outcome = (actorCapable == false) and "not_permitted" or "observed"
    smbAccessEmit("vehicle_admin_cheat", subject, payload)
end

function SMBManagerServerAccessAudit.smbOnHit(character, weapon, object)
    local ok = pcall(smbAccessHandleHit, character, weapon, object)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("access.object", false, "hit_audit_error")
    end
end

function SMBManagerServerAccessAudit.smbTick()
    if #SMBManagerServerAccessAudit.state.hitOrder == 0 then
        return
    end
    local ok = pcall(smbAccessSweepHits)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("access.object", false, "hit_sweep_error")
    end
end

function SMBManagerServerAccessAudit.smbOnClientCommand(module, command, player, args)
    local ok = pcall(smbAccessHandleClientCommand, module, command, player, args)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("access.object", false, "cheat_audit_error")
    end
end

function SMBManagerServerAccessAudit.smbRegisterActions()
    if type(isServer) ~= "function" or isServer() ~= true then
        return false
    end
    local wrapped = 0
    local total = 0
    for index = 1, #SMB_ACCESS_HOUSE_ACTIONS do
        total = total + 1
        local entry = SMB_ACCESS_HOUSE_ACTIONS[index]
        if smbAccessWrap(entry.className, entry) then
            wrapped = wrapped + 1
        end
    end
    for index = 1, #SMB_ACCESS_VEHICLE_ACTIONS do
        total = total + 1
        local entry = SMB_ACCESS_VEHICLE_ACTIONS[index]
        if smbAccessWrap(entry.className, entry) then
            wrapped = wrapped + 1
        end
    end
    SMBManagerServerAdminEvents.smbSetSensorState("access.object", true, true, wrapped < total and ("wrapped_" .. wrapped .. "_of_" .. total) or nil, "partial", false)
    SMBManagerServerAccessAudit.smbRebuildBaseIndex()
    return wrapped == total
end

function SMBManagerServerAccessAudit.smbRegister()
    if SMBManagerServerAccessAudit.state.registered then
        return true
    end
    if type(isServer) ~= "function" or isServer() ~= true then
        SMBManagerServerAdminEvents.smbSetSensorState("access.object", false, false, "server_authority_required", "none", false)
        return false
    end
    if not Events then
        SMBManagerServerAdminEvents.smbSetSensorState("access.object", false, false, "event_unavailable", "none", false)
        return false
    end
    if Events.OnWeaponHitThumpable ~= nil and Events.OnWeaponHitThumpable.Add ~= nil then
        Events.OnWeaponHitThumpable.Add(SMBManagerServerAccessAudit.smbOnHit)
    end
    if Events.OnClientCommand ~= nil and Events.OnClientCommand.Add ~= nil then
        Events.OnClientCommand.Add(SMBManagerServerAccessAudit.smbOnClientCommand)
    end
    if Events.OnTickEvenPaused ~= nil and Events.OnTickEvenPaused.Add ~= nil then
        Events.OnTickEvenPaused.Add(SMBManagerServerAccessAudit.smbTick)
    end
    if Events.OnServerStarted ~= nil and Events.OnServerStarted.Add ~= nil then
        Events.OnServerStarted.Add(SMBManagerServerAccessAudit.smbRegisterActions)
    end
    if Events.OnSafehousesChanged ~= nil and Events.OnSafehousesChanged.Add ~= nil then
        Events.OnSafehousesChanged.Add(SMBManagerServerAccessAudit.smbRebuildBaseIndex)
    end
    if Events.EveryTenMinutes ~= nil and Events.EveryTenMinutes.Add ~= nil then
        Events.EveryTenMinutes.Add(SMBManagerServerAccessAudit.smbRebuildBaseIndex)
    end
    SMBManagerServerAccessAudit.state.registered = true
    return true
end

SMBManagerServerAccessAudit.smbRegister()
