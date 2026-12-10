--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServer = SMBManagerServer or {} -- Server territory observation namespace.

local SMB_TERRITORY_BOOLEAN_OPTIONS = { -- Vanilla boolean policy option map.
    {name = "PVP", field = "pvp"},
    {name = "Faction", field = "faction"},
    {name = "PlayerSafehouse", field = "playerSafehouse"},
    {name = "AdminSafehouse", field = "adminSafehouse"},
    {name = "SafehouseAllowTrepass", field = "safehouseAllowTrepass"},
    {name = "SafehouseAllowFire", field = "safehouseAllowFire"},
    {name = "SafehouseAllowLoot", field = "safehouseAllowLoot"},
    {name = "SafehouseAllowRespawn", field = "safehouseAllowRespawn"},
    {name = "SafehouseAllowNonResidential", field = "safehouseAllowNonResidential"},
    {name = "DisableSafehouseWhenOwnerConnected", field = "disableSafehouseWhenOwnerConnected"},
    {name = "War", field = "war"},
    {name = "NoFire", field = "noFire"},
    {name = "SledgehammerOnlyInSafehouse", field = "sledgehammerOnlyInSafehouse"}
}

local SMB_TERRITORY_INTEGER_OPTIONS = { -- Vanilla integer policy option map.
    {name = "FactionDaySurvivedToCreate", field = "factionDaySurvivedToCreate"},
    {name = "SafehouseDaySurvivedToClaim", field = "safehouseDaySurvivedToClaim"},
    {name = "SafeHouseRemovalTime", field = "safeHouseRemovalTime"},
    {name = "WarStartDelay", field = "warStartDelay"},
    {name = "WarDuration", field = "warDuration"},
    {name = "WarSafehouseHitPoints", field = "warSafehouseHitPoints"}
}

local function smbTerritoryMinimum(left, right)
    if left < right then
        return left
    end
    return right
end

local function smbTerritoryOptions()
    if type(getServerOptions) ~= "function" then
        return nil
    end
    local ok, options = pcall(getServerOptions)
    if not ok or not options then
        return nil
    end
    return options
end

local function smbTerritoryReadBoolean(options, name)
    if not options or type(options.getBoolean) ~= "function" then
        return nil
    end
    local ok, value = pcall(options.getBoolean, options, name)
    if ok and type(value) == "boolean" then
        return value
    end
    return nil
end

local function smbTerritoryReadInteger(options, name)
    if not options or type(options.getInteger) ~= "function" then
        return nil
    end
    local ok, value = pcall(options.getInteger, options, name)
    if ok and type(value) == "number" then
        return value
    end
    return nil
end

local function smbTerritoryReadPolicy()
    local options = smbTerritoryOptions()
    local policy = {}
    for index = 1, #SMB_TERRITORY_BOOLEAN_OPTIONS do
        local spec = SMB_TERRITORY_BOOLEAN_OPTIONS[index]
        policy[spec.field] = smbTerritoryReadBoolean(options, spec.name)
    end
    for index = 1, #SMB_TERRITORY_INTEGER_OPTIONS do
        local spec = SMB_TERRITORY_INTEGER_OPTIONS[index]
        policy[spec.field] = smbTerritoryReadInteger(options, spec.name)
    end
    return policy
end

local function smbTerritoryPlayerName(player)
    if not player or type(player.getUsername) ~= "function" then
        return nil
    end
    local ok, value = pcall(player.getUsername, player)
    if ok and type(value) == "string" and value ~= "" then
        return value
    end
    return nil
end

local function smbTerritoryNamesFromJava(values)
    local names = {}
    local count = 0
    if not values or type(values.size) ~= "function" or type(values.get) ~= "function" then
        return names, count, false
    end
    local ok, value = pcall(values.size, values)
    local size = ok and tonumber(value) or nil
    if not size or size < 0 then
        return names, 0, false
    end
    local limit = smbTerritoryMinimum(size, SMBManagerServer.TERRITORY_MAX_MEMBERS)
    for index = 0, limit - 1 do
        local readOk, name = pcall(values.get, values, index)
        if readOk and type(name) == "string" then
            table.insert(names, name)
        end
    end
    return names, size, size > SMBManagerServer.TERRITORY_MAX_MEMBERS
end

