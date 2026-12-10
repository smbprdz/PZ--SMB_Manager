--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServer = SMBManagerServer or {} -- Shared territory observation namespace.
SMBManagerServer.TERRITORY_SCHEMA = 1 -- Territory observation schema.
SMBManagerServer.TERRITORY_AUTHORITY = "vanilla_observed" -- Vanilla observation authority.
SMBManagerServer.TERRITORY_VIEW_PLAYER = "player" -- Restricted player view.
SMBManagerServer.TERRITORY_VIEW_ADMIN = "admin" -- Bounded administrator view.
SMBManagerServer.TERRITORY_MAX_SAFEHOUSES = 64 -- Safehouse response cap.
SMBManagerServer.TERRITORY_MAX_NONPVP_ZONES = 128 -- Non-PVP response cap.
SMBManagerServer.TERRITORY_MAX_FACTIONS = 64 -- Faction response cap.
SMBManagerServer.TERRITORY_MAX_WARS = 64 -- War response cap.
SMBManagerServer.TERRITORY_MAX_MEMBERS = 256 -- Member projection cap.
SMBManagerServer.TERRITORY_MAX_TEXT = 128 -- Text field cap.
SMBManagerServer.TERRITORY_MAX_COORDINATE = 100000000 -- Coordinate cap.
SMBManagerServer.TERRITORY_MAX_SPAN = 100000000 -- Geometry span cap.
SMBManagerServer.TERRITORY_MUTATION_ENABLED = false -- T11 never mutates vanilla state.

