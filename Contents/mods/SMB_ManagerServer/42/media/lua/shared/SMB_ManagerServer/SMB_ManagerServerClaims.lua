--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServer = SMBManagerServer or {} -- Shared claims contract namespace.

SMBManagerServer.CLAIMS_SCHEMA = 1 -- Claims payload schema.
SMBManagerServer.CLAIMS_IDENTITY_VERSION = 1 -- Identity normalization version.
SMBManagerServer.CLAIMS_OWNER_PREFIX = "account:" -- Opaque owner prefix.
SMBManagerServer.CLAIMS_WORLD_PREFIX = "save:" -- Provisional world prefix.
SMBManagerServer.CLAIMS_KEY_PREFIX = "v1|" -- Canonical asset key prefix.
SMBManagerServer.CLAIMS_IMMOVABLE_KEY_PREFIX = "v2|" -- Geometry-bound asset key prefix.
SMBManagerServer.CLAIMS_KIND_VEHICLE = "vehicle" -- Vehicle asset kind.
SMBManagerServer.CLAIMS_KIND_BUILDING = "building" -- Building asset kind.
SMBManagerServer.CLAIMS_KIND_CONTAINER = "container" -- Container asset kind.
SMBManagerServer.CLAIMS_KIND_AREA = "area" -- Area asset kind.
SMBManagerServer.CLAIMS_CONFIDENCE_CANDIDATE = "candidate" -- Unproven identity state.
SMBManagerServer.CLAIMS_AUTHORITY_UNVERIFIED = "unverified" -- No claim authority yet.
SMBManagerServer.CLAIMS_CONFIDENCE_STRONG = "strong" -- Reconciled account identity state.
SMBManagerServer.CLAIMS_AUTHORITY_SERVER = "server" -- Server-owned identity authority.
SMBManagerServer.CLAIMS_MAX_OWNER_TEXT = 64 -- Owner source text limit.
SMBManagerServer.CLAIMS_MAX_WORLD_TEXT = 96 -- World source text limit.
SMBManagerServer.CLAIMS_MAX_OWNER_REF = 160 -- Owner reference limit.
SMBManagerServer.CLAIMS_MAX_WORLD_REF = 224 -- World reference limit.
SMBManagerServer.CLAIMS_MAX_ASSET_KEY = 512 -- Asset key limit.
SMBManagerServer.CLAIMS_MAX_MARKER = 96 -- Object marker limit.
SMBManagerServer.CLAIMS_MAX_PART_ID = 64 -- Vehicle part limit.
SMBManagerServer.CLAIMS_MAX_DECIMAL = 20 -- Decimal identifier limit.
SMBManagerServer.CLAIMS_MAX_COORDINATE = 100000000 -- Coordinate limit.
SMBManagerServer.CLAIMS_MAX_GEOMETRY_SPAN = 100000000 -- Geometry span limit.
SMBManagerServer.CLAIMS_MAX_MAP_FINGERPRINT = 128 -- Map evidence limit.
SMBManagerServer.CLAIMS_OBJECT_MARKER_PREFIX = "SMB:" -- Namespace for SMB object markers.
SMBManagerServer.CLAIMS_GEOMETRY_VERSION = 1 -- Initial SMB geometry contract version.