local function smbTerritoryRawSafehouse(value, username)
    local owner = value:getOwner()
    local members, memberCount, membersTruncated = smbTerritoryNamesFromJava(value:getPlayers())
    local viewerOwner = owner == username
    local viewerMember = viewerOwner
    for index = 1, #members do
        local member = members[index]
        if member == username then
            viewerMember = true
        end
    end
    return {
        onlineId = value:getOnlineID(),
        title = value:getTitle(),
        owner = owner,
        x = value:getX(),
        y = value:getY(),
        x2 = value:getX2(),
        y2 = value:getY2(),
        memberCount = memberCount,
        members = members,
        membersTruncated = membersTruncated,
        viewerOwner = viewerOwner,
        viewerMember = viewerMember,
        playerConnected = value:getPlayerConnected(),
        openTimer = value:getOpenTimer(),
        hitPoints = value:getHitPoints()
    }
end

local function smbTerritoryReadSafehouses(username)
    if SafeHouse == nil or type(SafeHouse.getSafehouseList) ~= "function" then
        return nil, false
    end
    local ok, values = pcall(SafeHouse.getSafehouseList)
    if not ok or not values or type(values.size) ~= "function" or type(values.get) ~= "function" then
        return nil, false
    end
    local sizeOk, sizeValue = pcall(values.size, values)
    local size = sizeOk and tonumber(sizeValue) or nil
    if not size or size < 0 then
        return nil, false
    end
    local records = {}
    local limit = smbTerritoryMinimum(size, SMBManagerServer.TERRITORY_MAX_SAFEHOUSES + 1)
    for index = 0, limit - 1 do
        local readOk, value = pcall(values.get, values, index)
        if readOk and value then
            local rawOk, raw = pcall(smbTerritoryRawSafehouse, value, username)
            if rawOk and raw then
                table.insert(records, raw)
            end
        end
    end
    return records, size > SMBManagerServer.TERRITORY_MAX_SAFEHOUSES
end

local function smbTerritoryRawZone(value)
    return {
        title = value:getTitle(),
        x = value:getX(),
        y = value:getY(),
        x2 = value:getX2(),
        y2 = value:getY2(),
        size = value:getSize()
    }
end

local function smbTerritoryReadZones()
    if NonPvpZone == nil or type(NonPvpZone.getAllZones) ~= "function" then
        return nil, false
    end
    local ok, values = pcall(NonPvpZone.getAllZones)
    if not ok or not values or type(values.size) ~= "function" or type(values.get) ~= "function" then
        return nil, false
    end
    local sizeOk, sizeValue = pcall(values.size, values)
    local size = sizeOk and tonumber(sizeValue) or nil
    if not size or size < 0 then
        return nil, false
    end
    local records = {}
    local limit = smbTerritoryMinimum(size, SMBManagerServer.TERRITORY_MAX_NONPVP_ZONES + 1)
    for index = 0, limit - 1 do
        local readOk, value = pcall(values.get, values, index)
        if readOk and value then
            local rawOk, raw = pcall(smbTerritoryRawZone, value)
            if rawOk and raw then
                table.insert(records, raw)
            end
        end
    end
    return records, size > SMBManagerServer.TERRITORY_MAX_NONPVP_ZONES
end

local function smbTerritoryRawFaction(value, username)
    local owner = value:getOwner()
    local members, memberCount, membersTruncated = smbTerritoryNamesFromJava(value:getPlayers())
    local viewerOwner = owner == username
    local viewerMember = viewerOwner
    for index = 1, #members do
        local member = members[index]
        if member == username then
            viewerMember = true
        end
    end
    return {
        name = value:getName(),
        tag = value:getTag(),
        owner = owner,
        members = members,
        memberCount = memberCount,
        membersTruncated = membersTruncated,
        viewerOwner = viewerOwner,
        viewerMember = viewerMember
    }
end

local function smbTerritoryReadFactions(username)
    if Faction == nil or type(Faction.getFactions) ~= "function" then
        return nil, false
    end
    local ok, values = pcall(Faction.getFactions)
    if not ok or not values or type(values.size) ~= "function" or type(values.get) ~= "function" then
        return nil, false
    end
    local sizeOk, sizeValue = pcall(values.size, values)
    local size = sizeOk and tonumber(sizeValue) or nil
    if not size or size < 0 then
        return nil, false
    end
    local records = {}
    local limit = smbTerritoryMinimum(size, SMBManagerServer.TERRITORY_MAX_FACTIONS + 1)
    for index = 0, limit - 1 do
        local readOk, value = pcall(values.get, values, index)
        if readOk and value then
            local rawOk, raw = pcall(smbTerritoryRawFaction, value, username)
            if rawOk and raw then
                table.insert(records, raw)
            end
        end
    end
    return records, size > SMBManagerServer.TERRITORY_MAX_FACTIONS
