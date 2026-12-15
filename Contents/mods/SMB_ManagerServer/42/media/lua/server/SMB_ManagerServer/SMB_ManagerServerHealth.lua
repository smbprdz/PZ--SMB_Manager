--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerAudit"

SMBManagerServerHealth = SMBManagerServerHealth or {} -- Server health and modset inspection namespace.
SMBManagerServerHealth.SCHEMA = 1 -- Health payload schema.
SMBManagerServerHealth.EXPECTED_BUILD = "42.23.0" -- Current stable build validated by the feature pack.
SMBManagerServerHealth.COMPATIBLE_BUILDS = {["42.20.4"] = true, ["42.21.0"] = true, ["42.22.2"] = true, ["42.23.0-RC1"] = true, ["42.23.0"] = true} -- Builds certified by the release proofs.
local SMB_MANAGER_HEALTH_MAX_NAMED = 12 -- Names carried in a drift report before it only counts.

local function smbHealthTrim(value)
    local text = tostring(value or "")
    text = string.gsub(text, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    return text
end

local function smbHealthSort(values)
    for index = 2, #values do
        local current = values[index]
        local cursor = index - 1
        while cursor >= 1 and tostring(values[cursor]) > tostring(current) do
            values[cursor + 1] = values[cursor]
            cursor = cursor - 1
        end
        values[cursor + 1] = current
    end
end

local function smbHealthUnique(values)
    local result = {}
    local seen = {}
    for index = 1, #values do
        local value = smbHealthTrim(values[index])
        if value ~= "" and not seen[value] then
            seen[value] = true
            table.insert(result, value)
        end
    end
    smbHealthSort(result)
    return result
end

local function smbHealthGetOption(options, name)
    return options:getOption(name)
end

local function smbHealthListSize(value)
    return value:size()
end

local function smbHealthListItem(value, index)
    return value:get(index)
end

local function smbHealthReadOption(name)
    if type(getServerOptions) ~= "function" then
        return nil
    end
    local okOptions, options = pcall(getServerOptions)
    if not okOptions or not options or not options.getOption then
        return nil
    end
    local okValue, value = pcall(smbHealthGetOption, options, name)
    if not okValue or type(value) ~= "string" then
        return nil
    end
    return value
end

local function smbHealthSplit(value)
    local result = {}
    local text = tostring(value or "")
    local cursor = 1
    while cursor <= #text do
        local startAt, endAt = string.find(text, "[^;,]+", cursor)
        if not startAt then
            break
        end
        table.insert(result, string.sub(text, startAt, endAt))
        cursor = endAt + 1
    end
    return smbHealthUnique(result)
end

local function smbHealthJavaList(value)
    local result = {}
    if not value then
        return result
    end
    if value.size and value.get then
        local okSize, size = pcall(smbHealthListSize, value)
        if okSize then
            for index = 0, tonumber(size) - 1 do
                local okItem, item = pcall(smbHealthListItem, value, index)
                if okItem then
                    table.insert(result, item)
                end
            end
        end
    elseif type(value) == "table" then
        for index = 1, #value do
            table.insert(result, value[index])
        end
    end
    return result
end

local function smbHealthReadInstalledWorkshop()
    if type(getSteamWorkshopItemIDs) ~= "function" then
        return nil
    end
    local ok, value = pcall(getSteamWorkshopItemIDs)
    if not ok or value == nil then
        return nil
    end
    return smbHealthUnique(smbHealthJavaList(value))
end

local function smbHealthListContains(values, target)
    for index = 1, #values do
        if values[index] == target then
            return true
        end
    end
    return false
end

local function smbHealthWorkshopMissing(configured, installed)
    local missing = {}
    for index = 1, #configured do
        if not smbHealthListContains(installed, configured[index]) then
            table.insert(missing, configured[index])
        end
    end
    return missing
end

local function smbHealthJoin(values)
    return table.concat(values or {}, ";")
end

local function smbHealthSameList(left, right)
    if #left ~= #right then
        return false
    end
    for index = 1, #left do
        if left[index] ~= right[index] then
            return false
        end
    end
    return true
end

local function smbHealthReadActiveMods()
    if type(getActivatedMods) ~= "function" then
        return nil
    end
    local ok, value = pcall(getActivatedMods)
    if not ok or not value then
        return nil
    end
    return smbHealthUnique(smbHealthJavaList(value))
end

function SMBManagerServerHealth.smbReadModset()
    local configuredRaw = smbHealthReadOption("Mods")
    local workshopRaw = smbHealthReadOption("WorkshopItems")
    local active = smbHealthReadActiveMods()
    local configured = configuredRaw and smbHealthSplit(configuredRaw) or nil
    local workshop = workshopRaw and smbHealthSplit(workshopRaw) or nil
    local installedWorkshop = smbHealthReadInstalledWorkshop()
    local configuredHash = configured and SMBManagerServerAudit.smbHash(smbHealthJoin(configured)) or "unavailable"
    local activeHash = active and SMBManagerServerAudit.smbHash(smbHealthJoin(active)) or "unavailable"
    local workshopHash = workshop and SMBManagerServerAudit.smbHash(smbHealthJoin(workshop)) or "unavailable"
    local installedWorkshopHash = installedWorkshop and SMBManagerServerAudit.smbHash(smbHealthJoin(installedWorkshop)) or "unavailable"
    local comparable = configured ~= nil and active ~= nil
    local modsDrift = comparable and not smbHealthSameList(configured, active) or false
    local workshopComparable = workshop ~= nil and installedWorkshop ~= nil
    local missingWorkshop = workshopComparable and smbHealthWorkshopMissing(workshop, installedWorkshop) or {}
    local workshopDrift = workshopComparable and #missingWorkshop > 0 or false
    local workshopUnverified = workshop ~= nil and #workshop > 0 and installedWorkshop == nil
    local drift = modsDrift or workshopDrift or workshopUnverified
    local missingMods = {}
    if comparable then
        local live = {}
        for _, name in ipairs(active) do
            live[name] = true
        end
        for _, name in ipairs(configured) do
            if not live[name] and #missingMods < SMB_MANAGER_HEALTH_MAX_NAMED then
                missingMods[#missingMods + 1] = name
            end
        end
    end
    local namedWorkshop = {}
    for _, id in ipairs(missingWorkshop) do
        if #namedWorkshop < SMB_MANAGER_HEALTH_MAX_NAMED then
            namedWorkshop[#namedWorkshop + 1] = id
        end
    end
    local modsetHash = SMBManagerServerAudit.smbHash("mods=" .. configuredHash .. "|active=" .. activeHash .. "|workshop=" .. workshopHash .. "|installed=" .. installedWorkshopHash)
    local workshopStatus = "unavailable"
    if workshop then
        if #workshop == 0 then
            workshopStatus = "not_configured"
        elseif installedWorkshop == nil then
            workshopStatus = "configured_not_verified"
        elseif workshopDrift then
            workshopStatus = "drift"
        else
            workshopStatus = "verified_local"
        end
    end
    local modsetStatus = "unavailable"
    if comparable then
        modsetStatus = drift and "drift" or "ok"
    end
    return {
        schema = SMBManagerServerHealth.SCHEMA,
        status = modsetStatus,
        configuredHash = configuredHash,
        activeHash = activeHash,
        workshopItemsHash = workshopHash,
        installedWorkshopHash = installedWorkshopHash,
        modsetHash = modsetHash,
        configuredCount = configured and #configured or 0,
        activeCount = active and #active or 0,
        workshopItemsCount = workshop and #workshop or 0,
        installedWorkshopCount = installedWorkshop and #installedWorkshop or 0,
        missingWorkshopCount = #missingWorkshop,
        missingMods = missingMods,
        missingModsCount = #missingMods,
        missingWorkshopItems = namedWorkshop,
        modsDrift = modsDrift,
        workshopDrift = workshopDrift,
        workshopUnverified = workshopUnverified,
        drift = drift,
        source = "ServerOptions_and_loaded_mods",
        networkChecked = false,
        installedChecked = installedWorkshop ~= nil,
        workshopStatus = workshopStatus
    }
end

local function smbHealthCoreVersion()
    return getCore():getVersion()
end

function SMBManagerServerHealth.smbReadCompatibility()
    local build = "unknown"
    if getCore and getCore() and getCore().getVersion then
        local ok, value = pcall(smbHealthCoreVersion)
        if ok and type(value) == "string" and value ~= "" then
            build = value
        end
    end
    local buildToken, buildSuffix = string.match(build, "^(%d+%.%d+%.%d+%-RC%d+)(.*)$")
    if not buildToken then
        buildToken, buildSuffix = string.match(build, "^(%d+%.%d+%.%d+)(.*)$")
    end
    local listed = buildToken ~= nil and SMBManagerServerHealth.COMPATIBLE_BUILDS[buildToken] == true
        and (buildSuffix == "" or string.match(buildSuffix, "^%s") ~= nil)
    local javaReady = SMBManagerServerHealth.smbJavaReady()
    return {
        schema = SMBManagerServerHealth.SCHEMA,
        build = build,
        expectedBuild = SMBManagerServerHealth.EXPECTED_BUILD,
        status = (listed or javaReady) and "compatible" or "incompatible",
        source = javaReady and "java_targets" or "getCore().getVersion"
    }
end

function SMBManagerServerHealth.smbJavaReady()
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbJavaState) ~= "function" then
        return false
    end
    local ok, ready = pcall(SMBManagerServer.smbJavaState)
    return ok and ready == true
end

function SMBManagerServerHealth.smbBuild()
    local modset = SMBManagerServerHealth.smbReadModset()
    SMBManagerServerAudit.smbSetModsetHash(modset.modsetHash)
    local audit = SMBManagerServerAudit.smbStatus()
    local compatibility = SMBManagerServerHealth.smbReadCompatibility()
    local playerHistory = {health = "unavailable"}
    local playerHistoryAvailable = type(SMBManagerServerPlayerHistory) == "table" and type(SMBManagerServerPlayerHistory.smbSnapshot) == "function"
    if playerHistoryAvailable then
        local historyOk, historyValue = pcall(SMBManagerServerPlayerHistory.smbSnapshot)
        if historyOk and type(historyValue) == "table" then
            playerHistory = historyValue
        else
            playerHistory = {health = "failed", reason = "history_snapshot_failed"}
        end
    end
    local administration = nil
    if type(SMBManagerServerAdminEvents) == "table" and type(SMBManagerServerAdminEvents.smbCoverageSnapshot) == "function" then
        local adminOk, adminValue = pcall(SMBManagerServerAdminEvents.smbCoverageSnapshot)
        if adminOk and type(adminValue) == "table" then
            administration = adminValue
        else
        administration = {status = "failed", complete = false, scope = "foundation", reason = "administration_snapshot_failed"}
        end
    end
    local workshopOk = modset.workshopStatus == "not_configured" or modset.workshopStatus == "verified_local"
    local healthy = audit.health == "healthy"
        and audit.bridgeHealth == "healthy"
        and modset.status == "ok"
        and compatibility.status == "compatible"
        and workshopOk
        and (not playerHistoryAvailable or playerHistory.health == "healthy")
        and (administration == nil or administration.status ~= "failed")
    local status = healthy and "healthy" or "degraded"
    if audit.health == "failed" or compatibility.status == "incompatible" or playerHistory.health == "failed" or (administration ~= nil and administration.status == "failed") then
        status = "failed"
    elseif administration ~= nil and administration.status == "degraded" and status == "healthy" then
        status = "degraded"
    end
    local result = {
        schema = SMBManagerServerHealth.SCHEMA,
        status = status,
        audit = audit,
        maintenance = SMBManagerServerMaintenance and SMBManagerServerMaintenance.smbSnapshot() or nil,
        modset = modset,
        workshop = {
            status = modset.workshopStatus,
            networkChecked = false,
            installedChecked = modset.installedChecked == true,
            configuredCount = modset.workshopItemsCount,
            installedCount = modset.installedWorkshopCount,
            missingCount = modset.missingWorkshopCount,
            drift = modset.workshopDrift == true,
            verified = modset.workshopUnverified ~= true,
            configuredHash = modset.workshopItemsHash,
            installedHash = modset.installedWorkshopHash,
            autoCorrection = false,
            source = "ServerOptions.WorkshopItems"
        },
        compatibility = compatibility,
        playerHistory = playerHistory,
        retention = {
            days = SMBManagerServerAudit.RETENTION_DAYS,
            maxSegmentBytes = SMBManagerServerAudit.MAX_FILE_BYTES,
            purgeMode = "dry_run_only"
        }
    }
    if administration ~= nil then
        result.administration = administration
    end
    return result
end