local function smbClaimsTrim(value)
    if type(value) ~= "string" then
        return nil
    end
    if string.find(value, "[%c]", 1) then
        return nil
    end
    local text = string.gsub(value, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    if text == "" then
        return nil
    end
    return text
end

local function smbClaimsNormalText(value, maximum)
    local text = smbClaimsTrim(value)
    if not text or #text > maximum then
        return nil, "identity_text_invalid"
    end
    text = string.gsub(text, "%s+", " ")
    return text, nil
end

local function smbClaimsHex(value)
    local output = {}
    for index = 1, #value do
        table.insert(output, string.format("%02x", string.byte(value, index)))
    end
    return table.concat(output)
end

local function smbClaimsValidHex(value, maximum)
    return type(value) == "string"
        and value ~= ""
        and #value <= maximum
        and string.match(value, "^[0-9a-f]+$") ~= nil
end

local function smbClaimsDecimal(value, positive)
    local text = nil
    if type(value) == "string" then
        if #value > SMBManagerServer.CLAIMS_MAX_DECIMAL or string.match(value, "^%d+$") == nil then
            return nil, "decimal_invalid"
        end
        text = string.gsub(value, "^0+", "")
        if text == "" then
            text = "0"
        end
    elseif type(value) == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            return nil, "decimal_invalid"
        end
        if value ~= math.floor(value) then
            return nil, "decimal_invalid"
        end
        if value > 9007199254740991 or value < -9007199254740991 then
            return nil, "decimal_precision_unsafe"
        end
        text = string.format("%.0f", value)
    else
        return nil, "decimal_missing"
    end
    if positive and text == "0" then
        return nil, "decimal_non_positive"
    end
    return text, nil
end

local function smbClaimsCoordinate(value, name)
    local text, reason = smbClaimsDecimal(value, false)
    if not text then
        return nil, name .. "_invalid"
    end
    local numeric = tonumber(text)
    if not numeric or numeric < -SMBManagerServer.CLAIMS_MAX_COORDINATE or numeric > SMBManagerServer.CLAIMS_MAX_COORDINATE then
        return nil, name .. "_out_of_range"
    end
    return text, nil
end

local function smbClaimsRejectUnknownFields(input, allowed, reason)
    for field in pairs(input) do
        if type(field) ~= "string" or not allowed[field] then
            return false, reason
        end
    end
    return true, nil
end

local function smbClaimsMapFingerprint(input, kind)
    local value = input.mapFingerprint
    if type(value) ~= "string" or value == "" then
        return nil, kind .. "_map_fingerprint_required"
    end
    if #value > SMBManagerServer.CLAIMS_MAX_MAP_FINGERPRINT or string.find(value, "[%c%s]", 1) then
        return nil, kind .. "_map_fingerprint_invalid"
    end
    if string.match(value, "^[%w%._:%-]+$") == nil then
        return nil, kind .. "_map_fingerprint_invalid"
    end
    return value, nil
end

local function smbClaimsGeometryVersion(input, kind)
    local value, reason = smbClaimsDecimal(input.geometryVersion, true)
    if not value then
        return nil, kind .. "_geometry_version_" .. tostring(reason)
    end
    return value, nil
end

local function smbClaimsLevels(input, kind)
    local minLevel, minReason = smbClaimsCoordinate(input.minLevel, kind .. "_min_level")
    local maxLevel, maxReason = smbClaimsCoordinate(input.maxLevel, kind .. "_max_level")
    if not minLevel or not maxLevel then
        return nil, minReason or maxReason
    end
    if tonumber(minLevel) > tonumber(maxLevel) then
        return nil, kind .. "_levels_inverted"
    end
    return {minLevel = minLevel, maxLevel = maxLevel}, nil
end

local function smbClaimsBounds(input, kind, allowZ)
    local source = input.bounds
    if source ~= nil then
        if type(source) ~= "table" then
            return nil, kind .. "_bounds_invalid"
        end
        local allowed = {x = true, y = true, x2 = true, y2 = true, z = allowZ == true}
        local known, knownReason = smbClaimsRejectUnknownFields(source, allowed, kind .. "_bounds_unknown_field")
        if not known then
            return nil, knownReason
        end
    else
        source = input
    end
    local x, xReason = smbClaimsCoordinate(source.x, kind .. "_x")
    local y, yReason = smbClaimsCoordinate(source.y, kind .. "_y")
    local x2, x2Reason = smbClaimsCoordinate(source.x2, kind .. "_x2")
    local y2, y2Reason = smbClaimsCoordinate(source.y2, kind .. "_y2")
    if not x or not y or not x2 or not y2 then
        return nil, xReason or yReason or x2Reason or y2Reason
    end
    if tonumber(x) > tonumber(x2) or tonumber(y) > tonumber(y2) then
        return nil, kind .. "_bounds_inverted"
    end
    if tonumber(x2) - tonumber(x) > SMBManagerServer.CLAIMS_MAX_GEOMETRY_SPAN
        or tonumber(y2) - tonumber(y) > SMBManagerServer.CLAIMS_MAX_GEOMETRY_SPAN then
        return nil, kind .. "_bounds_too_large"
    end
    local z = nil
    if allowZ == true and source.z ~= nil then
        local zReason = nil
        z, zReason = smbClaimsCoordinate(source.z, kind .. "_z")
        if not z then
            return nil, zReason
        end
    end
    return {x = x, y = y, x2 = x2, y2 = y2, z = z}, nil
end

local function smbClaimsWorldRef(value)
    if type(value) ~= "string" or string.sub(value, 1, #SMBManagerServer.CLAIMS_WORLD_PREFIX) ~= SMBManagerServer.CLAIMS_WORLD_PREFIX then
        return false
    end
    local encoded = string.sub(value, #SMBManagerServer.CLAIMS_WORLD_PREFIX + 1)
    return smbClaimsValidHex(encoded, SMBManagerServer.CLAIMS_MAX_WORLD_REF)
end

local function smbClaimsOwnerRef(value)
    if type(value) ~= "string" or string.sub(value, 1, #SMBManagerServer.CLAIMS_OWNER_PREFIX) ~= SMBManagerServer.CLAIMS_OWNER_PREFIX then
        return false
    end
    local encoded = string.sub(value, #SMBManagerServer.CLAIMS_OWNER_PREFIX + 1)
    return smbClaimsValidHex(encoded, SMBManagerServer.CLAIMS_MAX_OWNER_REF)
end

local function smbClaimsResolveWorld(input)
    if type(input) ~= "table" then
        return nil, "world_missing"
    end
    if input.worldRef ~= nil then
        if not smbClaimsWorldRef(input.worldRef) then
            return nil, "world_ref_invalid"
        end
        return input.worldRef, nil
    end
    local text, reason = smbClaimsNormalText(input.worldName or input.saveName, SMBManagerServer.CLAIMS_MAX_WORLD_TEXT)
    if not text then
        return nil, reason or "world_missing"
    end
    local canonical = string.lower(text)
    return SMBManagerServer.CLAIMS_WORLD_PREFIX .. smbClaimsHex(canonical), nil
end

function SMBManagerServer.smbClaimsOwnerIdentity(username)
    local text, reason = smbClaimsNormalText(username, SMBManagerServer.CLAIMS_MAX_OWNER_TEXT)
    if not text then
        return nil, reason
    end
    local canonical = string.lower(text)
    local ownerRef = SMBManagerServer.CLAIMS_OWNER_PREFIX .. smbClaimsHex(canonical)
    if #ownerRef > SMBManagerServer.CLAIMS_MAX_OWNER_REF then
        return nil, "owner_ref_too_long"
    end
    return {
        schema = SMBManagerServer.CLAIMS_SCHEMA,
        identityVersion = SMBManagerServer.CLAIMS_IDENTITY_VERSION,
        ownerRef = ownerRef,
        displayName = text,
        identityClass = "username_account",
        confidence = SMBManagerServer.CLAIMS_CONFIDENCE_CANDIDATE,
        authority = SMBManagerServer.CLAIMS_AUTHORITY_UNVERIFIED,
        survivesCharacterDeath = true,
        survivesReconnect = true,
        renameMigrationRequired = true
    }, nil
end

function SMBManagerServer.smbClaimsOwnerRef(username)
    local identity, reason = SMBManagerServer.smbClaimsOwnerIdentity(username)
    if not identity then
        return nil, reason
    end
    return identity.ownerRef, nil
end

function SMBManagerServer.smbClaimsOwnerFromPlayer(player)
    if not player or type(player.getUsername) ~= "function" then
        return nil, "player_identity_unavailable"
    end
    local ok, username = pcall(player.getUsername, player)
    if not ok then
        return nil, "player_identity_unavailable"
    end
    return SMBManagerServer.smbClaimsOwnerIdentity(username)
end

function SMBManagerServer.smbClaimsStrongOwnerFromPlayer(player)
    if type(SMBManagerServerPlayerHistory) ~= "table"
        or type(SMBManagerServerPlayerHistory.smbResolvePlayer) ~= "function" then
        return nil, "strong_identity_unavailable"
    end
    local ok, record, reason = pcall(SMBManagerServerPlayerHistory.smbResolvePlayer, player)
    if not ok or type(record) ~= "table" then
        return nil, ok and (reason or "strong_identity_unavailable") or "strong_identity_failed"
    end
    if record.accountStrength ~= "steam"
        or not SMBManagerServerPlayerIdentity
        or type(SMBManagerServerPlayerIdentity.smbValidRef) ~= "function"
        or not SMBManagerServerPlayerIdentity.smbValidRef(record.accountRef, "acct") then
        return nil, "strong_identity_required"
    end
    return {
        schema = SMBManagerServer.CLAIMS_SCHEMA,
        identityVersion = SMBManagerServer.CLAIMS_IDENTITY_VERSION,
        ownerRef = record.accountRef,
        characterRef = record.characterRef,
        identityClass = "steam_account_ref",
        confidence = SMBManagerServer.CLAIMS_CONFIDENCE_STRONG,
        authority = SMBManagerServer.CLAIMS_AUTHORITY_SERVER,
        survivesCharacterDeath = true,
        survivesReconnect = true,
        renameMigrationRequired = false
    }, nil
end

function SMBManagerServer.smbClaimsWorldIdentity(saveName)
    local text, reason = smbClaimsNormalText(saveName, SMBManagerServer.CLAIMS_MAX_WORLD_TEXT)
    if not text then
        return nil, reason
    end
    local canonical = string.lower(text)
    return {
        schema = SMBManagerServer.CLAIMS_SCHEMA,
        identityVersion = SMBManagerServer.CLAIMS_IDENTITY_VERSION,
        worldRef = SMBManagerServer.CLAIMS_WORLD_PREFIX .. smbClaimsHex(canonical),
        displayName = text,
        source = "save_name",
        confidence = SMBManagerServer.CLAIMS_CONFIDENCE_CANDIDATE,
        authority = SMBManagerServer.CLAIMS_AUTHORITY_UNVERIFIED,
        renameMigrationRequired = true
    }, nil
end

local function smbClaimsAssetResult(kind, key, worldRef, locator, reason)
    if not key then
        return {
            schema = SMBManagerServer.CLAIMS_SCHEMA,
            kind = kind,
            ok = false,
            claimable = false,
            confidence = SMBManagerServer.CLAIMS_CONFIDENCE_CANDIDATE,
            authority = SMBManagerServer.CLAIMS_AUTHORITY_UNVERIFIED,
            reason = reason or "asset_identity_invalid"
        }, reason or "asset_identity_invalid"
    end
    if #key > SMBManagerServer.CLAIMS_MAX_ASSET_KEY then
        return {
            schema = SMBManagerServer.CLAIMS_SCHEMA,
            kind = kind,
            ok = false,
            claimable = false,
            confidence = SMBManagerServer.CLAIMS_CONFIDENCE_CANDIDATE,
            authority = SMBManagerServer.CLAIMS_AUTHORITY_UNVERIFIED,
            reason = "asset_key_too_long"
        }, "asset_key_too_long"
    end
    local result = {
        schema = SMBManagerServer.CLAIMS_SCHEMA,
        kind = kind,
        ok = true,
        key = key,
        worldRef = worldRef,
        locator = locator,
        claimable = false,
        confidence = SMBManagerServer.CLAIMS_CONFIDENCE_CANDIDATE,
        authority = SMBManagerServer.CLAIMS_AUTHORITY_UNVERIFIED,
        requiresStabilityProof = true
    }
    if type(locator) == "table" then
        result.geometry = locator.geometry
        result.geometryType = locator.geometryType
        result.geometryVersion = locator.geometryVersion
        result.mapFingerprint = locator.mapFingerprint
    end
    return result, nil
end

function SMBManagerServer.smbClaimsVehicleCandidate(input)
    if type(input) ~= "table" then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_VEHICLE, nil, nil, nil, "vehicle_input_invalid")
    end
    local worldRef, worldReason = smbClaimsResolveWorld(input)
    if not worldRef then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_VEHICLE, nil, nil, nil, worldReason)
    end
    local sqlId, sqlReason = smbClaimsDecimal(input.sqlId, true)
    if not sqlId then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_VEHICLE, nil, worldRef, nil, "vehicle_sql_id_" .. tostring(sqlReason))
    end
    local vehicleId = nil
    if input.vehicleId ~= nil then
        vehicleId = smbClaimsDecimal(input.vehicleId, false)
        if not vehicleId then
            return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_VEHICLE, nil, worldRef, nil, "vehicle_network_id_invalid")
        end
    end
    local locator = {
        worldRef = worldRef,
        sqlId = sqlId,
        vehicleId = vehicleId,
        script = type(input.script) == "string" and input.script or nil,
        x = input.x,
        y = input.y,
        z = input.z,
        identitySource = "BaseVehicle.sqlId_candidate"
    }
    local key = SMBManagerServer.CLAIMS_KEY_PREFIX .. SMBManagerServer.CLAIMS_KIND_VEHICLE
        .. "|" .. worldRef .. "|sql:" .. sqlId
    return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_VEHICLE, key, worldRef, locator)