end

local function smbTerritoryEnumText(value)
    if value == nil then
        return nil
    end
    if type(value.toString) == "function" then
        local ok, text = pcall(value.toString, value)
        if ok and type(text) == "string" then
            return text
        end
    end
    local text = tostring(value)
    return type(text) == "string" and text or nil
end

local function smbTerritoryRawWar(value)
    local state = smbTerritoryEnumText(value:getState())
    return {
        onlineId = value:getOnlineID(),
        attacker = value:getAttacker(),
        defender = value:getDefender(),
        state = state,
        timestamp = value:getTimestamp(),
        time = value:getTime()
    }
end

local function smbTerritoryReadWars(player)
    if WarManager == nil or type(WarManager.getWarRelevent) ~= "function" then
        return nil, false, "api_unavailable"
    end
    local ok, values = pcall(WarManager.getWarRelevent, player)
    if not ok or not values or type(values.size) ~= "function" or type(values.get) ~= "function" then
        return nil, false, "read_failed"
    end
    local sizeOk, sizeValue = pcall(values.size, values)
    local size = sizeOk and tonumber(sizeValue) or nil
    if not size or size < 0 then
        return nil, false, "size_invalid"
    end
    local records = {}
    local limit = smbTerritoryMinimum(size, SMBManagerServer.TERRITORY_MAX_WARS + 1)
    for index = 0, limit - 1 do
        local readOk, value = pcall(values.get, values, index)
        if readOk and value then
            local rawOk, raw = pcall(smbTerritoryRawWar, value)
            if rawOk and raw then
                table.insert(records, raw)
            end
        end
    end
    return records, size > SMBManagerServer.TERRITORY_MAX_WARS, nil
end

local function smbTerritoryAdminAllowed(player, payload)
    if type(SMBManagerServer.smbHostCapabilityAllows) == "function" and SMBManagerServer.smbHostCapabilityAllows(payload) then
        return true
    end
    if type(SMBManagerServer.smbRoleHasCapability) ~= "function" then
        return false
    end
    local capability = Capability or {}
    return SMBManagerServer.smbRoleHasCapability(player, capability.SeePlayersConnected)
        or SMBManagerServer.smbRoleHasCapability(player, capability.CanSetupSafehouses)
        or SMBManagerServer.smbRoleHasCapability(player, capability.CanSetupNonPVPZone)
end

function SMBManagerServer.smbBuildTerritorySnapshot(player, payload)
    local username = smbTerritoryPlayerName(player)
    if not username then
        return nil, "viewer_unavailable"
    end
    local audience = smbTerritoryAdminAllowed(player, payload) and SMBManagerServer.TERRITORY_VIEW_ADMIN or SMBManagerServer.TERRITORY_VIEW_PLAYER
    local safehouses, safehousesTruncated = smbTerritoryReadSafehouses(username)
    local zones, zonesTruncated = smbTerritoryReadZones()
    local factions, factionsTruncated = smbTerritoryReadFactions(username)
    local wars, warsTruncated, warsReason = smbTerritoryReadWars(player)
    local input = {
        audience = audience,
        policy = smbTerritoryReadPolicy(),
        safehouses = safehouses,
        safehousesTruncated = safehousesTruncated,
        nonPvpZones = zones,
        nonPvpZonesTruncated = zonesTruncated,
        factions = factions,
        factionsTruncated = factionsTruncated,
        wars = wars,
        warsTruncated = warsTruncated,
        warsAvailable = wars ~= nil and warsReason == nil,
        warsReason = warsReason
    }
    local ok, snapshot, reason = pcall(SMBManagerServer.smbTerritorySnapshot, input)
    if not ok or not snapshot then
        return nil, ok and (reason or "snapshot_failed") or "snapshot_failed"
    end
    snapshot.viewer = audience
    return snapshot, nil
end
