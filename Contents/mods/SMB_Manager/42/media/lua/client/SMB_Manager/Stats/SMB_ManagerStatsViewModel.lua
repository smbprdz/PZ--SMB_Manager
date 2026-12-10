--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for the Manager.
SMBManager.Stats = SMBManager.Stats or {} -- Statistics product surface.
SMBManager.Stats.ViewModel = SMBManager.Stats.ViewModel or {} -- Pure record interpretation.

local function smbStatsViewEntrySort(a, b)
    if a.value ~= b.value then
        return a.value > b.value
    end
    return a.key < b.key
end

local function smbStatsViewWeaponSort(a, b)
    local aScore = tonumber(a.sortValue) or -1
    local bScore = tonumber(b.sortValue) or -1
    if aScore ~= bScore then
        return aScore > bScore
    end
    local aHits = tonumber(a.hits) or -1
    local bHits = tonumber(b.hits) or -1
    if aHits ~= bHits then
        return aHits > bHits
    end
    return a.kind < b.kind
end

local function smbStatsViewSessionSort(a, b)
    if a.order ~= b.order then
        return a.order > b.order
    end
    return tostring(a.key or "") > tostring(b.key or "")
end

local function smbStatsViewObject(json, name)
    return string.match(json or "", '"' .. name .. '"%s*:%s*(%b{})')
end

local function smbStatsViewNumber(json, name)
    return tonumber(string.match(json or "", '"' .. name
        .. '"%s*:%s*(%-?%d+%.?%d*)'))
end

local function smbStatsViewString(json, name)
    return string.match(json or "", '"' .. name .. '"%s*:%s*"([^"]*)"')
end

local function smbStatsViewTopBool(json, name)
    local value = string.match(json or "", '"' .. name .. '"%s*:%s*(%a+)')
    if value == "true" then
        return true
    end
    if value == "false" then
        return false
    end
    return nil
end

local function smbStatsViewEntryTotal(entries)
    local total = 0
    local maximum = 0
    for _, entry in ipairs(entries or {}) do
        total = total + (tonumber(entry.value) or 0)
        maximum = math.max(maximum, tonumber(entry.value) or 0)
    end
    return total, maximum
end

function SMBManager.Stats.ViewModel.smbLegacyImport(json)
    local body = smbStatsViewObject(json, "legacyImport")
    if not body then
        return {available = false, weaponHitsComplete = true}
    end
    return {
        available = true,
        days = smbStatsViewNumber(body, "days") or 0,
        weaponKinds = smbStatsViewNumber(body, "weaponKinds") or 0,
        weaponKills = smbStatsViewNumber(body, "weaponKills") or 0,
        weaponHitsComplete = smbStatsViewTopBool(body,
            "weaponHitsComplete") == true,
        distanceTotal = smbStatsViewNumber(body, "distanceTotal") or 0,
        realSeconds = smbStatsViewNumber(body, "realSeconds") or 0,
        vehicleKills = smbStatsViewNumber(body, "vehicleKills") or 0,
        brokenWeapons = smbStatsViewNumber(body, "brokenWeapons") or 0,
        importedAtCalendar = smbStatsViewString(body,
            "importedAtCalendar") or ""
    }
end

function SMBManager.Stats.ViewModel.smbBool(json, block, name)
    local body = string.match(json or "", '"' .. block .. '"%s*:%s*({.-})')
    if not body then
        return nil
    end
    local value = string.match(body, '"' .. name .. '"%s*:%s*(%a+)')
    if value == "true" then
        return true
    end
    if value == "false" then
        return false
    end
    return nil
end