end

function SMBManagerServer.smbClaimsBuildingCandidate(input)
    if type(input) ~= "table" then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_BUILDING, nil, nil, nil, "building_input_invalid")
    end
    local known, knownReason = smbClaimsRejectUnknownFields(input, {
        worldRef = true, worldName = true, saveName = true, metaId = true,
        id = true, runtimeId = true, x = true, y = true, x2 = true, y2 = true,
        bounds = true, minLevel = true, maxLevel = true, geometryVersion = true,
        mapFingerprint = true
    }, "building_unknown_field")
    if not known then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_BUILDING, nil, nil, nil, knownReason)
    end
    local worldRef, worldReason = smbClaimsResolveWorld(input)
    if not worldRef then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_BUILDING, nil, nil, nil, worldReason)
    end
    local metaId, metaReason = smbClaimsDecimal(input.metaId, false)
    if not metaId then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_BUILDING, nil, worldRef, nil, "building_meta_id_" .. tostring(metaReason))
    end
    local bounds, boundsReason = smbClaimsBounds(input, "building", false)
    if not bounds then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_BUILDING, nil, worldRef, nil, boundsReason)
    end
    local levels, levelsReason = smbClaimsLevels(input, "building")
    if not levels then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_BUILDING, nil, worldRef, nil, levelsReason)
    end
    local geometryVersion, geometryReason = smbClaimsGeometryVersion(input, "building")
    if not geometryVersion then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_BUILDING, nil, worldRef, nil, geometryReason)
    end
    local mapFingerprint, mapReason = smbClaimsMapFingerprint(input, "building")
    if not mapFingerprint then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_BUILDING, nil, worldRef, nil, mapReason)
    end
    local runtimeId = input.runtimeId ~= nil and input.runtimeId or input.id
    if runtimeId ~= nil then
        local _, runtimeReason = smbClaimsDecimal(runtimeId, false)
        if runtimeReason then
            return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_BUILDING, nil, worldRef, nil, "building_runtime_id_" .. tostring(runtimeReason))
        end
    end
    local geometry = {
        kind = "rectangle",
        x = bounds.x,
        y = bounds.y,
        x2 = bounds.x2,
        y2 = bounds.y2,
        minLevel = levels.minLevel,
        maxLevel = levels.maxLevel
    }
    local locator = {
        worldRef = worldRef,
        metaId = metaId,
        bounds = bounds,
        geometry = geometry,
        geometryType = "rectangle",
        geometryVersion = geometryVersion,
        mapFingerprint = mapFingerprint,
        minLevel = levels.minLevel,
        maxLevel = levels.maxLevel,
        runtimeId = runtimeId,
        identitySource = "BuildingDef.metaId_bounds_candidate"
    }
    local key = SMBManagerServer.CLAIMS_IMMOVABLE_KEY_PREFIX .. SMBManagerServer.CLAIMS_KIND_BUILDING
        .. "|" .. worldRef .. "|map:" .. smbClaimsHex(mapFingerprint) .. "|geom:" .. geometryVersion
        .. "|meta:" .. metaId .. "|box:" .. bounds.x .. "," .. bounds.y .. "," .. bounds.x2 .. "," .. bounds.y2
    return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_BUILDING, key, worldRef, locator)