local function smbTerritoryText(value, maximum, fallback)
    if value == nil and fallback ~= nil then
        return fallback
    end
    if type(value) ~= "string" then
        return nil
    end
    if string.find(value, "[%c]", 1) then
        return nil
    end
    local text = string.gsub(value, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    text = string.gsub(text, "%s+", " ")
    if text == "" or #text > maximum then
        return nil
    end
    return text
end

local function smbTerritoryInteger(value, minimum, maximum)
    local number = nil
    if type(value) == "number" then
        if value ~= value or value == math.huge or value == -math.huge or value ~= math.floor(value) then
            return nil
        end
        number = value
    elseif type(value) == "string" and string.match(value, "^-?%d+$") then
        number = tonumber(value)
    end
    if number == nil or number < minimum or number > maximum then
        return nil
    end
    return math.floor(number)
end

local function smbTerritoryBounds(input)
    if type(input) ~= "table" then
        return nil
    end
    local x = smbTerritoryInteger(input.x, -SMBManagerServer.TERRITORY_MAX_COORDINATE, SMBManagerServer.TERRITORY_MAX_COORDINATE)
    local y = smbTerritoryInteger(input.y, -SMBManagerServer.TERRITORY_MAX_COORDINATE, SMBManagerServer.TERRITORY_MAX_COORDINATE)
    local x2 = smbTerritoryInteger(input.x2, -SMBManagerServer.TERRITORY_MAX_COORDINATE, SMBManagerServer.TERRITORY_MAX_COORDINATE)
    local y2 = smbTerritoryInteger(input.y2, -SMBManagerServer.TERRITORY_MAX_COORDINATE, SMBManagerServer.TERRITORY_MAX_COORDINATE)
    if x == nil or y == nil or x2 == nil or y2 == nil or x > x2 or y > y2 then
        return nil
    end
    if x2 - x > SMBManagerServer.TERRITORY_MAX_SPAN or y2 - y > SMBManagerServer.TERRITORY_MAX_SPAN then
        return nil
    end
    local result = {x = x, y = y, x2 = x2, y2 = y2}
    local z = smbTerritoryInteger(input.z, -128, 128)
    if input.z ~= nil and z == nil then
        return nil
    end
    if z ~= nil then
        result.z = z
    end
    return result
end

local function smbTerritoryNames(input)
    local result = {}
    if type(input) ~= "table" then
        return result
    end
    for index = 1, #input do
        local value = smbTerritoryText(input[index], SMBManagerServer.TERRITORY_MAX_TEXT, nil)
        if value and #result < SMBManagerServer.TERRITORY_MAX_MEMBERS then
            table.insert(result, value)
        end
    end
    return result
end

local function smbTerritoryBase(kind)
    return {
        kind = kind,
        claimable = false,
        mutationEnabled = SMBManagerServer.TERRITORY_MUTATION_ENABLED,
        authority = SMBManagerServer.TERRITORY_AUTHORITY,
        identityState = "vanilla_locator_only"
    }
end

local function smbTerritoryMemberCount(input, names)
    local count = smbTerritoryInteger(input.memberCount, 0, SMBManagerServer.TERRITORY_MAX_MEMBERS)
    if count == nil then
        count = #names
    end
    return count
end

function SMBManagerServer.smbTerritorySafehouse(input, audience)
    if type(input) ~= "table" then
        return nil, "safehouse_input_invalid"
    end
    if audience ~= SMBManagerServer.TERRITORY_VIEW_PLAYER and audience ~= SMBManagerServer.TERRITORY_VIEW_ADMIN then
        return nil, "territory_audience_invalid"
    end
    local onlineId = smbTerritoryInteger(input.onlineId, -2147483648, 2147483647)
    local owner = smbTerritoryText(input.owner, SMBManagerServer.TERRITORY_MAX_TEXT, nil)
    local title = smbTerritoryText(input.title, SMBManagerServer.TERRITORY_MAX_TEXT, "Safehouse")
    local bounds = smbTerritoryBounds(input)
    local names = smbTerritoryNames(input.members)
    if onlineId == nil or owner == nil or title == nil or bounds == nil then
        return nil, "safehouse_record_invalid"
    end
    local viewerOwner = input.viewerOwner == true
    local viewerMember = input.viewerMember == true or viewerOwner
    if audience == SMBManagerServer.TERRITORY_VIEW_PLAYER and not viewerMember then
        return nil, "safehouse_not_visible"
    end
    local record = smbTerritoryBase("safehouse")
    record.vanillaId = onlineId
    record.title = title
    record.geometry = bounds
    record.memberCount = smbTerritoryMemberCount(input, names)
    record.viewerOwner = viewerOwner
    record.viewerMember = viewerMember
    record.access = viewerOwner and "owner" or (viewerMember and "member" or "observer")
    if audience == SMBManagerServer.TERRITORY_VIEW_ADMIN then
        record.owner = owner
        record.members = names
        record.membersTruncated = input.membersTruncated == true
    end
    local connected = smbTerritoryInteger(input.playerConnected, 0, SMBManagerServer.TERRITORY_MAX_MEMBERS)
    local openTimer = smbTerritoryInteger(input.openTimer, 0, 2147483647)
    local hitPoints = smbTerritoryInteger(input.hitPoints, 0, 2147483647)
    if audience == SMBManagerServer.TERRITORY_VIEW_ADMIN or viewerMember then
        record.playerConnected = connected
        record.openTimer = openTimer
        record.hitPoints = hitPoints
    end
    return record, nil
end

function SMBManagerServer.smbTerritoryNonPvpZone(input)
    if type(input) ~= "table" then
        return nil, "nonpvp_input_invalid"
    end
    local title = smbTerritoryText(input.title, SMBManagerServer.TERRITORY_MAX_TEXT, nil)
    local bounds = smbTerritoryBounds(input)
    local size = smbTerritoryInteger(input.size, 0, SMBManagerServer.TERRITORY_MAX_SPAN * 2)
    if title == nil or bounds == nil then
        return nil, "nonpvp_record_invalid"
    end
    local record = smbTerritoryBase("nonpvp_zone")
    record.title = title
    record.geometry = bounds
    record.size = size
    return record, nil
end

function SMBManagerServer.smbTerritoryFaction(input, audience)
    if type(input) ~= "table" then
        return nil, "faction_input_invalid"
    end
    if audience ~= SMBManagerServer.TERRITORY_VIEW_PLAYER and audience ~= SMBManagerServer.TERRITORY_VIEW_ADMIN then
        return nil, "territory_audience_invalid"
    end
    local name = smbTerritoryText(input.name, SMBManagerServer.TERRITORY_MAX_TEXT, nil)
    local owner = smbTerritoryText(input.owner, SMBManagerServer.TERRITORY_MAX_TEXT, nil)
    local tag = smbTerritoryText(input.tag, SMBManagerServer.TERRITORY_MAX_TEXT, nil)
    local names = smbTerritoryNames(input.members)
    if name == nil or owner == nil then
        return nil, "faction_record_invalid"
    end
    local viewerOwner = input.viewerOwner == true
    local viewerMember = input.viewerMember == true or viewerOwner
    if audience == SMBManagerServer.TERRITORY_VIEW_PLAYER and not viewerMember then
        return nil, "faction_not_visible"
    end
    local record = smbTerritoryBase("faction")
    record.name = name
    record.tag = tag
    record.memberCount = smbTerritoryMemberCount(input, names)
    record.viewerOwner = viewerOwner
    record.viewerMember = viewerMember
    record.access = viewerOwner and "owner" or (viewerMember and "member" or "observer")
    if audience == SMBManagerServer.TERRITORY_VIEW_ADMIN then
        record.owner = owner
        record.members = names
        record.membersTruncated = input.membersTruncated == true
    end
    return record, nil
end

local function smbTerritoryWarState(value)
    if value == "Started" or value == "Accepted" or value == "Claimed" or value == "Blocked"
        or value == "Refused" or value == "Canceled" or value == "Ended" then
        return value
    end
    return nil
end

function SMBManagerServer.smbTerritoryWar(input)
    if type(input) ~= "table" then
        return nil, "war_input_invalid"
    end
    local onlineId = smbTerritoryInteger(input.onlineId, -2147483648, 2147483647)
    local attacker = smbTerritoryText(input.attacker, SMBManagerServer.TERRITORY_MAX_TEXT, nil)
    local defender = smbTerritoryText(input.defender, SMBManagerServer.TERRITORY_MAX_TEXT, nil)
    local state = smbTerritoryWarState(input.state)
    local timestamp = smbTerritoryInteger(input.timestamp, 0, 9007199254740991)
    local time = smbTerritoryText(input.time, 32, "00:00:00")
    if onlineId == nil or attacker == nil or state == nil or timestamp == nil or time == nil then
        return nil, "war_record_invalid"
    end
    local record = smbTerritoryBase("war_observed")
    record.onlineId = onlineId
    record.attacker = attacker
    record.defender = defender
    record.state = state
    record.timestamp = timestamp
    record.time = time
    return record, nil
end

local function smbTerritoryPolicyBoolean(source, key, missing)
    local value = source[key]
    if type(value) == "boolean" then
        return value
    end
    table.insert(missing, key)
    return nil
end

local function smbTerritoryPolicyInteger(source, key, minimum, maximum, missing)
    local value = smbTerritoryInteger(source[key], minimum, maximum)
    if value == nil then
        table.insert(missing, key)
    end
    return value
end

function SMBManagerServer.smbTerritoryPolicy(input)
    local source = type(input) == "table" and input or {}
    local missing = {}
    local result = {
        source = "ServerOptions",
        pvp = smbTerritoryPolicyBoolean(source, "pvp", missing),
        faction = smbTerritoryPolicyBoolean(source, "faction", missing),
        playerSafehouse = smbTerritoryPolicyBoolean(source, "playerSafehouse", missing),
        adminSafehouse = smbTerritoryPolicyBoolean(source, "adminSafehouse", missing),
        safehouseAllowTrepass = smbTerritoryPolicyBoolean(source, "safehouseAllowTrepass", missing),
        safehouseAllowFire = smbTerritoryPolicyBoolean(source, "safehouseAllowFire", missing),
        safehouseAllowLoot = smbTerritoryPolicyBoolean(source, "safehouseAllowLoot", missing),
        safehouseAllowRespawn = smbTerritoryPolicyBoolean(source, "safehouseAllowRespawn", missing),
        safehouseAllowNonResidential = smbTerritoryPolicyBoolean(source, "safehouseAllowNonResidential", missing),
        disableSafehouseWhenOwnerConnected = smbTerritoryPolicyBoolean(source, "disableSafehouseWhenOwnerConnected", missing),
        war = smbTerritoryPolicyBoolean(source, "war", missing),
        noFire = smbTerritoryPolicyBoolean(source, "noFire", missing),
        sledgehammerOnlyInSafehouse = smbTerritoryPolicyBoolean(source, "sledgehammerOnlyInSafehouse", missing),
        factionDaySurvivedToCreate = smbTerritoryPolicyInteger(source, "factionDaySurvivedToCreate", 0, 2147483647, missing),
        safehouseDaySurvivedToClaim = smbTerritoryPolicyInteger(source, "safehouseDaySurvivedToClaim", 0, 2147483647, missing),
        safeHouseRemovalTime = smbTerritoryPolicyInteger(source, "safeHouseRemovalTime", 0, 2147483647, missing),
        warStartDelay = smbTerritoryPolicyInteger(source, "warStartDelay", 0, 2147483647, missing),
        warDuration = smbTerritoryPolicyInteger(source, "warDuration", 0, 2147483647, missing),
        warSafehouseHitPoints = smbTerritoryPolicyInteger(source, "warSafehouseHitPoints", 0, 2147483647, missing)
    }
    result.complete = #missing == 0
    result.missing = missing
    return result
end

local function smbTerritoryRecordSort(left, right)
    local leftKey = tostring(left.vanillaId or left.onlineId or left.title or left.name or "")
    local rightKey = tostring(right.vanillaId or right.onlineId or right.title or right.name or "")
    return leftKey < rightKey
end

local function smbTerritoryCollection(source, maximum, normalizer, audience, sourceTruncated)
    local records = {}
    local rejected = 0
    if type(source) == "table" then
        for index = 1, #source do
            local record = normalizer(source[index], audience)
            if record then
                if #records < maximum then
                    table.insert(records, record)
                end
            else
                rejected = rejected + 1
            end
        end
    end
    for index = 2, #records do
        local current = records[index]
        local position = index - 1
        while position > 0 and smbTerritoryRecordSort(current, records[position]) do
            records[position + 1] = records[position]
            position = position - 1
        end
        records[position + 1] = current
    end
    return {
        available = source ~= nil,
        records = records,
        returned = #records,
        rejected = rejected,
        truncated = sourceTruncated == true or (type(source) == "table" and #source > maximum)
    }
end

local function smbTerritoryNormalizeSafehouse(value, audience)
    return SMBManagerServer.smbTerritorySafehouse(value, audience)
end

local function smbTerritoryNormalizeFaction(value, audience)
    return SMBManagerServer.smbTerritoryFaction(value, audience)
end

local function smbTerritoryNormalizeZone(value)
    return SMBManagerServer.smbTerritoryNonPvpZone(value)
end

local function smbTerritoryNormalizeWar(value)
    return SMBManagerServer.smbTerritoryWar(value)
end

function SMBManagerServer.smbTerritorySnapshot(input)
    if type(input) ~= "table" then
        return nil, "territory_input_invalid"
    end
    local audience = input.audience
    if audience ~= SMBManagerServer.TERRITORY_VIEW_PLAYER and audience ~= SMBManagerServer.TERRITORY_VIEW_ADMIN then
        return nil, "territory_audience_invalid"
    end
    local safehouses = smbTerritoryCollection(input.safehouses, SMBManagerServer.TERRITORY_MAX_SAFEHOUSES, smbTerritoryNormalizeSafehouse, audience, input.safehousesTruncated)
    local zones = smbTerritoryCollection(input.nonPvpZones, SMBManagerServer.TERRITORY_MAX_NONPVP_ZONES, smbTerritoryNormalizeZone, nil, input.nonPvpZonesTruncated)
    local factions = smbTerritoryCollection(input.factions, SMBManagerServer.TERRITORY_MAX_FACTIONS, smbTerritoryNormalizeFaction, audience, input.factionsTruncated)
    local wars = smbTerritoryCollection(input.wars, SMBManagerServer.TERRITORY_MAX_WARS, smbTerritoryNormalizeWar, nil, input.warsTruncated)
    wars.available = input.warsAvailable == true
    wars.reason = input.warsReason
    if audience == SMBManagerServer.TERRITORY_VIEW_PLAYER then
        safehouses.rejected = 0
        safehouses.truncated = false
        factions.rejected = 0
        factions.truncated = false
    end
    local snapshot = {
        schema = SMBManagerServer.TERRITORY_SCHEMA,
        ok = true,
        audience = audience,
        authority = SMBManagerServer.TERRITORY_AUTHORITY,
        claimable = false,
        mutationEnabled = SMBManagerServer.TERRITORY_MUTATION_ENABLED,
        capabilities = {
            read = true,
            claims = false,
            claimsRead = true,
            claimsMutate = false,
            raids = false
        },
        policy = SMBManagerServer.smbTerritoryPolicy(input.policy),
        safehouses = safehouses,
        nonPvpZones = zones,
        factions = factions,
        wars = wars
    }
    return snapshot, nil
end