function SMBManager.Stats.ViewModel.smbObjectEntries(json, block)
    local body = smbStatsViewObject(json, block)
    local entries = {}
    if not body then
        return entries, false
    end
    for pair in string.gmatch(body, '"[^"]+"%s*:%s*%-?%d+') do
        local key = string.match(pair, '^"([^"]+)"')
        local value = tonumber(string.match(pair, ':%s*(%-?%d+)'))
        if key and value then
            entries[#entries + 1] = {key = key, value = value}
        end
    end
    table.sort(entries, smbStatsViewEntrySort)
    return entries, true
end

function SMBManager.Stats.ViewModel.smbWeapons(json, metric)
    local body = string.match(json or "", '"weapons"%s*:%s*%[(.-)%]')
    local weapons = {}
    if not body then
        return weapons, false
    end
    for block in string.gmatch(body, "{(.-)}") do
        local kind = string.match(block, '"kind"%s*:%s*"([^"]+)"')
        if kind and kind ~= "" then
            weapons[#weapons + 1] = {
                kind = kind,
                kills = tonumber(string.match(block,
                    '"kills"%s*:%s*(%-?%d+)')),
                hits = tonumber(string.match(block,
                    '"hits"%s*:%s*(%-?%d+)')),
            }
            local weapon = weapons[#weapons]
            if metric == "hits" then
                weapon.sortValue = weapon.hits
            elseif metric == "efficiency" then
                weapon.sortValue = weapon.kills and weapon.hits
                    and weapon.hits > 0 and weapon.kills / weapon.hits or nil
            else
                weapon.sortValue = weapon.kills
            end
        end
    end
    table.sort(weapons, smbStatsViewWeaponSort)
    return weapons, true
end

function SMBManager.Stats.ViewModel.smbCombat(json, metric, scope)
    local legacy = SMBManager.Stats.ViewModel.smbLegacyImport(json)
    local hitCoverageComplete = not legacy.available
        or legacy.weaponKills <= 0 or legacy.weaponHitsComplete
    local effectiveMetric = metric
    if metric == "efficiency" and not hitCoverageComplete then
        effectiveMetric = "kills"
    end
    local weapons, available = SMBManager.Stats.ViewModel.smbWeapons(
        json, effectiveMetric)
    local attributedKills = 0
    local totalHits = 0
    local killsAvailable = available
    local hitsAvailable = available
    for _, weapon in ipairs(weapons) do
        weapon.hitCoverageComplete = hitCoverageComplete
        if weapon.kills == nil then
            killsAvailable = false
        else
            attributedKills = attributedKills + weapon.kills
        end
        if weapon.hits == nil then
            hitsAvailable = false
        else
            totalHits = totalHits + weapon.hits
        end
    end
    local filtered = {}
    for _, weapon in ipairs(weapons) do
        local include = scope == "credited" and weapon.kills ~= nil
            and weapon.kills > 0
            or scope == "no_kills" and (weapon.kills == nil
                or weapon.kills == 0) and weapon.hits ~= nil
                and weapon.hits > 0
            or scope ~= "credited" and scope ~= "no_kills"
        if include then
            filtered[#filtered + 1] = weapon
        end
    end
    local vanillaKills = tonumber(string.match(json or "",
        '"kills"%s*:%s*{%s*"value"%s*:%s*(%-?%d+)'))
    local combatVanillaKills = tonumber(string.match(json or "",
        '"vanillaKills"%s*:%s*(%-?%d+)'))
    vanillaKills = combatVanillaKills or vanillaKills
    local gameKills = SMBManager.Stats.ViewModel.smbMeasure(json, "kills")
    local reconciledKills = gameKills.value
    if killsAvailable and reconciledKills ~= nil then
        reconciledKills = math.max(reconciledKills, attributedKills)
        gameKills.value = reconciledKills
    end
    local coverage = killsAvailable and gameKills.available
        and gameKills.value > 0
        and attributedKills * 100 / gameKills.value or nil
    return {
        weapons = filtered,
        available = available,
        attributedKills = killsAvailable and attributedKills or nil,
        attributedKillsAvailable = killsAvailable,
        totalHits = hitsAvailable and totalHits or nil,
        totalHitsAvailable = hitsAvailable,
        weaponKinds = available and #weapons or nil,
        efficiency = hitCoverageComplete and killsAvailable and hitsAvailable
            and totalHits > 0
            and attributedKills * 100 / totalHits or nil,
        coverage = coverage and math.min(100, coverage) or nil,
        attributionInconsistent = coverage ~= nil and coverage > 100,
        sourceDisagreement = vanillaKills ~= nil
            and vanillaKills ~= reconciledKills,
        vanillaKills = vanillaKills,
        reconciledKills = reconciledKills,
        gameKills = gameKills,
        hitCoverageComplete = hitCoverageComplete,
        legacyImported = legacy.available,
        legacy = legacy,
    }
end

local function smbStatsViewWeaponKillSum(json)
    local body = string.match(json or "", '"weapons"%s*:%s*(%[.-%])')
    local total = 0
    if not body then
        return nil
    end
    for block in string.gmatch(body, "{(.-)}") do
        local kills = tonumber(string.match(block,
            '"kills"%s*:%s*(%-?%d+)'))
        if kills then
            total = total + math.max(0, kills)
        end
    end
    return total
end

function SMBManager.Stats.ViewModel.smbHistoryYears(json)
    local body = string.match(json or "",
        '"historyYears"%s*:%s*(%[.-%])')
    local years = {}
    if not body then
        return years, false
    end
    for year in string.gmatch(body, '"(%d%d%d%d)"') do
        years[#years + 1] = year
    end
    table.sort(years)
    return years, true
end

function SMBManager.Stats.ViewModel.smbArrayCount(json, block, name, field)
    local scope = smbStatsViewObject(json, block)
    local body = scope and string.match(scope,
        '"' .. name .. '"%s*:%s*(%b[])') or nil
    if not body then
        return nil, false
    end
    local count = 0
    for _ in string.gmatch(body, '"' .. field .. '"%s*:') do
        count = count + 1
    end
    return count, true
end

function SMBManager.Stats.ViewModel.smbProgress(json, mode)
    local view = SMBManager.Stats.ViewModel
    local levels, levelsAvailable = view.smbObjectEntries(json, "skills")
    local xp, xpAvailable = view.smbObjectEntries(json, "skillsXp")
    local today, todayAvailable = view.smbObjectEntries(json, "xpByPerk")
    local levelUps, levelUpsAvailable = view.smbArrayCount(json,
        "currentDay", "levelUps", "perk")
    local _, highestLevel = smbStatsViewEntryTotal(levels)
    local totalXp = smbStatsViewEntryTotal(xp)
    local todayXp = smbStatsViewEntryTotal(today)
    local rows = levels
    local rowsAvailable = levelsAvailable
    if mode == "total_xp" then
        rows = xp
        rowsAvailable = xpAvailable
    elseif mode == "today_xp" then
        rows = today
        rowsAvailable = todayAvailable
    elseif mode == "history" then
        rows = {}
        rowsAvailable = true
    end
    local _, rowMaximum = smbStatsViewEntryTotal(rows)
    return {
        rows = rows,
        rowsAvailable = rowsAvailable,
        rowMaximum = rowsAvailable and rowMaximum or nil,
        levelsAvailable = levelsAvailable,
        levelCount = levelsAvailable and #levels or nil,
        highestLevel = levelsAvailable and highestLevel or nil,
        xpAvailable = xpAvailable,
        totalXp = xpAvailable and totalXp or nil,
        todayXpAvailable = todayAvailable,
        todayXp = todayAvailable and todayXp or nil,
        levelUpsAvailable = levelUpsAvailable,
        todayLevelUps = levelUpsAvailable and levelUps or nil,
    }
end

function SMBManager.Stats.ViewModel.smbBody(json)
    local view = SMBManager.Stats.ViewModel
    local health = view.smbNumberField(json, "body", "health")
    local infected = view.smbBool(json, "body", "infected")
    local bitten = view.smbNumberField(json, "body", "bitten")
    local scratched = view.smbNumberField(json, "body", "scratched")
    local weight = view.smbNumberField(json, "body", "weightGrams")
    local calories = view.smbNumberField(json, "body", "calories")
    local nutrition = view.smbBool(json, "body", "nutritionOn")
    local seated = view.smbBool(json, "vehicle", "seated")
    local healthAvailable = health ~= nil and health >= 0 and health <= 100
    local bittenAvailable = bitten ~= nil and bitten >= 0
    local scratchedAvailable = scratched ~= nil and scratched >= 0
    local weightAvailable = nutrition == true and weight ~= nil and weight >= 0
    local caloriesAvailable = nutrition == true and calories ~= nil
        and calories ~= -1
    return {
        health = healthAvailable and health or nil,
        healthAvailable = healthAvailable,
        infected = infected,
        infectedAvailable = infected ~= nil,
        bitten = bittenAvailable and bitten or nil,
        bittenAvailable = bittenAvailable,
        scratched = scratchedAvailable and scratched or nil,
        scratchedAvailable = scratchedAvailable,
        totalWounds = bittenAvailable and scratchedAvailable
            and bitten + scratched or nil,
        nutritionOn = nutrition,
        nutritionAvailable = nutrition ~= nil,
        weightKg = weightAvailable and weight / 1000 or nil,
        weightAvailable = weightAvailable,
        calories = caloriesAvailable and calories or nil,
        caloriesAvailable = caloriesAvailable,
        seated = seated,
        seatedAvailable = seated ~= nil,
        state = view.smbDeathState(json),
        calendar = view.smbStringField(json, "currentDay", "calendar"),
        clock = view.smbStringField(json, "currentDay", "clock"),
    }
end

function SMBManager.Stats.ViewModel.smbActivity(json)
    local view = SMBManager.Stats.ViewModel
    local actions, actionsAvailable = view.smbObjectEntries(json, "actions")
    local actionCount, actionMaximum = smbStatsViewEntryTotal(actions)
    local levelUps, levelUpsAvailable = view.smbArrayCount(json,
        "currentDay", "levelUps", "perk")
    return {
        actions = actions,
        actionsAvailable = actionsAvailable,
        actionCount = actionsAvailable and actionCount or nil,
        actionTypes = actionsAvailable and #actions or nil,
        actionMaximum = actionsAvailable and actionMaximum or nil,
        levelUps = levelUpsAvailable and levelUps or nil,
        levelUpsAvailable = levelUpsAvailable,
        calendar = view.smbStringField(json, "currentDay", "calendar"),
        survivalDay = view.smbNumberField(json, "currentDay", "survivalDay"),
    }
end

function SMBManager.Stats.ViewModel.smbDeathState(json)
    if string.find(json or "", '"death"%s*:%s*{') then
        return "dead"
    end
    if string.find(json or "", '"death"%s*:%s*null') then
        return "alive"
    end
    return "unknown"
end

function SMBManager.Stats.ViewModel.smbSessionLabel(key, json)
    local calendar = string.match(json or "",
        '"startedAtCalendar"%s*:%s*"([^"]*)"')
    if calendar and calendar ~= "" then
        return calendar
    end
    return string.match(key or "", "([^/]+)$") or tostring(key or "")
end

function SMBManager.Stats.ViewModel.smbDuration(seconds)
    if tonumber(seconds) == nil then
        return nil
    end
    local total = math.max(0, math.floor(tonumber(seconds)))
    return {
        total = total,
        days = math.floor(total / 86400),
        hours = math.floor((total % 86400) / 3600),
        minutes = math.floor((total % 3600) / 60),
        seconds = total % 60,
    }
end

function SMBManager.Stats.ViewModel.smbSessionRecord(key, json)
    local closed = smbStatsViewTopBool(json, "closed")
    local death = string.find(json or "", '"death"%s*:%s*{') ~= nil
    local state = death and "death" or closed == true and "closed"
        or closed == false and "open" or "unknown"
    local calendar = smbStatsViewString(json, "startedAtCalendar")
    local lastCalendar = smbStatsViewString(json, "lastCommitCalendar")
    local dateCorrected = calendar ~= nil and lastCalendar ~= nil
        and calendar > lastCalendar
    if dateCorrected then
        calendar = lastCalendar
    end
    return {
        key = key,
        order = tonumber(string.match(key or "", "session%-(%d+)")) or 0,
        calendar = calendar,
        lastCalendar = lastCalendar,
        dateCorrected = dateCorrected,
        realSeconds = smbStatsViewNumber(json, "realSeconds"),
        metres = smbStatsViewNumber(json, "metres"),
        vehicleMetres = smbStatsViewNumber(json, "vehicleMetres"),
        kills = smbStatsViewNumber(json, "kills"),
        closed = closed,
        closeReason = smbStatsViewString(json, "closeReason"),
        death = death,
        state = state,
    }
end

function SMBManager.Stats.ViewModel.smbSessions(entries, metric, scope)
    local sessions = {}
    local totalRealtime = 0
    local totalKills = 0
    local totalMetres = 0
    local totalVehicle = 0
    local realtimeAvailable = true
    local killsAvailable = true
    local metresAvailable = true
    local vehicleAvailable = true
    for _, entry in ipairs(entries or {}) do
        local session = SMBManager.Stats.ViewModel.smbSessionRecord(
            entry.key, entry.json)
        sessions[#sessions + 1] = session
        if session.realSeconds == nil then
            realtimeAvailable = false
        else
            totalRealtime = totalRealtime + session.realSeconds
        end
        if session.kills == nil then
            killsAvailable = false
        else
            totalKills = totalKills + session.kills
        end
        if session.metres == nil then
            metresAvailable = false
        else
            totalMetres = totalMetres + session.metres
        end
        if session.vehicleMetres == nil then
            vehicleAvailable = false
        else
            totalVehicle = totalVehicle + session.vehicleMetres
        end
    end
    local rows = {}
    local rowMaximum = 0
    for _, session in ipairs(sessions) do
        local include = scope == "open" and session.closed == false
            or scope == "closed" and session.closed == true
            or scope == "death" and session.death
            or scope ~= "open" and scope ~= "closed" and scope ~= "death"
        if include then
            local value = session.realSeconds
            if metric == "kills" then
                value = session.kills
            elseif metric == "walk" then
                value = session.metres
            elseif metric == "vehicle" then
                value = session.vehicleMetres
            end
            session.metricValue = value
            session.metricAvailable = value ~= nil
            if value ~= nil then
                rowMaximum = math.max(rowMaximum, value)
            end
            rows[#rows + 1] = session
        end
    end
    table.sort(rows, smbStatsViewSessionSort)
    return {
        rows = rows,
        loaded = #sessions,
        shown = #rows,
        rowMaximum = rowMaximum,
        totalRealtime = realtimeAvailable and totalRealtime or nil,
        totalRealtimeAvailable = realtimeAvailable,
        totalKills = killsAvailable and totalKills or nil,
        totalKillsAvailable = killsAvailable,
        totalMetres = metresAvailable and totalMetres or nil,
        totalMetresAvailable = metresAvailable,
        totalVehicle = vehicleAvailable and totalVehicle or nil,
        totalVehicleAvailable = vehicleAvailable,
    }
end

function SMBManager.Stats.ViewModel.smbMeasure(json, name, block)
    local scope = smbStatsViewObject(json, block or "lifetime")
    local body = scope and smbStatsViewObject(scope, name) or nil
    local value = body and smbStatsViewNumber(body, "value") or nil
    if value ~= nil and name == "kills" and (not block or block == "lifetime") then
        local attributed = smbStatsViewWeaponKillSum(json)
        if attributed then
            value = math.max(value, attributed)
        end
    end
    local since = body and smbStatsViewObject(body, "since") or nil
    return {
        available = value ~= nil,
        value = value,
        unit = body and smbStatsViewString(body, "unit") or nil,
        sinceCalendar = since and smbStatsViewString(since, "calendar") or nil,
        sinceDay = since and smbStatsViewNumber(since, "survivalDay") or nil,
    }
end

function SMBManager.Stats.ViewModel.smbMeasureSameWindow(first, second)
    return first and second and first.available and second.available
        and first.sinceCalendar ~= nil and second.sinceCalendar ~= nil
        and first.sinceCalendar == second.sinceCalendar
        and tonumber(first.sinceDay) ~= nil and tonumber(second.sinceDay) ~= nil
        and tonumber(first.sinceDay) == tonumber(second.sinceDay)
end

function SMBManager.Stats.ViewModel.smbNumberField(json, block, name)
    local body = smbStatsViewObject(json, block)
    return body and smbStatsViewNumber(body, name) or nil
end

function SMBManager.Stats.ViewModel.smbStringField(json, block, name)
    local body = smbStatsViewObject(json, block)
    return body and smbStatsViewString(body, name) or nil
end

function SMBManager.Stats.ViewModel.smbOverview(json, context)
    local view = SMBManager.Stats.ViewModel
    local kills = view.smbMeasure(json, "kills")
    local survival = view.smbMeasure(json, "survivalHours")
    local metres = view.smbMeasure(json, "metres")
    local vehicle = view.smbMeasure(json, "vehicleMetres")
    local realtime = view.smbMeasure(json, "realSeconds")
    local best = view.smbMeasure(json, "killsBestDay", "records")
    local distanceWindowCompatible = view.smbMeasureSameWindow(metres, realtime)
    local movementWindowCompatible = view.smbMeasureSameWindow(metres, vehicle)
    local levels, levelsAvailable = view.smbObjectEntries(json, "skills")
    local weapons, weaponsAvailable = view.smbWeapons(json, "kills")
    local years, yearsAvailable = view.smbHistoryYears(json)
    local world = smbStatsViewObject(json, "world")
    local explored = world and smbStatsViewNumber(world, "exploredUnits") or nil
    local totalUnits = world and smbStatsViewNumber(world, "totalUnits") or nil
    local squareMetres = world
        and smbStatsViewNumber(world, "squareMetresPerUnit") or nil
    local totalMovement = movementWindowCompatible
        and math.max(0, metres.value) + math.max(0, vehicle.value) or nil
    local supplied = context or {}
    return {
        kills = kills,
        survival = survival,
        metres = metres,
        vehicle = vehicle,
        realtime = realtime,
        bestDay = best,
        state = view.smbDeathState(json),
        createdCalendar = view.smbStringField(json, "identity",
            "createdAtCalendar"),
        currentCalendar = view.smbStringField(json, "currentDay", "calendar"),
        killsPerGameHour = kills.available and survival.available
            and survival.value > 0 and kills.value / survival.value or nil,
        metresPerRealHour = distanceWindowCompatible and realtime.value > 0
            and metres.value * 3600 / realtime.value or nil,
        vehicleShare = totalMovement and totalMovement > 0
            and vehicle.value * 100 / totalMovement or nil,
        distanceWindowCompatible = distanceWindowCompatible,
        movementWindowCompatible = movementWindowCompatible,
        exploredUnits = explored,
        exploredSquareMetres = explored and squareMetres
            and explored * squareMetres or nil,
        exploredPercent = explored and totalUnits and totalUnits > 0
            and explored * 100 / totalUnits or nil,
        weaponKinds = weaponsAvailable and #weapons or nil,
        weaponKindsAvailable = weaponsAvailable,
        skillKinds = levelsAvailable and #levels or nil,
        skillKindsAvailable = levelsAvailable,
        historyYears = yearsAvailable and #years or nil,
        historyYearsAvailable = yearsAvailable,
        sessions = supplied.sessions,
        sessionsAvailable = supplied.sessionsAvailable == true,
        trackingSince = metres.sinceCalendar or realtime.sinceCalendar
            or vehicle.sinceCalendar,
    }
end