end

local function smbClaimsKeyDecimal(value, positive)
    if type(value) ~= "string" or #value == 0 or #value > SMBManagerServer.CLAIMS_MAX_DECIMAL
        or string.match(value, "^%d+$") == nil then
        return nil
    end
    if (#value > 1 and string.sub(value, 1, 1) == "0") or (positive and value == "0") then
        return nil
    end
    return value
end

local function smbClaimsKeyCoordinate(value)
    if type(value) ~= "string" or #value == 0 or #value > SMBManagerServer.CLAIMS_MAX_DECIMAL
        or string.match(value, "^[0-9%-]+$") == nil then
        return nil, nil
    end
    local negative = string.sub(value, 1, 1) == "-"
    local digits = negative and string.sub(value, 2) or value
    if digits == "" or string.match(digits, "^%d+$") == nil
        or (#digits > 1 and string.sub(digits, 1, 1) == "0") then
        return nil, nil
    end
    if negative and digits == "0" then
        return nil, nil
    end
    local numeric = tonumber(value)
    if not numeric or numeric ~= math.floor(numeric)
        or numeric < -SMBManagerServer.CLAIMS_MAX_COORDINATE
        or numeric > SMBManagerServer.CLAIMS_MAX_COORDINATE then
        return nil, nil
    end
    return value, numeric
end

local function smbClaimsKeyMapHex(value)
    if not smbClaimsValidHex(value, SMBManagerServer.CLAIMS_MAX_MAP_FINGERPRINT * 2)
        or #value % 2 ~= 0 then
        return nil
    end
    return value
end

local function smbClaimsParseBuildingKey(value)
    local worldRef, mapHex, geometryVersion, metaId, x, y, x2, y2 = string.match(value,
        "^v2|building|(save:[0-9a-f]+)|map:([0-9a-f]+)|geom:(%d+)|meta:(%d+)|box:([%d%-]+),([%d%-]+),([%d%-]+),([%d%-]+)$")
    if not worldRef or not mapHex or not geometryVersion or not metaId or not x or not y or not x2 or not y2
        or not smbClaimsWorldRef(worldRef) or not smbClaimsKeyMapHex(mapHex)
        or not smbClaimsKeyDecimal(geometryVersion, true) or not smbClaimsKeyDecimal(metaId, false) then
        return false, nil, nil, nil
    end
    local xText, xNumber = smbClaimsKeyCoordinate(x)
    local yText, yNumber = smbClaimsKeyCoordinate(y)
    local x2Text, x2Number = smbClaimsKeyCoordinate(x2)
    local y2Text, y2Number = smbClaimsKeyCoordinate(y2)
    if not xText or not yText or not x2Text or not y2Text
        or xNumber > x2Number or yNumber > y2Number
        or x2Number - xNumber > SMBManagerServer.CLAIMS_MAX_GEOMETRY_SPAN
        or y2Number - yNumber > SMBManagerServer.CLAIMS_MAX_GEOMETRY_SPAN then
        return false, nil, nil, nil
    end
    return true, worldRef, mapHex, geometryVersion
end

local function smbClaimsParentKey(value)
    if type(value) ~= "string" or #value == 0 or #value > SMBManagerServer.CLAIMS_MAX_ASSET_KEY then
        return false, nil, nil, nil, nil
    end
    if string.find(value, "[%c%s]", 1) then
        return false, nil, nil, nil, nil
    end
    local vehicleWorld, vehicleSql = string.match(value, "^v1|vehicle|(save:[0-9a-f]+)|sql:(%d+)$")
    if smbClaimsWorldRef(vehicleWorld) and smbClaimsKeyDecimal(vehicleSql, true) then
        return true, SMBManagerServer.CLAIMS_KIND_VEHICLE, vehicleWorld, nil, nil
    end
    local buildingValid, buildingWorld, buildingMapHex, buildingGeometryVersion = smbClaimsParseBuildingKey(value)
    if buildingValid then
        return true, SMBManagerServer.CLAIMS_KIND_BUILDING, buildingWorld, buildingMapHex, buildingGeometryVersion
    end
    return false, nil, nil, nil, nil
end

function SMBManagerServer.smbClaimsContainerCandidate(input)
    if type(input) ~= "table" then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, nil, nil, nil, "container_parent_invalid")
    end
    local known, knownReason = smbClaimsRejectUnknownFields(input, {
        parentKey = true, locatorKind = true, partId = true, markerId = true,
        objectIndex = true, worldRef = true, geometryVersion = true, mapFingerprint = true
    }, "container_unknown_field")
    if not known then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, nil, nil, nil, knownReason)
    end
    local parentValid, parentKind, parentWorldRef, parentMapHex, parentGeometryVersion = smbClaimsParentKey(input.parentKey)
    if not parentValid then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, nil, nil, nil, "container_parent_invalid")
    end
    if input.worldRef ~= nil then
        if not smbClaimsWorldRef(input.worldRef) or input.worldRef ~= parentWorldRef then
            return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, nil, parentWorldRef, nil, "container_world_invalid")
        end
    end
    local geometryVersion, geometryReason = smbClaimsGeometryVersion(input, "container")
    if not geometryVersion then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, nil, parentWorldRef, nil, geometryReason)
    end
    local mapFingerprint, mapReason = smbClaimsMapFingerprint(input, "container")
    if not mapFingerprint then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, nil, parentWorldRef, nil, mapReason)
    end
    if parentKind == SMBManagerServer.CLAIMS_KIND_BUILDING then
        if smbClaimsHex(mapFingerprint) ~= parentMapHex then
            return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, nil, parentWorldRef, nil, "container_map_fingerprint_mismatch")
        end
        if geometryVersion ~= parentGeometryVersion then
            return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, nil, parentWorldRef, nil, "container_geometry_version_mismatch")
        end
    end
    local locatorKind = input.locatorKind
    local locatorValue = nil
    if locatorKind == "vehicle_part" then
        if type(input.partId) ~= "string" or #input.partId == 0 or #input.partId > SMBManagerServer.CLAIMS_MAX_PART_ID or string.match(input.partId, "^[%w%._%-]+$") == nil then
            return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, nil, parentWorldRef, nil, "container_part_invalid")
        end
        locatorValue = "part:" .. smbClaimsHex(input.partId)
    elseif locatorKind == "object_marker" then
        if type(input.markerId) ~= "string" or #input.markerId == 0 or #input.markerId > SMBManagerServer.CLAIMS_MAX_MARKER
            or string.sub(input.markerId, 1, #SMBManagerServer.CLAIMS_OBJECT_MARKER_PREFIX) ~= SMBManagerServer.CLAIMS_OBJECT_MARKER_PREFIX
            or string.match(input.markerId, "^[%w%._:%-]+$") == nil then
            return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, nil, parentWorldRef, nil, "container_marker_required")
        end
        locatorValue = "marker:" .. smbClaimsHex(input.markerId)
    else
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, nil, parentWorldRef, nil, "container_locator_unstable")
    end
    local objectIndex = input.objectIndex
    if objectIndex ~= nil then
        local _, objectReason = smbClaimsDecimal(objectIndex, false)
        if objectReason then
            return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, nil, parentWorldRef, nil, "container_object_index_" .. tostring(objectReason))
        end
    end
    local key = SMBManagerServer.CLAIMS_IMMOVABLE_KEY_PREFIX .. SMBManagerServer.CLAIMS_KIND_CONTAINER
        .. "|" .. parentWorldRef .. "|map:" .. smbClaimsHex(mapFingerprint) .. "|geom:" .. geometryVersion
        .. "|parent:" .. input.parentKey .. "|" .. locatorValue
    local geometry = {
        kind = "child",
        parentKind = parentKind,
        parentKey = input.parentKey,
        locatorKind = locatorKind
    }
    local locator = {
        worldRef = parentWorldRef,
        parentKey = input.parentKey,
        locatorKind = locatorKind,
        locatorValue = locatorValue,
        objectIndex = objectIndex,
        geometry = geometry,
        geometryType = "child",
        geometryVersion = geometryVersion,
        mapFingerprint = mapFingerprint,
        identitySource = locatorKind == "vehicle_part" and "vehicle_part_id_candidate" or "smb_object_marker_candidate"
    }
    return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_CONTAINER, key, parentWorldRef, locator)
end

local function smbClaimsUuid(value)
    if type(value) ~= "string" then
        return nil
    end
    local text = string.lower(smbClaimsTrim(value) or "")
    if string.match(text, "^[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]%-[0-9a-f][0-9a-f][0-9a-f][0-9a-f]%-[0-9a-f][0-9a-f][0-9a-f][0-9a-f]%-[0-9a-f][0-9a-f][0-9a-f][0-9a-f]%-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]$") == nil then
        return nil
    end
    return text
end

function SMBManagerServer.smbClaimsAreaCandidate(input)
    if type(input) ~= "table" then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_AREA, nil, nil, nil, "area_input_invalid")
    end
    local known, knownReason = smbClaimsRejectUnknownFields(input, {
        worldRef = true, worldName = true, saveName = true, areaId = true,
        markerId = true, bounds = true, x = true, y = true, x2 = true, y2 = true,
        z = true, geometryVersion = true, mapFingerprint = true
    }, "area_unknown_field")
    if not known then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_AREA, nil, nil, nil, knownReason)
    end
    local worldRef, worldReason = smbClaimsResolveWorld(input)
    if not worldRef then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_AREA, nil, nil, nil, worldReason)
    end
    local areaId = smbClaimsUuid(input.areaId or input.markerId)
    if not areaId then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_AREA, nil, worldRef, nil, "area_marker_required")
    end
    local bounds, boundsReason = smbClaimsBounds(input, "area", true)
    if not bounds then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_AREA, nil, worldRef, nil, boundsReason)
    end
    local geometryVersion, geometryReason = smbClaimsGeometryVersion(input, "area")
    if not geometryVersion then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_AREA, nil, worldRef, nil, geometryReason)
    end
    local mapFingerprint, mapReason = smbClaimsMapFingerprint(input, "area")
    if not mapFingerprint then
        return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_AREA, nil, worldRef, nil, mapReason)
    end
    local geometry = {
        kind = "rectangle",
        x = bounds.x,
        y = bounds.y,
        x2 = bounds.x2,
        y2 = bounds.y2,
        z = bounds.z
    }
    local locator = {
        worldRef = worldRef,
        areaId = areaId,
        geometryVersion = geometryVersion,
        mapFingerprint = mapFingerprint,
        bounds = bounds,
        geometry = geometry,
        geometryType = "rectangle",
        identitySource = "smb_server_uuid_candidate"
    }
    local key = SMBManagerServer.CLAIMS_IMMOVABLE_KEY_PREFIX .. SMBManagerServer.CLAIMS_KIND_AREA
        .. "|" .. worldRef .. "|map:" .. smbClaimsHex(mapFingerprint) .. "|geom:" .. geometryVersion
        .. "|uuid:" .. areaId
    return smbClaimsAssetResult(SMBManagerServer.CLAIMS_KIND_AREA, key, worldRef, locator)
end

function SMBManagerServer.smbClaimsAssetCandidate(kind, input)
    if kind == SMBManagerServer.CLAIMS_KIND_VEHICLE then
        return SMBManagerServer.smbClaimsVehicleCandidate(input)
    end
    if kind == SMBManagerServer.CLAIMS_KIND_BUILDING then
        return SMBManagerServer.smbClaimsBuildingCandidate(input)
    end
    if kind == SMBManagerServer.CLAIMS_KIND_CONTAINER then
        return SMBManagerServer.smbClaimsContainerCandidate(input)
    end
    if kind == SMBManagerServer.CLAIMS_KIND_AREA then
        return SMBManagerServer.smbClaimsAreaCandidate(input)
    end
    return smbClaimsAssetResult(kind, nil, nil, nil, "asset_kind_unsupported")
end

local function smbClaimsKeyUnhex(value)
    if not smbClaimsKeyMapHex(value) then
        return nil
    end
    local output = {}
    for index = 1, #value, 2 do
        local byte = tonumber(string.sub(value, index, index + 1), 16)
        if not byte then
            return nil
        end
        table.insert(output, string.char(byte))
    end
    return table.concat(output)
end

local function smbClaimsParseContainerKey(value)
    local worldRef, mapHex, geometryVersion, parentKey, locatorHex = string.match(value,
        "^v2|container|(save:[0-9a-f]+)|map:([0-9a-f]+)|geom:(%d+)|parent:(.+)|part:([0-9a-f]+)$")
    local locatorKind = "vehicle_part"
    if not worldRef then
        worldRef, mapHex, geometryVersion, parentKey, locatorHex = string.match(value,
            "^v2|container|(save:[0-9a-f]+)|map:([0-9a-f]+)|geom:(%d+)|parent:(.+)|marker:([0-9a-f]+)$")
        locatorKind = "object_marker"
    end
    if not worldRef or not mapHex or not geometryVersion or not parentKey or not locatorHex
        or not smbClaimsWorldRef(worldRef) or not smbClaimsKeyMapHex(mapHex)
        or not smbClaimsKeyDecimal(geometryVersion, true) then
        return false
    end
    local parentValid, parentKind, parentWorldRef, parentMapHex, parentGeometryVersion = smbClaimsParentKey(parentKey)
    if not parentValid or parentWorldRef ~= worldRef then
        return false
    end
    if parentKind == SMBManagerServer.CLAIMS_KIND_BUILDING
        and (parentMapHex ~= mapHex or parentGeometryVersion ~= geometryVersion) then
        return false
    end
    local decoded = smbClaimsKeyUnhex(locatorHex)
    if not decoded then
        return false
    end
    if locatorKind == "vehicle_part" then
        if #locatorHex > SMBManagerServer.CLAIMS_MAX_PART_ID * 2
            or #decoded == 0 or string.match(decoded, "^[%w%._%-]+$") == nil
            or smbClaimsHex(decoded) ~= locatorHex then
            return false
        end
    else
        if #locatorHex > SMBManagerServer.CLAIMS_MAX_MARKER * 2
            or #decoded == 0
            or string.sub(decoded, 1, #SMBManagerServer.CLAIMS_OBJECT_MARKER_PREFIX) ~= SMBManagerServer.CLAIMS_OBJECT_MARKER_PREFIX
            or string.match(decoded, "^[%w%._:%-]+$") == nil
            or smbClaimsHex(decoded) ~= locatorHex then
            return false
        end
    end
    return true
end

function SMBManagerServer.smbClaimsValidAssetKey(value)
    if type(value) ~= "string" or #value == 0 or #value > SMBManagerServer.CLAIMS_MAX_ASSET_KEY then
        return false, "asset_key_invalid"
    end
    if string.find(value, "[%c%s]", 1) then
        return false, "asset_key_invalid"
    end
    local vehicleWorld, vehicleSql = string.match(value, "^v1|vehicle|(save:[0-9a-f]+)|sql:(%d+)$")
    if vehicleWorld and smbClaimsWorldRef(vehicleWorld) and smbClaimsKeyDecimal(vehicleSql, true) then
        return true, nil
    end
    local buildingValid = smbClaimsParseBuildingKey(value)
    if buildingValid then
        return true, nil
    end
    if smbClaimsParseContainerKey(value) then
        return true, nil
    end
    local worldRef, mapHex, geometryVersion, areaId = string.match(value,
        "^v2|area|(save:[0-9a-f]+)|map:([0-9a-f]+)|geom:(%d+)|uuid:(.+)$")
    if worldRef and mapHex and geometryVersion and areaId
        and smbClaimsWorldRef(worldRef) and smbClaimsKeyMapHex(mapHex)
        and smbClaimsKeyDecimal(geometryVersion, true) then
        local canonicalAreaId = smbClaimsUuid(areaId)
        if canonicalAreaId == areaId then
            return true, nil
        end
    end
    return false, "asset_key_geometry_invalid"
end
